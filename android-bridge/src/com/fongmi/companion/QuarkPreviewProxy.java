package com.fongmi.companion;

import com.fongmi.companion.agent.HttpLogHook;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpHandler;
import okhttp3.Cookie;
import okhttp3.CookieJar;
import okhttp3.HttpUrl;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.ResponseBody;
import okio.BufferedSource;
import okio.ForwardingSource;
import okio.Okio;
import okhttp3.Response;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

/** Authenticated Quark previews whose credentials and HLS resources stay inside the Companion. */
final class QuarkPreviewProxy implements HttpHandler {
    static final String PREFIX = "/quark-preview/";
    private static final String API = "https://drive.quark.cn/1/clouddrive/file/v2/play?pr=ucpro&fr=pc";
    private static final int MAX_TEXT = 1024 * 1024;
    private static final int MAX_SESSIONS = 32;
    private static final int MAX_RESOURCES = 8192;
    private static final Pattern URI_ATTRIBUTE = Pattern.compile("URI=\"([^\"]+)\"");
    private static final Pattern CONTENT_RANGE = Pattern.compile("bytes ([0-9]+)-([0-9]+)/([0-9]+)");
    private static final List<String> RESOLUTIONS = List.of("4k", "2k", "super", "high", "normal", "low");
    private final Object clientLock = new Object();
    private OkHttpClient http;
    private final Map<String, Session> sessions = new LinkedHashMap<>(16, 0.75f, true);
    private long generation;
    private String base;

    QuarkPreviewProxy() {}

    QuarkPreviewProxy(OkHttpClient client) {
        http = previewClient(client.newBuilder());
    }

    // Building the first HTTPS client loads the JVM trust store. Keep that work off
    // the Companion startup path and outside the session lock used by reset().
    private OkHttpClient httpClient() {
        synchronized (clientLock) {
            if (http == null) http = previewClient(new OkHttpClient.Builder());
            return http;
        }
    }

    private static OkHttpClient previewClient(OkHttpClient.Builder builder) {
        return builder.cookieJar(CookieJar.NO_COOKIES)
                .followRedirects(false).followSslRedirects(false).retryOnConnectionFailure(false)
                .connectTimeout(10, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS).callTimeout(30, TimeUnit.SECONDS).build();
    }

    synchronized void setLocalPort(int port) {
        base = "http://127.0.0.1:" + port + PREFIX;
    }

    synchronized void reset() {
        generation++;
        sessions.values().forEach(Session::close);
        sessions.clear();
    }

