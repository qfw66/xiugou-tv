package com.fongmi.companion;

import com.fongmi.companion.ipc.LineProcess;
import com.fongmi.companion.ui.UiBridge;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.Proxy;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

/** One bounded Node process per checksum-pinned source, shared by its video sites. */
public final class CatNodeRuntime implements AutoCloseable {
    private static final Map<String, CatNodeRuntime> ACTIVE = new ConcurrentHashMap<>();
    private static final Object POOL_LOCK = new Object();
    private static volatile long epoch;
    static long epoch() { return epoch; }
    private static final int MAX_SOURCES = 4;
    private static final String READY_PREFIX = "XIUGOU_CAT ";
    private final File root;
    private final Source source;
    private final CompletableFuture<Void> ready = new CompletableFuture<>();
    private final AtomicBoolean starting = new AtomicBoolean();
    private final Object lifecycle = new Object();
    private final java.util.concurrent.locks.ReentrantReadWriteLock requests =
            new java.util.concurrent.locks.ReentrantReadWriteLock(true);
    private volatile LineProcess process;
    private volatile boolean closed;
    private int port;
    private int controlPort;
    private volatile long proxyGeneration;

    static final class Source {
        final String url;
        final String md5;
        final String configMd5;
        final String route;
        final Object siteExt;
        final Path localDirectory;

        Source(String url, String md5, String configMd5, String route, Object siteExt) throws IOException {
            try {
                URI uri = URI.create(url);
                if ("file".equals(uri.getScheme())) {
                    localDirectory = LocalBundle.directory(uri);
                } else {
                    localDirectory = null;
                    if (!("https".equals(uri.getScheme()) || "http".equals(uri.getScheme()))
                            || uri.getHost() == null || uri.getUserInfo() != null || uri.getFragment() != null
                            || !uri.getPath().toLowerCase(Locale.ROOT).endsWith(".js.md5")) {
                        throw new IllegalArgumentException();
                    }
                }
            } catch (RuntimeException error) { throw new IOException("Invalid cat source URL"); }
            this.url = url;
            this.md5 = digest(md5);
            String cleanConfigMd5 = (configMd5 == null || configMd5.isBlank()) ? null : digest(configMd5);
            this.configMd5 = cleanConfigMd5 != null ? cleanConfigMd5
                    : localDirectory == null ? null : LocalBundle.CONFIG_MD5;
            if (localDirectory != null && (!LocalBundle.MD5.equals(this.md5)
                    || !LocalBundle.CONFIG_MD5.equals(this.configMd5))) {
                throw new IOException("本地 CatNode 包摘要不匹配");
            }
            this.route = route;
            this.siteExt = siteExt;
            if (route != null && !"@settings".equals(route) && !validRoute(route)) {
                throw new IOException("Invalid cat site route");
            }
        }

        static Source from(String ext) throws IOException {
            Map<String,Object> value = JsonCodec.parseObject(ext);
            return new Source(text(value.get("bundleUrl")), text(value.get("md5")),
                    text(value.get("configMd5")), text(value.get("route")), value.get("siteExt"));
        }

        Map<String,Object> descriptor(String route, Object ext) {
            Map<String,Object> value = new LinkedHashMap<>();
            value.put("bundleUrl", url); value.put("md5", md5);
            if (configMd5 != null) value.put("configMd5", configMd5);
            value.put("route", route);
            if (ext != null) value.put("siteExt", ext);
            return value;
        }

        URI scriptUri() { return sibling(url, false, false); }
        URI configUri() { return sibling(url, true, false); }
    }

    // Only the reviewed four-file package is executable. Neither JSON nor a sidecar supplies the trust anchor.
    private record LocalBundle(byte[] script, byte[] config) {
        private static final String MD5 = "caa43d59378c54ceafbd2b27b13f3ce1";
        private static final String CONFIG_MD5 = "b252c0f59f9d232904723fc5d4a1b528";
        private static final String SCRIPT_SHA = "3124add9a6644eef15d13e7ecd73e53c0e1dde21ab71fb60b1b8050dd030deb8";
        private static final String CONFIG_SHA = "d8c89bfbf0940e6f0cb0384ab43a0848fddb15a88ac3e25ee62bf6747ba969e1";

