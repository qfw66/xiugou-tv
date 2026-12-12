package com.fongmi.companion;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.Proxy;
import java.util.HashMap;
import java.util.Map;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.TypeInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

/** Preserves HTTP request semantics across the pinned payload's media dispatcher. */
public final class CloudQuarkHttpAdapter {
    private static final String REVISION = "639c6302ecb732051262e4dc7883212935d7e78523f321b10fa5059ec33feb64";
    private static final String ORIGINAL = "desktopOriginalHttpResponse";
    private static final String PREFIX = "com.github.catvod.spider.merge.";
    private static final ThreadLocal<Request> ACTIVE = new ThreadLocal<>();

    private CloudQuarkHttpAdapter() {}
    private static final class Request {
        final String range;
        final boolean head;
        Object[] response;
        Request(String range, boolean head) { this.range = range; this.head = head; }
    }

    static byte[] adapt(byte[] bytes) throws IOException {
        try {
            String digest = java.util.HexFormat.of().formatHex(
                    java.security.MessageDigest.getInstance("SHA-256").digest(bytes));
            if (!REVISION.equals(digest)) throw new IOException("Media HTTP revision unsupported");
        } catch (java.security.NoSuchAlgorithmException error) { throw new IOException(error); }
        ClassNode node = new ClassNode(); new ClassReader(bytes).accept(node, 0);
        String descriptor = "(Lcom/github/catvod/spider/merge/Xj;)Lcom/github/catvod/spider/merge/aF;";
        MethodNode original = node.methods.stream().filter(m -> m.name.equals("i") && m.desc.equals(descriptor))
                .findFirst().orElseThrow(() -> new IOException("Media HTTP entry unavailable"));
        original.name = ORIGINAL;
        MethodNode bridge = new MethodNode(Opcodes.ACC_PUBLIC | Opcodes.ACC_FINAL, "i", descriptor, null, null);
        bridge.instructions.add(new VarInsnNode(Opcodes.ALOAD, 0));
        bridge.instructions.add(new VarInsnNode(Opcodes.ALOAD, 1));
        bridge.instructions.add(new MethodInsnNode(Opcodes.INVOKESTATIC,
                "com/fongmi/companion/CloudQuarkHttpAdapter", "respond",
                "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", false));
        bridge.instructions.add(new TypeInsnNode(Opcodes.CHECKCAST, "com/github/catvod/spider/merge/aF"));
        bridge.instructions.add(new InsnNode(Opcodes.ARETURN)); node.methods.add(bridge);
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS); node.accept(writer); return writer.toByteArray();
    }

    static String requestedRange(String fallback) {
        Request request = ACTIVE.get(); return request == null ? fallback : request.range;
    }
    static boolean isHead() { Request request = ACTIVE.get(); return request != null && request.head; }
    static Object[] capture(Object[] response) {
        Request request = ACTIVE.get(); if (request != null) request.response = response; return response;
    }

    public static Object respond(Object server, Object request) throws IOException {
        Request previous = ACTIVE.get();
        Object response = null;
        Request current = null;
        try {
            ClassLoader loader = server.getClass().getClassLoader();
            Class<?> contract = loader.loadClass(PREFIX + "Xj");
            String path = (String) contract.getMethod("SN").invoke(request);
            int method = (Integer) contract.getMethod("yq").invoke(request);
            var original = server.getClass().getMethod(ORIGINAL, contract);
            if ((method != 1 && method != 5) || !(path.startsWith("/play") || path.startsWith("/proxy")))
                return original.invoke(server, request);
            @SuppressWarnings("unchecked") Map<String, String> source = (Map<String, String>) contract.getMethod("N").invoke(request);
            Map<String, String> headers = new HashMap<>();
            String range = null;
            for (var entry : source.entrySet()) {
                if (entry.getKey().equalsIgnoreCase("range")) range = entry.getValue();
                headers.put(entry.getKey().toLowerCase(java.util.Locale.ROOT), entry.getValue());
            }
            // The original dispatcher dereferences this optional HTTP header unconditionally.
            headers.putIfAbsent("user-agent", "");
            current = new Request(range, method == 5); ACTIVE.set(current);
            Object forwarded = Proxy.newProxyInstance(loader, new Class<?>[]{contract}, (proxy, called, arguments) -> {
                if (called.getName().equals("yq")) return 1;
                if (called.getName().equals("N")) return headers;
                return called.invoke(request, arguments);
            });
            response = original.invoke(server, forwarded);
            if (response == null) return null;
            if (current.response != null) {
                Object[] parts = current.response;
                @SuppressWarnings("unchecked") Map<String, String> returned = (Map<String, String>) parts[3];
                InputStream body = (InputStream) parts[2];
                if (current.head) { body.close(); body = empty(); }
                return fixed(loader, (Integer) parts[0], (String) parts[1], body, returned, method);
            }
            // The pinned dispatcher handles an EOF request before it constructs the downloader.
            String contentRange = (String) response.getClass().getMethod("tF", String.class).invoke(response, "content-range");
            long total = total(contentRange);
            long[] normalized = total > 0 ? NetdiskChunkProxy.parseRange(range, total) : null;
            if (normalized != null && normalized[0] < 0) {
                ((java.io.Closeable) response).close();
                return fixed(loader, 416, "application/octet-stream", empty(),
                        Map.of("Content-Range", "bytes */" + total, "Content-Length", "0", "Accept-Ranges", "bytes"), method);
            }
            if (current.head) {
                // Preserve other media routes' status/headers but never send a HEAD body.
                ((java.io.Closeable) response).close();
                var body = response.getClass().getDeclaredField("N"); body.setAccessible(true); body.set(response, empty());
                response.getClass().getMethod("dT", int.class).invoke(response, method);
            }
            return response;
        } catch (ReflectiveOperationException | RuntimeException error) {
            close(response, current);
            // Payload reflection errors can contain signed URLs or authentication headers.
            throw new IOException("Media HTTP contract unavailable");
        } catch (IOException error) {
            close(response, current); throw error;
        } finally {
            if (previous == null) ACTIVE.remove(); else ACTIVE.set(previous);
        }
    }

    private static Object fixed(ClassLoader loader, int status, String mime, InputStream body,
            Map<String, String> headers, int method) throws ReflectiveOperationException {
        Class<?> responseType = loader.loadClass(PREFIX + "aF");
        Object statusValue = loader.loadClass(PREFIX + "qq").getMethod("SN", int.class).invoke(null, status);
        long length = Long.parseLong(headers.get("Content-Length"));
        Object response = responseType.getMethod("Gc", loader.loadClass(PREFIX + "cM"), String.class, InputStream.class, long.class)
                .invoke(null, statusValue, mime, body, length);
        for (var entry : headers.entrySet()) {
            if (!entry.getKey().equalsIgnoreCase("Transfer-Encoding"))
                responseType.getMethod("N", String.class, String.class).invoke(response, entry.getKey(), entry.getValue());
        }
        responseType.getMethod("dT", int.class).invoke(response, method);
        return response;
    }
    private static long total(String range) {
        if (range == null) return -1;
        int slash = range.lastIndexOf('/');
        if (slash < 0) return -1;
        try { return Long.parseLong(range.substring(slash + 1)); }
        catch (NumberFormatException ignored) { return -1; }
    }
    private static InputStream empty() { return new ByteArrayInputStream(new byte[0]); }
    private static void close(Object response, Request request) {
        try {
            if (response instanceof java.io.Closeable closeable) closeable.close();
            else if (request != null && request.response != null && request.response[2] instanceof InputStream body) body.close();
        } catch (IOException ignored) { /* preserve the original failure */ }
    }
}
