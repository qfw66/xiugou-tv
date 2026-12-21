package com.fongmi.companion.hardshell;

import com.fongmi.companion.ipc.ChildJvm;
import com.fongmi.companion.ipc.LineProcess;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Base64;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * 通用 ARM64 原生库动态桥接服务：面向任意携带 ARM64 ELF `.so` 的未知站源 JAR。
 * 专用壳（Fish / Wuyi / aowu / Guard）仍走各自既有通道；其余携带 ARM64 `.so` 的载荷自动归口此处，
 * 按 ClassLoader 隔离独立 unidbg 子进程生命周期。
 */
public final class DynamicNativeService {
    static final String FRAME = "\u0001DN\u0002";
    private static final int MAX_LIBRARY_BYTES = 16 * 1024 * 1024;
    private static final int MAX_REQUEST_LEN = 4 * 1024 * 1024;

    private static final Set<String> DEDICATED_SO_NAMES = Set.of(
            "fishguard-v8.so", "fishguard-v7.so",
            "wuyiguard-v8.so", "wuyiguard-v7.so",
            "awenc-v8.so", "awenc-v7.so", "awdm-v8.so", "awdm-v7.so",
            "ftyguard_v8.so", "ftyguard_v7.so",
            "wexguard_v8.so", "wexguard_v7.so"
    );

