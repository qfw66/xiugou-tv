package com.fongmi.companion;

import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

import java.io.IOException;
import java.net.URI;
import java.net.URL;
import java.net.URLClassLoader;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.jar.JarFile;
import java.util.regex.Pattern;

/** Recognizes the PG Quark route whose DownloadProxyServer is a conversion stub. No network I/O. */
final class PgPlaybackRoute {
    private static final String DOWNLOADER = "com/github/catvod/parser/merge/T/g";
    private static final String SERVE = "(Lcom/github/catvod/parser/merge/L0/i;)Lcom/github/catvod/parser/merge/L0/o;";
    private static final String DEFERRED = "d2j: unsupported PG method L" + DOWNLOADER + ";->p" + SERVE;
    private static final Pattern WRAPPER = Pattern.compile(
            "/p/32/null/(?:262144|524288)/([A-Za-z0-9_-]+={0,2})/[^/]+(?i:\\.mkv)");
    private static final int MAX_ADDRESS = 16 * 1024;
    private static final int MAX_CLASS = 512 * 1024;
    private static final String STUB_ERROR = "PG 原画下载代理未转换成功，无法提供视频流";
    private static final String CONTROL_ERROR = "PG 下载入口返回的是控制指令，不是视频流";

    private PgPlaybackRoute() {}

    /** Don't give a known broken player route to mpv; leave the payload's internal dwnz protocol alone. */
    static String check(String result, ClassLoader loader) {
        if (result == null || loader == null || !result.contains("127.0.0.1:")) return result;
        int port = GuardProxyServer.portOf(loader);
        if (port <= 0) return result;
        Object decoded;
        try {
            decoded = JsonCodec.parse(result);
        } catch (RuntimeException invalid) {
            decoded = result;
        }
        if (decoded instanceof String address) {
            rejectIfBroken(address.strip(), port, loader);
            return result;
        }
        if (!(decoded instanceof Map<?, ?> json)) return result;
        Object url = json.get("url");
        if (url instanceof String address) {
            rejectIfBroken(address.strip(), port, loader);
            return result;
        }
        Map<?, ?> group = url instanceof Map<?, ?> map ? map : null;
        Object entries = group == null ? url : group.get("values");
        if (!(entries instanceof List<?> options)) return result;
        var kept = new ArrayList<>(options.size());
        int defaultIndex = group != null && group.get("position") instanceof Long index ? index.intValue() : 0;
        int remappedIndex = 0;
        boolean ownedAlternative = false;
        boolean unownedAlternative = false;
        String firstRefusal = null;
        for (int i = 0; i < options.size(); i++) {
            Object option = options.get(i);
            Object value = group == null ? option : option instanceof Map<?, ?> entry ? entry.get("v") : null;
            String address = value instanceof String text ? text.strip() : "";
            String reason = refusal(address, port);
            if (reason != null) {
                if (firstRefusal == null) firstRefusal = reason;
                // A flat list may have a label immediately before the URL (or URLs alone).
                if (group == null && i > 0 && options.get(i - 1) instanceof String label && !label.contains("://")) {
                    kept.remove(kept.size() - 1);
                }
                continue;
            }
            if (address.contains("://")) {
                if (isOwnedAlternative(address, port)) ownedAlternative = true;
                else unownedAlternative = true;
            }
            if (defaultIndex == i) remappedIndex = kept.size();
            kept.add(option);
        }
        if (firstRefusal == null || !hasDeferredDownloader(loader)) return result;
        if (!ownedAlternative || unownedAlternative) fail(firstRefusal);
        Object filtered = kept;
        if (group != null) {
            var updated = new LinkedHashMap<Object, Object>(group);
            updated.put("values", kept);
            updated.put("position", remappedIndex);
            filtered = updated;
        }
        var updated = new LinkedHashMap<Object, Object>(json);
        updated.put("url", filtered);
        return JsonCodec.stringify(updated);
    }

    private static void rejectIfBroken(String address, int port, ClassLoader loader) {
        String reason = refusal(address, port);
        if (reason != null && hasDeferredDownloader(loader)) fail(reason);
    }

    private static boolean isOwnedAlternative(String address, int port) {
        try {
            URI uri = URI.create(address);
            if (!ipv4At(uri, port)) return false;
            String path = uri.getRawPath();
            return "/proxy".equals(path) && uri.getRawQuery() != null
                    || path.startsWith(GuardProxyServer.TOKEN_PREFIX) && uri.getRawQuery() == null;
        } catch (IllegalArgumentException invalid) {
            return false;
        }
    }

