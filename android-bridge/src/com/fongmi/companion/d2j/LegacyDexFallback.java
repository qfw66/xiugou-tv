package com.fongmi.companion.d2j;

import com.googlecode.d2j.dex.Dex2jar;
import com.googlecode.d2j.node.DexMethodNode;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.Set;

/** 旧版转换边界。替换方法体只能针对完整核对过的输入，绝不能用同名方法或转换异常触发。 */
final class LegacyDexFallback {
    private static final int LENGTH = 4_685_924;
    private static final String SHA256 = "b4f00902633c442d6d7b52777b6698c04f9a452c6e23fb513f95104503930f73";
    private static final Set<String> UNSUPPORTED = Set.of(
            "Lcom/github/catvod/parser/merge/C0/c1;->n()Lcom/github/catvod/parser/merge/C0/Y0;",
            "Lcom/github/catvod/parser/merge/C0/w1;-><clinit>()V",
            "Lcom/github/catvod/parser/merge/T/g;->p(Lcom/github/catvod/parser/merge/L0/i;)Lcom/github/catvod/parser/merge/L0/o;");

    final Dex2jar source;
    private final boolean verified;
    private final Set<String> emitted = new HashSet<>();

    private LegacyDexFallback(Dex2jar source, boolean verified) {
        this.source = source;
        this.verified = verified;
    }

    static LegacyDexFallback open(File file) throws IOException {
        if (file.length() == LENGTH) {
            try (var input = Files.newInputStream(file.toPath())) {
                byte[] bytes = input.readNBytes(LENGTH + 1);
                if (bytes.length == LENGTH && SHA256.equals(HexFormat.of().formatHex(
                        MessageDigest.getInstance("SHA-256").digest(bytes)))) {
                    // 只转换刚刚核对的字节，不能重新打开路径。
                    return new LegacyDexFallback(Dex2jar.from(bytes), true);
                }
            } catch (NoSuchAlgorithmException e) {
                throw new IOException("SHA-256 unavailable", e);
            }
        }
        return new LegacyDexFallback(Dex2jar.from(file), false);
    }

    boolean emitUnsupported(DexMethodNode method, MethodVisitor visitor) {
        if (!verified) return false;
        var id = method.method;
        String signature = id.getOwner() + "->" + id.getName() + id.getDesc();
        if (!UNSUPPORTED.contains(signature)) return false;
        // 旧调用方也核对此错误标记。保留明确失败，避免更改构造器访问或猜测控制流。
        String error = "d2j: unsupported PG method " + signature;
        visitor.visitCode();
        visitor.visitTypeInsn(Opcodes.NEW, "java/lang/UnsupportedOperationException");
        visitor.visitInsn(Opcodes.DUP);
        visitor.visitLdcInsn(error);
        visitor.visitMethodInsn(Opcodes.INVOKESPECIAL, "java/lang/UnsupportedOperationException",
                "<init>", "(Ljava/lang/String;)V", false);
        visitor.visitInsn(Opcodes.ATHROW);
        visitor.visitMaxs(2, 0);
        if (emitted.add(signature)) System.err.println("[PreciseDex2jar] " + error);
        return true;
    }

    void verify(Set<String> failed) throws IOException {
        if (verified && (!emitted.equals(UNSUPPORTED) || !failed.isEmpty())) {
            throw new IOException("Incomplete PG DEX conversion");
        }
    }
}
