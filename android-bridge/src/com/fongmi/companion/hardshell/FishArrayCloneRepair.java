package com.fongmi.companion.hardshell;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;
import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.tree.*;

import static com.fongmi.companion.hardshell.ArrayCloneDispatch.*;
import static com.fongmi.companion.hardshell.LegacyPayloadRepairs.Revision.*;

/** 两版已核对的自定义反射分派。类名与操作数只用于限定旧版改写范围。 */
final class FishArrayCloneRepair {
    private static final String OWNER = "np/protect/\u06df\u06e4\u06e3\u06df\u06e2";
    private static final String CURRENT_CONFIG = "com/github/catvod/spider/merge/A/z0";
    private static final String CURRENT_DISPATCH = "moyu/fucking/\u06e7\u06df\u06e3\u06e2";
    private static final String CURRENT_LOOKUP = "moyu/fucking/\u06e8\u06df\u06e1\u06e4";
    private static final String CURRENT_LOOKUP_NAME = "\u06e4\u06e7\u06e8\u06e1";

    private FishArrayCloneRepair() {}

    static boolean repair(File converted, LegacyPayloadRepairs verified) {
        if (verified.revision != CLONE_TABLE && verified.revision != CLONE_CALL) return false;
        boolean table = verified.revision == CLONE_TABLE;
        String target = (table ? OWNER : CURRENT_CONFIG) + ".class";
        Path pending = converted.toPath().resolveSibling(converted.getName() + ".fish-clone.tmp");
        boolean patched = false;
        try {
            try (ZipFile source = new ZipFile(converted);
                 ZipOutputStream output = new ZipOutputStream(Files.newOutputStream(pending))) {
                var entries = source.entries();
                while (entries.hasMoreElements()) {
                    ZipEntry entry = entries.nextElement();
                    byte[] bytes;
                    try (var input = source.getInputStream(entry)) { bytes = input.readAllBytes(); }
                    if (entry.getName().equals(target)) {
                        if (patched) throw invalidBranch();
                        bytes = table ? patch(bytes) : patchCurrent(bytes, source);
                        patched = true;
                    }
                    output.putNextEntry(new ZipEntry(entry.getName()));
                    output.write(bytes);
                    output.closeEntry();
                }
            }
            if (!patched) throw new IllegalStateException("Fish 已验证载荷缺少数组克隆目标类");
            Files.move(pending, converted.toPath(), StandardCopyOption.REPLACE_EXISTING);
            System.out.println("[Legacy/repair] 已核对数组克隆分派并恢复 JVM clone");
            return true;
        } catch (IOException failure) {
            throw new IllegalStateException("Fish 数组克隆兼容修补失败", failure);
        } finally {
            try { Files.deleteIfExists(pending); } catch (IOException ignored) {}
        }
    }

