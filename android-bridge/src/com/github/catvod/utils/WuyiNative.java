package com.github.catvod.utils;

import com.fongmi.companion.hardshell.WuyiNativeService;
import java.io.File;

/** 转发已验证 Wuyi 载荷的原生方法；返回值来自子进程内的原生库。 */
public final class WuyiNative {
    private static final String SIGN_ARGS = "(" + "Ljava/lang/String;".repeat(12) + ")Ljava/lang/String;";

    private WuyiNative() {}

    public static int _guardConfig(String value) { return (Integer) call("_guardConfig(Ljava/lang/String;)I", value); }
    public static boolean _guardReady() { return (Boolean) call("_guardReady()Z"); }
    public static String _honHonKeyId() { return (String) call("_honHonKeyId()Ljava/lang/String;"); }
    public static boolean _honHonReady() { return (Boolean) call("_honHonReady()Z"); }
    public static String _honHonRoute() { return (String) call("_honHonRoute()Ljava/lang/String;"); }
    public static byte[] _honHonServerPublicKey() { return (byte[]) call("_honHonServerPublicKey()[B"); }
    public static byte[] _honHonSign(byte[] value) { return (byte[]) call("_honHonSign([B)[B", value); }
    public static int _kChk(String value) { return (Integer) call("_kChk(Ljava/lang/String;)I", value); }
    public static String _pan123ShareGetApi(String a0, String a1, String a2, String a3, int a4, int a5) { return (String) call("_pan123ShareGetApi(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;II)Ljava/lang/String;", a0, a1, a2, a3, a4, a5); }
    public static String _pan123UnlimitedUrl(String value) { return (String) call("_pan123UnlimitedUrl(Ljava/lang/String;)Ljava/lang/String;", value); }
    public static byte[] _secAesCbcDec(String a0, String a1, byte[] a2) { return (byte[]) call("_secAesCbcDec(Ljava/lang/String;Ljava/lang/String;[B)[B", a0, a1, a2); }
    public static byte[] _secAesCbcEnc(String a0, String a1, byte[] a2) { return (byte[]) call("_secAesCbcEnc(Ljava/lang/String;Ljava/lang/String;[B)[B", a0, a1, a2); }
    public static byte[] _secAesCbcEncJsonAccess(String a0, String a1, String a2, String a3, byte[] a4) { return (byte[]) call("_secAesCbcEncJsonAccess(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;[B)[B", a0, a1, a2, a3, a4); }
    public static String _secBubuSign(String a0, String a1, String a2, String a3, String a4, String a5,
                                      String a6, String a7, String a8, String a9, String a10, String a11) {
        return (String) call("_secBubuSign" + SIGN_ARGS, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11);
    }
    public static String _secText(String value) { return (String) call("_secText(Ljava/lang/String;)Ljava/lang/String;", value); }
    public static String _secYunDuoSign(String a0, String a1, String a2, String a3, String a4, String a5,
                                       String a6, String a7, String a8, String a9, String a10, String a11) {
        return (String) call("_secYunDuoSign" + SIGN_ARGS, a0, a1, a2, a3, a4, a5, a6, a7, a8, a9, a10, a11);
    }
    public static String _sv(int index) { return (String) call("_sv(I)Ljava/lang/String;", index); }
    public static byte[] aesDec(byte[] a0, byte[] a1, byte[] a2) { return (byte[]) call("aesDec([B[B[B)[B", a0, a1, a2); }
    public static byte[] aesEnc(byte[] a0, byte[] a1, byte[] a2) { return (byte[]) call("aesEnc([B[B[B)[B", a0, a1, a2); }
    public static byte[] cKey(String a0, String a1) { return (byte[]) call("cKey(Ljava/lang/String;Ljava/lang/String;)[B", a0, a1); }
    public static String[] cfgUrls() { return (String[]) call("cfgUrls()[Ljava/lang/String;"); }
    public static void checkAlive() { call("checkAlive()V"); }
    public static String defCfg() { return (String) call("defCfg()Ljava/lang/String;"); }
    public static byte[] extDe(String value) { return (byte[]) call("extDe(Ljava/lang/String;)[B", value); }
    public static byte[] extEn(String value) { return (byte[]) call("extEn(Ljava/lang/String;)[B", value); }
    public static byte[] goStartProof(byte[] a0, long a1, int a2, byte[] a3) { return (byte[]) call("goStartProof([BJI[B)[B", a0, a1, a2, a3); }
    public static long guardLease(int a0, String a1) { return (Long) call("guardLease(ILjava/lang/String;)J", a0, a1); }
    public static boolean guardUse(int a0, long a1, String a2) { return (Boolean) call("guardUse(IJLjava/lang/String;)Z", a0, a1, a2); }
    public static void load(String path) { WuyiNativeService.load(path, false); }
    public static void loadAndRegister(String path) { WuyiNativeService.load(path, true); }
    public static void nExit() { call("nExit()V"); }
    public static boolean nKilled() { return (Boolean) call("nKilled()Z"); }
    public static String popupAck(long value) { return (String) call("popupAck(J)Ljava/lang/String;", value); }
    public static long popupArm(String a0, String a1) { return (Long) call("popupArm(Ljava/lang/String;Ljava/lang/String;)J", a0, a1); }
    public static void popupCheck() { call("popupCheck()V"); }
    public static boolean popupRequire(String a0, String a1, String a2) { return (Boolean) call("popupRequire(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Z", a0, a1, a2); }
    public static void popupShown(long value) { call("popupShown(J)V", value); }
    public static void popupViolation(long value) { call("popupViolation(J)V", value); }
    public static String rPub() { return (String) call("rPub()Ljava/lang/String;"); }
    private static void register() { call("register()V"); }
    public static void requireReadOnly(File file) { WuyiNativeService.requireReadOnly(file); }
    public static int spVer() { return (Integer) call("spVer()I"); }
    public static String ssKey() { return (String) call("ssKey()Ljava/lang/String;"); }
    public static int svN() { return (Integer) call("svN()I"); }
    public static byte[] urlDe(String value) { return (byte[]) call("urlDe(Ljava/lang/String;)[B", value); }
    public static byte[] urlEn(String value) { return (byte[]) call("urlEn(Ljava/lang/String;)[B", value); }

    private static Object call(String signature, Object... args) { return WuyiNativeService.nativeCall(signature, args); }
}
