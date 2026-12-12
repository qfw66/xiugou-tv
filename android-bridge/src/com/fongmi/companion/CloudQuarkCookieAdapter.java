package com.fongmi.companion;

import android.content.Context;
import org.json.JSONObject;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.VarInsnNode;

import java.io.File;
import java.io.IOException;
import java.lang.reflect.Method;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.util.Collections;
import java.util.HexFormat;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

/** Explicit Cookie sessions for the verified Cloud_quark contract. */
public final class CloudQuarkCookieAdapter {
    private static final String PAYLOAD = "45d3ffe2fcb1f42f1b51b701b0caf1529b18c5ecfca1d553b273b09a9742de84";
    private static final String LOGIN = "com/github/catvod/spider/merge/J.class";
    private static final String LOGIN_HASH = "b17fe077606764cef7becf346dde18b787f338a72fd66263b33d40af07761fd6";
    private static final Map<ClassLoader, Session> SESSIONS = Collections.synchronizedMap(new WeakHashMap<>());

    private CloudQuarkCookieAdapter() {}

    static String explicitCookie(String ext) {
        if (ext == null || !ext.trim().startsWith("{")) return null;
        try {
            Object value = new JSONObject(ext).opt("Cloud-drive");
            if (!(value instanceof String cookie)) return null;
            if (cookie.startsWith("https://") || cookie.startsWith("http://") || cookie.startsWith("./")) return null;
            return cookie;
        } catch (org.json.JSONException | RuntimeException ignored) {
            return null;
        }
    }

    static String scope(String site, String cookie) {
        return digest((site.length() + ":" + site + cookie).getBytes(StandardCharsets.UTF_8));
    }

    static URLClassLoader open(ClassLoader original, String scope, String cookie, File cache) throws IOException {
        if (!(original instanceof URLClassLoader urls) || urls.getURLs().length != 1) return null;
        File source;
        try { source = new File(urls.getURLs()[0].toURI()); }
        catch (Exception ignored) { return null; }
        if (!PAYLOAD.equals(digest(Files.readAllBytes(source.toPath())))) return null;
        if (!complete(cookie)) throw failure();
        File patched = new File(cache, "cookie-session-v7-" + PAYLOAD + ".jar");
        synchronized (CloudQuarkCookieAdapter.class) {
            if (!patched.isFile()) materialize(source, patched);
        }
        URLClassLoader loader = PayloadClassLoader.create(patched, CloudQuarkCookieAdapter.class.getClassLoader());
        AutoCloseable preferences = Context.bindStorageScope(loader, scope);
        SESSIONS.put(loader, new Session(cookie, preferences));
        return loader;
    }

    private static boolean complete(String cookie) {
        if (cookie == null || cookie.indexOf('\r') >= 0 || cookie.indexOf('\n') >= 0) return false;
        boolean account = false, refresh = false;
        for (String part : cookie.split(";")) {
            String[] pair = part.trim().split("=", 2);
            if (pair.length != 2 || pair[1].isEmpty()) continue;
            if (pair[0].equals("__pus")) account = true;
            if (pair[0].equals("__puus")) refresh = true;
        }
        return account && refresh;
    }

