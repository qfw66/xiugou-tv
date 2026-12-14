package com.fongmi.companion.hardshell;

import org.objectweb.asm.tree.*;

import static org.objectweb.asm.Opcodes.*;

/**
 * 只读识别反射分派中的数组 clone 请求。由实际的整型入参、异或掩码、分支和签名取证。
 * 不能由此推断用户定义的分派器没有其他副作用，识别成功本身不授权改写。
 */
final class ArrayCloneDispatch {
    static final String DESCRIPTOR = "(ILjava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;";
    private static final String LOOKUP = "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;)Ljava/lang/Object;";

    record Branch(String owner, String name, int local, LabelNode join) {}
    record CallSite(FieldInsnNode original, MethodInsnNode call, int operation) {}

    /** 两个同类型的静态数组字段，后者取自对同一局部变量的零参数分派。 */
    static CallSite requireCall(FieldInsnNode destination) {
        if (destination == null || destination.getOpcode() != PUTSTATIC || !destination.desc.startsWith("[")) throw invalidBranch();
        AbstractInsnNode result = previous(destination);
        AbstractInsnNode invoke = previous(result);
        AbstractInsnNode arguments = previous(invoke);
        AbstractInsnNode size = previous(arguments);
        AbstractInsnNode receiver = previous(size);
        AbstractInsnNode operation = previous(receiver);
        AbstractInsnNode stored = previous(operation);
        if (!(result instanceof TypeInsnNode cast) || cast.getOpcode() != CHECKCAST || !destination.desc.equals(cast.desc)
                || !(invoke instanceof MethodInsnNode call) || call.getOpcode() != INVOKESTATIC || call.itf || !DESCRIPTOR.equals(call.desc)
                || !(arguments instanceof TypeInsnNode array) || array.getOpcode() != ANEWARRAY
                || !"java/lang/Object".equals(array.desc) || integer(size) != 0
                || !(receiver instanceof VarInsnNode load) || load.getOpcode() != ALOAD
                || !(stored instanceof FieldInsnNode original) || original.getOpcode() != PUTSTATIC
                || !destination.owner.equals(original.owner) || !destination.desc.equals(original.desc) || destination.name.equals(original.name)
                || !(previous(stored) instanceof VarInsnNode first) || first.getOpcode() != ALOAD || first.var != load.var) throw invalidBranch();
        return new CallSite(original, call, integer(operation));
    }

    private final LookupSwitchInsnNode table;
    final int mask;

    ArrayCloneDispatch(MethodNode method) {
        if (!DESCRIPTOR.equals(method.desc) || (method.access & ACC_STATIC) == 0) throw invalidBranch();
        LookupSwitchInsnNode found = null;
        for (AbstractInsnNode instruction : method.instructions) {
            if (instruction instanceof LookupSwitchInsnNode candidate) {
                if (found != null) throw invalidBranch();
                found = candidate;
            }
        }
        if (found == null || found.keys.size() != found.labels.size()) throw invalidBranch();
        table = found;
        AbstractInsnNode xor = previous(table);
        if (xor == null || xor.getOpcode() != IXOR || !(previous(xor) instanceof VarInsnNode parameter)
                || parameter.getOpcode() != ILOAD || parameter.var != 0) throw invalidBranch();
        mask = integer(previous(parameter));
    }

    Branch requireClone(int operation, String arrayType) {
        int key = operation ^ mask;
        int index = table.keys.indexOf(key);
        if (index < 0 || table.keys.lastIndexOf(key) != index || !arrayType.startsWith("[")) throw invalidBranch();
        Cursor cursor = new Cursor(table.labels.get(index));
        cursor.string(arrayType);
        cursor.string("clone");
        cursor.string("java.lang.Object");
        cursor.number(0);
        cursor.type(ANEWARRAY, "java/lang/String");
        if (!(cursor.next() instanceof MethodInsnNode call) || call.getOpcode() != INVOKESTATIC || call.itf
                || !LOOKUP.equals(call.desc) || !(cursor.next() instanceof VarInsnNode local) || local.getOpcode() != ASTORE
                || !(cursor.next() instanceof JumpInsnNode go) || go.getOpcode() != GOTO) throw invalidBranch();
        return new Branch(call.owner, call.name, local.var, go.label);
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
            type(NEW, "java/lang/String");
            opcode(DUP);
            number(expected.length());
            if (!(next() instanceof IntInsnNode array) || array.getOpcode() != NEWARRAY || array.operand != T_BYTE) throw invalidBranch();
            for (int i = 0; i < expected.length(); i++) {
                opcode(DUP);
                number(i);
                number(expected.charAt(i));
                AbstractInsnNode store = next();
                if (store.getOpcode() == I2B) store = next();
                if (store.getOpcode() != BASTORE) throw invalidBranch();
            }
            if (!(next() instanceof MethodInsnNode ctor) || ctor.getOpcode() != INVOKESPECIAL || ctor.itf
                    || !ctor.owner.equals("java/lang/String") || !ctor.name.equals("<init>") || !ctor.desc.equals("([B)V")) throw invalidBranch();
        }
    }

    private static AbstractInsnNode previous(AbstractInsnNode instruction) {
        if (instruction == null) return null;
        do { instruction = instruction.getPrevious(); } while (instruction != null && instruction.getOpcode() < 0);
        return instruction;
    }

    private static int integer(AbstractInsnNode instruction) {
        if (instruction instanceof IntInsnNode number && (number.getOpcode() == BIPUSH || number.getOpcode() == SIPUSH)) return number.operand;
        if (instruction instanceof LdcInsnNode constant && constant.cst instanceof Integer number) return number;
        if (instruction != null && instruction.getOpcode() >= ICONST_M1 && instruction.getOpcode() <= ICONST_5) return instruction.getOpcode() - ICONST_0;
        throw invalidBranch();
    }

    static IllegalStateException invalidBranch() {
        return new IllegalStateException("数组克隆分支与已验证契约不符");
    }
}
