package com.fongmi.companion.hardshell;

import com.github.unidbg.linux.android.dvm.AbstractJni;
import com.github.unidbg.linux.android.dvm.BaseVM;
import com.github.unidbg.linux.android.dvm.DvmClass;
import com.github.unidbg.linux.android.dvm.DvmObject;
import com.github.unidbg.linux.android.dvm.StringObject;
import com.github.unidbg.linux.android.dvm.VarArg;
import com.github.unidbg.linux.android.dvm.array.ArrayObject;
/**
 * 通用 Android ARM64 unidbg JNI 回调基类，供 FishNativeMain 与 DynamicNativeMain 共用。
 * 补齐加固库在 JNI_OnLoad / 加解密时最常访问的只读系统属性与上下文方法，并在缺回调时输出清晰诊断。
 */
public class AndroidJniSupport extends AbstractJni {
    public static final String DEFAULT_PACKAGE = "com.fongmi.android.tv";
    protected final String packageName;
    protected final String filesDir;
    protected final String cacheDir;
    protected final boolean strictWuyi;

    public AndroidJniSupport(String packageName, boolean strictWuyi) {
        this.packageName = packageName == null || packageName.isEmpty() ? DEFAULT_PACKAGE : packageName;
        this.filesDir = "/data/user/0/" + this.packageName + "/files";
        this.cacheDir = "/data/user/0/" + this.packageName + "/cache";
        this.strictWuyi = strictWuyi;
    }

    @Override
    public DvmObject<?> callStaticObjectMethod(BaseVM vm, DvmClass owner, String signature, VarArg args) {
        if ("com/github/catvod/spider/Init->context()Landroid/app/Application;".equals(signature)
                || "android/app/ActivityThread->currentApplication()Landroid/app/Application;".equals(signature)) {
            return vm.resolveClass("android/app/Application", vm.resolveClass("android/content/Context")).newObject(null);
        }
        if ("android/app/ActivityThread->currentActivityThread()Landroid/app/ActivityThread;".equals(signature)) {
            return vm.resolveClass("android/app/ActivityThread").newObject(null);
        }
        if ("android/os/SystemProperties->get(Ljava/lang/String;)Ljava/lang/String;".equals(signature)) {
            String key = readStringArg(args, 0);
            return new StringObject(vm, systemProperty(key, ""));
        }
        if ("android/os/SystemProperties->get(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;".equals(signature)) {
            String key = readStringArg(args, 0);
            String fallback = readStringArg(args, 1);
            return new StringObject(vm, systemProperty(key, fallback));
        }
        if ("android/provider/Settings$Secure->getString(Landroid/content/ContentResolver;Ljava/lang/String;)Ljava/lang/String;".equals(signature)) {
            String key = readStringArg(args, 1);
            if ("android_id".equals(key)) return new StringObject(vm, "9774d56d682e549c");
            return new StringObject(vm, "");
        }
        return super.callStaticObjectMethod(vm, owner, signature, args);
    }

    @Override
    public DvmObject<?> callStaticObjectMethodV(BaseVM vm, DvmClass owner, String signature, com.github.unidbg.linux.android.dvm.VaList vaList) {
        if ("com/github/catvod/spider/Init->context()Landroid/app/Application;".equals(signature)
                || "android/app/ActivityThread->currentApplication()Landroid/app/Application;".equals(signature)) {
            return vm.resolveClass("android/app/Application", vm.resolveClass("android/content/Context")).newObject(null);
        }
        if ("android/app/ActivityThread->currentActivityThread()Landroid/app/ActivityThread;".equals(signature)) {
            return vm.resolveClass("android/app/ActivityThread").newObject(null);
        }
        if ("android/os/SystemProperties->get(Ljava/lang/String;)Ljava/lang/String;".equals(signature)) {
            DvmObject<?> k = vaList.getObjectArg(0);
            return new StringObject(vm, systemProperty(k == null ? "" : String.valueOf(k.getValue()), ""));
        }
        if ("android/os/SystemProperties->get(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;".equals(signature)) {
            DvmObject<?> k = vaList.getObjectArg(0);
            DvmObject<?> d = vaList.getObjectArg(1);
            return new StringObject(vm, systemProperty(
                    k == null ? "" : String.valueOf(k.getValue()),
                    d == null ? "" : String.valueOf(d.getValue())));
        }
        return super.callStaticObjectMethodV(vm, owner, signature, vaList);
    }

    @Override
    public DvmObject<?> callObjectMethod(BaseVM vm, DvmObject<?> receiver, String signature, VarArg args) {
        DvmObject<?> handled = handleCommonObjectMethod(vm, receiver, signature);
        if (handled != null) return handled;
        return super.callObjectMethod(vm, receiver, signature, args);
    }

    @Override
    public DvmObject<?> callObjectMethodV(BaseVM vm, DvmObject<?> receiver, String signature, com.github.unidbg.linux.android.dvm.VaList vaList) {
        DvmObject<?> handled = handleCommonObjectMethod(vm, receiver, signature);
        if (handled != null) return handled;
        return super.callObjectMethodV(vm, receiver, signature, vaList);
    }