        static Path directory(URI uri) throws IOException {
            String path = uri.getPath();
            if (uri.getRawAuthority() != null || uri.getRawQuery() != null || uri.getRawFragment() != null
                    || path == null || path.contains("\\") || path.contains("//")
                    || !path.endsWith("/index.js.md5") || uri.getRawPath().toLowerCase(Locale.ROOT).contains("%2f")
                    || (File.separatorChar == '\\' && !path.matches("/[A-Za-z]:/[^:]+"))) {
                throw new IOException("本地 CatNode 入口无效");
            }
            Path file = Path.of(uri);
            Path directory = file.getParent();
            Path pkg = directory.endsWith("彩豆12.11") ? directory.getParent() : directory;
            if (!file.isAbsolute() || !file.normalize().equals(file) || pkg.getParent() == null
                    || !pkg.getParent().endsWith("catvod")
                    || !pkg.getFileName().toString().matches("[A-Za-z0-9_-]{1,40}-[a-f0-9]{10}")) {
                throw new IOException("本地 CatNode 包目录无效");
            }
            return directory;
        }

        static LocalBundle read(Path directory) throws IOException, InterruptedException {
            if (File.separatorChar == '\\') {
                // Only a local volume has a Windows mount point with a volume GUID.
                checkWindowsFile("mountvol.exe", directory.getRoot().toString(), "/L");
            }
            checkDirectories(directory);
            byte[] mainDigest = readFile(directory, "index.js.md5", 33,
                    "34f08fae61124aadfa826e9f2d520bbf7292c90f06a88232a2de0486c5f5e6ca");
            byte[] configDigest = readFile(directory, "index.config.js.md5", 33,
                    "24b450b2729d72722cbef88de66f274c29cc0449796f2c9f533e33a5201029c1");
            byte[] config = readFile(directory, "index.config.js", 8363, CONFIG_SHA);
            byte[] script = readFile(directory, "index.js", 20_555_017, SCRIPT_SHA);
            if (!digest(new String(mainDigest, StandardCharsets.US_ASCII)).equals(hash("MD5", script))
                    || !digest(new String(configDigest, StandardCharsets.US_ASCII)).equals(hash("MD5", config))) {
                throw new IOException("本地 CatNode 包 MD5 校验失败");
            }
            return new LocalBundle(script, config);
        }

