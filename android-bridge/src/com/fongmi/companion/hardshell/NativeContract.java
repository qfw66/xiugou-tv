package com.fongmi.companion.hardshell;

import com.github.catvod.utils.FishNative;
import java.util.Set;
import java.util.zip.ZipFile;

/** 已提供的桥接 ABI。外部策略不能指定要加载的类或要调用的方法。 */
enum NativeContract {
    CONFIG_V1(FishNative.class, FishNativeService.LIBRARY, "assets/FishGuard.md5",
            "register()V", "svN()I", "extEn(Ljava/lang/String;)[B", "extDe(Ljava/lang/String;)[B");

    final Class<?> bridge;
    final String library, manifest, register, version, encode, decode;
    final Set<String> required;

    NativeContract(Class<?> bridge, String library, String manifest, String register, String version,
                   String encode, String decode) {
        this.bridge = bridge;
        this.library = library;
        this.manifest = manifest;
        this.register = register;
        this.version = version;
        this.encode = encode;
        this.decode = decode;
        required = Set.of(register, version, encode, decode);
    }

    static NativeContract detect(ZipFile zip) {
        for (var contract : values()) {
            if (zip.getEntry(contract.library) != null || zip.getEntry(contract.manifest) != null) return contract;
        }
        return null;
    }
}