    String play(String fid, String cookie, String userAgent) throws IOException {
        if (fid == null || !fid.matches("[a-fA-F0-9]{32}") || !completeCookie(cookie)
                || userAgent == null || userAgent.isBlank() || userAgent.length() > 2048
                || userAgent.chars().anyMatch(c -> c < 32 || c > 126)) return null;
        final long started;
        final Session session;
        synchronized (this) {
            if (base == null) return null;
            started = generation;
            session = new Session(base + token() + "/", cookie, userAgent);
        }
        boolean published = false;
        try {
            var input = new JSONObject().put("fid", fid).put("resolutions", "low,normal,high,super,2k,4k")
                    .put("supports", "fmp4_av,m3u8,dolby_vision");
            var request = request(session, HttpUrl.get(API))
                    .post(RequestBody.create(MediaType.parse("application/json; charset=utf-8"), input.toString())).build();
            var lines = new ArrayList<Line>();
            try (Response response = execute(session, request)) {
                if (response.code() != 200) return null;
                var result = new JSONObject(readText(response));
                if (result.optInt("code", -1) != 0) return null;
                var data = result.optJSONObject("data");
                var videos = data == null ? null : data.optJSONArray("video_list");
                if (videos == null || videos.length() > 32) return null;
                for (int i = 0; i < videos.length(); i++) {
                    var video = videos.optJSONObject(i);
                    var info = video == null ? null : video.optJSONObject("video_info");
                    if (info == null || !info.optBoolean("success") || !info.optBoolean("finish")) continue;
                    String quality = video.optString("resolution");
                    if (!RESOLUTIONS.contains(quality)) continue;
                    HttpUrl url = HttpUrl.parse(info.optString("url"));
                    if (!providerUrl(url)) continue;
                    boolean playlist = isPlaylist(url);
                    if (!playlist && !"mp4".equalsIgnoreCase(info.optString("format"))) continue;
                    if (lines.stream().noneMatch(line -> line.quality.equals(quality))) {
                        lines.add(new Line(quality, url, playlist));
                    }
                }
            }
            if (lines.isEmpty()) return null;
            lines.sort(Comparator.comparingInt(line -> RESOLUTIONS.indexOf(line.quality)));
            var values = new JSONArray();
            for (Line line : lines) {
                values.put(qualityName(line.quality));
                values.put(session.publish(line.url, line.playlist, !line.playlist));
            }
            var result = new JSONObject().put("parse", 0).put("jx", 0).put("url", values)
                    .put("header", new JSONObject());
            if (lines.stream().allMatch(Line::playlist)) result.put("format", "application/vnd.apple.mpegurl");
            if (lines.stream().noneMatch(Line::playlist)) result.put("format", "video/mp4");
            synchronized (this) {
                if (generation != started || Thread.currentThread().isInterrupted()) throw new IOException("夸克预览请求已取消");
                if (sessions.size() >= MAX_SESSIONS) {
                    var oldest = sessions.entrySet().iterator();
                    oldest.next().getValue().close();
                    oldest.remove();
                }
                sessions.put(session.base, session);
                published = true;
            }
            System.out.println("[QuarkPreview] stage=resolved qualities=" + lines.size());
            return result.toString();
        } catch (JSONException | IllegalArgumentException invalid) {
            throw new IOException("夸克预览响应格式无效");
        } catch (IOException failure) {
            throw new IOException(Thread.currentThread().isInterrupted() ? "夸克预览请求已取消" : "夸克预览请求失败，请重试");
        } finally {
            if (!published) session.close();
        }
    }

    @Override public void handle(HttpExchange exchange) {
        try {
            String path = exchange.getRequestURI().getRawPath();
            boolean head = "HEAD".equals(exchange.getRequestMethod());
            if (!head && !"GET".equals(exchange.getRequestMethod())) {
                exchange.getResponseHeaders().set("Allow", "GET, HEAD");
                fail(exchange, 405);
                return;
            }
            if (exchange.getRequestURI().getRawQuery() != null || !path.startsWith(PREFIX)) {
                fail(exchange, 404);
                return;
            }
            String[] parts = path.substring(PREFIX.length()).split("/", -1);
            Session session;
            Resource resource;
            synchronized (this) {
                session = parts.length == 2 ? sessions.get(base + parts[0] + "/") : null;
                resource = session == null ? null : session.resource(parts[1]);
            }
            if (resource == null) { fail(exchange, 404); return; }
            String range = null;
            List<String> ranges = exchange.getRequestHeaders().get("Range");
            if (!head && !resource.playlist && !exchange.getRequestHeaders().containsKey("If-Range")
                    && ranges != null && ranges.size() == 1 && ranges.get(0).matches("bytes=[0-9]*-[0-9]*")) range = ranges.get(0);
            var builder = request(session, resource.url);
            if (head && !resource.playlist) builder.head();
            if (range != null) builder.header("Range", range);
            try (Response response = execute(session, builder.build(), resource.progressive)) {
                if (!resource.playlist && response.code() == 416 && range != null
                        && response.headers("Content-Range").size() == 1) {
                    String value = response.header("Content-Range");
                    if (value.matches("bytes \\*/[0-9]+")) {
                        long total = Long.parseLong(value.substring(8));
                        long[] requested = NetdiskChunkProxy.parseRange(range, total);
                        if (requested != null && requested[0] < 0) {
                            exchange.getResponseHeaders().set("Content-Range", value);
                            exchange.getResponseHeaders().set("Accept-Ranges", "bytes");
                            exchange.sendResponseHeaders(416, -1);
                            return;
                        }
                    }
                }
                if (response.code() != 200 && response.code() != 206) {
                    fail(exchange, switch (response.code()) { case 401, 403, 404, 410 -> response.code(); default -> 502; });
                    return;
                }
                if (resource.playlist) {
                    if (response.code() != 200) throw new IOException("Invalid preview playlist status");
                    byte[] body = rewrite(session, resource.url, readText(response)).getBytes(StandardCharsets.UTF_8);
                    exchange.getResponseHeaders().set("Content-Type", "application/vnd.apple.mpegurl");
                    exchange.getResponseHeaders().set("Content-Length", "" + body.length);
                    exchange.sendResponseHeaders(200, head ? -1 : body.length);
                    if (!head) exchange.getResponseBody().write(body);
                } else {
                    relay(exchange, response, head, range);
                }
            }
        } catch (IOException | RuntimeException failed) {
            System.err.println("[QuarkPreview] stage=relay cause=" + failed.getClass().getSimpleName());
            if (exchange.getResponseCode() == -1) {
                try { fail(exchange, 502); } catch (IOException ignored) {}
            }
        } finally {
            exchange.close();
        }
    }

