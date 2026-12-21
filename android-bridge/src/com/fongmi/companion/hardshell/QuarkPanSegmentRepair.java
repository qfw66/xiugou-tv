package com.fongmi.companion.hardshell;

import org.objectweb.asm.ClassReader;
import org.objectweb.asm.ClassWriter;
import org.objectweb.asm.tree.*;

import java.io.File;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.Arrays;
import java.util.function.Predicate;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

import static org.objectweb.asm.Opcodes.*;

/** 传输钩子依赖特定队列与字段布局，只接受旧版兼容层核对过的原始归档。 */
final class QuarkPanSegmentRepair {
    private static final String ORIGINAL = "com/github/catvod/spider/merge/T9";
    private static final String ORIGINAL_STREAM = "com/fongmi/companion/QuarkOriginalStream";
    private static final String HTTP_REPLY = "com/github/catvod/spider/merge/sI";
    private static final String SEGMENT_SUFFIX = "$a";
    private static final String DL = "com/github/catvod/spider/merge/m/f";
    private static final String ENTRY = DL + ".class";
    private static final String HOST = "com/fongmi/companion/QuarkPanTransfer";
    private static final String STATE = "L" + HOST + ";";
    private static final String RESPONSE = "Lokhttp3/Response;";
    private static final String STREAM = "Ljava/io/InputStream;";
    private static final String FIELD = "$xiugouTransfer";
    private static final String FLAGS = "com/github/catvod/spider/merge/b/w";

    private QuarkPanSegmentRepair() { }

    static boolean repair(File converted, LegacyPayloadRepairs verified) {
        boolean original = verified.revision == LegacyPayloadRepairs.Revision.ORIGINAL;
        if (!original && verified.revision != LegacyPayloadRepairs.Revision.SEGMENTS) return false;
        String target = original ? ORIGINAL + ".class" : ENTRY;
        Path pending = converted.toPath().resolveSibling(converted.getName() + ".quark.tmp");
        try {
            try (var zip = new ZipFile(converted)) {
                require(zip.stream().filter(entry -> entry.getName().equals(target)).count() == 1);
                if (original) require(zip.stream().filter(entry -> entry.getName().equals(HTTP_REPLY + ".class")).count() == 1);
                byte[] replacement;
                try (var body = zip.getInputStream(zip.getEntry(target))) {
                    replacement = original ? routeOriginal(body.readAllBytes()) : patch(body.readAllBytes());
                }
                try (var out = new ZipOutputStream(Files.newOutputStream(pending))) {
                    var entries = zip.entries();
                    while (entries.hasMoreElements()) {
                        var entry = entries.nextElement();
                        out.putNextEntry(new ZipEntry(entry.getName()));
                        if (entry.getName().equals(target)) out.write(replacement);
                        else try (var in = zip.getInputStream(entry)) {
                            if (original && entry.getName().equals(HTTP_REPLY + ".class")) out.write(fixedLength(in.readAllBytes()));
                            else in.transferTo(out);
                        }
                        out.closeEntry();
                    }
                }
            }
            Files.move(pending, converted.toPath(), StandardCopyOption.REPLACE_EXISTING);
            return true;
        } catch (IOException e) {
            throw new UncheckedIOException("Cannot install verified Quark segment bridge", e);
        } finally {
            try { Files.deleteIfExists(pending); } catch (IOException ignored) { }
        }
    }

    // The site has already resolved its media and authorization. Keep the original
    // downloader intact for transformed streams and any request the host declines.
    private static byte[] routeOriginal(byte[] bytes) {
        var node = new ClassNode();
        new ClassReader(bytes).accept(node, 0);
        require(ORIGINAL.equals(node.name));
        var open = method(node, "t0", "()[Ljava/lang/Object;");
        require((open.access & ACC_STATIC) == 0);
        var route = new InsnList();
        for (var field : new String[][]{{"N", "Ljava/lang/String;"}, {"SN", "Ljava/util/Map;"},
                {"tF", "J"}, {"v3", "Z"}}) {
            require(node.fields.stream().anyMatch(f -> f.name.equals(field[0]) && f.desc.equals(field[1])
                    && (f.access & ACC_STATIC) == 0));
            route.add(new VarInsnNode(ALOAD, 0));
            route.add(new FieldInsnNode(GETFIELD, ORIGINAL, field[0], field[1]));
        }
        route.add(new MethodInsnNode(INVOKESTATIC, ORIGINAL_STREAM, "tryOpen",
                "(Ljava/lang/String;Ljava/util/Map;JZ)[Ljava/lang/Object;", false));
        var fallback = new LabelNode();
        route.add(new InsnNode(DUP));
        route.add(new JumpInsnNode(IFNULL, fallback));
        route.add(new InsnNode(ARETURN));
        route.add(fallback);
        route.add(new InsnNode(POP));
        open.instructions.insert(route);
        var writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        node.accept(writer);
        return writer.toByteArray();
    }

