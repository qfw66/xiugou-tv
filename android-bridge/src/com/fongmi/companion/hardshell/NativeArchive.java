package com.fongmi.companion.hardshell;

import com.googlecode.d2j.Method;
import com.googlecode.d2j.reader.DexFileReader;
import com.googlecode.d2j.visitors.DexClassVisitor;
import com.googlecode.d2j.visitors.DexFileVisitor;
import com.googlecode.d2j.visitors.DexMethodVisitor;
import java.io.File;
import java.io.IOException;
import java.lang.reflect.Modifier;
import java.util.HashSet;
import java.util.Properties;
import java.util.Set;
import java.util.zip.ZipFile;
import org.objectweb.asm.Type;

/** 只读取 DEX 声明，不定义或初始化候选包里的任何类。 */
final class NativeArchive {
    private NativeArchive() {}

    static String inspect(File file, NativeContract contract) throws IOException {
        try (var zip = new ZipFile(file)) {
            Set<String> names = new HashSet<>();
            long total = 0;
            var entries = zip.entries();
            while (entries.hasMoreElements()) {
                var entry = entries.nextElement();
                String name = entry.getName();
                if (entry.getSize() < 0 || (total += entry.getSize()) > (48 << 20) || names.size() >= 256
                        || !names.add(name) || name.endsWith(".class") || name.contains("..") || name.contains("\\")
                        || name.startsWith("/") || (name.endsWith(".dex") && !name.equals("classes.dex"))) {
                    throw new IOException("不支持的 DEX 归档结构");
                }
            }
            byte[] so = entry(zip, contract.library, 2 << 20);
            if (so.length < 64 || so[0] != 127 || so[1] != 'E' || so[2] != 'L' || so[3] != 'F'
                    || so[4] != 2 || so[5] != 1 || so[16] != 3 || so[17] != 0 || (so[18] & 255) != 183 || so[19] != 0) {
                throw new IOException("需要 ARM64 共享库");
            }
            Properties manifest = new Properties();
            manifest.load(new java.io.ByteArrayInputStream(entry(zip, contract.manifest, 4096)));
            if (!FishNativeService.hash(so, "MD5").equalsIgnoreCase(manifest.getProperty("arm64-v8a"))) {
                throw new IOException("原生库清单不匹配");
            }
            verifyMethods(entry(zip, "classes.dex", 32 << 20), contract);
            return FishNativeService.hash(so, "SHA-256");
        } catch (RuntimeException malformed) { throw new IOException("源包声明无效", malformed); }
    }

    private static byte[] entry(ZipFile zip, String name, int limit) throws IOException {
        var entry = zip.getEntry(name);
        if (entry == null || entry.getSize() > limit) throw new IOException("源包资源缺失或过大");
        try (var input = zip.getInputStream(entry)) {
            byte[] bytes = input.readNBytes(limit + 1);
            if (bytes.length != entry.getSize()) throw new IOException("源包不完整");
            return bytes;
        }
    }

    private static void verifyMethods(byte[] dex, NativeContract contract) throws IOException {
        Set<String> bridge = new HashSet<>(), required = new HashSet<>(contract.required);
        for (var method : contract.bridge.getDeclaredMethods()) {
            if (Modifier.isStatic(method.getModifiers())) bridge.add(method.getName() + Type.getMethodDescriptor(method));
        }
        new DexFileReader(dex).accept(new DexFileVisitor() {
            @Override public DexClassVisitor visit(int flags, String name, String parent, String[] interfaces) {
                if (!Type.getDescriptor(contract.bridge).equals(name)) return null;
                return new DexClassVisitor() {
                    @Override public DexMethodVisitor visitMethod(int access, Method method) {
                        if (Modifier.isNative(access) || Modifier.isPublic(access)) {
                            String signature = method.getName() + method.getDesc();
                            if (!Modifier.isStatic(access) || !bridge.contains(signature)) {
                                throw new IllegalArgumentException("unsupported native bridge method");
                            }
                            if (Modifier.isNative(access)) required.remove(signature);
                        }
                        return null;
                    }
                };
            }
        }, DexFileReader.SKIP_CODE | DexFileReader.SKIP_ANNOTATION | DexFileReader.SKIP_DEBUG);
        if (!required.isEmpty()) throw new IOException("原生接口不完整");
    }
}
