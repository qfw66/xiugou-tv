package com.fongmi.companion.hardshell;

import com.fongmi.companion.fs.NativeCache;
import com.github.unidbg.AndroidEmulator;
import com.github.unidbg.linux.android.AndroidEmulatorBuilder;
import com.github.unidbg.linux.android.AndroidResolver;
import com.github.unidbg.linux.android.dvm.DalvikModule;
import com.github.unidbg.linux.android.dvm.DvmClass;
import com.github.unidbg.linux.android.dvm.DvmObject;
import com.github.unidbg.linux.android.dvm.StringObject;
import com.github.unidbg.linux.android.dvm.VM;
import com.github.unidbg.linux.android.dvm.array.ArrayObject;
import com.github.unidbg.linux.android.dvm.array.ByteArray;
import com.github.unidbg.linux.android.dvm.array.IntArray;

import java.io.BufferedReader;
import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * 通用 ARM64 unidbg 执行子进程：面向任意未知 ARM64 `.so` 载荷的按需加载与 JNI 方法调度。
 * 隔离在独立 JVM 中运行，unidbg 不进入主 Companion 类加载路径。
 */
public final class DynamicNativeMain {
    private static final int MAX_LIBRARY_BYTES = 16 * 1024 * 1024;

    public static void main(String[] args) throws Exception {
        if (args.length != 3) {
            throw new IllegalArgumentException("DynamicNativeMain <payload> <sha256> <rootfs>");
        }
        PrintStream protocol = new PrintStream(new FileOutputStream(FileDescriptor.out), true, "UTF-8");
        System.setOut(System.err);

        File payload = new File(args[0]);
        if (!payload.isFile() || !args[1].equals(FishNativeService.sha256(payload))) {
            throw new IOException("DynamicNative payload changed or missing");
        }
        List<String> bundledEntries = DynamicNativeService.discoverGenericArm64Entries(payload);
        File root = new File(args[2]);
        Files.createDirectories(root.toPath().resolve("data/user/0/" + AndroidJniSupport.DEFAULT_PACKAGE + "/files"));
        Files.createDirectories(root.toPath().resolve("data/user/0/" + AndroidJniSupport.DEFAULT_PACKAGE + "/cache"));

        Set<String> loadedDigests = new HashSet<>();
        try (AndroidEmulator emulator = AndroidEmulatorBuilder.for64Bit()
                .setProcessName(AndroidJniSupport.DEFAULT_PACKAGE)
                .setRootDir(root)
                .build()) {
            emulator.getMemory().setLibraryResolver(new AndroidResolver(23));
            VM vm = emulator.createDalvikVM(payload);
            vm.setJni(new AndroidJniSupport(AndroidJniSupport.DEFAULT_PACKAGE, false));
            vm.setVerbose(false);

            protocol.println(DynamicNativeService.FRAME + "READY");
            BufferedReader input = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
            String line;
            while ((line = input.readLine()) != null) {
                try {
                    if (line.length() > 4 * 1024 * 1024) throw new IllegalArgumentException("request too large");
                    String[] parts = line.split("\t", -1);
                    String op = parts[0];
                    if ("LOAD_FILE".equals(op) && parts.length >= 2) {
                        String path = new String(Base64.getDecoder().decode(parts[1]), StandardCharsets.UTF_8);
                        File so = new File(path);
                        loadSoFile(emulator, vm, so, loadedDigests);
                        protocol.println(DynamicNativeService.FRAME + "OK\tV");
                    } else if ("LOAD_LIB".equals(op) && parts.length >= 2) {
                        String name = new String(Base64.getDecoder().decode(parts[1]), StandardCharsets.UTF_8);
                        loadBundledLibrary(emulator, vm, payload, bundledEntries, name, loadedDigests);
                        protocol.println(DynamicNativeService.FRAME + "OK\tV");
                    } else if ("CALL".equals(op) && parts.length >= 4) {
                        if (loadedDigests.isEmpty() && !bundledEntries.isEmpty()) {
                            for (String entry : bundledEntries) {
                                loadEntry(emulator, vm, payload, entry, loadedDigests);
                            }
                        }
                        String className = parts[1];
                        boolean isStatic = "S".equals(parts[2]);
                        String signature = parts[3];
                        Object[] nativeArgs = decodeArgs(vm, parts, 4);
                        String result = invoke(emulator, vm, className, isStatic, signature, nativeArgs);
                        protocol.println(DynamicNativeService.FRAME + "OK\t" + result);
                    } else {
                        throw new IllegalArgumentException("unknown op: " + op);
                    }
                } catch (Throwable error) {
                    String msg = diagnose(error);
                    System.err.println("[DynamicNative] 执行失败: " + msg);
                    protocol.println(DynamicNativeService.FRAME + "ERR\t"
                            + b64(msg.getBytes(StandardCharsets.UTF_8)));
                }
            }
        }
    }

