package com.fongmi.companion.hardshell;

import com.github.unidbg.AndroidEmulator;
import com.github.unidbg.linux.android.AndroidEmulatorBuilder;
import com.github.unidbg.linux.android.AndroidResolver;
import com.github.unidbg.linux.android.dvm.DvmClass;
import com.github.unidbg.linux.android.dvm.DvmObject;
import com.github.unidbg.linux.android.dvm.StringObject;
import com.github.unidbg.linux.android.dvm.VM;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.zip.ZipFile;
import static java.nio.charset.StandardCharsets.UTF_8;

/** No general-purpose RPC. Return only a version on success, never decrypted configuration. */
public final class NativeProbe {
    public static void main(String[] args) {
        int stage = 10;
        try {
            NativeProbeSandbox.requireContainer();
            NativeContract contract = NativeContract.valueOf(args[2]);
            Path app = Path.of(System.getProperty("user.home"));
            var file = app.resolve("candidate.jar").toFile();
            stage = 11;
            if (!FishNativeService.sha256(file).equals(args[0])) throw new IOException();
            byte[] so;
            try (var zip = new ZipFile(file); var input = zip.getInputStream(zip.getEntry(contract.library))) {
                so = input.readNBytes((2 << 20) + 1);
            }
            if (!FishNativeService.hash(so, "SHA-256").equals(args[1])) throw new IOException();
            stage = 12;
            try (AndroidEmulator emulator = AndroidEmulatorBuilder.for64Bit().setProcessName(FishNativeMain.PACKAGE)
                    .setRootDir(Files.createDirectory(Path.of("root")).toFile()).build()) {
                emulator.getMemory().setLibraryResolver(new AndroidResolver(23));
                VM vm = emulator.createDalvikVM(file);
                vm.setJni(new FishNativeMain.FishJni(false));
                stage = 13;
                vm.loadLibrary(Path.of(contract.library).getFileName().toString(), so, true).callJNI_OnLoad(emulator);
                DvmClass target = vm.resolveClass(contract.bridge.getName().replace('.', '/'));
                target.callStaticJniMethod(emulator, contract.register);
                int version = target.callStaticJniMethodInt(emulator, contract.version);
                stage = 14;
                String test = "{\"url\":\"https://example.invalid/测试\"}";
                String encoded = new String(call(emulator, vm, target, contract.encode, test), UTF_8);
                if (!FishNativeService.encrypted(encoded) || !test.equals(FishNativeService.decodeExt(
                        call(emulator, vm, target, contract.decode, encoded)))) throw new IOException();
                Files.writeString(Path.of("version"), Integer.toString(version));
            }
        } catch (Throwable error) { System.exit(stage); }
    }

    private static byte[] call(AndroidEmulator emulator, VM vm, DvmClass target, String method, String text) throws IOException {
        DvmObject<?> result = target.callStaticJniMethodObject(emulator, method, new StringObject(vm, text));
        if (result == null || !(result.getValue() instanceof byte[] bytes)) throw new IOException();
        return bytes;
    }
}