    private static void materialize(File source, File destination) throws IOException {
        File temp = File.createTempFile("cookie-session-", ".tmp", destination.getParentFile());
        try {
            try (ZipFile input = new ZipFile(source); ZipOutputStream output = new ZipOutputStream(Files.newOutputStream(temp.toPath()))) {
                var entries = input.entries();
                boolean found = false;
                while (entries.hasMoreElements()) {
                    ZipEntry entry = entries.nextElement();
                    output.putNextEntry(new ZipEntry(entry.getName()));
                    if (!entry.isDirectory()) {
                        byte[] bytes;
                        try (var stream = input.getInputStream(entry)) { bytes = stream.readAllBytes(); }
                        if (LOGIN.equals(entry.getName())) { bytes = adapt(bytes, input); found = true; }
                        if ("com/github/catvod/spider/Cloud_quark.class".equals(entry.getName())) bytes = adaptPlayer(bytes);
                        if ("com/github/catvod/spider/merge/aA.class".equals(entry.getName()))
                            bytes = CloudQuarkRangeAdapter.adapt(bytes);
                        if ("com/github/catvod/spider/merge/sU.class".equals(entry.getName()))
                            bytes = CloudQuarkHttpAdapter.adapt(bytes);
                        output.write(bytes);
                    }
                    output.closeEntry();
                }
                if (!found) throw new IOException("Cookie session contract unavailable");
            }
            Files.move(temp.toPath(), destination.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } finally { Files.deleteIfExists(temp.toPath()); }
    }

    private static byte[] adapt(byte[] bytes, ZipFile input) throws IOException {
        if (!LOGIN_HASH.equals(digest(bytes))) throw new IOException("Cookie session revision unsupported");
        ClassNode node = new ClassNode();
        new ClassReader(bytes).accept(node, 0);
        MethodNode entry = node.methods.stream().filter(m -> m.name.equals("v") && m.desc.equals("()Z")).findFirst()
                .orElseThrow(() -> new IOException("Cookie session entry unavailable"));
        // v is the QR-ticket admission path. Explicit sessions use the same payload's H verifier,
        // retaining its provider request, membership parsing and Set-Cookie refresh handling.
        entry.instructions.clear();
        entry.tryCatchBlocks.clear();
        if (entry.localVariables != null) entry.localVariables.clear();
        entry.instructions.add(new VarInsnNode(Opcodes.ALOAD, 0));
        entry.instructions.add(new MethodInsnNode(Opcodes.INVOKESTATIC,
                "com/fongmi/companion/CloudQuarkCookieAdapter", "authenticate", "(Ljava/lang/Object;)Z", false));
        entry.instructions.add(new InsnNode(Opcodes.IRETURN));
        MethodNode player = node.methods.stream().filter(m -> m.name.equals("Hj")
                && m.desc.equals("(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;")).findFirst()
                .orElseThrow(() -> new IOException("Cookie player contract unavailable"));
        int guards = 0;
        for (var instruction : player.instructions) {
            if (!(instruction instanceof MethodInsnNode call)
                    || !call.desc.equals("(Ljava/lang/Object;)Ljava/lang/String;")) continue;
            ZipEntry helperEntry = input.getEntry(call.owner + ".class");
            if (helperEntry == null) continue;
            ClassNode helper = new ClassNode();
            try (var stream = input.getInputStream(helperEntry)) { new ClassReader(stream.readAllBytes()).accept(helper, 0); }
            boolean ticketRead = helper.methods.stream().filter(m -> m.name.equals(call.name) && m.desc.equals(call.desc))
                    .flatMap(m -> java.util.Arrays.stream(m.instructions.toArray()))
                    .anyMatch(i -> i instanceof org.objectweb.asm.tree.FieldInsnNode field
                            && field.getOpcode() == Opcodes.GETFIELD && field.owner.equals(node.name) && field.name.equals("ee"));
            if (ticketRead) {
                // This is only the presence guard before zE parsing, capacity and member checks.
                call.owner = "com/fongmi/companion/CloudQuarkCookieAdapter";
                call.name = "verifiedCookie";
                guards++;
            }
        }
        if (guards != 1) throw new IOException("Cookie player admission changed");
        MethodNode cleanup = node.methods.stream().filter(m -> m.name.equals("g9")
                && m.desc.equals("(Ljava/lang/String;)V")).findFirst()
                .orElseThrow(() -> new IOException("Cookie cleanup contract unavailable"));
        // The payload calls this deletion-only helper after obtaining a download URL.
        // Retain the saved/reused cloud item in explicit Cookie sessions. No provider
        // response is invented, and transfer, membership and download methods stay intact.
        cleanup.instructions.clear();
        cleanup.tryCatchBlocks.clear();
        if (cleanup.localVariables != null) cleanup.localVariables.clear();
        cleanup.instructions.add(new InsnNode(Opcodes.RETURN));
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        node.accept(writer);
        return writer.toByteArray();
    }

    private static byte[] adaptPlayer(byte[] bytes) throws IOException {
        if (!"0709b6b39c89afbb419d5b0196991f69867d1dae19964ce61af47f37d74c4aea".equals(digest(bytes)))
            throw new IOException("Cookie spider revision unsupported");
        ClassNode node = new ClassNode();
        new ClassReader(bytes).accept(node, 0);
        MethodNode player = node.methods.stream().filter(m -> m.name.equals("playerContent")
                && m.desc.equals("(Ljava/lang/String;Ljava/lang/String;Ljava/util/List;)Ljava/lang/String;")).findFirst()
                .orElseThrow(() -> new IOException("Cookie spider contract unavailable"));
        org.objectweb.asm.tree.InsnList admission = new org.objectweb.asm.tree.InsnList();
        admission.add(new VarInsnNode(Opcodes.ALOAD, 0));
        admission.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "com/fongmi/companion/CloudQuarkCookieAdapter",
                "requirePlayer", "(Ljava/lang/Object;)V", false));
        // Before the payload's catch-all: an invalid explicit Cookie must remain an actionable error.
        player.instructions.insert(admission);
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        node.accept(writer);
        return writer.toByteArray();
    }

    public static void requirePlayer(Object spider) {
        try {
            Object login = spider.getClass().getClassLoader().loadClass("com.github.catvod.spider.merge.J")
                    .getMethod("g1").invoke(null);
            authenticate(login);
        } catch (ReflectiveOperationException error) { throw failure(); }
    }

    public static String verifiedCookie(Object login) {
        authenticate(login);
        try { return (String) login.getClass().getField("W").get(login); }
        catch (ReflectiveOperationException error) { throw failure(); }
    }

    /** Called only by the version-pinned explicit-session payload. No ticket is manufactured. */
    public static boolean authenticate(Object login) {
        Session session = SESSIONS.get(login.getClass().getClassLoader());
        if (session == null || !session.active) throw failure();
        synchronized (session.requests) {
            if (!session.active || session.failed || Thread.currentThread().isInterrupted()) throw failure();
            try {
                Class<?> type = login.getClass();
                String accepted = (String) type.getField("W").get(login);
                String candidate = complete(accepted) ? accepted : session.input;
                if (!complete(candidate)) throw failure();
                // The payload's refresh matcher consumes the terminating delimiter.
                if (!candidate.endsWith(";")) candidate += ";";
                boolean verified = Boolean.TRUE.equals(type.getMethod("H", String.class).invoke(login, candidate));
                if (!verified || !session.active || Thread.currentThread().isInterrupted()) throw failure();
                String refreshed = requestCookie((String) type.getField("W").get(login));
                if (!complete(refreshed)) throw failure();
                type.getField("W").set(login, refreshed);
                Method save = type.getDeclaredMethod("cp", String.class);
                save.setAccessible(true);
                save.invoke(login, refreshed);
                return true;
            } catch (Exception error) {
                session.failed = true;
                // Payload exceptions can contain credentials and request URLs.
                throw failure();
            }
        }
    }

    static void close(ClassLoader loader) {
        Session session = SESSIONS.get(loader);
        if (session == null) return;
        session.active = false;
        session.input = null;
        try { session.preferences.close(); }
        catch (Exception ignored) { /* Storage scope close only revokes writes. */ }
    }

    private static IllegalStateException failure() {
        return new IllegalStateException("夸克 Cookie 验证失败、凭据不完整或会话已结束");
    }

    private static String requestCookie(String value) {
        java.util.List<String> pairs = new java.util.ArrayList<>();
        for (String part : value.split(";")) {
            String pair = part.trim();
            String name = pair.split("=", 2)[0].toLowerCase(java.util.Locale.ROOT);
            if (java.util.Set.of("path", "domain", "expires", "max-age", "secure", "httponly",
                    "samesite", "priority", "partitioned").contains(name) || !pair.contains("=")) continue;
            pairs.add(pair);
        }
        return String.join("; ", pairs) + ";";
    }

    private static String digest(byte[] bytes) {
        try { return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes)); }
        catch (java.security.NoSuchAlgorithmException impossible) { throw new AssertionError(impossible); }
    }

    private static final class Session {
        final Object requests = new Object();
        final AutoCloseable preferences;
        volatile String input;
        volatile boolean active = true;
        volatile boolean failed;
        Session(String input, AutoCloseable preferences) { this.input = input; this.preferences = preferences; }
    }
}
