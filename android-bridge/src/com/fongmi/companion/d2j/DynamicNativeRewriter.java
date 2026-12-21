package com.fongmi.companion.d2j;

import com.fongmi.companion.hardshell.DynamicNativeService;
import com.fongmi.companion.hardshell.NativeCompatibility;
import org.objectweb.asm.Opcodes;
import org.objectweb.asm.Type;
import org.objectweb.asm.tree.AbstractInsnNode;
import org.objectweb.asm.tree.ClassNode;
import org.objectweb.asm.tree.InsnList;
import org.objectweb.asm.tree.InsnNode;
import org.objectweb.asm.tree.IntInsnNode;
import org.objectweb.asm.tree.LdcInsnNode;
import org.objectweb.asm.tree.MethodInsnNode;
import org.objectweb.asm.tree.MethodNode;
import org.objectweb.asm.tree.TypeInsnNode;
import org.objectweb.asm.tree.VarInsnNode;

import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * 通用 ASM 原生方法动态代理改写器：
 * <ul>
 *   <li>当载荷携带 {@code FishGuard-v8.so} / {@code wuyiGuard-v8.so} 时，自动改写载荷内
 *       {@code FishNative} / {@code WuyiNative} 的全部 {@code static native} 方法为动态转发调用，
 *       确保上游新增任何 JNI 方法都不会因宿主静态替身缺方法而报 {@code NoSuchMethodError}。</li>
 *   <li>当载荷携带其他未知 ARM64 ELF {@code .so} 时，自动改写载荷中所有 {@code native} 方法
 *       （静态与实例均支持）及 {@code System.load/loadLibrary}，路由到通用 {@link DynamicNativeService}。</li>
 * </ul>
 */
final class DynamicNativeRewriter {
    private static final String FISH_CLASS = "com/github/catvod/utils/FishNative";
    private static final String WUYI_CLASS = "com/github/catvod/utils/WuyiNative";
    private static final String FISH_SERVICE = "com/fongmi/companion/hardshell/FishNativeService";
    private static final String WUYI_SERVICE = "com/fongmi/companion/hardshell/WuyiNativeService";
    private static final String DYNAMIC_SERVICE = "com/fongmi/companion/hardshell/DynamicNativeService";

    private static final Set<String> EXCLUDED_CLASSES = Set.of(
            "com/github/catvod/spider/MyCrypto",
            "com/github/catvod/spider/DexNative",
            "com/github/catvod/spider/GoProxy"
    );

    private DynamicNativeRewriter() {}

    static int rewrite(Map<String, byte[]> entries, Map<String, ClassNode> nodes) {
        boolean hasFish = false;
        boolean hasWuyi = false;
        boolean hasGenericArm64 = false;
        for (var entry : entries.entrySet()) {
            String name = entry.getKey();
            if (!name.toLowerCase(Locale.ROOT).endsWith(".so")) continue;
            byte[] data = entry.getValue();
            if (!NativeCompatibility.isArm64Elf(data)) continue;
            if ("assets/FishGuard-v8.so".equals(name)) {
                hasFish = true;
            } else if ("assets/wuyiGuard-v8.so".equals(name)) {
                hasWuyi = true;
            } else if (!DynamicNativeService.isDedicatedSo(name)) {
                hasGenericArm64 = true;
            }
        }
        if (!hasFish && !hasWuyi && !hasGenericArm64) return 0;

        int rewritten = 0;
        if (hasFish) {
            ClassNode fish = nodes.get(FISH_CLASS);
            if (fish != null) {
                rewritten += rewriteDedicatedBridge(fish, FISH_SERVICE, false);
            }
        }
        if (hasWuyi) {
            ClassNode wuyi = nodes.get(WUYI_CLASS);
            if (wuyi != null) {
                rewritten += rewriteDedicatedBridge(wuyi, WUYI_SERVICE, true);
            }
        }
        if (hasGenericArm64) {
            for (ClassNode node : nodes.values()) {
                if (EXCLUDED_CLASSES.contains(node.name)
                        || FISH_CLASS.equals(node.name)
                        || WUYI_CLASS.equals(node.name)) {
                    continue;
                }
                rewritten += rewriteGenericClass(node);
            }
        }
        return rewritten;
    }

