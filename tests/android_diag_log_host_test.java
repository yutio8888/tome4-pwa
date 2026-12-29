package org.te4.tome4;

import java.io.File;
import java.io.FileOutputStream;
import java.io.FileNotFoundException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.HashMap;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

/**
 * Host-side regression test for Batch 45 Android diagnostic log logic (M28/M30/M31/N253/N255).
 * Compile & run against Gradle-compiled Debug classes + Android SDK android.jar (zero external deps):
 *   ANDROID_JAR=$(ls -d "${ANDROID_HOME:-$HOME/Android/Sdk}"/platforms/android-star/android.jar | sort -V | tail -n1)
 *   CLS=android/app/build/intermediates/javac/debug/compileDebugJavaWithJavac/classes
 *   javac -d /tmp/te4-diag-test -cp "$CLS:$ANDROID_JAR" tests/android_diag_log_host_test.java
 *   java -cp "/tmp/te4-diag-test:$CLS:$ANDROID_JAR" org.te4.tome4.android_diag_log_host_test
 */
public class android_diag_log_host_test {
    private static int passed = 0;

    private static void check(boolean cond, String msg) {
        if (!cond) {
            throw new AssertionError("FAIL: " + msg);
        }
        passed++;
    }

    public static void main(String[] args) throws Exception {
        File tmp = Files.createTempDirectory("te4-diag-host-test").toFile();
        try {
            // 1. M28 & N255: atomic startup rotation, idempotency, and failure safety (never deletes existing prev)
            File fdir = new File(tmp, "files");
            check(fdir.mkdirs(), "mkdir files");
            File cur = new File(fdir, "te4_log.txt");
            try (FileOutputStream fos = new FileOutputStream(cur)) {
                fos.write("[I] before-crash-line\n".getBytes(StandardCharsets.UTF_8));
            }
            check(DiagnosticLogManager.rotateEngineLogInDir(fdir), "first rotate should succeed");
            File prev = new File(fdir, "te4_log.prev.txt");
            check(prev.isFile() && !cur.exists(), "te4_log.txt atomically moved to te4_log.prev.txt");
            check(!DiagnosticLogManager.rotateEngineLogInDir(fdir), "second rotate with no te4_log.txt is no-op");
            check(prev.isFile(), "prev remains intact after idempotent second call");

            // Failure path (N255): if target prev is a non-empty directory, Files.move fails without deleting it
            File fdirFail = new File(tmp, "files_fail");
            check(fdirFail.mkdirs(), "mkdir files_fail");
            File curFail = new File(fdirFail, "te4_log.txt");
            try (FileOutputStream fos = new FileOutputStream(curFail)) {
                fos.write("[I] new-log\n".getBytes(StandardCharsets.UTF_8));
            }
            File prevDir = new File(fdirFail, "te4_log.prev.txt");
            check(prevDir.mkdirs(), "create blocking prev dir");
            File sentinel = new File(prevDir, "keep.txt");
            check(sentinel.createNewFile(), "create sentinel inside prev dir");
            check(!DiagnosticLogManager.rotateEngineLogInDir(fdirFail), "rotate must return false when atomic move fails");
            check(sentinel.isFile(), "failed rotate must never pre-delete existing prev");

            // 2. M30: createUniqueLogFile generates distinct ms-precision names with -1/-2 collision suffixes
            File ldir = new File(tmp, "logs");
            check(ldir.mkdirs(), "mkdir logs");
            long ts = 1766000000123L;
            File f1 = DiagnosticLogManager.createUniqueLogFile(ldir, ts);
            File f2 = DiagnosticLogManager.createUniqueLogFile(ldir, ts);
            File f3 = DiagnosticLogManager.createUniqueLogFile(ldir, ts);
            check(!f1.getName().equals(f2.getName()) && !f2.getName().equals(f3.getName()),
                    "collision suffixes must produce unique names");
            check(f1.getName().endsWith(".txt") && f2.getName().endsWith("-1.txt") && f3.getName().endsWith("-2.txt"),
                    "expected -1/-2 suffixes");

            // 3. M31 & N253: external write failure falls back to internal dir, and bucketed provider never shadows int with ext
            File blockedExt = new File(tmp, "blocked_ext_file");
            check(blockedExt.createNewFile(), "create blocking external file");
            File internalLogs = new File(tmp, "internal_logs");
            boolean[] isExt = new boolean[] { true };
            File written = DiagnosticLogManager.writeReportToDirs(
                    new File[] { blockedExt, internalLogs }, ts, "FULL_INTERNAL_REPORT", isExt);
            check(written != null && written.isFile(), "fallback write to internal dir must succeed");
            check(!isExt[0], "isExternal must be false on internal fallback");
            check(written.getParentFile().equals(internalLogs), "written file must be in internalLogs");

            // Simulate a 0-byte leftover file with the exact same name in external logs dir
            File extLogs = new File(tmp, "external_logs");
            check(extLogs.mkdirs(), "mkdir external_logs");
            File leftoverExt = new File(extLogs, written.getName());
            check(leftoverExt.createNewFile() && leftoverExt.length() == 0L, "create 0-byte leftover in extLogs");

            File resolvedInt = DiagnosticLogProvider.resolveSafeLogFileFromRoots(
                    extLogs, internalLogs, DiagnosticLogManager.BUCKET_INTERNAL, written.getName());
            String content = new String(Files.readAllBytes(resolvedInt.toPath()), StandardCharsets.UTF_8);
            check("FULL_INTERNAL_REPORT".equals(content),
                    "int/<filename> must read full internal report and never be shadowed by 0-byte ext leftover (M31)");

            File resolvedExt = DiagnosticLogProvider.resolveSafeLogFileFromRoots(
                    extLogs, internalLogs, DiagnosticLogManager.BUCKET_EXTERNAL, written.getName());
            check(resolvedExt.equals(leftoverExt.getCanonicalFile()),
                    "ext/<filename> must strictly resolve inside extLogs");

            // Reject invalid bucket & traversal filenames
            boolean rejectedBucket = false;
            try {
                DiagnosticLogProvider.resolveSafeLogFileFromRoots(extLogs, internalLogs, "other", written.getName());
            } catch (SecurityException expected) {
                rejectedBucket = true;
            }
            check(rejectedBucket, "invalid bucket must throw SecurityException");

            boolean rejectedTraversal = false;
            try {
                DiagnosticLogProvider.resolveSafeLogFileFromRoots(extLogs, internalLogs, "int", "../secret.txt");
            } catch (SecurityException expected) {
                rejectedTraversal = true;
            }
            check(rejectedTraversal, "path traversal filename must throw SecurityException");

            boolean missingNotFound = false;
            try {
                DiagnosticLogProvider.resolveSafeLogFileFromRoots(extLogs, internalLogs, "int", "nonexistent.txt");
            } catch (FileNotFoundException expected) {
                missingNotFound = true;
            }
            check(missingNotFound, "missing file must throw FileNotFoundException");

            // 4. Batch 46: Save archive export whitelist, M32 consistency, M33/N259 strictness, N260 cross-dir prune
            File home40 = new File(tmp, "home40");
            File saveHero = new File(home40, "tome/save/andinumi");
            File profilesDir = new File(home40, "profiles/offline");
            File settingsDir = new File(home40, "settings");
            File errLogsDir = new File(home40, "tome/error-logs/1.7.6");
            check(saveHero.mkdirs() && profilesDir.mkdirs() && settingsDir.mkdirs() && errLogsDir.mkdirs(),
                    "mkdir save archive test tree");
            File heroSaveFile = new File(saveHero, "game.teag");
            writeBytes(heroSaveFile, "HERO_SAVE_DATA");
            File activeTmp = new File(saveHero, "temp.tmp");
            writeBytes(activeTmp, "IN_FLIGHT_SAVE");
            writeBytes(new File(profilesDir, "allow_build.profile"), "UNLOCK_DATA");
            writeBytes(new File(settingsDir, "mobile_settings.cfg"), "mobile_move_control = \"dpad\"\n");
            writeBytes(new File(errLogsDir, "crash.txt"), "SHOULD_NOT_BE_ARCHIVED");
            // Add a symlink inside settings/ pointing outside home40; must be skipped!
            File outsideSecret = new File(tmp, "outside_secret.txt");
            writeBytes(outsideSecret, "TOP_SECRET");
            Files.createSymbolicLink(new File(settingsDir, "evil_link.cfg").toPath(), outsideSecret.toPath());

            File extExports = new File(tmp, "ext_exports");
            File intExports = new File(tmp, "int_exports");

            // M32: active *.tmp must abort with CHANGED_DURING_EXPORT and leave zero output files
            DiagnosticLogManager.ArchiveExportResult tmpRes =
                    DiagnosticLogManager.exportSavesArchiveFromDir(home40, extExports, intExports, ts);
            check(tmpRes != null && tmpRes.status == DiagnosticLogManager.ArchiveStatus.CHANGED_DURING_EXPORT && tmpRes.file == null,
                    "active *.tmp must return CHANGED_DURING_EXPORT");
            check(!extExports.exists() || extExports.list().length == 0,
                    "CHANGED_DURING_EXPORT must not leave any output or temp files");

            // Remove active *.tmp -> export succeeds with exact 3 whitelisted files
            check(activeTmp.delete(), "remove active tmp");
            DiagnosticLogManager.ArchiveExportResult okRes =
                    DiagnosticLogManager.exportSavesArchiveFromDir(home40, extExports, intExports, ts);
            check(okRes != null && okRes.status == DiagnosticLogManager.ArchiveStatus.OK
                    && !okRes.empty && okRes.errorMessage == null && okRes.file != null && okRes.file.isFile(),
                    "save archive export should succeed");
            check(okRes.isExternal && okRes.fileCount == 3,
                    "archive must contain exactly 3 whitelisted files, got " + okRes.fileCount);

            Map<String, String> entries = readZipEntries(okRes.file);
            check(entries.size() == 3, "zip must have exactly 3 entries");
            check("HERO_SAVE_DATA".equals(entries.get("tome/save/andinumi/game.teag")), "game.teag content mismatch");
            check("UNLOCK_DATA".equals(entries.get("profiles/offline/allow_build.profile")), "profile content mismatch");
            check("mobile_move_control = \"dpad\"\n".equals(entries.get("settings/mobile_settings.cfg")), "settings content mismatch");
            check(!entries.containsKey("settings/evil_link.cfg"), "symlinks must be skipped");
            check(!entries.containsKey("tome/error-logs/1.7.6/crash.txt"), "error-logs must be excluded");

            // M32/N262: concurrent mutation during export triggers CHANGED_DURING_EXPORT & cleans temp zip
            File mutExports = new File(tmp, "mut_exports");
            DiagnosticLogManager.ArchiveExportResult mutRes =
                    DiagnosticLogManager.exportSavesArchiveFromDir(
                            home40, mutExports, intExports, ts + 5, 5000, 256L * 1024L * 1024L,
                            () -> {
                                try {
                                    writeBytes(heroSaveFile, "MUTATED_MID_EXPORT_LONGER_DATA");
                                } catch (Exception e) {
                                    throw new RuntimeException(e);
                                }
                            });
            check(mutRes != null && mutRes.status == DiagnosticLogManager.ArchiveStatus.CHANGED_DURING_EXPORT && mutRes.file == null,
                    "mid-export file mutation must return CHANGED_DURING_EXPORT");
            check(mutExports.list() == null || mutExports.list().length == 0,
                    "mid-export abort must clean up hidden temp zip");

            // N262: file count limit boundary (maxFiles=2 rejects 3 files with LIMIT_EXCEEDED; maxFiles=3 passes)
            File limExports = new File(tmp, "lim_exports");
            DiagnosticLogManager.ArchiveExportResult limFail =
                    DiagnosticLogManager.exportSavesArchiveFromDir(
                            home40, limExports, intExports, ts + 6, 2, 256L * 1024L * 1024L, null);
            check(limFail != null && limFail.status == DiagnosticLogManager.ArchiveStatus.LIMIT_EXCEEDED && limFail.file == null,
                    "3 files under maxFiles=2 must return LIMIT_EXCEEDED");
            check(!limExports.exists() || limExports.list().length == 0,
                    "LIMIT_EXCEEDED must leave no files");
            DiagnosticLogManager.ArchiveExportResult limOk =
                    DiagnosticLogManager.exportSavesArchiveFromDir(
                            home40, limExports, intExports, ts + 7, 3, 256L * 1024L * 1024L, null);
            check(limOk != null && limOk.status == DiagnosticLogManager.ArchiveStatus.OK && limOk.fileCount == 3,
                    "3 files under maxFiles=3 must succeed");

            // N264: maxBytes exact boundary passes, maxBytes - 1 rejects with LIMIT_EXCEEDED and leaves no files
            long exactBytes = limOk.totalBytes;
            File byteLimExports = new File(tmp, "byte_lim_exports");
            DiagnosticLogManager.ArchiveExportResult byteFail =
                    DiagnosticLogManager.exportSavesArchiveFromDir(
                            home40, byteLimExports, intExports, ts + 8, 5000, exactBytes - 1, null);
            check(byteFail != null && byteFail.status == DiagnosticLogManager.ArchiveStatus.LIMIT_EXCEEDED && byteFail.file == null,
                    "totalBytes > maxBytes by 1 byte must return LIMIT_EXCEEDED (N264)");
            check(!byteLimExports.exists() || byteLimExports.list().length == 0,
                    "byte LIMIT_EXCEEDED must leave no files");
            DiagnosticLogManager.ArchiveExportResult byteOk =
                    DiagnosticLogManager.exportSavesArchiveFromDir(
                            home40, byteLimExports, intExports, ts + 9, 5000, exactBytes, null);
            check(byteOk != null && byteOk.status == DiagnosticLogManager.ArchiveStatus.OK && byteOk.totalBytes == exactBytes,
                    "totalBytes == maxBytes exact boundary must succeed (N264)");

            // N264: newly added file during beforeWriteHook is caught by post-write rescan -> CHANGED_DURING_EXPORT
            File addFileExports = new File(tmp, "add_file_exports");
            File addedMidExport = new File(saveHero, "new_zone.teaz");
            DiagnosticLogManager.ArchiveExportResult addRes =
                    DiagnosticLogManager.exportSavesArchiveFromDir(
                            home40, addFileExports, intExports, ts + 10, 5000, 256L * 1024L * 1024L,
                            () -> {
                                try {
                                    writeBytes(addedMidExport, "NEW_ZONE_DATA");
                                } catch (Exception e) {
                                    throw new RuntimeException(e);
                                }
                            });
            check(addRes != null && addRes.status == DiagnosticLogManager.ArchiveStatus.CHANGED_DURING_EXPORT && addRes.file == null,
                    "newly added file during export must be caught by post-write rescan (N264)");
            check(addFileExports.list() == null || addFileExports.list().length == 0,
                    "post-write rescan abort must clean up temp zip");
            check(addedMidExport.delete(), "cleanup addedMidExport");

            // N260: cross-directory pruning keeps newest 5 across ext + int combined and never deletes keepFile
            File pruneExt = new File(tmp, "prune_ext");
            File pruneInt = new File(tmp, "prune_int");
            check(pruneExt.mkdirs() && pruneInt.mkdirs(), "mkdir prune dirs");
            long baseT = 1766000000000L;
            for (int i = 0; i < 4; i++) {
                File f = new File(pruneExt, "tome4-saves-20261218-00000" + i + "-000.zip");
                writeBytes(f, "old-ext-" + i);
                check(f.setLastModified(baseT + i * 1000L), "set mtime ext");
            }
            for (int i = 0; i < 3; i++) {
                File f = new File(pruneInt, "tome4-saves-20261218-00010" + i + "-000.zip");
                writeBytes(f, "old-int-" + i);
                check(f.setLastModified(baseT + (4 + i) * 1000L), "set mtime int");
            }
            File newestKeep = new File(pruneExt, "tome4-saves-20261218-000200-000.zip");
            writeBytes(newestKeep, "newest-keep");
            check(newestKeep.setLastModified(baseT + 10000L), "set mtime keep");
            DiagnosticLogManager.pruneOldArchivesAcrossDirs(new File[] { pruneExt, pruneInt }, newestKeep);
            int remaining = (pruneExt.list() != null ? pruneExt.list().length : 0)
                    + (pruneInt.list() != null ? pruneInt.list().length : 0);
            check(remaining == 5, "cross-dir prune must keep exactly 5 archives total, got " + remaining);
            check(newestKeep.isFile(), "cross-dir prune must never delete keepFile");

            // Empty directory -> empty=true and no empty zip left behind
            File emptyHome = new File(tmp, "empty_home40");
            File emptyExports = new File(tmp, "empty_exports");
            check(emptyHome.mkdirs(), "mkdir emptyHome");
            DiagnosticLogManager.ArchiveExportResult emptyRes =
                    DiagnosticLogManager.exportSavesArchiveFromDir(emptyHome, emptyExports, intExports, ts + 1);
            check(emptyRes != null && emptyRes.status == DiagnosticLogManager.ArchiveStatus.EMPTY
                    && emptyRes.empty && emptyRes.file == null,
                    "empty home40 must return EMPTY with null file");
            check(!emptyExports.exists() || emptyExports.list().length == 0,
                    "empty export must not leave behind any zip file");

            // External write failure -> fallback to internal exports & save-int anti-shadowing
            File blockedExtExports = new File(tmp, "blocked_ext_exports_file");
            check(blockedExtExports.createNewFile(), "create blocking file for extExports");
            File intExportsFallback = new File(tmp, "int_exports_fallback");
            DiagnosticLogManager.ArchiveExportResult fbRes =
                    DiagnosticLogManager.exportSavesArchiveFromDir(home40, blockedExtExports, intExportsFallback, ts + 2);
            check(fbRes != null && fbRes.status == DiagnosticLogManager.ArchiveStatus.OK
                    && !fbRes.empty && !fbRes.isExternal && fbRes.file != null && fbRes.file.isFile(),
                    "fallback save archive export to internal dir must succeed");

            File extExportsShadow = new File(tmp, "ext_exports_shadow");
            check(extExportsShadow.mkdirs(), "mkdir extExportsShadow");
            File leftoverZip = new File(extExportsShadow, fbRes.file.getName());
            check(leftoverZip.createNewFile() && leftoverZip.length() == 0L, "create 0-byte leftover zip in ext");
            File resolvedIntZip = DiagnosticLogProvider.resolveSafeFileFromRoots(
                    extLogs, internalLogs, extExportsShadow, intExportsFallback,
                    DiagnosticLogManager.BUCKET_SAVE_INTERNAL, fbRes.file.getName());
            check(resolvedIntZip.equals(fbRes.file.getCanonicalFile()) && resolvedIntZip.length() > 0L,
                    "save-int/<name> must resolve full internal zip and never be shadowed by 0-byte ext leftover");

            // Extension & traversal rejection on save buckets
            boolean wrongExtRejected = false;
            try {
                DiagnosticLogProvider.resolveSafeFileFromRoots(
                        extLogs, internalLogs, extExportsShadow, intExportsFallback,
                        DiagnosticLogManager.BUCKET_SAVE_INTERNAL, "not_a_zip.txt");
            } catch (SecurityException expected) {
                wrongExtRejected = true;
            }
            check(wrongExtRejected, "save-int bucket must reject non-.zip filenames");

            boolean zipInLogBucketRejected = false;
            try {
                DiagnosticLogProvider.resolveSafeFileFromRoots(
                        extLogs, internalLogs, extExportsShadow, intExportsFallback,
                        DiagnosticLogManager.BUCKET_INTERNAL, fbRes.file.getName());
            } catch (SecurityException expected) {
                zipInLogBucketRejected = true;
            }
            check(zipInLogBucketRejected, "int log bucket must reject .zip filenames");

            boolean zipTraversalRejected = false;
            try {
                DiagnosticLogProvider.resolveSafeFileFromRoots(
                        extLogs, internalLogs, extExportsShadow, intExportsFallback,
                        DiagnosticLogManager.BUCKET_SAVE_INTERNAL, "../evil.zip");
            } catch (SecurityException expected) {
                zipTraversalRejected = true;
            }
            check(zipTraversalRejected, "save-int bucket must reject path traversal");

            // 13. Batch 48: SAF save archive import staging, security, backup & rollback
            File impFilesDir = new File(tmp, "imp-files");
            File impDataRoot = new File(impFilesDir, ".t-engine/4.0");
            File origSaveDir = new File(impDataRoot, "tome/save/orig_hero");
            File origProfDir = new File(impDataRoot, "profiles/offline");
            File origSetDir = new File(impDataRoot, "settings");
            check(origSaveDir.mkdirs() && origProfDir.mkdirs() && origSetDir.mkdirs(), "create orig save dirs");
            writeBytes(new File(origSaveDir, "game.teag"), "ORIG-SAVE");
            writeBytes(new File(origProfDir, "allow_build.profile"), "ORIG-PROF");
            writeBytes(new File(origSetDir, "mobile_settings.cfg"), "ORIG-SET");

            // 13a. Reject non-ZIP garbage
            DiagnosticLogManager.ImportStageResult badMagic = DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream("NOT A ZIP".getBytes(StandardCharsets.UTF_8)), false);
            check(badMagic.status == DiagnosticLogManager.ImportStatus.INVALID_ARCHIVE,
                    "non-ZIP garbage returns INVALID_ARCHIVE");

            // 13b. Reject Zip Slip (../evil), absolute path, backslash, non-whitelisted path
            byte[] zipSlip = buildZipBytes(new String[][] {
                    { "tome/save/ok/a.teag", "ok" },
                    { "../evil.txt", "pwn" },
            });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream(zipSlip), false).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES, "reject ../ Zip Slip");

            byte[] absZip = buildZipBytes(new String[][] { { "/etc/passwd", "x" } });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream(absZip), false).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES, "reject absolute path");

            byte[] bsZip = buildZipBytes(new String[][] { { "tome\\save\\a.teag", "x" } });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream(bsZip), false).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES, "reject backslash path");

            byte[] nonWlZip = buildZipBytes(new String[][] {
                    { "tome/save/hero/a.teag", "ok" },
                    { "addons/evil.teaa", "nope" },
            });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream(nonWlZip), false).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES, "reject non-whitelisted file");

            // 13c. Reject empty archive (only ignored error-logs / .tmp)
            byte[] emptyZip = buildZipBytes(new String[][] {
                    { "error-logs/err.txt", "log" },
                    { "tome/save/hero/a.tmp", "tmp" },
            });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream(emptyZip), false).status
                    == DiagnosticLogManager.ImportStatus.EMPTY_ARCHIVE, "reject empty archive");

            // 13d. Reject Zip Bomb / limit exceeded (by file count and by actual uncompressed bytes)
            byte[] twoFilesZip = buildZipBytes(new String[][] {
                    { "tome/save/a/1.teag", "12345" },
                    { "tome/save/a/2.teag", "67890" },
            });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream(twoFilesZip), false, 1, 1024L).status
                    == DiagnosticLogManager.ImportStatus.LIMIT_EXCEEDED, "reject file count over limit");
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream(twoFilesZip), false, 10, 8L).status
                    == DiagnosticLogManager.ImportStatus.LIMIT_EXCEEDED, "reject actual bytes over limit");
            check(!new File(impDataRoot, ".import-staging.tmp").exists(), "failed staging cleaned up");

            // 13e. Valid import with .t-engine/4.0/ prefix + startup apply -> auto backup + transactional swap
            byte[] goodZip = buildZipBytes(new String[][] {
                    { ".t-engine/4.0/tome/save/new_hero/game.teag", "NEW-SAVE" },
                    { "profiles/offline/allow_build.profile", "NEW-PROF" },
                    { "error-reports/skip.txt", "skip" },
            });
            DiagnosticLogManager.ImportStageResult staged = DiagnosticLogManager.stageSavesArchiveImport(
                    impDataRoot, new java.io.ByteArrayInputStream(goodZip), false);
            check(staged.status == DiagnosticLogManager.ImportStatus.OK && staged.fileCount == 2,
                    "valid mixed-prefix zip stages 2 files");
            check(!DiagnosticLogManager.hasImportBackup(impFilesDir), "no backup before apply");

            DiagnosticLogManager.ImportApplyResult applied =
                    DiagnosticLogManager.applyPendingSavesImportInternal(impFilesDir);
            check(applied.applied && applied.status == DiagnosticLogManager.ImportStatus.OK && !applied.isRollback,
                    "startup apply succeeds");
            check(DiagnosticLogManager.hasImportBackup(impFilesDir), "before-import.zip created");
            check(new File(impDataRoot, "tome/save/new_hero/game.teag").isFile(), "new save installed");
            check(!new File(impDataRoot, "tome/save/orig_hero/game.teag").exists(), "old save replaced");
            check(new File(impDataRoot, "settings/mobile_settings.cfg").isFile(),
                    "untouched settings preserved when zip had no settings/");
            File backupZipFile = new File(impFilesDir, "backups/before-import.zip");
            long backupLenBefore = backupZipFile.length();
            Map<String, String> backupEntries = readZipEntries(backupZipFile);
            check("ORIG-SAVE".equals(backupEntries.get("tome/save/orig_hero/game.teag")),
                    "before-import.zip holds original save");

            // 13f. Rollback restores original saves and NEVER overwrites before-import.zip
            DiagnosticLogManager.ImportStageResult rbStage = DiagnosticLogManager.stageSavesRollback(impFilesDir);
            check(rbStage.status == DiagnosticLogManager.ImportStatus.OK && rbStage.isRollback,
                    "stageSavesRollback succeeds");
            DiagnosticLogManager.ImportApplyResult rbApply =
                    DiagnosticLogManager.applyPendingSavesImportInternal(impFilesDir);
            check(rbApply.applied && rbApply.isRollback && rbApply.status == DiagnosticLogManager.ImportStatus.OK,
                    "rollback apply succeeds");
            check(new File(impDataRoot, "tome/save/orig_hero/game.teag").isFile(), "orig save restored");
            check(!new File(impDataRoot, "tome/save/new_hero/game.teag").exists(), "imported save removed");
            check(backupZipFile.length() == backupLenBefore, "before-import.zip untouched by rollback");

            // 13g. Backup failure aborts import and preserves existing saves intact
            File failFilesDir = new File(tmp, "fail-backup-files");
            File failDataRoot = new File(failFilesDir, ".t-engine/4.0");
            File failOrig = new File(failDataRoot, "tome/save/keep_me");
            check(failOrig.mkdirs(), "create fail-backup orig dir");
            writeBytes(new File(failOrig, "game.teag"), "KEEP-ME");
            // Block backups dir creation by placing a regular file named "backups"
            writeBytes(new File(failFilesDir, "backups"), "blocker");
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    failDataRoot, new java.io.ByteArrayInputStream(goodZip), false).status
                    == DiagnosticLogManager.ImportStatus.OK, "stage for backup-fail test");
            DiagnosticLogManager.ImportApplyResult failApply =
                    DiagnosticLogManager.applyPendingSavesImportInternal(failFilesDir);
            check(!failApply.applied && failApply.status == DiagnosticLogManager.ImportStatus.BACKUP_FAILED,
                    "backup failure aborts import with BACKUP_FAILED");
            check(new File(failOrig, "game.teag").isFile(), "original save preserved on backup failure");
            check(!new File(failDataRoot, ".pending-import").exists(), "pending import cleaned on backup failure");

            // 13h. Import onto empty saves creates before-import.empty and rollback clears imported saves
            File emptyFilesDir = new File(tmp, "empty-orig-files");
            File emptyDataRoot = new File(emptyFilesDir, ".t-engine/4.0");
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    emptyDataRoot, new java.io.ByteArrayInputStream(goodZip), false).status
                    == DiagnosticLogManager.ImportStatus.OK, "stage onto empty saves");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(emptyFilesDir).applied,
                    "apply onto empty saves succeeds");
            check(new File(emptyFilesDir, "backups/before-import.empty").isFile(), "before-import.empty created");
            check(DiagnosticLogManager.hasImportBackup(emptyFilesDir), "hasImportBackup true for empty marker");
            check(new File(emptyDataRoot, "tome/save/new_hero/game.teag").isFile(), "imported save present");
            DiagnosticLogManager.ImportStageResult emptyRb = DiagnosticLogManager.stageSavesRollback(emptyFilesDir);
            check(emptyRb.status == DiagnosticLogManager.ImportStatus.OK && emptyRb.isRollback,
                    "stage empty rollback succeeds");
            DiagnosticLogManager.ImportApplyResult emptyRbApply =
                    DiagnosticLogManager.applyPendingSavesImportInternal(emptyFilesDir);
            check(emptyRbApply.applied && emptyRbApply.clearedAll, "empty rollback clears imported dirs");
            check(!new File(emptyDataRoot, "tome/save/new_hero/game.teag").exists(),
                    "imported save cleared by empty rollback");

            // 13i. M38: Truncated ZIP (valid prefix, truncated EOCD) rejected without creating .ready
            byte[] truncZip = java.util.Arrays.copyOf(goodZip, Math.max(10, goodZip.length - 20));
            File truncDataRoot = new File(tmp, "trunc-data/.t-engine/4.0");
            DiagnosticLogManager.ImportStageResult truncRes = DiagnosticLogManager.stageSavesArchiveImport(
                    truncDataRoot, new java.io.ByteArrayInputStream(truncZip), false);
            check(truncRes.status == DiagnosticLogManager.ImportStatus.INVALID_ARCHIVE,
                    "M38: truncated ZIP returns INVALID_ARCHIVE");
            check(!new File(truncDataRoot, ".pending-import/.ready").exists(),
                    "M38: truncated ZIP must not leave .pending-import/.ready");

            // 13j. M39: Duplicate normalized path, dir/file collision, and ignored-entry Zip Bomb budget
            byte[] dupPathZip = buildZipBytes(new String[][] {
                    { "tome/save/hero/game.teag", "v1" },
                    { ".t-engine/4.0/tome/save/hero/game.teag", "v2" },
            });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    truncDataRoot, new java.io.ByteArrayInputStream(dupPathZip), false).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "M39: duplicate normalized file path rejected");

            byte[] dirFileConflictZip = buildZipBytes(new String[][] {
                    { "tome/save/hero/", null },
                    { "tome/save/hero", "conflict" },
            });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    truncDataRoot, new java.io.ByteArrayInputStream(dirFileConflictZip), false).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "M39: explicit dir vs file collision rejected");

            // Large ignored *.tmp entry must still count against uncompressed byte budget
            byte[] bigIgnoredTmpZip = buildZipBytes(new String[][] {
                    { "tome/save/hero/game.teag", "ok" },
                    { "tome/save/hero/huge.tmp", "0123456789ABCDEF0123456789ABCDEF" },
            });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    truncDataRoot, new java.io.ByteArrayInputStream(bigIgnoredTmpZip), false, 10, 16L).status
                    == DiagnosticLogManager.ImportStatus.LIMIT_EXCEEDED,
                    "M39: ignored *.tmp bytes charged against byte budget");

            // Many ignored entries must still count against total entry budget
            byte[] manyIgnoredZip = buildZipBytes(new String[][] {
                    { "tome/save/hero/game.teag", "ok" },
                    { "error-logs/1.txt", "a" },
                    { "error-logs/2.txt", "b" },
                    { "error-logs/3.txt", "c" },
            });
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    truncDataRoot, new java.io.ByteArrayInputStream(manyIgnoredZip), false, 3, 1024L).status
                    == DiagnosticLogManager.ImportStatus.LIMIT_EXCEEDED,
                    "M39: ignored entries charged against total entry budget");

            // 13k. B1: Crash mid-swap (SWAPPING tx + .rollback-prev.tmp) -> startup recovers orig saves without overwriting backup
            File crashFilesDir = new File(tmp, "crash-tx-files");
            File crashDataRoot = new File(crashFilesDir, ".t-engine/4.0");
            File crashPrevSave = new File(crashDataRoot, ".rollback-prev.tmp/tome/save/orig_hero");
            File crashHalfLive = new File(crashDataRoot, "tome/save/half_new");
            File crashBackupDir = new File(crashFilesDir, "backups");
            check(crashPrevSave.mkdirs() && crashHalfLive.mkdirs() && crashBackupDir.mkdirs(),
                    "B1: create simulated mid-swap crash dirs");
            writeBytes(new File(crashPrevSave, "game.teag"), "ORIG-BEFORE-CRASH");
            writeBytes(new File(crashHalfLive, "game.teag"), "HALF-NEW");
            File origBackupZip = new File(crashBackupDir, "before-import.zip");
            writeBytes(origBackupZip, "ORIGINAL-BACKUP-SENTINEL");
            writeBytes(new File(crashDataRoot, ".import-tx.properties"),
                    "state=SWAPPING\nroots=tome/save\nrollback=false\nclear_all=false\n");

            DiagnosticLogManager.ImportApplyResult recRes =
                    DiagnosticLogManager.applyPendingSavesImportInternal(crashFilesDir);
            check(!recRes.applied && recRes.status == DiagnosticLogManager.ImportStatus.RECOVERED,
                    "B1: interrupted SWAPPING transaction returns RECOVERED");
            check(new File(crashDataRoot, "tome/save/orig_hero/game.teag").isFile(),
                    "B1: original save restored from .rollback-prev.tmp");
            check(!new File(crashDataRoot, "tome/save/half_new/game.teag").exists(),
                    "B1: partial incoming save quarantined/removed");
            check("ORIGINAL-BACKUP-SENTINEL".equals(
                    new String(Files.readAllBytes(origBackupZip.toPath()), StandardCharsets.UTF_8)),
                    "B1: existing before-import.zip NOT overwritten during crash recovery");
            check(!new File(crashDataRoot, ".import-tx.properties").exists(),
                    "B1: tx marker cleaned after full recovery");

            // 13l. B1 recovery I/O failure: must preserve .rollback-prev.tmp, .import-tx.properties, and before-import.zip!
            File recFailFilesDir = new File(tmp, "rec-fail-files");
            File recFailDataRoot = new File(recFailFilesDir, ".t-engine/4.0");
            File recFailPrev = new File(recFailDataRoot, ".rollback-prev.tmp/tome/save/orig");
            File recFailBackupDir = new File(recFailFilesDir, "backups");
            check(recFailPrev.mkdirs() && recFailBackupDir.mkdirs(), "B1-fail: create dirs");
            writeBytes(new File(recFailPrev, "game.teag"), "PRECIOUS-SAVE");
            File recFailBackup = new File(recFailBackupDir, "before-import.zip");
            writeBytes(recFailBackup, "PRECIOUS-BACKUP");
            // Block restoring tome/save by placing a regular file at "tome"
            writeBytes(new File(recFailDataRoot, "tome"), "blocker-file");
            writeBytes(new File(recFailDataRoot, ".import-tx.properties"),
                    "state=SWAPPING\nroots=tome/save\nrollback=false\nclear_all=false\n");
            DiagnosticLogManager.ImportApplyResult recFailRes =
                    DiagnosticLogManager.applyPendingSavesImportInternal(recFailFilesDir);
            check(!recFailRes.applied && recFailRes.status == DiagnosticLogManager.ImportStatus.IO_ERROR,
                    "B1-fail: recovery IO failure returns IO_ERROR");
            check(new File(recFailPrev, "game.teag").isFile(),
                    "B1-fail: .rollback-prev.tmp MUST be preserved when recovery fails");
            check(new File(recFailDataRoot, ".import-tx.properties").isFile(),
                    "B1-fail: .import-tx.properties MUST be preserved when recovery fails");
            check(recFailBackup.isFile(),
                    "B1-fail: before-import.zip MUST be preserved when recovery fails");

            // 13m. N282: Corrupt .ready marker rejected (fail-closed)
            File corruptReadyFilesDir = new File(tmp, "corrupt-ready-files");
            File corruptPending = new File(corruptReadyFilesDir, ".t-engine/4.0/.pending-import");
            check(corruptPending.mkdirs(), "N282: create corrupt pending dir");
            writeBytes(new File(corruptPending, ".ready"), "garbage_without_required_keys=1\n");
            DiagnosticLogManager.ImportApplyResult corruptRes =
                    DiagnosticLogManager.applyPendingSavesImportInternal(corruptReadyFilesDir);
            check(!corruptRes.applied && corruptRes.status == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "N282: incomplete/corrupt .ready rejected fail-closed");

            // 13n. N279: refuse replacement, and independently exercise a failing atomic publish
            File n279Root = new File(tmp, "n279-root");
            File n279OldPending = new File(n279Root, ".pending-import");
            check(n279OldPending.mkdirs(), "N279: create old pending");
            writeBytes(new File(n279OldPending, "keep.txt"), "OLD-PENDING");
            boolean publishThrew = false;
            try {
                // The existing task must win even if the proposed source is missing.
                DiagnosticLogManager.publishStagingToPending(n279Root, new File(n279Root, "missing-staging"));
            } catch (java.io.IOException expected) {
                publishThrew = true;
            }
            check(publishThrew, "N279: publishStagingToPending throws on missing staging");
            check(new File(n279OldPending, "keep.txt").isFile(),
                    "N279: previous .pending-import preserved when new publish fails");
            File n279New = new File(n279Root, "staging");
            check(n279New.mkdirs(), "N279: create real staging source");
            try {
                DiagnosticLogManager.publishStagingToPending(n279Root, n279New);
                throw new AssertionError("N279: replaced existing task");
            } catch (java.io.IOException expected) {
                check(n279New.isDirectory() && new File(n279OldPending, "keep.txt").isFile(),
                        "N279: collision preserves both directories");
            }
            File vacantRoot = new File(tmp, "n279-vacant");
            check(vacantRoot.mkdirs(), "N279: create vacant root");
            try {
                DiagnosticLogManager.publishStagingToPending(vacantRoot, new File(vacantRoot, "missing-staging"));
                throw new AssertionError("N279: missing staging unexpectedly published");
            } catch (java.nio.file.NoSuchFileException expected) {
                check(!new File(vacantRoot, ".pending-import").exists(),
                        "N279: atomic move failed without creating pending");
            }

            // 13o. B1 residual: empty-orig interrupted import removes newly created dir;
            //      partial-orig interrupted import restores existing root & removes newly added root;
            //      re-running recovery is idempotent!
            File b1EmptyFiles = new File(tmp, "b1-empty-orig");
            File b1EmptyRoot = new File(b1EmptyFiles, ".t-engine/4.0");
            File b1NewSave = new File(b1EmptyRoot, "tome/save/partial_new");
            check(b1NewSave.mkdirs(), "B1-res: create partial new save on empty orig");
            writeBytes(new File(b1NewSave, "game.teag"), "PARTIAL");
            writeBytes(new File(b1EmptyRoot, ".import-tx.properties"),
                    "state=SWAPPING\nroots=tome/save\noriginally_present_roots=\nrollback=false\nclear_all=false\n");
            DiagnosticLogManager.ImportApplyResult b1EmptyRec =
                    DiagnosticLogManager.applyPendingSavesImportInternal(b1EmptyFiles);
            check(!b1EmptyRec.applied && b1EmptyRec.status == DiagnosticLogManager.ImportStatus.RECOVERED,
                    "B1-res: empty-orig interrupted swap recovers");
            check(!new File(b1EmptyRoot, "tome/save/partial_new/game.teag").exists(),
                    "B1-res: newly created tome/save removed when originally_present_roots is empty");

            File b1PartFiles = new File(tmp, "b1-part-orig");
            File b1PartRoot = new File(b1PartFiles, ".t-engine/4.0");
            File b1PrevSave = new File(b1PartRoot, ".rollback-prev.tmp/tome/save/orig");
            File b1NewSettings = new File(b1PartRoot, "settings");
            check(b1PrevSave.mkdirs() && b1NewSettings.mkdirs(), "B1-res: create partial-orig dirs");
            writeBytes(new File(b1PrevSave, "game.teag"), "ORIG");
            writeBytes(new File(b1NewSettings, "new.cfg"), "NEW-SET");
            writeBytes(new File(b1PartRoot, ".import-tx.properties"),
                    "state=SWAPPING\nroots=tome/save,settings\noriginally_present_roots=tome/save\nrollback=false\nclear_all=false\n");
            DiagnosticLogManager.ImportApplyResult b1PartRec =
                    DiagnosticLogManager.applyPendingSavesImportInternal(b1PartFiles);
            check(!b1PartRec.applied && b1PartRec.status == DiagnosticLogManager.ImportStatus.RECOVERED,
                    "B1-res: partial-orig interrupted swap recovers");
            check(new File(b1PartRoot, "tome/save/orig/game.teag").isFile(),
                    "B1-res: original tome/save restored");
            check(!new File(b1PartRoot, "settings/new.cfg").exists(),
                    "B1-res: newly added settings/ removed since not in originally_present_roots");

            // 13p. M43: validateSavesZipFile accepts valid backup ZIP and allows container overhead above maxBytes
            File m43Zip = new File(tmp, "m43-valid.zip");
            try (FileOutputStream fos = new FileOutputStream(m43Zip)) {
                fos.write(goodZip);
            }
            check(DiagnosticLogManager.validateSavesZipFile(m43Zip, 10, 64L),
                    "M43: validateSavesZipFile accepts valid zip even when compressed zip size > maxBytes (container overhead)");

            // 13q. M44: clear_all=true without rollback=true, file_count mismatch, missing declared root all rejected
            File m44Files = new File(tmp, "m44-files");
            File m44Root = new File(m44Files, ".t-engine/4.0");
            File m44Live = new File(m44Root, "tome/save/keep");
            check(m44Live.mkdirs(), "M44: create live save");
            writeBytes(new File(m44Live, "game.teag"), "KEEP");

            // 13q-1: clear_all=true with rollback=false rejected
            File m44Pending = new File(m44Root, ".pending-import");
            check(m44Pending.mkdirs(), "M44-1: create pending");
            writeBytes(new File(m44Pending, ".ready"),
                    "transaction_id=tx-m44-1\nrollback=false\nclear_all=true\nfile_count=0\nroots=tome/save\n");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(m44Files).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "M44: clear_all=true without rollback=true rejected");
            check(new File(m44Live, "game.teag").isFile(), "M44: live save untouched");

            // 13q-2: file_count mismatch rejected
            File m44PendingSave = new File(m44Root, ".pending-import/tome/save/a");
            check(m44PendingSave.mkdirs(), "M44-2: create pending save");
            writeBytes(new File(m44PendingSave, "1.teag"), "x");
            writeBytes(new File(m44Root, ".pending-import/.ready"),
                    "transaction_id=tx-m44-2\nrollback=false\nclear_all=false\nfile_count=5\nroots=tome/save\n");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(m44Files).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "M44: file_count mismatch rejected");

            // 13q-3: missing declared root rejected
            File m44PendingSave3 = new File(m44Root, ".pending-import/tome/save/a");
            check(m44PendingSave3.mkdirs(), "M44-3: create pending save");
            writeBytes(new File(m44PendingSave3, "1.teag"), "x");
            writeBytes(new File(m44Root, ".pending-import/.ready"),
                    "transaction_id=tx-m44-3\nrollback=false\nclear_all=false\nfile_count=1\nroots=tome/save,profiles\n");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(m44Files).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "M44: missing declared root rejected");

            // 13r. M45: .import-unconfirmed startup gate triggers on 2nd unconfirmed launch and clears on confirm
            File m45Files = new File(tmp, "m45-files");
            File m45Root = new File(m45Files, ".t-engine/4.0");
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    m45Root, new java.io.ByteArrayInputStream(goodZip), false).status
                    == DiagnosticLogManager.ImportStatus.OK, "M45: stage forward import");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(m45Files).applied,
                    "M45: apply forward import writes .import-unconfirmed");
            check(!DiagnosticLogManager.recordStartupAndCheckRollbackGate(m45Files),
                    "M45: 1st launch after import does not trigger rollback gate (boot_attempts=1)");
            check(DiagnosticLogManager.recordStartupAndCheckRollbackGate(m45Files),
                    "M45: 2nd unconfirmed launch triggers native rollback gate (boot_attempts=2)");
            DiagnosticLogManager.confirmHealthyStartup(m45Files);
            check(!DiagnosticLogManager.recordStartupAndCheckRollbackGate(m45Files),
                    "M45: confirmHealthyStartup clears gate");

            // 13s. N283: Tampered CRC32 in ZIP rejected
            byte[] badCrcZip = java.util.Arrays.copyOf(goodZip, goodZip.length);
            // Flip a byte inside the compressed/stored payload of the first entry (after local header)
            int payloadIdx = 30 + ".t-engine/4.0/tome/save/new_hero/game.teag".length() + 1;
            badCrcZip[payloadIdx] = (byte) (badCrcZip[payloadIdx] ^ 0xFF);
            File n283Root = new File(tmp, "n283-root/.t-engine/4.0");
            DiagnosticLogManager.ImportStageResult badCrcRes = DiagnosticLogManager.stageSavesArchiveImport(
                    n283Root, new java.io.ByteArrayInputStream(badCrcZip), false);
            check(badCrcRes.status == DiagnosticLogManager.ImportStatus.INVALID_ARCHIVE
                    || badCrcRes.status == DiagnosticLogManager.ImportStatus.IO_ERROR,
                    "N283: tampered ZIP payload/CRC32 rejected");

            // 13t. N284: Orphan .pending-import.old.tmp recovered on startup when .pending-import is absent
            File n284Files = new File(tmp, "n284-files");
            File n284Root = new File(n284Files, ".t-engine/4.0");
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    n284Root, new java.io.ByteArrayInputStream(goodZip), false).status
                    == DiagnosticLogManager.ImportStatus.OK, "N284: stage valid pending");
            // Simulate crash right after moving .pending-import -> .pending-import.old.tmp
            Files.move(new File(n284Root, ".pending-import").toPath(),
                    new File(n284Root, ".pending-import.old.tmp").toPath());
            check(DiagnosticLogManager.applyPendingSavesImportInternal(n284Files).applied,
                    "N284: startup recovers .pending-import.old.tmp and applies it");
            check(new File(n284Root, "tome/save/new_hero/game.teag").isFile(),
                    "N284: recovered pending save applied");

            // 13u. N285: Dual ambiguous backup (.zip + .empty both exist) rejected by hasImportBackup & stageSavesRollback
            File n285Files = new File(tmp, "n285-files");
            File n285Backups = new File(n285Files, "backups");
            check(n285Backups.mkdirs(), "N285: create backups dir");
            writeBytes(new File(n285Backups, "before-import.zip"), "zip");
            writeBytes(new File(n285Backups, "before-import.empty"), "empty=true\n");
            check(!DiagnosticLogManager.hasImportBackup(n285Files),
                    "N285: hasImportBackup returns false on ambiguous dual backup");
            check(DiagnosticLogManager.stageSavesRollback(n285Files).status == DiagnosticLogManager.ImportStatus.IO_ERROR,
                    "N285: stageSavesRollback refuses ambiguous dual backup");

            // 13v. N289: 0-byte before-import.zip + before-import.empty rejected across all 3 paths
            File n289Files = new File(tmp, "n289-files");
            File n289Backups = new File(n289Files, "backups");
            File n289Pending = new File(n289Files, ".t-engine/4.0/.pending-import");
            check(n289Backups.mkdirs(), "N289: create backup directory");
            writeBytes(new File(n289Backups, "before-import.zip"), ""); // 0 bytes!
            writeBytes(new File(n289Backups, "before-import.empty"), "empty=true\n");
            check(!DiagnosticLogManager.hasImportBackup(n289Files),
                    "N289: hasImportBackup rejects 0-byte zip + empty");
            check(DiagnosticLogManager.stageSavesRollback(n289Files).status == DiagnosticLogManager.ImportStatus.IO_ERROR,
                    "N289: stageSavesRollback rejects 0-byte zip + empty");
            check(n289Pending.mkdirs(), "N289: failed staging left the pending slot vacant");
            check(DiagnosticLogManager.stageSavesRollback(n289Files).status == DiagnosticLogManager.ImportStatus.IO_ERROR,
                    "N289: existing pending also blocks staging");
            writeBytes(new File(n289Pending, ".ready"),
                    "transaction_id=tx-n289-1\nrollback=true\nclear_all=true\nfile_count=0\nroots=tome/save\n");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(n289Files).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "N289: clear_all apply rejects 0-byte zip + empty");

            // 13w. B1 process-level BLOCKED gate: repeated applyPendingSavesImportOnStartup() stays IO_ERROR until retry succeeds
            DiagnosticLogManager.resetStartupImportStateForTest();
            File b1GateFiles = new File(tmp, "b1-gate-files");
            File b1GateRoot = new File(b1GateFiles, ".t-engine/4.0");
            File b1GatePrev = new File(b1GateRoot, ".rollback-prev.tmp/tome/save/orig");
            check(b1GatePrev.mkdirs(), "B1-gate: create prev dir");
            writeBytes(new File(b1GatePrev, "game.teag"), "KEEP-ORIG");
            File b1GateBlocker = new File(b1GateRoot, "tome");
            writeBytes(b1GateBlocker, "blocker");
            writeBytes(new File(b1GateRoot, ".import-tx.properties"),
                    "state=SWAPPING\nroots=tome/save\noriginally_present_roots=tome/save\nrollback=false\nclear_all=false\n");
            DiagnosticLogManager.ImportApplyResult gate1 =
                    DiagnosticLogManager.applyPendingSavesImportOnStartup(b1GateFiles);
            check(gate1.status == DiagnosticLogManager.ImportStatus.IO_ERROR,
                    "B1-gate: 1st startup call fails with IO_ERROR");
            DiagnosticLogManager.ImportApplyResult gate2 =
                    DiagnosticLogManager.applyPendingSavesImportOnStartup(b1GateFiles);
            check(gate2.status == DiagnosticLogManager.ImportStatus.IO_ERROR,
                    "B1-gate: 2nd startup call in same process MUST stay IO_ERROR (never OK)");
            check(b1GateBlocker.delete(), "B1-gate: remove blocker");
            DiagnosticLogManager.ImportApplyResult gateRetry =
                    DiagnosticLogManager.retryInterruptedImportRecovery(b1GateFiles);
            check(gateRetry.status == DiagnosticLogManager.ImportStatus.RECOVERED,
                    "B1-gate: explicit retry recovers once unblocked");
            check(new File(b1GateRoot, "tome/save/orig/game.teag").isFile(),
                    "B1-gate: orig save restored after retry");
            DiagnosticLogManager.resetStartupImportStateForTest();

            // 13x. M47: empty declared root + file in undeclared root rejected; symlink inside pending rejected
            File m47Files = new File(tmp, "m47-files");
            File m47Root = new File(m47Files, ".t-engine/4.0");
            File m47PendingEmptyRoot = new File(m47Root, ".pending-import/tome/save");
            File m47PendingUndeclared = new File(m47Root, ".pending-import/profiles");
            check(m47PendingEmptyRoot.mkdirs() && m47PendingUndeclared.mkdirs(), "M47: create pseudo-match dirs");
            writeBytes(new File(m47PendingUndeclared, "a.profile"), "sneaky");
            writeBytes(new File(m47Root, ".pending-import/.ready"),
                    "transaction_id=tx-m47-1\nrollback=false\nclear_all=false\nfile_count=1\nroots=tome/save\n");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(m47Files).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "M47: empty declared root + file in undeclared root rejected");

            File m47SymFiles = new File(tmp, "m47-sym-files");
            File m47SymSave = new File(m47SymFiles, ".t-engine/4.0/.pending-import/tome/save");
            check(m47SymSave.mkdirs(), "M47-sym: create pending save dir");
            File m47Target = new File(tmp, "outside.txt");
            writeBytes(m47Target, "outside");
            Files.createSymbolicLink(new File(m47SymSave, "link.teag").toPath(), m47Target.toPath());
            writeBytes(new File(m47SymFiles, ".t-engine/4.0/.pending-import/.ready"),
                    "transaction_id=tx-m47-sym\nrollback=false\nclear_all=false\nfile_count=1\nroots=tome/save\n");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(m47SymFiles).status
                    == DiagnosticLogManager.ImportStatus.INVALID_ENTRIES,
                    "M47: symlink inside .pending-import rejected");

            // 13y. M48: COMMITTED + needs_health_marker=true creates .import-unconfirmed on next startup
            File m48Files = new File(tmp, "m48-files");
            File m48Root = new File(m48Files, ".t-engine/4.0");
            File m48Backups = new File(m48Files, "backups");
            check(m48Root.mkdirs() && m48Backups.mkdirs(), "M48: create dirs");
            writeBytes(new File(m48Backups, "before-import.empty"), "empty=true\n");
            writeBytes(new File(m48Root, ".import-tx.properties"),
                    "state=COMMITTED\nneeds_health_marker=true\nrollback=false\nclear_all=false\n");
            check(!new File(m48Backups, ".import-unconfirmed").exists(), "M48: marker initially absent");
            DiagnosticLogManager.ImportApplyResult m48Res =
                    DiagnosticLogManager.applyPendingSavesImportInternal(m48Files);
            check(m48Res.status == DiagnosticLogManager.ImportStatus.OK, "M48: COMMITTED recovery succeeds");
            check(new File(m48Backups, ".import-unconfirmed").isFile(),
                    "M48: startup backfills missing .import-unconfirmed from COMMITTED tx");
            DiagnosticLogManager.confirmHealthyStartup(m48Files);
            check(!new File(m48Backups, ".import-unconfirmed").exists(),
                    "M48: explicit confirmHealthyStartup removes .import-unconfirmed");

            // 13z. N292: STORED ZIP entry with tampered CRC32 (no zlib interference) rejected
            byte[] storedBadCrc = buildStoredZipBytes("tome/save/s/a.teag", "HELLO-STORED", true);
            File n292Root = new File(tmp, "n292-root/.t-engine/4.0");
            DiagnosticLogManager.ImportStageResult storedCrcRes = DiagnosticLogManager.stageSavesArchiveImport(
                    n292Root, new java.io.ByteArrayInputStream(storedBadCrc), false);
            check(storedCrcRes.status == DiagnosticLogManager.ImportStatus.INVALID_ARCHIVE,
                    "N292: STORED entry with tampered CRC32 returns INVALID_ARCHIVE");

            // 13aa. B1/N290: clear_all rollback where .pending-import deletion fails -> txFile preserved,
            //       returns IO_ERROR, blocks new staging; once writable, retry finalizes cleanup and
            //       subsequent new saves are NEVER wiped by old clear_all rollback!
            File b1DelFiles = new File(tmp, "b1-pending-del-fail");
            File b1DelRoot = new File(b1DelFiles, ".t-engine/4.0");
            File b1DelBackups = new File(b1DelFiles, "backups");
            File b1DelLive = new File(b1DelRoot, "tome/save/to_clear");
            check(b1DelBackups.mkdirs() && b1DelLive.mkdirs(), "B1-N290: create dirs");
            writeBytes(new File(b1DelBackups, "before-import.empty"), "empty=true\n");
            writeBytes(new File(b1DelLive, "game.teag"), "OLD");
            check(DiagnosticLogManager.stageSavesRollback(b1DelFiles).status == DiagnosticLogManager.ImportStatus.OK,
                    "B1-N290: stage clear_all rollback");
            File b1PendingDir = new File(b1DelRoot, ".pending-import");
            // Make .pending-import read-only (0500) so deleting .ready inside it fails on POSIX!
            check(b1PendingDir.setWritable(false), "B1-N290: make .pending-import read-only");
            try {
                DiagnosticLogManager.ImportApplyResult delFail =
                        DiagnosticLogManager.applyPendingSavesImportInternal(b1DelFiles);
                check(delFail.status == DiagnosticLogManager.ImportStatus.IO_ERROR,
                        "B1-N290: failed .pending-import deletion returns IO_ERROR");
                check(new File(b1DelRoot, ".import-tx.properties").isFile(),
                        "B1-N290: txFile preserved when .pending-import deletion fails");
                check(DiagnosticLogManager.stageSavesArchiveImport(
                        b1DelRoot, new java.io.ByteArrayInputStream(goodZip), false).status
                        == DiagnosticLogManager.ImportStatus.IO_ERROR,
                        "B1-N290: new staging refused while unfinalized txFile exists");
            } finally {
                //noinspection ResultOfMethodCallIgnored
                b1PendingDir.setWritable(true);
            }
            // Retry cleanup once writable -> finalizes cleanly
            DiagnosticLogManager.ImportApplyResult delFixed =
                    DiagnosticLogManager.applyPendingSavesImportInternal(b1DelFiles);
            check(delFixed.status == DiagnosticLogManager.ImportStatus.OK,
                    "B1-N290: retry finalizes COMMITTED cleanup once writable");
            check(!new File(b1DelRoot, ".import-tx.properties").exists() && !b1PendingDir.exists(),
                    "B1-N290: both txFile and .pending-import removed");
            // Now create a brand-new save and run startup again -> must NOT replay old clear_all!
            File b1NewHero = new File(b1DelRoot, "tome/save/fresh_hero");
            check(b1NewHero.mkdirs(), "B1-N290: create fresh hero");
            writeBytes(new File(b1NewHero, "game.teag"), "FRESH");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(b1DelFiles).status
                    == DiagnosticLogManager.ImportStatus.OK, "B1-N290: next startup OK");
            check(new File(b1NewHero, "game.teag").isFile(),
                    "B1-N290: fresh save untouched, old clear_all never replayed");

            // 13ab. B1/N290: COMMITTED txFile with transaction_id != pending .ready transaction_id preserves new pending!
            File txMisFiles = new File(tmp, "b1-txid-mismatch");
            File txMisRoot = new File(txMisFiles, ".t-engine/4.0");
            File txMisPending = new File(txMisRoot, ".pending-import/tome/save/newer");
            check(txMisPending.mkdirs(), "B1-txid: create newer pending");
            writeBytes(new File(txMisPending, "game.teag"), "NEWER");
            writeBytes(new File(txMisRoot, ".pending-import/.ready"),
                    "transaction_id=tx-NEW-2\nrollback=false\nclear_all=false\nfile_count=1\nroots=tome/save\n");
            writeBytes(new File(txMisRoot, ".import-tx.properties"),
                    "transaction_id=tx-OLD-1\nstate=COMMITTED\nrollback=false\nclear_all=false\nneeds_health_marker=false\n");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(txMisFiles).status
                    == DiagnosticLogManager.ImportStatus.OK, "B1-txid: COMMITTED cleanup succeeds");
            check(!new File(txMisRoot, ".import-tx.properties").exists(), "B1-txid: old txFile removed");
            check(new File(txMisPending, "game.teag").isFile(),
                    "B1-txid: newer pending with different transaction_id MUST NOT be deleted");

            // 13ac. M50: Unwritable backups dir makes recordStartupAndCheckRollbackGate conservatively return true;
            //       confirmHealthyStartup returns real boolean; rollback COMMITTED clears stale .import-unconfirmed.
            File m50Files = new File(tmp, "m50-files");
            File m50Backups = new File(m50Files, "backups");
            check(m50Backups.mkdirs(), "M50: create backups dir");
            writeBytes(new File(m50Backups, "before-import.empty"), "empty=true\n");
            writeBytes(new File(m50Backups, ".import-unconfirmed"), "boot_attempts=0\n");
            check(m50Backups.setWritable(false), "M50: make backups dir read-only");
            try {
                check(DiagnosticLogManager.recordStartupAndCheckRollbackGate(m50Files),
                        "M50: write failure on .import-unconfirmed conservatively returns true");
                check(!DiagnosticLogManager.confirmHealthyStartup(m50Files),
                        "M50: confirmHealthyStartup returns false when marker cannot be deleted");
            } finally {
                //noinspection ResultOfMethodCallIgnored
                m50Backups.setWritable(true);
            }
            check(DiagnosticLogManager.confirmHealthyStartup(m50Files),
                    "M50: confirmHealthyStartup returns true once marker is deleted");

            // Rollback COMMITTED recovery clears stale .import-unconfirmed
            File m50RbFiles = new File(tmp, "m50-rb-files");
            File m50RbRoot = new File(m50RbFiles, ".t-engine/4.0");
            File m50RbBackups = new File(m50RbFiles, "backups");
            check(m50RbRoot.mkdirs() && m50RbBackups.mkdirs(), "M50-rb: create dirs");
            writeBytes(new File(m50RbBackups, ".import-unconfirmed"), "boot_attempts=1\n");
            writeBytes(new File(m50RbRoot, ".import-tx.properties"),
                    "transaction_id=tx-rb-1\nstate=COMMITTED\nrollback=true\nclear_all=false\nneeds_health_marker=false\n");
            check(DiagnosticLogManager.applyPendingSavesImportInternal(m50RbFiles).status
                    == DiagnosticLogManager.ImportStatus.OK, "M50-rb: rollback COMMITTED recovery succeeds");
            check(!new File(m50RbBackups, ".import-unconfirmed").exists(),
                    "M50-rb: rollback COMMITTED recovery clears stale .import-unconfirmed");

            // 13ad. N295: Exact compressed size boundary (== maxCompressed passes, +1 byte rejected)
            File n295Root = new File(tmp, "n295-root/.t-engine/4.0");
            long exactLen = goodZip.length;
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    n295Root, new java.io.ByteArrayInputStream(goodZip), false, 100, 1024L * 1024L, exactLen).status
                    == DiagnosticLogManager.ImportStatus.OK,
                    "N295: compressed archive exactly at maxCompressedBytes passes");
            check(DiagnosticLogManager.stageSavesArchiveImport(
                    n295Root, new java.io.ByteArrayInputStream(goodZip), false, 100, 1024L * 1024L, exactLen - 1L).status
                    == DiagnosticLogManager.ImportStatus.LIMIT_EXCEEDED,
                    "N295: compressed archive 1 byte over maxCompressedBytes returns LIMIT_EXCEEDED");

            // 14. Batch 49a: safe_mode_nojit.flag toggle & [DIAG_STAGE] stage extractor
            File noJitDir = new File(tmp, "nojit-files");
            check(noJitDir.mkdirs(), "49a: create nojit dir");
            check(!DiagnosticLogManager.isNoJitSafeModeEnabled(noJitDir),
                    "49a: no-JIT flag initially disabled");
            check(DiagnosticLogManager.setNoJitSafeModeEnabled(noJitDir, true),
                    "49a: enable no-JIT flag succeeds");
            check(DiagnosticLogManager.isNoJitSafeModeEnabled(noJitDir),
                    "49a: no-JIT flag reports enabled");
            check(new File(noJitDir, "safe_mode_nojit.flag").isFile(),
                    "49a: safe_mode_nojit.flag file created");
            check(DiagnosticLogManager.setNoJitSafeModeEnabled(noJitDir, false),
                    "49a: disable no-JIT flag succeeds");
            check(!DiagnosticLogManager.isNoJitSafeModeEnabled(noJitDir),
                    "49a: no-JIT flag reports disabled after clear");
            check(DiagnosticLogManager.setNoJitSafeModeEnabled(noJitDir, false),
                    "49a: disabling already-absent no-JIT flag is idempotent");

            String sampleLog = "noise line 1\n"
                    + "[I] [RENDERER] selected backend=sdl_gpu\n"
                    + "[I] random combat log\n"
                    + "[I] [LUAJIT] Safe mode: JIT disabled\n"
                    + "[I] [DIAG_STAGE] LEVEL_LEAVE zone=wilderness level=1\n"
                    + "[I] [DIAG_STAGE] LEVEL_LOAD_BEGIN zone=trollmire level=1\n"
                    + "[E] [APP] low memory warning\n"
                    + "[I] [DIAG_STAGE] LEVEL_ENTERED zone=trollmire level=1\n"
                    + "[I] [DIAG_STAGE] LEVEL_FIRST_FRAME zone=trollmire level=1\n";
            String extractedAll = DiagnosticLogManager.extractLastEngineStages(sampleLog, 10);
            check(!extractedAll.contains("noise line") && !extractedAll.contains("random combat"),
                    "49a: extractLastEngineStages filters out unrelated lines");
            check(extractedAll.contains("[RENDERER]") && extractedAll.contains("[LUAJIT]")
                    && extractedAll.contains("[APP]") && extractedAll.contains("LEVEL_FIRST_FRAME"),
                    "49a: extractLastEngineStages retains all 4 diagnostic prefixes");
            String extractedTail2 = DiagnosticLogManager.extractLastEngineStages(sampleLog, 2);
            check(extractedTail2.equals(
                    "[I] [DIAG_STAGE] LEVEL_ENTERED zone=trollmire level=1\n"
                    + "[I] [DIAG_STAGE] LEVEL_FIRST_FRAME zone=trollmire level=1"),
                    "49a: extractLastEngineStages caps to last maxLines lines");
            check(DiagnosticLogManager.extractLastEngineStages("no stages here\n", 5).isEmpty(),
                    "49a: extractLastEngineStages returns empty when no stages match");

            // Batch 64 / 64r: Android 11+ protobuf Tombstone decoding matching upstream AOSP tombstone.proto
            byte[] pbTombstone = buildSyntheticTombstone(
                    "vendor/generic_arm64/generic:16/TEST/10000:user/release-keys",
                    "0",
                    1, // ARM64
                    4200,
                    4217,
                    10250,
                    "u:r:untrusted_app:s0:c512,c768\0",
                    "org.te4.tome4",
                    "2026-12-21T05:00:00Z",
                    11, "SIGSEGV", 1, "SEGV_MAPERR", true, 0xFFFFFFFFFFFFFFFFL,
                    "Fatal signal 11",
                    "null pointer dereference",
                    0,
                    1,
                    0xFFFFFFFFFFFFFFFFL);
            String decoded = DiagnosticLogManager.formatExitTrace(
                    pbTombstone, DiagnosticLogManager.EXIT_REASON_CRASH_NATIVE, 64 * 1024);
            check(decoded.contains("Build fingerprint: 'vendor/generic_arm64/generic:16/TEST/10000:user/release-keys'"),
                    "64r: decoded AOSP field 2 build_fingerprint");
            check(decoded.contains("Revision: '0'"), "64r: decoded AOSP field 3 revision");
            check(decoded.contains("ABI: 'arm64'"), "64r: decoded AOSP field 1 arch=ARM64");
            check(decoded.contains("Timestamp: 2026-12-21T05:00:00Z"), "64r: decoded AOSP field 4 timestamp");
            check(decoded.contains("pid: 4200, tid: 4217, uid: 10250, process: org.te4.tome4"),
                    "64r: decoded pid/tid/uid and process derived from command_line[0]");
            check(decoded.contains("SELinux: u:r:untrusted_app:s0:c512,c768") && !decoded.contains("\0"),
                    "64r: decoded AOSP field 8 selinux_label with trailing NUL stripped");
            check(!decoded.contains("binary-log-buffer-payload"),
                    "64r: AOSP field 18 log_buffers skipped and never decoded as timestamp");
            check(decoded.contains("signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0xffffffffffffffff"),
                    "64r: valid 0xFFFFFFFFFFFFFFFF fault address decoded cleanly");
            check(decoded.contains("Abort message: 'Fatal signal 11'"), "64r: decoded abort message");
            check(decoded.contains("Cause: null pointer dereference"), "64r: decoded cause");
            check(decoded.contains("x0   ffffffffffffffff"),
                    "64r: valid 0xFFFFFFFFFFFFFFFF register decoded cleanly");
            check(decoded.contains("#00 pc 00000000004524b0  /data/app/lib/arm64/libmain.so (gc_traverse_thread+18) (BuildId: abc123)"),
                    "64r: decoded crashing thread backtrace frame");
            int idxCrashThread = decoded.indexOf("--- Crashing Thread: tid=4217 name=particles ---");
            int idxOtherThread = decoded.indexOf("--- Thread: tid=4200 name=SDLThread ---");
            check(idxCrashThread > 0 && idxOtherThread > idxCrashThread,
                    "64r: crashing thread is emitted BEFORE secondary threads");

            // Batch 64r: Crashing thread appearing AFTER 130 non-crashing threads is still decoded FIRST
            byte[] manyThreadsPb = buildSyntheticTombstone(
                    "vendor/generic_arm64/generic:16/TEST/10000:user/release-keys",
                    "0",
                    1,
                    6000,
                    6999,
                    10250,
                    "u:r:untrusted_app:s0",
                    "org.te4.tome4",
                    "2026-12-21T05:02:00Z",
                    11, "SIGSEGV", 1, "SEGV_MAPERR", true, 0x0000000000000010L,
                    "",
                    "",
                    0,
                    130,
                    0xdeadbeefL);
            String decodedMany = DiagnosticLogManager.formatExitTrace(
                    manyThreadsPb, DiagnosticLogManager.EXIT_REASON_CRASH_NATIVE, 16 * 1024);
            check(decodedMany.contains("--- Crashing Thread: tid=6999 name=particles ---"),
                    "64r: crashing thread after 130 secondary threads is retained");
            check(decodedMany.contains("x0   00000000deadbeef"),
                    "64r: crashing thread after 130 secondary threads retains registers");
            check(decodedMany.contains("#00 pc 00000000004524b0"),
                    "64r: crashing thread after 130 secondary threads retains backtrace");

            // Batch 64: Large protobuf (> 64 KiB raw with huge memory dump before crashing thread)
            byte[] largeTombstone = buildSyntheticTombstone(
                    "vendor/generic_arm64/generic:16/TEST/10000:user/release-keys",
                    "0",
                    1,
                    5000,
                    5099,
                    10250,
                    "u:r:untrusted_app:s0",
                    "org.te4.tome4",
                    "2026-12-21T05:01:00Z",
                    11, "SIGSEGV", 1, "SEGV_MAPERR", true, 0x0000000000000008L,
                    "",
                    "",
                    80 * 1024,
                    1,
                    0xdeadbeefL);
            check(largeTombstone.length > 80 * 1024, "64: large tombstone exceeds 64 KiB raw");
            String decodedLarge = DiagnosticLogManager.formatExitTrace(
                    largeTombstone, DiagnosticLogManager.EXIT_REASON_CRASH_NATIVE, 4096);
            check(decodedLarge.contains("--- Crashing Thread: tid=5099 name=particles ---"),
                    "64: crashing thread past 64 KiB raw offset is decoded cleanly");
            check(decodedLarge.contains("#00 pc 00000000004524b0"),
                    "64: crashing thread PC preserved past 64 KiB raw memory dump");
            check(decodedLarge.getBytes(StandardCharsets.UTF_8).length <= 4096,
                    "64: formatted output strictly bounded by maxOutputBytes");

            // Batch 64 / 64r: Plain UTF-8 REASON_ANR trace passthrough including multi-byte UTF-8 across byte 4096
            StringBuilder anrSb = new StringBuilder();
            for (int i = 0; i < 4095; i++) anrSb.append('A');
            anrSb.append('\u4e2d'); // 3-byte UTF-8 char spanning bytes 4095..4097
            anrSb.append(" tail\n");
            String anrText = anrSb.toString();
            String anrOut = DiagnosticLogManager.formatExitTrace(
                    anrText.getBytes(StandardCharsets.UTF_8), DiagnosticLogManager.EXIT_REASON_ANR, 64 * 1024);
            check(anrText.equals(anrOut),
                    "64r: plain UTF-8 ANR trace with 3-byte char spanning 4096-byte boundary passes through unchanged");

            // Batch 64 / 64r: Truncated & malformed 11-byte varint protobuf wire data handled gracefully
            byte[] truncated = java.util.Arrays.copyOf(pbTombstone, 28);
            String truncOut = DiagnosticLogManager.formatExitTrace(
                    truncated, DiagnosticLogManager.EXIT_REASON_CRASH_NATIVE, 4096);
            check(truncOut != null && !truncOut.isEmpty(),
                    "64: truncated protobuf handled gracefully");
            byte[] malformed11ByteVarint = new byte[] {
                    0x08, // field 1, wire 0
                    (byte) 0x80, (byte) 0x80, (byte) 0x80, (byte) 0x80, (byte) 0x80,
                    (byte) 0x80, (byte) 0x80, (byte) 0x80, (byte) 0x80, (byte) 0x80, 0x01
            };
            String malOut = DiagnosticLogManager.formatExitTrace(
                    malformed11ByteVarint, DiagnosticLogManager.EXIT_REASON_CRASH_NATIVE, 4096);
            check(malOut.contains("unable to decode protobuf tombstone") && !malOut.contains("\uFFFD"),
                    "64r: malformed 11-byte varint rejected and falls back to clean hex summary without U+FFFD");

            // Batch 64r2 (R3): field 16 (threads, 130 entries with crashing tid=42 at entry #129) BEFORE field 6 (tid=42)
            byte[] outOfOrderPb = buildOutOfOrderTombstone(42, 130);
            String decodedOoo = DiagnosticLogManager.formatExitTrace(
                    outOfOrderPb, DiagnosticLogManager.EXIT_REASON_CRASH_NATIVE, 16 * 1024);
            check(decodedOoo.contains("--- Crashing Thread: tid=42 name=particles ---"),
                    "64r2/R3: crashing thread retained even when field 16 precedes field 6 and exceeds 128 threads");
            check(decodedOoo.contains("x0   00000000cafebabe") && decodedOoo.contains("#00 pc 00000000004524b0"),
                    "64r2/R3: out-of-order crashing thread retains registers and backtrace");
            check(!decodedOoo.contains("trace decode incomplete/truncated"),
                    "64r2/R8: valid complete out-of-order tombstone has no spurious truncation note");

            // Batch 69A: copyFileToOutputStream (Save to Device / ACTION_CREATE_DOCUMENT helper)
            File copySrc = new File(tmp, "export_src.txt");
            String copyPayload = "ToME4 diagnostic export payload\nline2\n";
            writeBytes(copySrc, copyPayload);
            java.io.ByteArrayOutputStream copyDst = new java.io.ByteArrayOutputStream();
            long copiedLen = DiagnosticLogManager.copyFileToOutputStream(copySrc, copyDst);
            check(copiedLen == copyPayload.getBytes(StandardCharsets.UTF_8).length
                    && copyPayload.equals(new String(copyDst.toByteArray(), StandardCharsets.UTF_8)),
                    "69A: copyFileToOutputStream streams exact file bytes");
            boolean copyMissingThrew = false;
            try {
                DiagnosticLogManager.copyFileToOutputStream(new File(tmp, "does-not-exist.txt"), copyDst);
            } catch (java.io.IOException expected) {
                copyMissingThrew = true;
            }
            check(copyMissingThrew, "69A: copyFileToOutputStream throws on missing source file");

            // Batch 69A: clampGestureExclusionRects enforces Android 200dp vertical cap per edge
            int maxEdgePx = 600; // e.g., 200dp at 3x density
            int vw = 2400, vh = 1080, strip = 144;
            int[] rawRects = new int[] {
                    // Left bottom D-pad: height 500 -> fits (leftUsed=500)
                    0, 580, 420, 1080,
                    // Right bottom hotkeys: height 700 -> clamped to 600 anchored to bottom [480..1080] (rightUsed=600)
                    1900, 380, 2400, 1080,
                    // Left top card: height 250 -> clamped to remaining 100 anchored to bottom [150..250] (leftUsed=600)
                    0, 0, 360, 250,
                    // Right top menu: rightUsed already 600 -> dropped
                    2000, 0, 2400, 180,
                    // Center dialog rect: touches neither edge -> ignored
                    800, 300, 1600, 700
            };
            int[] clamped = DiagnosticLogManager.clampGestureExclusionRects(rawRects, vw, vh, maxEdgePx, strip);
            check(clamped.length == 12, "69A: clampGestureExclusionRects keeps 3 budgeted edge rects (got " + (clamped.length / 4) + ")");
            check(clamped[0] == 0 && clamped[1] == 580 && clamped[2] == 420 && clamped[3] == 1080,
                    "69A: left bottom D-pad preserved intact");
            check(clamped[4] == 1900 && clamped[5] == 480 && clamped[6] == 2400 && clamped[7] == 1080,
                    "69A: right bottom hotkeys clamped to 200dp anchored to bottom");
            check(clamped[8] == 0 && clamped[9] == 150 && clamped[10] == 360 && clamped[11] == 250,
                    "69A: left top card trimmed to remaining 100px budget");
            int leftTotalH = (clamped[3] - clamped[1]) + (clamped[11] - clamped[9]);
            int rightTotalH = (clamped[7] - clamped[5]);
            check(leftTotalH <= maxEdgePx && rightTotalH <= maxEdgePx,
                    "69A: left/right edge totals strictly <= 200dp cap");
            check(DiagnosticLogManager.clampGestureExclusionRects(null, vw, vh, maxEdgePx, strip).length == 0,
                    "69A: null gesture exclusion input returns empty array");

            System.out.println("android_diag_log_host_test: ALL " + passed + " CHECKS PASSED");
        } finally {
            deleteRecursive(tmp);
        }
    }

    private static byte[] buildOutOfOrderTombstone(int crashingTid, int secondaryCount) throws Exception {
        java.io.ByteArrayOutputStream root = new java.io.ByteArrayOutputStream();
        pbWriteUint(root, 1, 1); // ARM64
        pbWriteString(root, 2, "vendor/generic_arm64/generic:16/TEST/10000:user/release-keys");
        // Emit field 16 (threads) BEFORE field 6 (tid)!
        for (int t = 0; t < secondaryCount; t++) {
            int otherTid = 1000 + t;
            java.io.ByteArrayOutputStream th = new java.io.ByteArrayOutputStream();
            pbWriteUint(th, 1, otherTid);
            pbWriteString(th, 2, "worker-" + t);
            java.io.ByteArrayOutputStream entry = new java.io.ByteArrayOutputStream();
            pbWriteUint(entry, 1, otherTid);
            pbWriteBytes(entry, 2, th.toByteArray());
            pbWriteBytes(root, 16, entry.toByteArray());
        }
        java.io.ByteArrayOutputStream crashTh = new java.io.ByteArrayOutputStream();
        pbWriteUint(crashTh, 1, crashingTid);
        pbWriteString(crashTh, 2, "particles");
        java.io.ByteArrayOutputStream reg0 = new java.io.ByteArrayOutputStream();
        pbWriteString(reg0, 1, "x0");
        pbWriteUint(reg0, 2, 0xcafebabeL);
        pbWriteBytes(crashTh, 3, reg0.toByteArray());
        java.io.ByteArrayOutputStream frame0 = new java.io.ByteArrayOutputStream();
        pbWriteUint(frame0, 1, 0x4524b0L);
        pbWriteString(frame0, 4, "gc_traverse_thread");
        pbWriteString(frame0, 6, "/data/app/lib/arm64/libmain.so");
        pbWriteBytes(crashTh, 4, frame0.toByteArray());
        java.io.ByteArrayOutputStream crashEntry = new java.io.ByteArrayOutputStream();
        pbWriteUint(crashEntry, 1, crashingTid);
        pbWriteBytes(crashEntry, 2, crashTh.toByteArray());
        pbWriteBytes(root, 16, crashEntry.toByteArray());

        // Now emit pid=1000 and tid=crashingTid AFTER field 16!
        pbWriteUint(root, 5, 1000);
        pbWriteUint(root, 6, crashingTid);
        pbWriteString(root, 9, "org.te4.tome4");
        return root.toByteArray();
    }

    private static void pbWriteVarint(java.io.ByteArrayOutputStream out, long value) {
        long v = value;
        while ((v & ~0x7FL) != 0) {
            out.write((int) ((v & 0x7F) | 0x80));
            v >>>= 7;
        }
        out.write((int) v);
    }

    private static void pbWriteTag(java.io.ByteArrayOutputStream out, int field, int wire) {
        pbWriteVarint(out, ((long) field << 3) | (wire & 7));
    }

    private static void pbWriteString(java.io.ByteArrayOutputStream out, int field, String s) throws Exception {
        byte[] b = s.getBytes(StandardCharsets.UTF_8);
        pbWriteTag(out, field, 2);
        pbWriteVarint(out, b.length);
        out.write(b);
    }

    private static void pbWriteBytes(java.io.ByteArrayOutputStream out, int field, byte[] b) throws Exception {
        pbWriteTag(out, field, 2);
        pbWriteVarint(out, b.length);
        out.write(b);
    }

    private static void pbWriteUint(java.io.ByteArrayOutputStream out, int field, long v) {
        pbWriteTag(out, field, 0);
        pbWriteVarint(out, v);
    }

    private static byte[] buildSyntheticTombstone(
            String fingerprint, String revision, int abi, int pid, int tid, int uid,
            String selinuxLabel, String proc, String ts,
            int sigNum, String sigName, int sigCode, String sigCodeName, boolean hasFault, long faultAddr,
            String abortMsg, String causeStr, int dummyDumpBytes, int secondaryThreadCount,
            long x0Val) throws Exception {
        java.io.ByteArrayOutputStream root = new java.io.ByteArrayOutputStream();
        // Official AOSP system/core/debuggerd/proto/tombstone.proto field numbers:
        pbWriteUint(root, 1, abi);                // field 1: arch
        pbWriteString(root, 2, fingerprint);      // field 2: build_fingerprint
        if (!revision.isEmpty()) pbWriteString(root, 3, revision); // field 3: revision
        pbWriteString(root, 4, ts);               // field 4: timestamp
        pbWriteUint(root, 5, pid);                // field 5: pid
        pbWriteUint(root, 6, tid);                // field 6: tid
        pbWriteUint(root, 7, uid);                // field 7: uid
        if (!selinuxLabel.isEmpty()) pbWriteString(root, 8, selinuxLabel); // field 8: selinux_label
        pbWriteString(root, 9, proc);             // field 9: command_line

        java.io.ByteArrayOutputStream sig = new java.io.ByteArrayOutputStream();
        pbWriteUint(sig, 1, sigNum);
        pbWriteString(sig, 2, sigName);
        pbWriteUint(sig, 3, sigCode);
        pbWriteString(sig, 4, sigCodeName);
        pbWriteUint(sig, 8, hasFault ? 1 : 0);
        pbWriteUint(sig, 9, faultAddr);
        pbWriteBytes(root, 10, sig.toByteArray());

        if (!abortMsg.isEmpty()) pbWriteString(root, 14, abortMsg);
        if (!causeStr.isEmpty()) {
            java.io.ByteArrayOutputStream cause = new java.io.ByteArrayOutputStream();
            pbWriteString(cause, 1, causeStr);
            pbWriteBytes(root, 15, cause.toByteArray());
        }

        // Secondary threads BEFORE the crashing thread (with optional >64 KiB memory dump field #5)
        for (int t = 0; t < secondaryThreadCount; t++) {
            int otherTid = pid + t;
            java.io.ByteArrayOutputStream otherTh = new java.io.ByteArrayOutputStream();
            pbWriteUint(otherTh, 1, otherTid);
            pbWriteString(otherTh, 2, t == 0 ? "SDLThread" : ("worker-" + t));
            java.io.ByteArrayOutputStream otherFrame = new java.io.ByteArrayOutputStream();
            pbWriteUint(otherFrame, 1, 0x1234L);
            pbWriteString(otherFrame, 4, "SDL_main");
            pbWriteString(otherFrame, 6, "/data/app/lib/arm64/libmain.so");
            pbWriteBytes(otherTh, 4, otherFrame.toByteArray());
            if (t == 0 && dummyDumpBytes > 0) {
                pbWriteBytes(otherTh, 5, new byte[dummyDumpBytes]);
            }
            java.io.ByteArrayOutputStream otherEntry = new java.io.ByteArrayOutputStream();
            pbWriteUint(otherEntry, 1, otherTid);
            pbWriteBytes(otherEntry, 2, otherTh.toByteArray());
            pbWriteBytes(root, 16, otherEntry.toByteArray());
        }

        // Crashing thread AFTER all secondary threads
        java.io.ByteArrayOutputStream crashTh = new java.io.ByteArrayOutputStream();
        pbWriteUint(crashTh, 1, tid);
        pbWriteString(crashTh, 2, "particles");
        java.io.ByteArrayOutputStream reg0 = new java.io.ByteArrayOutputStream();
        pbWriteString(reg0, 1, "x0");
        pbWriteUint(reg0, 2, x0Val);
        pbWriteBytes(crashTh, 3, reg0.toByteArray());
        java.io.ByteArrayOutputStream frame0 = new java.io.ByteArrayOutputStream();
        pbWriteUint(frame0, 1, 0x4524b0L);
        pbWriteUint(frame0, 2, 0x7a004524b0L);
        pbWriteString(frame0, 4, "gc_traverse_thread");
        pbWriteUint(frame0, 5, 18L);
        pbWriteString(frame0, 6, "/data/app/lib/arm64/libmain.so");
        pbWriteString(frame0, 8, "abc123");
        pbWriteBytes(crashTh, 4, frame0.toByteArray());
        java.io.ByteArrayOutputStream crashEntry = new java.io.ByteArrayOutputStream();
        pbWriteUint(crashEntry, 1, tid);
        pbWriteBytes(crashEntry, 2, crashTh.toByteArray());
        pbWriteBytes(root, 16, crashEntry.toByteArray());

        // Field 18: binary LogBuffer (must be skipped, never decoded as timestamp!)
        pbWriteString(root, 18, "binary-log-buffer-payload");
        return root.toByteArray();
    }

    private static byte[] buildStoredZipBytes(String entryName, String payloadStr, boolean tamperCrc) throws Exception {
        byte[] data = payloadStr.getBytes(StandardCharsets.UTF_8);
        java.util.zip.CRC32 crc = new java.util.zip.CRC32();
        crc.update(data);
        java.io.ByteArrayOutputStream baos = new java.io.ByteArrayOutputStream();
        try (java.util.zip.ZipOutputStream zos = new java.util.zip.ZipOutputStream(baos)) {
            ZipEntry e = new ZipEntry(entryName);
            e.setMethod(ZipEntry.STORED);
            e.setSize(data.length);
            e.setCompressedSize(data.length);
            e.setCrc(crc.getValue());
            zos.putNextEntry(e);
            zos.write(data);
            zos.closeEntry();
        }
        byte[] zipBytes = baos.toByteArray();
        if (tamperCrc) {
            // Flip 1 byte in stored payload right after local header (30 + entryName.length())
            int idx = 30 + entryName.getBytes(StandardCharsets.UTF_8).length;
            zipBytes[idx] = (byte) (zipBytes[idx] ^ 0x01);
        }
        return zipBytes;
    }

    private static byte[] buildZipBytes(String[][] entries) throws Exception {
        java.io.ByteArrayOutputStream baos = new java.io.ByteArrayOutputStream();
        try (java.util.zip.ZipOutputStream zos = new java.util.zip.ZipOutputStream(baos)) {
            for (String[] pair : entries) {
                zos.putNextEntry(new ZipEntry(pair[0]));
                if (pair[1] != null) {
                    zos.write(pair[1].getBytes(StandardCharsets.UTF_8));
                }
                zos.closeEntry();
            }
        }
        return baos.toByteArray();
    }

    private static void writeBytes(File f, String s) throws Exception {
        try (FileOutputStream fos = new FileOutputStream(f)) {
            fos.write(s.getBytes(StandardCharsets.UTF_8));
        }
    }

    private static Map<String, String> readZipEntries(File zipFile) throws Exception {
        Map<String, String> out = new HashMap<>();
        try (ZipFile zf = new ZipFile(zipFile)) {
            java.util.Enumeration<? extends ZipEntry> en = zf.entries();
            while (en.hasMoreElements()) {
                ZipEntry e = en.nextElement();
                try (InputStream is = zf.getInputStream(e)) {
                    byte[] bytes = is.readAllBytes();
                    out.put(e.getName(), new String(bytes, StandardCharsets.UTF_8));
                }
            }
        }
        return out;
    }

    private static void deleteRecursive(File f) {
        if (f == null || !f.exists()) return;
        if (f.isDirectory()) {
            File[] children = f.listFiles();
            if (children != null) {
                for (File c : children) deleteRecursive(c);
            }
        }
        //noinspection ResultOfMethodCallIgnored
        f.delete();
    }
}
