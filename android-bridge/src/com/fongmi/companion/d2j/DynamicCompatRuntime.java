package com.fongmi.companion.d2j;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/**
 * 桌面 JVM 与 Android ART 之间的通用运行期差异兜底。
 *
 * <p>典型问题：混淆器常把数组 {@code arr.clone()} 改写为反射查找
 * {@code Class.forName("[I").getMethod("clone")} 或 {@code getDeclaredMethod("clone")}。
 * Android ART 上可以返回并调用，但桌面 JVM 按 JLS §10.7 不把数组合成的 {@code clone()} 暴露在
 * {@code getMethod / getDeclaredMethod} 中，导致抛出 {@code NoSuchMethodException} 并被混淆器静默吞掉。
 */
public final class DynamicCompatRuntime {
    private static final Method ARRAY_CLONE_METHOD;

    public static final class ArrayClonePlaceholder {
        public Object clone() {
            return null;
        }
    }

    static {
        try {
            ARRAY_CLONE_METHOD = ArrayClonePlaceholder.class.getMethod("clone");
        } catch (NoSuchMethodException impossible) {
            throw new ExceptionInInitializerError(impossible);
        }
    }

    private DynamicCompatRuntime() {}

    public static Method getMethod(Class<?> type, String name, Class<?>... parameterTypes) throws NoSuchMethodException {
        if (type != null && type.isArray() && "clone".equals(name)
                && (parameterTypes == null || parameterTypes.length == 0)) {
            return ARRAY_CLONE_METHOD;
        }
        return type.getMethod(name, parameterTypes);
    }

    public static Method getDeclaredMethod(Class<?> type, String name, Class<?>... parameterTypes) throws NoSuchMethodException {
        if (type != null && type.isArray() && "clone".equals(name)
                && (parameterTypes == null || parameterTypes.length == 0)) {
            return ARRAY_CLONE_METHOD;
        }
        return type.getDeclaredMethod(name, parameterTypes);
    }

    public static Object invokeMethod(Method method, Object target, Object... args)
            throws IllegalAccessException, InvocationTargetException {
        if (method != null && ARRAY_CLONE_METHOD.equals(method) && target != null && target.getClass().isArray()
                && (args == null || args.length == 0)) {
            return cloneArray(target);
        }
        return method.invoke(target, args);
    }

    public static Object cloneArray(Object array) {
        if (array instanceof byte[] a) return a.clone();
        if (array instanceof int[] a) return a.clone();
        if (array instanceof long[] a) return a.clone();
        if (array instanceof short[] a) return a.clone();
        if (array instanceof char[] a) return a.clone();
        if (array instanceof boolean[] a) return a.clone();
        if (array instanceof float[] a) return a.clone();
        if (array instanceof double[] a) return a.clone();
        if (array instanceof Object[] a) return a.clone();
        throw new IllegalArgumentException("Not an array: " + (array == null ? "null" : array.getClass().getName()));
    }

    /**
     * 将 Android 硬编码外部存储路径（{@code /storage/emulated/0/...}、{@code /sdcard/...} 等）
     * 轻量重定向到桌面宿主 {@link android.os.Environment#getExternalStorageDirectory()}。
     * 其余任何路径原样返回，零拷贝。
     */
    public static String remapAndroidPath(String path) {
        if (path == null || path.isEmpty() || path.charAt(0) != '/') {
            return path;
        }
        String rel = stripAndroidSdcardPrefix(path);
        if (rel == null) {
            return path;
        }
        java.io.File sdcard = android.os.Environment.getExternalStorageDirectory();
        if (sdcard == null) {
            return path;
        }
        return rel.isEmpty() ? sdcard.getAbsolutePath() : new java.io.File(sdcard, rel).getPath();
    }

    private static String stripAndroidSdcardPrefix(String path) {
        String[] prefixes = {
                "/storage/emulated/0",
                "/storage/emulated/legacy",
                "/sdcard",
                "/mnt/sdcard"
        };
        for (String prefix : prefixes) {
            if (path.equals(prefix)) {
                return "";
            }
            if (path.startsWith(prefix) && path.length() > prefix.length() && path.charAt(prefix.length()) == '/') {
                String rest = path.substring(prefix.length() + 1);
                while (rest.startsWith("/")) {
                    rest = rest.substring(1);
                }
                return rest;
            }
        }
        return null;
    }
}
