import org.te4.tome4.PatchImportManager;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

public class android_patch_import_host_test {
    private static int passed = 0;
    private static int failed = 0;

    private static void check(boolean cond, String label) {
        if (cond) {
            passed++;
        } else {
            failed++;
            System.err.println("FAIL: " + label);
        }
    }

    private static byte[] utf8(String s) {
        return s.getBytes(StandardCharsets.UTF_8);
    }

    private static String sha256Hex(byte[] data) throws Exception {
        MessageDigest md = MessageDigest.getInstance("SHA-256");
        byte[] d = md.digest(data);
        StringBuilder sb = new StringBuilder(64);
        for (byte b : d) {
            sb.append(String.format("%02x", b & 0xFF));
        }
        return sb.toString();
    }

    private static byte[] buildDeflatedZip(Map<String, byte[]> entries) throws IOException {
        ByteArrayOutputStream baos = new ByteArrayOutputStream();
        try (ZipOutputStream zos = new ZipOutputStream(baos)) {
            for (Map.Entry<String, byte[]> e : entries.entrySet()) {
                ZipEntry ze = new ZipEntry(e.getKey());
                zos.putNextEntry(ze);
                if (e.getValue() != null) {
                    zos.write(e.getValue());
                }
                zos.closeEntry();
            }
        }
        return baos.toByteArray();
    }

    /** Builds a raw ZIP32 STORED archive without data descriptors (flag=0), matching android_apk_pak.c. */
    private static byte[] buildStrictStoredZip(
            Map<String, byte[]> entries,
            int overrideFlags,
            byte[] extraField,
            boolean forceNonEmptyDir) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        ByteArrayOutputStream cd = new ByteArrayOutputStream();
        byte[] extra = extraField != null ? extraField : new byte[0];
        int count = 0;
        for (Map.Entry<String, byte[]> e : entries.entrySet()) {
            String name = e.getKey();
            byte[] nameBytes = utf8(name);
            byte[] data = e.getValue() != null ? e.getValue() : new byte[0];
            if (name.endsWith("/") && !forceNonEmptyDir) {
                data = new byte[0];
            }
            CRC32 crc = new CRC32();
            crc.update(data);
            long crcVal = crc.getValue();
            int lfhOff = out.size();

            ByteBuffer lfh = ByteBuffer.allocate(30).order(ByteOrder.LITTLE_ENDIAN);
            lfh.putInt(0x04034b50);
            lfh.putShort((short) 20);
            lfh.putShort((short) overrideFlags);
            lfh.putShort((short) 0); // STORED
            lfh.putShort((short) 0);
            lfh.putShort((short) 0);
            lfh.putInt((int) crcVal);
            lfh.putInt(data.length);
            lfh.putInt(data.length);
            lfh.putShort((short) nameBytes.length);
            lfh.putShort((short) extra.length);
            out.write(lfh.array());
            out.write(nameBytes);
            out.write(extra);
            out.write(data);

            ByteBuffer cdh = ByteBuffer.allocate(46).order(ByteOrder.LITTLE_ENDIAN);
            cdh.putInt(0x02014b50);
            cdh.putShort((short) 20);
            cdh.putShort((short) 20);
            cdh.putShort((short) overrideFlags);
            cdh.putShort((short) 0); // STORED
            cdh.putShort((short) 0);
            cdh.putShort((short) 0);
            cdh.putInt((int) crcVal);
            cdh.putInt(data.length);
            cdh.putInt(data.length);
            cdh.putShort((short) nameBytes.length);
            cdh.putShort((short) extra.length);
            cdh.putShort((short) 0);
            cdh.putShort((short) 0);
            cdh.putShort((short) 0);
            cdh.putInt(0);
            cdh.putInt(lfhOff);
            cd.write(cdh.array());
            cd.write(nameBytes);
            cd.write(extra);
            count++;
        }
        int cdOff = out.size();
        byte[] cdBytes = cd.toByteArray();
        out.write(cdBytes);

