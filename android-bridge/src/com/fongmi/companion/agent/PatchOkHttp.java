package com.fongmi.companion.agent;

import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;

/**
 * Build-time hooks for the bundled OkHttp: call tracking/logging on builder
 * creation, and routing at RealCall creation (including clones and WebSockets).
 * The latter must precede connection selection, including pooled connections.
 * The bundled jlink runtime does not provide java.instrument.
 *
 * <p>用法：{@code java -cp <classes+libs> com.fongmi.companion.agent.PatchOkHttp <Builder.class>}
 */
public final class PatchOkHttp {

    private PatchOkHttp() {
    }

    public static void main(String[] args) throws Exception {
        if (args.length < 1) {
            System.err.println("usage: PatchOkHttp <path/to/okhttp3/OkHttpClient$Builder.class>");
            System.exit(2);
            return;
        }
        Path file = Paths.get(args[0]);
        if (!Files.isRegularFile(file)) {
            System.err.println("[PatchOkHttp] not found: " + file);
            System.exit(3);
            return;
        }
        byte[] original = Files.readAllBytes(file);
        ClassReader reader = new ClassReader(original);
        ClassWriter writer = new ClassWriter(reader, ClassWriter.COMPUTE_MAXS);
        final boolean[] patched = {false};
        reader.accept(new ClassVisitor(Opcodes.ASM9, writer) {
            @Override
            public MethodVisitor visitMethod(int access, String name, String descriptor,
                    String signature, String[] exceptions) {
                MethodVisitor mv = super.visitMethod(access, name, descriptor, signature, exceptions);
                if (!"build".equals(name) || !"()Lokhttp3/OkHttpClient;".equals(descriptor)) {
                    return mv;
                }
                patched[0] = true;
                return new MethodVisitor(Opcodes.ASM9, mv) {
                    @Override
                    public void visitCode() {
                        super.visitCode();
                        mv.visitVarInsn(Opcodes.ALOAD, 0);
                        mv.visitMethodInsn(Opcodes.INVOKESTATIC,
                                "com/fongmi/companion/agent/HttpLogHook", "install",
                                "(Lokhttp3/OkHttpClient$Builder;)V", false);
                    }
                };
            }
        }, 0);
        if (!patched[0]) {
            System.err.println("[PatchOkHttp] build() not found in " + file);
            System.exit(4);
            return;
        }
        Files.write(file, writer.toByteArray());
        patchCallRouting(file.resolveSibling("RealCall.class"));
        System.out.println("[PatchOkHttp] patched " + file);
    }

    private static void patchCallRouting(Path file) throws Exception {
        ClassReader reader = new ClassReader(Files.readAllBytes(file));
        ClassWriter writer = new ClassWriter(reader, ClassWriter.COMPUTE_MAXS);
        boolean[] patched = {false};
        reader.accept(new ClassVisitor(Opcodes.ASM9, writer) {
            @Override
            public MethodVisitor visitMethod(int access, String name, String descriptor,
                    String signature, String[] exceptions) {
                MethodVisitor mv = super.visitMethod(access, name, descriptor, signature, exceptions);
                if (!"newRealCall".equals(name) ||
                        !"(Lokhttp3/OkHttpClient;Lokhttp3/Request;Z)Lokhttp3/RealCall;".equals(descriptor)) return mv;
                patched[0] = true;
                return new MethodVisitor(Opcodes.ASM9, mv) {
                    @Override public void visitCode() {
                        super.visitCode();
                        mv.visitVarInsn(Opcodes.ALOAD, 0);
                        mv.visitMethodInsn(Opcodes.INVOKESTATIC,
                                "com/fongmi/companion/FallbackProxySelector", "clientForRequest",
                                "(Lokhttp3/OkHttpClient;)Lokhttp3/OkHttpClient;", false);
                        mv.visitVarInsn(Opcodes.ASTORE, 0);
                    }
                };
            }
        }, 0);
        if (!patched[0]) throw new IllegalStateException("OkHttp RealCall factory not found");
        Files.write(file, writer.toByteArray());
        System.out.println("[PatchOkHttp] patched routing " + file);
    }
}
