package com.fongmi.companion;

import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.net.ProxySelector;
import java.net.SocketAddress;
import java.net.URI;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Map;
import java.util.WeakHashMap;
import okhttp3.ConnectionPool;
import okhttp3.OkHttpClient;

/** Application routing policy; the selector identity stays stable for cached clients. */
public final class FallbackProxySelector extends ProxySelector {
    private static final FallbackProxySelector SHARED = new FallbackProxySelector(null);
    private volatile Policy policy;
    private record RoutedClient(Policy policy, OkHttpClient client) {}
    private static final Map<OkHttpClient, RoutedClient> CLIENTS = new WeakHashMap<>();

    FallbackProxySelector(Proxy proxy) {
        policy = new Policy("legacy", proxy, proxy, 0);
    }

    public static boolean install(String spec) {
        Proxy proxy = parse(spec);
        if (proxy == null) return false;
        configure("legacy", spec, spec);
        return true;
    }

    public static synchronized long configure(String mode, String http, String https) {
        if (!List.of("legacy", "direct", "system", "manual").contains(mode))
            throw new IllegalArgumentException("Unknown outbound proxy mode");
        Proxy httpProxy = endpoint(http), httpsProxy = endpoint(https);
        if (mode.equals("manual") && (httpProxy == null || httpsProxy == null))
            throw new IllegalArgumentException("Manual proxy requires an HTTP endpoint");
        if (mode.equals("direct")) { httpProxy = null; httpsProxy = null; }
        Policy previous = SHARED.policy;
        if (!previous.mode.equals(mode) || !Objects.equals(previous.http, httpProxy)
                || !Objects.equals(previous.https, httpsProxy)) {
            SHARED.policy = new Policy(mode, httpProxy, httpsProxy, previous.generation + 1);
        }
        ProxySelector.setDefault(SHARED);
        return SHARED.policy.generation;
    }

    private static Proxy endpoint(String value) {
        if (value == null || value.isBlank()) return null;
        Proxy proxy = parse(value);
        if (proxy == null) throw new IllegalArgumentException("Invalid HTTP proxy endpoint");
        return proxy;
    }

    public static long generation() { return SHARED.policy.generation; }
    public static boolean explicit() { return !SHARED.policy.mode.equals("legacy"); }
    public static ProxySelector snapshot() { return SHARED.policy; }

    /** Snapshot the policy before OkHttp acquires or reuses a connection. */
    public static synchronized OkHttpClient clientForRequest(OkHttpClient original) {
        Policy current = SHARED.policy;
        ProxySelector originalSelector = original.proxySelector();
        if (ProxySelector.getDefault() != SHARED
                || current.mode.equals("legacy") && originalSelector != SHARED
                    && !(originalSelector instanceof Policy)) return original;
        if (originalSelector == current && original.proxy() == null) return original;
        RoutedClient cached = CLIENTS.get(original);
        if (cached != null && cached.policy == current) return cached.client;
        OkHttpClient client = original.newBuilder().proxy(null).proxySelector(current)
                .connectionPool(new ConnectionPool()).build();
        CLIENTS.put(original, new RoutedClient(current, client));
        if (cached != null) cached.client.connectionPool().evictAll();
        return client;
    }

    public static Map<String, String> childProxyPolicy() {
        Policy current = SHARED.policy;
        return Map.of("mode", current.mode, "http", current.http == null ? "" : proxyUrl(current.http),
                "https", current.https == null ? "" : proxyUrl(current.https));
    }

    /** Explicit child-process policy does not inherit a second environmental route. */
    public static long applyChildEnvironment(Map<String, String> environment) {
        Policy current = SHARED.policy;
        environment.remove("XIUGOU_OUTBOUND_PROXY_MODE");
        if (!current.mode.equals("legacy")) {
            environment.put("XIUGOU_OUTBOUND_PROXY_MODE", current.mode);
            environment.keySet().removeIf(key -> List.of("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY")
                    .contains(key.toUpperCase(Locale.ROOT)));
            if (current.http != null) environment.put("http_proxy", proxyUrl(current.http));
            if (current.https != null) environment.put("https_proxy", proxyUrl(current.https));
            environment.put("no_proxy", "localhost,127.0.0.1,::1");
        }
        return current.generation;
    }

