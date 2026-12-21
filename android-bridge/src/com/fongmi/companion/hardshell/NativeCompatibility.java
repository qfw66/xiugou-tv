package com.fongmi.companion.hardshell;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;

/** 原生库兼容校验：校验 ARM64 ELF 格式与清单完整性，不再按白名单或外部签名阻断用户源。 */
public final class NativeCompatibility {
    private NativeCompatibility() {}

    /** Only a recognized native contract needs a format/integrity check. Never initialize a plugin here. */
    public static void preflight(File jar) throws IOException {
        NativeContract contract;
        try (var zip = new java.util.zip.ZipFile(jar)) {
            contract = NativeContract.detect(zip);
        }
        if (contract == NativeContract.CONFIG_V1) {
            FishNativeService.verifiedLibrary(jar, FishNativeService.sha256(jar), true);
        }
        WuyiNativeService.verifyWindowsPayload(jar);
    }

    public static boolean isArm64Elf(byte[] bytes) {
        return bytes != null && bytes.length >= 64
                && bytes[0] == 127 && bytes[1] == 'E' && bytes[2] == 'L' && bytes[3] == 'F'
                && bytes[4] == 2 && bytes[5] == 1
                && bytes[16] == 3 && bytes[17] == 0
                && (bytes[18] & 255) == 183 && bytes[19] == 0;
    }

    static boolean isDenied(String id, String so, boolean prepare) {
        Path dist = NativeProvisioner.distDir().toPath();
        if (!Files.exists(dist.resolve("compatibility.pub"))) return false;
        Path dir = Path.of(System.getProperty("user.home"), ".xiugou_tv_companion", "compatibility");
        try {
            BridgePolicy rules = BridgePolicy.load(dist, dir, prepare);
            return rules.denied().contains(id) || rules.denied().contains(so);
        } catch (IOException | RuntimeException | LinkageError ignored) {
            return false;
        }
    }

    static boolean approved(File jar, String id, String so, NativeContract contract, boolean prepare) {
        if (contract == null || id == null || so == null) return false;
        return !isDenied(id, so, prepare);
    }
}
