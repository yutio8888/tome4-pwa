package org.te4.tome4;

import static org.te4.tome4.PatchImportManager.*;

/** One process startup. Mutable presentation state is owned by the main looper. */
final class PatchFeedback {
    final String base;
    final PatchMetadata active;
    final String disabled;
    private boolean menuPassed;
    private boolean verified;
    private boolean announce;

    PatchFeedback(StartupPatchResult result, String base) {
        this.base = base;
        active = result != null && result.state == StartupState.ACTIVE ? result.metadata : null;
        verified = active != null && active.verified;
        announce = active != null && !verified;
        String reason = disabledReason(result);
        disabled = reason.isEmpty() || result == null || result.metadata == null ? reason
                : result.metadata.patchId + " v" + result.metadata.patchVersion + "\n" + reason;
    }

    boolean accept(PatchMetadata receipt) {
        if (active == null || receipt == null || verified || active.activeBootToken.isEmpty()
                || !active.activeBootToken.equals(receipt.activeBootToken)
                || !active.file.equals(receipt.file) || !receipt.bootConfirmed
                || (menuPassed && !receipt.verified)) return false;
        // The startup metadata may carry bootConfirmed from a previous attempt.
        menuPassed = true;
        verified = receipt.verified;
        announce = true;
        return true;
    }

    String takeBanner(boolean idle) {
        if (!idle || !announce) return null;
        announce = false;
        return fullBanner();
    }

    interface Fits {
        boolean test(String text);
    }

    // Reflow is independent of the one-shot announcement and the startup guard.
    String bannerText(Fits fits) {
        String full = fullBanner();
        if (fits.test(full)) return full;
        if (verified) return fits.test("已验证") ? "已验证" : null;

        String count = active.pendingBoots + "/" + MAX_PENDING_BOOTS;
        boolean last = active.pendingBoots == MAX_PENDING_BOOTS;
        String chances = count + (last ? " 最后一次" : " 还可再试一次");
        String next = active.requiresTomeConfirm ? "ToME 待验证：新游戏或读档" : "进入启动菜单验证";
        String rule = last ? "本次未完成，下次停用" : "连续两次未完成，下次停用";
        String compact = (active.requiresTomeConfirm && menuPassed ? "菜单已通过 · " : "补丁验证 · ")
                + chances + "\n" + next + "\n" + rule;
        if (fits.test(compact)) return compact;
        String twoLines = count + " · " + rule + "\n" + next;
        if (fits.test(twoLines)) return twoLines;
        String shortText = next + " · " + chances;
        if (fits.test(shortText)) return shortText;
        String brief = count + (active.requiresTomeConfirm ? " ToME 新游戏或读档" : " 进入启动菜单");
        if (fits.test(brief)) return brief;
        String minimal = count + (active.requiresTomeConfirm ? " ToME" : " 启动菜单");
        return fits.test(minimal) ? minimal : null;
    }

    private String fullBanner() {
        if (verified) return "热更补丁 · 已验证";
        return "补丁验证 · " + attempts() + "\n" + stages()
                + (active.requiresTomeConfirm ? "（新游戏或读档即可）" : "")
                + "\n连续两次未完成，下次启动将停用补丁。";
    }

    private String attempts() {
        int left = MAX_PENDING_BOOTS - active.pendingBoots;
        return "第 " + active.pendingBoots + "/" + MAX_PENDING_BOOTS + " 次"
                + (left == 0 ? "（最后一次）" : "（之后还有 " + left + " 次机会）");
    }

    private String stages() {
        return "启动菜单 · " + (menuPassed || verified ? "已通过" : "待验证")
                + (active.requiresTomeConfirm ? "\nToME 模块 · " + (verified ? "已通过" : "待验证") : "");
    }

    String current() {
        if (active == null) return "当前未启用补丁" + (disabled.isEmpty() ? "" : "\n" + disabled);
        String label = "当前补丁：" + active.patchId + " v" + active.patchVersion;
        if (verified) return label + " · 已验证\n" + stages();
        return label + " · 待验证\n" + stages() + "\n" + guidance(active) + "\n本次"
                + attempts() + "。切到后台不计次数。连续两次未完成，下次启动将停用补丁。";
    }

    static String guidance(PatchMetadata patch) {
        return patch.requiresTomeConfirm
                ? "通过「新游戏」或读档进入 ToME 模块即可，无需完成建角或额外保存。"
                : "进入启动菜单即可完成验证。";
    }

    static String pending(PendingAction pending) {
        if (pending == null) return "";
        if ("rollback".equals(pending.action)) return "待生效操作：重启后清除补丁，恢复基础资源包。";
        PatchMetadata patch = pending.installMeta;
        if (!"install".equals(pending.action) || patch == null) return "待生效操作：未知";
        return "待生效操作：重启后尝试启用 " + patch.patchId + " v" + patch.patchVersion
                + "\n" + guidance(patch);
    }

    private String disabledReason(StartupPatchResult result) {
        String reason;
        if (result == null) {
            reason = "本次补丁启动检查失败。请重启后再试。";
        } else {
            switch (result.state) {
                case AUTO_ROLLED_BACK:
                    reason = "连续两次启动未完成补丁验证，可能只是提前离开了游戏。补丁已自动停用。"
                            + "\n可以继续游戏，或在补丁管理中重新导入适配的补丁。";
                    break;
                case AUTO_RETIRED_BASE_CHANGED:
                    reason = "基础资源包或客户端已更新，旧补丁已停用。请导入适配新版本的补丁。";
                    break;
                case INCOMPATIBLE_DISABLED:
                    reason = "补丁与当前客户端不兼容，已停用。请更新客户端或更换补丁。";
                    break;
                case CORRUPT_DISABLED:
                    reason = "无法读取、校验或写入补丁数据，本次未启用补丁。请检查存储空间或重新导入。";
                    break;
                case INACTIVE:
                    if (!ROLLBACK_APPLIED.equals(result.detail)) return "";
                    reason = "已按要求停用补丁。可以继续游戏。";
                    break;
                default:
                    return "";
            }
        }
        return reason + "\n当前使用基础资源：" + base + "。角色存档未被回滚。";
    }
}
