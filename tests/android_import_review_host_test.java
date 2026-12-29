package org.te4.tome4;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.Collections;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

import static org.te4.tome4.DiagnosticLogManager.*;

/** Compile with the current DiagnosticLogManager and SaveRoster sources, then run on the host JVM. */
public class android_import_review_host_test {
    private static int checks;

    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
        checks++;
    }

    private interface Action { void run() throws IOException; }

    private static void refused(Action action, String message) throws IOException {
        try {
            action.run();
        } catch (IOException expected) {
            checks++;
            return;
        }
        throw new AssertionError(message);
    }

    private static byte[] zip(String... pairs) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(out)) {
            for (int i = 0; i < pairs.length; i += 2) {
                zip.putNextEntry(new ZipEntry(pairs[i]));
                zip.write(pairs[i + 1].getBytes(StandardCharsets.UTF_8));
                zip.closeEntry();
            }
        }
        return out.toByteArray();
    }

    private static File write(File root, String path, String text) throws IOException {
        File file = new File(root, path);
        Files.createDirectories(file.getParentFile().toPath());
        Files.write(file.toPath(), text.getBytes(StandardCharsets.UTF_8));
        return file;
    }

    private static String desc(String name) {
        return "module = \"tome\"\nmodule_version = {1,7,6}\naddons = {'items', 'ui'}\n"
                + "name = \"" + name + "\"\nshort_name = \"slot\"\ntimestamp = 1770000000\n"
                + "loadable = true\ncheat = false\ndescription = \"level 1\\\nCampaign: main\"\n";
    }

    private static ImportReview preview(File files, byte[] data) throws IOException {
        check(previewImport(files, new ByteArrayInputStream(data)).status == ImportStatus.OK, "preview");
        check(importState(files) == ImportState.PREVIEW, "preview state");
        return reviewImport(files);
    }

    private static void run(File files) throws Exception {
        File root = new File(files, ".t-engine/4.0");
        File pending = new File(root, ".pending-import");
        File old = new File(root, ".pending-import.old.tmp");
        File live = write(root, "tome/save/slot/desc.lua", desc("莱恩"));
        write(root, "tome/save/slot/game.teag", "local");
        write(root, "tome/save/slot.quickbirth", "aux");
        byte[] hero = zip(".t-engine/4.0/tome/save/slot/desc.lua", desc("诺亚"),
                "tome/save/slot/game.teag", "one");
        byte[] settings = zip("settings/one.cfg", "abc");
        File source = new File(files, "source.zip");
        Files.write(source.toPath(), hero);
        check(previewImport(files, new ByteArrayInputStream(Arrays.copyOf(hero, 30))).status
                == ImportStatus.INVALID_ARCHIVE, "truncated");
        check(previewImport(files, new ByteArrayInputStream(zip("../bad", "x"))).status
                == ImportStatus.INVALID_ENTRIES, "bad entry");
        String[] overLimit = new String[2 * 5001];
        for (int i = 0; i < overLimit.length; i += 2) {
            overLimit[i] = "settings/" + i;
            overLimit[i + 1] = "";
        }
        check(previewImport(files, new ByteArrayInputStream(zip(overLimit))).status
                == ImportStatus.LIMIT_EXCEEDED, "production entry limit");
        check(importState(files) == ImportState.NONE, "failed validation leaves nothing");
        ImportReview candidates = preview(files, zip(
                "tome/save/slot/desc.lua", desc("诺亚"), "tome/save/slot/game.teag", "one",
                "tome/save/orphan/desc.lua", desc("Orphan"),
                "tome/save/empty/desc.lua", desc("Empty"), "tome/save/empty/game.teag", "",
                "tome/save/dead/desc.lua", desc("Dead").replace("loadable = true", "loadable = false"),
                "tome/save/dead/game.teag", "dead"));
        check(!candidates.incoming.complete && candidates.incoming.names.equals(Collections.singletonList("诺亚")),
                "only an archived loadable candidate is reliable");
        discardPreview(files, candidates);
        ImportReview a = preview(files, hero);
        check(a.current.complete && a.current.names.equals(Collections.singletonList("莱恩")), "local name");
        check(a.incoming.complete && a.afterRestart().names.equals(Collections.singletonList("诺亚")), "ZIP name");
        check(a.fileCount == 2 && a.replacedRoots.equals(Collections.singletonList("tome/save"))
                && a.preservedRoots.equals(Arrays.asList("profiles", "settings")), "hero scope");
        check(!pending.exists(), "not published");
        refused(() -> previewRollback(files), "preview already reserved");
        refused(() -> undoPendingImport(files, a), "preview is not pending");
        discardPreview(files, a);
        refused(() -> confirmImport(files, a), "discarded");
        ImportReview b = preview(files, settings);
        check(b.afterRestart() == b.current && b.incoming.names.isEmpty()
                && b.replacedRoots.equals(Collections.singletonList("settings")), "settings preserve saves");
        resetStartupImportStateForTest();
        check(!applyPendingSavesImportOnStartup(files).applied && importState(files) == ImportState.NONE,
                "abandoned preview cleaned on cold start");
        ImportReview c = preview(files, settings);
        refused(() -> confirmImport(files, b), "stale preview");
        File payload = write(root, ".import-preview.tmp/settings/one.cfg", "xyz");
        refused(() -> confirmImport(files, c), "same size payload changed");
        Files.write(payload.toPath(), "abc".getBytes(StandardCharsets.UTF_8));
        confirmImport(files, c);
        refused(() -> confirmImport(files, c), "duplicate confirmation");
        refused(() -> undoPendingImport(files, c), "preview cannot authorize undo");
        refused(() -> previewImport(files, new ByteArrayInputStream(hero)), "pending collision");
        check(stageSavesArchiveImport(root, new ByteArrayInputStream(hero), false).status == ImportStatus.IO_ERROR,
                "legacy staging cannot replace pending");
        check(!applyPendingSavesImportOnStartup(files).applied, "activity recreation does not apply");
        ImportReview staged = reviewImport(files);
        check(staged.state == ImportState.PENDING && staged.transactionId.equals(c.transactionId), "persistent ID");
        File tx = write(root, ".import-tx.properties", "state=SWAPPING\n");
        check(importState(files) == ImportState.RECOVERY, "recovery first");
        refused(() -> undoPendingImport(files, staged), "already started");
        refused(() -> reviewImport(files), "cannot review active swap");
        Files.delete(tx.toPath());
        File marker = write(files, "backups/.import-unconfirmed", "boot_attempts=2\n");
        refused(() -> undoPendingImport(files, staged), "health gate");
        Files.delete(marker.toPath());
        check(root.setWritable(false), "lock parent");
        try {
            refused(() -> undoPendingImport(files, staged), "rename failure");
            check(reviewImport(files).transactionId.equals(staged.transactionId), "pending survives failure");
        } finally {
            check(root.setWritable(true), "unlock parent");
        }
        undoPendingImport(files, staged);
        refused(() -> undoPendingImport(files, staged), "duplicate undo");
        check(live.isFile() && Arrays.equals(hero, Files.readAllBytes(source.toPath())), "source and live intact");

        String longName = String.join("", Collections.nCopies(200, "界"));
        byte[] mixed = zip("tome/save/slot/desc.lua", desc("A\\\"B"), "tome/save/slot/game.teag", "g",
                "tome/save/long/desc.lua", desc(longName), "tome/save/long/game.teag", "g",
                "tome/save/missing/game.teag", "g", "tome/save/bad/game.teag", "g",
                "tome/save/huge/game.teag", "g",
                "tome/save/bad/desc.lua", desc("fake") + "name = evil()\n",
                "tome/save/huge/desc.lua", desc(String.join("", Collections.nCopies(400, longName))),
                "profiles/offline/a", "profile", "settings/cfg", "s");
        ImportReview mix = preview(files, mixed);
        check(!mix.incoming.complete && mix.incoming.names.equals(Collections.singletonList("A\"B")),
                "bounded partial roster without execution or folder guesses");
        check(mix.preservedRoots.isEmpty() && mix.fileCount == 11, "mixed scope");
        confirmImport(files, mix);
        refused(() -> undoPendingImport(files, staged), "stale pending");
        undoPendingImport(files, reviewImport(files));

        check(stageSavesArchiveImport(root, new ByteArrayInputStream(hero), false).status == ImportStatus.OK,
                "legacy stage");
        ImportReview legacy = reviewImport(files);
        Files.move(pending.toPath(), old.toPath());
        check(reviewImport(files).transactionId.equals(legacy.transactionId), "orphan old task");
        refused(() -> previewImport(files, new ByteArrayInputStream(settings)), "old reserves slot");
        undoPendingImport(files, legacy);
        check(!applyPendingSavesImportInternal(files).applied && !old.exists(), "no resurrection");

        confirmImport(files, preview(files, settings));
        ImportReview intact = reviewImport(files);
        write(pending, "settings/one.cfg", "xyz");
        refused(() -> undoPendingImport(files, intact), "cannot undo a changed task");
        check(applyPendingSavesImportInternal(files).status == ImportStatus.INVALID_ENTRIES
                && !hasImportBackup(files) && live.isFile(), "changed task rejected before backup");
        check(importState(files) == ImportState.NONE, "invalid task does not block reselection");

        File backup = new File(files, "backups/before-import.zip");
        Files.write(backup.toPath(), Arrays.copyOf(settings, 30));
        check(previewRollback(files).status == ImportStatus.INVALID_ARCHIVE && !pending.exists(),
                "damaged backup not published");
        Files.write(backup.toPath(), settings);
        check(previewRollback(files).status == ImportStatus.OK, "partial backup");
        ImportReview rollback = reviewImport(files);
        check(rollback.isRollback && rollback.incomingRoots.equals(Collections.singletonList("settings"))
                && rollback.replacedRoots.size() == 3 && rollback.afterRestart().names.isEmpty()
                && rollback.fileCount == 1, "partial rollback clears absent roots");
        check(root.setWritable(false), "block publication");
        try {
            refused(() -> confirmImport(files, rollback), "atomic rollback publish failure");
            check(!pending.exists() && reviewImport(files).transactionId.equals(rollback.transactionId),
                    "failed publication leaves preview retryable");
        } finally {
            check(root.setWritable(true), "allow publication");
        }
        confirmImport(files, rollback);
        check(reviewImport(files).isRollback && reviewImport(files).preservedRoots.isEmpty(), "persistent scope");
        undoPendingImport(files, reviewImport(files));
        check(live.isFile() && Arrays.equals(settings, Files.readAllBytes(backup.toPath())), "backup intact");
        File profile = write(root, "profiles/offline/a", "newer");
        check(previewRollback(files).status == ImportStatus.OK, "second partial rollback");
        confirmImport(files, reviewImport(files));
        check(applyPendingSavesImportInternal(files).applied && !live.exists() && !profile.exists()
                && new File(root, "settings/one.cfg").isFile()
                && Arrays.equals(settings, Files.readAllBytes(backup.toPath())), "partial rollback matches review");
        write(root, "tome/save/slot/desc.lua", desc("莱恩"));
        Files.delete(backup.toPath());
        File empty = write(files, "backups/before-import.empty", "empty=true\n");
        check(previewRollback(files).status == ImportStatus.OK, "empty backup");
        ImportReview clear = reviewImport(files);
        check(!clear.current.complete && clear.current.names.isEmpty(),
                "orphan live description is not a reliable name");
        check(clear.fileCount == 0 && clear.incomingRoots.isEmpty() && clear.replacedRoots.size() == 3,
                "clear all review");
        Files.write(backup.toPath(), settings);
        refused(() -> confirmImport(files, clear), "ambiguous backup");
        Files.delete(backup.toPath());
        confirmImport(files, clear);
        ImportReview committed = reviewImport(files);
        check(applyPendingSavesImportInternal(files).clearedAll && empty.isFile() && !live.exists(), "empty apply");
        refused(() -> undoPendingImport(files, committed), "cannot undo applied rollback");

        confirmImport(files, preview(files, hero));
        resetStartupImportStateForTest();
        check(applyPendingSavesImportOnStartup(files).applied && live.isFile(), "confirmed cold start");
        check(stageSavesRollback(files).status == ImportStatus.OK, "legacy gate rollback");
        refused(() -> reviewImport(files), "forced rollback cannot be withdrawn");
        check(applyPendingSavesImportInternal(files).clearedAll && !live.exists(), "forced rollback applied");

        check(stageSavesRollback(files).status == ImportStatus.OK, "old empty rollback");
        ImportReview first = reviewImport(files);
        check(stageSavesRollback(files).status == ImportStatus.IO_ERROR
                && first.transactionId.equals(reviewImport(files).transactionId), "old rollback preserved");
        write(old, ".ready", "transaction_id=obsolete\n");
        refused(() -> undoPendingImport(files, first), "dual pending requires recovery");
        check(pending.isDirectory() && old.isDirectory(), "ambiguous undo changes neither tree");
        check(applyPendingSavesImportInternal(files).clearedAll && !old.exists(), "legacy swap finalized once");
        check(!applyPendingSavesImportInternal(files).applied, "no legacy replay");
    }

    private static void incomplete(File files, boolean orphan, boolean blockCleanup) throws Exception {
        resetStartupImportStateForTest();
        File root = new File(files, ".t-engine/4.0");
        File pending = new File(root, ".pending-import");
        File old = new File(root, ".pending-import.old.tmp");
        File broken = orphan ? old : pending;
        File local = write(root, "settings/keep", "local");
        write(broken, "settings/data", "never apply");
        if (!orphan) {
            write(old, "settings/data", "stale");
            write(old, ".ready", "transaction_id=old\nrollback=false\nclear_all=false\nfile_count=1\nroots=settings\n");
        }
        if (blockCleanup) check(broken.setWritable(false), "block invalid tree deletion");
        ImportApplyResult result = applyPendingSavesImportOnStartup(files);
        if (blockCleanup) {
            File quarantined = new File(root, ".import-invalid.tmp");
            check(quarantined.setWritable(true), "restore quarantined directory");
            check(result.status == ImportStatus.IO_ERROR && !pending.exists() && !old.exists(),
                    "cleanup failure blocks startup without a replayable task");
            result = retryInterruptedImportRecovery(files);
        }
        check(result.status == ImportStatus.INVALID_ENTRIES && !result.applied
                && result.errorMessage.contains("Select the archive again"), "missing marker reported");
        check(importState(files) == ImportState.NONE && local.isFile() && !hasImportBackup(files),
                "quarantine freed slot without touching live data");
        resetStartupImportStateForTest();
        check(applyPendingSavesImportOnStartup(files).status == ImportStatus.OK && !old.exists()
                && !pending.exists() && local.isFile(), "no stale task on next launch");
        discardPreview(files, preview(files, zip("settings/reselected", "ok")));
    }

    private static void unreadable(File files, String path, boolean legacy, boolean orphan) throws Exception {
        resetStartupImportStateForTest();
        File root = new File(files, ".t-engine/4.0");
        File pending = new File(root, ".pending-import");
        File local = write(root, "settings/keep", "local");
        File backup = write(files, "backups/before-import.zip", "original");
        byte[] data = zip("settings/new", "incoming");
        if (legacy) {
            check(stageSavesArchiveImport(root, new ByteArrayInputStream(data), false).status == ImportStatus.OK,
                    "legacy fixture");
        } else {
            confirmImport(files, preview(files, data));
        }
        byte[] marker = Files.readAllBytes(new File(pending, ".ready").toPath());
        File task = orphan ? new File(root, ".pending-import.old.tmp") : pending;
        if (orphan) Files.move(pending.toPath(), task.toPath());
        File blocked = path.equals("root") ? root : path.equals(".") ? task : new File(task, path);
        boolean metadata = path.equals("root") || path.equals(".");
        check(metadata ? blocked.setExecutable(false, false) : blocked.setReadable(false, false),
                "deny access to " + path);
        try {
            check(applyPendingSavesImportOnStartup(files).status == ImportStatus.IO_ERROR,
                    "access failure must be retryable: " + path);
            check(importState(files) == ImportState.RECOVERY, "startup remains blocked");
        } finally {
            File restored = orphan && pending.exists() ? new File(pending, path) : blocked;
            check(metadata ? restored.setExecutable(true) : restored.setReadable(true), "restore access");
        }
        File preserved = pending.exists() ? pending : task;
        check(Arrays.equals(marker, Files.readAllBytes(new File(preserved, ".ready").toPath()))
                && new File(preserved, "settings/new").isFile() && local.isFile()
                && !new File(root, ".import-tx.properties").exists()
                && Arrays.equals(Files.readAllBytes(backup.toPath()), "original".getBytes(StandardCharsets.UTF_8)),
                "I/O failure preserved the same task, live data and backup");
        check(retryInterruptedImportRecovery(files).applied && !local.exists()
                && new File(root, "settings/new").isFile(), "retry applies once");
        resetStartupImportStateForTest();
        check(!applyPendingSavesImportOnStartup(files).applied, "no replay after retry");
    }

    private static void terminalReadFailure(File files) throws Exception {
        resetStartupImportStateForTest();
        File root = new File(files, ".t-engine/4.0");
        confirmImport(files, preview(files, zip("settings/new", "incoming")));
        File marker = new File(root, ".pending-import/.ready");
        File tx = write(root, ".import-tx.properties", "state=COMMITTED\ntransaction_id=previous\nrollback=false\n");
        for (File blocked : new File[]{tx, marker}) {
            check(blocked.setReadable(false, false), "deny transaction metadata access");
            try {
                check(retryInterruptedImportRecovery(files).status == ImportStatus.IO_ERROR
                        && tx.isFile() && marker.isFile(), "terminal recovery preserves unreadable identities");
            } finally {
                check(blocked.setReadable(true), "restore transaction metadata");
            }
        }
        ImportApplyResult result = retryInterruptedImportRecovery(files);
        check(result.status == ImportStatus.OK && result.applied && !result.isRollback && !tx.exists()
                && marker.isFile(), "finish only previous transaction");
        resetStartupImportStateForTest();
        check(applyPendingSavesImportOnStartup(files).applied, "preserved newer task applies next launch");
    }

    private static void backupRetirement(File files, boolean denyRename) throws Exception {
        resetStartupImportStateForTest();
        File root = new File(files, ".t-engine/4.0");
        File local = write(root, "settings/keep", "local");
        File pending = new File(root, ".pending-import");
        File old = new File(root, ".pending-import.old.tmp");
        confirmImport(files, preview(files, zip("settings/new", "incoming")));
        File blocker = write(files, "backups", "block backup");
        if (denyRename) {
            check(root.setWritable(false), "deny retirement rename");
            try {
                ImportApplyResult result = applyPendingSavesImportOnStartup(files);
                check(result.status == ImportStatus.IO_ERROR && !result.applied
                        && importState(files) == ImportState.RECOVERY, "backup and retirement failure block startup");
                check(new File(pending, ".ready").isFile() && new File(pending, "settings/new").isFile()
                        && local.isFile() && !new File(root, ".import-tx.properties").exists(),
                        "failed retirement leaves complete task and live data intact");
            } finally {
                check(root.setWritable(true), "restore parent permission");
            }
            check(applyPendingSavesImportOnStartup(files).status == ImportStatus.IO_ERROR, "explicit retry required");
        } else {
            write(old, ".ready", "transaction_id=old\nrollback=false\nclear_all=false\nfile_count=1\nroots=settings\n");
            write(old, "settings/old", "obsolete");
        }

        // A read-only task can be renamed but cannot be recursively removed in place.
        check(pending.setWritable(false), "deny pending content deletion");
        File retired = new File(root, ".import-retired.tmp");
        try {
            ImportApplyResult result = denyRename ? retryInterruptedImportRecovery(files)
                    : applyPendingSavesImportOnStartup(files);
            check(result.status == ImportStatus.BACKUP_FAILED && !result.applied && local.isFile(),
                    "backup failure reported only after retirement");
            check(!pending.exists() && !old.exists() && new File(retired, ".ready").isFile()
                    && importState(files) == ImportState.NONE, "garbage is outside both startup slots");
        } finally {
            check((retired.exists() ? retired : pending).setWritable(true), "restore task permissions");
        }
        Files.delete(blocker.toPath());
        resetStartupImportStateForTest();
        check(!applyPendingSavesImportOnStartup(files).applied && local.isFile() && !retired.exists()
                && !hasImportBackup(files), "no delayed application once backup becomes possible");
        discardPreview(files, preview(files, zip("settings/reselected", "ok")));
    }

    private static void preparationRetry(File files, boolean denyCreation) throws Exception {
        resetStartupImportStateForTest();
        File root = new File(files, ".t-engine/4.0");
        File local = write(root, "settings/keep", "local");
        confirmImport(files, preview(files, zip("settings/new", "incoming")));
        File blocked = denyCreation ? root : write(root, ".rollback-prev.tmp/keep", "old").getParentFile();
        check(blocked.setWritable(false), "block swap preparation");
        try {
            ImportApplyResult result = applyPendingSavesImportOnStartup(files);
            check(result.status == ImportStatus.IO_ERROR && result.errorMessage.contains(
                    "prepare rollback temp dir"), "preparation error");
            check(local.isFile() && new File(root, ".pending-import/.ready").isFile()
                    && new File(root, ".pending-import/settings/new").isFile()
                    && !new File(root, ".import-tx.properties").exists(), "retryable task remains intact");
        } finally {
            check(blocked.setWritable(true), "unblock swap preparation");
        }
        check(retryInterruptedImportRecovery(files).applied && new File(root, "settings/new").isFile(),
                "preparation retry applies original task");
    }

    private static void abandonedPreview(File files, boolean interruptedSwap) throws Exception {
        resetStartupImportStateForTest();
        File root = new File(files, ".t-engine/4.0");
        File abandoned = new File(root, ".import-preview.tmp");
        preview(files, zip("settings/new", "incoming"));
        File tx = new File(root, ".import-tx.properties");
        if (interruptedSwap) {
            write(root, ".rollback-prev.tmp/settings/keep", "original");
            write(root, ".import-tx.properties", "state=SWAPPING\ntransaction_id=old\nroots=settings\n"
                    + "originally_present_roots=settings\nrollback=false\n");
        }
        check(abandoned.setWritable(false), "deny abandoned preview cleanup");
        try {
            check(applyPendingSavesImportOnStartup(files).status == ImportStatus.IO_ERROR
                    && importState(files) == ImportState.RECOVERY, "unresolved preview blocks startup");
            check(!new File(root, ".pending-import").exists() && !new File(root, "settings/new").exists(),
                    "abandoned preview never published");
            if (interruptedSwap) {
                check(new File(root, "settings/keep").isFile()
                        && new String(Files.readAllBytes(tx.toPath()), StandardCharsets.UTF_8).contains("state=RECOVERED"),
                        "swap recovery precedes preview cleanup");
            }
        } finally {
            check(abandoned.setWritable(true), "restore preview permission");
        }
        ImportApplyResult result = retryInterruptedImportRecovery(files);
        check(result.status == (interruptedSwap ? ImportStatus.RECOVERED : ImportStatus.OK)
                && !result.applied && !result.isRollback && !tx.exists() && !abandoned.exists()
                && importState(files) == ImportState.NONE, "retry reports recovery and frees preview slot");
        discardPreview(files, preview(files, zip("settings/again", "ok")));
    }

    private static void decimalEscapes(File files) throws Exception {
        resetStartupImportStateForTest();
        for (String digits : new String[]{"0", "99", "000", "255", "2559", "256", "999"}) {
            boolean valid = !digits.equals("256") && !digits.equals("999");
            String description = desc("Candidate").replace("Campaign", "\\" + digits);
            ImportReview review = preview(files, zip("tome/save/slot/game.teag", "game",
                    "tome/save/slot/desc.lua", description));
            check(review.incoming.complete == valid && review.incoming.names.equals(valid
                    ? Collections.singletonList("Candidate") : Collections.emptyList()), "decimal escape " + digits);
            discardPreview(files, review);
        }
    }

    private static void auxiliaryFiles(File files) throws Exception {
        resetStartupImportStateForTest();
        File root = new File(files, ".t-engine/4.0");
        File game = write(root, "tome/save/slot/game.teag", "game");
        write(root, "tome/save/slot/desc.lua", desc("Candidate"));
        for (String name : new String[]{"quick_hotkeys", "world.teaw", "other_1__2.quickbirth"}) {
            File aux = write(root, "tome/save/" + name, "aux");
            check(SaveRoster.read(root, 2).complete && !SaveRoster.read(root, 1).complete,
                    "regular auxiliary still consumes enumeration budget: " + name);
            Files.delete(aux.toPath());
            Files.createSymbolicLink(aux.toPath(), game.toPath());
            check(!SaveRoster.read(root, 2).complete, "linked auxiliary: " + name);
            Files.delete(aux.toPath());
            Files.createDirectory(aux.toPath());
            check(!SaveRoster.read(root, 2).complete, "unexpected directory: " + name);
            Files.delete(aux.toPath());
        }
        for (String name : new String[]{"world.teaw.tmp", "quick_hotkeys.bak", "WORLD.TEAW", ".quickbirth",
                "foo-bar.quickbirth", "foo.bar.quickbirth", "Foo_bar.quickbirth", "foo_bar.Quickbirth",
                "invalid name.quickbirth", "unknown"}) {
            File unknown = write(root, "tome/save/" + name, "unknown");
            check(!SaveRoster.read(root, 2).complete, "unknown loose file: " + name);
            Files.delete(unknown.toPath());
        }
        write(root, "tome/save/world.teaw", "world");
        write(root, "tome/save/quick_hotkeys", "keys");
        write(root, "tome/save/broken/game.teag", "game");
        byte[] archive = zip("tome/save/slot/game.teag", "game",
                "tome/save/slot/desc.lua", desc("Incoming"), "tome/save/quick_hotkeys", "keys",
                "tome/save/world.teaw", "world", "tome/save/slot.quickbirth", "birth",
                "tome/save/orphan/desc.lua", desc("Orphan"), "tome/save/unknown", "unknown");
        for (boolean rollback : new boolean[]{false, true}) {
            ImportReview review;
            if (rollback) {
                File backup = write(files, "backups/before-import.zip", "");
                Files.write(backup.toPath(), archive);
                check(previewRollback(files).status == ImportStatus.OK, "preview synthetic backup");
                review = reviewImport(files);
            } else {
                review = preview(files, archive);
            }
            check(!review.current.complete && !review.incoming.complete
                    && review.current.names.equals(Collections.singletonList("Candidate"))
                    && review.incoming.names.equals(Collections.singletonList("Incoming")),
                    "auxiliary files do not mask incomplete slots or unknown files");
            discardPreview(files, review);
        }
    }

    public static void main(String[] args) throws Exception {
        File files = Files.createTempDirectory("synthetic").toFile();
        try {
            run(files);
            incomplete(new File(files, "broken"), false, false);
            incomplete(new File(files, "orphan"), true, false);
            incomplete(new File(files, "cleanup"), true, true);
            unreadable(new File(files, "marker"), ".ready", false, false);
            unreadable(new File(files, "old-marker"), ".ready", true, true);
            unreadable(new File(files, "directory"), "settings", false, false);
            unreadable(new File(files, "top"), "", true, false);
            unreadable(new File(files, "payload"), "settings/new", true, false);
            unreadable(new File(files, "task-metadata"), ".", false, false);
            unreadable(new File(files, "new-payload"), "settings/new", false, false);
            unreadable(new File(files, "metadata"), "root", false, false);
            terminalReadFailure(new File(files, "terminal"));
            backupRetirement(new File(files, "backup"), false);
            backupRetirement(new File(files, "rename"), true);
            preparationRetry(new File(files, "prepare"), false);
            preparationRetry(new File(files, "create"), true);
            abandonedPreview(new File(files, "abandoned"), false);
            abandonedPreview(new File(files, "priority"), true);
            decimalEscapes(new File(files, "escapes"));
            auxiliaryFiles(new File(files, "auxiliary"));
            System.out.println("android_import_review_host_test: ALL " + checks + " CHECKS PASSED");
        } finally {
            deleteRecursivelyStrict(files);
        }
    }
}