    private DvmObject<?> handleCommonObjectMethod(BaseVM vm, DvmObject<?> receiver, String signature) {
        if (strictWuyi ? "android/app/Application->getFilesDir()Ljava/io/File;".equals(signature)
                : signature.endsWith("->getFilesDir()Ljava/io/File;")) {
            return vm.resolveClass("java/io/File").newObject(filesDir);
        }
        if (!strictWuyi && signature.endsWith("->getCacheDir()Ljava/io/File;")) {
            return vm.resolveClass("java/io/File").newObject(cacheDir);
        }
        if (!strictWuyi && signature.endsWith("->getExternalFilesDir(Ljava/lang/String;)Ljava/io/File;")) {
            return vm.resolveClass("java/io/File").newObject(filesDir);
        }
        if ("java/io/File->getAbsolutePath()Ljava/lang/String;".equals(signature)
                || "java/io/File->getPath()Ljava/lang/String;".equals(signature)) {
            return new StringObject(vm, String.valueOf(receiver.getValue()));
        }
        if (!strictWuyi && signature.endsWith("->getPackageName()Ljava/lang/String;")) {
            return new StringObject(vm, packageName);
        }
        if (!strictWuyi && signature.endsWith("->getPackageCodePath()Ljava/lang/String;")) {
            return new StringObject(vm, "/data/app/" + packageName + "/base.apk");
        }
        if (!strictWuyi && signature.endsWith("->getApplication()Landroid/app/Application;")) {
            return vm.resolveClass("android/app/Application", vm.resolveClass("android/content/Context")).newObject(null);
        }
        if (!strictWuyi && signature.endsWith("->getApplicationContext()Landroid/content/Context;")) {
            return vm.resolveClass("android/app/Application", vm.resolveClass("android/content/Context")).newObject(null);
        }
        if (!strictWuyi && signature.endsWith("->getContentResolver()Landroid/content/ContentResolver;")) {
            return vm.resolveClass("android/content/ContentResolver").newObject(null);
        }
        if (!strictWuyi && signature.endsWith("->getPackageManager()Landroid/content/pm/PackageManager;")) {
            return vm.resolveClass("android/content/pm/PackageManager").newObject(null);
        }
        if (!strictWuyi && signature.endsWith("->getApplicationInfo()Landroid/content/pm/ApplicationInfo;")) {
            return vm.resolveClass("android/content/pm/ApplicationInfo").newObject(packageName);
        }
        return null;
    }

    @Override
    public DvmObject<?> getStaticObjectField(BaseVM vm, DvmClass owner, String signature) {
        return switch (signature) {
            case "android/os/Build->MODEL:Ljava/lang/String;" -> new StringObject(vm, "Pixel 7");
            case "android/os/Build->BRAND:Ljava/lang/String;" -> new StringObject(vm, "google");
            case "android/os/Build->MANUFACTURER:Ljava/lang/String;" -> new StringObject(vm, "Google");
            case "android/os/Build->DEVICE:Ljava/lang/String;" -> new StringObject(vm, "panther");
            case "android/os/Build->PRODUCT:Ljava/lang/String;" -> new StringObject(vm, "panther");
            case "android/os/Build->CPU_ABI:Ljava/lang/String;" -> new StringObject(vm, "arm64-v8a");
            case "android/os/Build->SUPPORTED_ABIS:[Ljava/lang/String;" ->
                    new ArrayObject(new StringObject(vm, "arm64-v8a"));
            case "android/os/Build$VERSION->RELEASE:Ljava/lang/String;" -> new StringObject(vm, "13");
            default -> super.getStaticObjectField(vm, owner, signature);
        };
    }

    @Override
    public int getStaticIntField(BaseVM vm, DvmClass owner, String signature) {
        if ("android/os/Build$VERSION->SDK_INT:I".equals(signature)) {
            return 33;
        }
        return super.getStaticIntField(vm, owner, signature);
    }

    @Override
    public DvmObject<?> getObjectField(BaseVM vm, DvmObject<?> dvmObject, String signature) {
        if ("android/content/pm/ApplicationInfo->sourceDir:Ljava/lang/String;".equals(signature)
                || "android/content/pm/ApplicationInfo->publicSourceDir:Ljava/lang/String;".equals(signature)) {
            return new StringObject(vm, "/data/app/" + packageName + "/base.apk");
        }
        if ("android/content/pm/ApplicationInfo->dataDir:Ljava/lang/String;".equals(signature)) {
            return new StringObject(vm, "/data/user/0/" + packageName);
        }
        if ("android/content/pm/PackageInfo->versionName:Ljava/lang/String;".equals(signature)) {
            return new StringObject(vm, "3.0.0");
        }
        return super.getObjectField(vm, dvmObject, signature);
    }

    @Override
    public int getIntField(BaseVM vm, DvmObject<?> dvmObject, String signature) {
        if ("android/content/pm/PackageInfo->versionCode:I".equals(signature)) {
            return 300;
        }
        return super.getIntField(vm, dvmObject, signature);
    }

    private static String readStringArg(VarArg args, int index) {
        DvmObject<?> obj = args.getObjectArg(index);
        return obj == null || obj.getValue() == null ? "" : String.valueOf(obj.getValue());
    }

    private static String systemProperty(String key, String fallback) {
        if (key == null) return fallback == null ? "" : fallback;
        return switch (key) {
            case "ro.product.model" -> "Pixel 7";
            case "ro.product.brand" -> "google";
            case "ro.product.manufacturer" -> "Google";
            case "ro.product.cpu.abi" -> "arm64-v8a";
            case "ro.build.version.release" -> "13";
            case "ro.build.version.sdk" -> "33";
            default -> fallback == null ? "" : fallback;
        };
    }
}
