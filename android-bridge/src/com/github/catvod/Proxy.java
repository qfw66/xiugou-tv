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
        return callerPlaybackPort();
    }

    public static String getUrl(boolean allowLoopback) {
        if (!allowLoopback) return "";
        int port = callerPlaybackPort();
        return port > 0 ? "http://127.0.0.1:" + port + "/proxy" : "";
    }

    /**
     * 沿调用栈向上查找最近的、已绑定本地回环代理的载荷 ClassLoader。
     *
     * <p>载荷经 DEX 转换后，反射调用 {@code Method.invoke} 会经过宿主的
     * {@code DynamicCompatRuntime.invokeMethod}，仅看单层调用者会拿到宿主类加载器并返回 0，
     * 触发载荷同步扫描 8964–9977 端口。遍历栈帧可穿透反射/兼容桥接帧并保持多载荷端口隔离。
     */
    private static int callerPlaybackPort() {
        return CALLER.walk(frames -> frames
                .map(StackWalker.StackFrame::getDeclaringClass)
                .filter(type -> type != Proxy.class)
                .map(Class::getClassLoader)
                .filter(loader -> loader != null)
                .mapToInt(GuardProxyServer::portOf)
                .filter(port -> port > 0)
                .findFirst()
                .orElse(0));
    }
}