    private Request.Builder request(Session session, HttpUrl url) throws IOException {
        if (!providerUrl(url)) throw new IOException("Unsupported preview origin");
        return new Request.Builder().url(url).header("User-Agent", session.userAgent)
                .header("Referer", "https://pan.quark.cn/").header("Cookie", session.cookie(url))
                .header("Accept-Encoding", "identity").tag(HttpLogHook.MetadataOnly.class, HttpLogHook.MetadataOnly.INSTANCE);
    }

    private Response execute(Session session, Request request) throws IOException {
        return execute(session, request, false);
    }

    private Response execute(Session session, Request request, boolean progressive) throws IOException {
        var call = httpClient().newCall(request);
        // A single progressive response can span the movie. Keep connect/read limits
        // and session cancellation, without imposing the playlist's total deadline.
        if (progressive) call.timeout().clearTimeout();
        session.begin(call);
        boolean handedOff = false;
        try {
            Response response = call.execute();
            session.refresh(request.url(), response);
            if (response.body() == null) return response;
            ResponseBody body = response.body();
            BufferedSource source = Okio.buffer(new ForwardingSource(body.source()) {
                @Override public void close() throws IOException {
                    try { super.close(); } finally { session.finished(call); }
                }
            });
            Response tracked = response.newBuilder().body(new ResponseBody() {
                @Override public MediaType contentType() { return body.contentType(); }
                @Override public long contentLength() { return body.contentLength(); }
                @Override public BufferedSource source() { return source; }
            }).build();
            handedOff = true;
            return tracked;
        } finally { if (!handedOff) session.finished(call); }
    }

    private static String readText(Response response) throws IOException {
        if (response.body() == null) throw new IOException("Missing preview body");
        byte[] bytes = response.body().byteStream().readNBytes(MAX_TEXT + 1);
        if (bytes.length > MAX_TEXT) throw new IOException("Preview text exceeds limit");
        return new String(bytes, StandardCharsets.UTF_8).replaceFirst("^\\uFEFF", "");
    }

    private static String rewrite(Session session, HttpUrl origin, String manifest) throws IOException {
        if (!manifest.startsWith("#EXTM3U")) throw new IOException("Invalid preview playlist");
        var result = new StringBuilder();
        boolean nextPlaylist = false;
        for (String row : manifest.split("\\r?\\n", -1)) {
            String line = row.trim();
            if (line.startsWith("#")) {
                var matcher = URI_ATTRIBUTE.matcher(line);
                var replaced = new StringBuilder();
                while (matcher.find()) {
                    HttpUrl url = resolve(origin, matcher.group(1));
                    boolean playlist = line.startsWith("#EXT-X-MEDIA:") || line.startsWith("#EXT-X-I-FRAME-STREAM-INF:") || isPlaylist(url);
                    matcher.appendReplacement(replaced, java.util.regex.Matcher.quoteReplacement("URI=\"" + session.publish(url, playlist) + "\""));
                }
                matcher.appendTail(replaced);
                result.append(replaced);
                nextPlaylist = line.startsWith("#EXT-X-STREAM-INF:");
            } else if (!line.isEmpty()) {
                HttpUrl url = resolve(origin, line);
                result.append(session.publish(url, nextPlaylist || isPlaylist(url)));
                nextPlaylist = false;
            }
            result.append('\n');
        }
        return result.toString();
    }

