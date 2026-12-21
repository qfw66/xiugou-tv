package com.fongmi.companion.hardshell;

import java.io.File;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;

/**
 * 已核对的旧版契约。修改访问权限、业务控制流或绕开自定义反射分派都无法仅由签名证明等价。
 * 只有原始文件的完整指纹能选择这些操作，不能由 repair.ids、类名、站点或文件名启用。
 * 每次查询只读一次原始文件，实际改写时重新核对，不按路径或时间缓存判定。
 */
final class LegacyPayloadRepairs {
    enum Revision {
        NONE(""),
        CLONE_TABLE("-fish-arrayclone-v3"),
        CLONE_CALL("-fish-intclone-v1"),
        MODELS("-panconfig-ctor" + new CtorInlineRepair().version() + "-v6-wogg-catalog-v1"),
        SEGMENTS("-quark-segment-v3"),
        ORIGINAL("-quark-original-v2");

        final String stamp;
        Revision(String stamp) { this.stamp = stamp; }
    }

    final Revision revision;

    private LegacyPayloadRepairs(Revision revision) { this.revision = revision; }

    static LegacyPayloadRepairs select(File source) {
        if (source == null || !source.isFile()) return new LegacyPayloadRepairs(Revision.NONE);
        try (var input = Files.newInputStream(source.toPath())) {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            byte[] buffer = new byte[16384];
            long length = 0;
            for (int size; (size = input.read(buffer)) != -1;) {
                digest.update(buffer, 0, size);
                length += size;
            }
            return new LegacyPayloadRepairs(switch (HexFormat.of().formatHex(digest.digest())) {
                case "c2b98f1bcd472bc7ff1de50523afae8732c00323fc45e450ec0329037a8dd557" -> Revision.CLONE_TABLE;
                case "b23bfe8d134289315b6e70b380bf2a91d8f75d1ca4ff1b8a9e3b5814155b97e9" -> Revision.CLONE_CALL;
                case "4bdbd66546120668b5e03b74436489b4c0091b0d15cf2a9da438feff95caaaa8",
                     "9353ae9a1d810ef5450b6fd4a9ccd309c109caf4fe8c999b3a1f65d001619728",
                     "c8513b6fec73c68037cf40b4b4d92908754aee8fb1cdb26939816385a53bfbbf" -> Revision.MODELS;
                case "35493abcb2817a2e2c1eeb78f9b7c97af084293bd40f331506deff082fb12b12" ->
                        length == 1_704_212 ? Revision.SEGMENTS : Revision.NONE;
                case "4a64b87086d17c321e1164a0dffc2274079014ed8a100f0bf555166b916baacd" ->
                        length == 1_264_666 ? Revision.ORIGINAL : Revision.NONE;
                default -> Revision.NONE;
            });
        } catch (IOException e) {
            throw new UncheckedIOException("Cannot fingerprint payload for legacy repairs", e);
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    String stamp() { return revision.stamp; }

    boolean run(File converted) {
        return switch (revision) {
            case NONE -> false;
            case CLONE_TABLE, CLONE_CALL -> FishArrayCloneRepair.repair(converted, this);
            case MODELS -> repairModels(converted.toPath());
            case SEGMENTS, ORIGINAL -> QuarkPanSegmentRepair.repair(converted, this);
        };
    }

    // 第二步按第一步重建帧后的 class 指纹验收。任一步拒绝都不能留下已放宽权限的半成品。
    private boolean repairModels(Path converted) {
        try {
            Path staged = Files.createTempFile(converted.toAbsolutePath().getParent(), "models-", ".jar");
            try {
                Files.copy(converted, staged, StandardCopyOption.REPLACE_EXISTING);
                PanConfigRepair.repair(staged.toFile(), this);
                WoggCatalogRepair.repair(staged.toFile(), this);
                Files.move(staged, converted, StandardCopyOption.REPLACE_EXISTING);
                return true;
            } finally {
                Files.deleteIfExists(staged);
            }
        } catch (IOException e) {
            throw new UncheckedIOException("Cannot stage legacy model bridges", e);
        }
    }
}
