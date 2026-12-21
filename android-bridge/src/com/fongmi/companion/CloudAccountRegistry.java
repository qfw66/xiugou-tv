package com.fongmi.companion;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Environment;
import android.preference.PreferenceManager;
import android.webkit.CookieManager;
import okhttp3.HttpUrl;
import okhttp3.Request;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.net.URI;
import java.net.http.HttpRequest;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Base64;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;

/**
 * 统一网盘登录态注册表（进程内原子快照 + 全链路多通道同步与兜底注入）。
 *
 * <p>策略：
 * <ul>
 *   <li>当用户在统一网盘登录中绑定了某网盘时，主动覆写主流爬虫家族对应的偏好表与落盘通道，
 *       避免过期/损坏的旧值阻断生效；</li>
 *   <li>未绑定某网盘时保留爬虫自有凭据；解绑时仅清理此前由统一登录写入的条目；</li>
 *   <li>结合 {@link android.content.SharedPreferencesImpl} 读时动态兜底与
 *       OkHttp / JDK HttpClient 域名级请求头补全，覆盖未知第三方蜘蛛。</li>
 * </ul>
 */
public final class CloudAccountRegistry {

    public record Account(
            String provider,
            String cookie,
            String token,
            String mountUrl,
            String mountProtocol,
            String username,
            String password) {

        public boolean hasCookie() {
            return cookie != null && !cookie.isBlank();
        }

        public boolean hasToken() {
            return token != null && !token.isBlank();
        }

        public boolean hasMountUrl() {
            return mountUrl != null && !mountUrl.isBlank();
        }

        /** 优先取 Cookie，缺失时取 Token。 */
        public String cookieOrToken() {
            return hasCookie() ? cookie : (hasToken() ? token : "");
        }

        /** 优先取 Token，缺失时取 Cookie（用于迅雷 / 光鸭 / 123 等 Token 主导网盘）。 */
        public String tokenOrCookie() {
            return hasToken() ? token : (hasCookie() ? cookie : "");
        }
    }

    public record UpdateOutcome(long generation, boolean changed, int count) {}

    private record ProviderRule(
            String id,
            List<String> domains,
            List<String> prefKeys,
            List<String> extCookieKeys,
            List<String> extTokenKeys,
            boolean bearerToken) {}

    private static final List<ProviderRule> RULES = List.of(
            new ProviderRule("quark",
                    List.of("pan.quark.cn", "drive.quark.cn", "drive-pc.quark.cn", "quark.cn"),
                    List.of("quark_cookie", "quarkCookie"),
                    List.of("quark_cookie", "quarkCookie", "Cloud-drive"),
                    List.of(),
                    false),
            new ProviderRule("uc",
                    List.of("drive.uc.cn", "fast.uc.cn", "pc-api.uc.cn", "uc.cn"),
                    List.of("uc_cookie", "ucCookie"),
                    List.of("uc_cookie", "ucCookie"),
                    List.of(),
                    false),
            new ProviderRule("baidu",
                    List.of("pan.baidu.com", "pcs.baidu.com", "yun.baidu.com"),
                    List.of("baidu_cookie", "baiduCookie", "bd_cookie"),
                    List.of("baidu_cookie", "baiduCookie", "bd_cookie"),
                    List.of(),
                    false),
            new ProviderRule("p115",
                    List.of("115.com", "115cdn.com", "anxia.com"),
                    List.of("pan115_cookie", "p115_cookie", "115_cookie", "cookie_115"),
                    List.of("pan115_cookie", "p115_cookie", "115_cookie", "cookie_115"),
                    List.of(),
                    false),
            new ProviderRule("bilibili",
                    List.of("bilibili.com", "bilivideo.com"),
                    List.of("bili_cookie", "bilibili_cookie"),
                    List.of("bili_cookie", "bilibili_cookie"),
                    List.of(),
                    false),
            new ProviderRule("xunlei",
                    List.of("pan.xunlei.com", "api-pan.xunlei.com", "xunlei.com"),
                    List.of("xunlei_cookie", "thunder_cookie"),
                    List.of("xunlei_cookie", "thunder_cookie", "xl_cookie"),
                    List.of("xunlei_token", "thunder_token"),
                    true),
            new ProviderRule("guangya",
                    List.of("guangya.com", "pan.guangya.com", "guangyapan.com"),
                    List.of("guangya_cookie"),
                    List.of("guangya_cookie", "gy_cookie"),
                    List.of("guangya_token", "gy_token"),
                    true),
            new ProviderRule("tianyi",
                    List.of("cloud.189.cn", "api.cloud.189.cn", "m.cloud.189.cn", "189.cn"),
                    List.of("tianyi_cookie", "p189_cookie", "cloud189_cookie"),
                    List.of("tianyi_cookie", "p189_cookie", "cloud189_cookie", "189_cookie"),
                    List.of(),
                    false),
            new ProviderRule("p123",
                    List.of("123pan.com", "123pan.cn", "123684.com", "123865.com", "123912.com", "123592.com"),
                    List.of("p123_token", "pan123_token", "123_cookie"),
                    List.of("123_cookie", "p123_cookie", "pan123_cookie"),
                    List.of("p123_token", "pan123_token", "123_token"),
                    true),
            new ProviderRule("yun139",
                    List.of("yun.139.com", "caiyun.139.com", "139.com"),
                    List.of("yun139_cookie", "yd_cookie", "caiyun_cookie"),
                    List.of("yun139_cookie", "yd_cookie", "139_cookie", "caiyun_cookie"),
                    List.of("yun139_auth", "yun139_token", "yd_auth"),
                    false)
    );

    private static final Map<String, List<String>> WEX_TV_FILES = Map.of(
            "quark", List.of(".quarkcookie", "quark_cookie.txt"),
            "uc", List.of(".ucpancookie", "uc_cookie.txt"),
            "baidu", List.of(".baiducookie", "baidu_cookie.txt", "baidu.txt"),
            "p115", List.of(".115cookie", "115_cookie.txt"),
            "xunlei", List.of(
                    ".xunleitoken", ".xunleicookie", ".thundertoken",
                    "xunlei_token.txt", "xunlei_cookie.txt", "thunder_token.txt", "xunlei.txt"),
            "guangya", List.of(
                    ".guangyatoken", ".guangyacookie",
                    "guangya_token.txt", "guangya_cookie.txt", "guangya.txt")
    );

    private static final Map<String, String> AOWU_AUTH_NAMES = Map.of(
            "quark", "quark",
            "uc", "uc",
            "baidu", "baidu",
            "p115", "115",
            "xunlei", "thunder",
            "guangya", "guangya"
    );

    private static final List<String> CLOUD_DRIVE_CREDENTIAL_KEYS = List.of(
            "quarkCookie", "ucCookie", "baiduCookie", "115Cookie", "biliCookie",
            "xunleiToken", "xunleiCookie", "thunderCookie", "guangyaToken", "guangyaCookie"
    );

    private static final String OWNED_PREFS_NAME = "xiugou_unified_cloud_owned";
    private static final String OWNED_PREFS_KEYS = "pref_keys";
    private static final String OWNED_EXTRA_PREFS_KEY = "extra_pref_entries";
    private static final String OWNED_FILES_KEY = "cookie_files";
    private static final String OWNED_SDCARD_FILES_KEY = "sdcard_cookie_files";
    private static final String OWNED_COOKIES_KEY = "cookie_entries";
    private static final String WEX_PREFS_NAME = "NewWexFnw_preferences";
    private static final String FTY_SP_UTILS_NAME = "spUtils";
    private static final String DEFAULT_NICKNAME = "XiuGouTV";

