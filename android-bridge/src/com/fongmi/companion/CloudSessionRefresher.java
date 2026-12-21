package com.fongmi.companion;

import org.json.JSONObject;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * 夸克 / UC 网盘会话刷新器：
 * 通过官方 PC 客户端 {@code /member} 接口探活并合并响应下发的新 {@code Set-Cookie}（尤其是 {@code __puus}）。
 *
 * <p>配合播放链路「已绑定却仍提示未登录 / download 404」的自愈重试：
 * <ul>
 *   <li>若响应下发了新的 {@code __puus} 等 Cookie，合并回写 {@link CloudAccountRegistry} 并重写所有同步通道；</li>
 *   <li>若网络异常（{@code valid == null}），保持原凭据不动，绝不误清用户登录态；</li>
 *   <li>同一服务商在冷却期内（默认 10 秒）节流，避免并发播放/切集打爆上游接口。</li>
 * </ul>
 */
public final class CloudSessionRefresher {

    public record Result(String cookie, boolean changed, Boolean valid) {}

    private static final String QUARK_UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                    + "(KHTML, like Gecko) quark-cloud-drive/2.5.20 Chrome/100.0.4896.160 "
                    + "Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch";
    private static final String QUARK_REFERER = "https://pan.quark.cn/";
    private static final String QUARK_ORIGIN = "https://pan.quark.cn";
    private static final URI QUARK_MEMBER_URI = URI.create(
            "https://drive-pc.quark.cn/1/clouddrive/member"
                    + "?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true&_ch=home&fetch_identity=true");

    private static final String UC_UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                    + "(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
    private static final String UC_REFERER = "https://drive.uc.cn/";
    private static final String UC_ORIGIN = "https://drive.uc.cn";
    private static final URI UC_MEMBER_URI = URI.create(
            "https://pc-api.uc.cn/1/clouddrive/member"
                    + "?entry=ft&fr=pc&pr=UCBrowser&fetch_subscribe=true&_ch=home");

    private static final long COOLDOWN_MS = 10_000L;
    private static final Map<String, Long> LAST_REFRESH_AT = new ConcurrentHashMap<>();

    private static volatile HttpClient sharedClient;

    private CloudSessionRefresher() {}

    /**
     * 刷新指定网盘的会话并同步写回注册表与磁盘通道。
     *
     * @return 是否实际更新了凭据或完成了重同步
     */
    public static boolean refreshAndApply(String providerId) {
        String id = providerId == null ? "" : providerId.trim().toLowerCase(Locale.ROOT);
        CloudAccountRegistry.Account account = CloudAccountRegistry.account(id);
        if (account == null) return false;

        if (!"quark".equals(id) && !"uc".equals(id)) {
            CloudAccountRegistry.resyncAll();
            return true;
        }
        if (!account.hasCookie()) {
            CloudAccountRegistry.resyncAll();
            return false;
        }

        long now = System.currentTimeMillis();
        Long last = LAST_REFRESH_AT.get(id);
        if (last != null && now - last < COOLDOWN_MS) {
            // 冷却期内仍重写一遍磁盘通道（防止蜘蛛清掉了本地文件），不重复打上游 /member。
            CloudAccountRegistry.resyncAll();
            return true;
        }
        LAST_REFRESH_AT.put(id, now);

        Result result = refresh(id, account.cookie());
        if (result.changed() && !Boolean.FALSE.equals(result.valid()) && !result.cookie().isBlank()) {
            CloudAccountRegistry.updateProviderCookie(id, result.cookie());
            System.out.println("[CloudSessionRefresher] 已刷新 " + id + " 会话 Cookie 并重同步全部通道");
            return true;
        }
        CloudAccountRegistry.resyncAll();
        return !Boolean.FALSE.equals(result.valid());
    }

    public static Result refresh(String providerId, String cookie) {
        String id = providerId == null ? "" : providerId.trim().toLowerCase(Locale.ROOT);
        if ("quark".equals(id)) {
            return probe(QUARK_MEMBER_URI, QUARK_UA, QUARK_REFERER, QUARK_ORIGIN, cookie, client());
        }
        if ("uc".equals(id)) {
            return probe(UC_MEMBER_URI, UC_UA, UC_REFERER, UC_ORIGIN, cookie, client());
        }
        return new Result(cookie == null ? "" : cookie.trim(), false, null);
    }

