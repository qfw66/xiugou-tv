package com.fongmi.companion;

import com.github.catvod.net.Net;
import com.sun.net.httpserver.Headers;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.net.BindException;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.WeakHashMap;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

/**
 * 载荷的 IPv4 回环代理。每个 ClassLoader 单独持有监听端口和载荷状态。
 * <p>优先使用 {@code ProxyOrigin.proxy(Map)}；URL 构造与分发分离的载荷由 {@code Proxy.proxy(Map)} 处理。
 * 旧载荷在 9978–9999 探测 {@code /proxy?do=ck}，新载荷可直接向宿主读取自己的端口。
 */
public final class GuardProxyServer {

    private static final int PORT_MIN = 9978;
    private static final int PORT_MAX = 10000; // exclusive
    /** Legacy streams need EOF to establish length for small playlists and seekable media. */
    private static final int MAX_BUFFERED_BYTES = 16 * 1024 * 1024;
    private static final int STREAM_BLOCK = 32 * 1024;
    private static final Pattern SINGLE_RANGE = Pattern.compile("bytes=([0-9]*)-([0-9]*)", Pattern.CASE_INSENSITIVE);
    private static final Pattern MEDIA_CONTENT_RANGE = Pattern.compile("bytes ([0-9]+)-([0-9]+)/([0-9]+)");
    private static final Pattern UNSATISFIED_CONTENT_RANGE = Pattern.compile("bytes \\*/([0-9]+)");
    private static final Set<String> QUARK_PAN_FIELDS = Set.of("do", "type", "site", "shareId", "fileId", "fileToken");
    private static final Pattern PAN_UPSTREAM_ERROR = Pattern.compile("response code: ([45][0-9]{2})");

    private static final Map<ClassLoader, HttpServer> SERVERS = new ConcurrentHashMap<>();
    private static final Map<ClassLoader, Integer> PORTS = new ConcurrentHashMap<>();
    private static final Map<ClassLoader, Method> PROXY_METHODS = new ConcurrentHashMap<>();
    private static final Map<ClassLoader, QuarkUdfMedia> UDF_ROUTES = new ConcurrentHashMap<>();
    /** 每个 loader 实际托管的代理类（加固载荷 ProxyOrigin，或普通 jar 的 Proxy）。 */
    private static final Map<ClassLoader, Class<?>> PROXY_CLASSES = new ConcurrentHashMap<>();
    /** HttpServer.stop 不会关闭外部执行器，须随服务一起显式关闭。 */
    private static final Map<ClassLoader, ExecutorService> POOLS = new ConcurrentHashMap<>();
    /** 单个载荷代理的并发处理线程上限（播放器一般 1~4 路并发），超出排队。 */
    private static final int MAX_HANDLER_THREADS = 16;
    /** 缓存无可用处理器或监听失败的载荷，避免反复占用端口。 */
    private static final Map<ClassLoader, String> BLOCKED = new ConcurrentHashMap<>();
    /** 端口注入失败原因：已知不可注入时不再反复尝试。 */
    private static final Map<ClassLoader, String> INJECT_FAILED = new ConcurrentHashMap<>();
    /** 成员清单只打印一次（按 ProxyOrigin 类身份）。 */
    private static final Set<Class<?>> MEMBERS_LOGGED =
            Collections.newSetFromMap(new WeakHashMap<Class<?>, Boolean>());

    private static final Pattern PORT_NAME =
            Pattern.compile("(?i)^(yq|port|proxyport|serverport|localport|proxy_port|port_yq)$");
    private static final Pattern METHOD_HINT = Pattern.compile("(?i).*(port|init).*");

    private GuardProxyServer() {
    }

    /** 启动该载荷自己的回环代理；没有可用处理器的载荷不占用端口。 */
    public static void ensureStarted(ClassLoader loader) {
        if (loader == null) return;
        if (SERVERS.containsKey(loader)) {
            // 幂等：init 之后再次调用只做「端口是否被载荷改写」的复核。
            reassertPort(loader);
            return;
        }
        if (BLOCKED.containsKey(loader)) return;
        synchronized (GuardProxyServer.class) {
            if (SERVERS.containsKey(loader)) {
                reassertPort(loader);
                return;
            }
            if (BLOCKED.containsKey(loader)) return;
            Class<?> origin = loadProxyClass(loader, "ProxyOrigin");
            Method preferred = proxyHandler(origin);
            Method proxy = preferred != null ? preferred : proxyHandler(loadProxyClass(loader, "Proxy"));
            if (proxy == null) {
                if (origin != null) {
                    String why = "载荷没有可用的静态 Object[] proxy(Map)";
                    BLOCKED.put(loader, why);
                    ParseStage.fail(ParseStage.PROXY, why);
                    System.err.println("[GuardProxy] skip: " + why);
                }
                return;
            }
            Class<?> proxyClass = proxy.getDeclaringClass();
            HttpServer server = null;
            ExecutorService pool = null;
            try {
                server = bindFreePort();
                int port = server.getAddress().getPort();
                // ProxyOrigin.Gc() 的判据：yq >= 9978 直接复用，否则从 9978 逐个探测到 10000。
                // 因此这里必须落在 [9978,10000)，否则载荷会反复探测并把 yq 留在无效值。
                ThreadPoolExecutor bounded = new ThreadPoolExecutor(
                        MAX_HANDLER_THREADS, MAX_HANDLER_THREADS, 30, TimeUnit.SECONDS,
                        new LinkedBlockingQueue<>(), r -> {
                    Thread t = new Thread(r, "guard-proxy-" + port);
                    t.setDaemon(true);
                    return t;
                });
                bounded.allowCoreThreadTimeOut(true);
                pool = bounded;
                server.setExecutor(pool);
                var udf = new QuarkUdfMedia();
                server.createContext("/", exchange -> handle(exchange, proxy, udf));
                // ① 先把服务起起来：代理可用性**不依赖**端口注入是否成功。
                //    历史实现先 setPort 再 start，一旦载荷的端口字段不叫 yq（wexguard 变体），
                //    注入异常会把整个服务一起掐死，而端口已经 bind 占住且不释放。
                server.start();
                SERVERS.put(loader, server);
                PORTS.put(loader, port);
                PROXY_METHODS.put(loader, proxy);
                UDF_ROUTES.put(loader, udf);
                PROXY_CLASSES.put(loader, proxyClass);
                POOLS.put(loader, pool);
                System.out.println("[GuardProxy] started on 127.0.0.1:" + port
                        + " for payload " + proxyClass.getSimpleName() + " in " + loader);

                // ② 再尽力注入端口：让载荷的 getOwnProxyUrl()/内部自请求指向本服务。
                if (Boolean.getBoolean("tvm.companion.proxyDebug")) {
                    dumpMembersOnce(proxyClass);
                }
                Injection injection = injectPort(proxyClass, port);
                if (injection.ok) {
                    System.out.println("[GuardProxy] inject port ok via " + injection.via
                            + (injection.changed ? " (was " + injection.previous + ")" : " (unchanged)"));
                } else {
                    INJECT_FAILED.put(loader, injection.detail);
                    dumpMembersOnce(proxyClass);
                    ParseStage.fail(ParseStage.PROXY, "inject port failed: " + injection.detail);
                    System.err.println("[GuardProxy] inject port failed（服务仍在运行，靠载荷端口探测命中）: "
                            + injection.detail);
                }
            } catch (Throwable t) {
                PORTS.remove(loader);
                SERVERS.remove(loader);
                PROXY_METHODS.remove(loader);
                UDF_ROUTES.remove(loader);
                PROXY_CLASSES.remove(loader);
                POOLS.remove(loader);
                // 起服务本身失败：释放已绑定的端口，避免每次调用泄漏一个；并缓存失败，避免反复 bind
                if (server != null) {
                    try {
                        server.stop(0);
                    } catch (Throwable ignored) {
                    }
                }
                if (pool != null) pool.shutdownNow();
                BLOCKED.put(loader, String.valueOf(t));
                ParseStage.fail(ParseStage.PROXY, t.toString());
                System.err.println("[GuardProxy] start failed: " + t);
            }
        }
    }