    private static String proxyUrl(Proxy proxy) {
        InetSocketAddress address = (InetSocketAddress) proxy.address();
        String host = address.getHostString();
        if (host.contains(":")) host = "[" + host + "]";
        return "http://" + host + ":" + address.getPort();
    }

    static Proxy parse(String spec) {
        if (spec == null || spec.isBlank()) return null;
        try {
            URI uri = URI.create(spec.contains("://") ? spec.trim() : "http://" + spec.trim());
            if (!"http".equalsIgnoreCase(uri.getScheme()) || uri.getHost() == null
                    || uri.getRawUserInfo() != null || uri.getRawQuery() != null || uri.getRawFragment() != null
                    || !(uri.getPath().isEmpty() || uri.getPath().equals("/"))
                    || uri.getPort() < 1 || uri.getPort() > 65535) return null;
            String host = uri.getHost();
            if (host.startsWith("[")) host = host.substring(1, host.length() - 1);
            return new Proxy(Proxy.Type.HTTP, InetSocketAddress.createUnresolved(host, uri.getPort()));
        } catch (IllegalArgumentException error) { return null; }
    }

    @Override public List<Proxy> select(URI uri) { return policy.select(uri); }
    @Override public void connectFailed(URI uri, SocketAddress address, IOException error) {}

    static boolean isLoopback(String host) {
        if (host == null) return false;
        String h = host.toLowerCase(Locale.ROOT);
        if (h.startsWith("[") && h.endsWith("]")) h = h.substring(1, h.length() - 1);
        if (h.equals("localhost") || h.equals("localhost.") || h.endsWith(".localhost")) return true;
        if (!h.matches("[0-9.]+") && h.indexOf(':') < 0) return false;
        try { return InetAddress.getByName(h).isLoopbackAddress(); }
        catch (IOException error) { return false; }
    }

    /** Legacy Windows bypass policy; explicit modes bypass only loopback. */
    static boolean isLocal(String host) {
        if (host == null) return false;
        if (isLoopback(host)) return true;
        String h = host.toLowerCase(Locale.ROOT);
        if (h.indexOf('.') < 0 && h.indexOf(':') < 0) return true;
        if (!h.matches("[0-9.]+")) return false;
        try {
            InetAddress address = InetAddress.getByName(h);
            return address.isSiteLocalAddress() || address.isLinkLocalAddress() || address.isAnyLocalAddress();
        } catch (IOException error) { return false; }
    }

    private static final class Policy extends ProxySelector {
        final String mode;
        final Proxy http, https;
        final long generation;
        Policy(String mode, Proxy http, Proxy https, long generation) {
            this.mode = mode; this.http = http; this.https = https; this.generation = generation;
        }
        @Override public List<Proxy> select(URI uri) {
            if (uri == null) throw new IllegalArgumentException("uri == null");
            String scheme = String.valueOf(uri.getScheme()).toLowerCase(Locale.ROOT);
            if ((!scheme.equals("http") && !scheme.equals("https")) || uri.getHost() == null
                    || isLoopback(uri.getHost()) || mode.equals("direct")
                    || mode.equals("legacy") && isLocal(uri.getHost())) return List.of(Proxy.NO_PROXY);
            Proxy proxy = scheme.equals("https") ? https : http;
            if (proxy == null) return List.of(Proxy.NO_PROXY);
            return mode.equals("legacy")
                    ? Collections.unmodifiableList(Arrays.asList(Proxy.NO_PROXY, proxy)) : List.of(proxy);
        }
        @Override public void connectFailed(URI uri, SocketAddress address, IOException error) {}
    }
}
