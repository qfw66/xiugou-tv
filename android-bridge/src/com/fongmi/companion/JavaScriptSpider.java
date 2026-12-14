package com.fongmi.companion;

import org.graalvm.polyglot.Context;
import org.graalvm.polyglot.HostAccess;
import org.graalvm.polyglot.Value;
import org.graalvm.polyglot.proxy.ProxyExecutable;

import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/** Executes extra.js source adapters in the companion JVM. */
public final class JavaScriptSpider extends com.github.catvod.crawler.Spider {
    private static final String BOOTSTRAP = """
            const __node = (json) => {
              const n = typeof json === 'string' ? JSON.parse(json) : json;
              return {
                raw: n,
                text: () => n.text || '',
                html: () => n.html || '',
                outerHtml: () => n.outerHtml || '',
                attr: (name) => (n.attrs && n.attrs[name]) || '',
                find: (selector) => __collection(JSON.parse(__htmlFind(JSON.stringify(n), selector))),
              };
            };
            const __collection = (items) => {
              const values = (items || []).map((item) => __node(item));
              const collection = {
                length: values.length,
                get: (index) => index === undefined ? values : values[index],
                toArray: () => values,
                eq: (index) => __collection(index >= 0 && index < values.length ? [values[index].raw] : []),
                first: () => __collection(values.length ? [values[0].raw] : []),
                last: () => __collection(values.length ? [values[values.length - 1].raw] : []),
                text: () => values.map((value) => value.text()).join(''),
                html: () => values.length ? values[0].html() : '',
                attr: (name) => values.length ? values[0].attr(name) : '',
                find: (selector) => __collection(values.flatMap((value) => JSON.parse(__htmlFind(JSON.stringify(value.raw), selector)))),
                each: function(fn) { values.forEach((value, index) => fn(index, value)); return collection; },
                map: function(fn) { return __collection(values.map((value, index) => fn(index, value)).filter(Boolean)); },
              };
              return collection;
            };
            const __kittyLoad = (html) => {
              const source = html == null ? '' : String(html);
              const $ = (selectorOrNode) => {
                if (typeof selectorOrNode === 'string') return __collection(JSON.parse(__htmlSelect(source, selectorOrNode)));
                if (selectorOrNode && selectorOrNode.raw) return __collection([selectorOrNode.raw]);
                return __collection([]);
              };
              $.root = () => $(source);
              $.html = () => source;
              return $;
            };
            const __makeEnv = (value) => {
              const env = Object.assign({}, value || {});
              env.baseUrl = env.baseUrl || '';
              env.get = (key, fallback) => env[key] === undefined ? fallback : env[key];
              return env;
            };
            globalThis.utils_1 = {
              req: (url, options = {}) => {
                const raw = __http.request(String(url), JSON.stringify(options || {}));
                const res = typeof raw === 'string' ? JSON.parse(raw) : raw;
                // 宿主只回传一份 body（content），text 在这里做别名，避免大响应在 JSON 里复制两遍
                if (res && res.text === undefined) res.text = res.content;
                return res;
              },
              kitty: {
                load: __kittyLoad,
                utils: {
                  getM3u8WithIframe: async (env) => {
                    const url = env && (env.url || env.id || env.playUrl);
                    if (!url) return '';
                    const response = await globalThis.utils_1.req(url);
                    const body = response && (response.content || response.text || '');
                    const direct = String(body).match(/https?:[^"'\\s<>]+(?:m3u8|mp4)[^"'\\s<>]*/i);
                    if (direct) return direct[0].replace(/&amp;/g, '&');
                    const src = String(body).match(/(?:src|href)=["']([^"']+)["']/i);
                    return src ? src[1] : url;
                  }
                }
              }
            };
            // TVBox / drpy 契约里的全局 HTTP 入口（手机端 QuickJS 注入的是
            // 同步 http(url, options)，返回 { code, headers, content }）。
            globalThis.req = (url, options = {}) => globalThis.utils_1.req(url, options);
            globalThis.http = globalThis.req;
            """;

    private final String api;
    private final Map<String, String> scripts = new LinkedHashMap<>();
    private final Context context;

    public JavaScriptSpider(String api, String extraJson) {
        this.api = api == null ? "" : api;
        boolean local = this.api.regionMatches(true, 0, "file:", 0, 5);
        this.context = Context.newBuilder("js")
                .allowAllAccess(!local)
                .allowHostAccess(local ? HostAccess.NONE : HostAccess.ALL)
                .option("engine.WarnInterpreterOnly", "false")
                .build();
        try {
            HttpBridge http = new HttpBridge();
            if (local) {
                context.getBindings("js").putMember("__request", (ProxyExecutable) args ->
                        http.request(args[0].asString(), args[1].asString()));
                context.eval("js", "globalThis.__http = {request: __request}");
            } else {
                context.getBindings("js").putMember("__http", http);
            }
            context.getBindings("js").putMember("__htmlSelect", (ProxyExecutable) args ->
                    HtmlKit.select(args[0].asString(), args[1].asString()));
            context.getBindings("js").putMember("__htmlFind", (ProxyExecutable) args ->
                    HtmlKit.find(args[0].asString(), args[1].asString()));
            context.eval("js", BOOTSTRAP);
            initialize(extraJson);
        } catch (RuntimeException | Error e) {
            // 构造失败时调用方拿不到实例，也就无从 destroy：上下文（十几 MB）必须在这里关掉，
            // 而失败结果不缓存，坏配置的站每访问一次就会再泄漏一份
            context.close();
            throw e;
        }
    }