    private static int rewriteDedicatedBridge(ClassNode node, String serviceInternalName, boolean isWuyi) {
        int count = 0;
        for (MethodNode method : node.methods) {
            if ((method.access & Opcodes.ACC_NATIVE) != 0 && (method.access & Opcodes.ACC_STATIC) != 0) {
                emitDedicatedNativeStub(method, serviceInternalName);
                count++;
            } else if (method.instructions != null) {
                rewriteSystemLoad(method, serviceInternalName, isWuyi, false);
            }
        }
        return count;
    }

    private static int rewriteGenericClass(ClassNode node) {
        int count = 0;
        for (MethodNode method : node.methods) {
            if ((method.access & Opcodes.ACC_NATIVE) != 0) {
                emitGenericNativeStub(node.name, method);
                count++;
            } else if (method.instructions != null) {
                rewriteSystemLoad(method, DYNAMIC_SERVICE, false, true);
            }
        }
        return count;
    }

    private static void rewriteSystemLoad(MethodNode method, String serviceInternalName, boolean isWuyi, boolean generic) {
        for (AbstractInsnNode insn = method.instructions.getFirst(); insn != null; insn = insn.getNext()) {
            if (!(insn instanceof MethodInsnNode call) || call.getOpcode() != Opcodes.INVOKESTATIC || call.itf) {
                continue;
            }
            if (!"java/lang/System".equals(call.owner)) continue;
            if ("load".equals(call.name) && "(Ljava/lang/String;)V".equals(call.desc)) {
                call.owner = serviceInternalName;
                if (isWuyi) {
                    method.instructions.insertBefore(call, new InsnNode(Opcodes.ICONST_0));
                    call.desc = "(Ljava/lang/String;Z)V";
                }
            } else if (generic && "loadLibrary".equals(call.name) && "(Ljava/lang/String;)V".equals(call.desc)) {
                call.owner = serviceInternalName;
            }
        }
    }

