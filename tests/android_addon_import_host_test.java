import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;
import org.te4.tome4.AddonImportManager;

/**
 * Host JVM unit tests for org.te4.tome4.AddonImportManager.
 */
public class android_addon_import_host_test {
    private static int passed = 0;
    private static int failed = 0;

    private static void check(boolean cond, String msg) {
        if (cond) {
            passed++;
        } else {
            failed++;
            System.err.println("FAIL: " + msg);
        }
    }

    private static byte[] buildZip(Map<String, byte[]> entries) throws IOException {
        ByteArrayOutputStream baos = new ByteArrayOutputStream();
        try (ZipOutputStream zos = new ZipOutputStream(baos)) {
            for (Map.Entry<String, byte[]> e : entries.entrySet()) {
                ZipEntry ze = new ZipEntry(e.getKey());
                zos.putNextEntry(ze);
                if (!e.getKey().endsWith("/") && e.getValue() != null) {
                    zos.write(e.getValue());
                }
                zos.closeEntry();
            }
        }
        return baos.toByteArray();
    }

    private static byte[] utf8(String s) {
        return s.getBytes(StandardCharsets.UTF_8);
    }

    private static String validInitLua(String forModule, String shortName, String extraLua) {
        return (extraLua != null ? extraLua + "\n" : "")
                + "long_name = \"Test -- Addon\"\n"
                + "for_module = '" + forModule + "'\n"
                + "short_name = \"" + shortName + "\"\n"
                + "version = {1, 7, 6}\n"
                + "weight = 100\n";
    }

    private static byte[] makeTeaa(String forModule, String shortName, String extraLua) throws IOException {
        Map<String, byte[]> m = new LinkedHashMap<>();
        m.put("init.lua", utf8(validInitLua(forModule, shortName, extraLua)));
        m.put("hooks/load.lua", utf8("-- hook\n"));
        return buildZip(m);
    }

    private static byte[] makeTeaac(String subDir, String forModule, String shortName) throws IOException {
        Map<String, byte[]> m = new LinkedHashMap<>();
        m.put(subDir + "/init.lua", utf8(validInitLua(forModule, shortName, null)));
        m.put(subDir + "/data/test.lua", utf8("return true\n"));
        return buildZip(m);
    }

    private static byte[] makeMultiTeaac(Map<String, String[]> subaddons) throws IOException {
        Map<String, byte[]> m = new LinkedHashMap<>();
        for (Map.Entry<String, String[]> e : subaddons.entrySet()) {
            String subDir = e.getKey();
            String[] pair = e.getValue();
            m.put(subDir + "/init.lua", utf8(validInitLua(pair[0], pair[1], null)));
        }
        return buildZip(m);
    }

    private static AddonImportManager.InputSource bytesSource(final String name, final byte[] data) {
        return new AddonImportManager.InputSource() {
            @Override
            public String getDisplayName() {
                return name;
            }

            @Override
            public java.io.InputStream openStream() {
                return new ByteArrayInputStream(data);
            }
        };
    }

    private static void deleteRec(File f) {
        if (f == null || !f.exists()) return;
        if (!Files.isSymbolicLink(f.toPath())) {
            File[] children = f.listFiles();
            if (children != null) {
                for (File c : children) deleteRec(c);
            }
        }
        //noinspection ResultOfMethodCallIgnored
        f.delete();
    }