        ByteBuffer eocd = ByteBuffer.allocate(22).order(ByteOrder.LITTLE_ENDIAN);
        eocd.putInt(0x06054b50);
        eocd.putShort((short) 0);
        eocd.putShort((short) 0);
        eocd.putShort((short) count);
        eocd.putShort((short) count);
        eocd.putInt(cdBytes.length);
        eocd.putInt(cdOff);
        eocd.putShort((short) 0);
        out.write(eocd.array());
        return out.toByteArray();
    }

    private static byte[] makeValidPatch(
            String patchId, int version, int minAbi, Map<String, byte[]> files, boolean includeSha) throws Exception {
        StringBuilder json = new StringBuilder();
        json.append("{\n");
        json.append("  \"format\": 1,\n");
        json.append("  \"patch_id\": \"").append(patchId).append("\",\n");
        json.append("  \"patch_version\": ").append(version).append(",\n");
        json.append("  \"min_native_abi\": ").append(minAbi).append(",\n");
        json.append("  \"base_app_version\": \"1.7.6-sdl3\",\n");
        json.append("  \"description\": \"Test hotfix\"\n");
        if (includeSha) {
            json.setLength(json.length() - 1);
            json.append(",\n  \"sha256\": {\n");
            int idx = 0;
            for (Map.Entry<String, byte[]> e : files.entrySet()) {
                if (idx++ > 0) json.append(",\n");
                json.append("    \"").append(e.getKey()).append("\": \"")
                        .append(sha256Hex(e.getValue())).append("\"");
            }
            json.append("\n  }\n");
        }
        json.append("}\n");

        Map<String, byte[]> all = new LinkedHashMap<>();
        all.put("patch.json", utf8(json.toString()));
        all.putAll(files);
        return buildDeflatedZip(all);
    }

    private static void deleteRec(File f) {
        if (f == null || !f.exists()) return;
        File[] kids = f.listFiles();
        if (kids != null) {
            for (File k : kids) deleteRec(k);
        }
        //noinspection ResultOfMethodCallIgnored
        f.delete();
    }

    public static void main(String[] args) throws Exception {
        File tmpRoot = Files.createTempDirectory("te4_patch_host_test_").toFile();
        try {
            final String fp1 = "apk:1:1.7.6-sdl3:1000";
            final String fp2 = "apk:2:1.7.6-sdl3:2000";

            File filesDir = new File(tmpRoot, "files");
            // 1. Valid .teap stages as pending (NOT active yet) with immutable generation file
            Map<String, byte[]> engineOnlyFiles = new LinkedHashMap<>();
            engineOnlyFiles.put("game/engines/default/engine/SavefilePipe.lua", utf8("-- patched\n"));
            byte[] enginePatch = makeValidPatch("hotfix-eng", 1, 1, engineOnlyFiles, true);

            PatchImportManager.ImportResult rStage = PatchImportManager.importPatch(
                    filesDir, "hotfix-eng.teap", new ByteArrayInputStream(enginePatch), 1, fp1);
            check(rStage.status == PatchImportManager.Status.OK
                    && rStage.metadata != null
                    && !rStage.metadata.requiresTomeConfirm
                    && rStage.metadata.file.startsWith("gen_"),
                    "valid .teap staged as immutable generation");
            PatchImportManager.PatchState st1 = PatchImportManager.getPatchState(filesDir);
            check(st1 != null && st1.active == null && st1.pending != null && "install".equals(st1.pending.action),
                    "new patch sits in pending before restart");

            // 2. Startup promotes pending -> active; boot guard counts 1, 2, then AUTO_ROLLED_BACK on 3
            PatchImportManager.StartupPatchResult b1 = PatchImportManager.prepareStartupPatch(filesDir, 1, fp1);
            check(b1.state == PatchImportManager.StartupState.ACTIVE
                    && b1.activePatchPath != null
                    && b1.bootToken != null && !b1.bootToken.isEmpty()
                    && b1.metadata.pendingBoots == 1,
                    "boot 1 promotes staged patch and sets pendingBoots=1");
            File genAFile = new File(b1.activePatchPath);
            check(genAFile.isFile(), "active generation file exists on disk");

            // B1: Importing patch B while A is mounted MUST NOT overwrite or delete A's generation file!
            Map<String, byte[]> tomeFiles = new LinkedHashMap<>();
            tomeFiles.put("game/modules/tome/data/general/objects/scrolls.lua", utf8("-- tome patched\n"));
            byte[] tomePatch = makeValidPatch("hotfix-tome", 2, 1, tomeFiles, true);
            PatchImportManager.ImportResult rStageB = PatchImportManager.importPatch(
                    filesDir, "hotfix-tome.teap", new ByteArrayInputStream(tomePatch), 1, fp1);
            check(rStageB.status == PatchImportManager.Status.OK && rStageB.metadata.requiresTomeConfirm,
                    "B1: tome patch staged with requiresTomeConfirm=true");
            check(genAFile.isFile(), "B1: currently mounted generation A untouched after staging B");

            // B2: confirmPatchBoot rejects wrong/missing bootToken
            check(!PatchImportManager.confirmPatchBoot(filesDir, null, "boot"), "B2: null token rejected");
            check(!PatchImportManager.confirmPatchBoot(filesDir, "wrong-token", "boot"), "B2: wrong token rejected");
            check(PatchImportManager.confirmPatchBoot(filesDir, b1.bootToken, "boot"),
                    "B2: matching bootToken confirms engine-only patch A");
            // Pending B must still be unverified!
            PatchImportManager.PatchState stAfterConfirmA = PatchImportManager.getPatchState(filesDir);
            check(stAfterConfirmA.active.verified && stAfterConfirmA.pending != null
                    && !stAfterConfirmA.pending.installMeta.verified,
                    "B2: confirming A never marks pending B verified");

            // 3. Restart promotes B (requires_tome_confirm = true): boot stage alone does NOT verify B (Major-2)!
            PatchImportManager.StartupPatchResult tb1 = PatchImportManager.prepareStartupPatch(filesDir, 1, fp1);
            check(tb1.state == PatchImportManager.StartupState.ACTIVE
                    && "hotfix-tome".equals(tb1.metadata.patchId)
                    && tb1.metadata.requiresTomeConfirm
                    && tb1.metadata.pendingBoots == 1,
                    "Major-2: tome patch promoted on restart");
            check(!genAFile.exists(), "obsolete generation A pruned after promotion of B");
            check(PatchImportManager.confirmPatchBoot(filesDir, tb1.bootToken, "boot"),
                    "Major-2: boot stage confirmation accepted");
            PatchImportManager.PatchMetadata metaAfterBoot = PatchImportManager.getInstalledPatchMetadata(filesDir);
            check(metaAfterBoot != null && metaAfterBoot.bootConfirmed && !metaAfterBoot.verified,
                    "Major-2: boot stage alone keeps tome patch unverified until tome loads");

            // Boot 2 without tome confirmation -> pendingBoots=2; Boot 3 -> AUTO_ROLLED_BACK!
            PatchImportManager.StartupPatchResult tb2 = PatchImportManager.prepareStartupPatch(filesDir, 1, fp1);
            check(tb2.state == PatchImportManager.StartupState.ACTIVE && tb2.metadata.pendingBoots == 2,
                    "Major-2: second boot without tome confirm increments pendingBoots to 2");
            PatchImportManager.StartupPatchResult tb3 = PatchImportManager.prepareStartupPatch(filesDir, 1, fp1);
            check(tb3.state == PatchImportManager.StartupState.AUTO_ROLLED_BACK
                    && "hotfix-tome".equals(tb3.metadata.patchId)
                    && new File(filesDir, "patches/disabled_after_crash.teap").isFile(),
                    "Major-2: third boot without tome confirm auto-rolls back tome patch");

            // 4. Re-install tome patch, confirm with stage="tome" -> verified=true; then baseFingerprint change retires it (Blocker-1)!
            PatchImportManager.importPatch(filesDir, "hotfix-tome.teap", new ByteArrayInputStream(tomePatch), 1, fp1);
            PatchImportManager.StartupPatchResult tv1 = PatchImportManager.prepareStartupPatch(filesDir, 1, fp1);
            check(PatchImportManager.confirmPatchBoot(filesDir, tv1.bootToken, "tome"),
                    "Major-2: tome stage confirms tome patch");
            check(PatchImportManager.getInstalledPatchMetadata(filesDir).verified,
                    "Major-2: tome patch marked verified after tome stage");
            PatchImportManager.StartupPatchResult fpChanged = PatchImportManager.prepareStartupPatch(filesDir, 1, fp2);
            check(fpChanged.state == PatchImportManager.StartupState.AUTO_RETIRED_BASE_CHANGED,
                    "Blocker-1: baseFingerprint change auto-retires verified patch");

            // 5. Staged rollback preserves active generation until restart (B1)
            PatchImportManager.importPatch(filesDir, "hotfix-eng.teap", new ByteArrayInputStream(enginePatch), 1, fp2);
            PatchImportManager.StartupPatchResult rbPre = PatchImportManager.prepareStartupPatch(filesDir, 1, fp2);
            File mountedBeforeRb = new File(rbPre.activePatchPath);
            check(PatchImportManager.stageRollbackPatch(filesDir), "B1: stageRollbackPatch returns true");
            check(mountedBeforeRb.isFile(), "B1: stageRollbackPatch keeps active generation intact in-process");
            PatchImportManager.StartupPatchResult rbPost = PatchImportManager.prepareStartupPatch(filesDir, 1, fp2);
            check(rbPost.state == PatchImportManager.StartupState.INACTIVE && !mountedBeforeRb.exists(),
                    "B1: next startup executes staged rollback and prunes generation");

            // 6. Negative manifest & entry tests: M6 (missing sha256), N1 (bad unicode escape +001), M5 (discovery manifests), ABI, tamper
            File rejDir = new File(tmpRoot, "rej");
            byte[] noShaPatch = makeValidPatch("no-sha", 1, 1, engineOnlyFiles, false);
            check(PatchImportManager.importPatch(rejDir, "n.teap", new ByteArrayInputStream(noShaPatch), 1, fp1).status
                    == PatchImportManager.Status.INVALID_MANIFEST,
                    "M6: format=1 patch without sha256 map rejected");

            Map<String, byte[]> badUnicode = new LinkedHashMap<>();
            badUnicode.put("patch.json", utf8(
                    "{\"format\":1,\"patch_id\":\"u1\",\"patch_version\":1,\"min_native_abi\":1,"
                            + "\"description\":\"\\u+001\",\"sha256\":{\"game/loader/init.lua\":\""
                            + sha256Hex(utf8("x")) + "\"}}"));
            badUnicode.put("game/loader/init.lua", utf8("x"));
            check(PatchImportManager.importPatch(rejDir, "u.teap", new ByteArrayInputStream(buildDeflatedZip(badUnicode)), 1, fp1).status
                    == PatchImportManager.Status.INVALID_MANIFEST,
                    "N1: \\u+001 invalid unicode escape rejected");

            // M5: discovery manifests rejected
            for (String dm : new String[] {
                    "game/engines/default/engine/version.lua",
                    "game/modules/tome/init.lua",
                    "game/engines/default/modules/boot/init.lua"
            }) {
                Map<String, byte[]> dmFiles = new LinkedHashMap<>();
                dmFiles.put(dm, utf8("return 1\n"));
                byte[] dmPatch = makeValidPatch("dm", 1, 1, dmFiles, true);
                check(PatchImportManager.importPatch(rejDir, "dm.teap", new ByteArrayInputStream(dmPatch), 1, fp1).status
                        == PatchImportManager.Status.INVALID_ENTRIES,
                        "M5: discovery manifest rejected: " + dm);
            }

            // ABI incompatibility
            byte[] abi2 = makeValidPatch("abi2", 1, 2, engineOnlyFiles, true);
            PatchImportManager.ImportResult rAbi = PatchImportManager.importPatch(
                    rejDir, "abi2.teap", new ByteArrayInputStream(abi2), 1, fp1);
            check(rAbi.status == PatchImportManager.Status.INCOMPATIBLE_NATIVE_ABI && rAbi.requiredNativeAbi == 2,
                    "min_native_abi > currentNativeAbi rejected");

            // 7. Strict 1:1 ZIP32 STORED te4-assets.pak validation (M1 / Blocker-2)
            File pakDir = new File(tmpRoot, "pak");
            Map<String, byte[]> validPakEntries = new LinkedHashMap<>();
            validPakEntries.put("bootstrap/", new byte[0]);
            validPakEntries.put("bootstrap/boot.lua", utf8("print('boot')\n"));
            validPakEntries.put("game/", new byte[0]);
            validPakEntries.put("game/thirdparty/", new byte[0]);
            validPakEntries.put("game/loader/init.lua", utf8("print('loader')\n"));
            validPakEntries.put("game/modules/tome/init.lua", utf8("short_name='tome'\n"));
            byte[] validPak = buildStrictStoredZip(validPakEntries, 0, null, false);

            // Stage an active patch first to confirm importBaseAssetsPak stages rollback (Blocker-1)
            PatchImportManager.importPatch(pakDir, "p.teap", new ByteArrayInputStream(enginePatch), 1, fp1);
            PatchImportManager.prepareStartupPatch(pakDir, 1, fp1);

            PatchImportManager.ImportResult rPak = PatchImportManager.importBaseAssetsPak(
                    pakDir, new ByteArrayInputStream(validPak), null);
            check(rPak.status == PatchImportManager.Status.OK
                    && PatchImportManager.findUsableExternalBaseAssets(pakDir, null) != null,
                    "M1: strict ZIP32 STORED te4-assets.pak with explicit dirs installs cleanly");
            PatchImportManager.PatchState stAfterPak = PatchImportManager.getPatchState(pakDir);
            check(stAfterPak != null && stAfterPak.pending != null && "rollback".equals(stAfterPak.pending.action),
                    "Blocker-1: importBaseAssetsPak automatically stages rollback of previous patch");

            // Negative pak checks: missing explicit dir, data descriptor flag 0x0008, non-empty dir, ZIP64 extra
            File badPakDir = new File(tmpRoot, "badpak");
            Map<String, byte[]> noExplicitDir = new LinkedHashMap<>();
            noExplicitDir.put("bootstrap/boot.lua", utf8("print('boot')\n"));
            noExplicitDir.put("game/loader/init.lua", utf8("print('loader')\n"));
            noExplicitDir.put("game/modules/tome/init.lua", utf8("short_name='tome'\n"));
            check(PatchImportManager.importBaseAssetsPak(
                    badPakDir, new ByteArrayInputStream(buildStrictStoredZip(noExplicitDir, 0, null, false)), null).status
                    == PatchImportManager.Status.INVALID_ENTRIES,
                    "M1: te4-assets.pak missing explicit bootstrap/ game/ game/thirdparty/ dirs rejected");

            check(PatchImportManager.importBaseAssetsPak(
                    badPakDir, new ByteArrayInputStream(buildStrictStoredZip(validPakEntries, 0x0008, null, false)), null).status
                    == PatchImportManager.Status.INVALID_ARCHIVE,
                    "M1: te4-assets.pak with data descriptor flag 0x0008 rejected");

            Map<String, byte[]> nonEmptyDir = new LinkedHashMap<>(validPakEntries);
            nonEmptyDir.put("bootstrap/", utf8("bad"));
            check(PatchImportManager.importBaseAssetsPak(
                    badPakDir, new ByteArrayInputStream(buildStrictStoredZip(nonEmptyDir, 0, null, true)), null).status
                    == PatchImportManager.Status.INVALID_ARCHIVE,
                    "M1: te4-assets.pak with non-empty directory entry rejected");

            byte[] zip64Extra = new byte[] { 0x01, 0x00, 0x00, 0x00 };
            check(PatchImportManager.importBaseAssetsPak(
                    badPakDir, new ByteArrayInputStream(buildStrictStoredZip(validPakEntries, 0, zip64Extra, false)), null).status
                    == PatchImportManager.Status.INVALID_ARCHIVE,
                    "M1: te4-assets.pak with ZIP64 extra field 0x0001 rejected");

            // Blocker-2: findUsableExternalBaseAssets rejects corrupt/empty te4-assets.pak
            File corruptPakDir = new File(tmpRoot, "corruptpak");
            //noinspection ResultOfMethodCallIgnored
            corruptPakDir.mkdirs();
            Files.write(new File(corruptPakDir, "te4-assets.pak").toPath(), utf8("not a zip"));
            check(PatchImportManager.findUsableExternalBaseAssets(corruptPakDir, null) == null,
                    "Blocker-2: findUsableExternalBaseAssets rejects corrupt te4-assets.pak");

            // R1: Flipping a byte inside a STORED payload (keeping CD & LFH headers consistent) MUST be rejected!
            byte[] flippedPak = validPak.clone();
            int bootIdx = new String(flippedPak, StandardCharsets.ISO_8859_1).indexOf("print('boot')");
            check(bootIdx > 0, "R1: located STORED payload offset in validPak");
            if (bootIdx > 0) {
                flippedPak[bootIdx] ^= 0x01;
                check(PatchImportManager.importBaseAssetsPak(
                        badPakDir, new ByteArrayInputStream(flippedPak), null).status
                        == PatchImportManager.Status.INVALID_ARCHIVE,
                        "R1: flipped payload byte detected by streaming CRC-32 check");
            }

            // R2: Corrupt state.json on disk -> importPatch preserves existing generation files instead of pruning
            File r2Dir = new File(tmpRoot, "r2_corrupt_state");
            File r2Gens = new File(r2Dir, "patches/generations");
            //noinspection ResultOfMethodCallIgnored
            r2Gens.mkdirs();
            File existingGen = new File(r2Gens, "gen_1000_1.teap");
            Files.write(existingGen.toPath(), enginePatch);
            Files.write(new File(r2Dir, "patches/state.json").toPath(), utf8("{corrupt json!"));
            PatchImportManager.ImportResult r2Res = PatchImportManager.importPatch(
                    r2Dir, "new.teap", new ByteArrayInputStream(enginePatch), 1, fp1);
            check(r2Res.status == PatchImportManager.Status.OK && existingGen.isFile(),
                    "R2: corrupt state.json preserves existing generation files during importPatch");

            // R10: Non-generation file in generations/ (e.g. README.txt) is NOT deleted by pruning
            File r10Keep = new File(filesDir, "patches/generations/README.txt");
            //noinspection ResultOfMethodCallIgnored
            r10Keep.getParentFile().mkdirs();
            Files.write(r10Keep.toPath(), utf8("do not delete"));
            PatchImportManager.prepareStartupPatch(filesDir, 1, fp2);
            check(r10Keep.isFile(), "R10: non-generation file in generations/ preserved during pruning");

            // S1: Empty mandatory sentinel file (game/loader/init.lua 0 bytes) MUST be rejected!
            Map<String, byte[]> emptySentinelPak = new LinkedHashMap<>(validPakEntries);
            emptySentinelPak.put("game/loader/init.lua", new byte[0]);
            check(PatchImportManager.importBaseAssetsPak(
                    badPakDir, new ByteArrayInputStream(buildStrictStoredZip(emptySentinelPak, 0, null, false)), null).status
                    == PatchImportManager.Status.INVALID_ARCHIVE,
                    "S1: empty mandatory sentinel game/loader/init.lua rejected");

            // S3 + T1: prepareStartupPatch() with corrupt state.json returns CORRUPT_DISABLED,
            // quarantines state.corrupt.json, preserves generations/gen_*.teap across BOTH startups,
            // and explicit stageRollbackPatch() clears state.corrupt.json.
            File s3Dir = new File(tmpRoot, "s3_corrupt_startup");
            File s3Gens = new File(s3Dir, "patches/generations");
            //noinspection ResultOfMethodCallIgnored
            s3Gens.mkdirs();
            File s3GenFile = new File(s3Gens, "gen_2000_1.teap");
            Files.write(s3GenFile.toPath(), enginePatch);
            Files.write(new File(s3Dir, "patches/state.json").toPath(), utf8("{broken"));
            File s3CorruptFile = new File(s3Dir, "patches/state.corrupt.json");
            PatchImportManager.StartupPatchResult s3Res = PatchImportManager.prepareStartupPatch(s3Dir, 1, fp1);
            check(s3Res.state == PatchImportManager.StartupState.CORRUPT_DISABLED
                    && s3CorruptFile.isFile() && s3GenFile.isFile(),
                    "S3/T1: first prepareStartupPatch quarantines state.corrupt.json and preserves gen_*.teap");
            PatchImportManager.StartupPatchResult s3Res2 = PatchImportManager.prepareStartupPatch(s3Dir, 1, fp1);
            check(s3Res2.state == PatchImportManager.StartupState.INACTIVE
                    && s3CorruptFile.isFile() && s3GenFile.isFile(),
                    "T1: second prepareStartupPatch keeps state.corrupt.json and preserves gen_*.teap");
            boolean clearedCorrupt = PatchImportManager.stageRollbackPatch(s3Dir);
            check(clearedCorrupt && !s3CorruptFile.exists() && !s3GenFile.exists(),
                    "T1: explicit stageRollbackPatch clears state.corrupt.json and prunes obsolete generations");

            // T4: Epoch-aware retireActivePatch preserves concurrently staged pending patch & its gen_*.teap
            File t4Dir = new File(tmpRoot, "t4_epoch_retire");
            PatchImportManager.ImportResult t4Imp1 = PatchImportManager.importPatch(
                    t4Dir, "old.teap", new ByteArrayInputStream(enginePatch), 1, fp1);
            check(t4Imp1.status == PatchImportManager.Status.OK, "T4: staged initial patch");
            PatchImportManager.StartupPatchResult t4Act1 = PatchImportManager.prepareStartupPatch(t4Dir, 1, fp1);
            check(t4Act1.state == PatchImportManager.StartupState.ACTIVE, "T4: activated initial patch");
            final String[] stagedGenName = new String[1];
            PatchImportManager.testHookBeforeRetireForTesting = () -> {
                PatchImportManager.ImportResult conc = PatchImportManager.importPatch(
                        t4Dir, "concurrent_new.teap", new ByteArrayInputStream(tomePatch), 1, fp2);
                if (conc.status == PatchImportManager.Status.OK && conc.metadata != null) {
                    stagedGenName[0] = conc.metadata.file;
                }
            };
            PatchImportManager.StartupPatchResult t4Retire;
            try {
                // Base fingerprint changed fp1 -> fp2 triggers Phase 2 retirement while hook stages a new pending patch
                t4Retire = PatchImportManager.prepareStartupPatch(t4Dir, 1, fp2);
            } finally {
                PatchImportManager.testHookBeforeRetireForTesting = null;
            }
            PatchImportManager.PatchState t4PostState = PatchImportManager.getPatchState(t4Dir);
            File t4PendingGen = stagedGenName[0] != null
                    ? new File(t4Dir, "patches/generations/" + stagedGenName[0]) : null;
            check(t4Retire.state == PatchImportManager.StartupState.AUTO_RETIRED_BASE_CHANGED
                    && t4PostState != null && t4PostState.active == null
                    && t4PostState.pending != null && "install".equals(t4PostState.pending.action)
                    && t4PostState.pending.installMeta != null
                    && stagedGenName[0] != null && stagedGenName[0].equals(t4PostState.pending.installMeta.file)
                    && t4PendingGen != null && t4PendingGen.isFile(),
                    "T4: epoch-aware retirement preserves concurrently staged pending patch and its generation file");

            // Batch 69A: te4-code.pak sync/stamp cache, Thin APK fingerprint retirement,
            // media-only + legacy full pak validation, bad-magic preflight, cancel flag, CRC progress,
            // and corrupt state clear helpers.
            File b69aDir = new File(tmpRoot, "batch69a_code_media");
            Map<String, byte[]> codePakEntries = new LinkedHashMap<>();
            codePakEntries.put("bootstrap/", null);
            codePakEntries.put("bootstrap/boot.lua", utf8("-- code pak boot v1\n"));
            codePakEntries.put("game/loader/init.lua", utf8("-- loader v1\n"));
            codePakEntries.put("game/modules/tome/init.lua", utf8("-- tome v1\n"));
            byte[] codePakV1 = buildDeflatedZip(codePakEntries);
            codePakEntries.put("bootstrap/boot.lua", utf8("-- code pak boot v2\n"));
            byte[] codePakV2 = buildDeflatedZip(codePakEntries);

            final AtomicInteger openCount = new AtomicInteger(0);
            PatchImportManager.CodePakSyncResult sync1 = PatchImportManager.syncBundledCodePak(
                    b69aDir, "v1:1:1000:" + codePakV1.length, () -> {
                        openCount.incrementAndGet();
                        return new ByteArrayInputStream(codePakV1);
                    });
            check(sync1.extracted && sync1.file.isFile() && sync1.sha256.length() == 64 && openCount.get() == 1,
                    "69A: initial syncBundledCodePak extracts te4-code.pak and computes SHA-256");

            PatchImportManager.CodePakSyncResult sync2 = PatchImportManager.syncBundledCodePak(
                    b69aDir, "v1:1:1000:" + codePakV1.length, () -> {
                        openCount.incrementAndGet();
                        return new ByteArrayInputStream(codePakV1);
                    });
            check(!sync2.extracted && sync2.sha256.equals(sync1.sha256) && openCount.get() == 1,
                    "69A: repeated syncBundledCodePak hits stamp cache with zero stream opens");

            PatchImportManager.CodePakSyncResult sync3 = PatchImportManager.syncBundledCodePak(
                    b69aDir, "v1:1:2000:" + codePakV2.length, () -> {
                        openCount.incrementAndGet();
                        return new ByteArrayInputStream(codePakV2);
                    });
            check(sync3.extracted && !sync3.sha256.equals(sync1.sha256) && openCount.get() == 2,
                    "69A: upgraded Thin APK stamp re-extracts te4-code.pak with new SHA-256");

            // Media-only te4-assets.pak (no bootstrap/ or .lua) accepted with allowMediaOnly=true, rejected with false
            Map<String, byte[]> mediaPakMap = new LinkedHashMap<>();
            mediaPakMap.put("game/", null);
            mediaPakMap.put("game/engines/", null);
            mediaPakMap.put("game/engines/default/", null);
            mediaPakMap.put("game/engines/default/data/", null);
            mediaPakMap.put("game/engines/default/data/font/", null);
            mediaPakMap.put("game/engines/default/data/font/DroidSans.ttf", utf8("TTF_FONT_BYTES_123456"));
            mediaPakMap.put("game/modules/", null);
            mediaPakMap.put("game/modules/tome/", null);
            mediaPakMap.put("game/modules/tome/data/", null);
            mediaPakMap.put("game/modules/tome/data/gfx/", null);
            mediaPakMap.put("game/modules/tome/data/gfx/ui.png", utf8("PNG_MEDIA_BYTES_123456"));
            mediaPakMap.put("game/modules/tome/data/music/", null);
            mediaPakMap.put("game/modules/tome/data/music/Alchemist.ogg", utf8("OGG_AUDIO_BYTES_123456"));
            byte[] mediaOnlyPak = buildStrictStoredZip(mediaPakMap, 0, null, false);

            File mediaRejectDir = new File(tmpRoot, "b69a_media_reject");
            PatchImportManager.ImportResult rMediaNoCode = PatchImportManager.importBaseAssetsPak(
                    mediaRejectDir, new ByteArrayInputStream(mediaOnlyPak), false, null);
            check(rMediaNoCode.status == PatchImportManager.Status.INVALID_ENTRIES,
                    "69A: media-only te4-assets.pak rejected when allowMediaOnly=false");

            File mediaAcceptDir = new File(tmpRoot, "b69a_media_accept");
            final AtomicInteger copyCbCount = new AtomicInteger(0);
            final AtomicInteger verifyCbCount = new AtomicInteger(0);
            PatchImportManager.ImportResult rMediaWithCode = PatchImportManager.importBaseAssetsPak(
                    mediaAcceptDir,
                    new ByteArrayInputStream(mediaOnlyPak),
                    mediaOnlyPak.length,
                    true,
                    new AtomicBoolean(false),
                    new PatchImportManager.PakProgressListener() {
                        @Override
                        public void onCopyProgress(long bytesCopied, long expectedTotalBytes) {
                            copyCbCount.incrementAndGet();
                        }

                        @Override
                        public void onVerifyProgress(long bytesVerified, long totalBytes) {
                            verifyCbCount.incrementAndGet();
                        }
                    });
            check(rMediaWithCode.status == PatchImportManager.Status.OK
                    && copyCbCount.get() >= 1 && verifyCbCount.get() >= 2,
                    "69A: media-only te4-assets.pak accepted when allowMediaOnly=true with copy+CRC progress callbacks");

            // Legacy full te4-assets.pak still accepted when allowMediaOnly=true
            Map<String, byte[]> fullPakMap = new LinkedHashMap<>();
            fullPakMap.put("bootstrap/", null);
            fullPakMap.put("bootstrap/boot.lua", utf8("-- boot"));
            fullPakMap.put("game/", null);
            fullPakMap.put("game/thirdparty/", null);
            fullPakMap.put("game/loader/", null);
            fullPakMap.put("game/loader/init.lua", utf8("-- loader"));
            fullPakMap.put("game/modules/", null);
            fullPakMap.put("game/modules/tome/", null);
            fullPakMap.put("game/modules/tome/init.lua", utf8("-- tome"));
            byte[] legacyFullPak = buildStrictStoredZip(fullPakMap, 0, null, false);
            File legacyCompatDir = new File(tmpRoot, "b69a_legacy_full_compat");
            PatchImportManager.ImportResult rLegacyCompat = PatchImportManager.importBaseAssetsPak(
                    legacyCompatDir, new ByteArrayInputStream(legacyFullPak), legacyFullPak.length, true, null, null);
            check(rLegacyCompat.status == PatchImportManager.Status.OK,
                    "69A: legacy full te4-assets.pak remains accepted when allowMediaOnly=true");

            // Media-only pak missing fonts must still be rejected
            Map<String, byte[]> mediaNoFontMap = new LinkedHashMap<>();
            mediaNoFontMap.put("game/", null);
            mediaNoFontMap.put("game/modules/tome/data/gfx/ui.png", utf8("PNG_ONLY"));
            mediaNoFontMap.put("game/modules/tome/data/music/Alchemist.ogg", utf8("OGG_ONLY"));
            byte[] mediaNoFontPak = buildStrictStoredZip(mediaNoFontMap, 0, null, false);
            File mediaNoFontDir = new File(tmpRoot, "b69a_media_nofont");
            PatchImportManager.ImportResult rNoFont = PatchImportManager.importBaseAssetsPak(
                    mediaNoFontDir, new ByteArrayInputStream(mediaNoFontPak), mediaNoFontPak.length, true, null, null);
            check(rNoFont.status == PatchImportManager.Status.INVALID_ENTRIES,
                    "69A: media-only pak missing .ttf font assets is rejected");

            // R1-N1: Media-only pak missing .ogg audio (or with non-.ttf dummy in font/) must be rejected
            Map<String, byte[]> mediaNoAudioMap = new LinkedHashMap<>();
            mediaNoAudioMap.put("game/", null);
            mediaNoAudioMap.put("game/engines/default/data/font/DroidSans.ttf", utf8("TTF_BYTES"));
            mediaNoAudioMap.put("game/modules/tome/data/gfx/ui.png", utf8("PNG_BYTES"));
            byte[] mediaNoAudioPak = buildStrictStoredZip(mediaNoAudioMap, 0, null, false);
            File mediaNoAudioDir = new File(tmpRoot, "b69ar_media_noaudio");
            PatchImportManager.ImportResult rNoAudio = PatchImportManager.importBaseAssetsPak(
                    mediaNoAudioDir, new ByteArrayInputStream(mediaNoAudioPak), mediaNoAudioPak.length, true, null, null);
            check(rNoAudio.status == PatchImportManager.Status.INVALID_ENTRIES,
                    "69Ar/R1-N1: media-only pak missing .ogg audio under sound/ or music/ is rejected");

            Map<String, byte[]> mediaDummyExtMap = new LinkedHashMap<>();
            mediaDummyExtMap.put("game/", null);
            mediaDummyExtMap.put("game/engines/default/data/font/readme.txt", utf8("NOT_A_TTF"));
            mediaDummyExtMap.put("game/modules/tome/data/gfx/ui.png", utf8("PNG_BYTES"));
            mediaDummyExtMap.put("game/modules/tome/data/sound/hit.ogg", utf8("OGG_BYTES"));
            byte[] mediaDummyExtPak = buildStrictStoredZip(mediaDummyExtMap, 0, null, false);
            File mediaDummyExtDir = new File(tmpRoot, "b69ar_media_dummy_ext");
            PatchImportManager.ImportResult rDummyExt = PatchImportManager.importBaseAssetsPak(
                    mediaDummyExtDir, new ByteArrayInputStream(mediaDummyExtPak), mediaDummyExtPak.length, true, null, null);
            check(rDummyExt.status == PatchImportManager.Status.INVALID_ENTRIES,
                    "69Ar/R1-N1: media-only pak with non-.ttf file in font/ is rejected");

            // Thin APK upgrade changes base fingerprint and auto-retires stale .teap hotfix
            File installedMediaPak = new File(mediaAcceptDir, PatchImportManager.ASSETS_PAK_FILENAME);
            String thinFpV1 = PatchImportManager.computeBaseFingerprint(
                    false, 1, "1.7.6-sdl3", 1000L, installedMediaPak, sync1.sha256);
            String thinFpV2 = PatchImportManager.computeBaseFingerprint(
                    false, 1, "1.7.6-sdl3", 2000L, installedMediaPak, sync3.sha256);
            check(!thinFpV1.equals(thinFpV2),
                    "69A: Thin APK base fingerprint incorporates apkLastUpdateTime and te4-code.pak SHA-256");
            PatchImportManager.ImportResult rThinPatch = PatchImportManager.importPatch(
                    mediaAcceptDir, "hotfix.teap", new ByteArrayInputStream(enginePatch), 1, thinFpV1);
            check(rThinPatch.status == PatchImportManager.Status.OK, "69A: staged hotfix on Thin APK v1");
            PatchImportManager.StartupPatchResult rThinAct = PatchImportManager.prepareStartupPatch(
                    mediaAcceptDir, 1, thinFpV1);
            check(rThinAct.state == PatchImportManager.StartupState.ACTIVE, "69A: activated hotfix on Thin APK v1");
            PatchImportManager.StartupPatchResult rThinUpgrade = PatchImportManager.prepareStartupPatch(
                    mediaAcceptDir, 1, thinFpV2);
            check(rThinUpgrade.state == PatchImportManager.StartupState.AUTO_RETIRED_BASE_CHANGED,
                    "69A: upgrading Thin APK auto-retires older .teap hotfix");

            // Bad 4-byte magic preflight aborts before copying entire stream
            final AtomicInteger magicBytesRead = new AtomicInteger(0);
            byte[] nonZipPayload = new byte[256 * 1024];
            nonZipPayload[0] = 'N';
            nonZipPayload[1] = 'O';
            nonZipPayload[2] = 'P';
            nonZipPayload[3] = 'E';
            File badMagicDir = new File(tmpRoot, "b69a_bad_magic");
            PatchImportManager.ImportResult rBadMagic = PatchImportManager.importBaseAssetsPak(
                    badMagicDir,
                    new java.io.FilterInputStream(new ByteArrayInputStream(nonZipPayload)) {
                        @Override
                        public int read(byte[] b, int off, int len) throws IOException {
                            int n = super.read(b, off, len);
                            if (n > 0) magicBytesRead.addAndGet(n);
                            return n;
                        }
                    },
                    nonZipPayload.length,
                    true,
                    null,
                    null);
            check(rBadMagic.status == PatchImportManager.Status.INVALID_ARCHIVE && magicBytesRead.get() <= 4,
                    "69A: bad 4-byte magic aborts before copying rest of stream (read=" + magicBytesRead.get() + ")");

            // Cancel flag aborts mid-import cleanly and removes temp files
            File cancelDir = new File(tmpRoot, "b69a_cancel");
            AtomicBoolean cancelFlag = new AtomicBoolean(false);
            PatchImportManager.ImportResult rCancel = PatchImportManager.importBaseAssetsPak(
                    cancelDir,
                    new ByteArrayInputStream(mediaOnlyPak),
                    mediaOnlyPak.length,
                    true,
                    cancelFlag,
                    new PatchImportManager.PakProgressListener() {
                        @Override
                        public void onCopyProgress(long bytesCopied, long expectedTotalBytes) {
                            cancelFlag.set(true);
                        }

                        @Override
                        public void onVerifyProgress(long bytesVerified, long totalBytes) {
                        }
                    });
            String[] leftoverTmps = cancelDir.list((d, name) -> name.startsWith(".assets_pak_tmp_"));
            check(rCancel.status == PatchImportManager.Status.CANCELLED
                    && (leftoverTmps == null || leftoverTmps.length == 0)
                    && !new File(cancelDir, PatchImportManager.ASSETS_PAK_FILENAME).exists(),
                    "69A: cancel flag returns CANCELLED and deletes temporary pak files");

            // hasCorruptPatchState / clearCorruptPatchState
            File corruptHelperDir = new File(tmpRoot, "b69a_corrupt_helper");
            File corruptPatchDir = new File(corruptHelperDir, "patches");
            //noinspection ResultOfMethodCallIgnored
            corruptPatchDir.mkdirs();
            Files.write(new File(corruptPatchDir, PatchImportManager.CORRUPT_STATE_FILENAME).toPath(), utf8("{bad"));
            check(PatchImportManager.hasCorruptPatchState(corruptHelperDir),
                    "69A: hasCorruptPatchState detects quarantined state.corrupt.json");
            check(PatchImportManager.clearCorruptPatchState(corruptHelperDir)
                    && !PatchImportManager.hasCorruptPatchState(corruptHelperDir),
                    "69A: clearCorruptPatchState removes state.corrupt.json");

            // Optional cross-check CLI: --verify-patch <path> <abi>
            if (args.length >= 2 && "--verify-patch".equals(args[0])) {
                File extPatch = new File(args[1]);
                int abi = args.length >= 3 ? Integer.parseInt(args[2]) : 1;
                File extDir = new File(tmpRoot, "ext_verify");
                PatchImportManager.ImportResult rExt = PatchImportManager.importPatch(
                        extDir, extPatch.getName(), Files.newInputStream(extPatch.toPath()), abi, fp1);
                check(rExt.status == PatchImportManager.Status.OK,
                        "external .teap from build-patch.py accepted by PatchImportManager: " + rExt.detail);
            }
        } finally {
            deleteRec(tmpRoot);
        }

        System.out.println("android_patch_import_host_test: " + passed + " passed, " + failed + " failed");
        if (failed > 0) {
            System.exit(1);
        }
    }
}