    private String localModule(String digest) {
        final int limit = 8 * 1024 * 1024;
        try {
            URI uri = URI.create(api);
            if (!"file".equalsIgnoreCase(uri.getScheme()) || uri.getRawAuthority() != null
                    || uri.getPath() == null || uri.getPath().startsWith("//")
                    || !uri.getPath().toLowerCase(java.util.Locale.ROOT).endsWith(".js")) {
                throw new IOException();
            }
            Path file = Path.of(uri);
            if (!file.isAbsolute() || !file.normalize().equals(file)
                    || !Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) throw new IOException();
            Path dir = file.getParent();
            while (dir != null && dir.getParent() != null && !dir.getParent().endsWith("catvod")) {
                dir = dir.getParent();
            }
            if (dir == null || dir.getParent() == null || !dir.getFileName().toString().matches("[A-Za-z0-9_-]{1,40}-[a-f0-9]{10}")
                    || !file.toRealPath().startsWith(dir.toRealPath())) throw new IOException();
            try (var input = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {
                byte[] bytes = input.readNBytes(limit + 1);
                if (bytes.length == 0 || bytes.length > limit || !digest.equals(
                        HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes)))) throw new IOException();
                return new String(bytes, StandardCharsets.UTF_8);
            }
        } catch (Exception error) {
            throw new IllegalArgumentException("无法读取本地 JS 脚本或校验失败，请重新导入原包");
        }
    }

    private static final List<String> OPERATIONS = List.of("home", "category", "detail", "search",
            "play", "parseIframe", "live", "action");

    static boolean supports(String ext) {
        if (ext == null || !ext.stripLeading().startsWith("{") || !ext.contains("\"js\"")) return false;
        try {
            var extra = JsonCodec.parseObject(ext);
            if (!extra.containsKey("js")) return false;
            var scripts = extra.get("js") instanceof Map<?, ?> nested ? nested : extra;
            return scripts.get("localSha256") instanceof String || OPERATIONS.stream().anyMatch(
                    name -> scripts.get(name) instanceof String body && !body.isBlank());
        } catch (IllegalArgumentException invalid) { return false; }
    }

    @SuppressWarnings("unchecked")
    private void initialize(String extraJson) {
        Map<String, Object> extra = JsonCodec.parseObject(extraJson);
        Object jsValue = extra.get("js");
        Map<String, Object> js = jsValue instanceof Map ? (Map<String, Object>) jsValue : extra;
        String module = js.get("localSha256") instanceof String digest ? localModule(digest) : null;
        for (String name : OPERATIONS) {
            Object script = module == null ? js.get(name) : module;
            if (script != null && !String.valueOf(script).isBlank()) scripts.put(name, String.valueOf(script));
        }
        if (scripts.isEmpty()) throw new IllegalArgumentException("extra.js contains no supported scripts");
    }

    @Override
    public void init(android.content.Context context, String extend) {}

    @Override
    public String homeContent(boolean filter) { return call("home", env(Map.of("filter", filter))); }

    @Override
    public String categoryContent(String tid, String pg, boolean filter, java.util.HashMap<String, String> extend) {
        Map<String, Object> values = new LinkedHashMap<>();
        // 筛选条件先铺底，再写分类参数：站源常用 tid 作筛选 key，后写才不会把分类 id 覆盖掉。
        if (extend != null) values.putAll(extend);
        values.put("tid", tid); values.put("pg", pg); values.put("page", pg); values.put("filter", filter);
        // 完整筛选条件另以 extend 提供，脚本可区分「分类参数」与「筛选条件」。
        values.put("extend", extend == null ? new LinkedHashMap<String, String>() : new LinkedHashMap<>(extend));
        return call("category", env(values));
    }

    @Override
    public String detailContent(List<String> ids) {
        String id = ids == null || ids.isEmpty() ? "" : ids.get(0);
        return call("detail", env(Map.of("id", id)));
    }

    @Override
    public String searchContent(String key, boolean quick, String pg) {
        Map<String, Object> values = new LinkedHashMap<>();
        values.put("wd", key); values.put("key", key); values.put("pg", pg); values.put("page", pg); values.put("quick", quick);
        return call("search", env(values));
    }

    @Override
    public String playerContent(String flag, String id, List<String> vipFlags) {
        Map<String, Object> values = new LinkedHashMap<>();
        values.put("flag", flag); values.put("id", id); values.put("url", id); values.put("playUrl", id);
        // TVBox / drpy 生态导出 play(flag, id, vipFlags)；早期适配层只认
        // parseIframe，导致能进详情却拿不到播放地址。先 play，再回落 parseIframe。
        String result = call("play", env(values));
        if (!hasPayload(result)) result = call("parseIframe", env(values));
        return result;
    }

    @Override
    public String liveContent(String url) {
        Map<String, Object> values = new LinkedHashMap<>();
        values.put("url", url);
        values.put("id", url);
        return call("live", env(values));
    }

    @Override
    public String action(String action) {
        Map<String, Object> values = new LinkedHashMap<>();
        values.put("action", action);
        return call("action", env(values));
    }

    /** 判断脚本是否真的产出了内容；`{}`、空串与 error 载荷都算未产出。 */
    private static boolean hasPayload(String result) {
        if (result == null) return false;
        String trimmed = result.trim();
        if (trimmed.isEmpty() || "{}".equals(trimmed) || "[]".equals(trimmed)) return false;
        return !trimmed.contains("\"code\":-1");
    }

    @Override
    public void destroy() { context.close(); }

    private Map<String, Object> env(Map<String, ?> values) {
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("baseUrl", api); result.put("siteKey", siteKey);
        if (values != null) result.putAll(values);
        return result;
    }

    private String call(String name, Map<String, Object> environment) {
        String source = scripts.get(name);
        if (source == null) return "{}";
        String wrapped = "(() => { const module = {exports: {}}; const exports = module.exports; "
                + normalizeScript(source) + "\n"
                + "if (typeof home === 'function') module.exports.home = home;"
                + "if (typeof category === 'function') module.exports.category = category;"
                + "if (typeof detail === 'function') module.exports.detail = detail;"
                + "if (typeof search === 'function') module.exports.search = search;"
                + "if (typeof play === 'function') module.exports.play = play;"
                + "if (typeof parseIframe === 'function') module.exports.parseIframe = parseIframe;"
                + "if (typeof live === 'function') module.exports.live = live;"
                + "if (typeof action === 'function') module.exports.action = action;"
                + " return module.exports; })()";
        try {
            context.getBindings("js").putMember("__envJson", JsonCodec.stringify(environment));
            context.eval("js", "globalThis.env = __makeEnv(JSON.parse(__envJson))");
            Value exported = context.eval("js", wrapped);
            Value fn = findFunction(exported, name);
            if (fn == null) return "{}";
            Value result = fn.execute(context.getBindings("js").getMember("env"));
            if (result.hasMember("then")) result = awaitPromise(result);
            if (result.isString()) return result.asString();
            context.getBindings("js").putMember("__value", result);
            Value json = context.eval("js", "JSON.stringify(__value)");
            return json.isString() ? json.asString() : "{}";
        } catch (Throwable error) {
            Map<String, Object> fallback = new LinkedHashMap<>();
            fallback.put("code", -1);
            fallback.put("msg", error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage());
            fallback.put("list", List.of());
            return JsonCodec.stringify(fallback);
        }
    }

    private Value findFunction(Value exported, String name) {
        if (exported == null || exported.isNull()) return null;
        if (exported.canExecute()) return exported;
        if (exported.hasMember(name) && exported.getMember(name).canExecute()) return exported.getMember(name);
        if (exported.hasMember("default")) {
            Value value = exported.getMember("default");
            if (value.canExecute()) return value;
            if (value.hasMember(name) && value.getMember(name).canExecute()) return value.getMember(name);
        }
        return null;
    }

    private Value awaitPromise(Value promise) {
        final Value[] result = {null};
        final RuntimeException[] error = {null};
        promise.getMember("then").execute(
                (ProxyExecutable) args -> { result[0] = args.length == 0 ? null : args[0]; return null; },
                (ProxyExecutable) args -> { error[0] = new RuntimeException(args.length == 0 ? "Promise rejected" : args[0].toString()); return null; });
        for (int i = 0; i < 400 && result[0] == null && error[0] == null; i++) {
            try { Thread.sleep(5); } catch (InterruptedException ignored) { Thread.currentThread().interrupt(); break; }
        }
        if (error[0] != null) throw error[0];
        return result[0] == null ? context.eval("js", "undefined") : result[0];
    }

    private static String normalizeScript(String script) {
        String value = script.trim();
        value = value.replaceFirst("^export\\s+default\\s+", "module.exports.default = ");
        value = value.replaceAll("export\\s+async\\s+function\\s+([A-Za-z_$][\\w$]*)", "async function $1");
        value = value.replaceAll("export\\s+function\\s+([A-Za-z_$][\\w$]*)", "function $1");
        value = value.replaceAll("export\\s+\\{[^}]*};?", "");
        return value;
    }
}
