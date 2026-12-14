package com.fongmi.companion.hardshell;

import com.sun.jna.platform.win32.Crypt32Util;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Trust and runtime compatibility are independent. A successful probe never authorizes a new binary. */
public final class NativeCompatibility {
    private NativeCompatibility() {}

    /** Only a recognized native contract needs a trust policy. Never initialize a plugin here. */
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

    private static final String LEGACY_LIBRARY = "c5eb72e0cd59c1e61c40bee6ba8b323b57784b9b533dc4861bef00f86d9cbd20";
    private static final Map<String,String> VERIFIED = Map.of(
            "efb1ac16b48230b0fa6174764765e65158130433e4fe6f6a71e2131ac1365207", "0663cedc07d46457e1e09741548083b5245aeb4429e594cc122a0a8b46e43e91",
            "b23bfe8d134289315b6e70b380bf2a91d8f75d1ca4ff1b8a9e3b5814155b97e9", "2e255ead92db16eecc524fe1807a65296a12d63917d7fe2475ae65cdd83f9a5f",
            "2cb26987b1f3c0d831371b318af1ce3caead0a49a086b71c98abf67b289c6a78", "7d86d801ea87e26cb9ffc71aefd78415c4589d3efd961f5f0a4f431791c16a87");
    private static final String PROBE_VERSION = "win64-v1";
    private static final Object[] LOCKS = java.util.stream.IntStream.range(0, 32).mapToObj(i -> new Object()).toArray();

    static boolean approved(File jar, String id, String so, NativeContract contract, boolean prepare) {
        boolean builtin = contract == NativeContract.CONFIG_V1 && (LEGACY_LIBRARY.equals(so) || so.equals(VERIFIED.get(id)));
        Path dist = NativeProvisioner.distDir().toPath();
        if (!Files.exists(dist.resolve("compatibility.pub"))) return builtin;
        Path dir = Path.of(System.getProperty("user.home"), ".xiugou_tv_companion", "compatibility");
        try {
            BridgePolicy rules = BridgePolicy.load(dist, dir, prepare);
            if (rules.denied().contains(id) || rules.denied().contains(so)) return false;
            if (builtin) return true;
            synchronized (LOCKS[Math.floorMod(id.hashCode(), LOCKS.length)]) {
                if (!so.equals(NativeArchive.inspect(jar, contract)) || !rules.permits(jar, contract, id, so)) return false;
                String receipt = String.join(" ", PROBE_VERSION, contract.name(), Runtime.version().toString(),
                        FishNativeService.sha256(NativeProvisioner.selfClasspath()),
                        Long.toString(rules.revision()), id, so);
                Path cached = dir.resolve(id + ".probe");
                if (Files.isRegularFile(cached)) {
                    try {
                        byte[] bytes = Crypt32Util.cryptUnprotectData(BridgePolicy.read(cached, 4096), 1);
                        if (receipt.equals(new String(bytes, UTF_8))) return true;
                    } catch (RuntimeException | IOException damaged) {
                        System.err.println("[NativeProbe] 检测记录已失效");
                    }
                }
                if (!prepare || Thread.currentThread().isInterrupted()) return false;
                int version = NativeProbeSandbox.probe(jar, id, so, contract);
                if (version <= 0 || !id.equals(FishNativeService.sha256(jar)) || Thread.currentThread().isInterrupted()) return false;
                BridgePolicy.publish(cached, Crypt32Util.cryptProtectData(receipt.getBytes(UTF_8), 1));
                return true;
            }
        } catch (IOException | RuntimeException | LinkageError rejected) {
            System.err.println("[NativeProbe] 兼容验证未通过: " + rejected.getClass().getSimpleName());
            return false;
        }
    }
}