    private static void loadSoFile(AndroidEmulator emulator, VM vm, File so, Set<String> loadedDigests) throws IOException {
        if (!so.isFile()) throw new IOException("so file missing: " + so.getName());
        String sha = FishNativeService.sha256(so);
        if (!loadedDigests.add(sha)) return;
        DalvikModule module = vm.loadLibrary(so, true);
        module.callJNI_OnLoad(emulator);
    }

    private static void loadBundledLibrary(AndroidEmulator emulator, VM vm, File payload,
                                           List<String> entries, String libName, Set<String> loadedDigests) throws IOException {
        String normalized = libName == null ? "" : libName.trim().toLowerCase(Locale.ROOT);
        String matched = null;
        for (String entry : entries) {
            String base = entry.replace('\\', '/');
            int slash = base.lastIndexOf('/');
            String fileName = (slash >= 0 ? base.substring(slash + 1) : base).toLowerCase(Locale.ROOT);
            if (fileName.equals(normalized)
                    || fileName.equals("lib" + normalized + ".so")
                    || fileName.equals(normalized + ".so")
                    || fileName.equals(normalized + "-v8.so")
                    || fileName.startsWith(normalized + "-")
                    || fileName.startsWith("lib" + normalized + "-")) {
                matched = entry;
                break;
            }
        }
        if (matched == null && !entries.isEmpty()) {
            matched = entries.get(0);
        }
        if (matched == null) {
            throw new IOException("payload has no matching ARM64 .so for: " + libName);
        }
        loadEntry(emulator, vm, payload, matched, loadedDigests);
    }

    private static void loadEntry(AndroidEmulator emulator, VM vm, File payload, String entryName, Set<String> loadedDigests) throws IOException {
        try (ZipFile zip = new ZipFile(payload)) {
            ZipEntry entry = zip.getEntry(entryName);
            if (entry == null) throw new IOException("missing entry: " + entryName);
            byte[] bytes;
            try (InputStream in = zip.getInputStream(entry)) {
                bytes = in.readNBytes(MAX_LIBRARY_BYTES + 1);
            }
            if (bytes.length > MAX_LIBRARY_BYTES || !NativeCompatibility.isArm64Elf(bytes)) {
                throw new IOException("invalid ARM64 ELF: " + entryName);
            }
            String sha = FishNativeService.hash(bytes, "SHA-256");
            if (!loadedDigests.add(sha)) return;
            String base = entryName.replace('\\', '/');
            int slash = base.lastIndexOf('/');
            String fileName = slash >= 0 ? base.substring(slash + 1) : base;
            File materialized = NativeCache.materialize(fileName, new ByteArrayInputStream(bytes));
            DalvikModule module = vm.loadLibrary(materialized, true);
            module.callJNI_OnLoad(emulator);
        }
    }

    private static Object[] decodeArgs(VM vm, String[] parts, int offset) {
        Object[] out = new Object[parts.length - offset];
        for (int i = offset; i < parts.length; i++) {
            String token = parts[i];
            char kind = token.charAt(0);
            String val = token.substring(1);
            out[i - offset] = switch (kind) {
                case 'N' -> null;
                case 'C' -> vm.resolveClass("android/app/Application", vm.resolveClass("android/content/Context")).newObject(null);
                case 'S' -> new StringObject(vm, new String(Base64.getDecoder().decode(val), StandardCharsets.UTF_8));
                case 'B' -> new ByteArray(vm, Base64.getDecoder().decode(val));
                case 'I' -> Integer.parseInt(val);
                case 'J' -> Long.parseLong(val);
                case 'Z' -> Boolean.parseBoolean(val) ? 1 : 0;
                case 'b' -> (int) Byte.parseByte(val);
                case 's' -> (int) Short.parseShort(val);
                case 'c' -> Integer.parseInt(val);
                case 'F' -> Float.intBitsToFloat(Integer.parseInt(val));
                case 'D' -> Double.longBitsToDouble(Long.parseLong(val));
                case 'i' -> {
                    if (val.isEmpty()) yield new IntArray(vm, new int[0]);
                    String[] nums = val.split(",", -1);
                    int[] arr = new int[nums.length];
                    for (int j = 0; j < nums.length; j++) arr[j] = Integer.parseInt(nums[j]);
                    yield new IntArray(vm, arr);
                }
                case 'A' -> {
                    if (val.isEmpty()) yield new ArrayObject();
                    String[] items = val.split(",", -1);
                    StringObject[] objs = new StringObject[items.length];
                    for (int j = 0; j < items.length; j++) {
                        objs[j] = "~".equals(items[j]) ? null
                                : new StringObject(vm, new String(Base64.getDecoder().decode(items[j]), StandardCharsets.UTF_8));
                    }
                    yield new ArrayObject(objs);
                }
                default -> throw new IllegalArgumentException("unsupported arg kind: " + kind);
            };
        }
        return out;
    }

