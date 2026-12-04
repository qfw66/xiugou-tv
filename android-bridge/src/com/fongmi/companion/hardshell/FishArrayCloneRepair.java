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

/** 此载荷通过反射调用数组 clone；标准 JVM 不会在数组的声明方法中暴露它。 */
final class FishArrayCloneRepair {
    private static final String SOURCE_SHA256 = "c2b98f1bcd472bc7ff1de50523afae8732c00323fc45e450ec0329037a8dd557";
    private static final String CURRENT_SOURCE_SHA256 = "b23bfe8d134289315b6e70b380bf2a91d8f75d1ca4ff1b8a9e3b5814155b97e9";
    private static final String OWNER = "np/protect/\u06df\u06e4\u06e3\u06df\u06e2";
    private static final String CURRENT_CONFIG = "com/github/catvod/spider/merge/A/z0";
    private static final String CURRENT_DISPATCH = "moyu/fucking/\u06e7\u06df\u06e3\u06e2";
    private static final String DESC = "(ILjava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;";

    private enum Revision {
        LEGACY(OWNER, "-fish-arrayclone-v3"),
        CURRENT(CURRENT_CONFIG, "-fish-intclone-v1");

        final String entry;
        final String stamp;

        Revision(String owner, String stamp) {
            this.entry = owner + ".class";
            this.stamp = stamp;
        }
    }

    private FishArrayCloneRepair() {}

    static String stamp(File original) {
        Revision revision = match(original);
        return revision == null ? "" : revision.stamp;
    }

