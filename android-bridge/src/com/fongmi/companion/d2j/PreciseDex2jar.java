package com.fongmi.companion.d2j;

import com.googlecode.d2j.converter.IR2JConverter;
import com.googlecode.d2j.dex.ClassVisitorFactory;
import com.googlecode.d2j.dex.Dex2Asm;
import com.googlecode.d2j.dex.Dex2jar;
import com.googlecode.d2j.dex.DexExceptionHandler;
import com.googlecode.d2j.dex.ExDex2Asm;
import com.googlecode.d2j.dex.LambadaNameSafeClassAdapter;
import com.googlecode.d2j.node.DexFileNode;
import com.googlecode.d2j.node.DexMethodNode;
import com.googlecode.d2j.reader.BaseDexFileReader;
import com.googlecode.d2j.reader.DexFileReader;
import com.googlecode.dex2jar.ir.IrMethod;
import org.objectweb.asm.ClassVisitor;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.MethodVisitor;
import org.objectweb.asm.Opcodes;

import java.io.File;
import java.io.IOException;
import java.net.URI;
import java.nio.file.FileSystem;
import java.nio.file.FileSystems;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.Map;
import java.util.Set;

/**
 * 等价于 {@code Dex2jar.from(in).to(out)} 的默认配置（跳过调试信息、只算 maxs、不优化 synchronized），
 * 差别：IR 优化管线里的 {@code NewTransformer} 换成 {@link PreciseNewTransformer}；
 * 超长字符串常量改由 {@link LongStringConstants} 处理（不走 DexFix 的改写）；
 * 生成 class 后再过一遍 {@link InterfaceMethodRefs}，把指向接口的方法引用改成 InterfaceMethodref。
 *
 * <p>dex2jar 的优化管线写死在 {@code Dex2jar.doTranslate} 内部的匿名 {@code ExDex2Asm} 里，
 * {@code T_NEW} 又是 {@code static final}，无法注入，只能在这里复刻驱动流程。
 * 升级 dex2jar 版本时需要对照上游 {@code Dex2jar.doTranslate} 与 {@code optimize} 重新核对。
 */
public final class PreciseDex2jar {

    /** Matches Dex2jar.doTranslate: skip debug information and tolerate reader-level failures. */
    private static final int READER_CONFIG = DexFileReader.SKIP_DEBUG | DexFileReader.IGNORE_READ_EXCEPTION;

    private PreciseDex2jar() {
    }

    /** 既有精确字节修补之后生成严格 JVM 校验所需的最终产物。 */
    public static void finishVerification(File converted, java.util.Set<String> payloadFirst) throws IOException {
        JvmVerificationRepair.finish(converted, payloadFirst, PreciseDex2jar.class.getClassLoader());
    }

    /** 转换结果统计。 */
    public static final class Result {
        public final int classes;
        public final int keptMismatchedNew;
        /** 按段拼接还原的超长字符串常量处数。 */
        public final int longStrings;
        /** 改成 InterfaceMethodref 的方法引用处数。 */
        public final int interfaceRefs;

        Result(int classes, int keptMismatchedNew, int longStrings, int interfaceRefs) {
            this.classes = classes;
            this.keptMismatchedNew = keptMismatchedNew;
            this.longStrings = longStrings;
            this.interfaceRefs = interfaceRefs;
        }
    }

