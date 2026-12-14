package com.fongmi.companion.hardshell;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * 可注册的通用修补器按 profile 的 {@code repair.ids} 顺序执行。
 * 旧版兼容层单独核对原始字节和转换后的结构，不参与注册，校验失败必须向上传递。
 */
public final class RepairChain {

    private static final CopyOnWriteArrayList<PayloadRepair> REGISTERED = new CopyOnWriteArrayList<>();

    static {
        REGISTERED.add(new CtorInlineRepair());
    }

    private RepairChain() {
    }

    static Plan forSource(File source) {
        return new Plan(ShellRegistry.matchPayload(source), LegacyPayloadRepairs.select(source));
    }

    record Plan(ShellProfile profile, LegacyPayloadRepairs legacy) {
        String stamp() { return RepairChain.stamp(profile) + legacy.stamp(); }

        boolean run(File converted) {
            boolean changed = legacy.run(converted);
            return RepairChain.run(converted, profile) || changed;
        }
    }

    /** 注册一个修补器（同 id 覆盖旧的）。 */
    public static void register(PayloadRepair repair) {
        if (repair == null) return;
        REGISTERED.removeIf(r -> r.id().equals(repair.id()));
        REGISTERED.add(repair);
    }

    /** 已有修补器 id 列表（日志/诊断用）。 */
    public static List<String> ids() {
        List<String> out = new ArrayList<>();
        for (PayloadRepair r : REGISTERED) out.add(r.id());
        return out;
    }

    /**
     * 该 profile 修补链的版本戳（如 {@code -rctor-inline3}）；未声明修补器时为空串。
     * 用作转换产物文件名的一部分，修补器升级后旧产物自动失效。
     */
    public static String stamp(ShellProfile profile) {
        if (profile == null || profile.repairIds.length == 0) return "";
        StringBuilder sb = new StringBuilder("-r");
        for (String id : profile.repairIds) {
            int version = 0;
            for (PayloadRepair r : REGISTERED) {
                if (r.id().equalsIgnoreCase(id)) {
                    version = r.version();
                    break;
                }
            }
            sb.append(id.replaceAll("[^A-Za-z0-9-]", "")).append(version);
        }
        return sb.toString();
    }

    /**
     * 按 profile 声明的顺序执行修补器。
     *
     * @return 是否至少有一个修补器改写了产物
     */
    public static boolean run(File converted, ShellProfile profile) {
        if (profile == null || profile.repairIds.length == 0) return false;
        boolean changed = false;
        for (String id : profile.repairIds) {
            for (PayloadRepair r : REGISTERED) {
                if (!r.id().equalsIgnoreCase(id)) continue;
                try {
                    if (r.repair(converted)) changed = true;
                } catch (Throwable t) {
                    System.err.println("[Hardshell/repair] " + id + " 异常，跳过: " + t);
                }
                break;
            }
        }
        return changed;
    }
}