    /**
     * init 之后复核端口：载荷可能在自己的初始化里把端口字段改回 -1 或另一个值。
     * 只有「之前注入成功」才复核；已知不可注入的不再反复尝试（避免刷屏）。
     */
    private static void reassertPort(ClassLoader loader) {
        Integer port = PORTS.get(loader);
        if (port == null || INJECT_FAILED.containsKey(loader)) return;
        try {
            Class<?> proxyClass = PROXY_CLASSES.get(loader);
            if (proxyClass == null) return;
            Injection injection = injectPort(proxyClass, port);
            if (!injection.ok) {
                INJECT_FAILED.put(loader, injection.detail);
                System.err.println("[GuardProxy] port re-inject failed: " + injection.detail);
            } else if (injection.changed) {
                System.out.println("[GuardProxy] port re-injected after init: " + port
                        + " (was " + injection.previous + ")");
            }
        } catch (Throwable ignored) {
        }
    }

    public static int portOf(ClassLoader loader) {
        Integer p = PORTS.get(loader);
        return p != null ? p : -1;
    }

    /** Resolves the payload loader hidden behind DexSpiderLoader's generic RPC wrapper. */
    public static ClassLoader payloadLoader(Object spider) {
        if (spider == null) return null;
        Class<?> wrapper = spider.getClass();
        if (!"com.fongmi.companion.DexSpiderLoader$GenericSpiderWrapper".equals(wrapper.getName())) {
            return wrapper.getClassLoader();
        }
        try {
            Field target = wrapper.getDeclaredField("target");
            if (target.trySetAccessible()) {
                Object payload = target.get(spider);
                if (payload != null) return payload.getClass().getClassLoader();
            }
        } catch (ReflectiveOperationException | RuntimeException ignored) {
        }
        return wrapper.getClassLoader();
    }

    private static Class<?> loadProxyClass(ClassLoader loader, String name) {
        try {
            Class<?> type = Class.forName("com.github.catvod.spider." + name, false, loader);
            return type.getClassLoader() == loader ? type : null;
        } catch (ClassNotFoundException | LinkageError | SecurityException absent) {
            return null;
        }
    }

    private static Method proxyHandler(Class<?> type) {
        if (type == null) return null;
        try {
            Method method = type.getDeclaredMethod("proxy", Map.class);
            return Modifier.isStatic(method.getModifiers()) && method.getReturnType() == Object[].class
                    && method.trySetAccessible() ? method : null;
        } catch (NoSuchMethodException | LinkageError | SecurityException unavailable) {
            return null;
        }
    }

    private static HttpServer bindFreePort() throws Exception {
        Throwable last = null;
        for (int port = PORT_MIN; port < PORT_MAX; port++) {
            try {
                return HttpServer.create(new InetSocketAddress("127.0.0.1", port), 64);
            } catch (BindException busy) {
                last = busy;
            }
        }
        throw new IllegalStateException("no free port in " + PORT_MIN + "-" + (PORT_MAX - 1), last);
    }

    /** 端口注入结果。 */
    private static final class Injection {
        final boolean ok;
        final boolean changed;
        final int previous;
        final String via;
        final String detail;

        private Injection(boolean ok, boolean changed, int previous, String via, String detail) {
            this.ok = ok;
            this.changed = changed;
            this.previous = previous;
            this.via = via;
            this.detail = detail;
        }

        static Injection ok(boolean changed, int previous, String via) {
            return new Injection(true, changed, previous, via, "");
        }

        static Injection fail(String detail) {
            return new Injection(false, false, 0, "", detail);
        }
    }

    /**
     * 端口注入：不再假设字段名是 {@code yq}。
     *
     * <p>ftyguard 载荷是 {@code static int yq}，但 wexguard 变体的字段名不同
     * （实测 {@code NoSuchFieldException: yq}）。这里按「名字匹配 → 值为 -1 的占位
     * int → 静态 setter」三级降级，每一步都**写入后读回校验**。
     * {@code static final} 在 JDK 21 反射不可写，候选里直接排除。
     */
    private static Injection injectPort(Class<?> proxyClass, int port) {
        List<Field> candidates = portCandidates(proxyClass);
        StringBuilder seen = new StringBuilder();
        for (Field f : candidates) {
            if (seen.length() > 0) seen.append(", ");
            seen.append(describe(f));
            int previous;
            try {
                Object now = f.get(null);
                previous = now instanceof Number ? ((Number) now).intValue() : Integer.MIN_VALUE;
            } catch (Throwable t) {
                continue;
            }
            if (previous == port) {
                Integer exposed = readPort(proxyClass);
                if (exposed == null || exposed == port) {
                    return Injection.ok(false, previous, "field " + f.getName());
                }
                // 字段值是我们写的，但载荷暴露的端口不同：继续往下写（可能被 init 重置过）
            }
            try {
                f.setAccessible(true);
                if (f.getType() == int.class) {
                    f.setInt(null, port);
                } else {
                    f.set(null, Integer.valueOf(port));
                }
                Object now = f.get(null);
                if (now instanceof Number && ((Number) now).intValue() == port) {
                    Integer exposed = readPort(proxyClass);
                    if (exposed == null || exposed == port) {
                        return Injection.ok(true, previous, "field " + f.getName()
                                + (exposed != null ? "（getPort 复核通过）" : ""));
                    }
                }
            } catch (Throwable writeFailed) {
                // 例如 static final / 类初始化失败：记下原因并继续下一个候选
            }
        }
        for (String name : new String[]{"setPort", "setProxyPort", "port", "initPort"}) {
            try {
                Method m = proxyClass.getDeclaredMethod(name, int.class);
                m.setAccessible(true);
                m.invoke(null, port);
                return Injection.ok(true, 0, "method " + name + "(int)");
            } catch (Throwable ignored) {
            }
        }
        if (Integer.valueOf(port).equals(readPort(proxyClass))) {
            return Injection.ok(false, port, "getPort()");
        }
        return Injection.fail("没有可写的静态 int 字段或 setter; candidates=[" + seen + "]");
    }