    static final class Unavailable extends IllegalStateException {
        static final String USER_MESSAGE = "PG 夸克原画暂不可用，请切换到其他线路";

        private Unavailable(String reason) { super(reason); }
    }

    private static void fail(String reason) {
        ParseStage.fail(ParseStage.PROXY, reason);
        throw new Unavailable(reason);
    }

    private static String refusal(String address, int port) {
        if (address.length() > MAX_ADDRESS) return null;
        try {
            URI uri = URI.create(address);
            if (ipv4At(uri, 10079) && uri.getRawQuery() == null) {
                var path = WRAPPER.matcher(uri.getRawPath());
                if (!path.matches()) return null;
                URI nested = URI.create(decodeToken(path.group(1)));
                return ipv4At(nested, port) && "/proxy".equals(nested.getRawPath())
                        && isQuarkControl(nested.getRawQuery()) ? STUB_ERROR : null;
            }
            if (!ipv4At(uri, port)) return null;
            String path = uri.getRawPath();
            String query = "/proxy".equals(path) ? uri.getRawQuery() : null;
            if (query == null && uri.getRawQuery() == null && path.startsWith(GuardProxyServer.TOKEN_PREFIX)) {
                query = decodeToken(path.substring(GuardProxyServer.TOKEN_PREFIX.length()));
            }
            return isQuarkControl(query) ? CONTROL_ERROR : null;
        } catch (IllegalArgumentException invalid) {
            return null;
        }
    }

    private static boolean ipv4At(URI uri, int port) {
        return "http".equals(uri.getScheme()) && ("127.0.0.1:" + port).equals(uri.getRawAuthority())
                && uri.getRawFragment() == null;
    }

    private static String decodeToken(String value) {
        return new String(Base64.getUrlDecoder().decode(value), StandardCharsets.UTF_8);
    }

    private static boolean isQuarkControl(String query) {
        if (query == null) return false;
        Map<String, String> params = new HashMap<>();
        for (String pair : query.split("&", -1)) {
            int eq = pair.indexOf('=');
            if (eq <= 0) return false;
            String name = URLDecoder.decode(pair.substring(0, eq), StandardCharsets.UTF_8);
            String value = URLDecoder.decode(pair.substring(eq + 1), StandardCharsets.UTF_8);
            if (params.putIfAbsent(name, value) != null) return false;
        }
        return "quark".equals(params.get("do")) && "dwnz".equals(params.get("type"))
                && !params.getOrDefault("file_id", "").isBlank() && !params.getOrDefault("share_id", "").isBlank()
                && !params.containsKey("url");
    }

    /** Inspect only the local loader archive, not a remote resource or a live proxy. No payload class is initialized. */
    private static boolean hasDeferredDownloader(ClassLoader loader) {
        if (!(loader instanceof URLClassLoader local)) return false;
        URL[] urls = local.getURLs();
        if (urls.length != 1 || !"file".equals(urls[0].getProtocol())) return false;
        try (JarFile jar = new JarFile(Path.of(urls[0].toURI()).toFile(), false)) {
            var entry = jar.getJarEntry(DOWNLOADER + ".class");
            if (entry == null || entry.getSize() <= 0 || entry.getSize() > MAX_CLASS) return false;
            try (var input = jar.getInputStream(entry)) {
                byte[] bytes = input.readNBytes(MAX_CLASS + 1);
                if (bytes.length > MAX_CLASS) return false;
                ClassReader reader = new ClassReader(bytes);
                if (!DOWNLOADER.equals(reader.getClassName())) return false;
                boolean[] deferred = {false};
                reader.accept(new ClassVisitor(Opcodes.ASM9) {
                    @Override public MethodVisitor visitMethod(int access, String name, String descriptor,
                            String signature, String[] exceptions) {
                        if (!"p".equals(name) || !SERVE.equals(descriptor)) return null;
                        return new MethodVisitor(Opcodes.ASM9) {
                            @Override public void visitLdcInsn(Object value) {
                                if (DEFERRED.equals(value)) deferred[0] = true;
                            }
                        };
                    }
                }, ClassReader.SKIP_DEBUG | ClassReader.SKIP_FRAMES);
                return deferred[0];
            }
        } catch (IOException | java.net.URISyntaxException | RuntimeException unreadable) {
            return false;
        }
    }
}