    private static byte[] patchCurrent(byte[] bytes, ZipFile source) throws IOException {
        ClassNode type = new ClassNode();
        new ClassReader(bytes).accept(type, 0);
        if (!CURRENT_CONFIG.equals(type.name)) throw invalidBranch();
        MethodNode init = uniqueStatic(type, "<clinit>", "()V");
        FieldInsnNode active = null;
        for (AbstractInsnNode instruction : init.instructions) {
            if (instruction instanceof FieldInsnNode store && store.getOpcode() == Opcodes.PUTSTATIC
                    && type.name.equals(store.owner) && "b0".equals(store.name) && "[I".equals(store.desc)) {
                if (active != null) throw invalidBranch();
                active = store;
            }
        }
        var site = requireCall(active);
        MethodInsnNode call = site.call();
        if (!"a0".equals(site.original().name) || site.operation() != 6017
                || !CURRENT_DISPATCH.equals(call.owner) || !"n".equals(call.name)) throw invalidBranch();

        // 调用点的 int[] 强转并不能证明操作是克隆。继续核对实际被调用方法的分派分支。
        String entry = call.owner + ".class";
        if (source.stream().filter(e -> e.getName().equals(entry)).count() != 1) throw invalidBranch();
        ClassNode target = new ClassNode();
        try (var input = source.getInputStream(source.getEntry(entry))) { new ClassReader(input).accept(target, 0); }
        if (!call.owner.equals(target.name)) throw invalidBranch();
        var dispatch = new ArrayCloneDispatch(uniqueStatic(target, call.name, call.desc));
        var branch = dispatch.requireClone(site.operation(), active.desc);
        if (dispatch.mask != 13888 || !CURRENT_LOOKUP.equals(branch.owner())
                || !CURRENT_LOOKUP_NAME.equals(branch.name())) throw invalidBranch();

        // 保留调用点的入栈顺序和控制流，仅把反射克隆替换为相同接收者的 JVM 数组克隆。
        InsnList clone = new InsnList();
        clone.add(new InsnNode(Opcodes.POP));
        clone.add(new InsnNode(Opcodes.SWAP));
        clone.add(new InsnNode(Opcodes.POP));
        clone.add(new TypeInsnNode(Opcodes.CHECKCAST, "[I"));
        clone.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "[I", "clone", "()Ljava/lang/Object;", false));
        init.instructions.insertBefore(call, clone);
        init.instructions.remove(call);
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        type.accept(writer);
        return writer.toByteArray();
    }

    private static byte[] patch(byte[] bytes) {
        ClassNode type = new ClassNode();
        new ClassReader(bytes).accept(type, 0);
        MethodNode method = uniqueStatic(type, "n", DESCRIPTOR);
        if (!type.name.equals(OWNER) || method.instructions.size() < 100) throw invalidBranch();
        for (AbstractInsnNode instruction : method.instructions) {
            if (instruction instanceof MethodInsnNode call && call.name.equals("clone")
                    && (call.owner.equals("[B") || call.owner.equals("[I"))) {
                throw new IllegalStateException("Fish 数组克隆兼容修补不能重复应用");
            }
        }
        var dispatch = new ArrayCloneDispatch(method);
        var bytesBranch = dispatch.requireClone(13599, "[B");
        var intsBranch = dispatch.requireClone(3076, "[I");
        if (dispatch.mask != 81041 || !bytesBranch.owner().startsWith("np/protect/")
                || !bytesBranch.equals(intsBranch)) throw invalidBranch();
        // 只分派原表中已核对的两个数组克隆；其余调用保留载荷的处理逻辑。
        InsnList prefix = new InsnList();
        appendArrayClone(prefix, 13599, "[B");
        appendArrayClone(prefix, 3076, "[I");
        method.instructions.insert(prefix);
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        type.accept(writer);
        return writer.toByteArray();
    }

    private static MethodNode uniqueStatic(ClassNode type, String name, String desc) {
        var methods = type.methods.stream().filter(m -> name.equals(m.name) && desc.equals(m.desc)).toList();
        if (methods.size() != 1 || (methods.get(0).access & Opcodes.ACC_STATIC) == 0) throw invalidBranch();
        return methods.get(0);
    }

    private static void appendArrayClone(InsnList prefix, int operation, String arrayType) {
        LabelNode next = new LabelNode();
        prefix.add(new VarInsnNode(Opcodes.ILOAD, 0));
        prefix.add(new IntInsnNode(Opcodes.SIPUSH, operation));
        prefix.add(new JumpInsnNode(Opcodes.IF_ICMPNE, next));
        prefix.add(new VarInsnNode(Opcodes.ALOAD, 1));
        prefix.add(new TypeInsnNode(Opcodes.CHECKCAST, arrayType));
        prefix.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, arrayType, "clone", "()Ljava/lang/Object;", false));
        prefix.add(new InsnNode(Opcodes.ARETURN));
        prefix.add(next);
        prefix.add(new FrameNode(Opcodes.F_SAME, 0, null, 0, null));
    }
}