    private static final Map<ClassLoader, Session> SESSIONS = new IdentityHashMap<>();
    private static final StackWalker CALLERS = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE);

    private DynamicNativeService() {}

    /** 检查载荷是否包含通用 ARM64 ELF `.so`（排除已由专用壳接管的 `.so`）。 */
    public static boolean isDedicatedSo(String entryName) {
        if (entryName == null) return false;
        String base = entryName.replace('\\', '/');
        int slash = base.lastIndexOf('/');
        if (slash >= 0) base = base.substring(slash + 1);
        return DEDICATED_SO_NAMES.contains(base.toLowerCase(Locale.ROOT));
    }

    public static List<String> discoverGenericArm64Entries(File payload) throws IOException {
        List<String> found = new ArrayList<>();
        if (payload == null || !payload.isFile()) return found;
        try (ZipFile zip = new ZipFile(payload)) {
            var entries = zip.entries();
            while (entries.hasMoreElements()) {
                ZipEntry entry = entries.nextElement();
                if (entry.isDirectory()) continue;
                String name = entry.getName();
                if (!name.toLowerCase(Locale.ROOT).endsWith(".so") || isDedicatedSo(name)) continue;
                if (entry.getSize() > MAX_LIBRARY_BYTES) continue;
                byte[] header;
                try (InputStream in = zip.getInputStream(entry)) {
                    header = in.readNBytes(64);
                }
                if (NativeCompatibility.isArm64Elf(header)) {
                    found.add(name);
                }
            }
        }
        return found;
    }

    public static boolean remember(ClassLoader loader, File payload) throws IOException {
        if (loader == null || payload == null || !payload.isFile()) return false;
        List<String> libraries = discoverGenericArm64Entries(payload);
        if (libraries.isEmpty()) return false;
        String identity = FishNativeService.sha256(payload);
        Session next = new Session(payload.getAbsoluteFile(), identity, libraries);
        Session previous;
        synchronized (SESSIONS) {
            previous = SESSIONS.put(loader, next);
        }
        if (previous != null) previous.close();
        System.out.println("[DynamicNative] 已登记通用 ARM64 原生载荷 " + payload.getName() + " libraries=" + libraries);
        return true;
    }

    public static boolean supports(ClassLoader loader) {
        synchronized (SESSIONS) {
            return SESSIONS.containsKey(loader);
        }
    }

    public static void release(ClassLoader loader) {
        Session session;
        synchronized (SESSIONS) {
            session = SESSIONS.remove(loader);
        }
        if (session != null) session.close();
    }

    private static Session callerSession() {
        return CALLERS.walk(frames -> frames
                .map(frame -> frame.getDeclaringClass().getClassLoader())
                .map(loader -> {
                    synchronized (SESSIONS) {
                        return SESSIONS.get(loader);
                    }
                })
                .filter(java.util.Objects::nonNull)
                .findFirst()
                .orElse(null));
    }

    /** 载荷调用 System.load(path) 的动态拦截入口；非 ARM64 载荷自动退回 JVM 原生 System.load。 */
    public static void load(String path) {
        Session session = callerSession();
        if (session == null) {
            System.load(path);
            return;
        }
        if (path == null || path.isEmpty()) {
            throw new UnsatisfiedLinkError("DynamicNative.load path is empty");
        }
        File file = new File(path);
        if (file.isFile()) {
            try {
                byte[] header;
                try (InputStream in = Files.newInputStream(file.toPath())) {
                    header = in.readNBytes(64);
                }
                if (!NativeCompatibility.isArm64Elf(header)) {
                    // 非 Android ARM64 ELF（例如宿主平台 DLL），退回宿主加载。
                    System.load(path);
                    return;
                }
                session.loadFile(file.getAbsolutePath());
                return;
            } catch (IOException e) {
                throw new UnsatisfiedLinkError("DynamicNative load failed: " + e.getMessage());
            }
        }
        // 载荷传入的可能是 Android 风格路径，按文件名匹配包内 ARM64 .so。
        String name = new File(path).getName();
        try {
            session.loadLibrary(name);
        } catch (IOException e) {
            throw new UnsatisfiedLinkError("DynamicNative load failed: " + e.getMessage());
        }
    }

    /** 载荷调用 System.loadLibrary(libName) 的动态拦截入口。 */
    public static void loadLibrary(String libName) {
        Session session = callerSession();
        if (session == null) {
            System.loadLibrary(libName);
            return;
        }
        try {
            session.loadLibrary(libName);
        } catch (IOException e) {
            throw new UnsatisfiedLinkError("DynamicNative loadLibrary(" + libName + ") failed: " + e.getMessage());
        }
    }

    /** ASM 动态改写后的任意 native 方法转发入口。 */
    public static Object nativeCall(String classInternalName, String signature, boolean isStatic, Object... args) {
        Session session = callerSession();
        if (session == null) {
            throw new UnsatisfiedLinkError("DynamicNative 未绑定载荷: " + classInternalName + "." + signature);
        }
        try {
            return session.call(classInternalName, signature, isStatic, args == null ? new Object[0] : args);
        } catch (IOException e) {
            throw new IllegalStateException("DynamicNative 调用失败 " + classInternalName + "." + signature + ": " + e.getMessage(), e);
        }
    }

    static final class Session {
        final File payload;
        final String identity;
        final List<String> libraries;
        final String instance = UUID.randomUUID().toString();
        volatile LineProcess channel;
        volatile boolean closed;

        Session(File payload, String identity, List<String> libraries) {
            this.payload = payload;
            this.identity = identity;
            this.libraries = List.copyOf(libraries);
        }

        synchronized void loadFile(String absPath) throws IOException {
            exchange("LOAD_FILE\t" + b64(absPath.getBytes(StandardCharsets.UTF_8)));
        }

        synchronized void loadLibrary(String name) throws IOException {
            exchange("LOAD_LIB\t" + b64((name == null ? "" : name).getBytes(StandardCharsets.UTF_8)));
        }

        synchronized Object call(String classInternalName, String signature, boolean isStatic, Object[] args) throws IOException {
            StringBuilder req = new StringBuilder("CALL\t")
                    .append(classInternalName).append('\t')
                    .append(isStatic ? 'S' : 'I').append('\t')
                    .append(signature);
            for (Object arg : args) {
                req.append('\t');
                if (arg == null) req.append('N');
                else if (arg instanceof String s) req.append('S').append(b64(s.getBytes(StandardCharsets.UTF_8)));
                else if (arg instanceof byte[] b) req.append('B').append(b64(b));
                else if (arg instanceof Integer i) req.append('I').append(i);
                else if (arg instanceof Long l) req.append('J').append(l);
                else if (arg instanceof Boolean z) req.append('Z').append(z);
                else if (arg instanceof Byte b) req.append("b").append(b);
                else if (arg instanceof Short s) req.append("s").append(s);
                else if (arg instanceof Character c) req.append("c").append((int) c);
                else if (arg instanceof Float f) req.append('F').append(Float.floatToRawIntBits(f));
                else if (arg instanceof Double d) req.append('D').append(Double.doubleToRawLongBits(d));
                else if (arg instanceof int[] ia) req.append('i').append(encodeIntArray(ia));
                else if (arg instanceof String[] sa) req.append('A').append(encodeStringArray(sa));
                else if (arg instanceof android.content.Context) req.append('C');
                else throw new IOException("DynamicNative 不支持参数类型: " + arg.getClass().getName());
            }
            if (req.length() > MAX_REQUEST_LEN) throw new IOException("DynamicNative 参数过长");
            return exchange(req.toString());
        }

        private Object exchange(String request) throws IOException {
            if (closed) throw new IOException("DynamicNative 会话已关闭");
            try {
                start();
                LineProcess active = channel;
                if (closed || active == null) throw new IOException("DynamicNative 服务已取消");
                active.send(request);
                String reply = readFrame(active, 20_000);
                if (closed) throw new IOException("DynamicNative 服务已取消");
                if (reply == null) {
                    stop();
                    throw new IOException(active.isAlive() ? "DynamicNative 调用超时" : "DynamicNative 子进程退出");
                }
                if (reply.startsWith("ERR")) {
                    String detail = reply.length() > 4
                            ? new String(Base64.getDecoder().decode(reply.substring(4)), StandardCharsets.UTF_8)
                            : "";
                    throw new IOException("原生方法执行失败" + (detail.isEmpty() ? "" : ": " + detail));
                }
                return decodeReply(reply);
            } catch (InterruptedException interrupted) {
                stop();
                Thread.currentThread().interrupt();
                throw new IOException("DynamicNative 调用被中断");
            }
        }

        private void start() throws IOException, InterruptedException {
            LineProcess active = channel;
            if (active != null && active.isAlive()) return;
            stop();
            File dist = NativeProvisioner.distDir();
            File self = NativeProvisioner.selfClasspath();
            File libs = new File(dist, "lib-unidbg");
            if (self == null || !libs.isDirectory()) {
                throw new IOException("DynamicNative 缺少随包 lib-unidbg 依赖");
            }
            List<String> command = ChildJvm.command("-Xverify:all", "-Xmx512m", "-Dfile.encoding=UTF-8", "-cp");
            command.add(self.getAbsolutePath() + File.pathSeparator + new File(libs, "*").getAbsolutePath());
            command.add("com.fongmi.companion.hardshell.DynamicNativeMain");
            command.add(payload.getAbsolutePath());
            command.add(identity);
            File state = new File(new File(System.getProperty("java.io.tmpdir", "."), "dynamic-native"), instance);
            Files.createDirectories(state.toPath());
            command.add(state.getAbsolutePath());
            File log = new File(new File(System.getProperty("user.home", "."), ".xiugou_tv_companion"),
                    "dynamic-native-" + identity.substring(0, 16) + "-" + instance + ".log");
            Files.createDirectories(log.getParentFile().toPath());
            ProcessBuilder builder = new ProcessBuilder(command).redirectError(ProcessBuilder.Redirect.to(log));
            builder.environment().keySet().removeAll(List.of("JAVA_TOOL_OPTIONS", "_JAVA_OPTIONS", "JDK_JAVA_OPTIONS", "CLASSPATH"));
            LineProcess started = LineProcess.start(builder, "dynamic-native");
            channel = started;
            if (closed) {
                stop();
                throw new IOException("DynamicNative 已取消");
            }
            if (!"READY".equals(readFrame(started, 60_000))) {
                stop();
                throw new IOException("DynamicNative 启动失败，日志见 " + log.getName());
            }
            System.out.println("[DynamicNative] 原生调用就绪 " + identity.substring(0, 16));
        }

        private Object decodeReply(String reply) throws IOException {
            if (!reply.startsWith("OK\t") || reply.length() < 4) {
                throw new IOException("DynamicNative 响应无效");
            }
            char kind = reply.charAt(3);
            String value = reply.substring(4);
            return switch (kind) {
                case 'V', 'N' -> null;
                case 'I' -> Integer.parseInt(value);
                case 'J' -> Long.parseLong(value);
                case 'Z' -> Boolean.parseBoolean(value);
                case 'b' -> Byte.parseByte(value);
                case 's' -> Short.parseShort(value);
                case 'c' -> (char) Integer.parseInt(value);
                case 'F' -> Float.intBitsToFloat(Integer.parseInt(value));
                case 'D' -> Double.longBitsToDouble(Long.parseLong(value));
                case 'B' -> Base64.getDecoder().decode(value);
                case 'S' -> new String(Base64.getDecoder().decode(value), StandardCharsets.UTF_8);
                case 'i' -> decodeIntArray(value);
                case 'A' -> decodeStringArray(value);
                default -> throw new IOException("DynamicNative 不支持响应类型: " + kind);
            };
        }

        private void stop() {
            LineProcess old = channel;
            channel = null;
            if (old != null) old.close();
        }

        void close() {
            closed = true;
            stop();
        }
    }

    private static String encodeIntArray(int[] arr) {
        if (arr.length == 0) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < arr.length; i++) {
            if (i > 0) sb.append(',');
            sb.append(arr[i]);
        }
        return sb.toString();
    }

    private static int[] decodeIntArray(String value) {
        if (value.isEmpty()) return new int[0];
        String[] parts = value.split(",", -1);
        int[] out = new int[parts.length];
        for (int i = 0; i < parts.length; i++) out[i] = Integer.parseInt(parts[i]);
        return out;
    }

    private static String encodeStringArray(String[] arr) {
        if (arr.length == 0) return "";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < arr.length; i++) {
            if (i > 0) sb.append(',');
            sb.append(arr[i] == null ? "~" : b64(arr[i].getBytes(StandardCharsets.UTF_8)));
        }
        return sb.toString();
    }

    private static String[] decodeStringArray(String value) {
        if (value.isEmpty()) return new String[0];
        String[] parts = value.split(",", -1);
        for (int i = 0; i < parts.length; i++) {
            parts[i] = "~".equals(parts[i]) ? null
                    : new String(Base64.getDecoder().decode(parts[i]), StandardCharsets.UTF_8);
        }
        return parts;
    }

    private static String b64(byte[] bytes) {
        return Base64.getEncoder().encodeToString(bytes);
    }

    private static String readFrame(LineProcess channel, long timeoutMs) throws InterruptedException {
        long deadline = System.nanoTime() + timeoutMs * 1_000_000L;
        while (true) {
            long remaining = (deadline - System.nanoTime()) / 1_000_000L;
            if (remaining <= 0) return null;
            String line = channel.readLine(remaining);
            if (line == null) return null;
            int marker = line.lastIndexOf(FRAME);
            if (marker >= 0) return line.substring(marker + FRAME.length());
        }
    }

    static {
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            List<Session> all;
            synchronized (SESSIONS) {
                all = new ArrayList<>(SESSIONS.values());
                SESSIONS.clear();
            }
            for (Session session : all) session.close();
        }, "dynamic-native-shutdown"));
    }
}