    public static Result convert(File dexOrApk, Path outJar) throws IOException {
        PreciseNewTransformer newTransformer = new PreciseNewTransformer();
        LegacyDexFallback legacy = LegacyDexFallback.open(dexOrApk);
        BaseDexFileReader reader = legacy.source.getReader();
        DexExceptionHandler handler = legacy.source.getExceptionHandler();

        DexFileNode fileNode = new DexFileNode();
        reader.accept(fileNode, READER_CONFIG);
        // 超长字符串常量先换成占位串，避开 DexFix 的寄存器越界改写，生成字节码时再展开
        LongStringConstants longStrings = new LongStringConstants();
        int longStringCount = longStrings.stash(fileNode);
        // 接口集合要在生成字节码前就从 dex 里取全：class 逐个生成时看不到别的 class 的声明
        InterfaceMethodRefs interfaceRefs = InterfaceMethodRefs.of(fileNode, PreciseDex2jar.class.getClassLoader());

        Files.deleteIfExists(outJar);
        Path parent = outJar.toAbsolutePath().getParent();
        if (parent != null) {
            Files.createDirectories(parent);
        }
        Map<String, String> env = new HashMap<>();
        env.put("create", "true");
        URI uri = URI.create("jar:" + outJar.toAbsolutePath().toUri());
        int[] classCount = {0};
        try (FileSystem zip = FileSystems.newFileSystem(uri, env)) {
            Path root = zip.getPath("/");
            Set<String> failed = new LinkedHashSet<>();
            runPass(fileNode, handler, newTransformer, longStrings, interfaceRefs, root, classCount, failed, null, legacy);
            if (!failed.isEmpty()) {
                Set<String> retry = new LinkedHashSet<>(failed);
                failed.clear();
                runPass(fileNode, handler, newTransformer, longStrings, interfaceRefs, root, classCount, failed, retry, legacy);
                if (!failed.isEmpty()) {
                    Set<String> isolated = new LinkedHashSet<>(failed);
                    failed.clear();
                    runIsolatedFallback(fileNode, handler, newTransformer, longStrings, interfaceRefs, root, classCount, failed, isolated, legacy);
                }
                System.err.println("[PreciseDex2jar] 重算栈帧/单方法隔离重试 " + retry.size() + " 个类，仍失败 " + failed.size() + " 个: " + failed);
            }
            legacy.verify(failed);
        }
        return new Result(classCount[0], newTransformer.keptMismatched.get(), longStringCount, interfaceRefs.patched());
    }