    /** 供测试注入本地端点与 HttpClient。 */
    static Result probe(URI endpoint, String ua, String referer, String origin, String cookie, HttpClient httpClient) {
        String original = cookie == null ? "" : cookie.trim();
        if (original.isEmpty()) {
            return new Result("", false, null);
        }
        String base = sanitizeCookie(original);
        try {
            HttpRequest request = HttpRequest.newBuilder(endpoint)
                    .timeout(Duration.ofSeconds(12))
                    .header("User-Agent", ua)
                    .header("Referer", referer)
                    .header("Origin", origin)
                    .header("Accept", "application/json, text/plain, */*")
                    .header("Cookie", base)
                    .GET()
                    .build();
            HttpResponse<String> response = httpClient.send(request, HttpResponse.BodyHandlers.ofString());
            List<String> setCookies = response.headers().allValues("Set-Cookie");
            String merged = mergeSetCookies(base, setCookies);

            int status = response.statusCode();
            Integer code = parseCode(response.body());
            boolean valid = status == 200 && Integer.valueOf(0).equals(code);
            boolean guest = status == 401 || Integer.valueOf(31001).equals(code);
            Boolean state = valid ? Boolean.TRUE : (guest ? Boolean.FALSE : null);
            return new Result(merged, !merged.equals(original), state);
        } catch (Exception ignored) {
            return new Result(original, false, null);
        }
    }

    /** 清除键名含 {@code $} 等非法残留片段（如 {@code $1__puus}），避免吞掉同名 Set-Cookie。 */
    public static String sanitizeCookie(String cookie) {
        if (cookie == null || cookie.isBlank()) return "";
        List<String> kept = new ArrayList<>();
        for (String part : cookie.split(";")) {
            String trimmed = part.trim();
            int eq = trimmed.indexOf('=');
            if (eq <= 0) continue;
            String key = trimmed.substring(0, eq).trim();
            if (key.isEmpty() || key.indexOf('$') >= 0) continue;
            kept.add(trimmed);
        }
        return String.join("; ", kept);
    }

    /** 合并响应 {@code Set-Cookie} 到基础 Cookie（同名大小写不敏感覆盖，新键追加）。 */
    public static String mergeSetCookies(String base, Iterable<String> setCookies) {
        String out = base == null ? "" : base.trim();
        if (setCookies == null) return out;
        for (String line : setCookies) {
            if (line == null || line.isBlank()) continue;
            int semi = line.indexOf(';');
            String pair = (semi >= 0 ? line.substring(0, semi) : line).trim();
            int eq = pair.indexOf('=');
            if (eq <= 0) continue;
            String key = pair.substring(0, eq).trim();
            if (key.isEmpty()) continue;
            String value = pair.substring(eq + 1).trim();
            Pattern reg = Pattern.compile("(^|;\\s*)" + Pattern.quote(key) + "=[^;]*", Pattern.CASE_INSENSITIVE);
            Matcher matcher = reg.matcher(out);
            if (matcher.find()) {
                String prefix = matcher.group(1) == null ? "" : matcher.group(1);
                String replacement = Matcher.quoteReplacement(prefix + key + "=" + value);
                out = matcher.replaceFirst(replacement);
            } else {
                out = out.isEmpty() ? (key + "=" + value) : (out + "; " + key + "=" + value);
            }
        }
        return out;
    }

    static void clearCooldownsForTest() {
        LAST_REFRESH_AT.clear();
    }

    private static Integer parseCode(String body) {
        if (body == null || body.isBlank()) return null;
        try {
            JSONObject obj = new JSONObject(body);
            if (!obj.has("code")) return null;
            Object v = obj.opt("code");
            if (v instanceof Number n) return n.intValue();
            if (v instanceof String s && !s.isBlank()) return Integer.parseInt(s.trim());
        } catch (Exception ignored) {
        }
        return null;
    }

    private static HttpClient client() {
        HttpClient c = sharedClient;
        if (c != null) return c;
        synchronized (CloudSessionRefresher.class) {
            if (sharedClient == null) {
                sharedClient = HttpClient.newBuilder()
                        .connectTimeout(Duration.ofSeconds(10))
                        .followRedirects(HttpClient.Redirect.NORMAL)
                        .build();
            }
            return sharedClient;
        }
    }
}
