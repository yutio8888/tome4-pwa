package org.te4.tome4;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

import static org.te4.tome4.DiagnosticLogManager.*;
import static org.te4.tome4.DiagnosticLogManager.ImportPhase.*;

/** Run with an isolated temporary directory and ordinary POSIX file permissions. */
public class android_save_startup_host_test {
    private static int checks;

    private static void check(boolean value, String message) {
        if (!value) throw new AssertionError(message);
        checks++;
    }

    private static File write(File base, String path, String data) throws Exception {
        File file = new File(base, path);
        Files.createDirectories(file.getParentFile().toPath());
        Files.write(file.toPath(), data.getBytes(StandardCharsets.UTF_8));
        return file;
    }

    private static ByteArrayInputStream incoming() throws Exception {
        ByteArrayOutputStream data = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(data)) {
            zip.putNextEntry(new ZipEntry("settings/new"));
            zip.write(42);
            zip.closeEntry();
        }
        return new ByteArrayInputStream(data.toByteArray());
    }

    private static class Boot {
        final File files;
        final File root;
        final ArrayDeque<Runnable> queue = new ArrayDeque<>();
        final List<ImportPhase> phases = new ArrayList<>();
        final SaveImportFlow flow = new SaveImportFlow(new AtomicLong());
        final SaveStartup startup = new SaveStartup(queue::add, flow, this::observe);
        boolean earlyRelease;

        Boot(File files) {
            resetStartupImportStateForTest();
            this.files = files;
            root = new File(files, ".t-engine/4.0");
        }

        void observe() {
            SaveStartup.State state = startup.state();
            if (state.running()) {
                phases.add(state.phase);
                earlyRelease |= state.permitsAssets() || state.message().isEmpty() || state.message().contains("%");
                startup.start(files);
            }
        }

        void stage() throws Exception {
            check(previewImport(files, incoming()).status == ImportStatus.OK, "preview");
            confirmImport(files, reviewImport(files));
            flow.refresh(files);
            check(flow.pending(), "pending snapshot before boot");
        }

        SaveStartup.State run(ImportPhase... expected) throws Exception {
            startup.start(files);
            SaveStartup.State active = startup.state();
            startup.start(files);
            check(startup.state() == active && active.running() && !active.permitsAssets()
                    && !startup.retry(files, active) && queue.size() == 1, "single flight across reattachment");
            phases.clear();
            Thread worker = new Thread(queue.remove());
            worker.start();
            worker.join();
            check(!earlyRelease && phases.equals(Arrays.asList(expected)), "phase order " + phases);
            SaveStartup.State done = startup.state();
            startup.start(files);
            check(queue.isEmpty() && !done.running() && done == startup.state(), "replay latest result only");
            return done;
        }

        void retry(SaveStartup.State failed) {
            check(failed.failed() && !failed.permitsAssets() && !failed.notice
                    && failed.message().contains("重试") && !startup.acknowledge(failed)
                    && !startup.continued(failed), "I/O failure blocks all continuations");
            check(startup.retry(files, failed) && !startup.retry(files, failed), "retry consumed once");
        }

        void accept(SaveStartup.State done) {
            check(done.notice && !done.permitsAssets() && !done.message().isEmpty()
                    && !startup.retry(files, done) && !startup.continued(done), "notice before release");
            check(startup.acknowledge(done) && !startup.acknowledge(done)
                    && startup.state().permitsAssets(), "one acknowledgement");
        }
    }

    private static void normal(File files) throws Exception {
        Boot boot = new Boot(files);
        File original = write(boot.root, "settings/local", "original");
        File saved = write(boot.root, "tome/save/local/game.teag", "original");
        boot.stage();
        File ready = new File(boot.root, ".pending-import/.ready");
        check(ready.setReadable(false, false), "deny ready read");
        try {
            SaveStartup.State failed = boot.run(CHECK);
            check(original.exists() && ready.exists(), "no change on read failure");
            boot.retry(failed);
        } finally {
            check(ready.setReadable(true), "restore ready read");
        }
        SaveStartup.State done = boot.run(CHECK, BACKUP, REPLACE, VERIFY);
        check(done.result.applied && !done.result.isRollback && !original.exists() && saved.exists()
                && !boot.flow.pending() && done.message().contains("导入已生效"), "forward settings only");
        check(done.message().startsWith("核对暂存 → 备份当前数据 → 替换目录 → 确认结果"), "actual forward steps");
        boot.accept(done);
        check(confirmHealthyStartup(files), "healthy boot");
        File later = write(boot.root, "tome/save/later/game.teag", "later");
        check(stageSavesRollback(files).status == ImportStatus.OK, "stage rollback");
        boot.startup.start(files);
        check(boot.queue.isEmpty() && !retryInterruptedImportRecovery(files).applied && later.exists()
                && importState(files) == ImportState.PENDING, "later restart cannot apply in this process");
        Boot rollback = new Boot(files);
        done = rollback.run(CHECK, REPLACE, VERIFY);
        check(done.result.applied && done.result.isRollback && original.exists() && saved.exists()
                && !later.exists() && done.message().contains("恢复"), "full backup replaces all roots");
        check(!done.message().contains("备份当前数据"), "rollback skips backup");
        rollback.accept(done);
    }

    private static void terminal(File files, boolean commit) throws Exception {
        Boot boot = new Boot(files);
        File blocked;
        if (commit) {
            write(files, "backups/before-import.empty", "empty=true\n");
            write(boot.root, "settings/original", "original");
            check(stageSavesRollback(files).status == ImportStatus.OK, "empty rollback");
            blocked = new File(boot.root, ".pending-import");
        } else {
            write(boot.root, ".rollback-prev.tmp/settings/original", "original");
            write(boot.root, ".import-tx.properties", "state=SWAPPING\ntransaction_id=old\nroots=settings\n"
                    + "originally_present_roots=settings\nrollback=true\n");
            blocked = write(boot.root, ".import-preview.tmp/file", "stale").getParentFile();
        }
        check(blocked.setWritable(false), "deny terminal cleanup");
        try {
            SaveStartup.State failed = commit ? boot.run(CHECK, REPLACE, VERIFY)
                    : boot.run(CHECK, RESTORE, FINALIZE_RECOVERY);
            check(new File(boot.root, "settings/original").exists() != commit, "live result precedes cleanup");
            boot.retry(failed);
        } finally {
            check(blocked.setWritable(true), "restore cleanup");
        }
        if (!commit) {
            File live = new File(boot.root, "settings");
            File hidden = new File(boot.root, "hidden");
            check(live.renameTo(hidden), "hide restored directory during terminal cleanup");
            boot.retry(boot.run(CHECK, FINALIZE_RECOVERY));
            check(new File(boot.root, ".import-tx.properties").isFile() && hidden.renameTo(live),
                    "terminal retry retains marker until restored directory is accessible");
        }
        File sentinel = write(boot.root, "settings/sentinel", "do not swap again");
        SaveStartup.State done = boot.run(CHECK, commit ? FINALIZE_COMMIT : FINALIZE_RECOVERY);
        check(done.result.isRollback && done.result.applied == commit && done.result.clearedAll == commit
                && done.result.status == (commit ? ImportStatus.OK : ImportStatus.RECOVERED)
                && done.message().contains(commit ? "空备份" : "回滚前") && sentinel.exists()
                && !new File(boot.root, ".import-tx.properties").exists(), "accurate cleanup without replay");
        boot.accept(done);
    }

    private static void detach(File files) throws Exception {
        CountDownLatch locked = new CountDownLatch(1);
        CountDownLatch resume = new CountDownLatch(1);
        Boot boot = new Boot(files) {
            @Override void observe() {
                super.observe();
                if (startup.state().phase == REPLACE) {
                    locked.countDown();
                    try {
                        if (!resume.await(5, TimeUnit.SECONDS)) earlyRelease = true;
                    } catch (InterruptedException e) {
                        throw new AssertionError(e);
                    }
                }
            }
        };
        boot.stage();
        boot.startup.start(files);
        Thread worker = new Thread(boot.queue.remove());
        worker.start();
        try {
            check(locked.await(5, TimeUnit.SECONDS), "worker reached swap under the import lock");
            SaveStartup.State current = boot.startup.state();
            boot.startup.start(files);
            check(current.phase == REPLACE && !current.permitsAssets() && !boot.startup.retry(files, current)
                    && !boot.startup.acknowledge(current) && boot.flow.pending() && boot.queue.isEmpty(),
                    "reattach without blocking or scheduling another swap");
        } finally {
            resume.countDown();
            worker.join();
        }
        boot.startup.start(files);
        check(!boot.earlyRelease && boot.queue.isEmpty() && boot.startup.state().result.applied
                && !boot.flow.pending(), "latest snapshot survives missing UI");
        boot.accept(boot.startup.state());
    }

    private static void verifyFailure(File files) throws Exception {
        Boot boot = new Boot(files) {
            @Override void observe() {
                super.observe();
                if (startup.state().phase == VERIFY) {
                    check(new File(root, "settings").renameTo(new File(root, "misplaced")),
                            "inject missing installed directory before commit");
                }
            }
        };
        File local = write(boot.root, "settings/original", "original");
        boot.stage();
        SaveStartup.State done = boot.run(CHECK, BACKUP, REPLACE, VERIFY, RESTORE, FINALIZE_RECOVERY);
        check(!done.result.applied && !done.result.isRollback && done.result.status == ImportStatus.RECOVERED
                && local.isFile() && !boot.flow.pending(), "verification failure restores the original data");
        boot.accept(done);
    }

    private static void committedGate(File files) throws Exception {
        Boot boot = new Boot(files);
        write(boot.root, ".import-tx.properties", "state=COMMITTED\nrollback=false\nneeds_health_marker=true\n");
        write(files, "backups/before-import.empty", "empty=true\n");
        write(files, "backups/.import-unconfirmed", "boot_attempts=1\n");
        SaveStartup.State done = boot.run(CHECK, FINALIZE_COMMIT);
        check(done.notice && done.result.applied && done.rollbackGate && !boot.startup.continued(done),
                "commit notice precedes health gate");
        check(boot.startup.acknowledge(done) && !boot.startup.state().permitsAssets()
                && boot.startup.state().rollbackGate && !boot.startup.continued(done),
                "notice cannot release the health gate");
    }

    private static void uncertainOriginal(File files, String path, boolean unreadable) throws Exception {
        Boot boot = new Boot(files);
        File tx = write(boot.root, ".import-tx.properties", "state=SWAPPING\nroots=profiles,settings\n"
                + "originally_present_roots=profiles,settings\nrollback=true\n");
        File backup = write(files, "backups/before-import.zip", "untouched");
        File previous = write(boot.root, ".rollback-prev.tmp/profiles/original", "original");
        File incoming = write(boot.root, "profiles/incoming", "incoming");
        File problem = null;
        if (path != null) {
            if (unreadable) {
                problem = write(boot.root, path + "/keep", "original").getParentFile();
                check(problem.setReadable(false, false), "deny original directory read");
            } else {
                problem = write(boot.root, path, "wrong type");
            }
        }
        try {
            SaveStartup.State blocked = boot.run(CHECK, RESTORE);
            check(blocked.result.isRollback && !blocked.result.applied && importState(files) == ImportState.RECOVERY,
                    "uncertain original blocks rollback");
            check(previous.isFile() && incoming.isFile() && (problem == null || problem.exists())
                    && new String(Files.readAllBytes(tx.toPath()), StandardCharsets.UTF_8).contains("state=SWAPPING")
                    && new String(Files.readAllBytes(backup.toPath()), StandardCharsets.UTF_8).equals("untouched"),
                    "preflight preserves all roots, transaction and backup");
            boot.retry(blocked);
        } finally {
            if (unreadable) check(problem.setReadable(true), "restore directory read");
        }
        if (!unreadable) {
            if (problem != null) check(problem.delete(), "remove wrong type");
            write(boot.root, ".rollback-prev.tmp/settings/keep", "original");
        }
        SaveStartup.State restored = boot.run(CHECK, RESTORE, FINALIZE_RECOVERY);
        check(restored.result.status == ImportStatus.RECOVERED && restored.result.isRollback
                && new File(boot.root, "settings/keep").isFile() && new File(boot.root, "profiles/original").isFile()
                && !tx.exists() && backup.isFile(), "retry restores only after originals are available");
        boot.accept(restored);
    }

    private static void partialRecovery(File files) throws Exception {
        Boot boot = new Boot(files);
        write(boot.root, ".import-tx.properties", "state=SWAPPING\nroots=profiles,settings\n"
                + "originally_present_roots=profiles,settings\n");
        write(boot.root, ".rollback-prev.tmp/profiles/original", "original");
        File previous = write(boot.root, ".rollback-prev.tmp/settings/keep", "original");
        File incoming = write(boot.root, "settings/incoming", "incoming");
        File blocker = write(boot.root, ".import-failed-incoming.tmp", "block second move");
        SaveStartup.State blocked = boot.run(CHECK, RESTORE);
        File restored = new File(boot.root, "profiles/original");
        check(restored.isFile() && previous.isFile() && incoming.isFile(), "interrupted after first restore");
        boot.retry(blocked);
        check(blocker.delete(), "unblock quarantine");
        SaveStartup.State done = boot.run(CHECK, RESTORE, FINALIZE_RECOVERY);
        check(done.result.status == ImportStatus.RECOVERED && restored.isFile() && !incoming.exists()
                && new File(boot.root, "settings/keep").isFile(), "retry preserves already restored directory");
        boot.accept(done);
    }

    private static void originalScope(File files, String original, boolean live) throws Exception {
        Boot boot = new Boot(files);
        write(boot.root, ".import-tx.properties", "state=SWAPPING\nroots=settings\n"
                + (original == null ? "" : "originally_present_roots=" + original + "\n"));
        File local = new File(boot.root, "settings");
        if (live) check(local.mkdir(), "empty original directory");
        SaveStartup.State done = boot.run(CHECK, RESTORE, FINALIZE_RECOVERY);
        check(done.result.status == ImportStatus.RECOVERED && local.isDirectory() == live,
                "unmoved, absent or legacy original");
        boot.accept(done);
    }

    private static void baseRestart() {
        StartupActivationState state = StartupActivationState.BASE_MISSING;
        check(state.afterBaseImport(false) == state && !state.needsBaseRestart(), "failed install allows selection");
        state = state.afterBaseImport(true);
        check(state.needsBaseRestart() && state == StartupActivationState.BASE_INSTALLED,
                "success survives detachment until first restart attempt");
        state = state.afterRestartAttempt();
        for (int i = 0; i < 3; i++) {
            check(state == StartupActivationState.BASE_RESTART_REQUIRED && state.needsBaseRestart()
                    && state.afterBaseImport(true) == state && state.afterBaseImport(false) == state,
                    "recreated Activity offers manual restart only, even after a duplicate result");
            state = state.afterRestartAttempt();
        }
    }

    private static void unchanged(File file, String expected) throws Exception {
        check(Arrays.equals(Files.readAllBytes(file.toPath()), expected.getBytes(StandardCharsets.UTF_8)),
                "unexpected bytes in " + file.getName());
    }

    private static void settingsScope(File files, String scope, String original, boolean retained, String slot)
            throws Exception {
        Boot boot = new Boot(files);
        File hero = write(boot.root, "tome/save/hero/game.teag", "hero");
        File profile = write(boot.root, "profiles/local", "profile");
        File backup = write(files, "backups/before-import.zip", "backup");
        File saved = retained ? write(boot.root, ".rollback-prev.tmp/settings/old", "old") : null;
        File incoming = write(boot.root, "settings/new", "new");
        String header = "state=SWAPPING\ntransaction_id=partial\nrollback=false\n";
        String task = "transaction_id=partial\nrollback=false\nclear_all=false\nfile_count=1\nroots=settings\n";
        File ready = slot == null ? null : write(boot.root, slot + "/.ready", task);
        String broken = header + scope + "originally_present_roots=" + original + "\n";
        File tx = write(boot.root, ".import-tx.properties", broken);
        ImportApplyResult failed = applyPendingSavesImportOnStartup(files);
        check(failed.status == ImportStatus.IO_ERROR && hero.isFile() && profile.isFile(),
                "unsafe scope: " + failed.status + " hero=" + hero.exists() + " profile=" + profile.exists());
        check(!failed.applied && importState(files) == ImportState.RECOVERY
                && !new File(boot.root, ".import-failed-incoming.tmp").exists(), "block before any move");
        unchanged(tx, broken);
        unchanged(incoming, "new");
        unchanged(hero, "hero");
        unchanged(profile, "profile");
        unchanged(backup, "backup");
        if (saved != null) unchanged(saved, "old");
        if (ready != null) unchanged(ready, task);
        write(boot.root, tx.getName(), header + "roots=settings\noriginally_present_roots="
                + (retained ? "settings" : "") + "\n");
        check(applyPendingSavesImportOnStartup(files).status == ImportStatus.IO_ERROR, "explicit retry required");
        check(retryInterruptedImportRecovery(files).status == ImportStatus.RECOVERED, "retry repaired scope");
        check(!tx.exists() && !incoming.exists() && importState(files) == ImportState.NONE, "only settings recovered");
        if (retained) unchanged(new File(boot.root, "settings/old"), "old");
        else check(!new File(boot.root, "settings").exists(), "settings originally absent");
        unchanged(hero, "hero");
        unchanged(profile, "profile");
        unchanged(backup, "backup");
    }

    private static void recoveryScopes(File base) throws Exception {
        int index = 0;
        for (String scope : new String[]{"", "roots=\n", "roots=other\n", "roots=settings,\n",
                "roots=settings,tome/sa\n", "roots=settings,settings\n", "roots=settings\nroots=settings,profiles\n"}) {
            settingsScope(new File(base, "broken-" + index++), scope, "settings", true, null);
            settingsScope(new File(base, "empty-" + index++), scope, "", false, null);
        }
        settingsScope(new File(base, "not-subset"), "roots=settings\n", "settings,profiles", true, null);
        settingsScope(new File(base, "duplicate-original"), "roots=settings\n", "settings,settings", true, null);
        settingsScope(new File(base, "outside-target"), "roots=profiles\n", "", true, null);
        settingsScope(new File(base, "unexpected-copy"), "roots=settings\n", "", true, null);
        settingsScope(new File(base, "same-id"), "roots=settings,profiles,tome/save\n", "settings", true,
                ".pending-import");
        settingsScope(new File(base, "old-slot"), "roots=profiles\n", "", false, ".pending-import.old.tmp");
        settingsScope(new File(base, "missing-with-ready"), "", "settings", true, ".pending-import");

        Boot legacy = new Boot(new File(base, "legacy-retained"));
        File hero = write(legacy.root, "tome/save/hero/game.teag", "hero");
        File profile = write(legacy.root, "profiles/local", "profile");
        write(legacy.root, ".rollback-prev.tmp/settings/old", "old");
        write(legacy.root, "settings/new", "new");
        write(legacy.root, ".import-tx.properties", "state=SWAPPING\n");
        SaveStartup.State done = legacy.run(CHECK, RESTORE, FINALIZE_RECOVERY);
        check(done.result.status == ImportStatus.RECOVERED, "legacy recovery uses retained roots only");
        unchanged(hero, "hero");
        unchanged(profile, "profile");
        unchanged(new File(legacy.root, "settings/old"), "old");

        Boot shortened = new Boot(new File(base, "shortened"));
        File copy = write(shortened.root, ".rollback-prev.tmp/settings/old", "old");
        File newProfile = write(shortened.root, "profiles/new", "incoming");
        String header = "state=SWAPPING\ntransaction_id=short\nrollback=false\noriginally_present_roots=settings\n";
        write(shortened.root, ".import-tx.properties", header + "roots=settings\n");
        write(shortened.root, ".pending-import/.ready", "transaction_id=short\nrollback=false\nroots=profiles,settings\n");
        shortened.retry(shortened.run(CHECK, RESTORE));
        unchanged(copy, "old");
        unchanged(newProfile, "incoming");
        write(shortened.root, ".import-tx.properties", header + "roots=settings,profiles\n");
        done = shortened.run(CHECK, RESTORE, FINALIZE_RECOVERY);
        check(done.result.status == ImportStatus.RECOVERED && !newProfile.exists(), "retry after scope repair");
        unchanged(new File(shortened.root, "settings/old"), "old");

        Boot unrelated = new Boot(new File(base, "different-id"));
        File extra = write(unrelated.root, ".rollback-prev.tmp/tome/extra", "unknown");
        File oldSettings = write(unrelated.root, ".rollback-prev.tmp/settings/old", "old");
        File liveHero = write(unrelated.root, "tome/save/hero/game.teag", "hero");
        String newer = "transaction_id=newer\nrollback=false\nroots=tome/save\n";
        File newerMarker = write(unrelated.root, ".pending-import/.ready", newer);
        write(unrelated.root, ".import-tx.properties", header + "roots=settings\n");
        unrelated.retry(unrelated.run(CHECK, RESTORE));
        unchanged(oldSettings, "old");
        unchanged(extra, "unknown");
        check(extra.renameTo(new File(unrelated.files, "rescued")), "remove unregistered copy from cleanup scope");
        done = unrelated.run(CHECK, RESTORE, FINALIZE_RECOVERY);
        check(done.result.status == ImportStatus.RECOVERED && importState(unrelated.files) == ImportState.PENDING,
                "different transaction cannot widen recovery or be consumed by cleanup");
        unchanged(newerMarker, newer);
        unchanged(liveHero, "hero");
        unchanged(new File(unrelated.root, "settings/old"), "old");

        Boot rollback = new Boot(new File(base, "partial-backup"));
        write(rollback.root, ".pending-import/.ready", "transaction_id=rb\nrollback=true\nroots=settings\n");
        write(rollback.root, ".import-tx.properties", "state=SWAPPING\ntransaction_id=rb\nrollback=true\n"
                + "roots=tome/save,profiles,settings\noriginally_present_roots=profiles\n");
        write(rollback.root, ".rollback-prev.tmp/profiles/original", "original");
        write(rollback.root, "settings/incoming", "incoming");
        done = rollback.run(CHECK, RESTORE, FINALIZE_RECOVERY);
        check(done.result.isRollback && done.result.status == ImportStatus.RECOVERED
                && !new File(rollback.root, "settings").exists(), "rollback scope includes absent backup roots");
        unchanged(new File(rollback.root, "profiles/original"), "original");
    }

    private static void blockedWithEvidence(Boot boot, File... evidence) throws Exception {
        List<byte[]> before = new ArrayList<>();
        for (File file : evidence) before.add(Files.readAllBytes(file.toPath()));
        for (int i = 0; i < 3; i++) {
            if (i == 2) resetStartupImportStateForTest();
            ImportApplyResult result = applyPendingSavesImportOnStartup(boot.files);
            check(result.status == ImportStatus.IO_ERROR && !result.applied
                    && importState(boot.files) == ImportState.RECOVERY, "ambiguous evidence blocks startup");
            for (int index = 0; index < evidence.length; index++) {
                check(Arrays.equals(before.get(index), Files.readAllBytes(evidence[index].toPath())),
                        "preserve " + evidence[index].getName());
            }
        }
    }

    private static void interruptedEvidence(File base) throws Exception {
        int index = 0;
        for (String damage : new String[]{"", "state=COMMITTED", "state=RECOVERED", "state=SWAPPING",
                "transaction_id=other", "rollback=true", "clear_all=true", "needs_health_marker=false\nneeds_health_marker=false",
                "state=UNKNOWN", "roots=settings", "originally_present_roots=settings", "bad=\\uZZZZ"}) {
            Boot boot = new Boot(new File(base, "evidence-" + index++));
            boot.stage();
            File ready = new File(boot.root, ".pending-import/.ready");
            java.util.Properties props = new java.util.Properties();
            try (java.io.Reader reader = Files.newBufferedReader(ready.toPath())) {
                props.load(reader);
            }
            String header = "state=SWAPPING\ntransaction_id=" + props.getProperty("transaction_id")
                    + "\nroots=settings\nrollback=false\nclear_all=false\noriginally_present_roots=";
            File original = write(boot.root, (damage.isEmpty() ? "" : ".rollback-prev.tmp/") + "settings/local", "original");
            File backup = write(boot.files, "backups/before-import.zip", "backup");
            File tx = write(boot.root, ".import-tx.properties", header + "\n" + damage + "\n");
            blockedWithEvidence(boot, tx, original, ready, new File(boot.root, ".pending-import/settings/new"), backup);
            write(boot.root, tx.getName(), header + "settings\n");
            check(retryInterruptedImportRecovery(boot.files).status == ImportStatus.RECOVERED, "repair transaction");
            unchanged(new File(boot.root, "settings/local"), "original");
            unchanged(backup, "backup");
            check(!tx.exists() && !ready.exists(), "finish only after repair");
        }
    }

    private static void rollbackEvidence(File base, boolean clear) throws Exception {
        Boot boot = new Boot(base);
        String roots = "tome/save,profiles,settings";
        String flags = "transaction_id=restore\nrollback=true\nclear_all=" + clear + "\n";
        File ready = write(boot.root, ".pending-import.old.tmp/.ready", flags + "roots="
                + (clear ? roots : "settings") + "\nfile_count=" + (clear ? 0 : 1) + "\n");
        String header = "state=SWAPPING\n" + flags + "roots=" + roots + "\noriginally_present_roots=";
        File tx = write(boot.root, ".import-tx.properties", header + "\n");
        File hero = write(boot.root, "tome/save/hero/game.teag", "hero");
        File health = write(boot.files, "backups/.import-unconfirmed", "boot_attempts=1\n");
        if (!clear) write(boot.root, "settings/new", "installed");
        blockedWithEvidence(boot, tx, ready, hero, health);
        write(boot.root, tx.getName(), header + "tome/save\n");
        ImportApplyResult result = retryInterruptedImportRecovery(boot.files);
        check(result.status == ImportStatus.RECOVERED && result.isRollback && !ready.exists()
                && !new File(boot.root, "settings/new").exists(), "rollback cannot introduce omitted roots");
        unchanged(hero, "hero");
        unchanged(health, "boot_attempts=1\n");
    }

    private static void terminalEvidence(File base) throws Exception {
        Boot boot = new Boot(base);
        String flags = "transaction_id=done\nrollback=true\nclear_all=false\n";
        String committed = "state=COMMITTED\n" + flags + "roots=tome/save,profiles,settings\noriginally_present_roots=settings\n";
        File tx = write(boot.root, ".import-tx.properties", committed);
        File previous = write(boot.root, ".rollback-prev.tmp/settings/original", "original");
        File health = write(boot.files, "backups/.import-unconfirmed", "boot_attempts=1\n");
        File newer = write(boot.root, ".pending-import/.ready", "transaction_id=next\nrollback=false\nroots=profiles\n");
        File payload = write(boot.root, ".pending-import/profiles/later", "later");
        String metadata = flags + "roots=settings\nfile_count=1\n";
        File ready = write(boot.root, ".pending-import.old.tmp/.ready", metadata);
        File staged = write(boot.root, ".pending-import.old.tmp/settings/new", "installed");
        blockedWithEvidence(boot, tx, previous, ready, staged, health, newer, payload);
        File live = new File(boot.root, "settings");
        check(staged.getParentFile().renameTo(live), "finish incoming move");
        File installed = new File(live, "new");
        for (String bad : new String[]{"state=SWAPPING\n" + committed, committed + "state=COMMITTED\n",
                committed + "transaction_id=next\n", committed + "rollback=false\n", committed + "clear_all=true\n",
                committed + "needs_health_marker=true\n", "state=RECOVERED\n" + flags, "state=unknown\n" + flags}) {
            write(boot.root, tx.getName(), bad);
            blockedWithEvidence(boot, tx, previous, ready, installed, health, newer, payload);
        }
        write(boot.root, tx.getName(), committed);
        for (String bad : new String[]{metadata + "transaction_id=next\n", metadata + "file_count=0\n",
                metadata + "clear_all=true\n", flags + "roots=invalid\n", flags + "file_count=1\n", "bad=\\uZZZZ"}) {
            write(boot.root, ".pending-import.old.tmp/.ready", bad);
            blockedWithEvidence(boot, tx, previous, ready, installed, health, newer, payload);
        }
        write(boot.root, ".pending-import.old.tmp/.ready", metadata);
        ImportApplyResult result = retryInterruptedImportRecovery(boot.files);
        check(result.applied && result.isRollback && !health.exists() && !previous.exists()
                && !tx.exists() && !ready.exists() && newer.exists(), "finish verified commit only");
        unchanged(installed, "installed");
        unchanged(payload, "later");
        unchanged(newer, "transaction_id=next\nrollback=false\nroots=profiles\n");
    }

    private static void partialEvidence(File base) throws Exception {
        Boot boot = new Boot(base);
        String flags = "transaction_id=partial\nrollback=false\nroots=settings,profiles\n";
        File tx = write(boot.root, ".import-tx.properties", "state=SWAPPING\n" + flags
                + "originally_present_roots=settings,profiles\n");
        File ready = write(boot.root, ".pending-import/.ready", flags + "file_count=2\n");
        File first = write(boot.root, "settings/original", "already restored");
        File failed = write(boot.root, ".import-failed-incoming.tmp/settings/new", "removed incoming");
        File saved = write(boot.root, ".rollback-prev.tmp/profiles/original", "awaiting restore");
        File staged = write(boot.root, ".pending-import/profiles/new", "still staged");
        File conflict = write(boot.root, "profiles/local", "uncertain");
        blockedWithEvidence(boot, tx, ready, first, failed, saved, staged, conflict);
        check(conflict.getParentFile().renameTo(new File(base, "rescued")), "resolve unexpected live copy");
        File duplicate = write(boot.root, ".import-failed-incoming.tmp/profiles/new", "conflicting quarantine");
        blockedWithEvidence(boot, tx, ready, first, failed, saved, staged, duplicate);
        check(duplicate.getParentFile().renameTo(new File(base, "duplicate")), "resolve duplicate quarantine");
        check(retryInterruptedImportRecovery(base).status == ImportStatus.RECOVERED, "resume partial recovery");
        unchanged(first, "already restored");
        unchanged(new File(boot.root, "profiles/original"), "awaiting restore");
        check(!tx.exists() && !ready.exists() && !failed.exists(), "clean up after partial recovery");
    }

    public static void main(String[] args) throws Exception {
        File base = Files.createTempDirectory("startup-").toFile();
        interruptedEvidence(base);
        rollbackEvidence(new File(base, "omitted"), false);
        rollbackEvidence(new File(base, "clear"), true);
        terminalEvidence(new File(base, "terminal-evidence"));
        partialEvidence(new File(base, "partial-evidence"));
        recoveryScopes(base);
        baseRestart();
        uncertainOriginal(new File(base, "missing"), null, false);
        for (boolean unreadable : new boolean[]{true, false}) {
            uncertainOriginal(new File(base, "live-" + unreadable), "settings", unreadable);
            uncertainOriginal(new File(base, "previous-" + unreadable), ".rollback-prev.tmp/settings", unreadable);
        }
        partialRecovery(new File(base, "partial"));
        originalScope(new File(base, "unmoved"), "settings", true);
        originalScope(new File(base, "legacy"), null, false);
        originalScope(new File(base, "absent"), "", false);
        Boot clean = new Boot(new File(base, "clean"));
        SaveStartup.State idle = clean.run(CHECK);
        check(idle.permitsAssets() && idle.message().isEmpty(), "no notice for no task");
        check(previewImport(clean.files, incoming()).status == ImportStatus.OK, "later preview");
        clean.startup.start(clean.files);
        check(clean.queue.isEmpty() && importState(clean.files) == ImportState.PREVIEW, "preview survives resume");
        check(new Boot(clean.files).run(CHECK).permitsAssets() && importState(clean.files) == ImportState.NONE,
                "cold start discards preview");
        normal(new File(base, "normal"));
        detach(new File(base, "detach"));
        verifyFailure(new File(base, "verify"));
        committedGate(new File(base, "committed-gate"));
        terminal(new File(base, "committed"), true);
        terminal(new File(base, "recovered"), false);
        Boot gate = new Boot(new File(base, "health"));
        write(gate.files, "backups/before-import.empty", "empty=true\n");
        File marker = write(gate.files, "backups/.import-unconfirmed", "boot_attempts=1\n");
        SaveStartup.State blocked = gate.run(CHECK);
        check(blocked.rollbackGate && !blocked.permitsAssets() && !gate.startup.acknowledge(blocked)
                && new String(Files.readAllBytes(marker.toPath()), StandardCharsets.UTF_8).contains("boot_attempts=2"),
                "health gate counted once");
        check(confirmHealthyStartup(gate.files) && gate.startup.continued(blocked)
                && !gate.startup.continued(blocked) && gate.startup.state().permitsAssets(), "explicit continue");
        Boot backup = new Boot(new File(base, "backup"));
        backup.stage();
        write(backup.files, "backups", "blocked");
        SaveStartup.State stopped = backup.run(CHECK, BACKUP);
        check(stopped.result.status == ImportStatus.BACKUP_FAILED && stopped.message().contains("空间")
                && stopped.message().contains("重新选包") && !backup.flow.pending(), "backup stopped");
        backup.accept(stopped);
        Boot invalid = new Boot(new File(base, "invalid"));
        write(invalid.root, ".pending-import/broken", "missing marker");
        SaveStartup.State corrupt = invalid.run(CHECK);
        check(corrupt.result.status == ImportStatus.INVALID_ENTRIES && corrupt.message().contains("重新选包"),
                "invalid task");
        invalid.accept(corrupt);
        System.out.println("android_save_startup_host_test PASS " + checks);
    }
}