    private static HttpUrl resolve(HttpUrl origin, String reference) throws IOException {
        HttpUrl url = origin.resolve(reference);
        if (!providerUrl(url)) throw new IOException("Unsupported preview resource");
        return url;
    }

    private static boolean providerUrl(HttpUrl url) {
        return url != null && url.isHttps() && url.port() == 443 && url.username().isEmpty() && url.password().isEmpty()
                && url.fragment() == null && (url.host().equals("quark.cn") || url.host().endsWith(".quark.cn"));
    }

    private static boolean isPlaylist(HttpUrl url) { return url.encodedPath().toLowerCase(Locale.ROOT).endsWith(".m3u8"); }

    private static void relay(HttpExchange exchange, Response response, boolean head, String range) throws IOException {
        if (response.body() == null || (!response.headers("Content-Encoding").isEmpty()
                && !response.headers("Content-Encoding").equals(List.of("identity")))) throw new IOException("Invalid preview encoding");
        String type = response.header("Content-Type", "application/octet-stream");
        String mime = type.split(";", 2)[0].trim().toLowerCase(Locale.ROOT);
        if (mime.equals("text/html") || mime.equals("application/xhtml+xml") || mime.equals("application/json")) throw new IOException("Non-media preview response");
        if (!head) {
            String prefix = response.peekBody(256).string().stripLeading().toLowerCase(Locale.ROOT);
            if (prefix.startsWith("<html") || prefix.startsWith("<!doctype") || prefix.startsWith("<?xml")) throw new IOException("Non-media preview body");
        }
        long length = response.body().contentLength();
        if (head) {
            List<String> declared = response.headers("Content-Length");
            length = declared.size() == 1 && declared.get(0).matches("[0-9]+") ? Long.parseLong(declared.get(0)) : -1;
        }
        String contentRange = null;
        if (response.code() == 206) {
            if (range == null || response.headers("Content-Range").size() != 1) throw new IOException("Unexpected partial preview response");
            contentRange = response.header("Content-Range");
            var match = CONTENT_RANGE.matcher(contentRange);
            if (!match.matches()) throw new IOException("Invalid preview Content-Range");
            long start = Long.parseLong(match.group(1)), end = Long.parseLong(match.group(2)), total = Long.parseLong(match.group(3));
            long[] expected = NetdiskChunkProxy.parseRange(range, total);
            if (start < 0 || start > end || end >= total || expected == null || expected[0] != start || expected[1] != end
                    || length >= 0 && length != end - start + 1) throw new IOException("Unverified preview interval");
            length = end - start + 1;
        }
        var headers = exchange.getResponseHeaders();
        headers.set("Content-Type", type);
        if (contentRange != null) headers.set("Content-Range", contentRange);
        if (length >= 0) headers.set("Content-Length", "" + length);
        headers.set("Accept-Ranges", "bytes");
        exchange.sendResponseHeaders(response.code(), head || length == 0 ? -1 : Math.max(0, length));
        if (!head) response.body().byteStream().transferTo(exchange.getResponseBody());
    }

    private static void fail(HttpExchange exchange, int code) throws IOException {
        byte[] body = "Quark preview unavailable".getBytes(StandardCharsets.UTF_8);
        exchange.getResponseHeaders().remove("Content-Range");
        exchange.getResponseHeaders().set("Content-Type", "text/plain; charset=utf-8");
        exchange.sendResponseHeaders(code, "HEAD".equals(exchange.getRequestMethod()) ? -1 : body.length);
        if (!"HEAD".equals(exchange.getRequestMethod())) exchange.getResponseBody().write(body);
    }