    /** 端口候选：名字匹配的优先，其次是「值为 -1（未设置）」的静态 int。 */
    private static List<Field> portCandidates(Class<?> proxyClass) {
        List<Field> all = new ArrayList<>();
        List<Field> named = new ArrayList<>();
        List<Field> unset = new ArrayList<>();
        for (Class<?> c = proxyClass; c != null && c != Object.class; c = c.getSuperclass()) {
            for (Field f : c.getDeclaredFields()) {
                int mod = f.getModifiers();
                if (!Modifier.isStatic(mod) || Modifier.isFinal(mod)) continue;
                if (f.getType() != int.class && f.getType() != Integer.class) continue;
                all.add(f);
                if (PORT_NAME.matcher(f.getName()).matches()) {
                    named.add(f);
                    continue;
                }
                // 只接受「-1」这种明确的未设置哨兵；0 更可能是计数器，写进去会污染载荷状态
                try {
                    f.setAccessible(true);
                    Object v = f.get(null);
                    if (v instanceof Number && ((Number) v).intValue() == -1) unset.add(f);
                } catch (Throwable ignored) {
                }
            }
        }
        List<Field> result = new ArrayList<>(named);
        result.addAll(unset);
        // 唯一静态 int 字段：没有别的候选时它就是端口的事实候选。
        // 实测 wexguard 载荷：{fields=[b:int=0] methods=[init(0), getPort(0)]}，
        // 且写入后可用 getPort() 复核，因此「值不是 -1」不再是硬性排除条件。
        if (result.isEmpty() && all.size() == 1) {
            result.add(all.get(0));
        }
        return result;
    }

