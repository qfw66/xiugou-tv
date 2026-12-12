package com.fongmi.companion;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.net.URLClassLoader;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Base64;
import java.util.Collections;
import java.util.HexFormat;
import java.util.Map;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.regex.Pattern;

/** Read-only preview for the verified Push provider and its own persisted Cookie getter. */
final class QuarkPreviewAdapter {
    private static final String HEADERS = "com.github.catvod.spider.merge.s0.a";
    private static final Map<String, String> CONTRACT = Map.of(
            "com.github.catvod.spider.Push", "2f08472c8cd7c4d17025a7df6b17b0fba64b3c7d0722ab2ccc92584b5bd259df",
            HEADERS, "c75f3be0790846ca2d2ff0ddaacfeb8ef9365b4adabbdfa0bdf14d46e5ebd444",
            "com.github.catvod.spider.merge.y0.e", "b8fdf6e7b6ffc3708ef696b49172cbe01e9bf5051c6f4395e5a467d663ffdd62",
            "com.github.catvod.spider.merge.e0.l", "5b768980bd9d04746faa2714e889d99729a0d0712b48bda263f739d96410c9b0");
    private static final Map<ClassLoader, Boolean> VERIFIED = Collections.synchronizedMap(new WeakHashMap<>());
    private static final Pattern VIDEO = Pattern.compile("(?i).+\\.(?:mp4|mkv|avi|mov|wmv|flv|m4v|ts|m2ts|webm|mpg|mpeg)$");

    private QuarkPreviewAdapter() {}

    static String tryPlay(String api, String flag, String handle, ClassLoader owner, QuarkPreviewProxy previews) throws IOException {
        if (!Set.of("csp_PushGuard", "csp_Push").contains(api)) return null;
        if (flag == null || !flag.contains("夸克")) {
            System.out.println("[QuarkPreview] stage=unsupported-line");
            return null;
        }
        String file = fileId(handle);
        if (file == null) {
            System.out.println("[QuarkPreview] stage=unsupported-handle");
            return null;
        }
        if (owner == null || !verified(owner)) {
            System.out.println("[QuarkPreview] stage=unsupported-payload");
            return null;
        }
        Map<?, ?> headers;
        try {
            Object value = Class.forName(HEADERS, true, owner).getMethod("s").invoke(null);
            if (!(value instanceof Map<?, ?> map)) return null;
            headers = map;
        } catch (ReflectiveOperationException | LinkageError | RuntimeException unavailable) {
            throw new IOException("无法读取当前站源的夸克登录态，请重新登录");
        }
        Object cookie = headers.get("Cookie"), agent = headers.get("User-Agent");
        if (!(cookie instanceof String value) || !(agent instanceof String ua)) {
            System.out.println("[QuarkPreview] stage=missing-headers");
            return null;
        }
        String result = previews.play(file, value, ua);
        if (result == null) System.out.println("[QuarkPreview] stage=no-preview-lines");
        return result;
    }

    static String fileId(String handle) {
        if (handle == null || handle.length() > 32 * 1024) return null;
        try {
            var route = new JSONObject(new String(Base64.getDecoder().decode(handle), StandardCharsets.UTF_8));
            if (!"quark".equals(route.optString("a")) || !(route.opt("b") instanceof String nested)) return null;
            var file = new JSONObject(nested);
            String id = file.optString("a"), name = file.optString("e");
            if (!id.matches("[a-fA-F0-9]{32}") || !file.optString("c").matches("[a-zA-Z0-9]{12}")
                    || !VIDEO.matcher(name).matches()) return null;
            return id;
        } catch (JSONException | IllegalArgumentException malformed) {
            return null;
        }
    }

    static boolean verified(ClassLoader owner) {
        if (!(owner instanceof URLClassLoader payload)) return false;
        synchronized (VERIFIED) {
            return VERIFIED.computeIfAbsent(owner, loader -> {
                try {
                    for (var entry : CONTRACT.entrySet()) {
                        Class<?> type = Class.forName(entry.getKey(), false, loader);
                        if (type.getClassLoader() != loader) {
                            System.out.println("[QuarkPreview] stage=contract-owner class=" + entry.getKey());
                            return false;
                        }
                        var resource = payload.findResource(entry.getKey().replace('.', '/') + ".class");
                        try (var stream = resource == null ? null : resource.openStream()) {
                            String digest = stream == null ? "missing" : HexFormat.of().formatHex(
                                    MessageDigest.getInstance("SHA-256").digest(stream.readAllBytes()));
                            if (!entry.getValue().equals(digest)) {
                                System.out.println("[QuarkPreview] stage=contract-digest class=" + entry.getKey() + " sha256=" + digest);
                                return false;
                            }
                        }
                    }
                    return true;
                } catch (Exception | LinkageError unsupported) {
                    System.out.println("[QuarkPreview] stage=contract-unavailable");
                    return false;
                }
            });
        }
    }
}