    private static final List<String> FALLBACK_EXCLUDED_SUBSTRINGS = List.of(
            "url", "link", "share", "dir", "path", "folder",
            "enable", "auto", "switch", "mode", "proxy", "port", "host",
            "timeout", "thread", "count", "size", "time", "expire",
            "nick", "name", "avatar", "uid", "vip", "flag", "title", "desc",
            "sort", "order", "page", "limit", "list", "history", "search",
            "cache", "version", "update", "check", "show", "hide", "open",
            "close", "use", "allow", "is_", "has_", "can_"
    );

    private static final Pattern CREDENTIAL_WORD = Pattern.compile(
            "(cookie|(^|[_\\-.])ck($|[_\\-.])|ck$|token|auth|session|sess|login|cred|bduss)",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern UC_KEY_HINT = Pattern.compile(
            "(^|[_\\-.])(ucpan|uc_cookie|uccookie|uc_ck|uc_token|uc_auth|uc_session|uc)([_\\-.]|cookie|ck|token|auth|session|$)",
            Pattern.CASE_INSENSITIVE);
    private static final Pattern QUARK_KEY_HINT = Pattern.compile(
            "(quark|(^|[_\\-.])qk([_\\-.]|cookie|ck|token|$))",
            Pattern.CASE_INSENSITIVE);

    private static final AtomicLong GENERATION = new AtomicLong();
    private static volatile Map<String, Account> snapshot = Collections.emptyMap();
    private static final Object SYNC_LOCK = new Object();

    private CloudAccountRegistry() {}

    public static long update(Map<String, Account> incoming) {
        return updateWithOutcome(incoming, true).generation();
    }

    static long update(Map<String, Account> incoming, boolean syncAndroidStores) {
        return updateWithOutcome(incoming, syncAndroidStores).generation();
    }

    public static UpdateOutcome updateWithOutcome(Map<String, Account> incoming) {
        return updateWithOutcome(incoming, true);
    }

    static UpdateOutcome updateWithOutcome(Map<String, Account> incoming, boolean syncAndroidStores) {
        Map<String, Account> next = normalizeAccounts(incoming);
        Map<String, Account> previous = snapshot;
        boolean changed = !next.equals(previous);
        snapshot = Collections.unmodifiableMap(next);
        long gen = GENERATION.incrementAndGet();
        if (syncAndroidStores) {
            syncAllChannels(snapshot);
        }
        return new UpdateOutcome(gen, changed, snapshot.size());
    }

    /** 刷新单一网盘 Cookie（如 Quark/UC 刷新 {@code __puus} 后回写）并重同步全部通道。 */
    public static boolean updateProviderCookie(String providerId, String newCookie) {
        String id = normalizeId(providerId);
        String cleanCookie = trimOrEmpty(newCookie);
        if (id.isEmpty() || cleanCookie.isEmpty()) return false;
        synchronized (SYNC_LOCK) {
            Account existing = snapshot.get(id);
            if (existing == null) return false;
            if (cleanCookie.equals(existing.cookie)) {
                syncAllChannels(snapshot);
                return false;
            }
            Map<String, Account> next = new LinkedHashMap<>(snapshot);
            next.put(id, new Account(
                    existing.provider,
                    cleanCookie,
                    existing.token,
                    existing.mountUrl,
                    existing.mountProtocol,
                    existing.username,
                    existing.password));
            snapshot = Collections.unmodifiableMap(next);
            GENERATION.incrementAndGet();
            syncAllChannels(snapshot);
            return true;
        }
    }

    /** 按当前内存快照强制重写一次全部本地同步通道（不修改快照，用于播放前/自愈重落盘）。 */
    public static void resyncAll() {
        syncAllChannels(snapshot);
    }

    public static void clear() {
        updateWithOutcome(Collections.emptyMap(), true);
    }

    public static long generation() {
        return GENERATION.get();
    }

    public static int size() {
        return snapshot.size();
    }

    public static Account account(String providerId) {
        if (providerId == null) return null;
        return snapshot.get(normalizeId(providerId));
    }

    public static String cookieFor(String providerId) {
        Account a = account(providerId);
        return a != null && a.hasCookie() ? a.cookie : "";
    }

    public static String tokenFor(String providerId) {
        Account a = account(providerId);
        return a != null && a.hasToken() ? a.token : "";
    }

    public static Account mountAccount() {
        Account a = snapshot.get("mount");
        return a != null && a.hasMountUrl() ? a : null;
    }

    /**
     * 供 {@link android.content.SharedPreferencesImpl} 在读取空/缺失键时做通用动态凭据兜底。
     *
     * <p>安全边界：
     * <ul>
     *   <li>绝不介入 {@value #OWNED_PREFS_NAME} 内部状态表，避免递归与所有权误判；</li>
     *   <li>排除所有 URL/目录/开关/计数/昵称等非凭据配置键；</li>
     *   <li>要求同时命中「网盘标识」与「凭据语义词」（或已实证精确键名）。</li>
     * </ul>
     */
    public static String fallbackPrefValue(String prefsName, String key) {
        if (key == null || key.isBlank()) return null;
        if (OWNED_PREFS_NAME.equals(prefsName)) return null;
        Map<String, Account> current = snapshot;
        if (current.isEmpty()) return null;

        // 1. 精确白名单键（不靠泛化猜测）
        if ("quark_ck".equals(key)) {
            Account a = current.get("quark");
            return a != null && a.hasCookie() ? a.cookie : null;
        }
        if ("Wex_GuangYa_Cache".equals(key)) {
            Account a = current.get("guangya");
            return a != null && !a.tokenOrCookie().isEmpty()
                    ? formatWexGuangyaJson(a.tokenOrCookie()) : null;
        }
        if ("thunderCfg".equals(key)) {
            Account a = current.get("xunlei");
            return a != null && !a.tokenOrCookie().isEmpty()
                    ? formatWexThunderJson(a.tokenOrCookie()) : null;
        }
        if ("Wex_123_Login".equals(key)) {
            Account a = current.get("p123");
            return a != null && !a.tokenOrCookie().isEmpty() ? a.tokenOrCookie() : null;
        }

        String lower = key.trim().toLowerCase(Locale.ROOT);
        for (String excluded : FALLBACK_EXCLUDED_SUBSTRINGS) {
            if (lower.contains(excluded)) return null;
        }
        if (!CREDENTIAL_WORD.matcher(lower).find()) {
            return null;
        }

        if (QUARK_KEY_HINT.matcher(lower).find()) {
            Account a = current.get("quark");
            return a != null && a.hasCookie() ? a.cookie : null;
        }
        if (UC_KEY_HINT.matcher(lower).find()) {
            Account a = current.get("uc");
            return a != null && a.hasCookie() ? a.cookie : null;
        }
        if (lower.contains("baidu") || lower.contains("bd_cookie") || lower.contains("bduss")) {
            Account a = current.get("baidu");
            return a != null && a.hasCookie() ? a.cookie : null;
        }
        if (lower.contains("115")) {
            Account a = current.get("p115");
            return a != null && a.hasCookie() ? a.cookie : null;
        }
        if (lower.contains("bili")) {
            Account a = current.get("bilibili");
            return a != null && a.hasCookie() ? a.cookie : null;
        }
        if (lower.contains("xunlei") || lower.contains("thunder")) {
            Account a = current.get("xunlei");
            if (a == null) return null;
            String v = lower.contains("token") ? a.tokenOrCookie() : a.cookieOrToken();
            return v.isEmpty() ? null : v;
        }
        if (lower.contains("guangya")) {
            Account a = current.get("guangya");
            if (a == null) return null;
            String v = lower.contains("token") ? a.tokenOrCookie() : a.cookieOrToken();
            return v.isEmpty() ? null : v;
        }
        if (lower.contains("tianyi") || lower.contains("189")) {
            Account a = current.get("tianyi");
            return a != null && a.hasCookie() ? a.cookie : null;
        }
        if (lower.contains("123")) {
            Account a = current.get("p123");
            if (a == null) return null;
            String v = a.tokenOrCookie();
            return v.isEmpty() ? null : v;
        }
        if (lower.contains("139") || lower.contains("caiyun") || lower.contains("yidong")) {
            Account a = current.get("yun139");
            if (a == null) return null;
            String v = (lower.contains("auth") || lower.contains("token")) ? a.tokenOrCookie() : a.cookieOrToken();
            return v.isEmpty() ? null : v;
        }
        return null;
    }

    /**
     * OkHttp 请求拦截点：仅在请求未自带 Cookie / Authorization 时按域名自动补全。
     */
    public static Request applyToRequest(Request request) {
        if (request == null || snapshot.isEmpty()) return request;
        HttpUrl url = request.url();
        if (url == null) return request;
        HeaderAdditions additions = headersForTarget(url.scheme(), url.host(), url.port(),
                hasHeader(request.header("Cookie")), hasHeader(request.header("Authorization")));
        if (additions == null) return request;
        Request.Builder builder = request.newBuilder();
        if (additions.cookie != null) builder.header("Cookie", additions.cookie);
        if (additions.authorization != null) builder.header("Authorization", additions.authorization);
        return builder.build();
    }

    /**
     * JDK HttpClient（ScriptHttpTransport）请求拦截点：仅在缺失时自动补全 Cookie / Authorization。
     */
    public static HttpRequest applyToJdkRequest(HttpRequest request) {
        if (request == null || snapshot.isEmpty()) return request;
        URI uri = request.uri();
        if (uri == null || uri.getHost() == null) return request;
        boolean hasCookie = request.headers().firstValue("Cookie").map(v -> !v.isBlank()).orElse(false);
        boolean hasAuth = request.headers().firstValue("Authorization").map(v -> !v.isBlank()).orElse(false);
        int port = effectivePort(uri.getScheme(), uri.getPort());
        HeaderAdditions additions = headersForTarget(uri.getScheme(), uri.getHost(), port, hasCookie, hasAuth);
        if (additions == null) return request;
        HttpRequest.Builder builder = HttpRequest.newBuilder(request, (k, v) -> true);
        if (additions.cookie != null) builder.header("Cookie", additions.cookie);
        if (additions.authorization != null) builder.header("Authorization", additions.authorization);
        return builder.build();
    }

    /**
     * 为 Spider 初始化时的 {@code ext} 自动补全缺失的网盘凭据（绝不覆盖源自带的非空凭据），
     * 并在 {@code Cloud-drive} 声明了本地相对路径时顺手把当前网盘凭据同步写入该目标文件。
     */
    public static String enrichSpiderExt(String cleanApi, String ext) {
        Map<String, Account> current = snapshot;
        if (current.isEmpty()) return ext;
        String apiLower = cleanApi == null ? "" : cleanApi.toLowerCase(Locale.ROOT);
        String trimmed = ext == null ? "" : ext.trim();

        // AList 源在未指定 ext 时自动复用已配置的 AList/OpenList 挂载地址
        if (trimmed.isEmpty()) {
            if ("alist".equals(apiLower) || "csp_alist".equals(apiLower)) {
                Account mount = mountAccount();
                if (mount != null && !"webdav".equalsIgnoreCase(mount.mountProtocol)) {
                    try {
                        JSONObject obj = new JSONObject();
                        obj.put("url", mount.mountUrl);
                        if (mount.hasToken()) obj.put("token", mount.token);
                        return obj.toString();
                    } catch (org.json.JSONException ignored) {
                        return ext;
                    }
                }
            }
            return ext;
        }

        if (!trimmed.startsWith("{") || !trimmed.endsWith("}")) {
            return ext;
        }
        try {
            JSONObject json = new JSONObject(trimmed);
            boolean changed = false;

            // 若 ext 声明了本地相对路径的 Cloud-drive（如 ./tvfan/Cloud-drive.txt），同步写入该文件。
            String cloudDriveRel = extractRelativeCloudDrivePath(json.opt("Cloud-drive"));
            if (!cloudDriveRel.isEmpty()) {
                syncCloudDriveFileAt(current, cloudDriveRel);
            }

            for (ProviderRule rule : RULES) {
                Account account = current.get(rule.id);
                if (account == null) continue;
                if (account.hasCookie()) {
                    for (String key : rule.extCookieKeys) {
                        if (json.has(key) && isBlankJsonValue(json.opt(key))) {
                            json.put(key, account.cookie);
                            changed = true;
                        }
                    }
                }
                if (account.hasToken()) {
                    for (String key : rule.extTokenKeys) {
                        if (json.has(key) && isBlankJsonValue(json.opt(key))) {
                            json.put(key, account.token);
                            changed = true;
                        }
                    }
                }
            }

            // 常见网盘专有爬虫：如果 JSON ext 缺少核心键，补充对应统一登录凭据
            Account quark = current.get("quark");
            if (quark != null && quark.hasCookie()
                    && (apiLower.contains("cloud_quark") || apiLower.contains("quark"))) {
                if (!json.has("Cloud-drive") || isBlankJsonValue(json.opt("Cloud-drive"))) {
                    json.put("Cloud-drive", quark.cookie);
                    changed = true;
                }
            }
            Account bili = current.get("bilibili");
            if (bili != null && bili.hasCookie() && apiLower.contains("bili")) {
                if (!json.has("cookie") || isBlankJsonValue(json.opt("cookie"))) {
                    json.put("cookie", bili.cookie);
                    changed = true;
                }
            }
            Account mount = mountAccount();
            if (mount != null) {
                if (json.has("alist_url") && isBlankJsonValue(json.opt("alist_url"))
                        && !"webdav".equalsIgnoreCase(mount.mountProtocol)) {
                    json.put("alist_url", mount.mountUrl);
                    changed = true;
                }
                if (json.has("alist_token") && isBlankJsonValue(json.opt("alist_token"))
                        && mount.hasToken()) {
                    json.put("alist_token", mount.token);
                    changed = true;
                }
                if (json.has("webdav_url") && isBlankJsonValue(json.opt("webdav_url"))
                        && "webdav".equalsIgnoreCase(mount.mountProtocol)) {
                    json.put("webdav_url", mount.mountUrl);
                    changed = true;
                }
            }

            return changed ? json.toString() : ext;
        } catch (org.json.JSONException | RuntimeException ignored) {
            return ext;
        }
    }

    /** 从 /config/cloud-accounts 的 JSON map 解析账户映射。 */
    @SuppressWarnings("unchecked")
    public static Map<String, Account> parseAccountsPayload(Object accountsObj) {
        if (!(accountsObj instanceof Map<?, ?> rawMap)) return Collections.emptyMap();
        Map<String, Account> out = new LinkedHashMap<>();
        for (Map.Entry<?, ?> entry : rawMap.entrySet()) {
            if (!(entry.getKey() instanceof String id) || !(entry.getValue() instanceof Map<?, ?> fields)) {
                continue;
            }
            Map<String, Object> m = (Map<String, Object>) fields;
            out.put(id, new Account(
                    id,
                    text(m.get("cookie")),
                    text(m.get("token")),
                    text(m.get("mountUrl")),
                    text(m.get("mountProtocol")),
                    text(m.get("username")),
                    m.get("password") instanceof String s ? s : ""));
        }
        return out;
    }

    private static Map<String, Account> normalizeAccounts(Map<String, Account> incoming) {
        Map<String, Account> next = new LinkedHashMap<>();
        if (incoming != null) {
            for (Map.Entry<String, Account> entry : incoming.entrySet()) {
                Account value = entry.getValue();
                if (value == null) continue;
                String id = normalizeId(value.provider != null ? value.provider : entry.getKey());
                if (id.isEmpty()) continue;
                Account clean = new Account(
                        id,
                        trimOrEmpty(value.cookie),
                        trimOrEmpty(value.token),
                        trimOrEmpty(value.mountUrl),
                        trimOrEmpty(value.mountProtocol),
                        trimOrEmpty(value.username),
                        value.password == null ? "" : value.password);
                if (clean.hasCookie() || clean.hasToken() || clean.hasMountUrl()) {
                    next.put(id, clean);
                }
            }
        }
        return next;
    }

    private static void syncAllChannels(Map<String, Account> current) {
        synchronized (SYNC_LOCK) {
            syncSharedPreferences(current);
            syncExtraSharedPreferences(current);
            syncFilesChannels(current);
            syncSdcardChannels(current);
            syncCookieManager(current);
        }
    }

    private record HeaderAdditions(String cookie, String authorization) {}

    private static HeaderAdditions headersForTarget(
            String scheme, String host, int port, boolean hasCookie, boolean hasAuth) {
        if (host == null || host.isBlank()) return null;
        String lowerHost = host.toLowerCase(Locale.ROOT);
        Map<String, Account> current = snapshot;

        // 1. 匹配 10 个网盘/账号域名
        for (ProviderRule rule : RULES) {
            Account account = current.get(rule.id);
            if (account == null) continue;
            if (!matchesAnyDomain(lowerHost, rule.domains)) continue;
            String addCookie = (!hasCookie && account.hasCookie()) ? account.cookie : null;
            String addAuth = null;
            if (!hasAuth && account.hasToken()) {
                addAuth = formatAuthorization(account.token, rule.bearerToken);
            }
            if (addCookie != null || addAuth != null) {
                return new HeaderAdditions(addCookie, addAuth);
            }
            return null;
        }

        // 2. 匹配挂载直链（AList / OpenList / WebDAV）主机与端口
        Account mount = current.get("mount");
        if (mount != null && mount.hasMountUrl() && !hasAuth) {
            URI mountUri = parseUriQuietly(mount.mountUrl);
            if (mountUri != null && mountUri.getHost() != null
                    && lowerHost.equals(mountUri.getHost().toLowerCase(Locale.ROOT))
                    && effectivePort(scheme, port) == effectivePort(mountUri.getScheme(), mountUri.getPort())) {
                if ("webdav".equalsIgnoreCase(mount.mountProtocol)) {
                    if (!mount.username.isEmpty() || !mount.password.isEmpty()) {
                        String basic = Base64.getEncoder().encodeToString(
                                (mount.username + ":" + mount.password).getBytes(StandardCharsets.UTF_8));
                        return new HeaderAdditions(null, "Basic " + basic);
                    }
                } else if (mount.hasToken()) {
                    return new HeaderAdditions(null, mount.token);
                }
            }
        }
        return null;
    }

    /**
     * 同步默认 SharedPreferences：已绑定网盘主动覆写，未绑定保留源自有值，解绑仅移除曾写入项。
     */
    private static void syncSharedPreferences(Map<String, Account> current) {
        try {
            Context ctx = Context.get();
            if (ctx == null) return;
            SharedPreferences defaults = PreferenceManager.getDefaultSharedPreferences(ctx);
            SharedPreferences tracker = ctx.getSharedPreferences(OWNED_PREFS_NAME, 0);
            Set<String> previouslyOwned = parseCsvSet(tracker.getString(OWNED_PREFS_KEYS, ""));

            Map<String, String> desired = new LinkedHashMap<>();
            for (ProviderRule rule : RULES) {
                Account a = current.get(rule.id);
                if (a == null) continue;
                String value = a.cookieOrToken();
                if (value.isEmpty()) continue;
                for (String key : rule.prefKeys) {
                    if (key.endsWith("_token") && a.hasToken()) {
                        desired.put(key, a.token);
                    } else if (a.hasCookie()) {
                        desired.put(key, a.cookie);
                    } else if (a.hasToken()) {
                        desired.put(key, a.token);
                    }
                }
            }
            Account mount = current.get("mount");
            if (mount != null && mount.hasMountUrl()) {
                if ("webdav".equalsIgnoreCase(mount.mountProtocol)) {
                    desired.put("webdav_url", mount.mountUrl);
                } else {
                    desired.put("alist_url", mount.mountUrl);
                    if (mount.hasToken()) desired.put("alist_token", mount.token);
                }
            }

            SharedPreferences.Editor editor = defaults.edit();
            Set<String> nextOwned = new LinkedHashSet<>();

            for (String oldKey : previouslyOwned) {
                if (!desired.containsKey(oldKey)) {
                    editor.remove(oldKey);
                }
            }
            for (Map.Entry<String, String> entry : desired.entrySet()) {
                editor.putString(entry.getKey(), entry.getValue());
                nextOwned.add(entry.getKey());
            }
            editor.apply();
            tracker.edit().putString(OWNED_PREFS_KEYS, String.join(",", nextOwned)).apply();
        } catch (Throwable ignored) {
        }
    }

    /**
     * 同步具名 SharedPreferences：
     * <ul>
     *   <li>Wex 系 {@code NewWexFnw_preferences}（含光鸭/迅雷 JSON 格式化与 {@code pan.thread_proxy_mode=java}）；</li>
     *   <li>Fty 系 {@code spUtils}（同步 {@code quark_ck}）。</li>
     * </ul>
     */
    private static void syncExtraSharedPreferences(Map<String, Account> current) {
        try {
            Context ctx = Context.get();
            if (ctx == null) return;
            SharedPreferences tracker = ctx.getSharedPreferences(OWNED_PREFS_NAME, 0);
            Set<String> previouslyOwned = parseCsvSet(tracker.getString(OWNED_EXTRA_PREFS_KEY, ""));

            Map<String, Map<String, String>> desiredByPrefs = new LinkedHashMap<>();
            Map<String, String> wex = new LinkedHashMap<>();
            putCookieIfPresent(wex, "Wex_quark_cookie", current.get("quark"));
            putCookieIfPresent(wex, "Wex_ucpan_cookie", current.get("uc"));
            putCookieIfPresent(wex, "Wex_baidu_cookie", current.get("baidu"));
            putCookieIfPresent(wex, "Wex_pan115_cookie", current.get("p115"));
            putCookieIfPresent(wex, "Wex_115_cookie", current.get("p115"));
            putCookieIfPresent(wex, "Wex_bili_cookie", current.get("bilibili"));
            putCookieIfPresent(wex, "Wex_pan189_cookie", current.get("tianyi"));

            Account p123 = current.get("p123");
            if (p123 != null && !p123.tokenOrCookie().isEmpty()) {
                wex.put("Wex_123_Login", p123.tokenOrCookie());
            }
            Account yun139 = current.get("yun139");
            if (yun139 != null && !yun139.cookieOrToken().isEmpty()) {
                wex.put("Wex_139_cookie", yun139.cookieOrToken());
            }
            Account guangya = current.get("guangya");
            if (guangya != null && !guangya.tokenOrCookie().isEmpty()) {
                String raw = guangya.tokenOrCookie();
                wex.put("Wex_GuangYa_Cache", formatWexGuangyaJson(raw));
                wex.put("Wex_guangya_token", raw);
            }
            Account xunlei = current.get("xunlei");
            if (xunlei != null && !xunlei.tokenOrCookie().isEmpty()) {
                String raw = xunlei.tokenOrCookie();
                wex.put("thunderCfg", formatWexThunderJson(raw));
                wex.put("Wex_thunder_token", raw);
            }
            Account mount = current.get("mount");
            if (mount != null && mount.hasMountUrl()) {
                if ("webdav".equalsIgnoreCase(mount.mountProtocol)) {
                    wex.put("Wex_WebDav_url", mount.mountUrl);
                } else {
                    wex.put("Wex_Alist_url", mount.mountUrl);
                }
            }
            if (!wex.isEmpty()) {
                wex.put("pan.thread_proxy_mode", "java");
                desiredByPrefs.put(WEX_PREFS_NAME, wex);
            }

            // FtyGuard spUtils
            Account quark = current.get("quark");
            if (quark != null && quark.hasCookie()) {
                Map<String, String> ftySp = new LinkedHashMap<>();
                ftySp.put("quark_ck", quark.cookie);
                desiredByPrefs.put(FTY_SP_UTILS_NAME, ftySp);
            }

            Map<String, SharedPreferences.Editor> editors = new LinkedHashMap<>();
            for (String tag : previouslyOwned) {
                int sep = tag.indexOf('|');
                if (sep <= 0) continue;
                String prefsName = tag.substring(0, sep);
                String key = tag.substring(sep + 1);
                Map<String, String> desired = desiredByPrefs.get(prefsName);
                if (desired == null || !desired.containsKey(key)) {
                    editors.computeIfAbsent(prefsName, n -> ctx.getSharedPreferences(n, 0).edit())
                            .remove(key);
                }
            }

            Set<String> nextOwned = new LinkedHashSet<>();
            for (Map.Entry<String, Map<String, String>> entry : desiredByPrefs.entrySet()) {
                String prefsName = entry.getKey();
                SharedPreferences sp = ctx.getSharedPreferences(prefsName, 0);
                SharedPreferences.Editor editor = editors.computeIfAbsent(prefsName, n -> sp.edit());
                for (Map.Entry<String, String> kv : entry.getValue().entrySet()) {
                    String key = kv.getKey();
                    String tag = prefsName + "|" + key;
                    editor.putString(key, kv.getValue());
                    nextOwned.add(tag);
                }
            }
            for (SharedPreferences.Editor editor : editors.values()) {
                editor.apply();
            }
            tracker.edit().putString(OWNED_EXTRA_PREFS_KEY, String.join(",", nextOwned)).apply();
        } catch (Throwable ignored) {
        }
    }

    /**
     * 同步 {@code files/} 目录下的爬虫凭据通道：
     * <ul>
     *   <li>FongMi / PG / OK 根目录点文件：{@code .quark} / {@code .uc} / {@code .baidu} / {@code .115}；</li>
     *   <li>Wex 文件通道：{@code files/TV/*}；</li>
     *   <li>Aowu 文件通道：{@code files/aowu/*} + {@code <provider>.auth}（只写不删，避免误伤壳自有文件）；</li>
     *   <li>Fty 镜像：{@code files/tvfan/Cloud-drive.txt}。</li>
     * </ul>
     * 注意：绝不再写入 {@code files/moyu/*}（私有 ENC: 加密格式）和 {@code files/daily-share/*}（分享链接表）。
     */
    private static void syncFilesChannels(Map<String, Account> current) {
        try {
            Context ctx = Context.get();
            if (ctx == null) return;
            File filesDir = ctx.getFilesDir();
            if (filesDir == null) return;
            SharedPreferences tracker = ctx.getSharedPreferences(OWNED_PREFS_NAME, 0);
            Set<String> previouslyOwned = parseCsvSet(tracker.getString(OWNED_FILES_KEY, ""));

            Map<String, String> desired = new LinkedHashMap<>();
            // 1. 根目录点文件
            putRawIfCookie(desired, ".quark", current.get("quark"));
            putRawIfCookie(desired, ".uc", current.get("uc"));
            putRawIfCookie(desired, ".baidu", current.get("baidu"));
            putRawIfCookie(desired, ".115", current.get("p115"));

            // 2. Wex 文件通道: files/TV/*
            for (Map.Entry<String, List<String>> entry : WEX_TV_FILES.entrySet()) {
                String val = credentialForFileChannel(entry.getKey(), current.get(entry.getKey()));
                if (val.isEmpty()) continue;
                for (String name : entry.getValue()) {
                    desired.put("TV/" + name, val);
                }
            }

            // 清理此前由统一登录写入、现已退出的文件（不碰 files/aowu/ 与非自有文件）
            for (String rel : previouslyOwned) {
                if (!desired.containsKey(rel) && !rel.startsWith("aowu/")) {
                    File target = safeChildFile(filesDir, rel);
                    if (target != null && target.isFile()) {
                        try { Files.deleteIfExists(target.toPath()); } catch (IOException ignored) {}
                    }
                }
            }

            Set<String> nextOwned = new LinkedHashSet<>();
            for (Map.Entry<String, String> entry : desired.entrySet()) {
                String rel = entry.getKey();
                File target = safeChildFile(filesDir, rel);
                if (target == null) continue;
                if (writeTextFile(target, entry.getValue())) {
                    nextOwned.add(rel);
                }
            }
            tracker.edit().putString(OWNED_FILES_KEY, String.join(",", nextOwned)).apply();

            // 3. Aowu 通道：只写不删（避免误伤 woshinidie.jar / database_aowu.db）
            syncAowuFiles(filesDir, current);

            // 4. files/tvfan/Cloud-drive.txt 镜像
            syncCloudDriveJsonFile(safeChildFile(filesDir, "tvfan/Cloud-drive.txt"), current);
        } catch (Throwable ignored) {
        }
    }

    private static void syncAowuFiles(File filesDir, Map<String, Account> current) {
        File aowuDir = safeChildFile(filesDir, "aowu");
        if (aowuDir == null) return;
        for (Map.Entry<String, List<String>> entry : WEX_TV_FILES.entrySet()) {
            String provider = entry.getKey();
            String val = credentialForFileChannel(provider, current.get(provider));
            if (val.isEmpty()) continue;
            for (String name : entry.getValue()) {
                File target = safeChildFile(aowuDir, name);
                if (target != null) writeTextFile(target, val);
            }
            String authPrefix = AOWU_AUTH_NAMES.getOrDefault(provider, provider);
            File authFile = safeChildFile(aowuDir, authPrefix + ".auth");
            if (authFile != null) {
                try {
                    JSONObject obj = new JSONObject();
                    obj.put("cookie", val);
                    obj.put("value", val);
                    writeTextFile(authFile, obj.toString());
                } catch (Exception ignored) {}
            }
        }
    }

    /**
     * 同步 {@code sdcard/} 目录下的爬虫凭据通道：
     * <ul>
     *   <li>Pizazz / EasyTV / OK 通道：{@code sdcard/TVBox/{quark_cookie,uc_cookie,baidu,aliyun,xunlei,guangya}.txt}（结构化 JSON）；</li>
     *   <li>TVBox 站点 Cookie 通道：{@code sdcard/TVBox/{bili_cookie,115,xunlei_token,guangya_token}.txt}（裸串，解绑写空文件防 404 正文）；</li>
     *   <li>Fty Cloud-drive 通道：{@code sdcard/tvfan/Cloud-drive.txt}（保留非凭据键，按绑定状态更新/清理凭据键）。</li>
     * </ul>
     */
    private static void syncSdcardChannels(Map<String, Account> current) {
        try {
            Context ctx = Context.get();
            File sdcard = Environment.getExternalStorageDirectory();
            if (sdcard == null) return;
            SharedPreferences tracker = ctx != null ? ctx.getSharedPreferences(OWNED_PREFS_NAME, 0) : null;
            Set<String> previouslyOwned = tracker != null
                    ? parseCsvSet(tracker.getString(OWNED_SDCARD_FILES_KEY, ""))
                    : Collections.emptySet();

            Map<String, String> desiredPizazz = new LinkedHashMap<>();
            // 1. Pizazz / EasyTV / OK: quark_cookie.txt / uc_cookie.txt / baidu.txt
            addPizazzCookieFile(desiredPizazz, sdcard, "TVBox/quark_cookie.txt", current.get("quark"), true);
            addPizazzCookieFile(desiredPizazz, sdcard, "TVBox/uc_cookie.txt", current.get("uc"), true);
            addPizazzCookieFile(desiredPizazz, sdcard, "TVBox/baidu.txt", current.get("baidu"), false);
            addPizazzTokenFile(desiredPizazz, "TVBox/xunlei.txt", "thunder", current.get("xunlei"));
            addPizazzTokenFile(desiredPizazz, "TVBox/guangya.txt", "guangya", current.get("guangya"));

            for (String rel : previouslyOwned) {
                if (!desiredPizazz.containsKey(rel)) {
                    File target = safeChildFile(sdcard, rel);
                    if (target != null && target.isFile()) {
                        try { Files.deleteIfExists(target.toPath()); } catch (IOException ignored) {}
                    }
                }
            }

            Set<String> nextOwned = new LinkedHashSet<>();
            for (Map.Entry<String, String> entry : desiredPizazz.entrySet()) {
                File target = safeChildFile(sdcard, entry.getKey());
                if (target != null && writeTextFile(target, entry.getValue())) {
                    nextOwned.add(entry.getKey());
                }
            }
            if (tracker != null) {
                tracker.edit().putString(OWNED_SDCARD_FILES_KEY, String.join(",", nextOwned)).apply();
            }

            // 2. TVBox 站点 Cookie 通道：未绑定/解绑时写空文件，绝不删文件（防 404 中文正文被当 Cookie）
            syncSiteCookieFile(sdcard, "TVBox/bili_cookie.txt", cookieFor("bilibili"));
            syncSiteCookieFile(sdcard, "TVBox/115.txt", cookieFor("p115"));
            syncSiteCookieFile(sdcard, "TVBox/xunlei_token.txt", credentialForFileChannel("xunlei", current.get("xunlei")));
            syncSiteCookieFile(sdcard, "TVBox/guangya_token.txt", credentialForFileChannel("guangya", current.get("guangya")));

            // 3. Fty Cloud-drive 通道：sdcard/tvfan/Cloud-drive.txt
            syncCloudDriveJsonFile(safeChildFile(sdcard, "tvfan/Cloud-drive.txt"), current);
        } catch (Throwable ignored) {
        }
    }

    private static void syncSiteCookieFile(File sdcard, String rel, String value) {
        File target = safeChildFile(sdcard, rel);
        if (target == null) return;
        String content = value == null ? "" : value;
        // 若文件原本不存在且本次为空，仅对 bili_cookie.txt 和 115.txt 预置空文件，保证 /file/TVBox/* 永远 200
        if (content.isEmpty() && !target.exists()
                && !"TVBox/bili_cookie.txt".equals(rel) && !"TVBox/115.txt".equals(rel)) {
            return;
        }
        writeTextFile(target, content);
    }

    private static void addPizazzCookieFile(
            Map<String, String> desired, File sdcard, String rel, Account account, boolean requireMemberFields) {
        if (account == null || !account.hasCookie()) return;
        String nickname = DEFAULT_NICKNAME;
        String memberType = "1";
        String userId = "";
        String username = "";
        File existing = safeChildFile(sdcard, rel);
        if (existing != null && existing.isFile()) {
            try {
                String raw = Files.readString(existing.toPath(), StandardCharsets.UTF_8).trim();
                if (raw.startsWith("{")) {
                    JSONObject old = new JSONObject(raw);
                    String n = old.optString("nickname", "").trim();
                    String t = old.optString("member_type", "").trim();
                    String u = old.optString("userId", "").trim();
                    String un = old.optString("username", "").trim();
                    if (!n.isEmpty()) nickname = n;
                    if (!t.isEmpty()) memberType = t;
                    if (!u.isEmpty()) userId = u;
                    if (!un.isEmpty()) username = un;
                }
            } catch (Exception ignored) {}
        }
        try {
            JSONObject body = new JSONObject();
            body.put("cookie", account.cookie);
            if (requireMemberFields) {
                body.put("nickname", nickname);
                body.put("member_type", memberType);
            }
            if (!userId.isEmpty()) body.put("userId", userId);
            if (!username.isEmpty()) body.put("username", username);
            desired.put(rel, body.toString());
        } catch (Exception ignored) {}
    }

    private static void addPizazzTokenFile(
            Map<String, String> desired, String rel, String kind, Account account) {
        if (account == null) return;
        String raw = account.tokenOrCookie();
        if (raw.isEmpty()) return;
        String tokenType = "Bearer";
        String accessToken = raw;
        String refreshToken = "";
        String sub = "";
        int expiresIn = 7200;
        String deviceId = "";
        if (raw.startsWith("{")) {
            try {
                JSONObject src = new JSONObject(raw);
                JSONObject resp = src.optJSONObject("token_resp") != null ? src.optJSONObject("token_resp") : src;
                String at = firstNonBlank(resp.optString("access_token", ""), resp.optString("accessToken", ""));
                if (!at.isEmpty()) accessToken = at;
                refreshToken = firstNonBlank(resp.optString("refresh_token", ""), resp.optString("refreshToken", ""));
                String tt = firstNonBlank(resp.optString("token_type", ""), resp.optString("tokenType", ""));
                if (!tt.isEmpty()) tokenType = tt;
                sub = firstNonBlank(resp.optString("sub", ""), resp.optString("userId", ""));
                int exp = parsePositiveInt(resp.opt("expires_in"), parsePositiveInt(resp.opt("expireTime"), 7200));
                if (exp > 0) expiresIn = exp;
                deviceId = firstNonBlank(src.optString("deviceid", ""), src.optString("deviceId", ""));
            } catch (Exception ignored) {}
        }
        if (deviceId.isEmpty()) {
            deviceId = stableHexDeviceId(DEFAULT_NICKNAME + ":" + kind + ":" + accessToken);
        }
        long expiresEnd = System.currentTimeMillis() + expiresIn * 1000L;
        try {
            JSONObject tokenResp = new JSONObject();
            tokenResp.put("token_type", tokenType);
            tokenResp.put("access_token", accessToken);
            tokenResp.put("refresh_token", refreshToken);
            tokenResp.put("sub", sub);
            tokenResp.put("expires_in", expiresIn);
            tokenResp.put("expires_end", expiresEnd);

            JSONObject payload = new JSONObject();
            payload.put("token_resp", tokenResp);
            payload.put("deviceid", deviceId);
            payload.put("username", DEFAULT_NICKNAME);
            desired.put(rel, payload.toString());
        } catch (Exception ignored) {}
    }

    private static void syncCloudDriveFileAt(Map<String, Account> current, String relativePath) {
        if (relativePath == null || relativePath.isBlank()) return;
        File sdcard = Environment.getExternalStorageDirectory();
        if (sdcard != null) {
            syncCloudDriveJsonFile(safeChildFile(sdcard, relativePath), current);
        }
        Context ctx = Context.get();
        if (ctx != null && ctx.getFilesDir() != null) {
            syncCloudDriveJsonFile(safeChildFile(ctx.getFilesDir(), relativePath), current);
        }
    }

    private static void syncCloudDriveJsonFile(File file, Map<String, Account> current) {
        if (file == null) return;
        JSONObject obj = new JSONObject();
        if (file.isFile()) {
            try {
                String raw = Files.readString(file.toPath(), StandardCharsets.UTF_8).trim();
                if (raw.startsWith("{")) {
                    obj = new JSONObject(raw);
                }
            } catch (Exception ignored) {}
        }
        for (String key : CLOUD_DRIVE_CREDENTIAL_KEYS) {
            obj.remove(key);
        }
        try {
            putIfNotEmpty(obj, "quarkCookie", cookieValue(current.get("quark")));
            putIfNotEmpty(obj, "ucCookie", cookieValue(current.get("uc")));
            putIfNotEmpty(obj, "baiduCookie", cookieValue(current.get("baidu")));
            putIfNotEmpty(obj, "115Cookie", cookieValue(current.get("p115")));
            putIfNotEmpty(obj, "biliCookie", cookieValue(current.get("bilibili")));
            String xunlei = credentialForFileChannel("xunlei", current.get("xunlei"));
            if (!xunlei.isEmpty()) {
                obj.put("xunleiToken", xunlei);
                obj.put("xunleiCookie", xunlei);
                obj.put("thunderCookie", xunlei);
            }
            String guangya = credentialForFileChannel("guangya", current.get("guangya"));
            if (!guangya.isEmpty()) {
                obj.put("guangyaToken", guangya);
                obj.put("guangyaCookie", guangya);
            }
            writeTextFile(file, obj.toString());
        } catch (Exception ignored) {}
    }

    static String formatWexGuangyaJson(String raw) {
        String trimmed = trimOrEmpty(raw);
        JSONObject src = parseJsonObjectQuietly(trimmed);
        try {
            JSONObject out = new JSONObject();
            out.put("token_type", pickJsonString(src, "token_type", "tokenType", "Bearer"));
            out.put("access_token", src == null ? "" : pickJsonString(src, "access_token", "accessToken", ""));
            out.put("refresh_token", src == null ? trimmed : pickJsonString(src, "refresh_token", "refreshToken", trimmed));
            return out.toString();
        } catch (Exception ignored) {
            return trimmed;
        }
    }

    static String formatWexThunderJson(String raw) {
        String trimmed = trimOrEmpty(raw);
        JSONObject src = parseJsonObjectQuietly(trimmed);
        JSONObject resp = src != null && src.optJSONObject("token_resp") != null ? src.optJSONObject("token_resp") : src;
        String deviceId = pickJsonString(src, "deviceId", "device_id", "");
        String deviceSign = pickJsonString(src, "deviceSign", "device_sign", "");
        String peerId = pickJsonString(src, "peerId", "peer_id", "");
        String accessToken = resp == null ? "" : pickJsonString(resp, "accessToken", "access_token", "");
        String refreshToken = resp == null ? trimmed : pickJsonString(resp, "refreshToken", "refresh_token", trimmed);
        String tokenType = pickJsonString(resp, "tokenType", "token_type", "Bearer");
        String userId = firstNonBlank(pickJsonString(resp, "userId", "user_id", ""), pickJsonString(resp, "sub", "sub", ""));
        long expireTime = 0L;
        if (resp != null) {
            long rawExpire = parsePositiveLong(resp.opt("expireTime"), parsePositiveLong(resp.opt("expires_end"), 0L));
            if (rawExpire > 0) {
                expireTime = rawExpire < 1_000_000_000_000L ? rawExpire * 1000L : rawExpire;
            } else {
                long expiresIn = parsePositiveLong(resp.opt("expires_in"), 0L);
                if (expiresIn > 0) {
                    expireTime = System.currentTimeMillis() + expiresIn * 1000L;
                }
            }
        }
        try {
            JSONObject out = new JSONObject();
            out.put("accessToken", accessToken);
            out.put("refreshToken", refreshToken);
            out.put("tokenType", tokenType);
            out.put("userId", userId);
            out.put("expireTime", expireTime);
            out.put("authVersion", "downloadprovider-25.0.6.30");
            out.put("authPackage", "com.xunlei.downloadprovider");
            out.put("authClientId", "Xp6vsxz_7IYVw2BB");
            if (!deviceId.isEmpty()) out.put("deviceId", deviceId);
            if (!deviceSign.isEmpty()) out.put("deviceSign", deviceSign);
            if (!peerId.isEmpty()) out.put("peerId", peerId);
            return out.toString();
        } catch (Exception ignored) {
            return trimmed;
        }
    }

    private static void syncCookieManager(Map<String, Account> current) {
        try {
            Context ctx = Context.get();
            if (ctx == null) return;
            CookieManager manager = CookieManager.getInstance();
            SharedPreferences tracker = ctx.getSharedPreferences(OWNED_PREFS_NAME, 0);
            Set<String> previouslyOwned = parseCsvSet(tracker.getString(OWNED_COOKIES_KEY, ""));

            Map<String, Map<String, String>> desiredByHost = new LinkedHashMap<>();
            for (ProviderRule rule : RULES) {
                Account a = current.get(rule.id);
                if (a == null || !a.hasCookie()) continue;
                Map<String, String> pairs = parseCookiePairs(a.cookie);
                if (pairs.isEmpty()) continue;
                for (String domain : rule.domains) {
                    desiredByHost.computeIfAbsent(domain, k -> new LinkedHashMap<>()).putAll(pairs);
                }
            }

            Set<String> nextOwned = new LinkedHashSet<>();
            for (String token : previouslyOwned) {
                int sep = token.indexOf('|');
                if (sep <= 0) continue;
                String host = token.substring(0, sep);
                String name = token.substring(sep + 1);
                Map<String, String> hostMap = desiredByHost.get(host);
                if (hostMap == null || !hostMap.containsKey(name)) {
                    manager.setCookie("https://" + host + "/", name + "=");
                }
            }

            for (Map.Entry<String, Map<String, String>> entry : desiredByHost.entrySet()) {
                String host = entry.getKey();
                String url = "https://" + host + "/";
                for (Map.Entry<String, String> kv : entry.getValue().entrySet()) {
                    String tag = host + "|" + kv.getKey();
                    manager.setCookie(url, kv.getKey() + "=" + kv.getValue());
                    nextOwned.add(tag);
                }
            }
            tracker.edit().putString(OWNED_COOKIES_KEY, String.join(",", nextOwned)).apply();
        } catch (Throwable ignored) {
        }
    }

    private static String extractRelativeCloudDrivePath(Object rawValue) {
        if (!(rawValue instanceof String s)) return "";
        String trimmed = s.trim();
        if (trimmed.isEmpty()) return "";
        String lower = trimmed.toLowerCase(Locale.ROOT);
        if (lower.startsWith("http://") || lower.startsWith("https://")) return "";
        // 只把明确像本地文件路径的值（含 / 或 .txt / .json）视为相对路径，避免误把裸 Cookie 当成文件名
        if (!trimmed.startsWith("./") && !lower.endsWith(".txt") && !lower.endsWith(".json")) return "";
        if (trimmed.contains("=") || trimmed.contains(";")) return "";
        String normalized = trimmed.replace('\\', '/').replaceFirst("^\\.{0,2}/+", "");
        if (normalized.isEmpty() || normalized.contains("..")) return "";
        return normalized;
    }

    private static boolean writeTextFile(File target, String content) {
        try {
            File parent = target.getParentFile();
            if (parent != null && !parent.exists()) {
                parent.mkdirs();
            }
            if (parent == null || !parent.isDirectory()) return false;
            Files.writeString(target.toPath(), content, StandardCharsets.UTF_8);
            return true;
        } catch (IOException ignored) {
            return false;
        }
    }

    private static String credentialForFileChannel(String providerId, Account account) {
        if (account == null) return "";
        if ("xunlei".equals(providerId) || "guangya".equals(providerId) || "p123".equals(providerId)) {
            return account.tokenOrCookie();
        }
        return account.cookieOrToken();
    }

    private static String cookieValue(Account account) {
        return account != null && account.hasCookie() ? account.cookie : "";
    }

    private static void putIfNotEmpty(JSONObject obj, String key, String value) throws org.json.JSONException {
        if (value != null && !value.isEmpty()) {
            obj.put(key, value);
        }
    }

    private static void putCookieIfPresent(Map<String, String> map, String key, Account account) {
        if (account != null && account.hasCookie()) {
            map.put(key, account.cookie);
        }
    }

    private static void putRawIfCookie(Map<String, String> map, String rel, Account account) {
        if (account != null && account.hasCookie()) {
            map.put(rel, account.cookie);
        }
    }

    private static File safeChildFile(File root, String rel) {
        try {
            File canonRoot = root.getCanonicalFile();
            File candidate = new File(canonRoot, rel).getCanonicalFile();
            String rootPath = canonRoot.getPath();
            String candPath = candidate.getPath();
            if (!candPath.startsWith(rootPath + File.separator)) return null;
            return candidate;
        } catch (IOException ignored) {
            return null;
        }
    }

    private static JSONObject parseJsonObjectQuietly(String text) {
        if (text == null || !text.startsWith("{")) return null;
        try {
            return new JSONObject(text);
        } catch (Exception ignored) {
            return null;
        }
    }

    private static String pickJsonString(JSONObject obj, String keyA, String keyB, String fallback) {
        if (obj == null) return fallback;
        String v = firstNonBlank(obj.optString(keyA, ""), obj.optString(keyB, ""));
        return v.isEmpty() ? fallback : v;
    }

    private static String firstNonBlank(String a, String b) {
        if (a != null && !a.trim().isEmpty()) return a.trim();
        if (b != null && !b.trim().isEmpty()) return b.trim();
        return "";
    }

    private static int parsePositiveInt(Object val, int fallback) {
        long parsed = parsePositiveLong(val, fallback);
        return parsed > 0 && parsed <= Integer.MAX_VALUE ? (int) parsed : fallback;
    }

    private static long parsePositiveLong(Object val, long fallback) {
        if (val instanceof Number n) {
            long v = n.longValue();
            return v > 0 ? v : fallback;
        }
        if (val instanceof String s && !s.isBlank()) {
            try {
                long v = Long.parseLong(s.trim());
                return v > 0 ? v : fallback;
            } catch (NumberFormatException ignored) {}
        }
        return fallback;
    }

    private static String stableHexDeviceId(String seedText) {
        byte[] seed = seedText.getBytes(StandardCharsets.UTF_8);
        int[] bytes = new int[16];
        for (int i = 0; i < seed.length; i++) {
            bytes[i % 16] = (bytes[i % 16] * 31 + (seed[i] & 0xff) + i) & 0xff;
        }
        StringBuilder sb = new StringBuilder(32);
        for (int b : bytes) {
            sb.append(String.format("%02x", b));
        }
        return sb.toString();
    }

    private static boolean matchesAnyDomain(String host, List<String> domains) {
        for (String d : domains) {
            if (host.equals(d) || host.endsWith("." + d)) return true;
        }
        return false;
    }

    private static String formatAuthorization(String token, boolean bearer) {
        String trimmed = token.trim();
        if (!bearer) return trimmed;
        String lower = trimmed.toLowerCase(Locale.ROOT);
        if (lower.startsWith("bearer ") || lower.startsWith("basic ")) return trimmed;
        return "Bearer " + trimmed;
    }

    private static boolean hasHeader(String value) {
        return value != null && !value.isBlank();
    }

    private static boolean isBlankJsonValue(Object value) {
        if (value == null || value == JSONObject.NULL) return true;
        return value instanceof String s && s.trim().isEmpty();
    }

    private static int effectivePort(String scheme, int port) {
        if (port > 0) return port;
        return "https".equalsIgnoreCase(scheme) ? 443 : 80;
    }

    private static URI parseUriQuietly(String url) {
        try {
            return URI.create(url.trim());
        } catch (IllegalArgumentException ignored) {
            return null;
        }
    }

    private static Map<String, String> parseCookiePairs(String header) {
        Map<String, String> out = new LinkedHashMap<>();
        if (header == null || header.isBlank()) return out;
        for (String part : header.split(";")) {
            String trimmed = part.trim();
            int eq = trimmed.indexOf('=');
            if (eq <= 0) continue;
            String name = trimmed.substring(0, eq).trim();
            String value = trimmed.substring(eq + 1).trim();
            if (!name.isEmpty()) out.put(name, value);
        }
        return out;
    }

    private static Set<String> parseCsvSet(String csv) {
        Set<String> set = new HashSet<>();
        if (csv == null || csv.isBlank()) return set;
        for (String item : csv.split(",")) {
            String t = item.trim();
            if (!t.isEmpty()) set.add(t);
        }
        return set;
    }

    static String normalizeId(String id) {
        if (id == null) return "";
        String lower = id.trim().toLowerCase(Locale.ROOT);
        return switch (lower) {
            case "115", "pan115" -> "p115";
            case "bili" -> "bilibili";
            case "thunder" -> "xunlei";
            case "123", "pan123" -> "p123";
            case "189", "pan189" -> "tianyi";
            case "139", "pan139", "caiyun", "yidong" -> "yun139";
            default -> lower;
        };
    }

    private static String trimOrEmpty(String value) {
        return value == null ? "" : value.trim();
    }

    private static String text(Object value) {
        return value instanceof String s ? s.trim() : "";
    }
}