    static boolean repair(File converted, File original) {
        Revision revision = match(original);
        if (revision == null) return false;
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
                    if (entry.getName().equals(revision.entry)) {
                        bytes = revision == Revision.LEGACY ? patch(bytes) : patchCurrent(bytes);
                        patched = true;
                    }
                    output.putNextEntry(new ZipEntry(entry.getName()));
                    output.write(bytes);
                    output.closeEntry();
                }
            }
            if (!patched) throw new IllegalStateException("Fish 已验证载荷缺少数组克隆目标类");
            Files.move(pending, converted.toPath(), StandardCopyOption.REPLACE_EXISTING);
            System.out.println(revision == Revision.LEGACY
                    ? "[Fish/repair] 已补齐 byte[] 和 int[] 的数组克隆"
                    : "[Fish/repair] 网盘线路顺序使用独立的 int[] 克隆");
            return true;
        } catch (IOException failure) {
            throw new IllegalStateException("Fish 数组克隆兼容修补失败", failure);
        } finally {
            try { Files.deleteIfExists(pending); } catch (IOException ignored) {}
        }
    }

    private static byte[] patchCurrent(byte[] bytes) {
        ClassNode type = new ClassNode();
        new ClassReader(bytes).accept(type, 0);
        if (!CURRENT_CONFIG.equals(type.name)) throw invalidBranch();
        MethodNode init = type.methods.stream().filter(m -> m.name.equals("<clinit>")
                && m.desc.equals("()V") && (m.access & Opcodes.ACC_STATIC) != 0)
                .findFirst().orElseThrow(FishArrayCloneRepair::invalidBranch);
        AbstractInsnNode active = null;
        for (AbstractInsnNode instruction : init.instructions) {
            if (isCurrentArrayStore(instruction, "b0")) {
                if (active != null) throw invalidBranch();
                active = instruction;
            }
        }
        AbstractInsnNode result = previous(active);
        AbstractInsnNode invoke = previous(result);
        AbstractInsnNode arguments = previous(invoke);
        AbstractInsnNode size = previous(arguments);
        AbstractInsnNode receiver = previous(size);
        AbstractInsnNode operation = previous(receiver);
        AbstractInsnNode defaults = previous(operation);
        AbstractInsnNode saved = previous(defaults);
        if (!(result instanceof TypeInsnNode cast) || cast.getOpcode() != Opcodes.CHECKCAST || !cast.desc.equals("[I")
                || !(invoke instanceof MethodInsnNode call) || call.getOpcode() != Opcodes.INVOKESTATIC || call.itf
                || !CURRENT_DISPATCH.equals(call.owner) || !"n".equals(call.name) || !DESC.equals(call.desc)
                || !(arguments instanceof TypeInsnNode array) || array.getOpcode() != Opcodes.ANEWARRAY
                || !"java/lang/Object".equals(array.desc) || integer(size) != 0
                || !(receiver instanceof VarInsnNode load) || load.getOpcode() != Opcodes.ALOAD
                || integer(operation) != 6017 || !isCurrentArrayStore(defaults, "a0")
                || !(saved instanceof VarInsnNode first) || first.getOpcode() != Opcodes.ALOAD
                || first.var != load.var) throw invalidBranch();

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

    private static boolean isCurrentArrayStore(AbstractInsnNode instruction, String name) {
        return instruction instanceof FieldInsnNode store && store.getOpcode() == Opcodes.PUTSTATIC
                && CURRENT_CONFIG.equals(store.owner) && name.equals(store.name) && "[I".equals(store.desc);
    }

    private static byte[] patch(byte[] bytes) {
        ClassNode type = new ClassNode();
        new ClassReader(bytes).accept(type, 0);
        MethodNode method = type.methods.stream().filter(m -> m.name.equals("n") && m.desc.equals(DESC))
                .findFirst().orElseThrow(() -> new IllegalStateException("Fish 数组克隆分派方法缺失"));
        if (!type.name.equals(OWNER) || (method.access & Opcodes.ACC_STATIC) == 0
                || method.instructions.size() < 100) throw new IllegalStateException("Fish 数组克隆分派结构不符");
        LookupSwitchInsnNode dispatch = null;
        for (AbstractInsnNode instruction : method.instructions) {
            if (instruction instanceof LookupSwitchInsnNode table) {
                if (dispatch != null) throw new IllegalStateException("Fish 数组克隆分派表不符");
                dispatch = table;
            }
            if (instruction instanceof MethodInsnNode call && call.name.equals("clone")
                    && (call.owner.equals("[B") || call.owner.equals("[I"))) {
                throw new IllegalStateException("Fish 数组克隆兼容修补不能重复应用");
            }
        }
        if (dispatch == null) throw new IllegalStateException("Fish 数组克隆分派表不符");
        verifyCloneBranches(dispatch);
        // 只分派原表中已核对的两个数组克隆；其余调用保留载荷的处理逻辑。
        InsnList prefix = new InsnList();
        appendArrayClone(prefix, 13599, "[B");
        appendArrayClone(prefix, 3076, "[I");
        method.instructions.insert(prefix);
        ClassWriter writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        type.accept(writer);
        return writer.toByteArray();
    }

    /** 转换器可重排临时槽位，固定源指纹后仍逐条核对两个反射调用，避免依赖不稳定的整类字节。 */
    private static void verifyCloneBranches(LookupSwitchInsnNode dispatch) {
        AbstractInsnNode xor = previous(dispatch);
        AbstractInsnNode parameter = previous(xor);
        AbstractInsnNode mask = previous(parameter);
        if (xor == null || xor.getOpcode() != Opcodes.IXOR
                || !(parameter instanceof VarInsnNode local) || local.getOpcode() != Opcodes.ILOAD || local.var != 0
                || integer(mask) != 81041) throw invalidBranch();
        CloneBranch bytes = cloneBranch(dispatch, 13599, "[B");
        CloneBranch ints = cloneBranch(dispatch, 3076, "[I");
        if (!bytes.owner.equals(ints.owner) || !bytes.name.equals(ints.name)
                || bytes.local != ints.local || bytes.join != ints.join) throw invalidBranch();
    }

    private record CloneBranch(String owner, String name, int local, LabelNode join) {}

    private static CloneBranch cloneBranch(LookupSwitchInsnNode dispatch, int operation, String arrayType) {
        int index = dispatch.keys.indexOf(operation ^ 81041);
        if (index < 0) throw invalidBranch();
        Cursor cursor = new Cursor(dispatch.labels.get(index));
        cursor.string(arrayType);
        cursor.string("clone");
        cursor.string("java.lang.Object");
        cursor.number(0);
        cursor.type(Opcodes.ANEWARRAY, "java/lang/String");
        AbstractInsnNode invoke = cursor.next();
        if (!(invoke instanceof MethodInsnNode call) || call.getOpcode() != Opcodes.INVOKESTATIC
                || !call.owner.startsWith("np/protect/") || call.itf
                || !call.desc.equals("(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;)Ljava/lang/Object;")) {
            throw invalidBranch();
        }
        AbstractInsnNode stored = cursor.next();
        AbstractInsnNode jump = cursor.next();
        if (!(stored instanceof VarInsnNode local) || local.getOpcode() != Opcodes.ASTORE
                || !(jump instanceof JumpInsnNode go) || go.getOpcode() != Opcodes.GOTO) throw invalidBranch();
        return new CloneBranch(call.owner, call.name, local.var, go.label);
    }

    private static final class Cursor {
        private AbstractInsnNode instruction;
        Cursor(AbstractInsnNode instruction) { this.instruction = instruction; }
        AbstractInsnNode next() {
            do {
                instruction = instruction == null ? null : instruction.getNext();
            } while (instruction != null && instruction.getOpcode() < 0);
            if (instruction == null) throw invalidBranch();
            return instruction;
        }
        void opcode(int opcode) { if (next().getOpcode() != opcode) throw invalidBranch(); }
        void number(int value) { if (integer(next()) != value) throw invalidBranch(); }
        void type(int opcode, String name) {
            if (!(next() instanceof TypeInsnNode type) || type.getOpcode() != opcode || !name.equals(type.desc)) throw invalidBranch();
        }
        void string(String expected) {
            type(Opcodes.NEW, "java/lang/String");
            opcode(Opcodes.DUP);
            number(expected.length());
            if (!(next() instanceof IntInsnNode array) || array.getOpcode() != Opcodes.NEWARRAY || array.operand != Opcodes.T_BYTE) throw invalidBranch();
            for (int i = 0; i < expected.length(); i++) {
                opcode(Opcodes.DUP);
                number(i);
                number(expected.charAt(i));
                AbstractInsnNode store = next();
                if (store.getOpcode() == Opcodes.I2B) store = next();
                if (store.getOpcode() != Opcodes.BASTORE) throw invalidBranch();
            }
            if (!(next() instanceof MethodInsnNode ctor) || ctor.getOpcode() != Opcodes.INVOKESPECIAL
                    || !ctor.owner.equals("java/lang/String") || !ctor.name.equals("<init>") || !ctor.desc.equals("([B)V")) throw invalidBranch();
        }
    }

    private static AbstractInsnNode previous(AbstractInsnNode instruction) {
        if (instruction == null) return null;
        do { instruction = instruction.getPrevious(); } while (instruction != null && instruction.getOpcode() < 0);
        return instruction;
    }

    private static int integer(AbstractInsnNode instruction) {
        if (instruction instanceof IntInsnNode number && (number.getOpcode() == Opcodes.BIPUSH || number.getOpcode() == Opcodes.SIPUSH)) return number.operand;
        if (instruction instanceof LdcInsnNode constant && constant.cst instanceof Integer number) return number;
        if (instruction != null && instruction.getOpcode() >= Opcodes.ICONST_M1 && instruction.getOpcode() <= Opcodes.ICONST_5) return instruction.getOpcode() - Opcodes.ICONST_0;
        throw invalidBranch();
    }

    private static IllegalStateException invalidBranch() {
        return new IllegalStateException("Fish 数组克隆分支与已验证契约不符");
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

    private static Revision match(File original) {
        if (original == null || !original.isFile()) return null;
        try {
            return switch (FishNativeService.sha256(original)) {
                case SOURCE_SHA256 -> Revision.LEGACY;
                case CURRENT_SOURCE_SHA256 -> Revision.CURRENT;
                default -> null;
            };
        }
        catch (IOException failure) { throw new IllegalStateException("Fish 载荷指纹读取失败", failure); }
    }
}