    private static boolean completeCookie(String value) {
        if (value == null || value.length() > 16 * 1024 || value.chars().anyMatch(c -> c < 32 || c > 126)) return false;
        return Pattern.compile("(?:^|;\\s*)__pus=[^;\\s]+").matcher(value).find()
                && Pattern.compile("(?:^|;\\s*)__puus=[^;\\s]+").matcher(value).find();
    }

    private static String qualityName(String quality) {
        return switch (quality) { case "4k" -> "预览 4K"; case "2k" -> "预览 2K"; case "super" -> "预览 超清";
            case "high" -> "预览 高清"; case "normal" -> "预览 标清"; default -> "预览 流畅"; };
    }

    private static String token() { return UUID.randomUUID().toString().replace("-", ""); }
    private record Line(String quality, HttpUrl url, boolean playlist) {}
    private record Resource(HttpUrl url, boolean playlist, boolean progressive) {}

    private static final class Session {
        final String base;
        final String userAgent;
        private final Map<String, Cookie> cookies = new LinkedHashMap<>();
        private final Map<String, Resource> resources = new LinkedHashMap<>();
        private final Map<Resource, String> addresses = new LinkedHashMap<>();
        private final java.util.Set<okhttp3.Call> calls = new java.util.HashSet<>();
        private boolean closed;

        Session(String base, String cookie, String userAgent) {
            this.base = base;
            this.userAgent = userAgent;
            for (String part : cookie.split(";")) {
                String[] pair = part.trim().split("=", 2);
                if (pair.length == 2 && !pair[0].isEmpty()) {
                    Cookie parsed = Cookie.parse(HttpUrl.get(API), part.trim() + "; Domain=.quark.cn; Path=/; Secure");
                    if (parsed != null) cookies.put(parsed.name(), parsed);
                }
            }
        }

        synchronized String publish(HttpUrl url, boolean playlist) throws IOException {
            return publish(url, playlist, false);
        }

        synchronized String publish(HttpUrl url, boolean playlist, boolean progressive) throws IOException {
            if (closed || !providerUrl(url)) throw new IOException("Preview session unavailable");
            Resource resource = new Resource(url, playlist, progressive);
            String id = addresses.get(resource);
            if (id == null) {
                if (resources.size() >= MAX_RESOURCES) throw new IOException("Preview resource limit");
                id = token() + (playlist ? ".m3u8" : progressive ? ".mp4" : ".bin");
                resources.put(id, resource);
                addresses.put(resource, id);
            }
            return base + id;
        }

        synchronized Resource resource(String id) { return closed ? null : resources.get(id); }

        synchronized String cookie(HttpUrl url) throws IOException {
            if (closed) throw new IOException("Preview session unavailable");
            var pairs = new ArrayList<String>();
            for (Cookie cookie : cookies.values()) {
                if (cookie.expiresAt() > System.currentTimeMillis() && cookie.matches(url)) pairs.add(cookie.name() + "=" + cookie.value());
            }
            return String.join("; ", pairs);
        }

        synchronized void refresh(HttpUrl url, Response response) {
            if (closed) return;
            for (Cookie cookie : Cookie.parseAll(url, response.headers())) {
                if (cookie.name().equals("__pus") || cookie.name().equals("__puus")) cookies.put(cookie.name(), cookie);
            }
        }

        synchronized void begin(okhttp3.Call call) throws IOException {
            if (closed) { call.cancel(); throw new IOException("Preview session unavailable"); }
            calls.add(call);
        }
        synchronized void finished(okhttp3.Call call) { calls.remove(call); }
        synchronized void close() {
            closed = true;
            calls.forEach(okhttp3.Call::cancel);
            calls.clear();
            cookies.clear();
            resources.clear();
            addresses.clear();
        }
    }
}