    // The site's streaming response uses -1 even when it later copies Content-Length,
    // emitting both chunked framing and a length for some players. Keep -1 for site streams.
    private static byte[] fixedLength(byte[] bytes) {
        var node = new ClassNode();
        new ClassReader(bytes).accept(node, 0);
        require(HTTP_REPLY.equals(node.name));
        String args = "(Lcom/github/catvod/spider/merge/cM;Ljava/lang/String;" + STREAM;
        var response = method(node, "i", args + ")L" + HTTP_REPLY + ";");
        var init = one(response, i -> call(i, HTTP_REPLY, "<init>", args + "J)V"));
        var length = previous(init);
        require(length instanceof LdcInsnNode literal && Long.valueOf(-1).equals(literal.cst));
        response.instructions.insertBefore(length, new InsnNode(DUP));
        response.instructions.set(length, new MethodInsnNode(INVOKESTATIC, ORIGINAL_STREAM,
                "responseLength", "(" + STREAM + ")J", false));
        var writer = new ClassWriter(ClassWriter.COMPUTE_MAXS);
        node.accept(writer);
        return writer.toByteArray();
    }

    private static byte[] patch(byte[] bytes) {
        var reader = new ClassReader(bytes);
        var node = new ClassNode();
        reader.accept(node, 0);
        require(node.name.equals(DL) && node.fields.stream().noneMatch(field -> field.name.equals(FIELD)));
        node.fields.add(new FieldNode(ACC_PRIVATE | ACC_FINAL, FIELD, STATE, null, null));
        var constructor = method(node, "<init>", "(Ljava/lang/String;Ljava/util/Map;II)V");
        var init = new InsnList();
        init.add(new VarInsnNode(ALOAD, 0));
        init.add(new VarInsnNode(ALOAD, 0));
        init.add(new FieldInsnNode(GETFIELD, DL, "c", "Ljava/util/concurrent/ExecutorService;"));
        for (String flag : new String[]{"u", "v"}) init.add(new FieldInsnNode(GETSTATIC, FLAGS, flag, "Z"));
        init.add(hook("create", "(Ljava/util/concurrent/ExecutorService;ZZ)" + STATE));
        init.add(new FieldInsnNode(PUTFIELD, DL, FIELD, STATE));
        constructor.instructions.insertBefore(one(constructor, i -> i.getOpcode() == RETURN), init);

        var worker = method(node, "a", "(L" + DL + ";)V");
        var open = method(node, "e", "()[Ljava/lang/Object;");
        // Dex conversion is free to reassign locals. Read the bounds from the actual queue item.
        var read = one(worker, i -> call(i, "okhttp3/ResponseBody", "bytes", "()[B"));
        var oldBody = previous(read);
        require(call(oldBody, "okhttp3/Response", "body", "()Lokhttp3/ResponseBody;"));
        require(call(read.getNext(), DL + SEGMENT_SUFFIX, "d", "([B)V"));
        var segment = previous(previous(oldBody));
        require(segment instanceof VarInsnNode && segment.getOpcode() == ALOAD);
        int slot = ((VarInsnNode) segment).var;
        insertResponseHook(worker, "check", segmentBounds(slot));
        var probeBounds = new InsnList();
        for (String field : new String[]{"i", "j"}) {
            probeBounds.add(new VarInsnNode(ALOAD, 0));
            probeBounds.add(new FieldInsnNode(GETFIELD, DL, field, "J"));
        }
        insertResponseHook(open, "probe", probeBounds);

        var replace = transfer();
        replace.add(segmentBounds(slot));
        replace.add(hook("read", "(" + RESPONSE + STATE + "JJ)[B"));
        worker.instructions.insertBefore(oldBody, replace);
        worker.instructions.remove(oldBody);
        worker.instructions.remove(read);

        // The payload retries the same queue item from its exception handler, including fetch failures.
        var report = one(worker, i -> call(i, "java/lang/Throwable", "printStackTrace", "()V"));
        var failure = transfer();
        failure.add(segmentBounds(slot));
        worker.instructions.insertBefore(report, failure);
        worker.instructions.set(report, hook("workerFailed", "(Ljava/lang/Throwable;" + STATE + "JJ)V"));

        var store = one(open, i -> i.getOpcode() == AASTORE && previous(i) instanceof VarInsnNode load
                && load.getOpcode() == ALOAD && previous(load).getOpcode() == ICONST_2);
        var wrap = transfer();
        wrap.add(hook("wrap", "(" + STREAM + STATE + ")" + STREAM));
        open.instructions.insertBefore(store, wrap);
        selectRange(open);
        pinTransforms(method(node, "b", "(L" + DL + ";Ljava/io/PipedOutputStream;)V"));

        // Preserve the payload's writer and byte transforms; its polling loops must see cancellation.
        int running = 0;
        for (var method : node.methods) {
            for (var instruction : method.instructions.toArray()) {
                if (instruction instanceof FieldInsnNode get && get.getOpcode() == GETFIELD
                        && get.owner.equals(DL) && get.name.equals("m") && get.desc.equals("Z")) {
                    var check = transfer();
                    check.add(hook("running", "(Z" + STATE + ")Z"));
                    method.instructions.insert(get, check);
                    running++;
                }
            }
        }
        require(running == 6);
        var writer = new ClassWriter(reader, ClassWriter.COMPUTE_MAXS);
        node.accept(writer);
        return writer.toByteArray();
    }