    /**
     * 载荷若用 {@code getPort()} 暴露端口，写字段后必须由它复核 ——
     * 否则可能写进了同名的无关字段（如计数器），把载荷状态改坏。
     */
    private static Integer readPort(Class<?> proxyClass) {
        try {
            Method m = proxyClass.getDeclaredMethod("getPort");
            m.setAccessible(true);
            Object v = m.invoke(null);
            if (v instanceof Number) return ((Number) v).intValue();
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static String describe(Field f) {
        String value;
        try {
            f.setAccessible(true);
            value = String.valueOf(f.get(null));
        } catch (Throwable t) {
            value = "?";
        }
        String type = f.getType() == int.class ? "int" : f.getType().getSimpleName();
        return f.getName() + ":" + type + (Modifier.isFinal(f.getModifiers()) ? ":final" : "") + "=" + value;
    }

    /** 一次性打印 ProxyOrigin 的静态 int/String 字段与 port/init 方法，供排查用。 */
    private static void dumpMembersOnce(Class<?> proxyClass) {
        if (!MEMBERS_LOGGED.add(proxyClass)) return;
        StringBuilder fields = new StringBuilder();
        for (Class<?> c = proxyClass; c != null && c != Object.class; c = c.getSuperclass()) {
            for (Field f : c.getDeclaredFields()) {
                if (!Modifier.isStatic(f.getModifiers())) continue;
                if (f.getType() != int.class && f.getType() != Integer.class && f.getType() != String.class) continue;
                if (fields.length() > 0) fields.append(", ");
                fields.append(describe(f));
            }
        }
        StringBuilder methods = new StringBuilder();
        for (Method m : proxyClass.getDeclaredMethods()) {
            if (!Modifier.isStatic(m.getModifiers())) continue;
            if (!METHOD_HINT.matcher(m.getName()).matches()) continue;
            if (methods.length() > 0) methods.append(", ");
            methods.append(m.getName()).append('(').append(m.getParameterCount()).append(')');
        }
        System.out.println("[GuardProxy] ProxyOrigin members: fields=[" + fields + "] methods=[" + methods + "]"
                + (readPort(proxyClass) != null ? " getPort=" + readPort(proxyClass) : ""));
    }

    /** 配置切换 / 加载器清理时释放所有本地代理，避免端口与线程泄漏。 */
    public static void releaseAll() {
        synchronized (GuardProxyServer.class) {
            PORTS.clear();
            for (HttpServer server : SERVERS.values()) {
                try {
                    server.stop(0);
                } catch (Throwable ignored) {
                }
            }
            for (ExecutorService pool : POOLS.values()) {
                pool.shutdownNow();
            }
            POOLS.clear();
            SERVERS.clear();
            PROXY_METHODS.clear();
            UDF_ROUTES.clear();
            PROXY_CLASSES.clear();
            BLOCKED.clear();
            INJECT_FAILED.clear();
            MEMBERS_LOGGED.clear();
        }
    }

    static void release(ClassLoader loader) {
        synchronized (GuardProxyServer.class) {
            HttpServer server = SERVERS.remove(loader);
            PORTS.remove(loader);
            PROXY_METHODS.remove(loader);
            UDF_ROUTES.remove(loader);
            Class<?> proxy = PROXY_CLASSES.remove(loader);
            if (proxy != null) MEMBERS_LOGGED.remove(proxy);
            BLOCKED.remove(loader);
            INJECT_FAILED.remove(loader);
            ExecutorService pool = POOLS.remove(loader);
            if (server != null) {
                try { server.stop(0); } catch (RuntimeException ignored) {}
            }
            if (pool != null) pool.shutdownNow();
        }
    }

    /** 端口是否由本类起的载荷代理服务占用（{@link NetdiskProxyUnwrap} 据此不拆自家代理）。 */
    public static boolean ownsPort(int port) {
        return PORTS.containsValue(port);
    }

    /** 路径式代理入口前缀：`/proxy/<base64url(query)>`。 */
    public static final String TOKEN_PREFIX = "/proxy/";

    private static final java.util.regex.Pattern LOCAL_PROXY_URL = java.util.regex.Pattern.compile(
            "http://127\\.0\\.0\\.1:(\\d+)/proxy\\?([^\"'\\s\\\\]+)");

    /**
     * 把载荷生成的 `http://127.0.0.1:<port>/proxy?do=..&url=..` 改写为
     * `http://127.0.0.1:<port>/proxy/<base64url(query)>`。
     *
     * 原因：mpv（media_kit 走 loadfile）会把 URL 里第一个 `&` 之后的内容丢掉，
     * 实测请求行只剩 `GET /proxy?do=m3u8`，载荷因此拿不到 url 参数，返回空流，
     * 播放器报 "Failed to recognize file format."。路径里没有 `&`，可以完整保留。
     */
    public static String rewriteLocalProxyUrls(String text) {
        if (text == null || text.indexOf("/proxy?") < 0) return text;
        java.util.regex.Matcher matcher = LOCAL_PROXY_URL.matcher(text);
        StringBuilder out = new StringBuilder(text.length() + 128);
        while (matcher.find()) {
            String query = matcher.group(2);
            String token = java.util.Base64.getUrlEncoder().withoutPadding()
                    .encodeToString(query.getBytes(StandardCharsets.UTF_8));
            matcher.appendReplacement(out, java.util.regex.Matcher.quoteReplacement(
                    "http://127.0.0.1:" + matcher.group(1) + TOKEN_PREFIX + token));
        }
        matcher.appendTail(out);
        return out.toString();
    }

    static String prepareQuarkUdfPlayback(String result, ClassLoader loader) {
        if (loader == null || !result.stripLeading().startsWith("{")) return result;
        Method proxy = PROXY_METHODS.get(loader);
        QuarkUdfMedia udf = UDF_ROUTES.get(loader);
        if (proxy == null || udf == null || !QuarkUdfMedia.available()) return result;
        try {
            var play = new org.json.JSONObject(result);
            if (!"video/x-iso".equalsIgnoreCase(play.optString("format")) || !"0".equals(play.optString("parse", "0"))
                    || !"0".equals(play.optString("jx", "0")) || !(play.opt("url") instanceof String address)
                    || address.length() > 16 * 1024) return result;
            URI uri = URI.create(address);
            String path = uri.getRawPath();
            int port = portOf(loader);
            if (!"http".equals(uri.getScheme()) || !"127.0.0.1".equals(uri.getHost()) || port <= 0 || uri.getPort() != port
                    || uri.getRawUserInfo() != null || uri.getRawQuery() != null || uri.getRawFragment() != null
                    || path == null || !path.startsWith(TOKEN_PREFIX)) return result;
            var params = parseQuery(decodeToken(path.substring(TOKEN_PREFIX.length())));
            if (!isQuarkPanPlayback(path, proxy, params)) return result;
            // The member URL binds the headers which passed detection; player reopen/seek can omit them.
            addQuarkPanPlaybackHeaders(params, quarkPlayHeaders(play));
            var member = QuarkUdfMedia.inspect(params, span -> openQuarkDisc(proxy, params, span));
            if (member == null || UDF_ROUTES.get(loader) != udf) return result;
            String id = udf.publish(member);
            String query = "do=" + QuarkUdfMedia.OPERATION + "&id=" + id;
            play.put("url", rewriteLocalProxyUrls("http://127.0.0.1:" + port + "/proxy?" + query));
            play.put("format", QuarkUdfMedia.TYPE);
            System.out.println("[GuardProxy] quark-stage=udf-member bytes=" + member.length() + " extents=" + member.extents().size());
            return play.toString();
        } catch (Exception failed) {
            System.err.println("[GuardProxy] quark-stage=udf-inspect cause=" + failed.getClass().getSimpleName());
            return result;
        }
    }

    private static Headers quarkPlayHeaders(org.json.JSONObject play) throws org.json.JSONException {
        Object field = play.opt("header");
        if (field == null || field == org.json.JSONObject.NULL) field = play.opt("headers");
        if (field instanceof String text) field = new org.json.JSONTokener(text).nextValue();
        var result = new Headers();
        if (!(field instanceof org.json.JSONObject headers)) return result;
        for (var keys = headers.keys(); keys.hasNext();) {
            if (!(keys.next() instanceof String key)) continue;
            if (!("Referer".equalsIgnoreCase(key) || "User-Agent".equalsIgnoreCase(key) || "Cookie".equalsIgnoreCase(key))) continue;
            if (headers.opt(key) instanceof String value && value.length() <= 8192
                    && value.chars().allMatch(c -> c == '\t' || c >= 32 && c < 127)) result.add(key, value);
        }
        return result;
    }

    private static QuarkPanTransfer.Body openQuarkDisc(Method proxy, Map<String, String> params, Span span) throws IOException {
        Object[] response;
        try {
            response = QuarkPanTransfer.invoke(false, "bytes=" + span.start + "-" + span.end,
                    () -> invokeProxy(proxy, new LinkedHashMap<>(params)));
        } catch (IOException io) {
            throw io;
        } catch (Exception failure) {
            if (failure instanceof InterruptedException) Thread.currentThread().interrupt();
            throw new IOException("Cannot open Quark image range", failure);
        }
        if (response != null && response.length >= 3 && response[2] instanceof InputStream in) {
            if (response[0] instanceof Number status && status.intValue() == 200 && in instanceof QuarkPanTransfer.Body body
                    && body.hasVerifiedRange() && body.total() > 0 && body.span().equals(span)) return body;
            in.close();
        }
        throw new IOException("Unverified Quark image range");
    }

    private static void sendQuarkUdf(HttpExchange exchange, Method proxy, QuarkUdfMedia.Member member) {
        boolean head = "HEAD".equalsIgnoreCase(exchange.getRequestMethod());
        try {
            if (!head && !"GET".equalsIgnoreCase(exchange.getRequestMethod())) {
                exchange.getResponseHeaders().set("Allow", "GET, HEAD");
                sendText(exchange, 405, "Method not allowed");
                return;
            }
            Span wanted = parseRange(requestedRange(exchange), member.length());
            if (wanted == Span.UNSATISFIABLE) {
                sendUnsatisfiable(exchange, QuarkUdfMedia.TYPE, member.length());
                return;
            }
            Span span = wanted == null ? new Span(0, member.length() - 1) : wanted;
            try (var body = member.open(span, part -> openQuarkDisc(proxy, member.params(), part))) {
                sendRangedMedia(exchange, body, QuarkUdfMedia.TYPE, head, wanted, new MediaRange(span, member.length()), "quark-udf");
            }
        } catch (IOException failure) {
            failQuarkPanPlayback(exchange, failure);
        } finally {
            exchange.close();
        }
    }

    private static String requestedRange(HttpExchange exchange) {
        List<String> ranges = exchange.getRequestHeaders().get("Range");
        // Range applies to GET. Without a validator we cannot honor If-Range.
        return "GET".equalsIgnoreCase(exchange.getRequestMethod()) && ranges != null && ranges.size() == 1
                && !exchange.getRequestHeaders().containsKey("If-Range") ? ranges.get(0) : null;
    }

    /** 载荷配置中心入口：`http://<局域网 IP>:19988~19997/config`（载荷自带的 NanoHTTPD）。 */
    private static final java.util.regex.Pattern CONFIG_CENTER_URL = java.util.regex.Pattern.compile(
            "http://(?:\\d{1,3}(?:\\.\\d{1,3}){3}|localhost|\\[[0-9A-Fa-f:]+\\]):(?:1998[89]|1999[0-7])/config(?![\\w/])");

    /** 仅在 BiliYs 的载荷代理和 mpd handler 已就绪时改写 B 站代理指令。 */
    private static String rewriteBiliProxyUrls(String text, ClassLoader loader) {
        int port = portOf(loader);
        if (text == null || port <= 0 || !hasBiliYsProxyHandler(loader)
                || !text.contains("proxy://")) return text;
        try {
            org.json.JSONObject play = new org.json.JSONObject(text);
            boolean[] changed = {false};
            Object urls = play.opt("url");
            Object rewritten = rewriteBiliProxyValue(urls, port, changed);
            if (!changed[0]) return text;
            play.put("url", rewritten);
            return play.toString();
        } catch (Exception ignored) {
            return text;
        }
    }

    private static boolean hasBiliYsProxyHandler(ClassLoader loader) {
        if (loader == null) return false;
        Class<?> origin = PROXY_CLASSES.get(loader);
        Method registered = PROXY_METHODS.get(loader);
        if (origin == null || registered == null
                || !"com.github.catvod.spider.ProxyOrigin".equals(origin.getName())
                || registered.getDeclaringClass() != origin) return false;
        return proxyHandler(loadProxyClass(loader, "BiliYs")) != null;
    }

    private static Object rewriteBiliProxyValue(Object value, int port, boolean[] changed)
            throws org.json.JSONException {
        if (value instanceof String address) {
            final String prefix = "proxy://";
            if (!address.startsWith(prefix)) return value;
            String query = address.substring(prefix.length());
            Map<String, String> params = parseQuery(query);
            if (!"biliys".equals(params.get("do")) || !"mpd".equals(params.get("type"))) {
                return value;
            }
            String token = java.util.Base64.getUrlEncoder().withoutPadding()
                    .encodeToString(query.getBytes(StandardCharsets.UTF_8));
            changed[0] = true;
            return "http://127.0.0.1:" + port + TOKEN_PREFIX + token;
        }
        if (value instanceof org.json.JSONArray array) {
            for (int i = 0; i < array.length(); i++) {
                array.put(i, rewriteBiliProxyValue(array.opt(i), port, changed));
            }
            return array;
        }
        if (value instanceof org.json.JSONObject object) {
            for (var keys = object.keys(); keys.hasNext();) {
                Object keyValue = keys.next();
                if (!(keyValue instanceof String key)) continue;
                object.put(key, rewriteBiliProxyValue(object.opt(key), port, changed));
            }
        }
        return value;
    }

    /**
     * 改写已注册代理的回环 URL、BiliYs MPD 命令和载荷配置中心入口。
     * BiliYs scheme 只有在本 loader 的 ProxyOrigin 与 BiliYs handler 均就绪时才转换。
     */
    public static String rewriteLocalProxyUrls(String text, ClassLoader loader) {
        String out = rewriteBiliProxyUrls(rewriteLocalProxyUrls(text), loader);
        if (out == null || out.indexOf("/config") < 0) return out;
        return rewriteConfigCenterUrls(out, proxyPortFor(loader));
    }

    /** 把配置中心入口换成本机代理端口 [port] 上的配置页；[port] 无效时原样返回。 */
    static String rewriteConfigCenterUrls(String text, int port) {
        if (text == null || port <= 0 || text.indexOf("/config") < 0) return text;
        return CONFIG_CENTER_URL.matcher(text).replaceAll(java.util.regex.Matcher.quoteReplacement(
                "http://127.0.0.1:" + port + "/proxy?do=pan&action=config"));
    }

    /** [loader] 或其祖先加载器上起的代理端口；没有返回 -1。 */
    static int proxyPortFor(ClassLoader loader) {
        for (int depth = 0; loader != null && depth < 8; depth++, loader = loader.getParent()) {
            Integer p = PORTS.get(loader);
            if (p != null) return p;
        }
        return -1;
    }

    private static String decodeToken(String token) {
        try {
            byte[] raw = java.util.Base64.getUrlDecoder().decode(token);
            return new String(raw, StandardCharsets.UTF_8);
        } catch (Throwable t) {
            return null;
        }
    }

    /** 调用载荷的代理处理器，并把反射异常还原成真实原因。 */
    private static Object[] invokeProxy(Method proxy, Map<String, String> params) throws Exception {
        try {
            return (Object[]) proxy.invoke(null, params);
        } catch (InvocationTargetException ite) {
            Throwable cause = ite.getCause() != null ? ite.getCause() : ite;
            if (cause instanceof Exception) throw (Exception) cause;
            throw new RuntimeException(cause);
        }
    }

    private static boolean isQuarkPanPlayback(String path, Method proxy, Map<String, String> params) {
        return path.startsWith(TOKEN_PREFIX) && "com.github.catvod.spider.Proxy".equals(proxy.getDeclaringClass().getName())
                && params.keySet().equals(QUARK_PAN_FIELDS) && "pan".equals(params.get("do"))
                && "2".equals(params.get("type")) && "quark".equals(params.get("site"))
                && !params.get("shareId").isBlank() && !params.get("fileId").isBlank() && !params.get("fileToken").isBlank();
    }

    private static void addQuarkPanPlaybackHeaders(Map<String, String> params, Headers headers) {
        // Pan.proxy uses this map for the CDN request; do not forward browser or unrelated loopback headers.
        String referer = singleHeader(headers, "Referer");
        String userAgent = singleHeader(headers, "User-Agent");
        if ((!"https://pan.quark.cn/".equalsIgnoreCase(referer) && !"https://pan.quark.cn".equalsIgnoreCase(referer))
                || userAgent == null || !userAgent.contains("quark-cloud-drive/")) return;
        params.put("Referer", referer);
        params.put("User-Agent", userAgent);
        String cookie = singleHeader(headers, "Cookie");
        if (cookie != null && !cookie.isBlank()) params.put("Cookie", cookie);
        // The legacy downloader returns its request map, not verified response Range metadata.
    }

    private static String singleHeader(Headers headers, String name) {
        List<String> values = headers.get(name);
        return values != null && values.size() == 1 ? values.get(0) : null;
    }

    private static void failQuarkPanPlayback(HttpExchange exchange, Throwable error) {
        int committed = exchange.getResponseCode();
        String upstream = "";
        if (error.getClass() == Exception.class && error.getMessage() != null) {
            var status = PAN_UPSTREAM_ERROR.matcher(error.getMessage());
            if (status.matches()) upstream = " upstream=" + status.group(1);
        }
        String detail = QuarkPanTransfer.diagnostic(error);
        if (detail.isEmpty() && upstream.isEmpty()) {
            detail = committed == -1 ? " quark-stage=open" : " quark-stage=relay";
        }
        System.err.println("[GuardProxy] route=pan-quark-type2 port=" + exchange.getLocalAddress().getPort()
                + " status=" + (committed == -1 ? 502 : committed) + " cause=" + error.getClass().getName()
                + upstream + detail + degradedNote(error));
        if (committed == -1) sendText(exchange, 502, "Quark media proxy failed");
    }

    private static void handle(HttpExchange exchange, Method proxy, QuarkUdfMedia udf) {
        String path = exchange.getRequestURI().getPath();
        String rawQuery = exchange.getRequestURI().getRawQuery();
        if (path != null && path.startsWith("/file/")) {
            handleLocalFile(exchange, path.substring("/file/".length()));
            return;
        }
        // 两种入口形态：
        //   /proxy?do=...&url=...      —— 载荷原生形态（curl/其它宿主）
        //   /proxy/<base64url(query)>  —— 给播放器用：mpv/media_kit 会在第一个 '&' 处截断 URL，
        //                                 实测请求行只到 "GET /proxy?do=m3u8"，后续参数全丢，
        //                                 于是载荷拿不到 url → 空流 → "Failed to recognize file format."
        if (path.startsWith(TOKEN_PREFIX)) {
            String token = path.substring(TOKEN_PREFIX.length());
            String decoded = decodeToken(token);
            if (decoded == null) {
                sendText(exchange, 404, "bad proxy token");
                return;
            }
            rawQuery = decoded;
        }
        Map<String, String> params = parseQuery(rawQuery);
        if (QuarkUdfMedia.OPERATION.equals(params.get("do"))) {
            var member = path.startsWith(TOKEN_PREFIX) && exchange.getRequestURI().getRawQuery() == null
                    && params.keySet().equals(Set.of("do", "id")) ? udf.member(params.get("id")) : null;
            if (member == null) {
                try (exchange) { sendText(exchange, 404, "UDF member not found"); }
            } else {
                sendQuarkUdf(exchange, proxy, member);
            }
            return;
        }
        long t0 = System.currentTimeMillis();
        // 载荷的端口探测握手（见 CatVod 参考实现 Proxy.a()）：
        //   GET /proxy?do=ck 期望正文恰好是 "ok"，否则它会继续探测下一个端口。
        // 这里直接短路应答，不依赖载荷自己的 proxy() 是否实现了 ck 分支 ——
        // 这样即便端口注入失败，载荷也能发现本服务（注入退化为可选优化）。
        if ("ck".equals(params.get("do"))) {
            sendText(exchange, 200, "ok");
            return;
        }
        boolean head = "HEAD".equalsIgnoreCase(exchange.getRequestMethod());
        boolean quarkPan = isQuarkPanPlayback(path, proxy, params);
        boolean quarkMedia = quarkPan && (head || "GET".equalsIgnoreCase(exchange.getRequestMethod()));
        if (quarkMedia) {
            addQuarkPanPlaybackHeaders(params, exchange.getRequestHeaders());
        }
        String range = requestedRange(exchange);
        String rangeForQuark = range;
        boolean fishMedia = (head || "GET".equalsIgnoreCase(exchange.getRequestMethod()))
                && "proxy".equals(params.get("do")) && params.getOrDefault("key", "").startsWith("java_quark_vip_");
        boolean suffix = false;
        if (fishMedia) {
            // Only the player's validated Range may replace the downloader's range input.
            params.keySet().removeIf("range"::equalsIgnoreCase);
            if (parseRange(range, Long.MAX_VALUE) == null) range = null;
            suffix = range != null && range.trim().regionMatches(true, 0, "bytes=-", 0, 7);
            if (head || suffix || "bytes=0-0".equalsIgnoreCase(range == null ? "" : range.trim())) {
                params.put("range", "bytes=0-1");
            } else if (range != null) {
                params.put("range", range.trim().toLowerCase(Locale.ROOT));
            }
        }
        try {
            String emptyType = null;
            long probedTotal = -1;
            for (int attempt = 0; attempt < 2; attempt++) {
                Object[] arr = quarkMedia ? QuarkPanTransfer.invoke(head, rangeForQuark, () -> invokeProxy(proxy, params))
                        : invokeProxy(proxy, params);
                if (arr == null || arr.length < 3 || arr[2] == null) break;
                if (!(arr[2] instanceof InputStream in)) throw new IOException("Invalid proxy body");
                try {
                    if (!(arr[0] instanceof Number status) || status.intValue() < 200 || status.intValue() > 599) {
                        throw new IOException("Invalid proxy status");
                    }
                    int code = status.intValue();
                    String type = arr[1] == null ? "" : String.valueOf(arr[1]);
                    Transfer sent;
                    if (quarkMedia && code == 200 && in instanceof QuarkPanTransfer.Body body && body.hasVerifiedRange()) {
                        sent = sendRangedMedia(exchange, in, "application/octet-stream", head, parseRange(range, body.total()),
                                new MediaRange(body.span(), body.total()), "quark");
                    } else if (code == 206) {
                        if (!fishMedia) throw invalidPartial();
                        MediaRange media = fishMediaRange(arr, type);
                        if (probedTotal >= 0 && media.total != probedTotal) throw invalidPartial();
                        Span wanted = parseRange(range, media.total);
                        if (suffix && attempt == 0 && wanted != Span.UNSATISFIABLE) {
                            if (wanted == null || media.span.start != 0) throw invalidPartial();
                            probedTotal = media.total;
                            params.put("range", "bytes=" + wanted.start + "-" + wanted.end);
                            continue; // Close the probe body before opening the final range.
                        }
                        sent = sendRangedMedia(exchange, in, type, head, wanted, media, "fish");
                    } else {
                        long unsatisfied = fishMedia && code == 416 ? unsatisfiedLength(arr) : -1;
                        if (unsatisfied >= 0 && parseRange(range, unsatisfied) == Span.UNSATISFIABLE) {
                            sent = sendUnsatisfiable(exchange, type, unsatisfied);
                        } else {
                            sent = sendPayload(exchange, in, code, type, head, range);
                        }
                    }
                    if (sent != null) {
                        log(quarkPan ? "/proxy/pan-quark-type2" : path, params, exchange.getResponseCode(),
                                type, sent.bytes, quarkPan ? null : range, t0, sent.mode);
                        return;
                    }
                    if (emptyType == null) emptyType = type;
                } finally {
                    try { in.close(); } catch (Throwable ignored) {}
                }
                // A successful but empty stream can occur on the first call after startup. Only
                // retry before committing; the next attempt owns both its metadata and its body.
                if (attempt == 0) Thread.sleep(300);
            }
            if (emptyType != null) {
                sendBuffered(exchange, 200, emptyType, new byte[0], 0, range);
            } else {
                sendText(exchange, 404, quarkPan ? "Quark media not found" : "not found: " + path);
            }
        } catch (Throwable t) {
            if (t instanceof InterruptedException) Thread.currentThread().interrupt();
            if (quarkPan) {
                failQuarkPanPlayback(exchange, t);
            } else {
                // A VerifyError can be wrapped by the payload; keep the conversion diagnostic.
                String note = degradedNote(t);
                System.err.println("[GuardProxy] handle error: " + t + note);
                if (!note.isEmpty()) t.printStackTrace();
                if (exchange.getResponseCode() == -1) sendText(exchange, 502, "error: " + t + note);
            }
        } finally {
            exchange.close();
        }
    }

    private record MediaRange(Span span, long total) {}

    private static IOException invalidPartial() {
        return new IOException("Unverified partial proxy response");
    }

    private static MediaRange fishMediaRange(Object[] response, String type) throws IOException {
        String mime = mediaType(type);
        if (!mime.matches("(?:video|audio)/[a-z0-9.+_-]+|application/(?:octet-stream|mp4)")
                || mime.endsWith("mpegurl") || type.indexOf('\r') >= 0 || type.indexOf('\n') >= 0) throw invalidPartial();
        String encoding = mediaHeader(response, "Content-Encoding");
        if (encoding != null && !encoding.equalsIgnoreCase("identity")) throw invalidPartial();
        String contentRange = mediaHeader(response, "Content-Range");
        if (contentRange == null) throw invalidPartial();
        var match = MEDIA_CONTENT_RANGE.matcher(contentRange);
        if (!match.matches()) throw invalidPartial();
        try {
            long start = Long.parseLong(match.group(1));
            long end = Long.parseLong(match.group(2));
            long total = Long.parseLong(match.group(3));
            if (start > end || end >= total) throw invalidPartial();
            Span span = new Span(start, end);
            String declared = mediaHeader(response, "Content-Length");
            if (declared != null && (!declared.matches("[0-9]+") || Long.parseLong(declared) != span.length())) {
                throw invalidPartial();
            }
            return new MediaRange(span, total);
        } catch (NumberFormatException invalid) {
            throw invalidPartial();
        }
    }

    private static long unsatisfiedLength(Object[] response) throws IOException {
        String header = mediaHeader(response, "Content-Range");
        if (header == null) return -1;
        var match = UNSATISFIED_CONTENT_RANGE.matcher(header);
        if (!match.matches()) return -1;
        try { return Long.parseLong(match.group(1)); }
        catch (NumberFormatException invalid) { return -1; }
    }

    private static String mediaHeader(Object[] response, String name) throws IOException {
        if (response.length < 4 || !(response[3] instanceof Map<?, ?> headers)) return null;
        String result = null;
        for (Map.Entry<?, ?> entry : headers.entrySet()) {
            if (!(entry.getKey() instanceof String key) || !key.equalsIgnoreCase(name)) continue;
            if (result != null || !(entry.getValue() instanceof String value)) throw invalidPartial();
            result = value.trim();
        }
        return result;
    }

    private static Transfer sendRangedMedia(HttpExchange exchange, InputStream in, String type, boolean head,
                                            Span wanted, MediaRange media, String route) throws IOException {
        if (wanted == Span.UNSATISFIABLE) return sendUnsatisfiable(exchange, type, media.total);
        Span actual = media.span;
        if (head) {
            if (actual.start != 0) throw invalidPartial();
            Headers headers = responseHeaders(exchange, type);
            headers.set("Content-Length", Long.toString(media.total));
            headers.set("Accept-Ranges", "bytes");
            exchange.sendResponseHeaders(200, -1);
            return new Transfer(0, route + "-head");
        }
        Span output = wanted == null ? new Span(0, media.total - 1) : wanted;
        // A downloader may overfetch a one-byte probe, but must start at the exact requested offset.
        if (actual.start != output.start || actual.end < output.end) throw invalidPartial();
        long length = output.length();
        byte[] block = new byte[STREAM_BLOCK];
        int first = readBlock(in, block, (int) Math.min(length, block.length));
        if (first < 0) throw new EOFException("Incomplete proxy body");
        setRangeHeaders(responseHeaders(exchange, type), 200, wanted, media.total);
        return new Transfer(relay(exchange, wanted == null ? 200 : 206, in, block, first, length), route + "-range");
    }

    private static Transfer sendPayload(HttpExchange exchange, InputStream in, int code, String type,
                                        boolean head, String range) throws IOException {
        long length = code == 200 ? verifiedLength(in, type) : -1;
        if (head || code == 204 || code == 205 || code == 304) {
            Headers headers = responseHeaders(exchange, type);
            if (length >= 0) {
                headers.set("Content-Length", Long.toString(length));
                headers.set("Accept-Ranges", "bytes");
            } else if (code == 205) {
                headers.set("Content-Length", "0");
            }
            exchange.sendResponseHeaders(code, -1);
            return new Transfer(0, "bodyless");
        }
        if (length >= 0) {
            if (length == 0) return null;
            Span span = parseRange(range, length);
            if (span == Span.UNSATISFIABLE) return sendUnsatisfiable(exchange, type, length);
            int status = span == null ? code : 206;
            long count = span == null ? length : span.length();
            if (span != null) in.skipNBytes(span.start);
            byte[] block = new byte[STREAM_BLOCK];
            // Do not commit a successful transfer until at least one byte is available.
            int first = readBlock(in, block, (int) Math.min(count, block.length));
            if (first < 0) throw new EOFException("Incomplete proxy body");
            setRangeHeaders(responseHeaders(exchange, type), code, span, length);
            return new Transfer(relay(exchange, status, in, block, first, count), "fixed-stream");
        }
        // Unknown legacy length cannot be inferred from MIME, path, available(), or extra tuple
        // fields. Keep the bounded EOF check: a small manifest or media file must stay seekable.
        Prefetch prefetched = prefetch(in, MAX_BUFFERED_BYTES);
        if (prefetched.complete) {
            if (code == 200 && prefetched.count == 0) return null;
            return sendBuffered(exchange, code, type, prefetched.bytes, prefetched.count, range);
        }
        if (code == 200) responseHeaders(exchange, type).set("Accept-Ranges", "none");
        else responseHeaders(exchange, type);
        return new Transfer(relay(exchange, code, in, prefetched.bytes, prefetched.count, -1), "chunked");
    }

    private static long verifiedLength(InputStream in, String type) {
        // Only the non-overridden JDK implementation promises remaining bytes via available().
        if (in.getClass() == ByteArrayInputStream.class) return ((ByteArrayInputStream) in).available();
        // Use the host SDK's typed HTTP response (not arbitrary payload response-array fields).
        // Require a complete, identity-coded representation with a matching media MIME.
        if (!(in instanceof Net.StreamResult response) || response.code != 200) return -1;
        String mime = mediaType(type);
        if ((!mime.startsWith("audio/") && !mime.startsWith("video/") && !mime.equals("application/mp4"))
                || mime.endsWith("mpegurl") || !mime.equals(mediaType(response.contentType))) return -1;
        Map<String, String> headers = response.headers;
        if (headers.containsKey("content-range") || headers.containsKey("transfer-encoding")
                || headers.containsKey("content-encoding")) return -1;
        String connection = headers.get("connection");
        if (connection != null) {
            for (String token : connection.split(",")) {
                if (token.trim().equalsIgnoreCase("content-length")) return -1;
            }
        }
        String value = headers.get("content-length");
        if (value == null || !value.matches("[0-9]+")) return -1;
        try { return Long.parseLong(value); }
        catch (NumberFormatException invalid) { return -1; }
    }

    private static String mediaType(String value) {
        int semicolon = value.indexOf(';');
        return (semicolon < 0 ? value : value.substring(0, semicolon)).trim().toLowerCase(Locale.ROOT);
    }

    private static Headers responseHeaders(HttpExchange exchange, String type) {
        Headers headers = exchange.getResponseHeaders();
        headers.set("Access-Control-Allow-Origin", "*");
        headers.set("Access-Control-Allow-Headers", "*");
        headers.set("Access-Control-Allow-Methods", "GET,POST,OPTIONS");
        if (!type.isEmpty()) headers.set("Content-Type", type);
        return headers;
    }

    private static Transfer sendBuffered(HttpExchange exchange, int code, String type, byte[] body, int size,
                                         String range) throws IOException {
        Span span = code == 200 ? parseRange(range, size) : null;
        if (span == Span.UNSATISFIABLE) return sendUnsatisfiable(exchange, type, size);
        Headers headers = responseHeaders(exchange, type);
        setRangeHeaders(headers, code, span, size);
        int count = span == null ? size : (int) span.length();
        if (count == 0) {
            headers.set("Content-Length", "0");
            exchange.sendResponseHeaders(code, -1);
        } else {
            exchange.sendResponseHeaders(span == null ? code : 206, count);
            try (OutputStream out = exchange.getResponseBody()) {
                out.write(body, span == null ? 0 : (int) span.start, count);
            }
        }
        return new Transfer(count, "buffered");
    }

    private static void setRangeHeaders(Headers headers, int code, Span span, long total) {
        if (code == 200) headers.set("Accept-Ranges", "bytes");
        if (span != null) headers.set("Content-Range", "bytes " + span.start + "-" + span.end + "/" + total);
    }

    private static Transfer sendUnsatisfiable(HttpExchange exchange, String type, long total) throws IOException {
        Headers headers = responseHeaders(exchange, type);
        headers.set("Accept-Ranges", "bytes");
        headers.set("Content-Range", "bytes */" + total);
        exchange.sendResponseHeaders(416, -1);
        return new Transfer(0, "unsatisfiable");
    }

    private record Transfer(long bytes, String mode) {}
    record Span(long start, long end) {
        static final Span UNSATISFIABLE = new Span(-1, -1);
        long length() { return end - start + 1; }
    }

    /** 异常链里有 VerifyError 时返回降级桩说明，否则空串。 */
    private static String degradedNote(Throwable t) {
        for (int depth = 0; t != null && depth < 8; depth++, t = t.getCause()) {
            if (t instanceof VerifyError) return "（载荷方法未转换成功，d2j 降级桩）";
        }
        return "";
    }

    private static void sendText(HttpExchange exchange, int code, String body) {
        try {
            byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
            Headers headers = exchange.getResponseHeaders();
            headers.remove("Content-Range");
            headers.remove("Accept-Ranges");
            headers.set("Content-Type", "text/plain; charset=utf-8");
            if ("HEAD".equalsIgnoreCase(exchange.getRequestMethod())) {
                headers.set("Content-Length", Integer.toString(bytes.length));
                exchange.sendResponseHeaders(code, -1);
            } else {
                headers.remove("Content-Length");
                exchange.sendResponseHeaders(code, bytes.length);
                try (OutputStream out = exchange.getResponseBody()) { out.write(bytes); }
            }
        } catch (Throwable ignored) {
        } finally {
            exchange.close();
        }
    }

    /** Fixed length or unknown length (-1); never signal a successful EOF after a read failure. */
    private static long relay(HttpExchange exchange, int code, InputStream in, byte[] prefix, int first, long length)
            throws IOException {
        boolean completed = false;
        try {
            exchange.sendResponseHeaders(code, Math.max(0, length));
            OutputStream out = exchange.getResponseBody();
            out.write(prefix, 0, first);
            out.flush();
            long sent = first;
            byte[] block = prefix.length == STREAM_BLOCK ? prefix : new byte[STREAM_BLOCK];
            while (length < 0 || sent < length) {
                int count = readBlock(in, block, length < 0 ? block.length : (int) Math.min(block.length, length - sent));
                if (count < 0) {
                    if (length >= 0) throw new EOFException("Incomplete proxy body");
                    break;
                }
                out.write(block, 0, count);
                out.flush();
                sent += count;
            }
            out.close();
            completed = true;
            return sent;
        } finally {
            if (!completed && exchange.getResponseCode() != -1) {
                // As in JavaProxyHandler, interrupt the channel close so a failed chunked relay
                // doesn't write a successful terminating chunk. Don't poison the next request.
                boolean interrupted = Thread.currentThread().isInterrupted();
                Thread.currentThread().interrupt();
                try { exchange.close(); }
                finally { if (!interrupted) Thread.interrupted(); }
            }
        }
    }

    private static int readBlock(InputStream in, byte[] block, int limit) throws IOException {
        int count = in.read(block, 0, limit);
        if (count == 0) throw new IOException("Proxy stream made no progress");
        return count;
    }

    /** 最多预读 [limit] 字节；读满窗口但未见 EOF 时 complete=false（转流式输出）。 */
    private static Prefetch prefetch(InputStream in, int limit) throws IOException {
        PrefetchBuffer buffer = new PrefetchBuffer(Math.min(limit, 64 * 1024));
        byte[] buf = new byte[16 * 1024];
        while (buffer.size() < limit) {
            int room = Math.min(buf.length, limit - buffer.size());
            int n = readBlock(in, buf, room);
            if (n < 0) return buffer.finish(true);
            buffer.write(buf, 0, n);
        }
        return buffer.finish(false);
    }

    private record Prefetch(byte[] bytes, int count, boolean complete) {}

    private static final class PrefetchBuffer extends ByteArrayOutputStream {
        PrefetchBuffer(int capacity) { super(capacity); }

        Prefetch finish(boolean complete) {
            // No writes after ownership passes to the response.
            return new Prefetch(buf, count, complete);
        }
    }

    /** Unsupported/malformed ranges may be ignored. A valid but unsatisfiable range needs 416. */
    static Span parseRange(String header, long total) {
        if (header == null) return null;
        var match = SINGLE_RANGE.matcher(header.trim());
        if (!match.matches()) return null;
        String first = match.group(1);
        String last = match.group(2);
        try {
            if (first.isEmpty()) {
                if (last.isEmpty()) return null;
                long suffix = Long.parseLong(last);
                if (suffix == 0 || total == 0) return Span.UNSATISFIABLE;
                return new Span(Math.max(0, total - suffix), total - 1);
            }
            long start = Long.parseLong(first);
            long end = last.isEmpty() ? Long.MAX_VALUE : Long.parseLong(last);
            if (end < start) return null;
            if (start >= total) return Span.UNSATISFIABLE;
            return new Span(start, Math.min(end, total - 1));
        } catch (NumberFormatException invalid) {
            return null;
        }
    }

    private static void log(String path, Map<String, String> params, int code, String contentType,
                            long bytes, String range, long startedAt, String mode) {
        System.out.println("[GuardProxy] " + path + " do=" + params.get("do")
                + " code=" + code + " ct=" + contentType
                + " bytes=" + bytes + (range != null ? " range=" + range : "")
                + " (" + mode + ") " + (System.currentTimeMillis() - startedAt) + "ms");
    }

    private static Map<String, String> parseQuery(String rawQuery) {
        Map<String, String> map = new LinkedHashMap<>();
        if (rawQuery == null || rawQuery.isEmpty()) return map;
        for (String pair : rawQuery.split("&")) {
            if (pair.isEmpty()) continue;
            int eq = pair.indexOf('=');
            String key = eq < 0 ? pair : pair.substring(0, eq);
            String value = eq < 0 ? "" : pair.substring(eq + 1);
            map.put(decode(key), decode(value));
        }
        return map;
    }

    private static String decode(String s) {
        try {
            return URLDecoder.decode(s, "UTF-8");
        } catch (Throwable t) {
            return s;
        }
    }

    /**
     * 为 TVBox 蜘蛛提供本地 {@code /file/<rel>} 文件中继（如 {@code http://127.0.0.1:9978/file/TVBox/bili_cookie.txt}
     * 或 FtyGuard {@code ProxyOrigin.getFileUrl() + "/tvfan/Cloud-drive.txt"}）。
     *
     * <p>安全边界：严格限制在宿主 {@code sdcard/} 与 {@code files/} 目录之内，拒绝任何 {@code ..} 路径穿越。
     */
    static void handleLocalFile(HttpExchange exchange, String rawRel) {
        try (exchange) {
            String rel = decode(rawRel == null ? "" : rawRel).replace('\\', '/');
            while (rel.startsWith("/")) rel = rel.substring(1);
            if (rel.isEmpty() || rel.contains("..")) {
                sendText(exchange, 404, "");
                return;
            }
            java.io.File target = resolveLocalFile(rel);
            if (target == null || !target.isFile()) {
                // 站点 Cookie 文件缺失时不返回中文 404 文本，避免蜘蛛把错误正文当成 Cookie 拼进请求头。
                String lower = rel.toLowerCase(Locale.ROOT);
                if (lower.startsWith("tvbox/") && (lower.contains("cookie") || lower.endsWith("115.txt"))) {
                    sendText(exchange, 200, "");
                } else {
                    sendText(exchange, 404, "");
                }
                return;
            }
            byte[] bytes = java.nio.file.Files.readAllBytes(target.toPath());
            exchange.getResponseHeaders().set("Content-Type", "text/plain; charset=utf-8");
            exchange.sendResponseHeaders(200, bytes.length);
            try (OutputStream out = exchange.getResponseBody()) {
                out.write(bytes);
            }
        } catch (Throwable ignored) {
            try { sendText(exchange, 500, ""); } catch (Throwable ignored2) {}
        }
    }

    static java.io.File resolveLocalFile(String rel) {
        java.io.File[] roots = {
                android.os.Environment.getExternalStorageDirectory(),
                android.content.Context.get() != null ? android.content.Context.get().getFilesDir() : null
        };
        List<String> candidates = new ArrayList<>();
        candidates.add(rel);
        // FtyGuard Cloud_quark.init 用 s.replace(".", "") 拼 URL，会把 "./tvfan/Cloud-drive.txt" 变成 "tvfan/Cloud-drivetxt"
        if (rel.endsWith("txt") && !rel.endsWith(".txt") && rel.length() > 3) {
            candidates.add(rel.substring(0, rel.length() - 3) + ".txt");
        } else if (rel.endsWith("json") && !rel.endsWith(".json") && rel.length() > 4) {
            candidates.add(rel.substring(0, rel.length() - 4) + ".json");
        } else if (!rel.contains(".")) {
            candidates.add(rel + ".txt");
        }
        for (java.io.File root : roots) {
            if (root == null) continue;
            for (String candidate : candidates) {
                java.io.File file = safeLocalChild(root, candidate);
                if (file != null && file.isFile()) return file;
            }
        }
        return null;
    }

    private static java.io.File safeLocalChild(java.io.File root, String rel) {
        try {
            java.io.File canonRoot = root.getCanonicalFile();
            java.io.File child = new java.io.File(canonRoot, rel).getCanonicalFile();
            if (!child.getPath().startsWith(canonRoot.getPath() + java.io.File.separator)) {
                return null;
            }
            return child;
        } catch (IOException ignored) {
            return null;
        }
    }
}