    /**
     * 转换一遍。{@code only == null} 是常规的第一遍（COMPUTE_MAXS）；失败的类名记进 {@code failed}。
     *
     * <p>第二遍只重转第一遍失败的类，改用 COMPUTE_FRAMES。原因：方法里有超过 32 KB 的跳转时，
     * ASM 要把跳转改写成宽跳转（ClassWriter.replaceAsmInstructions），这一步在 COMPUTE_MAXS 下会
     * 按栈帧重放字节码，遇到 dex2jar 产出的某些写法抛 {@code ArrayIndexOutOfBoundsException}；
     * 若静默丢掉失败的类，运行时会出现 NoClassDefFoundError。
     * 此处重试只负责取得完整中间产物；最终栈帧由 finishVerification 按真实类型层次重建。
     */
    private static void runPass(DexFileNode fileNode, DexExceptionHandler handler, PreciseNewTransformer newTransformer,
                                LongStringConstants longStrings, InterfaceMethodRefs interfaceRefs, Path root, int[] classCount,
                                Set<String> failed, Set<String> only, LegacyDexFallback legacy) {
            ClassVisitorFactory cvf = name -> {
                if (only != null && !only.contains(name)) return null;
                ClassWriter cw = only == null ? new ClassWriter(ClassWriter.COMPUTE_MAXS) : new ClassWriter(ClassWriter.COMPUTE_FRAMES) {
                    @Override
                    protected String getCommonSuperClass(String type1, String type2) {
                        return "java/lang/Object";
                    }
                };
                LambadaNameSafeClassAdapter rca = new LambadaNameSafeClassAdapter(cw, false);
                return new ClassVisitor(Opcodes.ASM9, rca) {
                    @Override
                    public void visitEnd() {
                        super.visitEnd();
                        String className = rca.getClassName();
                        byte[] data;
                        try {
                            data = interfaceRefs.fix(cw.toByteArray());
                        } catch (Exception ex) {
                            System.err.println("[PreciseDex2jar] ASM 生成 class 失败(" + (only == null ? "maxs" : "frames") + "): " + className + " " + ex);
                            failed.add(name);
                            if (only != null && handler != null) {
                                handler.handleFileException(ex);
                            }
                            return;
                        }
                        try {
                            Path file = root.resolve(className + ".class");
                            Path dir = file.getParent();
                            if (dir != null) {
                                Files.createDirectories(dir);
                            }
                            Files.write(file, data);
                            classCount[0]++;
                        } catch (IOException e) {
                            e.printStackTrace(System.err);
                        }
                    }
                };
            };
            new ExDex2Asm(handler) {
                @Override
                public void convertCode(DexMethodNode method, MethodVisitor visitor, Dex2Asm.ClzCtx context) {
                    if (!legacy.emitUnsupported(method, visitor)) super.convertCode(method, visitor, context);
                }

                @Override
                public void optimize(IrMethod irMethod) {
                    T_CLEAN_LABEL.transform(irMethod);
                    T_DEAD_CODE.transform(irMethod);
                    T_REMOVE_LOCAL.transform(irMethod);
                    T_REMOVE_CONST.transform(irMethod);
                    T_ZERO.transform(irMethod);
                    if (T_NPE.transformReportChanged(irMethod)) {
                        T_DEAD_CODE.transform(irMethod);
                        T_REMOVE_LOCAL.transform(irMethod);
                        T_REMOVE_CONST.transform(irMethod);
                    }
                    newTransformer.transform(irMethod);
                    T_FILL_ARRAY.transform(irMethod);
                    T_AGG.transform(irMethod);
                    T_MULTI_ARRAY.transform(irMethod);
                    T_VOID_INVOKE.transform(irMethod);
                    T_DEAD_CODE.transform(irMethod);
                    T_REMOVE_LOCAL.transform(irMethod);
                    T_REMOVE_CONST.transform(irMethod);
                    T_TYPE.transform(irMethod);
                    T_UNSSA.transform(irMethod);
                    T_IR_2_J_REG_ASSIGN.transform(irMethod);
                    T_TRIM_EX.transform(irMethod);
                }

                @Override
                public void ir2j(IrMethod irMethod, MethodVisitor mv, Dex2Asm.ClzCtx clzCtx) {
                    new IR2JConverter()
                            .optimizeSynchronized(false).clzCtx(clzCtx).ir(irMethod)
                            .asm(longStrings.restore(mv)).convert();
                }
            }.convertDex(fileNode, cvf);
    }

