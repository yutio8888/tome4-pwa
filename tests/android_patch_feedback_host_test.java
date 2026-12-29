package org.te4.tome4;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

import static org.te4.tome4.PatchImportManager.*;

/** Compile with PatchImportManager and PatchFeedback, then run this class with its package name. */
public class android_patch_feedback_host_test {
    private static final String BASE = "fixture";
    private static final String SOURCE = "APK 内置";

    private static void check(boolean ok, String label) {
        if (!ok) throw new AssertionError(label);
    }

    private static void stage(File root, boolean tome) throws Exception {
        String path = tome ? "game/modules/tome/class/Game.lua" : "game/engines/default/engine/Game.lua";
        byte[] data = "-- fixture".getBytes(StandardCharsets.UTF_8);
        StringBuilder hash = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(data)) hash.append(String.format("%02x", b));
        String id = tome ? "module" : "menu";
        String manifest = "{\"format\":1,\"patch_id\":\"" + id + "\",\"patch_version\":1,"
                + "\"min_native_abi\":1,\"base_app_version\":\"1.7.6-sdl3\","
                + "\"sha256\":{\"" + path + "\":\"" + hash + "\"}}";
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(out)) {
            zip.putNextEntry(new ZipEntry("patch.json"));
            zip.write(manifest.getBytes(StandardCharsets.UTF_8));
            zip.putNextEntry(new ZipEntry(path));
            zip.write(data);
        }
        ImportResult result = importPatch(root, id + ".teap", new ByteArrayInputStream(out.toByteArray()), 1, BASE);
        check(result.status == Status.OK && result.metadata.requiresTomeConfirm == tome, "stage " + result.status);
        check(PatchFeedback.pending(getPatchState(root).pending).contains(id), "pending generation");
    }

    private static PatchFeedback start(File root) {
        return new PatchFeedback(prepareStartupPatch(root, 1, BASE), SOURCE);
    }

    // Synthetic line budgets exercise the production selection order without Android font APIs.
    private static PatchFeedback.Fits space(int columns, int rows) {
        return text -> {
            int used = 0;
            for (String line : text.split("\\n")) used += (line.length() + columns - 1) / columns;
            return used <= rows;
        };
    }

    private static void checkSizes(PatchFeedback feedback, String full) {
        String manager = feedback.current();
        String compact = feedback.bannerText(space(24, 3));
        check(compact.contains("菜单已通过") && compact.contains("再试一次") && compact.contains("停用")
                && compact.contains("ToME") && compact.contains("新游戏"), "three rows retain both stages");
        String low = feedback.bannerText(space(20, 2));
        check(space(20, 2).test(low) && low.contains("1/2") && low.contains("停用")
                && low.contains("ToME") && low.contains("读档"), "low window retains disable rule");
        String narrow = feedback.bannerText(space(15, 1));
        check(space(15, 1).test(narrow) && narrow.contains("1/2") && narrow.contains("ToME")
                && narrow.contains("新游戏或读档"), "single row retains next step");
        check(feedback.bannerText(space(8, 1)).equals("1/2 ToME")
                && feedback.bannerText(space(8, 0)) == null, "never show a clipped fragment");
        check(feedback.bannerText(space(80, 6)).equals(full) && feedback.current().equals(manager)
                && manager.contains("额外保存") && feedback.takeBanner(true) == null,
                "resize restores detail without a second announcement");
    }

    private static void run(File root) throws Exception {
        stage(root, false);
        PatchFeedback menu = start(root);
        String token = menu.active.activeBootToken;
        check(menu.takeBanner(false) == null && menu.takeBanner(true).contains("1/2"), "defer until resumed");
        check(menu.bannerText(space(12, 1)).contains("进入启动菜单"), "compact boot-only prompt");
        check(!menu.accept(confirmPatchBootReceipt(root, token, "unknown"))
                && !menu.current().contains("已验证"), "unknown stage");
        check(menu.accept(confirmPatchBootReceipt(root, token, "boot"))
                && menu.takeBanner(true).contains("已验证") && !menu.current().contains("ToME"), "menu only");
        check(!menu.accept(confirmPatchBootReceipt(root, token, "boot")) && menu.takeBanner(true) == null,
                "idempotent boot");
        check(menu.bannerText(space(4, 1)).equals("已验证"), "compact success");
        PatchFeedback old = start(root);
        check(old.current().contains("已验证") && old.takeBanner(true) == null, "previously verified");
        stage(root, true);
        check(old.current().contains("menu") && !old.current().contains("module"), "staging keeps current");
        PatchFeedback first = start(root);
        String one = first.active.activeBootToken;
        PatchMetadata boot = confirmPatchBootReceipt(root, one, "boot");
        check(first.accept(boot) && first.takeBanner(false) == null, "background callback");
        String banner = first.takeBanner(true);
        check(banner.contains("启动菜单 · 已通过\nToME 模块 · 待验证") && banner.contains("还有 1 次")
                && banner.contains("读档") && !banner.contains(one), "two-stage prompt");
        checkSizes(first, banner);
        check(!first.accept(confirmPatchBootReceipt(root, one, "boot")) && first.takeBanner(false) == null
                && first.takeBanner(true) == null && getPatchState(root).active.pendingBoots == 1,
                "reattach to process session without a new cold start");
        PatchFeedback second = start(root);
        String two = second.active.activeBootToken;
        check(second.active.bootConfirmed && second.current().contains("启动菜单 · 待验证")
                && second.current().contains("2/2") && second.current().contains("最后一次"), "second attempt");
        String last = second.bannerText(space(24, 3));
        check(last.contains("2/2") && last.contains("最后一次") && last.contains("本次未完成")
                && !last.contains("已通过") && second.takeBanner(true) != null,
                "reflow cannot infer a new boot confirmation or consume the final attempt");
        check(!second.accept(boot) && !second.accept(confirmPatchBootReceipt(root, one, "tome")),
                "stale receipt and stale native token");
        check(second.accept(confirmPatchBootReceipt(root, two, "boot")), "fresh confirmation");
        PatchFeedback off = start(root);
        check(off.active == null && off.disabled.contains("提前离开") && off.disabled.contains(SOURCE)
                && off.disabled.contains("角色存档未被回滚") && !off.disabled.contains("崩溃")
                && !off.disabled.contains(two) && !off.disabled.contains(root.getPath()), "automatic disable");
        stage(root, true);
        PatchFeedback module = start(root);
        String current = module.active.activeBootToken;
        File state = new File(new File(root, PATCHES_DIR_NAME), STATE_FILENAME);
        File hidden = new File(root, "hidden");
        check(state.renameTo(hidden) && !module.accept(confirmPatchBootReceipt(root, current, "tome"))
                && !module.current().contains("已验证") && hidden.renameTo(state), "unavailable state");
        PatchMetadata intermediate = confirmPatchBootReceipt(root, current, "boot");
        check(module.accept(confirmPatchBootReceipt(root, current, "tome")) && !module.accept(intermediate)
                && module.takeBanner(true).contains("已验证") && module.takeBanner(true) == null
                && getPatchState(root).active.pendingBoots == 0, "out-of-order completion");
        check(stageRollbackPatch(root) && PatchFeedback.pending(getPatchState(root).pending).contains("清除")
                && module.current().contains("已验证"), "queued removal");
        check(start(root).disabled.contains("按要求") && start(root).disabled.isEmpty(), "ordinary removal");
        stage(root, false);
        check(new PatchFeedback(prepareStartupPatch(root, 1, "changed"), SOURCE).disabled.contains("已更新"),
                "base change");
        stage(root, true);
        check(new PatchFeedback(prepareStartupPatch(root, 0, BASE), SOURCE).disabled.contains("不兼容"),
                "incompatible");
        stage(root, false);
        Files.write(state.toPath(), new byte[]{0});
        check(start(root).disabled.contains("无法读取") && hasCorruptPatchState(root), "quarantine");
    }

    private static void clean(File file) throws Exception {
        File[] children = file.listFiles();
        if (children != null) for (File child : children) clean(child);
        Files.delete(file.toPath());
    }

    public static void main(String[] args) throws Exception {
        File root = Files.createTempDirectory("patch-feedback-").toFile();
        try {
            run(root);
            System.out.println("Patch feedback passed");
        } finally {
            clean(root);
        }
    }
}
