package com.fongmi.companion;

import org.json.JSONObject;

import java.io.IOException;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.Map;
import java.util.TreeMap;

/** 小雅的内网下载地址只请求一次。播放器拖动和探测片尾索引共用同一条云端直链。 */
final class XiaoyaPlaybackRoute {
    static boolean concurrencyLimited(HttpURLConnection connection) {
        try (var error = connection.getErrorStream()) {
            if (error == null) return false;
            String body = new String(error.readNBytes(1024), StandardCharsets.UTF_8);
            return body.toLowerCase(Locale.ROOT).contains("concurrency");
        } catch (IOException ignored) {
            return false;
        }
    }

    private final URI origin;
    private final Map<String, String> headers;
    private NetdiskChunkProxy.Entry media;

    private XiaoyaPlaybackRoute(URI origin, Map<String, String> headers) {
        this.origin = origin;
        this.headers = headers;
    }

    static String route(String api, String jar, String result) {
        if (!"csp_AListSh".equals(api) || jar == null || result == null || NetdiskChunkProxy.localPort() <= 0) {
            return result;
        }
        try {
            JSONObject json = new JSONObject(result);
            if (!(json.opt("url") instanceof String url) || json.optInt("parse", 0) != 0
                    || json.optInt("jx", 0) != 0 || !json.optString("playUrl").isEmpty()) return result;
            URI origin = URI.create(url);
            if (!matches(URI.create(jar.split(";", 2)[0]), origin)) return result;
            var headers = new TreeMap<String, String>(String.CASE_INSENSITIVE_ORDER);
            headers.putAll(NetdiskProxyUnwrap.headersOf(json.has("header") ? json.opt("header") : json.opt("headers")));
            if (!headers.containsKey("User-Agent") || headers.containsKey("Referer")) return result;
            String local = NetdiskChunkProxy.register(new XiaoyaPlaybackRoute(origin, headers));
            if (local == null) return result;
            json.put("url", local);
            return json.toString();
        } catch (Exception invalid) {
            return result;
        }
    }

    static boolean matches(URI jar, URI origin) throws IOException {
        String host = origin.getHost();
        if (host == null || !host.matches("[0-9]+(?:\\.[0-9]+){3}") || !host.equals(jar.getHost())
                || !"http".equals(origin.getScheme()) || !origin.getScheme().equals(jar.getScheme())
                || origin.getPort() != jar.getPort() || origin.getUserInfo() != null || jar.getUserInfo() != null
                || origin.getFragment() != null || !"/tvbox/libs/xiaoya_proxy.jar".equals(jar.getRawPath())
                || !origin.getRawPath().startsWith("/d/") || origin.getRawQuery() == null) return false;
        boolean signed = false;
        for (String field : origin.getRawQuery().split("&")) {
            if (field.startsWith("sign=") && field.length() > 5) signed = true;
        }
        if (!signed) return false;
        String path = origin.getPath().toLowerCase(Locale.ROOT);
        return !path.contains("/../") && !path.contains("\\") && (path.endsWith(".mp4") || path.endsWith(".mkv"))
                && InetAddress.getByName(host).isSiteLocalAddress();
    }

    static boolean isMediaTarget(URI target) {
        return "https".equalsIgnoreCase(target.getScheme()) && target.getHost() != null
                && target.getHost().toLowerCase(Locale.ROOT).endsWith(".aliyundrive.cloud")
                && (target.getPort() == -1 || target.getPort() == 443)
                && target.getUserInfo() == null && target.getFragment() == null;
    }

    String originalUrl() { return origin.toASCIIString(); }

    /** Unsupported download providers keep the original player transport. */
    synchronized NetdiskChunkProxy.Entry resolve() throws IOException {
        if (media != null) return media;
        HttpURLConnection connection = (HttpURLConnection) origin.toURL().openConnection();
        try {
            connection.setConnectTimeout(6000);
            connection.setReadTimeout(45000);
            connection.setInstanceFollowRedirects(false);
            for (String key : new String[]{"User-Agent", "Accept", "Authorization", "Cookie"}) {
                if (headers.containsKey(key)) connection.setRequestProperty(key, headers.get(key));
            }
            connection.setRequestProperty("Range", "bytes=0-0");
            int code = connection.getResponseCode();
            if (code >= 400) throw new NetdiskChunkProxy.UpstreamStatus(code);
            String location = connection.getHeaderField("Location");
            if (code != 302 || location == null || !isMediaTarget(URI.create(location))) return null;
            // Only the source UA is needed by the CDN. Local authentication stays on the origin.
            media = new NetdiskChunkProxy.Entry(location,
                    Map.of("User-Agent", headers.get("User-Agent"), "Accept-Encoding", "identity"), true);
            return media;
        } catch (IllegalArgumentException malformed) {
            return null;
        } finally {
            connection.disconnect();
        }
    }
}