    private static void emitDedicatedNativeStub(MethodNode method, String serviceInternalName) {
        method.access &= ~Opcodes.ACC_NATIVE;
        InsnList il = new InsnList();
        String sig = method.name + method.desc;
        il.add(new LdcInsnNode(sig));
        Type[] argTypes = Type.getArgumentTypes(method.desc);
        emitBoxArgs(il, argTypes, 0);
        il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, serviceInternalName,
                "nativeCall", "(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/Object;", false));
        emitUnboxReturn(il, Type.getReturnType(method.desc));
        method.instructions = il;
        method.tryCatchBlocks.clear();
        method.localVariables = null;
        method.maxStack = 8;
        method.maxLocals = argSlots(argTypes, 0);
    }

    private static void emitGenericNativeStub(String ownerInternalName, MethodNode method) {
        boolean isStatic = (method.access & Opcodes.ACC_STATIC) != 0;
        method.access &= ~Opcodes.ACC_NATIVE;
        InsnList il = new InsnList();
        il.add(new LdcInsnNode(ownerInternalName));
        il.add(new LdcInsnNode(method.name + method.desc));
        il.add(new InsnNode(isStatic ? Opcodes.ICONST_1 : Opcodes.ICONST_0));
        Type[] argTypes = Type.getArgumentTypes(method.desc);
        int firstSlot = isStatic ? 0 : 1;
        emitBoxArgs(il, argTypes, firstSlot);
        il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, DYNAMIC_SERVICE,
                "nativeCall", "(Ljava/lang/String;Ljava/lang/String;Z[Ljava/lang/Object;)Ljava/lang/Object;", false));
        emitUnboxReturn(il, Type.getReturnType(method.desc));
        method.instructions = il;
        method.tryCatchBlocks.clear();
        method.localVariables = null;
        method.maxStack = 8;
        method.maxLocals = argSlots(argTypes, firstSlot);
    }

    private static int argSlots(Type[] argTypes, int firstSlot) {
        int slots = firstSlot;
        for (Type t : argTypes) slots += t.getSize();
        return Math.max(slots, 1);
    }

    private static void emitBoxArgs(InsnList il, Type[] argTypes, int firstSlot) {
        pushInt(il, argTypes.length);
        il.add(new TypeInsnNode(Opcodes.ANEWARRAY, "java/lang/Object"));
        int slot = firstSlot;
        for (int i = 0; i < argTypes.length; i++) {
            Type t = argTypes[i];
            il.add(new InsnNode(Opcodes.DUP));
            pushInt(il, i);
            switch (t.getSort()) {
                case Type.BOOLEAN -> {
                    il.add(new VarInsnNode(Opcodes.ILOAD, slot));
                    il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/Boolean", "valueOf", "(Z)Ljava/lang/Boolean;", false));
                }
                case Type.BYTE -> {
                    il.add(new VarInsnNode(Opcodes.ILOAD, slot));
                    il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/Byte", "valueOf", "(B)Ljava/lang/Byte;", false));
                }
                case Type.CHAR -> {
                    il.add(new VarInsnNode(Opcodes.ILOAD, slot));
                    il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/Character", "valueOf", "(C)Ljava/lang/Character;", false));
                }
                case Type.SHORT -> {
                    il.add(new VarInsnNode(Opcodes.ILOAD, slot));
                    il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/Short", "valueOf", "(S)Ljava/lang/Short;", false));
                }
                case Type.INT -> {
                    il.add(new VarInsnNode(Opcodes.ILOAD, slot));
                    il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/Integer", "valueOf", "(I)Ljava/lang/Integer;", false));
                }
                case Type.FLOAT -> {
                    il.add(new VarInsnNode(Opcodes.FLOAD, slot));
                    il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/Float", "valueOf", "(F)Ljava/lang/Float;", false));
                }
                case Type.LONG -> {
                    il.add(new VarInsnNode(Opcodes.LLOAD, slot));
                    il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/Long", "valueOf", "(J)Ljava/lang/Long;", false));
                }
                case Type.DOUBLE -> {
                    il.add(new VarInsnNode(Opcodes.DLOAD, slot));
                    il.add(new MethodInsnNode(Opcodes.INVOKESTATIC, "java/lang/Double", "valueOf", "(D)Ljava/lang/Double;", false));
                }
                default -> il.add(new VarInsnNode(Opcodes.ALOAD, slot));
            }
            il.add(new InsnNode(Opcodes.AASTORE));
            slot += t.getSize();
        }
    }

    private static void emitUnboxReturn(InsnList il, Type ret) {
        switch (ret.getSort()) {
            case Type.VOID -> {
                il.add(new InsnNode(Opcodes.POP));
                il.add(new InsnNode(Opcodes.RETURN));
            }
            case Type.BOOLEAN -> {
                il.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/lang/Boolean"));
                il.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/lang/Boolean", "booleanValue", "()Z", false));
                il.add(new InsnNode(Opcodes.IRETURN));
            }
            case Type.BYTE -> {
                il.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/lang/Number"));
                il.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/lang/Number", "byteValue", "()B", false));
                il.add(new InsnNode(Opcodes.IRETURN));
            }
            case Type.CHAR -> {
                il.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/lang/Character"));
                il.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/lang/Character", "charValue", "()C", false));
                il.add(new InsnNode(Opcodes.IRETURN));
            }
            case Type.SHORT -> {
                il.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/lang/Number"));
                il.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/lang/Number", "shortValue", "()S", false));
                il.add(new InsnNode(Opcodes.IRETURN));
            }
            case Type.INT -> {
                il.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/lang/Number"));
                il.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/lang/Number", "intValue", "()I", false));
                il.add(new InsnNode(Opcodes.IRETURN));
            }
            case Type.FLOAT -> {
                il.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/lang/Number"));
                il.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/lang/Number", "floatValue", "()F", false));
                il.add(new InsnNode(Opcodes.FRETURN));
            }
            case Type.LONG -> {
                il.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/lang/Number"));
                il.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/lang/Number", "longValue", "()J", false));
                il.add(new InsnNode(Opcodes.LRETURN));
            }
            case Type.DOUBLE -> {
                il.add(new TypeInsnNode(Opcodes.CHECKCAST, "java/lang/Number"));
                il.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL, "java/lang/Number", "doubleValue", "()D", false));
                il.add(new InsnNode(Opcodes.DRETURN));
            }
            default -> {
                String internal = ret.getInternalName();
                if (!"java/lang/Object".equals(internal)) {
                    il.add(new TypeInsnNode(Opcodes.CHECKCAST, internal));
                }
                il.add(new InsnNode(Opcodes.ARETURN));
            }
        }
    }

    private static void pushInt(InsnList il, int v) {
        if (v >= -1 && v <= 5) {
            il.add(new InsnNode(Opcodes.ICONST_0 + v));
        } else if (v >= Byte.MIN_VALUE && v <= Byte.MAX_VALUE) {
            il.add(new IntInsnNode(Opcodes.BIPUSH, v));
        } else if (v >= Short.MIN_VALUE && v <= Short.MAX_VALUE) {
            il.add(new IntInsnNode(Opcodes.SIPUSH, v));
        } else {
            il.add(new LdcInsnNode(v));
        }
    }
}
