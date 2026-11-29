package com.github.catvod;

import com.fongmi.companion.GuardProxyServer;

/**
 * FongMi 宿主的本地代理接口。播放端口只归属于当前调用载荷的 ClassLoader。
 * {@code getHostPort()} 属于独立的消息协议，桌面端不提供该服务，不能返回 RPC 或媒体端口。
 */
public final class Proxy {
    private static final StackWalker CALLER = StackWalker.getInstance(StackWalker.Option.RETAIN_CLASS_REFERENCE);

    private Proxy() {
    }

    public static String getHostPort() {
        return "";
    }

    public static int getPort() {
        return playbackPort(CALLER.getCallerClass().getClassLoader());
    }

    public static String getUrl(boolean allowLoopback) {
        if (!allowLoopback) return "";
        int port = playbackPort(CALLER.getCallerClass().getClassLoader());
        return port > 0 ? "http://127.0.0.1:" + port + "/proxy" : "";
    }

    private static int playbackPort(ClassLoader loader) {
        return loader == null ? 0 : Math.max(0, GuardProxyServer.portOf(loader));
    }
}