        private static void checkDirectories(Path directory) throws IOException {
            Path current = directory.getRoot();
            for (Path part : directory) {
                current = current.resolve(part);
                var attrs = Files.readAttributes(current, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                if (!attrs.isDirectory() || attrs.isOther() || attrs.isSymbolicLink()) {
                    throw new IOException("本地 CatNode 包不能使用链接目录");
                }
            }
        }

        private static byte[] readFile(Path directory, String name, int size, String sha256)
                throws IOException, InterruptedException {
            Path file = directory.resolve(name);
            var attrs = Files.readAttributes(file, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
            if (!attrs.isRegularFile() || attrs.size() != size) throw new IOException("本地 CatNode 文件无效：" + name);
            if (File.separatorChar == '\\') {
                checkWindowsFile("fsutil.exe", "hardlink", "list", file.toString());
            } else if (!Integer.valueOf(1).equals(Files.getAttribute(file, "unix:nlink", LinkOption.NOFOLLOW_LINKS))) {
                throw new IOException("本地 CatNode 包不能使用硬链接");
            }
            try (var in = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {
                byte[] bytes = in.readNBytes(size + 1);
                if (bytes.length != size || !sha256.equals(hash("SHA-256", bytes))) {
                    throw new IOException("本地 CatNode 包 SHA-256 校验失败：" + name);
                }
                return bytes;
            }
        }

        // The Windows NIO provider exposes neither drive type nor hard-link count.
        private static void checkWindowsFile(String tool, String... args) throws IOException, InterruptedException {
            List<String> command = new ArrayList<>();
            command.add(Path.of(System.getenv("SystemRoot"), "System32", tool).toString());
            command.addAll(List.of(args));
            Process child = new ProcessBuilder(command).redirectError(ProcessBuilder.Redirect.DISCARD).start();
            try (var reader = child.inputReader()) {
                if (!child.waitFor(3, TimeUnit.SECONDS) || child.exitValue() != 0) {
                    throw new IOException("无法验证本地 CatNode 文件或磁盘类型");
                }
                String line = reader.readLine();
                if (line == null || reader.readLine() != null
                        || (tool.equals("mountvol.exe") && !line.trim().startsWith("\\\\?\\Volume{"))) {
                    throw new IOException("本地 CatNode 包必须位于本机普通文件中，不能使用链接");
                }
            } finally { child.destroyForcibly(); }
        }

        private void install(Path version) throws IOException {
            checkDirectories(version);
            // Replace rather than trust a previous MD5 cache or run anything from the selected directory.
            replace(version.resolve("index.js"), script);
            replace(version.resolve("index.config.js"), config);
        }

        private static void replace(Path file, byte[] bytes) throws IOException {
            Path pending = Files.createTempFile(file.getParent(), "cat-", ".tmp");
            try {
                Files.write(pending, bytes, LinkOption.NOFOLLOW_LINKS);
                Files.move(pending, file, StandardCopyOption.REPLACE_EXISTING);
            } finally { Files.deleteIfExists(pending); }
        }
    }

    private CatNodeRuntime(Source source, File root) {
        this.source = source;
        this.root = root.getAbsoluteFile();
    }

    static CatNodeRuntime acquire(Source source, File root, long expectedEpoch) throws Exception {
        LocalBundle local = source.localDirectory == null ? null : LocalBundle.read(source.localDirectory);
        String key = root.getCanonicalPath() + "|" + source.url + "|" + source.md5 + "|" + (source.configMd5 == null ? "" : source.configMd5);
        CatNodeRuntime runtime;
        synchronized (POOL_LOCK) {
            if (expectedEpoch != epoch) throw new IOException("Cat source generation expired");
            runtime = ACTIVE.get(key);
            if (runtime != null && (runtime.closed || (runtime.ready.isDone() && !runtime.isAlive()))) {
                runtime.close(); ACTIVE.remove(key); runtime = null;
            }
            if (runtime == null) {
                if (ACTIVE.size() >= MAX_SOURCES) throw new IOException("猫源运行数量已达上限，请切换配置后重试");
                runtime = new CatNodeRuntime(source, root);
                ACTIVE.put(key, runtime);
            }
        }
        try {
            runtime.initialize(local);
            return runtime;
        } catch (Exception error) {
            ACTIVE.remove(key, runtime); runtime.close(); throw error;
        }
    }

    public static void closeAll() {
        List<CatNodeRuntime> closing;
        synchronized (POOL_LOCK) { epoch++; closing = new ArrayList<>(ACTIVE.values()); ACTIVE.clear(); }
        closing.forEach(CatNodeRuntime::close);
    }

    public static String importConfig(String url, String md5, File root) throws Exception {
        long expectedEpoch = epoch;
        Source initial = new Source(url, md5, null, null, null);
        String configMd5 = null;
        if (initial.localDirectory == null) {
            byte[] configDigestBytes = downloadOptional(sibling(url, true, true));
            if (configDigestBytes != null) {
                configMd5 = digest(new String(configDigestBytes, StandardCharsets.UTF_8));
            }
        }
        Source pinned = initial.localDirectory != null ? initial : new Source(url, md5, configMd5, null, null);
        CatNodeRuntime runtime = acquire(pinned, root, expectedEpoch);
        try {
        Map<String,Object> config = JsonCodec.parseObject(runtime.request("/config", null));
        Object video = config.get("video");
        Object rawSites = video instanceof Map ? ((Map<?,?>)video).get("sites") : config.get("sites");
        if (!(rawSites instanceof List<?>)) throw new IOException("猫源没有返回视频站点清单");
        List<Map<String,Object>> sites = new ArrayList<>();
        String prefix = "cat_" + hash("SHA-256", initial.url.getBytes(StandardCharsets.UTF_8)).substring(0, 12) + "_";
        Map<String,Boolean> seen = new LinkedHashMap<>();
        for (Object raw : (List<?>)rawSites) {
            if (!(raw instanceof Map<?,?> item) || Boolean.FALSE.equals(item.get("enable"))) continue;
            String route = text(item.get("api"));
            if (!validRoute(route)) continue;
            String key = text(item.get("key"));
            if (key.isBlank()) key = hash("SHA-256", route.getBytes(StandardCharsets.UTF_8)).substring(0, 12);
            if (seen.put(key, true) != null) continue;
            Map<String,Object> site = new LinkedHashMap<>();
            site.put("key", prefix + key); site.put("name", text(item.get("name")));
            site.put("type", 3); site.put("api", "catnode");
            site.put("ext", pinned.descriptor(route, item.get("ext")));
            for (String field : List.of("searchable", "quickSearch", "filterable", "changeable", "categories", "style")) {
                if (item.containsKey(field)) site.put(field, item.get(field));
            }
            sites.add(site);
        }
        if (sites.isEmpty()) throw new IOException("猫源未返回可用的视频站点");
        sites.add(Map.of("key", prefix + "settings", "name", "猫源配置（本机网页）", "type", 3,
                "api", "catnode", "searchable", 0, "quickSearch", 0,
                "ext", pinned.descriptor("@settings", null)));
        return JsonCodec.stringify(Map.of("sites", sites));
        } catch (Exception error) {
            synchronized (POOL_LOCK) { ACTIVE.values().removeIf(value -> value == runtime); }
            runtime.close();
            throw error;
        }
    }

    private void initialize(LocalBundle local) throws Exception {
        if (starting.compareAndSet(false, true)) {
            try { boot(local); ready.complete(null); }
            catch (Exception error) { ready.completeExceptionally(error); throw error; }
        }
        try { ready.get(90, TimeUnit.SECONDS); }
        catch (java.util.concurrent.ExecutionException error) {
            if (error.getCause() instanceof Exception cause) throw cause;
            throw new IOException("Cat source startup failed", error);
        }
        if (closed) throw new IOException("Cat source was stopped");
    }

    private void boot(LocalBundle local) throws Exception {
        String sourceId = hash("SHA-256", source.url.getBytes(StandardCharsets.UTF_8)).substring(0, 24);
        File directory = new File(root, sourceId);
        String versionName = source.configMd5 == null ? source.md5 : (source.md5 + "-" + source.configMd5);
        File version = new File(directory, "code/" + versionName);
        File state = new File(directory, "state");
        Files.createDirectories(version.toPath());
        Files.createDirectories(state.toPath());
        File script = new File(version, "index.js");
        File config = (source.configMd5 != null || local != null) ? new File(version, "index.config.js") : null;
        if (local == null) {
            ensureVerified(script, source.scriptUri(), source.md5);
            if (config != null) ensureVerified(config, source.configUri(), source.configMd5);
        } else {
            LocalBundle.checkDirectories(state.toPath());
            local.install(version.toPath());
        }
        File runner = new File(root, "runner.cjs");
        synchronized (POOL_LOCK) {
            try (InputStream in = CatNodeRuntime.class.getResourceAsStream("/catnode/runner.cjs")) {
                if (in == null) throw new IOException("Cat runtime resource missing");
                byte[] bytes = in.readAllBytes();
                if (local != null) {
                    LocalBundle.replace(runner.toPath(), bytes);
                } else if (!runner.isFile() || !java.util.Arrays.equals(Files.readAllBytes(runner.toPath()), bytes)) {
                    Files.createDirectories(root.toPath()); Files.write(runner.toPath(), bytes);
                }
            }
        }
        List<String> command = new ArrayList<>(List.of(nodeExecutable(), "--max-old-space-size=256", "--permission",
                "--allow-fs-read=" + runner.getAbsolutePath(), "--allow-fs-read=" + directory.getAbsolutePath(),
                "--allow-fs-write=" + state.getAbsolutePath(), runner.getAbsolutePath()));
        ProcessBuilder builder = new ProcessBuilder(command).directory(state);
        Map<String,String> env = builder.environment();
        if (local != null) {
            command.add(1, "--no-global-search-paths");
            env.keySet().removeIf(key -> !List.of("SYSTEMROOT", "WINDIR", "SYSTEMDRIVE", "PATH",
                    "HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "ALL_PROXY").contains(key.toUpperCase(Locale.ROOT)));
            env.put("CATPAW_CUSTOM_SPIDER_ENABLED", "false");
        }
        proxyGeneration = FallbackProxySelector.applyChildEnvironment(env);
        if (env.containsKey("XIUGOU_OUTBOUND_PROXY_MODE")) command.add(1, "--use-env-proxy");
        builder.command(command);
        env.remove("NODE_OPTIONS"); env.remove("NODE_V8_COVERAGE");
        for (String variable : List.of("APPDATA", "LOCALAPPDATA", "USERPROFILE", "HOME", "TMP", "TEMP")) {
            File isolated = new File(state, variable.toLowerCase(Locale.ROOT));
            Files.createDirectories(isolated.toPath()); env.put(variable, isolated.getAbsolutePath());
        }
        env.put("NODE_PATH", state.getAbsolutePath());
        builder.redirectError(ProcessBuilder.Redirect.DISCARD);
        synchronized (lifecycle) {
            if (closed || Thread.currentThread().isInterrupted()) throw new IOException("Cat source load cancelled");
            process = LineProcess.start(builder, "cat-node");
        }
        Map<String,Object> boot = new LinkedHashMap<>();
        boot.put("bundle", script.getAbsolutePath());
        if (config != null) boot.put("config", config.getAbsolutePath());
        boot.put("state", state.getAbsolutePath());
        if (local != null) {
            boot.put("localPins", Map.of("script", LocalBundle.SCRIPT_SHA, "config", LocalBundle.CONFIG_SHA));
        }
        process.send(JsonCodec.stringify(boot));
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(60);
        while (!closed && System.nanoTime() < deadline) {
            String line = process.readLine(1000);
            if (line == null) {
                if (!process.isAlive()) throw new IOException("猫源Node进程启动失败（需要Node 22+），请检查运行时");
                continue;
            }
            if (!line.startsWith(READY_PREFIX)) continue;
            Map<String,Object> frame = JsonCodec.parseObject(line.substring(READY_PREFIX.length()));
            if ("error".equals(frame.get("type"))) throw new IOException("猫源加载失败：" + frame.get("error"));
            if (!"ready".equals(frame.get("type"))) continue;
            port = port(frame.get("port")); controlPort = port(frame.get("controlPort"));
            return;
        }
        throw new IOException("猫源启动超时或已取消");
    }

    int port() { return port; }
    String configUrl() { return "http://127.0.0.1:" + controlPort + "/config"; }
    boolean isAlive() { return !closed && process != null && process.isAlive(); }
    java.util.concurrent.locks.Lock readLease() { return requests.readLock(); }

    CatNodeRuntime refreshed(long expectedEpoch) throws Exception {
        Map<String,Object> state;
        requests.readLock().lockInterruptibly();
        try {
            if (!isAlive()) return acquire(source, root, expectedEpoch);
            state = JsonCodec.parseObject(requestAt(controlPort, "/configuration-state", null));
        } finally { requests.readLock().unlock(); }
        boolean proxyChanged = proxyGeneration != FallbackProxySelector.generation();
        if (!proxyChanged && (!"restart".equals(state.get("reload"))
                || !(state.get("generation") instanceof Number generation)
                || generation.longValue() == 0)) return this;
        requests.writeLock().lockInterruptibly();
        try {
            // A source may retain module-level address caches even after /init.
            // Drain content calls, then replace only this bundle. Other sources keep running.
            if (isAlive()) {
                synchronized (POOL_LOCK) {
                    close();
                    ACTIVE.values().removeIf(value -> value == this);
                }
            }
            return acquire(source, root, expectedEpoch);
        } finally { requests.writeLock().unlock(); }
    }


    String siteRevision(String route) throws Exception {
        if (!validRoute(route)) throw new IOException("Invalid cat site route");
        String query = "/site-revision?route=" + java.net.URLEncoder.encode(route, StandardCharsets.UTF_8);
        Object revision = JsonCodec.parseObject(requestAt(controlPort, query, null)).get("revision");
        if (!(revision instanceof String value) || !value.matches("[0-9]+:[0-9]+")) {
            throw new IOException("Invalid cat site revision");
        }
        return value;
    }

    String request(String route, Map<String,Object> body) throws Exception {
        java.util.concurrent.locks.Lock lease = readLease();
        lease.lockInterruptibly();
        try { return requestWithEvents(route, body); }
        finally { lease.unlock(); }
    }

    private String requestWithEvents(String route, Map<String,Object> body) throws Exception {
        String requestId = java.util.UUID.randomUUID().toString();
        String result;
        String web;
        try { result = requestAt(port, route, body, requestId); }
        finally { web = drainEvents(requestId); }
        if (web != null && route.endsWith("/detail")) {
            return JsonCodec.stringify(Map.of("list", List.of(Map.of("vod_id", "cat-web-configuration",
                    "vod_name", "网页配置", "vod_pic", "", "vod_content",
                    "在本机浏览器打开配置页，保存后返回应用刷新站点。\n" + web))));
        }
        if (web != null && route.endsWith("/action")) return JsonCodec.stringify(Map.of("type", "web", "url", web));
        return result;
    }

    private String requestAt(int destination, String route, Map<String,Object> body) throws Exception {
        return requestAt(destination, route, body, null);
    }

    private String requestAt(int destination, String route, Map<String,Object> body, String requestId) throws Exception {
        if (!isAlive()) throw new IOException("猫源服务已停止，请重新打开站点");
        if (!route.startsWith("/") || route.startsWith("//") || route.contains("..") || route.contains("\\")) {
            throw new IOException("Invalid cat request path");
        }
        URI target = URI.create("http://127.0.0.1:" + destination + route);
        HttpURLConnection connection = (HttpURLConnection) URI.create(target.toASCIIString())
                .toURL().openConnection(Proxy.NO_PROXY);
        connection.setConnectTimeout(3000); connection.setReadTimeout(destination == controlPort ? 1500 : 45_000);
        connection.setInstanceFollowRedirects(false);
        if (requestId != null) connection.setRequestProperty("X-Xiugou-Request", requestId);
        try {
            if (body != null) {
                byte[] bytes = JsonCodec.stringify(body).getBytes(StandardCharsets.UTF_8);
                connection.setRequestMethod("POST"); connection.setDoOutput(true);
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                connection.setFixedLengthStreamingMode(bytes.length);
                try (var out = connection.getOutputStream()) { out.write(bytes); }
            }
            int status = connection.getResponseCode();
            if (status != 200) {
                Map<String,Object> errorBody = Map.of();
                try (InputStream in = connection.getErrorStream()) {
                    if (in != null) errorBody = JsonCodec.parseObject(new String(HttpBridge.readCapped(in), StandardCharsets.UTF_8));
                } catch (Exception ignored) { /* Raw bodies never cross the diagnostic boundary. */ }
                throw new CatNodeHttpException(status, route, errorBody);
            }
            try (InputStream in = connection.getInputStream()) {
                String result = new String(HttpBridge.readCapped(in), StandardCharsets.UTF_8);
                return result.replace("js2p://_WEB_", "http://127.0.0.1:" + port);
            }
        } finally { connection.disconnect(); }
    }

    private String drainEvents(String requestId) {
        String web = null;
        try {
            HttpURLConnection connection = (HttpURLConnection) URI.create("http://127.0.0.1:" + controlPort + "/events?requestId=" + requestId)
                    .toURL().openConnection(Proxy.NO_PROXY);
            connection.setConnectTimeout(500); connection.setReadTimeout(500);
            try (InputStream in = connection.getInputStream()) {
                Object value = JsonCodec.parse(new String(HttpBridge.readCapped(in), StandardCharsets.UTF_8));
                if (value instanceof List<?> events) for (Object raw : events) {
                    if (!(raw instanceof Map<?,?> event)) continue;
                    if ("toast".equals(event.get("type"))) UiBridge.get().onToast(text(event.get("text")));
                    if ("openWeb".equals(event.get("type"))) {
                        URI target = URI.create(text(event.get("url")));
                        if (("http".equals(target.getScheme()) || "https".equals(target.getScheme()))
                                && target.getHost() != null && target.getUserInfo() == null) {
                            web = "127.0.0.1".equals(target.getHost()) && target.getPort() == port
                                    && target.getPath().startsWith("/website") ? configUrl() : target.toASCIIString();
                        }
                    }
                }
            } finally { connection.disconnect(); }
        } catch (Exception ignored) { /* Optional UI feedback must not replace the site response. */ }
        return web;
    }

    @Override public void close() {
        LineProcess child;
        synchronized (lifecycle) { closed = true; child = process; }
        ready.completeExceptionally(new IOException("Cat source stopped"));
        if (child != null) {
            try {
                child.send("stop");
                long until = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(1000);
                boolean stopped = false, failed = false;
                while (System.nanoTime() < until) {
                    String line = child.readLine(20);
                    if (line != null && line.startsWith(READY_PREFIX)) {
                        Map<String,Object> status = JsonCodec.parseObject(line.substring(READY_PREFIX.length()));
                        if ("error".equals(status.get("type"))) failed = true;
                        if ("stopped".equals(status.get("type"))) { stopped = true; break; }
                    }
                    if (line == null && !child.isAlive()) break;
                }
                if (!stopped || failed) System.err.println("[CatNode] Final shutdown/profile synchronization was not confirmed");
            } catch (Exception ignored) {
                if (ignored instanceof InterruptedException) Thread.currentThread().interrupt();
            } finally { child.close(); }
        }
    }

    private static String nodeExecutable() throws Exception {
        String explicit = System.getProperty("xiugou.node", "");
        if (!explicit.isBlank()) return explicit;
        File own = new File(CatNodeRuntime.class.getProtectionDomain().getCodeSource().getLocation().toURI());
        String name = System.getProperty("os.name", "").toLowerCase(Locale.ROOT).contains("win") ? "node.exe" : "node";
        for (File candidate : List.of(new File(own.getParentFile(), "noderuntime/" + name),
                new File("companion/noderuntime/" + name))) {
            if (candidate.isFile()) return candidate.getAbsolutePath();
        }
        String path = System.getenv("PATH");
        for (String entry : (path == null ? "" : path).split(java.util.regex.Pattern.quote(File.pathSeparator))) {
            File candidate = new File(entry, name);
            if (candidate.isFile()) return candidate.getAbsolutePath();
        }
        throw new IOException("缺少猫源Node运行时，请使用包含noderuntime的完整程序目录");
    }

    private static void ensureVerified(File file, URI uri, String expected) throws Exception {
        if (expected == null) throw new IOException("Cat config MD5 missing");
        if (file.isFile() && file.length() <= HttpBridge.MAX_BODY_BYTES
                && hash("MD5", Files.readAllBytes(file.toPath())).equals(expected)) return;
        byte[] bytes = download(uri);
        if (!hash("MD5", bytes).equals(expected)) throw new IOException("猫源 MD5 校验失败：" + uri.getHost());
        File pending = new File(file.getParentFile(), file.getName() + ".tmp");
        Files.write(pending.toPath(), bytes);
        Files.move(pending.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING);
    }

    private static byte[] download(URI uri) throws Exception {
        byte[] bytes = download(uri, false);
        if (bytes == null) throw new IOException("猫源下载失败：" + uri.getHost());
        return bytes;
    }

    private static byte[] downloadOptional(URI uri) throws Exception {
        return download(uri, true);
    }

    private static byte[] download(URI uri, boolean optional) throws Exception {
        Exception last = null;
        boolean sawNotFound = false;
        List<URI> candidates = new ArrayList<>(); candidates.add(uri);
        String mirror = XptvSpider.jsDelivrMirror(uri.toString());
        if (mirror != null) candidates.add(URI.create(mirror));
        for (URI candidate : candidates) {
            ScriptHttpTransport transport = new ScriptHttpTransport(java.net.http.HttpClient.Redirect.NORMAL, null);
            try {
                var request = java.net.http.HttpRequest.newBuilder(candidate)
                        .timeout(java.time.Duration.ofSeconds(20)).header("User-Agent", "okhttp/5.5.0").build();
                var response = transport.send(request);
                try (InputStream in = response.body()) {
                    int code = response.statusCode();
                    if (code == 404 && optional) {
                        sawNotFound = true;
                        continue;
                    }
                    if (code != 200) throw new IOException("猫源下载 HTTP " + code);
                    return HttpBridge.readCapped(in);
                }
            } catch (IOException error) {
                if (FallbackProxySelector.explicit()) throw error;
                last = error;
            }
        }
        if (optional && sawNotFound && last == null) return null;
        throw new IOException("猫源下载失败：" + uri.getHost(), last);
    }

    private static URI sibling(String url, boolean config, boolean checksum) {
        URI uri = URI.create(url);
        String path = uri.getRawPath();
        path = path.substring(0, path.length() - 4);
        if (config) path = path.substring(0, path.length() - 3) + ".config.js";
        if (checksum) path += ".md5";
        return URI.create(uri.getScheme() + "://" + uri.getRawAuthority() + path
                + (uri.getRawQuery() == null ? "" : "?" + uri.getRawQuery()));
    }

    private static String digest(String value) throws IOException {
        String normalized = value == null ? "" : value.trim().toLowerCase(Locale.ROOT);
        if (!normalized.matches("[a-f0-9]{32}")) throw new IOException("猫源 MD5 校验文件无效");
        return normalized;
    }
    static boolean validRoute(String route) {
        if (route == null || !route.startsWith("/spider/")) return false;
        try {
            URI uri = URI.create(route);
            return uri.getRawQuery() == null && uri.getRawFragment() == null
                    && uri.getPath().matches("/spider/[\\p{L}\\p{N}_-]+(?:/[0-9]+)?");
        } catch (IllegalArgumentException error) { return false; }
    }
    static String text(Object value) { return value == null ? "" : String.valueOf(value); }
    private static int port(Object value) throws IOException {
        int port = value instanceof Number ? ((Number)value).intValue() : 0;
        if (port < 1 || port > 65535) throw new IOException("Invalid cat port");
        return port;
    }
    static String hash(String algorithm, byte[] bytes) {
        try { return HexFormat.of().formatHex(MessageDigest.getInstance(algorithm).digest(bytes)); }
        catch (Exception error) { throw new IllegalStateException(error); }
    }
}