    public static void main(String[] args) throws Exception {
        File tmpRoot = Files.createTempDirectory("te4-addon-host-test-").toFile();
        try {
            // 1. Standard .teaa with tome- prefix
            File filesDir = new File(tmpRoot, "case1");
            byte[] teaa1 = makeTeaa("tome", "my_mod", null);
            AddonImportManager.BatchImportResult r1 = AddonImportManager.importAddonStream(
                    filesDir, "tome-my_mod.teaa", new ByteArrayInputStream(teaa1));
            check(r1.getImportedCount() == 1 && r1.getFailedCount() == 0,
                    "standard .teaa imports cleanly");
            check("tome-my_mod.teaa".equals(r1.items.get(0).installedFilename),
                    "standard .teaa keeps tome-my_mod.teaa filename");
            check(new File(filesDir, "game/addons/tome-my_mod.teaa").isFile(),
                    "standard .teaa exists under <filesDir>/game/addons/");

            // 2. .teaa without <for_module>- prefix -> normalized
            byte[] teaaWorkshop = makeTeaa("tome", "workshop_cool", null);
            AddonImportManager.BatchImportResult r2 = AddonImportManager.importAddonStream(
                    filesDir, "123456789.teaa", new ByteArrayInputStream(teaaWorkshop));
            check(r2.getImportedCount() == 1, "workshop .teaa without tome- prefix imports cleanly");
            check("tome-workshop_cool.teaa".equals(r2.items.get(0).installedFilename),
                    "workshop .teaa normalized to tome-workshop_cool.teaa");

            // 3. Official .teaac DLC archive
            byte[] teaacOrcs = makeTeaac("tome-orcs", "tome", "orcs");
            AddonImportManager.BatchImportResult r3 = AddonImportManager.importAddonStream(
                    filesDir, "tome-orcs.teaac", new ByteArrayInputStream(teaacOrcs));
            check(r3.getImportedCount() == 1 && "tome-orcs.teaac".equals(r3.items.get(0).installedFilename),
                    "official .teaac DLC imports as tome-orcs.teaac");

            // 4. Bundle .zip containing .teaa + .teaac + __MACOSX + ._* AppleDouble junk
            Map<String, byte[]> bundleEntries = new LinkedHashMap<>();
            bundleEntries.put("pack/tome-bundle_a.teaa", makeTeaa("tome", "bundle_a", null));
            bundleEntries.put("tome-cults.teaac", makeTeaac("tome-cults", "tome", "cults"));
            bundleEntries.put("__MACOSX/pack/._tome-bundle_a.teaa", utf8("mac junk"));
            bundleEntries.put("._hidden.teaa", utf8("appledouble"));
            byte[] bundleZip = buildZip(bundleEntries);
            AddonImportManager.BatchImportResult r4 = AddonImportManager.importAddonStream(
                    filesDir, "dlc_pack.zip", new ByteArrayInputStream(bundleZip));
            check(r4.getImportedCount() == 2 && r4.getFailedCount() == 0,
                    "bundle .zip imports 2 embedded addons and ignores __MACOSX/._*");
            check(new File(filesDir, "game/addons/tome-bundle_a.teaa").isFile()
                    && new File(filesDir, "game/addons/tome-cults.teaac").isFile(),
                    "both embedded addons installed in game/addons/");

            // 5. Renamed .zip with root init.lua (Case A) and subaddon init.lua (Case B)
            AddonImportManager.BatchImportResult r5a = AddonImportManager.importAddonStream(
                    filesDir, "renamed_single.zip", new ByteArrayInputStream(makeTeaa("tome", "single_zip", null)));
            check(r5a.getImportedCount() == 1 && "tome-single_zip.teaa".equals(r5a.items.get(0).installedFilename),
                    "zip with root init.lua installed as tome-single_zip.teaa");

            AddonImportManager.BatchImportResult r5b = AddonImportManager.importAddonStream(
                    filesDir, "ashes_dlc.zip", new ByteArrayInputStream(makeTeaac("tome-ashes-urhrok", "tome", "ashes-urhrok")));
            check(r5b.getImportedCount() == 1 && "ashes_dlc.teaac".equals(r5b.items.get(0).installedFilename),
                    "zip with subaddon init.lua installed as ashes_dlc.teaac");

            // 6. Duplicate short_name replacement (tome-foo-1.0.teaa replaced by tome-foo-1.1.teaa)
            File dupDir = new File(tmpRoot, "dup");
            AddonImportManager.importAddonStream(
                    dupDir, "tome-foo-1.0.teaa", new ByteArrayInputStream(makeTeaa("tome", "foo", null)));
            AddonImportManager.BatchImportResult rDup = AddonImportManager.importAddonStream(
                    dupDir, "tome-foo-1.1.teaa", new ByteArrayInputStream(makeTeaa("tome", "foo", null)));
            check(rDup.getImportedCount() == 1 && rDup.getReplacedCount() == 1
                    && rDup.items.get(0).replacedFiles.contains("tome-foo-1.0.teaa"),
                    "duplicate short_name replaces older tome-foo-1.0.teaa");
            check(!new File(dupDir, "game/addons/tome-foo-1.0.teaa").exists()
                    && new File(dupDir, "game/addons/tome-foo-1.1.teaa").isFile(),
                    "older duplicate file removed and new file preserved");

            // 7. B1: Refuse overwriting existing same-named target with extra or unrelated addons
            File conflictDir = new File(tmpRoot, "conflict");
            Map<String, String[]> ab = new LinkedHashMap<>();
            ab.put("tome-a", new String[] { "tome", "a" });
            ab.put("tome-b", new String[] { "tome", "b" });
            byte[] packAB = makeMultiTeaac(ab);
            byte[] packA = makeTeaac("tome-a", "tome", "a");
            AddonImportManager.BatchImportResult rPackAB = AddonImportManager.importAddonStream(
                    conflictDir, "tome-pack.teaac", new ByteArrayInputStream(packAB));
            check(rPackAB.getImportedCount() == 1, "B1 setup: tome-pack.teaac {A,B} installed");
            AddonImportManager.BatchImportResult rPackA = AddonImportManager.importAddonStream(
                    conflictDir, "tome-pack.teaac", new ByteArrayInputStream(packA));
            check(rPackA.getImportedCount() == 0
                    && rPackA.items.get(0).status == AddonImportManager.Status.CONFLICT,
                    "B1: refuses overwriting tome-pack.teaac {A,B} with subset {A}");
            check(new File(conflictDir, "game/addons/tome-pack.teaac").length() == packAB.length,
                    "B1: original tome-pack.teaac {A,B} bytes preserved intact");

            // Same-named .teaa with different short_name -> CONFLICT
            byte[] foo1 = makeTeaa("tome", "alpha", null);
            byte[] foo2 = makeTeaa("tome", "beta", null);
            AddonImportManager.importAddonStream(conflictDir, "tome-shared.teaa", new ByteArrayInputStream(foo1));
            AddonImportManager.BatchImportResult rSameNameDiffShort = AddonImportManager.importAddonStream(
                    conflictDir, "tome-shared.teaa", new ByteArrayInputStream(foo2));
            check(rSameNameDiffShort.getImportedCount() == 0
                    && rSameNameDiffShort.items.get(0).status == AddonImportManager.Status.CONFLICT,
                    "B1: refuses overwriting tome-shared.teaa containing different short_name");
            check(new File(conflictDir, "game/addons/tome-shared.teaa").length() == foo1.length,
                    "B1: original tome-shared.teaa preserved intact");

            // B1 / N3: .zip bundle with two entries targeting the same normalized filename for different addons
            File bundleConfDir = new File(tmpRoot, "bundle_conflict");
            byte[] firstBundleMod = makeTeaa("tome", "first_mod", null);
            Map<String, byte[]> collidingBundle = new LinkedHashMap<>();
            collidingBundle.put("dir1/tome-same.teaa", firstBundleMod);
            collidingBundle.put("dir2/tome-same.teaa", makeTeaa("tome", "second_mod", null));
            AddonImportManager.BatchImportResult rBundleConf = AddonImportManager.importAddonStream(
                    bundleConfDir, "colliding.zip", new ByteArrayInputStream(buildZip(collidingBundle)));
            check(rBundleConf.items.size() == 2
                    && rBundleConf.items.get(0).status == AddonImportManager.Status.OK
                    && rBundleConf.items.get(1).status == AddonImportManager.Status.CONFLICT,
                    "B1: bundle zip with colliding filename installs first and rejects second with CONFLICT");
            byte[] installedBundleBytes = Files.readAllBytes(new File(bundleConfDir, "game/addons/tome-same.teaa").toPath());
            check(Arrays.equals(firstBundleMod, installedBundleBytes),
                    "N3: first bundle entry bytes preserved identically on collision");

            // 8. M1: Reject missing/invalid version or weight
            Map<String, byte[]> noVerMap = new LinkedHashMap<>();
            noVerMap.put("init.lua", utf8("for_module='tome'\nshort_name='nover'\nweight=100\n"));
            AddonImportManager.BatchImportResult rNoVer = AddonImportManager.importAddonStream(
                    dupDir, "tome-nover.teaa", new ByteArrayInputStream(buildZip(noVerMap)));
            check(rNoVer.getImportedCount() == 0 && rNoVer.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: rejects init.lua missing version table");

            Map<String, byte[]> badVerMap = new LinkedHashMap<>();
            badVerMap.put("init.lua", utf8("for_module='tome'\nshort_name='badver'\nversion={1,7}\nweight=100\n"));
            AddonImportManager.BatchImportResult rBadVer = AddonImportManager.importAddonStream(
                    dupDir, "tome-badver.teaa", new ByteArrayInputStream(buildZip(badVerMap)));
            check(rBadVer.getImportedCount() == 0 && rBadVer.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: rejects init.lua with 2-element version table");

            Map<String, byte[]> noWeightMap = new LinkedHashMap<>();
            noWeightMap.put("init.lua", utf8("for_module='tome'\nshort_name='noweight'\nversion={1,7,6}\n"));
            AddonImportManager.BatchImportResult rNoWeight = AddonImportManager.importAddonStream(
                    dupDir, "tome-noweight.teaa", new ByteArrayInputStream(buildZip(noWeightMap)));
            check(rNoWeight.getImportedCount() == 1
                    && "tome-noweight.teaa".equals(rNoWeight.items.get(0).installedFilename),
                    "Batch 63A: omitting optional weight succeeds (matches Module.lua:404)");

            Map<String, byte[]> badWeightStrMap = new LinkedHashMap<>();
            badWeightStrMap.put("init.lua", utf8("for_module='tome'\nshort_name='badw1'\nversion={1,7,6}\nweight='bad'\n"));
            AddonImportManager.BatchImportResult rBadW1 = AddonImportManager.importAddonStream(
                    dupDir, "tome-badw1.teaa", new ByteArrayInputStream(buildZip(badWeightStrMap)));
            check(rBadW1.getImportedCount() == 0 && rBadW1.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "Batch 63A: non-numeric weight = 'bad' still rejected");

            Map<String, byte[]> badWeightExprMap = new LinkedHashMap<>();
            badWeightExprMap.put("init.lua", utf8("for_module='tome'\nshort_name='badw2'\nversion={1,7,6}\nweight=1 + 2\n"));
            AddonImportManager.BatchImportResult rBadW2 = AddonImportManager.importAddonStream(
                    dupDir, "tome-badw2.teaa", new ByteArrayInputStream(buildZip(badWeightExprMap)));
            check(rBadW2.getImportedCount() == 0 && rBadW2.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "Batch 63A: dynamic expression weight = 1 + 2 still rejected");

            // Batch 63A: Official .teaac DLC layout with boot-screen/init.lua + tome-ashes-urhrok/init.lua
            File dlcDir = new File(tmpRoot, "dlc_63a");
            Map<String, byte[]> ashesMap = new LinkedHashMap<>();
            ashesMap.put("boot-screen/init.lua", utf8(
                    "for_modules = {'tome'}\n"
                            + "add_backgrounds = {'ashes_bg_1', 'ashes_bg_2'}\n"));
            ashesMap.put("tome-ashes-urhrok/init.lua", utf8(
                    "long_name = \"Ashes of Urh'Rok\"\n"
                            + "short_name = 'ashes-urhrok'\n"
                            + "for_module = 'tome'\n"
                            + "version = {1, 7, 0}\n"
                            + "dlc = 'ashes-urhrok'\n"));
            byte[] ashesBytes = buildZip(ashesMap);
            AddonImportManager.BatchImportResult rAshes = AddonImportManager.importAddonStream(
                    dlcDir, "ashes-urhrok.teaac", new ByteArrayInputStream(ashesBytes));
            check(rAshes.getImportedCount() == 1
                    && "ashes-urhrok.teaac".equals(rAshes.items.get(0).installedFilename)
                    && new File(dlcDir, "game/addons/ashes-urhrok.teaac").isFile(),
                    "Batch 63A: official .teaac DLC with boot-screen/init.lua imports cleanly");

            // Re-importing updated ashes-urhrok.teaac over existing installed ashes-urhrok.teaac
            AddonImportManager.BatchImportResult rAshesReimport = AddonImportManager.importAddonStream(
                    dlcDir, "ashes-urhrok.teaac", new ByteArrayInputStream(ashesBytes));
            check(rAshesReimport.getImportedCount() == 1
                    && "ashes-urhrok.teaac".equals(rAshesReimport.items.get(0).installedFilename),
                    "Batch 63A: re-importing .teaac with boot-screen/init.lua replaces cleanly");

            // .teaac containing ONLY boot-screen/init.lua and no real sub-addon MUST be rejected
            Map<String, byte[]> bootOnlyMap = new LinkedHashMap<>();
            bootOnlyMap.put("boot-screen/init.lua", utf8(
                    "for_modules = {'tome'}\n"
                            + "add_backgrounds = {'bg_only'}\n"));
            AddonImportManager.BatchImportResult rBootOnly = AddonImportManager.importAddonStream(
                    dlcDir, "boot-only.teaac", new ByteArrayInputStream(buildZip(bootOnlyMap)));
            check(rBootOnly.getImportedCount() == 0
                    && rBootOnly.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "Batch 63A: .teaac with ONLY boot-screen/init.lua rejected as NOT_ADDON");

            // 4-element version table {1, 7, 0, "beta"} + leading UTF-8 BOM in init.lua
            Map<String, byte[]> ver4BomMap = new LinkedHashMap<>();
            ver4BomMap.put("init.lua", utf8(
                    "\uFEFFfor_module = 'tome'\n"
                            + "short_name = 'bom_ver4'\n"
                            + "version = {1, 7, 0, \"beta\"}\n"));
            AddonImportManager.BatchImportResult rVer4Bom = AddonImportManager.importAddonStream(
                    dlcDir, "tome-bom_ver4.teaa", new ByteArrayInputStream(buildZip(ver4BomMap)));
            check(rVer4Bom.getImportedCount() == 1
                    && "tome-bom_ver4.teaa".equals(rVer4Bom.items.get(0).installedFilename),
                    "Batch 63A: 4-element version table and leading UTF-8 BOM import cleanly");

            // 9. M2: Lua lexical parser ignores assignments inside long-strings, quoted strings, and comments
            String lexerLua = ""
                    + "-- short_name = 'wrong_line_comment'\n"
                    + "--[[ for_module = \"wrong_block_comment\"\n"
                    + "short_name = \"wrong_block_short\" ]]\n"
                    + "description = [[\n"
                    + "  short_name = \"decoy_in_long_string\"\n"
                    + "  for_module = \"decoy_mod\"\n"
                    + "]]\n"
                    + "note = 'short_name = \"decoy_in_single_quotes\"'\n"
                    + "long_name = \"Real -- Name\"\n"
                    + "for_module = [[tome]] -- trailing comment\n"
                    + "short_name = [[actual_lex]]\n"
                    + "version = {1, 7, 6}\n"
                    + "weight = -50\n";
            Map<String, byte[]> lexMap = new LinkedHashMap<>();
            lexMap.put("init.lua", utf8(lexerLua));
            AddonImportManager.BatchImportResult rLex = AddonImportManager.importAddonStream(
                    dupDir, "raw.teaa", new ByteArrayInputStream(buildZip(lexMap)));
            check(rLex.getImportedCount() == 1 && "tome-actual_lex.teaa".equals(rLex.items.get(0).installedFilename),
                    "M2: Lua lexer ignores decoys in long-strings/quotes/comments and parses long-bracket values");

            // Dynamic expression reassignment rejected
            Map<String, byte[]> dynMap = new LinkedHashMap<>();
            dynMap.put("init.lua", utf8("for_module='tome'\nshort_name='a' .. 'b'\nversion={1,7,6}\nweight=100\n"));
            AddonImportManager.BatchImportResult rDyn = AddonImportManager.importAddonStream(
                    dupDir, "tome-dyn.teaa", new ByteArrayInputStream(buildZip(dynMap)));
            check(rDyn.getImportedCount() == 0 && rDyn.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M2: dynamic short_name concatenation rejected");

            // B1/M1: scoped assignment inside `if false then short_name = "existing" end` rejected & never deletes existing
            File scopedDir = new File(tmpRoot, "scoped");
            AddonImportManager.importAddonStream(
                    scopedDir, "tome-existing.teaa", new ByteArrayInputStream(makeTeaa("tome", "existing", null)));
            Map<String, byte[]> scopedMap = new LinkedHashMap<>();
            scopedMap.put("init.lua", utf8(
                    "for_module='tome'\nshort_name='safe'\n"
                            + "if false then short_name = 'existing' end\n"
                            + "version={1,7,6}\nweight=100\n"));
            AddonImportManager.BatchImportResult rScoped = AddonImportManager.importAddonStream(
                    scopedDir, "tome-scoped.teaa", new ByteArrayInputStream(buildZip(scopedMap)));
            check(rScoped.getImportedCount() == 0 && rScoped.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "B1/M1: scoped assignment inside if-block fails closed");
            check(new File(scopedDir, "game/addons/tome-existing.teaa").isFile(),
                    "B1/M1: existing addon untouched when scoped assignment is rejected");

            // B1: local short_name shadows all subsequent assignments in Lua -> MUST be rejected!
            Map<String, byte[]> localShadowMap = new LinkedHashMap<>();
            localShadowMap.put("init.lua", utf8(
                    "local short_name = 'decoy'\n"
                            + "for_module = 'tome'\n"
                            + "short_name = 'existing'\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rLocalShadow = AddonImportManager.importAddonStream(
                    scopedDir, "raw_local_shadow.teaa", new ByteArrayInputStream(buildZip(localShadowMap)));
            check(rLocalShadow.getImportedCount() == 0
                    && rLocalShadow.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "B1: local short_name shadowing fails closed (rejected)");
            check(new File(scopedDir, "game/addons/tome-existing.teaa").isFile(),
                    "B1: local short_name shadowing never deletes existing addon");

            // Positive: unrelated `local helper = 'decoy'` + global `short_name = 'actual_local'` succeeds
            Map<String, byte[]> localHelperMap = new LinkedHashMap<>();
            localHelperMap.put("init.lua", utf8(
                    "local helper = 'decoy'\n"
                            + "for_module = 'tome'\n"
                            + "short_name = 'actual_local'\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rLocalHelper = AddonImportManager.importAddonStream(
                    scopedDir, "raw_local.teaa", new ByteArrayInputStream(buildZip(localHelperMap)));
            check(rLocalHelper.getImportedCount() == 1
                    && "tome-actual_local.teaa".equals(rLocalHelper.items.get(0).installedFilename),
                    "B1: unrelated local helper allowed while global short_name succeeds");

            // M1: multi-variable LHS `short_name, other = 'actual', 1` rejected
            Map<String, byte[]> multiLhsMap = new LinkedHashMap<>();
            multiLhsMap.put("init.lua", utf8(
                    "for_module = 'tome'\n"
                            + "short_name, other = 'actual', 1\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rMultiLhs = AddonImportManager.importAddonStream(
                    scopedDir, "tome-multilhs.teaa", new ByteArrayInputStream(buildZip(multiLhsMap)));
            check(rMultiLhs.getImportedCount() == 0 && rMultiLhs.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: multi-variable LHS `short_name, other = ...` rejected");

            // M1: mismatched typed block `if true then until false` rejected
            Map<String, byte[]> mismatchBlockMap = new LinkedHashMap<>();
            mismatchBlockMap.put("init.lua", utf8(
                    "if true then until false\n"
                            + "for_module = 'tome'\n"
                            + "short_name = 'badblk'\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rMismatchBlk = AddonImportManager.importAddonStream(
                    scopedDir, "tome-badblk.teaa", new ByteArrayInputStream(buildZip(mismatchBlockMap)));
            check(rMismatchBlk.getImportedCount() == 0 && rMismatchBlk.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: mismatched typed block `if ... until` rejected");

            // B1: parenthesized IIFE mutating metadata rejected & never deletes existing
            Map<String, byte[]> iifeMap = new LinkedHashMap<>();
            iifeMap.put("init.lua", utf8(
                    "for_module = 'tome'\n"
                            + "short_name = 'safe'\n"
                            + "local helper = (function() short_name = 'existing' end)()\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rIife = AddonImportManager.importAddonStream(
                    scopedDir, "tome-iife.teaa", new ByteArrayInputStream(buildZip(iifeMap)));
            check(rIife.getImportedCount() == 0 && rIife.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "B1: parenthesized IIFE mutating short_name rejected");
            check(new File(scopedDir, "game/addons/tome-existing.teaa").isFile(),
                    "B1: IIFE rejection leaves existing addon untouched");

            // B1: table-nested function mutating metadata rejected
            Map<String, byte[]> tblFnMap = new LinkedHashMap<>();
            tblFnMap.put("init.lua", utf8(
                    "for_module = 'tome'\n"
                            + "short_name = 'safe'\n"
                            + "local t = { f = function() short_name = 'existing' end }\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rTblFn = AddonImportManager.importAddonStream(
                    scopedDir, "tome-tblfn.teaa", new ByteArrayInputStream(buildZip(tblFnMap)));
            check(rTblFn.getImportedCount() == 0 && rTblFn.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "B1: table-nested function mutating short_name rejected");

            // M1: global `function short_name() end` rejected
            Map<String, byte[]> globalFnMap = new LinkedHashMap<>();
            globalFnMap.put("init.lua", utf8(
                    "for_module = 'tome'\n"
                            + "short_name = 'ok'\n"
                            + "function short_name() end\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rGlobalFn = AddonImportManager.importAddonStream(
                    scopedDir, "tome-gfn.teaa", new ByteArrayInputStream(buildZip(globalFnMap)));
            check(rGlobalFn.getImportedCount() == 0 && rGlobalFn.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: global `function short_name() end` rejected");

            // M1: local `local function short_name() end` rejected
            Map<String, byte[]> localFnMap = new LinkedHashMap<>();
            localFnMap.put("init.lua", utf8(
                    "local function short_name() end\n"
                            + "for_module = 'tome'\n"
                            + "short_name = 'ok'\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rLocalFn = AddonImportManager.importAddonStream(
                    scopedDir, "tome-lfn.teaa", new ByteArrayInputStream(buildZip(localFnMap)));
            check(rLocalFn.getImportedCount() == 0 && rLocalFn.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: local `local function short_name() end` rejected");

            // B1: whitespace in short_name or for_module MUST NOT be trimmed; must be rejected cleanly
            Map<String, byte[]> trailSpaceMap = new LinkedHashMap<>();
            trailSpaceMap.put("init.lua", utf8(
                    "for_module = 'tome'\n"
                            + "short_name = 'existing '\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rTrailSpace = AddonImportManager.importAddonStream(
                    scopedDir, "tome-trail.teaa", new ByteArrayInputStream(buildZip(trailSpaceMap)));
            check(rTrailSpace.getImportedCount() == 0 && rTrailSpace.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "B1: trailing space in short_name rejected (no silent trim)");
            check(new File(scopedDir, "game/addons/tome-existing.teaa").isFile(),
                    "B1: trailing-space short_name never deletes existing addon");

            Map<String, byte[]> leadSpaceModMap = new LinkedHashMap<>();
            leadSpaceModMap.put("init.lua", utf8(
                    "for_module = ' tome'\n"
                            + "short_name = 'ok'\n"
                            + "version = {1, 7, 6}\n"
                            + "weight = 100\n"));
            AddonImportManager.BatchImportResult rLeadMod = AddonImportManager.importAddonStream(
                    scopedDir, "tome-lead.teaa", new ByteArrayInputStream(buildZip(leadSpaceModMap)));
            check(rLeadMod.getImportedCount() == 0 && rLeadMod.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "B1: leading space in for_module rejected (no silent trim)");

            // N2: all 8 forbidden dynamic escape identifiers rejected
            String[] forbiddenIdents = new String[] {
                    "_G", "_ENV", "rawset", "setfenv", "getfenv", "load", "loadstring", "dofile"
            };
            for (String ident : forbiddenIdents) {
                Map<String, byte[]> fMap = new LinkedHashMap<>();
                fMap.put("init.lua", utf8(
                        "for_module = 'tome'\n"
                                + "short_name = 'ok'\n"
                                + "local x = " + ident + "\n"
                                + "version = {1, 7, 6}\n"
                                + "weight = 100\n"));
                AddonImportManager.BatchImportResult rF = AddonImportManager.importAddonStream(
                        scopedDir, "tome-forbid.teaa", new ByteArrayInputStream(buildZip(fMap)));
                check(rF.getImportedCount() == 0 && rF.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                        "N2: forbidden identifier " + ident + " rejected");
            }

            // M1: logical continuation `short_name = "a" and "b"` rejected
            Map<String, byte[]> andMap = new LinkedHashMap<>();
            andMap.put("init.lua", utf8("for_module='tome'\nshort_name='a' and 'b'\nversion={1,7,6}\nweight=100\n"));
            AddonImportManager.BatchImportResult rAnd = AddonImportManager.importAddonStream(
                    scopedDir, "tome-and.teaa", new ByteArrayInputStream(buildZip(andMap)));
            check(rAnd.getImportedCount() == 0 && rAnd.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: logical continuation 'and' in short_name rejected");

            // M1: unclosed --[[ long comment rejected
            Map<String, byte[]> unclosedCommentMap = new LinkedHashMap<>();
            unclosedCommentMap.put("init.lua", utf8(
                    "for_module='tome'\nshort_name='ok'\nversion={1,7,6}\nweight=100\n--[[ unclosed comment"));
            AddonImportManager.BatchImportResult rUnclosed = AddonImportManager.importAddonStream(
                    scopedDir, "tome-unclosed.teaa", new ByteArrayInputStream(buildZip(unclosedCommentMap)));
            check(rUnclosed.getImportedCount() == 0 && rUnclosed.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: unclosed --[[ long comment fails closed");

            // M1: malformed extra-content version = {1, 7, 6, foo()} rejected
            Map<String, byte[]> badVerExtraMap = new LinkedHashMap<>();
            badVerExtraMap.put("init.lua", utf8(
                    "for_module='tome'\nshort_name='badver2'\nversion={1, 7, 6, foo()}\nweight=100\n"));
            AddonImportManager.BatchImportResult rBadVerExtra = AddonImportManager.importAddonStream(
                    scopedDir, "tome-badver2.teaa", new ByteArrayInputStream(buildZip(badVerExtraMap)));
            check(rBadVerExtra.getImportedCount() == 0 && rBadVerExtra.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "M1: version table with extra tokens {1, 7, 6, foo()} rejected");

            // M2: oversized init.lua (> 64 KiB) rejected with LIMIT_EXCEEDED
            StringBuilder bigInit = new StringBuilder(AddonImportManager.MAX_INIT_LUA_BYTES + 1024);
            bigInit.append("for_module='tome'\nshort_name='huge_init'\nversion={1,7,6}\nweight=100\n");
            bigInit.append("-- ");
            while (bigInit.length() <= AddonImportManager.MAX_INIT_LUA_BYTES + 16) {
                bigInit.append("0123456789abcdef");
            }
            Map<String, byte[]> hugeInitMap = new LinkedHashMap<>();
            hugeInitMap.put("init.lua", utf8(bigInit.toString()));
            AddonImportManager.BatchImportResult rHugeInit = AddonImportManager.importAddonStream(
                    scopedDir, "tome-huge_init.teaa", new ByteArrayInputStream(buildZip(hugeInitMap)));
            check(rHugeInit.getImportedCount() == 0 && rHugeInit.items.get(0).status == AddonImportManager.Status.LIMIT_EXCEEDED,
                    "M2: oversized init.lua (>64 KiB) rejected with LIMIT_EXCEEDED");

            // 10. Path traversal, non-addon zip, corrupt & truncated zips
            Map<String, byte[]> travMap = new LinkedHashMap<>();
            travMap.put("init.lua", utf8(validInitLua("tome", "evil", null)));
            travMap.put("../escape.lua", utf8("bad"));
            AddonImportManager.BatchImportResult rTrav = AddonImportManager.importAddonStream(
                    dupDir, "tome-evil.teaa", new ByteArrayInputStream(buildZip(travMap)));
            check(rTrav.getImportedCount() == 0
                    && rTrav.items.get(0).status == AddonImportManager.Status.INVALID_ENTRIES,
                    "path traversal entry rejected with INVALID_ENTRIES");

            Map<String, byte[]> saveMap = new LinkedHashMap<>();
            saveMap.put("tome/save/hero/game.teag", utf8("save data"));
            AddonImportManager.BatchImportResult rNotAddon = AddonImportManager.importAddonStream(
                    dupDir, "saves-backup.zip", new ByteArrayInputStream(buildZip(saveMap)));
            check(rNotAddon.getImportedCount() == 0
                    && rNotAddon.items.get(0).status == AddonImportManager.Status.NOT_ADDON,
                    "non-addon save zip rejected with NOT_ADDON");

            AddonImportManager.BatchImportResult rCorrupt = AddonImportManager.importAddonStream(
                    dupDir, "tome-broken.teaa", new ByteArrayInputStream(utf8("not a zip archive at all")));
            check(rCorrupt.getImportedCount() == 0
                    && rCorrupt.items.get(0).status == AddonImportManager.Status.INVALID_ARCHIVE,
                    "corrupt non-ZIP rejected with INVALID_ARCHIVE");

            byte[] validBytes = makeTeaa("tome", "trunc", null);
            byte[] truncated = Arrays.copyOf(validBytes, validBytes.length / 2);
            AddonImportManager.BatchImportResult rTrunc = AddonImportManager.importAddonStream(
                    dupDir, "tome-trunc.teaa", new ByteArrayInputStream(truncated));
            check(rTrunc.getImportedCount() == 0
                    && rTrunc.items.get(0).status == AddonImportManager.Status.INVALID_ARCHIVE,
                    "truncated ZIP rejected with INVALID_ARCHIVE");

            // 11. Per-file & M6 cumulative batch resource limits
            AddonImportManager.BatchImportResult rCompLim = AddonImportManager.importAddonStream(
                    dupDir, "tome-big.teaa", new ByteArrayInputStream(validBytes),
                    16L, AddonImportManager.MAX_UNCOMPRESSED_BYTES, AddonImportManager.MAX_ENTRIES);
            check(rCompLim.items.get(0).status == AddonImportManager.Status.LIMIT_EXCEEDED,
                    "compressed stream byte limit enforced");

            AddonImportManager.BatchImportResult rUncompLim = AddonImportManager.importAddonStream(
                    dupDir, "tome-big2.teaa", new ByteArrayInputStream(validBytes),
                    AddonImportManager.MAX_COMPRESSED_BYTES, 10L, AddonImportManager.MAX_ENTRIES);
            check(rUncompLim.items.get(0).status == AddonImportManager.Status.LIMIT_EXCEEDED,
                    "uncompressed byte limit enforced");

            AddonImportManager.BatchImportResult rEntryLim = AddonImportManager.importAddonStream(
                    dupDir, "tome-entries.teaa", new ByteArrayInputStream(validBytes),
                    AddonImportManager.MAX_COMPRESSED_BYTES, AddonImportManager.MAX_UNCOMPRESSED_BYTES, 1);
            check(rEntryLim.items.get(0).status == AddonImportManager.Status.LIMIT_EXCEEDED,
                    "max entry count limit enforced");

            File budgetDir = new File(tmpRoot, "budget");
            byte[] b1 = makeTeaa("tome", "b1", null);
            byte[] b2 = makeTeaa("tome", "b2", null);
            byte[] b3 = makeTeaa("tome", "b3", null);
            AddonImportManager.BatchImportResult rBatchBudget = AddonImportManager.importAddonsWithBatchLimits(
                    budgetDir,
                    Arrays.asList(
                            bytesSource("tome-b1.teaa", b1),
                            bytesSource("tome-b2.teaa", b2),
                            bytesSource("tome-b3.teaa", b3)),
                    1024L * 1024L,
                    1024L * 1024L,
                    100,
                    b1.length + b2.length + 5L, // 3rd file overflows cumulative batch compressed cap
                    1024L * 1024L,
                    100);
            check(rBatchBudget.getImportedCount() == 2
                    && rBatchBudget.items.get(2).status == AddonImportManager.Status.LIMIT_EXCEEDED,
                    "M6: cumulative batch compressed budget rejects 3rd archive");

            // 12. listUserImportedAddons & M3 symlink-safe deleteUserImportedAddon
            List<String> listed = AddonImportManager.listUserImportedAddons(filesDir);
            check(listed.size() == 7
                    && listed.contains("tome-my_mod.teaa")
                    && listed.contains("tome-orcs.teaac")
                    && listed.contains("tome-workshop_cool.teaa"),
                    "listUserImportedAddons returns sorted imported .teaa/.teaac files");

            File decoy = new File(filesDir, "game/decoy.txt");
            Files.write(decoy.toPath(), utf8("keep"));
            Path linkPath = new File(filesDir, "game/addons/tome-link.teaa").toPath();
            Files.createSymbolicLink(linkPath, decoy.toPath());
            check(!AddonImportManager.listUserImportedAddons(filesDir).contains("tome-link.teaa"),
                    "M3: listUserImportedAddons excludes symlinks");
            check(!AddonImportManager.deleteUserImportedAddon(filesDir, "tome-link.teaa"),
                    "M3: deleteUserImportedAddon rejects symlinks");
            check(decoy.isFile(), "M3: symlink target file remains untouched");
            Files.deleteIfExists(linkPath);

            // N4: same-directory symlink inside game/addons/ also rejected and target left intact
            File sameDirDecoy = new File(filesDir, "game/addons/decoy.txt");
            Files.write(sameDirDecoy.toPath(), utf8("same-dir-keep"));
            Path sameDirLink = new File(filesDir, "game/addons/tome-link-same.teaa").toPath();
            Files.createSymbolicLink(sameDirLink, sameDirDecoy.toPath());
            check(!AddonImportManager.deleteUserImportedAddon(filesDir, "tome-link-same.teaa"),
                    "N4: deleteUserImportedAddon rejects same-directory symlink");
            check(sameDirDecoy.isFile(), "N4: same-directory symlink target file remains untouched");
            Files.deleteIfExists(sameDirLink);
            Files.deleteIfExists(sameDirDecoy.toPath());

            check(!AddonImportManager.deleteUserImportedAddon(filesDir, "../decoy.txt"),
                    "delete rejects path traversal");
            check(!AddonImportManager.deleteUserImportedAddon(filesDir, "game/addons/tome-my_mod.teaa"),
                    "delete rejects slash path");
            check(!AddonImportManager.deleteUserImportedAddon(filesDir, "decoy.txt"),
                    "delete rejects non-.teaa/.teaac extension");
            check(decoy.isFile(), "decoy file untouched");

            check(AddonImportManager.deleteUserImportedAddon(filesDir, "tome-my_mod.teaa"),
                    "deleteUserImportedAddon removes valid imported .teaa");
            check(!new File(filesDir, "game/addons/tome-my_mod.teaa").exists(),
                    "deleted .teaa no longer exists on disk");
            check(!AddonImportManager.deleteUserImportedAddon(filesDir, "tome-my_mod.teaa"),
                    "deleting already-removed file returns false");

            // No stray temp files left behind
            File[] rem = new File(dupDir, "game/addons").listFiles();
            boolean anyTmp = false;
            if (rem != null) {
                for (File f : rem) {
                    if (f.getName().startsWith(".import_tmp_")) anyTmp = true;
                }
            }
            check(!anyTmp, "no stray .import_tmp_* files left behind after failures");
        } finally {
            deleteRec(tmpRoot);
        }

        System.out.println("android_addon_import_host_test: " + passed + " passed, " + failed + " failed");
        if (failed > 0) {
            System.exit(1);
        }
    }
}