    private static String invoke(AndroidEmulator emulator, VM vm, String className, boolean isStatic,
                                 String signature, Object[] nativeArgs) {
        DvmClass target = vm.resolveClass(className);
        DvmObject<?> receiver = isStatic ? null : target.newObject(null);
        String ret = signature.substring(signature.indexOf(')') + 1);
        return switch (ret) {
            case "V" -> {
                if (isStatic) target.callStaticJniMethod(emulator, signature, nativeArgs);
                else receiver.callJniMethod(emulator, signature, nativeArgs);
                yield "V";
            }
            case "I" -> "I" + (isStatic ? target.callStaticJniMethodInt(emulator, signature, nativeArgs)
                    : receiver.callJniMethodInt(emulator, signature, nativeArgs));
            case "B" -> "b" + (byte) (isStatic ? target.callStaticJniMethodInt(emulator, signature, nativeArgs)
                    : receiver.callJniMethodInt(emulator, signature, nativeArgs));
            case "S" -> "s" + (short) (isStatic ? target.callStaticJniMethodInt(emulator, signature, nativeArgs)
                    : receiver.callJniMethodInt(emulator, signature, nativeArgs));
            case "C" -> "c" + (isStatic ? target.callStaticJniMethodInt(emulator, signature, nativeArgs)
                    : receiver.callJniMethodInt(emulator, signature, nativeArgs));
            case "J" -> "J" + (isStatic ? target.callStaticJniMethodLong(emulator, signature, nativeArgs)
                    : receiver.callJniMethodLong(emulator, signature, nativeArgs));
            case "Z" -> "Z" + (isStatic ? target.callStaticJniMethodBoolean(emulator, signature, nativeArgs)
                    : receiver.callJniMethodBoolean(emulator, signature, nativeArgs));
            case "F" -> {
                Number n = isStatic ? target.callStaticJniMethodInt(emulator, signature, nativeArgs)
                        : receiver.callJniMethodInt(emulator, signature, nativeArgs);
                yield "F" + n.intValue();
            }
            case "D" -> {
                long bits = isStatic ? target.callStaticJniMethodLong(emulator, signature, nativeArgs)
                        : receiver.callJniMethodLong(emulator, signature, nativeArgs);
                yield "D" + bits;
            }
            default -> {
                DvmObject<?> object = isStatic ? target.callStaticJniMethodObject(emulator, signature, nativeArgs)
                        : receiver.callJniMethodObject(emulator, signature, nativeArgs);
                Object value = object == null ? null : object.getValue();
                if (value == null) yield "N";
                if (value instanceof byte[] b) yield "B" + b64(b);
                if (value instanceof String s) yield "S" + b64(s.getBytes(StandardCharsets.UTF_8));
                if (value instanceof int[] ia) {
                    StringBuilder sb = new StringBuilder("i");
                    for (int i = 0; i < ia.length; i++) {
                        if (i > 0) sb.append(',');
                        sb.append(ia[i]);
                    }
                    yield sb.toString();
                }
                if (value instanceof DvmObject<?>[] arr) {
                    List<String> items = new ArrayList<>();
                    for (DvmObject<?> item : arr) {
                        items.add(item == null || item.getValue() == null ? "~"
                                : b64(String.valueOf(item.getValue()).getBytes(StandardCharsets.UTF_8)));
                    }
                    yield "A" + String.join(",", items);
                }
                throw new IllegalStateException("unsupported return object: " + value.getClass().getName());
            }
        };
    }

    private static String diagnose(Throwable error) {
        if (error instanceof UnsupportedOperationException && error.getMessage() != null) {
            return "缺少 JNI 回调: " + error.getMessage();
        }
        return error.getClass().getSimpleName() + (error.getMessage() == null ? "" : ": " + error.getMessage());
    }

    private static String b64(byte[] bytes) {
        return Base64.getEncoder().encodeToString(bytes);
    }
}