    /** 第三遍兜底：对 COMPUTE_FRAMES 仍失败的类按方法隔离，仅把真正抛错的单个方法降级为抛异常桩，保留同类的其他方法。 */
    private static void runIsolatedFallback(DexFileNode fileNode, DexExceptionHandler handler, PreciseNewTransformer newTransformer,
                                            LongStringConstants longStrings, InterfaceMethodRefs interfaceRefs, Path root, int[] classCount,
                                            Set<String> failed, Set<String> only, LegacyDexFallback legacy) {
        ClassVisitorFactory cvf = name -> {
            if (!only.contains(name)) return null;
            ClassWriter cw = new ClassWriter(ClassWriter.COMPUTE_MAXS);
            LambadaNameSafeClassAdapter rca = new LambadaNameSafeClassAdapter(cw, false);
            return new ClassVisitor(Opcodes.ASM9, rca) {
                @Override
                public void visitEnd() {
                    super.visitEnd();
                    String className = rca.getClassName();
                    byte[] data;
                    try {
                        data = interfaceRefs.fix(cw.toByteArray());
                    } catch (Exception ex) {
                        System.err.println("[PreciseDex2jar] 隔离回退仍失败: " + className + " " + ex);
                        failed.add(name);
                        if (handler != null) handler.handleFileException(ex);
                        return;
                    }
                    try {
                        Path file = root.resolve(className + ".class");
                        Path dir = file.getParent();
                        if (dir != null) Files.createDirectories(dir);
                        Files.write(file, data);
                        classCount[0]++;
                    } catch (IOException e) {
                        e.printStackTrace(System.err);
                    }
                }
            };
        };
        new ExDex2Asm(handler) {
            @Override
            public void convertCode(DexMethodNode method, MethodVisitor visitor, Dex2Asm.ClzCtx context) {
                if (legacy.emitUnsupported(method, visitor)) return;
                try {
                    org.objectweb.asm.tree.MethodNode buffer = new org.objectweb.asm.tree.MethodNode(
                            Opcodes.ASM9, method.access, method.method.getName(), method.method.getDesc(), null, null);
                    super.convertCode(method, buffer, context);
                    // Verify standalone method bytecode emission before copying into the class writer.
                    ClassWriter probe = new ClassWriter(ClassWriter.COMPUTE_MAXS);
                    probe.visit(Opcodes.V1_8, Opcodes.ACC_PUBLIC, "probe/Check", null, "java/lang/Object", null);
                    MethodVisitor pmv = probe.visitMethod(method.access, method.method.getName(), method.method.getDesc(), null, null);
                    buffer.accept(pmv);
                    probe.visitEnd();
                    probe.toByteArray();
                    buffer.accept(visitor);
                } catch (Throwable ex) {
                    var id = method.method;
                    String error = "d2j: unsupported method " + id.getOwner() + "->" + id.getName() + id.getDesc()
                            + " (" + ex.getClass().getSimpleName() + ")";
                    System.err.println("[PreciseDex2jar] 隔离降级单个方法: " + error);
                    visitor.visitCode();
                    visitor.visitTypeInsn(Opcodes.NEW, "java/lang/UnsupportedOperationException");
                    visitor.visitInsn(Opcodes.DUP);
                    visitor.visitLdcInsn(error);
                    visitor.visitMethodInsn(Opcodes.INVOKESPECIAL, "java/lang/UnsupportedOperationException",
                            "<init>", "(Ljava/lang/String;)V", false);
                    visitor.visitInsn(Opcodes.ATHROW);
                    visitor.visitMaxs(2, 0);
                }
            }

            @Override
            public void optimize(IrMethod irMethod) {
                T_CLEAN_LABEL.transform(irMethod);
                T_DEAD_CODE.transform(irMethod);
                T_REMOVE_LOCAL.transform(irMethod);
                T_REMOVE_CONST.transform(irMethod);
                T_ZERO.transform(irMethod);
                if (T_NPE.transformReportChanged(irMethod)) {
                    T_DEAD_CODE.transform(irMethod);
                    T_REMOVE_LOCAL.transform(irMethod);
                    T_REMOVE_CONST.transform(irMethod);
                }
                newTransformer.transform(irMethod);
                T_FILL_ARRAY.transform(irMethod);
                T_AGG.transform(irMethod);
                T_MULTI_ARRAY.transform(irMethod);
                T_VOID_INVOKE.transform(irMethod);
                T_DEAD_CODE.transform(irMethod);
                T_REMOVE_LOCAL.transform(irMethod);
                T_REMOVE_CONST.transform(irMethod);
                T_TYPE.transform(irMethod);
                T_UNSSA.transform(irMethod);
                T_IR_2_J_REG_ASSIGN.transform(irMethod);
                T_TRIM_EX.transform(irMethod);
            }

            @Override
            public void ir2j(IrMethod irMethod, MethodVisitor mv, Dex2Asm.ClzCtx clzCtx) {
                new IR2JConverter()
                        .optimizeSynchronized(false).clzCtx(clzCtx).ir(irMethod)
                        .asm(longStrings.restore(mv)).convert();
            }
        }.convertDex(fileNode, cvf);
    }
}
