package com.fongmi.companion.hardshell;

import java.io.File;
import java.io.IOException;
import java.util.IdentityHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Properties;
import java.util.zip.ZipFile;

/** 将已验证的 Wuyi 载荷与独立 ARM64 会话绑定。 */
public final class WuyiNativeService {
    public static final String NATIVE_CLASS = "com.github.catvod.utils.WuyiNative";
    static final String LIBRARY_NAME = "wuyiGuard-v8.so";
    private static final String LIBRARY = "assets/" + LIBRARY_NAME;
    private static final String MANIFEST = "assets/wuyiGuard.md5";
    private static final int MAX_LIBRARY_SIZE = 8 * 1024 * 1024;
    private static final Map<ClassLoader, Binding> SESSIONS = new IdentityHashMap<>();
    private static final StackWalker CALLERS = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE);

    private WuyiNativeService() {}

    /** 在转换 dex 前拒绝未知 Wuyi 版本；其他插件与非 Windows 系统不走此分支。 */
    public static boolean verifyWindowsPayload(File payload) throws IOException {
        if (!System.getProperty("os.name", "").toLowerCase(Locale.ROOT).startsWith("windows")) return false;
        try (ZipFile zip = new ZipFile(payload)) {
            if (zip.getEntry(LIBRARY) == null && zip.getEntry(MANIFEST) == null
                    && zip.getEntry("assets/wuyiGuard-v7.so") == null
                    && zip.getEntry(NATIVE_CLASS.replace('.', '/') + ".class") == null) return false;
        }
        verifiedLibrary(payload, FishNativeService.sha256(payload));
        return true;
    }

    static FishNativeService.VerifiedLibrary verifiedLibrary(File payload, String identity) throws IOException {
        try {
            if (identity == null || identity.isEmpty() || !identity.equals(FishNativeService.sha256(payload))) {
                throw new UnsupportedVersion();
            }
            try (ZipFile zip = new ZipFile(payload)) {
                var library = zip.getEntry(LIBRARY);
                var manifest = zip.getEntry(MANIFEST);
                if (library == null || manifest == null) throw new UnsupportedVersion();
                byte[] bytes;
                try (var in = zip.getInputStream(library)) { bytes = in.readNBytes(MAX_LIBRARY_SIZE + 1); }
                if (bytes.length > MAX_LIBRARY_SIZE || !NativeCompatibility.isArm64Elf(bytes)) {
                    throw new UnsupportedVersion();
                }
                String digest = FishNativeService.hash(bytes, "SHA-256");
                if (NativeCompatibility.isDenied(identity, digest, false)) {
                    throw new UnsupportedVersion();
                }
                Properties properties = new Properties();
                try (var in = zip.getInputStream(manifest)) { properties.load(in); }
                if (!FishNativeService.hash(bytes, "MD5").equalsIgnoreCase(properties.getProperty("arm64-v8a", ""))) {
                    throw new UnsupportedVersion();
                }
                return new FishNativeService.VerifiedLibrary(bytes, digest);
            }
        } catch (UnsupportedVersion unsupported) {
            throw unsupported;
        } catch (IOException | IllegalArgumentException invalid) {
            throw new UnsupportedVersion(invalid);
        }
    }

    public static final class UnsupportedVersion extends IOException {
        private UnsupportedVersion() { this(null); }
        private UnsupportedVersion(Throwable cause) {
            super("此站点插件依赖 Android ARM 原生库（Wuyi），Windows 尚不支持", cause);
        }
    }

    public static void remember(ClassLoader loader, File payload) throws IOException {
        String identity = FishNativeService.sha256(payload);
        var library = verifiedLibrary(payload, identity);
        Binding next = new Binding(new FishNativeService.Session(payload.getAbsoluteFile(), identity,
                library.digest(), FishNativeService.Family.WUYI));
        Binding previous;
        synchronized (SESSIONS) { previous = SESSIONS.put(Objects.requireNonNull(loader), next); }
        if (previous != null) previous.session.close();
    }

    public static boolean supports(ClassLoader loader) {
        synchronized (SESSIONS) { return SESSIONS.containsKey(loader); }
    }

    public static void release(ClassLoader loader) {
        Binding binding;
        synchronized (SESSIONS) { binding = SESSIONS.remove(loader); }
        if (binding != null) binding.session.close();
    }

    private static Binding callerBinding() {
        return CALLERS.walk(frames -> frames.map(frame -> frame.getDeclaringClass().getClassLoader()).map(loader -> {
            synchronized (SESSIONS) { return SESSIONS.get(loader); }
        }).filter(Objects::nonNull).findFirst().orElseThrow(() -> new IllegalStateException("Wuyi 原生调用没有绑定载荷")));
    }

    public static void load(String path, boolean register) {
        if (path == null || path.isEmpty()) throw new IllegalArgumentException("Wuyi 原生库路径为空");
        Binding binding = callerBinding();
        synchronized (binding.session) {
            if (register && binding.registeredPath != null && !binding.registeredPath.equals(path)) {
                throw new IllegalStateException("Wuyi 原生会话已绑定其他库路径");
            }
            try {
                File library = new File(path);
                if (!library.isFile() || !library.canRead() || library.length() > MAX_LIBRARY_SIZE
                        || !binding.session.libraryDigest.equals(FishNativeService.sha256(library))) {
                    throw new IOException("Wuyi 请求的原生库与当前载荷不符");
                }
                requireReadOnly(library);
                binding.session.ensureStarted();
                binding.loaded = true;
                if (register) {
                    binding.registeredPath = path;
                    binding.session.call("register()V");
                }
            } catch (IOException failure) {
                throw new IllegalStateException(failure.getMessage(), failure);
            }
        }
    }

    public static void requireReadOnly(File file) {
        if (file == null || !file.isFile() || !file.canRead()) throw new IllegalStateException("Wuyi 原生库须为可读文件");
        if ((file.canWrite() && !file.setReadOnly()) || file.canWrite()) {
            throw new IllegalStateException("Wuyi 原生库须为只读文件");
        }
    }

    public static Object nativeCall(String signature, Object... args) {
        Binding binding = callerBinding();
        synchronized (binding.session) {
            if (!binding.loaded) throw new IllegalStateException("Wuyi 原生库尚未加载");
            try { return binding.session.call(signature, args); }
            catch (IOException failure) { throw new IllegalStateException(failure.getMessage(), failure); }
        }
    }

    private static final class Binding {
        final FishNativeService.Session session;
        boolean loaded;
        String registeredPath;

        Binding(FishNativeService.Session session) { this.session = session; }
    }

    static {
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            ClassLoader[] loaders;
            synchronized (SESSIONS) { loaders = SESSIONS.keySet().toArray(ClassLoader[]::new); }
            for (ClassLoader loader : loaders) release(loader);
        }, "wuyi-native-shutdown"));
    }
}