    private static void selectRange(MethodNode open) {
        // The original probe has set the end offset; no worker has been submitted yet.
        var subtract = one(open, i -> i.getOpcode() == LSUB && longField(previous(i), "i")
                && longField(previous(previous(previous(i))), "j"));
        var anchor = previous(previous(previous(previous(subtract))));
        require(anchor instanceof VarInsnNode load && load.getOpcode() == ALOAD && load.var == 0);
        var select = transfer();
        for (String field : new String[]{"i", "j"}) {
            select.add(new VarInsnNode(ALOAD, 0));
            select.add(new FieldInsnNode(GETFIELD, DL, field, "J"));
        }
        select.add(hook("select", "(" + STATE + "JJ)[Ljava/lang/Object;"));
        var download = new LabelNode();
        select.add(new InsnNode(DUP));
        select.add(new JumpInsnNode(IFNULL, download));
        select.add(new InsnNode(ARETURN));
        select.add(download);
        select.add(new InsnNode(POP));
        for (String field : new String[]{"i", "k", "l", "j"}) {
            select.add(new VarInsnNode(ALOAD, 0));
            select.add(new VarInsnNode(ALOAD, 0));
            select.add(new FieldInsnNode(GETFIELD, DL, field, "J"));
            select.add(transfer());
            select.add(new InsnNode(field.equals("j") ? ICONST_1 : ICONST_0));
            select.add(hook("bound", "(J" + STATE + "Z)J"));
            select.add(new FieldInsnNode(PUTFIELD, DL, field, "J"));
        }
        open.instructions.insertBefore(anchor, select);
    }

    private static boolean longField(AbstractInsnNode i, String name) {
        return i instanceof FieldInsnNode field && field.getOpcode() == GETFIELD
                && field.owner.equals(DL) && field.name.equals(name) && field.desc.equals("J");
    }

    private static void pinTransforms(MethodNode writer) {
        for (String flag : new String[]{"u", "v"}) {
            var read = one(writer, i -> i instanceof FieldInsnNode field && field.getOpcode() == GETSTATIC
                    && field.owner.equals(FLAGS) && field.name.equals(flag) && field.desc.equals("Z"));
            var stable = transfer();
            stable.add(new InsnNode(flag.equals("u") ? ICONST_1 : ICONST_0));
            stable.add(hook("strip", "(Z" + STATE + "Z)Z"));
            writer.instructions.insert(read, stable);
        }
    }

    private static InsnList segmentBounds(int slot) {
        var bounds = new InsnList();
        String item = DL + SEGMENT_SUFFIX;
        for (String accessor : new String[]{"a", "b"}) {
            bounds.add(new VarInsnNode(ALOAD, slot));
            bounds.add(new MethodInsnNode(INVOKESTATIC, item, accessor, "(L" + item + ";)J", false));
        }
        return bounds;
    }

    private static AbstractInsnNode previous(AbstractInsnNode node) {
        var i = node.getPrevious();
        while (i != null && i.getOpcode() < 0) i = i.getPrevious();
        return i;
    }

    private static void insertResponseHook(MethodNode method, String name, InsnList bounds) {
        var fetch = one(method, i -> call(i, "com/github/catvod/spider/merge/k/b", "d",
                "(Ljava/lang/String;Ljava/util/Map;)" + RESPONSE));
        var additional = transfer();
        additional.add(bounds);
        additional.add(hook(name, "(" + RESPONSE + STATE + "JJ)" + RESPONSE));
        method.instructions.insert(fetch, additional);
    }

    private static InsnList transfer() {
        var load = new InsnList();
        load.add(new VarInsnNode(ALOAD, 0));
        load.add(new FieldInsnNode(GETFIELD, DL, FIELD, STATE));
        return load;
    }

    private static MethodInsnNode hook(String name, String descriptor) {
        return new MethodInsnNode(INVOKESTATIC, HOST, name, descriptor, false);
    }

    private static boolean call(AbstractInsnNode i, String owner, String name, String desc) {
        return i instanceof MethodInsnNode call && call.owner.equals(owner) && call.name.equals(name) && call.desc.equals(desc);
    }

    private static MethodNode method(ClassNode clazz, String name, String desc) {
        var matches = clazz.methods.stream().filter(m -> m.name.equals(name) && m.desc.equals(desc)).toList();
        require(matches.size() == 1);
        return matches.get(0);
    }

    private static AbstractInsnNode one(MethodNode method, Predicate<AbstractInsnNode> test) {
        var candidates = Arrays.stream(method.instructions.toArray()).filter(test).toList();
        require(candidates.size() == 1);
        return candidates.get(0);
    }

    private static void require(boolean expected) {
        if (!expected) throw new IllegalStateException("Unexpected verified Quark downloader bytecode");
    }
}
