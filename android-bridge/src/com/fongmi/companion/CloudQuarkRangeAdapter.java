package com.fongmi.companion;

import java.io.ByteArrayInputStream;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.lang.reflect.InvocationTargetException;
import java.util.LinkedHashMap;
import java.util.Map;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.VarInsnNode;

/** HTTP Range compatibility for the pinned, explicit Quark Cookie session. */
public final class CloudQuarkRangeAdapter {
    private static final String REVISION = "075fa4d517c978e4c57b7c02977e72166426843087d867de935a373518c85a3f";
    private static final String ORIGINAL = "desktopOriginalRangeResponse";

    private CloudQuarkRangeAdapter() {}

    static byte[] adapt(byte[] bytes) throws IOException {
        try {
            String digest = java.util.HexFormat.of().formatHex(
                    java.security.MessageDigest.getInstance("SHA-256").digest(bytes));
            if (!REVISION.equals(digest)) throw new IOException("Media Range revision unsupported");
        } catch (java.security.NoSuchAlgorithmException error) { throw new IOException(error); }
        ClassNode node = new ClassNode();
        new ClassReader(bytes).accept(node, 0);
        MethodNode original = node.methods.stream()
                .filter(m -> m.name.equals("t0") && m.desc.equals("()[Ljava/lang/Object;"))
                .findFirst().orElseThrow(() -> new IOException("Media Range entry unavailable"));
        original.name = ORIGINAL;
        MethodNode bridge = new MethodNode(Opcodes.ACC_PUBLIC | Opcodes.ACC_FINAL,
                "t0", original.desc, null, null);
        bridge.instructions.add(new VarInsnNode(Opcodes.ALOAD, 0));
        bridge.instructions.add(new MethodInsnNode(Opcodes.INVOKESTATIC,
                "com/fongmi/companion/CloudQuarkRangeAdapter", "respond",
                "(Ljava/lang/Object;)[Ljava/lang/Object;", false));
        bridge.instructions.add(new InsnNode(Opcodes.ARETURN));
        node.methods.add(bridge);
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        node.accept(writer);
        return writer.toByteArray();
    }

    /** Retains the payload's authenticated downloader and its cancellation path. */
    public static Object[] respond(Object downloader) throws IOException {
        try {
            // The encrypted variant has its own eight-byte transform; leave that contract intact.
            if (Boolean.TRUE.equals(field(downloader, "v3"))) return original(downloader);
            long total = ((Number) field(downloader, "tF")).longValue();
            if (total <= 0) return original(downloader);
            @SuppressWarnings("unchecked")
            Map<String, String> source = (Map<String, String>) field(downloader, "SN");
            String requested = null;
            Map<String, String> headers = new LinkedHashMap<>();
            for (var entry : source.entrySet()) {
                if ("Range".equalsIgnoreCase(entry.getKey())) requested = entry.getValue();
                else headers.put(entry.getKey(), entry.getValue());
            }
            requested = CloudQuarkHttpAdapter.requestedRange(requested);
            long[] range = NetdiskChunkProxy.parseRange(requested, total);
            if (range != null && range[0] < 0) {
                return CloudQuarkHttpAdapter.capture(new Object[]{416, "application/octet-stream", new ByteArrayInputStream(new byte[0]),
                        new LinkedHashMap<>(Map.of("Content-Range", "bytes */" + total,
                                "Content-Length", "0", "Accept-Ranges", "bytes"))});
            }
            long start = range == null ? 0 : range[0];
            long end = range == null ? total - 1 : range[1];
            long length = end - start + 1;
            if (CloudQuarkHttpAdapter.isHead()) {
                Map<String, String> metadata = new LinkedHashMap<>();
                metadata.put("Content-Length", Long.toString(length));
                metadata.put("Accept-Ranges", "bytes");
                if (range != null) metadata.put("Content-Range", "bytes " + start + "-" + end + "/" + total);
                return CloudQuarkHttpAdapter.capture(new Object[]{range == null ? 200 : 206,
                        "application/octet-stream", new ByteArrayInputStream(new byte[0]), metadata});
            }
            headers.put("Range", "bytes=" + start + "-" + end);
            var input = downloader.getClass().getDeclaredField("SN");
            input.setAccessible(true);
            input.set(downloader, headers);
            Object[] response = original(downloader);
            if (response == null || response.length < 4 || !(response[2] instanceof InputStream body)
                    || !(response[3] instanceof Map<?, ?> returned)) {
                throw new IOException("Media Range response unavailable");
            }
            Map<String, String> normalized = new LinkedHashMap<>();
            for (var entry : returned.entrySet()) {
                String name = String.valueOf(entry.getKey());
                if (!name.equalsIgnoreCase("Content-Length") && !name.equalsIgnoreCase("Content-Range")) {
                    normalized.put(name, String.valueOf(entry.getValue()));
                }
            }
            normalized.put("Content-Length", Long.toString(length));
            normalized.put("Accept-Ranges", "bytes");
            if (range != null) normalized.put("Content-Range", "bytes " + start + "-" + end + "/" + total);
            response[0] = range == null ? 200 : 206;
            response[2] = new ExactInputStream(body, length);
            response[3] = normalized;
            return CloudQuarkHttpAdapter.capture(response);
        } catch (ReflectiveOperationException | RuntimeException error) {
            // Reflective payload failures can embed signed URLs and request headers.
            throw new IOException("Media Range contract unavailable");
        }
    }

    private static Object field(Object object, String name) throws ReflectiveOperationException {
        var field = object.getClass().getDeclaredField(name);
        field.setAccessible(true);
        return field.get(object);
    }

    private static Object[] original(Object object) throws ReflectiveOperationException, IOException {
        try { return (Object[]) object.getClass().getMethod(ORIGINAL).invoke(object); }
        catch (InvocationTargetException error) { throw new IOException("Media Range request failed"); }
    }

    private static final class ExactInputStream extends FilterInputStream {
        private long remaining;
        ExactInputStream(InputStream input, long length) { super(input); remaining = length; }
        @Override public int read() throws IOException {
            byte[] one = new byte[1];
            return read(one, 0, 1) < 0 ? -1 : one[0] & 255;
        }
        @Override public int read(byte[] bytes, int offset, int length) throws IOException {
            java.util.Objects.checkFromIndexSize(offset, length, bytes.length);
            if (length == 0) return 0;
            if (remaining == 0) return -1;
            int count = super.read(bytes, offset, (int) Math.min(length, remaining));
            if (count < 0) throw new IOException("Incomplete media Range body");
            remaining -= count;
            return count;
        }
        @Override public long skip(long count) throws IOException {
            if (count <= 0) return 0;
            byte[] bytes = new byte[(int) Math.min(8192, count)];
            long skipped = 0;
            while (skipped < count) {
                int read = read(bytes, 0, (int) Math.min(bytes.length, count - skipped));
                if (read < 0) break;
                skipped += read;
            }
            return skipped;
        }
    }
}
