package com.fongmi.companion;

import com.fongmi.companion.GuardProxyServer.Span;
import com.sun.net.httpserver.Headers;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandler;
import org.json.JSONArray;
import org.json.JSONObject;

import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * 为本地分块代理（如载荷自带的 {@code 127.0.0.1:19979/chunk}、{@code /netdisk/<id>}）
 * 或显式声明的 {@code .iso} HTTP Range 流提供 UDF 蓝光解包：
 * 复用 {@link QuarkUdfMedia} 与 {@code xiugou-udf.exe} 定位 {@code /BDMV/STREAM/*.m2ts}，
 * 暴露为 {@code /udf/<id>}（{@code video/mp2t}）供 mpv 正常起播与拖动。
 */
public final class HttpUdfProxy implements HttpHandler {
    public static final String PREFIX = "/udf/";
    private static final int MAX_ROUTES = 64;
    private static final int MAX_ADDRESS = 16 * 1024;
    private static final int VRS_END = 32 * 2048;
    private static final int STREAM_BLOCK = 64 * 1024;
    private static final int CONNECT_TIMEOUT_MS = 10_000;
    private static final int READ_TIMEOUT_MS = 20_000;
    private static final Pattern CONTENT_RANGE =
            Pattern.compile("bytes\\s+(\\d+)-(\\d+)/(\\d+)", Pattern.CASE_INSENSITIVE);
    private static final Pattern ISO_EXT = Pattern.compile("(?i)\\.iso(?:$|[^a-z0-9])");

    private record Route(String url, Map<String, String> headers, QuarkUdfMedia.Member member) {}

    private static final Map<String, Route> ROUTES = Collections.synchronizedMap(
            new LinkedHashMap<String, Route>(16, 0.75f, true) {
                @Override
                protected boolean removeEldestEntry(Map.Entry<String, Route> eldest) {
                    return size() > MAX_ROUTES;
                }
            });

    private static final class NotUdfRange extends IOException {
        NotUdfRange(String reason) { super(reason); }
    }

    /** 改写 playerContent 结果里的 UDF ISO 地址为本机 {@code /udf/<id>}；非 UDF 或不可用时原样返回。 */
    static String prepare(String result, String playerId) {
        int port = NetdiskChunkProxy.localPort();
        if (port <= 0 || !QuarkUdfMedia.available() || result == null || !result.stripLeading().startsWith("{")) {
            return result;
        }
        try {
            JSONObject play = new JSONObject(result);
            if (!"0".equals(play.optString("parse", "0")) || !"0".equals(play.optString("jx", "0"))) {
                return result;
            }
            Object headerObj = play.opt("header");
            if (headerObj == null || headerObj == JSONObject.NULL) headerObj = play.opt("headers");
            Map<String, String> headers = NetdiskProxyUnwrap.headersOf(headerObj);
            boolean explicitIso = "video/x-iso".equalsIgnoreCase(play.optString("format"))
                    || containsIsoExt(playerId);
            Object url = play.opt("url");
            boolean changed = false;
            if (url instanceof String address) {
                String routed = maybeRewrite(address, headers, explicitIso, port);
                if (routed != null) {
                    play.put("url", routed);
                    play.put("format", QuarkUdfMedia.TYPE);
                    changed = true;
                }
            } else if (url instanceof JSONArray list) {
                for (int i = 0; i < list.length(); i++) {
                    String address = list.optString(i, null);
                    String routed = maybeRewrite(address, headers, explicitIso, port);
                    if (routed != null) {
                        list.put(i, routed);
                        changed = true;
                    }
                }
                if (changed && "video/x-iso".equalsIgnoreCase(play.optString("format"))) {
                    play.put("format", QuarkUdfMedia.TYPE);
                }
            } else if (url instanceof JSONObject group && group.opt("values") instanceof JSONArray values) {
                for (int i = 0; i < values.length(); i++) {
                    JSONObject entry = values.optJSONObject(i);
                    if (entry == null) continue;
                    String address = entry.optString("v", null);
                    String routed = maybeRewrite(address, headers, explicitIso, port);
                    if (routed != null) {
                        entry.put("v", routed);
                        changed = true;
                    }
                }
                if (changed && "video/x-iso".equalsIgnoreCase(play.optString("format"))) {
                    play.put("format", QuarkUdfMedia.TYPE);
                }
            }
            return changed ? play.toString() : result;
        } catch (Exception failed) {
            System.err.println("[HttpUdfProxy] udf-prepare cause=" + failed.getClass().getSimpleName());
            return result;
        }
    }

    private static String maybeRewrite(
            String address,
            Map<String, String> headers,
            boolean explicitIso,
            int localPort) {
        if (!shouldInspect(address, explicitIso, localPort)) return null;
        try {
            QuarkUdfMedia.Member member = QuarkUdfMedia.inspectRange(
                    Collections.emptyMap(),
                    span -> openHttpRange(address, headers, span));
            if (member == null) return null;
            String id = UUID.randomUUID().toString();
            ROUTES.put(id, new Route(address, Map.copyOf(headers), member));
            System.out.println("[HttpUdfProxy] stage=udf-member bytes=" + member.length()
                    + " extents=" + member.extents().size());
            return "http://127.0.0.1:" + localPort + PREFIX + id;
        } catch (NotUdfRange ignored) {
            return null;
        } catch (Exception failed) {
            System.err.println("[HttpUdfProxy] stage=udf-inspect cause=" + failed.getClass().getSimpleName());
            return null;
        }
    }

    static boolean shouldInspect(String address, boolean explicitIso, int localPort) {
        if (address == null || address.isBlank() || address.length() > MAX_ADDRESS) return false;
        URI uri;
        try {
            uri = URI.create(address.strip());
        } catch (IllegalArgumentException invalid) {
            return false;
        }
        String scheme = uri.getScheme();
        if (!"http".equalsIgnoreCase(scheme) && !"https".equalsIgnoreCase(scheme)) return false;
        String host = uri.getHost();
        if (host == null) return false;
        String path = uri.getRawPath();
        if (path == null) path = "";
        int port = uri.getPort();
        boolean loopback = "127.0.0.1".equals(host) || "localhost".equalsIgnoreCase(host);
        if (loopback && port == localPort && path.startsWith(PREFIX)) return false;
        if (loopback && GuardProxyServer.ownsPort(port)) return false;
        if (explicitIso || containsIsoExt(path)) return true;
        return loopback && (path.equals("/chunk") || path.startsWith("/chunk/")
                || path.startsWith(NetdiskChunkProxy.PREFIX));
    }

    static boolean containsIsoExt(String value) {
        return value != null && !value.isEmpty() && ISO_EXT.matcher(value).find();
    }

    static QuarkUdfMedia.RangeBody openHttpRange(String targetUrl, Map<String, String> headers, Span span)
            throws IOException {
        HttpURLConnection conn = (HttpURLConnection) new URL(targetUrl).openConnection();
        conn.setRequestMethod("GET");
        conn.setConnectTimeout(CONNECT_TIMEOUT_MS);
        conn.setReadTimeout(READ_TIMEOUT_MS);
        conn.setInstanceFollowRedirects(true);
        for (Map.Entry<String, String> entry : headers.entrySet()) {
            String key = entry.getKey();
            String value = entry.getValue();
            if (key == null || value == null) continue;
            if (key.equalsIgnoreCase("Range") || key.equalsIgnoreCase("Host")
                    || key.equalsIgnoreCase("Accept-Encoding") || key.equalsIgnoreCase("Connection")) continue;
            conn.setRequestProperty(key, value);
        }
        conn.setRequestProperty("Accept-Encoding", "identity");
        conn.setRequestProperty("Connection", "close");
        conn.setRequestProperty("Range", "bytes=" + span.start() + "-" + span.end());
        int code;
        try {
            code = conn.getResponseCode();
        } catch (IOException io) {
            conn.disconnect();
            throw io;
        }
        if (code != 206) {
            conn.disconnect();
            throw new NotUdfRange("HTTP " + code);
        }
        String encoding = conn.getContentEncoding();
        if (encoding != null && !encoding.isBlank() && !"identity".equalsIgnoreCase(encoding.trim())) {
            conn.disconnect();
            throw new NotUdfRange("encoded " + encoding);
        }
        if (span.start() == 0 && span.end() == VRS_END - 1) {
            String contentType = conn.getContentType();
            if (isNonIsoContentType(contentType)) {
                conn.disconnect();
                throw new NotUdfRange("content-type " + contentType);
            }
        }
        String rangeHeader = conn.getHeaderField("Content-Range");
        if (rangeHeader == null) {
            conn.disconnect();
            throw new NotUdfRange("missing Content-Range");
        }
        Matcher m = CONTENT_RANGE.matcher(rangeHeader.trim());
        if (!m.matches()) {
            conn.disconnect();
            throw new NotUdfRange("invalid Content-Range");
        }
        long respStart = Long.parseLong(m.group(1));
        long respEnd = Long.parseLong(m.group(2));
        long total = Long.parseLong(m.group(3));
        if (respStart != span.start() || respEnd < span.end() || total <= span.end()) {
            conn.disconnect();
            throw new NotUdfRange("mismatched Content-Range");
        }
        InputStream raw = conn.getInputStream();
        long limit = span.length();
        return new QuarkUdfMedia.RangeBody() {
            private long remaining = limit;
            private boolean closed;

            @Override
            public long total() { return total; }

            @Override
            public int read(byte[] target, int offset, int count) throws IOException {
                if (closed) throw new IOException("HTTP UDF range closed");
                if (remaining <= 0) return -1;
                int ask = (int) Math.min(count, remaining);
                int n = raw.read(target, offset, ask);
                if (n > 0) remaining -= n;
                return n;
            }

            @Override
            public void close() throws IOException {
                if (closed) return;
                closed = true;
                try { conn.disconnect(); } finally { raw.close(); }
            }
        };
    }

    private static boolean isNonIsoContentType(String contentType) {
        if (contentType == null) return false;
        String mime = contentType.split(";", 2)[0].trim().toLowerCase(Locale.ROOT);
        return mime.equals("video/mp4")
                || mime.equals("video/x-matroska")
                || mime.equals("video/webm")
                || mime.equals("video/mp2t")
                || mime.equals("application/vnd.apple.mpegurl")
                || mime.equals("application/x-mpegurl")
                || mime.startsWith("audio/")
                || mime.startsWith("text/")
                || mime.startsWith("image/");
    }

    @Override
    public void handle(HttpExchange exchange) {
        boolean head = "HEAD".equalsIgnoreCase(exchange.getRequestMethod());
        boolean completed = false;
        try {
            if (!head && !"GET".equalsIgnoreCase(exchange.getRequestMethod())) {
                exchange.getResponseHeaders().set("Allow", "GET, HEAD");
                sendText(exchange, 405, "Method not allowed");
                return;
            }
            String path = exchange.getRequestURI().getPath();
            String id = path != null && path.startsWith(PREFIX) ? path.substring(PREFIX.length()) : "";
            Route route = ROUTES.get(id);
            if (route == null) {
                sendText(exchange, 404, "unknown udf stream");
                return;
            }
            QuarkUdfMedia.Member member = route.member();
            List<String> ranges = exchange.getRequestHeaders().get("Range");
            String rangeHeader = !head && ranges != null && ranges.size() == 1
                    && !exchange.getRequestHeaders().containsKey("If-Range") ? ranges.get(0) : null;
            Span wanted = GuardProxyServer.parseRange(rangeHeader, member.length());
            if (wanted == Span.UNSATISFIABLE) {
                Headers out = exchange.getResponseHeaders();
                out.set("Content-Type", QuarkUdfMedia.TYPE);
                out.set("Accept-Ranges", "bytes");
                out.set("Content-Range", "bytes */" + member.length());
                exchange.sendResponseHeaders(416, -1);
                completed = true;
                return;
            }
            Span span = wanted == null ? new Span(0, member.length() - 1) : wanted;
            Headers out = exchange.getResponseHeaders();
            out.set("Content-Type", QuarkUdfMedia.TYPE);
            out.set("Accept-Ranges", "bytes");
            if (wanted != null) {
                out.set("Content-Range", "bytes " + span.start() + "-" + span.end() + "/" + member.length());
            }
            if (head) {
                out.set("Content-Length", Long.toString(member.length()));
                exchange.sendResponseHeaders(200, -1);
                completed = true;
                return;
            }
            int status = wanted != null ? 206 : 200;
            try (InputStream body = member.openRange(span, part -> openHttpRange(route.url(), route.headers(), part))) {
                byte[] buffer = new byte[STREAM_BLOCK];
                int first = body.read(buffer, 0, (int) Math.min(buffer.length, span.length()));
                if (first <= 0) throw new EOFException("Empty UDF member range");
                exchange.sendResponseHeaders(status, span.length());
                OutputStream responseBody = exchange.getResponseBody();
                responseBody.write(buffer, 0, first);
                responseBody.flush();
                long sent = first;
                while (sent < span.length()) {
                    int n = body.read(buffer, 0, (int) Math.min(buffer.length, span.length() - sent));
                    if (n <= 0) throw new EOFException("Incomplete UDF member body");
                    responseBody.write(buffer, 0, n);
                    sent += n;
                }
                responseBody.flush();
                responseBody.close();
                completed = true;
            }
        } catch (IOException ignored) {
            if (exchange.getResponseCode() == -1) {
                sendText(exchange, 502, "udf upstream error");
            }
        } finally {
            if (!completed && exchange.getResponseCode() != -1) {
                boolean interrupted = Thread.currentThread().isInterrupted();
                Thread.currentThread().interrupt();
                try { exchange.close(); }
                finally { if (!interrupted) Thread.interrupted(); }
            } else {
                exchange.close();
            }
        }
    }

    private static void sendText(HttpExchange exchange, int code, String text) {
        try {
            byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().set("Content-Type", "text/plain; charset=utf-8");
            if ("HEAD".equalsIgnoreCase(exchange.getRequestMethod())) {
                exchange.getResponseHeaders().set("Content-Length", Integer.toString(bytes.length));
                exchange.sendResponseHeaders(code, -1);
            } else {
                exchange.sendResponseHeaders(code, bytes.length);
                try (OutputStream out = exchange.getResponseBody()) { out.write(bytes); }
            }
        } catch (IOException ignored) {
        }
    }
}
