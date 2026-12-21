package com.fongmi.companion;

import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Set;

/**
 * 加固壳网盘扫码闸门绕过（FtyGuard / WoGGGuard / Pan 等）。
 *
 * <p>部分加固壳在 {@code Cloud_quark.playerContent} 等入口检查静态布尔开关 {@code tF}
 * 与当前线路字段 {@code N} / {@code merge.QB.G4}，即使宿主已通过统一登录写入 Cookie，
 * 仍会因未走壳内扫码流程而提示「未扫码登录无法观看」。
 *
 * <p>策略：不硬编码 JAR 摘要或混淆名，仅在已绑定统一网盘账号时按候选 {@link ClassLoader}
 * 反射置位 {@code tF = true} 并对齐线路名；反射失败全部静默跳过，不影响普通蜘蛛。
 */
public final class DriveLoginGuard {

    private static final List<String> SWITCH_CLASSES = List.of(
            "com.github.catvod.spider.Cloud_quark",
            "com.github.catvod.spider.Cloud_uc",
            "com.github.catvod.spider.Cloud_ucpan",
            "com.github.catvod.spider.Cloud_baidu",
            "com.github.catvod.spider.Cloud_115",
            "com.github.catvod.spider.Cloud_ali",
            "com.github.catvod.spider.Cloud_thunder",
            "com.github.catvod.spider.Cloud_guangya"
    );

    private static final String[][] LINE_FIELDS = {
            {"com.github.catvod.spider.Cloud_quark", "N"},
            {"com.github.catvod.spider.merge.QB", "G4"},
            {"com.github.catvod.spider.Cloud_uc", "N"},
            {"com.github.catvod.spider.Cloud_ucpan", "N"},
            {"com.github.catvod.spider.Cloud_baidu", "N"},
    };

    private DriveLoginGuard() {}

    /**
     * 在调用 {@code spider.playerContent(flag, ...)} 前调用。
     * 仅当统一网盘注册表非空时触发；返回是否至少翻转了一个开关字段。
     */
    public static boolean skip(Object spider, String flag) {
        if (spider == null || CloudAccountRegistry.size() <= 0) {
            return false;
        }
        return skipUnconditionally(spider, flag, GuardProxyServer.payloadLoader(spider));
    }

    /** 供测试和明确已知载荷加载器的路径直接调用。 */
    static boolean skipUnconditionally(Object spider, String flag, ClassLoader primaryLoader) {
        try {
            return apply(flag == null ? "" : flag, candidateLoaders(spider, primaryLoader));
        } catch (Throwable ignored) {
            return false;
        }
    }

    static boolean apply(String flag, List<ClassLoader> loaders) {
        if (loaders == null || loaders.isEmpty()) return false;
        boolean flipped = false;
        for (String className : SWITCH_CLASSES) {
            for (ClassLoader loader : loaders) {
                try {
                    Class<?> guard = Class.forName(className, true, loader);
                    Field field = guard.getDeclaredField("tF");
                    if (field.getType() != boolean.class || !Modifier.isStatic(field.getModifiers())) {
                        continue;
                    }
                    field.setAccessible(true);
                    field.setBoolean(null, true);
                    if (field.getBoolean(null)) {
                        flipped = true;
                    }
                } catch (Throwable ignored) {
                    // 当前加载器无此类/字段时静默跳过
                }
            }
        }

        if (flag != null && !flag.isEmpty()) {
            for (String[] pair : LINE_FIELDS) {
                String owner = pair[0];
                String fieldName = pair[1];
                for (ClassLoader loader : loaders) {
                    try {
                        Class<?> guard = Class.forName(owner, true, loader);
                        Field field = guard.getDeclaredField(fieldName);
                        if (field.getType() != String.class || !Modifier.isStatic(field.getModifiers())) {
                            continue;
                        }
                        field.setAccessible(true);
                        field.set(null, flag);
                    } catch (Throwable ignored) {
                        // 静默跳过
                    }
                }
            }
        }
        return flipped;
    }

    static List<ClassLoader> candidateLoaders(Object spider, ClassLoader primaryLoader) {
        Set<ClassLoader> seen = Collections.newSetFromMap(new IdentityHashMap<>());
        List<ClassLoader> loaders = new ArrayList<>();

        addChain(primaryLoader, seen, loaders);
        if (spider != null) {
            addChain(spider.getClass().getClassLoader(), seen, loaders);
        }
        addChain(Thread.currentThread().getContextClassLoader(), seen, loaders);

        // 某些加固壳把真实实现挂在 DexNative.loader 中，补充探测一次。
        for (ClassLoader loader : new ArrayList<>(loaders)) {
            try {
                Class<?> dexNative = Class.forName("com.github.catvod.spider.DexNative", false, loader);
                Field field = dexNative.getDeclaredField("loader");
                field.setAccessible(true);
                Object payloadLoader = field.get(null);
                if (payloadLoader instanceof ClassLoader cl) {
                    addChain(cl, seen, loaders);
                }
            } catch (Throwable ignored) {
                // 普通蜘蛛没有 DexNative，静默忽略
            }
        }
        return loaders;
    }

    private static void addChain(ClassLoader start, Set<ClassLoader> seen, List<ClassLoader> out) {
        ClassLoader current = start;
        int hops = 0;
        while (current != null && hops++ < 16 && seen.add(current)) {
            out.add(current);
            try {
                current = current.getParent();
            } catch (Throwable ignored) {
                break;
            }
        }
    }
}
