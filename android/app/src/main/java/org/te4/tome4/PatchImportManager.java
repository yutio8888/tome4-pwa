package org.te4.tome4;

import java.io.BufferedInputStream;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.CharBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.CharsetDecoder;
import java.nio.charset.CodingErrorAction;
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Enumeration;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipException;
import java.util.zip.ZipFile;
import java.util.zip.ZipInputStream;

/**
 * Pure-Java manager for decoupled base asset packs ({@code te4-assets.pak}) and
 * incremental Lua/data hotfix patches ({@code .teap}) with immutable generations,
 * staged next-startup activation, base-pack fingerprinting, and two-stage
 * generation-bound boot confirmation.
 *
 * <p>Has zero Android framework imports so all validation, JSON parsing, SHA-256
 * verification, ZIP32 binary checks, and state transitions are unit-testable on a host JVM.</p>
 */
public final class PatchImportManager {
    public static final String ASSETS_PAK_FILENAME = "te4-assets.pak";
    public static final String CODE_PAK_FILENAME = "te4-code.pak";
    public static final String CODE_DIR_NAME = "code";
    public static final String CODE_STAMP_FILENAME = "code.stamp";
    public static final String PATCHES_DIR_NAME = "patches";
    public static final String GENERATIONS_DIR_NAME = "generations";
    public static final String STATE_FILENAME = "state.json";
    public static final String CORRUPT_STATE_FILENAME = "state.corrupt.json";
    public static final String DISABLED_PATCH_FILENAME = "disabled_after_crash.teap";

    public static final long MAX_CODE_PAK_BYTES = 128L * 1024L * 1024L;

    // Optional deterministic hook used exclusively by host unit tests to simulate concurrent staging.
    public static volatile Runnable testHookBeforeRetireForTesting = null;

    public static final long ZIP32_MAX_SIZE = 0xFFFFFFFFL;
    public static final int PAK_MAX_ENTRIES = 65535;
    public static final int PAK_MAX_PATH_UTF8_BYTES = 4077;
    public static final int PAK_FORBIDDEN_FLAGS = 0x0001 | 0x0008 | 0x0040 | 0x2000;
    public static final int PAK_EXTRA_ID_ZIP64 = 0x0001;

    public static final long MAX_PATCH_COMPRESSED_BYTES = 128L * 1024L * 1024L;
    public static final long MAX_PATCH_UNCOMPRESSED_BYTES = 256L * 1024L * 1024L;
    public static final int MAX_PATCH_ENTRIES = 10_000;
    public static final int MAX_PATCH_JSON_BYTES = 64 * 1024;
    public static final int MAX_DESCRIPTION_CHARS = 512;
    public static final int MAX_PENDING_BOOTS = 2;
    static final String ROLLBACK_APPLIED = "Rolled back patch";

    private static final int COPY_BUF_SIZE = 64 * 1024;
    private static final int PAK_EOCD_MIN = 22;
    private static final int PAK_EOCD_MAX = 22 + 65535;
    private static final int PAK_CDH_MIN = 46;
    private static final int PAK_LFH_MIN = 30;
    private static final int FINGERPRINT_SAMPLE_BYTES = 64 * 1024;

    private static final Pattern PATCH_ID_PATTERN = Pattern.compile("^[A-Za-z0-9._-]{1,64}$");
    private static final Pattern SHA256_HEX_PATTERN = Pattern.compile("^[0-9a-f]{64}$");
    private static final Pattern SAFE_GEN_FILENAME_PATTERN = Pattern.compile("^[A-Za-z0-9._-]{1,128}\\.teap$");
    private static final Pattern GEN_FILENAME_PATTERN = Pattern.compile("^gen_[0-9]+_[0-9]+\\.teap$");
    private static final AtomicLong TEMP_SEQ = new AtomicLong(1L);
    private static final Object STATE_FILE_LOCK = new Object();
    private static long stateEpoch = 0L;

    private static final String[] ALLOWED_PATCH_PREFIXES = new String[] {
            "bootstrap/",
            "game/loader/",
            "game/thirdparty/",
            "game/engines/default/",
            "game/modules/tome/"
    };

    private static final String[] FORBIDDEN_EXTENSIONS = new String[] {
            ".so", ".dex", ".apk", ".jar", ".class"
    };

    private static final String[] REQUIRED_PAK_DIRS = new String[] {
            "bootstrap/",
            "game/",
            "game/thirdparty/"
    };

    private static final String[] REQUIRED_PAK_SENTINELS = new String[] {
            "bootstrap/boot.lua",
            "game/loader/init.lua",
            "game/modules/tome/init.lua"
    };

    private static final String MEDIA_PAK_GAME_DIR = "game/";
    private static final String MEDIA_PAK_GFX_PREFIX = "game/modules/tome/data/gfx/";
    private static final String MEDIA_PAK_FONT_PREFIX = "game/engines/default/data/font/";
    private static final String MEDIA_PAK_SOUND_PREFIX = "game/modules/tome/data/sound/";
    private static final String MEDIA_PAK_MUSIC_PREFIX = "game/modules/tome/data/music/";

    private PatchImportManager() {}

    public enum Status {
        OK,
        CANCELLED,
        INVALID_ARCHIVE,
        INVALID_MANIFEST,
        INVALID_ENTRIES,
        INTEGRITY_MISMATCH,
        INCOMPATIBLE_NATIVE_ABI,
        LIMIT_EXCEEDED,
        IO_ERROR
    }

    public enum StartupState {
        INACTIVE,
        ACTIVE,
        AUTO_ROLLED_BACK,
        AUTO_RETIRED_BASE_CHANGED,
        INCOMPATIBLE_DISABLED,
        CORRUPT_DISABLED
    }

    public interface ProgressListener {
        void onProgress(long bytesCopied);
    }

    public interface PakProgressListener {
        void onCopyProgress(long bytesCopied, long expectedTotalBytes);
        void onVerifyProgress(long bytesVerified, long totalBytes);
    }

    public interface InputStreamSupplier {
        InputStream open() throws IOException;
    }

    public static final class CodePakSyncResult {
        public final File file;
        public final String canonicalPath;
        public final String sha256;
        public final boolean extracted;

        public CodePakSyncResult(File file, String canonicalPath, String sha256, boolean extracted) {
            this.file = file;
            this.canonicalPath = canonicalPath != null ? canonicalPath : "";
            this.sha256 = sha256 != null ? sha256 : "";
            this.extracted = extracted;
        }
    }

    public static final class PatchMetadata {
        public final String file;
        public final String archiveSha256;
        public final String patchId;
        public final int patchVersion;
        public final int minNativeAbi;
        public final String baseAppVersion;
        public final String description;
        public final String baseFingerprint;
        public final int fileCount;
        public final boolean requiresTomeConfirm;
        public final boolean bootConfirmed;
        public final boolean verified;
        public final int pendingBoots;
        public final String activeBootToken;

        public PatchMetadata(
                String file,
                String archiveSha256,
                String patchId,
                int patchVersion,
                int minNativeAbi,
                String baseAppVersion,
                String description,
                String baseFingerprint,
                int fileCount,
                boolean requiresTomeConfirm,
                boolean bootConfirmed,
                boolean verified,
                int pendingBoots,
                String activeBootToken) {
            this.file = file != null ? file : "";
            this.archiveSha256 = archiveSha256 != null ? archiveSha256 : "";
            this.patchId = patchId != null ? patchId : "";
            this.patchVersion = patchVersion;
            this.minNativeAbi = minNativeAbi;
            this.baseAppVersion = baseAppVersion != null ? baseAppVersion : "";
            this.description = description != null ? description : "";
            this.baseFingerprint = baseFingerprint != null ? baseFingerprint : "";
            this.fileCount = fileCount;
            this.requiresTomeConfirm = requiresTomeConfirm;
            this.bootConfirmed = bootConfirmed;
            this.verified = verified;
            this.pendingBoots = pendingBoots;
            this.activeBootToken = activeBootToken != null ? activeBootToken : "";
        }

        PatchMetadata withState(boolean newBootConfirmed, boolean newVerified, int newPendingBoots, String newBootToken) {
            return new PatchMetadata(
                    file, archiveSha256, patchId, patchVersion, minNativeAbi,
                    baseAppVersion, description, baseFingerprint, fileCount,
                    requiresTomeConfirm, newBootConfirmed, newVerified, newPendingBoots, newBootToken);
        }
    }

    public static final class PendingAction {
        public final String action; // "install" or "rollback"
        public final PatchMetadata installMeta; // non-null when action == "install"

        public PendingAction(String action, PatchMetadata installMeta) {
            this.action = action;
            this.installMeta = installMeta;
        }
    }

    public static final class PatchState {
        public final PatchMetadata active;
        public final PendingAction pending;

        public PatchState(PatchMetadata active, PendingAction pending) {
            this.active = active;
            this.pending = pending;
        }
    }

    public static final class ImportResult {
        public final Status status;
        public final String detail;
        public final PatchMetadata metadata;
        public final int requiredNativeAbi;
        public final int currentNativeAbi;
        public final long installedBytes;

        public ImportResult(
                Status status,
                String detail,
                PatchMetadata metadata,
                int requiredNativeAbi,
                int currentNativeAbi,
                long installedBytes) {
            this.status = status;
            this.detail = detail != null ? detail : "";
            this.metadata = metadata;
            this.requiredNativeAbi = requiredNativeAbi;
            this.currentNativeAbi = currentNativeAbi;
            this.installedBytes = installedBytes;
        }
    }

    public static final class StartupPatchResult {
        public final StartupState state;
        public final String activePatchPath;
        public final String bootToken;
        public final PatchMetadata metadata;
        public final String detail;

        public StartupPatchResult(
                StartupState state,
                String activePatchPath,
                String bootToken,
                PatchMetadata metadata,
                String detail) {
            this.state = state;
            this.activePatchPath = activePatchPath;
            this.bootToken = bootToken;
            this.metadata = metadata;
            this.detail = detail != null ? detail : "";
        }
    }

    private static final class LocalEntryInfo {
        final boolean isDirectory;
        final int method;
        final long size;
        final long crc32;
        final String sha256;

        LocalEntryInfo(boolean isDirectory, int method, long size, long crc32, String sha256) {
            this.isDirectory = isDirectory;
            this.method = method;
            this.size = size;
            this.crc32 = crc32;
            this.sha256 = sha256;
        }
    }

    // -------------------------------------------------------------------------
    // APK-Bundled Code Pak (te4-code.pak) Extraction & Stamp Cache
    // -------------------------------------------------------------------------

    /**
     * Atomically extracts {@code assets/te4-code.pak} into {@code <filesDir>/code/te4-code.pak}
     * only when {@code expectedStamp} or file size changes, caching its SHA-256 in
     * {@code <filesDir>/code/code.stamp} so routine launches perform zero extraction or hashing.
     */
    public static CodePakSyncResult syncBundledCodePak(
            File filesDir,
            String expectedStamp,
            InputStreamSupplier streamSupplier) throws IOException {
        if (filesDir == null || expectedStamp == null || expectedStamp.isEmpty() || streamSupplier == null) {
            throw new IOException("Invalid code pak sync arguments");
        }
        if (expectedStamp.indexOf('\n') >= 0 || expectedStamp.indexOf('\r') >= 0) {
            throw new IOException("Invalid code pak stamp");
        }
        File codeDir = new File(filesDir, CODE_DIR_NAME);
        File codePak = new File(codeDir, CODE_PAK_FILENAME);
        File stampFile = new File(codeDir, CODE_STAMP_FILENAME);

        // Fast path: stamp matches and existing code pak is intact.
        if (isRegularNonSymlinkFile(stampFile) && isRegularNonSymlinkFile(codePak)) {
            long existingLen = codePak.length();
            if (existingLen >= PAK_EOCD_MIN && existingLen <= MAX_CODE_PAK_BYTES
                    && hasZipLocalHeaderSignature(codePak)) {
                try {
                    byte[] stampBytes = Files.readAllBytes(stampFile.toPath());
                    if (stampBytes.length > 0 && stampBytes.length <= 1024) {
                        String stampText = decodeUtf8Strict(stampBytes);
                        String[] lines = stampText.split("\n", -1);
                        if (lines.length >= 3
                                && expectedStamp.equals(lines[0].trim())
                                && SHA256_HEX_PATTERN.matcher(lines[1].trim()).matches()
                                && Long.toString(existingLen).equals(lines[2].trim())) {
                            String canon = codePak.getCanonicalPath();
                            if (canon.indexOf('|') < 0) {
                                return new CodePakSyncResult(codePak, canon, lines[1].trim(), false);
                            }
                        }
                    }
                } catch (IOException ignored) {
                    // Fall through and re-extract cleanly.
                }
            }
        }

        if (!codeDir.exists() && !codeDir.mkdirs()) {
            throw new IOException("Could not create code directory: " + codeDir);
        }

        File tmpPak = createTempFile(codeDir, ".code_pak_tmp_");
        File tmpStamp = null;
        try {
            MessageDigest md = newSha256();
            long written;
            try (InputStream in = streamSupplier.open()) {
                if (in == null) {
                    throw new IOException("Code pak input stream is null");
                }
                written = copyBoundedWithDigest(in, tmpPak, MAX_CODE_PAK_BYTES, md);
            }
            if (written < PAK_EOCD_MIN || !hasZipLocalHeaderSignature(tmpPak)) {
                throw new IOException("Extracted te4-code.pak is not a valid ZIP archive");
            }
            boolean hasBoot = false;
            try (ZipFile zf = new ZipFile(tmpPak)) {
                Enumeration<? extends ZipEntry> en = zf.entries();
                while (en.hasMoreElements()) {
                    ZipEntry ze = en.nextElement();
                    String name = ze.getName();
                    if (!isSafeZipEntryName(name)) {
                        throw new IOException("Unsafe entry path in te4-code.pak: " + name);
                    }
                    if (!ze.isDirectory() && "bootstrap/boot.lua".equals(name) && ze.getSize() > 0L) {
                        hasBoot = true;
                    }
                }
            } catch (ZipException e) {
                throw new IOException("Corrupt te4-code.pak ZIP: " + e.getMessage(), e);
            }
            if (!hasBoot) {
                throw new IOException("te4-code.pak is missing bootstrap/boot.lua");
            }

            String shaHex = toHexLower(md.digest());
            atomicMoveReplace(tmpPak, codePak);
            tmpPak = null;

            String canon = codePak.getCanonicalPath();
            if (canon.indexOf('|') >= 0) {
                throw new IOException("te4-code.pak canonical path contains forbidden '|' character");
            }

            tmpStamp = createTempFile(codeDir, ".code_stamp_tmp_");
            String stampContent = expectedStamp + "\n" + shaHex + "\n" + written + "\n";
            Files.write(tmpStamp.toPath(), stampContent.getBytes(StandardCharsets.UTF_8));
            atomicMoveReplace(tmpStamp, stampFile);
            tmpStamp = null;

            return new CodePakSyncResult(codePak, canon, shaHex, true);
        } finally {
            deleteQuietly(tmpPak);
            deleteQuietly(tmpStamp);
        }
    }

    // -------------------------------------------------------------------------
    // Base-Pack Fingerprinting & Usable External Base Asset Probe
    // -------------------------------------------------------------------------

    public static String computeBaseFingerprint(
            boolean bundledInApk,
            int versionCode,
            String versionName,
            long apkLastUpdateTime,
            File externalPakFile) {
        return computeBaseFingerprint(
                bundledInApk, versionCode, versionName, apkLastUpdateTime, externalPakFile, null);
    }

    public static String computeBaseFingerprint(
            boolean bundledInApk,
            int versionCode,
            String versionName,
            long apkLastUpdateTime,
            File externalPakFile,
            String bundledCodePakSha256) {
        String safeVer = versionName != null ? versionName : "";
        boolean hasCodePak = bundledCodePakSha256 != null && !bundledCodePakSha256.isEmpty();
        if (bundledInApk) {
            return "apk:" + versionCode + ":" + safeVer + ":" + apkLastUpdateTime;
        }
        if (externalPakFile != null && isRegularNonSymlinkFile(externalPakFile)) {
            String sampleHash = sha256HeadTail64KB(externalPakFile);
            if (sampleHash != null) {
                if (hasCodePak) {
                    return "ext:" + versionCode + ":" + apkLastUpdateTime + ":" + bundledCodePakSha256
                            + ":" + externalPakFile.length() + ":" + sampleHash;
                }
                return "ext:" + versionCode + ":" + externalPakFile.length() + ":" + sampleHash;
            }
        }
        if (hasCodePak) {
            return "loose:" + versionCode + ":" + safeVer + ":" + apkLastUpdateTime + ":" + bundledCodePakSha256;
        }
        return "loose:" + versionCode + ":" + safeVer;
    }

    private static String sha256HeadTail64KB(File file) {
        try (RandomAccessFile raf = new RandomAccessFile(file, "r")) {
            long len = raf.length();
            MessageDigest md = newSha256();
            byte[] buf = new byte[FINGERPRINT_SAMPLE_BYTES];
            int headLen = (int) Math.min(len, FINGERPRINT_SAMPLE_BYTES);
            if (headLen > 0) {
                raf.seek(0L);
                raf.readFully(buf, 0, headLen);
                md.update(buf, 0, headLen);
            }
            if (len > FINGERPRINT_SAMPLE_BYTES) {
                long tailStart = Math.max(FINGERPRINT_SAMPLE_BYTES, len - FINGERPRINT_SAMPLE_BYTES);
                int tailLen = (int) (len - tailStart);
                raf.seek(tailStart);
                raf.readFully(buf, 0, tailLen);
                md.update(buf, 0, tailLen);
            }
            return toHexLower(md.digest());
        } catch (IOException e) {
            return null;
        }
    }

    /**
     * Finds a structurally usable external base asset source ({@code te4-assets.pak} in
     * internal or external storage with a valid ZIP32 EOCD header, or legacy loose
     * {@code bootstrap/boot.lua}). Returns {@code null} if missing, empty, or corrupt.
     */
    public static File findUsableExternalBaseAssets(File filesDir, File extFilesDir) {
        if (filesDir != null) {
            File internalPak = new File(filesDir, ASSETS_PAK_FILENAME);
            if (isUsablePakFastCheck(internalPak)) {
                return internalPak;
            }
        }
        if (extFilesDir != null) {
            File extPak = new File(extFilesDir, ASSETS_PAK_FILENAME);
            if (isUsablePakFastCheck(extPak)) {
                return extPak;
            }
        }
        if (filesDir != null) {
            File looseBoot = new File(filesDir, "bootstrap/boot.lua");
            if (isRegularNonSymlinkFile(looseBoot) && looseBoot.length() > 0L) {
                return looseBoot;
            }
        }
        return null;
    }

    public static boolean hasExternalBaseAssets(File filesDir, File extFilesDir) {
        return findUsableExternalBaseAssets(filesDir, extFilesDir) != null;
    }

    private static boolean isUsablePakFastCheck(File file) {
        if (!isRegularNonSymlinkFile(file)) return false;
        long len = file.length();
        if (len < PAK_EOCD_MIN || len > ZIP32_MAX_SIZE) return false;
        if (!hasZipLocalHeaderSignature(file)) return false;
        try {
            return parseAndValidateZip32Eocd(file, len) != null;
        } catch (IOException e) {
            return false;
        }
    }

    // -------------------------------------------------------------------------
    // Decoupled Base Asset Pack (te4-assets.pak) — 1:1 android_apk_pak.c Validator
    // -------------------------------------------------------------------------

    private static final class EocdInfo {
        final long eocdAbsOff;
        final int totalEntries;
        final long cdSize;
        final long cdOff;

        EocdInfo(long eocdAbsOff, int totalEntries, long cdSize, long cdOff) {
            this.eocdAbsOff = eocdAbsOff;
            this.totalEntries = totalEntries;
            this.cdSize = cdSize;
            this.cdOff = cdOff;
        }
    }

    private static EocdInfo parseAndValidateZip32Eocd(File file, long totalLen) throws IOException {
        if (totalLen < PAK_EOCD_MIN || totalLen > ZIP32_MAX_SIZE) {
            return null;
        }
        int tailLen = (int) Math.min(totalLen, PAK_EOCD_MAX);
        byte[] tail = new byte[tailLen];
        try (RandomAccessFile raf = new RandomAccessFile(file, "r")) {
            raf.seek(totalLen - tailLen);
            raf.readFully(tail);
            int eocdPos = -1;
            for (int i = tailLen - PAK_EOCD_MIN; i >= 0; i--) {
                if (rdLe32(tail, i) == 0x06054b50L) {
                    int commentLen = rdLe16(tail, i + 20);
                    if (i + PAK_EOCD_MIN + commentLen == tailLen) {
                        eocdPos = i;
                        break;
                    }
                }
            }
            if (eocdPos < 0) return null;
            long eocdAbsOff = (totalLen - tailLen) + eocdPos;
            // Check ZIP64 EOCD locator using absolute offset (even when comment is near 64 KiB)
            if (eocdAbsOff >= 20L) {
                byte[] locSig = new byte[4];
                raf.seek(eocdAbsOff - 20L);
                raf.readFully(locSig);
                if (rdLe32(locSig, 0) == 0x07064b50L) {
                    return null;
                }
            }
            int diskNo = rdLe16(tail, eocdPos + 4);
            int cdDisk = rdLe16(tail, eocdPos + 6);
            int diskEntries = rdLe16(tail, eocdPos + 8);
            int totalEntries = rdLe16(tail, eocdPos + 10);
            long cdSize = rdLe32(tail, eocdPos + 12);
            long cdOff = rdLe32(tail, eocdPos + 16);
            if (diskNo != 0 || cdDisk != 0 || diskEntries != totalEntries) return null;
            if (totalEntries == 0 || totalEntries >= PAK_MAX_ENTRIES
                    || cdSize == 0xFFFFFFFFL || cdOff == 0xFFFFFFFFL) {
                return null;
            }
            if (cdOff < 0 || cdSize < 0 || cdOff + cdSize > eocdAbsOff) {
                return null;
            }
            return new EocdInfo(eocdAbsOff, totalEntries, cdSize, cdOff);
        }
    }

    /**
     * Strict 1:1 raw ZIP32 STORED validator matching {@code src/physfs/platform/android_apk_pak.c}.
     * When {@code allowMediaOnly} is true (Thin APK with bundled {@code assets/te4-code.pak}),
     * accepts both new media-only {@code te4-assets.pak} and legacy full {@code te4-assets.pak}.
     */
    private static String validatePakBinaryStrict(
            File file,
            long totalLen,
            boolean allowMediaOnly,
            AtomicBoolean cancelFlag,
            PakProgressListener progress) throws IOException {
        if (cancelFlag != null && cancelFlag.get()) {
            throw new CancelledException("Verification cancelled");
        }
        if (!hasZipLocalHeaderSignature(file)) {
            return "File does not start with ZIP local file header";
        }
        EocdInfo eocd = parseAndValidateZip32Eocd(file, totalLen);
        if (eocd == null) {
            return "Invalid ZIP32 EOCD (or unsupported ZIP64/multi-disk archive)";
        }

        Set<String> normalizedNames = new HashSet<>();
        Set<String> foundDirs = new HashSet<>();
        Set<String> foundSentinels = new HashSet<>();
        boolean hasGameDir = false;
        boolean hasMediaGfxPng = false;
        boolean hasMediaFontTtf = false;
        boolean hasMediaAudioOgg = false;
        byte[] cdHdr = new byte[PAK_CDH_MIN];
        byte[] lfhHdr = new byte[PAK_LFH_MIN];
        byte[] crcBuf = new byte[COPY_BUF_SIZE];
        CRC32 payloadCrc = new CRC32();
        long verifyDenom = Math.max(1L, eocd.cdOff);
        long verifiedBytes = 0L;
        long lastReportedVerify = 0L;

        if (progress != null) {
            progress.onVerifyProgress(0L, verifyDenom);
        }

        try (RandomAccessFile raf = new RandomAccessFile(file, "r")) {
            long pos = 0L;
            for (int idx = 0; idx < eocd.totalEntries; idx++) {
                if (cancelFlag != null && cancelFlag.get()) {
                    throw new CancelledException("Verification cancelled");
                }
                if (eocd.cdSize - pos < PAK_CDH_MIN) {
                    return "Truncated central directory header";
                }
                raf.seek(eocd.cdOff + pos);
                raf.readFully(cdHdr);
                if (rdLe32(cdHdr, 0) != 0x02014b50L) {
                    return "Invalid central directory signature";
                }
                int flags = rdLe16(cdHdr, 8);
                int method = rdLe16(cdHdr, 10);
                long crc = rdLe32(cdHdr, 16);
                long compSize = rdLe32(cdHdr, 20);
                long uncompSize = rdLe32(cdHdr, 24);
                int nameLen = rdLe16(cdHdr, 28);
                int extraLen = rdLe16(cdHdr, 30);
                int commentLen = rdLe16(cdHdr, 32);
                int startDisk = rdLe16(cdHdr, 34);
                long lfhOff = rdLe32(cdHdr, 42);

                if (startDisk != 0) return "Multi-disk entry not supported";
                if ((flags & PAK_FORBIDDEN_FLAGS) != 0) {
                    return "Forbidden ZIP flags (encrypted or data descriptor) in te4-assets.pak";
                }
                if (method != 0) {
                    return "te4-assets.pak entries must be uncompressed (STORED)";
                }
                if (compSize != uncompSize) {
                    return "Compressed and uncompressed sizes differ for STORED entry";
                }
                if (compSize == 0xFFFFFFFFL || lfhOff == 0xFFFFFFFFL || lfhOff >= eocd.cdOff) {
                    return "ZIP64 or out-of-bounds offset in central directory";
                }
                if (nameLen <= 0 || nameLen > PAK_MAX_PATH_UTF8_BYTES) {
                    return "Invalid entry name length";
                }
                long recLen = (long) PAK_CDH_MIN + nameLen + extraLen + commentLen;
                if (pos + recLen > eocd.cdSize) {
                    return "Central directory record exceeds CD bounds";
                }

                byte[] nameBytes = new byte[nameLen];
                raf.readFully(nameBytes);
                String name;
                try {
                    name = decodeUtf8Strict(nameBytes);
                } catch (CharacterCodingException e) {
                    return "Invalid UTF-8 entry name in te4-assets.pak";
                }
                if (!isSafeZipEntryName(name)) {
                    return "Unsafe entry path: " + name;
                }
                boolean isDir = name.endsWith("/");
                if (isDir && uncompSize != 0L) {
                    return "Non-empty directory entry: " + name;
                }
                String norm = isDir ? name.substring(0, name.length() - 1) : name;
                if (!normalizedNames.add(norm)) {
                    return "Duplicate or conflicting entry path: " + norm;
                }

                if (extraLen > 0) {
                    byte[] cdExtra = new byte[extraLen];
                    raf.readFully(cdExtra);
                    if (!validateExtraNoZip64(cdExtra)) {
                        return "ZIP64 extra field in central directory: " + name;
                    }
                }

                // Verify corresponding Local File Header (LFH)
                if (lfhOff + PAK_LFH_MIN > eocd.cdOff) {
                    return "Local file header exceeds central directory offset: " + name;
                }
                raf.seek(lfhOff);
                raf.readFully(lfhHdr);
                if (rdLe32(lfhHdr, 0) != 0x04034b50L) {
                    return "Invalid local file header signature for: " + name;
                }
                int lfhFlags = rdLe16(lfhHdr, 6);
                int lfhMethod = rdLe16(lfhHdr, 8);
                long lfhCrc = rdLe32(lfhHdr, 14);
                long lfhComp = rdLe32(lfhHdr, 18);
                long lfhUncomp = rdLe32(lfhHdr, 22);
                int lfhNameLen = rdLe16(lfhHdr, 26);
                int lfhExtraLen = rdLe16(lfhHdr, 28);
                if ((lfhFlags & PAK_FORBIDDEN_FLAGS) != 0
                        || lfhFlags != flags
                        || lfhMethod != 0
                        || lfhCrc != crc
                        || lfhComp != compSize
                        || lfhUncomp != uncompSize
                        || lfhNameLen != nameLen) {
                    return "Local file header mismatch for: " + name;
                }
                long dataOff = lfhOff + PAK_LFH_MIN + lfhNameLen + lfhExtraLen;
                if (dataOff < 0 || dataOff + compSize > eocd.cdOff) {
                    return "Entry data exceeds central directory offset: " + name;
                }
                byte[] lfhNameBytes = new byte[lfhNameLen];
                raf.readFully(lfhNameBytes);
                for (int k = 0; k < nameLen; k++) {
                    if (lfhNameBytes[k] != nameBytes[k]) {
                        return "Local filename bytes mismatch CD for: " + name;
                    }
                }
                if (lfhExtraLen > 0) {
                    byte[] lfhExtra = new byte[lfhExtraLen];
                    raf.readFully(lfhExtra);
                    if (!validateExtraNoZip64(lfhExtra)) {
                        return "ZIP64 extra field in local header: " + name;
                    }
                }

                // Stream STORED payload bytes through CRC-32 to detect payload corruption (R1 / Major-2).
                if (!isDir && compSize > 0L) {
                    payloadCrc.reset();
                    long rem = compSize;
                    raf.seek(dataOff);
                    while (rem > 0L) {
                        if (cancelFlag != null && cancelFlag.get()) {
                            throw new CancelledException("Verification cancelled");
                        }
                        int chunk = (int) Math.min(rem, crcBuf.length);
                        raf.readFully(crcBuf, 0, chunk);
                        payloadCrc.update(crcBuf, 0, chunk);
                        rem -= chunk;
                        verifiedBytes += chunk;
                        if (progress != null && (verifiedBytes - lastReportedVerify >= 2L * 1024L * 1024L)) {
                            lastReportedVerify = verifiedBytes;
                            progress.onVerifyProgress(Math.min(verifiedBytes, verifyDenom), verifyDenom);
                        }
                    }
                    if (payloadCrc.getValue() != crc) {
                        return "Payload CRC-32 mismatch for entry: " + name;
                    }
                }
                verifiedBytes += PAK_LFH_MIN + lfhNameLen + lfhExtraLen;

                if (isDir) {
                    if (MEDIA_PAK_GAME_DIR.equals(name)) {
                        hasGameDir = true;
                    }
                    for (String reqDir : REQUIRED_PAK_DIRS) {
                        if (reqDir.equals(name)) foundDirs.add(reqDir);
                    }
                } else {
                    if (uncompSize > 0L) {
                        String lowerName = name.toLowerCase(Locale.ROOT);
                        if (name.startsWith(MEDIA_PAK_GFX_PREFIX) && lowerName.endsWith(".png")) {
                            hasMediaGfxPng = true;
                        } else if (name.startsWith(MEDIA_PAK_FONT_PREFIX) && lowerName.endsWith(".ttf")) {
                            hasMediaFontTtf = true;
                        } else if ((name.startsWith(MEDIA_PAK_SOUND_PREFIX) || name.startsWith(MEDIA_PAK_MUSIC_PREFIX))
                                && lowerName.endsWith(".ogg")) {
                            hasMediaAudioOgg = true;
                        }
                    }
                    for (String sentinel : REQUIRED_PAK_SENTINELS) {
                        if (sentinel.equals(name)) {
                            if (uncompSize <= 0L) {
                                return "te4-assets.pak sentinel file is empty: " + name;
                            }
                            foundSentinels.add(sentinel);
                        }
                    }
                }

                pos += recLen;
            }
            if (pos != eocd.cdSize) {
                return "Central directory trailing bytes mismatch";
            }
        }

        if (progress != null) {
            progress.onVerifyProgress(verifyDenom, verifyDenom);
        }

        boolean fullValid = (foundDirs.size() == REQUIRED_PAK_DIRS.length)
                && (foundSentinels.size() == REQUIRED_PAK_SENTINELS.length);
        boolean mediaValid = allowMediaOnly
                && hasGameDir && hasMediaGfxPng && hasMediaFontTtf && hasMediaAudioOgg;
        if (fullValid || mediaValid) {
            return null;
        }
        if (allowMediaOnly) {
            if (!hasGameDir) {
                return "te4-assets.pak is missing required directory: " + MEDIA_PAK_GAME_DIR;
            }
            if (!hasMediaGfxPng) {
                return "te4-assets.pak is missing required .png graphics under: " + MEDIA_PAK_GFX_PREFIX;
            }
            if (!hasMediaFontTtf) {
                return "te4-assets.pak is missing required .ttf font under: " + MEDIA_PAK_FONT_PREFIX;
            }
            return "te4-assets.pak is missing required .ogg audio under: " + MEDIA_PAK_SOUND_PREFIX
                    + " or " + MEDIA_PAK_MUSIC_PREFIX;
        }
        for (String reqDir : REQUIRED_PAK_DIRS) {
            if (!foundDirs.contains(reqDir)) {
                return "te4-assets.pak is missing required explicit directory entry: " + reqDir;
            }
        }
        for (String sentinel : REQUIRED_PAK_SENTINELS) {
            if (!foundSentinels.contains(sentinel)) {
                return "te4-assets.pak is missing required file: " + sentinel;
            }
        }
        return null;
    }

    private static boolean validateExtraNoZip64(byte[] extra) {
        int off = 0;
        int len = extra.length;
        while (off < len) {
            if (len - off < 4) return false;
            int hid = rdLe16(extra, off);
            int hsz = rdLe16(extra, off + 2);
            off += 4;
            if (hsz > len - off) return false;
            if (hid == PAK_EXTRA_ID_ZIP64) return false;
            off += hsz;
        }
        return true;
    }

    public static ImportResult importBaseAssetsPak(
            File filesDir,
            InputStream in,
            ProgressListener progress) {
        return importBaseAssetsPak(filesDir, in, false, progress);
    }

    public static ImportResult importBaseAssetsPak(
            File filesDir,
            InputStream in,
            boolean allowMediaOnly,
            ProgressListener progress) {
        PakProgressListener adapter = (progress == null) ? null : new PakProgressListener() {
            @Override
            public void onCopyProgress(long bytesCopied, long expectedTotalBytes) {
                progress.onProgress(bytesCopied);
            }

            @Override
            public void onVerifyProgress(long bytesVerified, long totalBytes) {
            }
        };
        return importBaseAssetsPak(filesDir, in, -1L, allowMediaOnly, null, adapter);
    }

    public static ImportResult importBaseAssetsPak(
            File filesDir,
            InputStream in,
            long expectedTotalBytes,
            boolean allowMediaOnly,
            AtomicBoolean cancelFlag,
            PakProgressListener progress) {
        if (filesDir == null || in == null) {
            return new ImportResult(Status.IO_ERROR, "Invalid destination or input stream", null, 0, 0, 0L);
        }
        if (cancelFlag != null && cancelFlag.get()) {
            return new ImportResult(Status.CANCELLED, "Import cancelled", null, 0, 0, 0L);
        }

        // Preflight first 4 bytes for ZIP local header magic (PK\x03\x04) BEFORE touching disk.
        byte[] magic = new byte[4];
        int magicRead = 0;
        try {
            while (magicRead < 4) {
                if (cancelFlag != null && cancelFlag.get()) {
                    return new ImportResult(Status.CANCELLED, "Import cancelled", null, 0, 0, 0L);
                }
                int r = in.read(magic, magicRead, 4 - magicRead);
                if (r < 0) break;
                magicRead += r;
            }
        } catch (IOException e) {
            return new ImportResult(Status.IO_ERROR, "I/O error: " + e.getMessage(), null, 0, 0, 0L);
        }
        if (magicRead < 4
                || magic[0] != 'P'
                || magic[1] != 'K'
                || magic[2] != 0x03
                || magic[3] != 0x04) {
            return new ImportResult(
                    Status.INVALID_ARCHIVE,
                    "File does not start with ZIP local file header (PK\\x03\\x04)",
                    null, 0, 0, 0L);
        }

        if (!filesDir.exists() && !filesDir.mkdirs()) {
            return new ImportResult(Status.IO_ERROR, "Could not create files directory", null, 0, 0, 0L);
        }

        File tmpFile = createTempFile(filesDir, ".assets_pak_tmp_");
        try {
            long totalBytes = copyBoundedWithPrefix(
                    magic, in, tmpFile, ZIP32_MAX_SIZE, expectedTotalBytes, cancelFlag, progress);
            if (totalBytes < PAK_EOCD_MIN) {
                return new ImportResult(Status.INVALID_ARCHIVE, "File is too small to be a ZIP32 archive", null, 0, 0, 0L);
            }
            String err = validatePakBinaryStrict(tmpFile, totalBytes, allowMediaOnly, cancelFlag, progress);
            if (err != null) {
                Status st = err.contains("missing required") || err.contains("Unsafe") || err.contains("Duplicate")
                        ? Status.INVALID_ENTRIES : Status.INVALID_ARCHIVE;
                return new ImportResult(st, err, null, 0, 0, 0L);
            }

            if (cancelFlag != null && cancelFlag.get()) {
                return new ImportResult(Status.CANCELLED, "Import cancelled", null, 0, 0, 0L);
            }

            File dest = new File(filesDir, ASSETS_PAK_FILENAME);
            atomicMoveReplace(tmpFile, dest);
            tmpFile = null;

            // Retire any active/pending hotfix patch cleanly on next restart since base pack changed.
            stageRollbackPatchInternal(filesDir);
            return new ImportResult(Status.OK, "Installed " + ASSETS_PAK_FILENAME, null, 0, 0, totalBytes);
        } catch (CancelledException e) {
            return new ImportResult(Status.CANCELLED, "Import cancelled", null, 0, 0, 0L);
        } catch (LimitExceededException e) {
            return new ImportResult(Status.LIMIT_EXCEEDED, e.getMessage(), null, 0, 0, 0L);
        } catch (IOException e) {
            return new ImportResult(Status.IO_ERROR, "I/O error: " + e.getMessage(), null, 0, 0, 0L);
        } finally {
            deleteQuietly(tmpFile);
        }
    }

    // -------------------------------------------------------------------------
    // Incremental Hotfix Patch (.teap) — Immutable Generations & Staged State
    // -------------------------------------------------------------------------

    public static ImportResult importPatch(
            File filesDir,
            String displayName,
            InputStream in,
            int currentNativeAbi,
            String currentBaseFingerprint) {
        if (filesDir == null || in == null) {
            return new ImportResult(Status.IO_ERROR, "Invalid destination or input stream", null, 0, currentNativeAbi, 0L);
        }
        File patchesDir = new File(filesDir, PATCHES_DIR_NAME);
        File gensDir = new File(patchesDir, GENERATIONS_DIR_NAME);
        if (!gensDir.exists() && !gensDir.mkdirs()) {
            return new ImportResult(Status.IO_ERROR, "Could not create patches/generations directory",
                    null, 0, currentNativeAbi, 0L);
        }

        File tmpFile = createTempFile(gensDir, ".patch_tmp_");
        try {
            MessageDigest archiveDigest = newSha256();
            long compressedBytes = copyBoundedWithDigest(in, tmpFile, MAX_PATCH_COMPRESSED_BYTES, archiveDigest);
            if (compressedBytes < PAK_EOCD_MIN || !hasZipLocalHeaderSignature(tmpFile)) {
                return new ImportResult(Status.INVALID_ARCHIVE, "File is not a valid ZIP archive",
                        null, 0, currentNativeAbi, 0L);
            }
            String archiveSha256 = toHexLower(archiveDigest.digest());

            Map<String, LocalEntryInfo> localEntries = new LinkedHashMap<>();
            Set<String> normalizedNames = new HashSet<>();
            byte[] buf = new byte[COPY_BUF_SIZE];
            byte[] patchJsonBytes = null;
            int entryCount = 0;
            long totalUncompressed = 0L;
            boolean requiresTomeConfirm = false;

            try (ZipInputStream zis = new ZipInputStream(new BufferedInputStream(new FileInputStream(tmpFile)))) {
                ZipEntry entry;
                while ((entry = zis.getNextEntry()) != null) {
                    entryCount++;
                    if (entryCount > MAX_PATCH_ENTRIES) {
                        return new ImportResult(Status.LIMIT_EXCEEDED,
                                "Patch exceeds maximum entry count (" + MAX_PATCH_ENTRIES + ")",
                                null, 0, currentNativeAbi, 0L);
                    }
                    String name = entry.getName();
                    if (!isSafeZipEntryName(name)) {
                        return new ImportResult(Status.INVALID_ENTRIES, "Unsafe ZIP entry path: " + name,
                                null, 0, currentNativeAbi, 0L);
                    }
                    String norm = name.endsWith("/") ? name.substring(0, name.length() - 1) : name;
                    if (!normalizedNames.add(norm)) {
                        return new ImportResult(Status.INVALID_ENTRIES, "Duplicate ZIP entry path: " + norm,
                                null, 0, currentNativeAbi, 0L);
                    }

                    boolean isManifest = !entry.isDirectory() && "patch.json".equals(name);
                    if (!entry.isDirectory() && !isManifest) {
                        if (!isAllowedPatchEntry(name)) {
                            return new ImportResult(Status.INVALID_ENTRIES,
                                    "Disallowed patch entry path: " + name, null, 0, currentNativeAbi, 0L);
                        }
                        if (name.startsWith("game/modules/tome/")) {
                            requiresTomeConfirm = true;
                        }
                    }

                    CRC32 crc = new CRC32();
                    MessageDigest sha = newSha256();
                    ByteArrayOutputStream manifestBuf = isManifest ? new ByteArrayOutputStream() : null;
                    long entryBytes = 0L;
                    int n;
                    while ((n = zis.read(buf)) > 0) {
                        entryBytes += n;
                        totalUncompressed += n;
                        if (totalUncompressed > MAX_PATCH_UNCOMPRESSED_BYTES) {
                            return new ImportResult(Status.LIMIT_EXCEEDED,
                                    "Patch exceeds maximum uncompressed size (" + MAX_PATCH_UNCOMPRESSED_BYTES + " bytes)",
                                    null, 0, currentNativeAbi, 0L);
                        }
                        crc.update(buf, 0, n);
                        if (!entry.isDirectory() && !isManifest) {
                            sha.update(buf, 0, n);
                        }
                        if (manifestBuf != null) {
                            if (manifestBuf.size() + n > MAX_PATCH_JSON_BYTES) {
                                return new ImportResult(Status.LIMIT_EXCEEDED,
                                        "patch.json exceeds maximum size (" + MAX_PATCH_JSON_BYTES + " bytes)",
                                        null, 0, currentNativeAbi, 0L);
                            }
                            manifestBuf.write(buf, 0, n);
                        }
                    }
                    zis.closeEntry();

                    String hexSha = (!entry.isDirectory() && !isManifest) ? toHexLower(sha.digest()) : null;
                    localEntries.put(name, new LocalEntryInfo(
                            entry.isDirectory(), entry.getMethod(), entryBytes, crc.getValue(), hexSha));
                    if (isManifest && manifestBuf != null) {
                        patchJsonBytes = manifestBuf.toByteArray();
                    }
                }
            } catch (ZipException e) {
                return new ImportResult(Status.INVALID_ARCHIVE, "Corrupt ZIP archive: " + e.getMessage(),
                        null, 0, currentNativeAbi, 0L);
            }

            if (entryCount == 0) {
                return new ImportResult(Status.INVALID_ARCHIVE, "Empty ZIP archive",
                        null, 0, currentNativeAbi, 0L);
            }
            if (patchJsonBytes == null) {
                return new ImportResult(Status.INVALID_MANIFEST, "Patch archive is missing patch.json",
                        null, 0, currentNativeAbi, 0L);
            }

            String patchJsonText;
            try {
                patchJsonText = decodeUtf8Strict(patchJsonBytes);
            } catch (CharacterCodingException e) {
                return new ImportResult(Status.INVALID_MANIFEST, "patch.json is not valid UTF-8",
                        null, 0, currentNativeAbi, 0L);
            }

            String parityErr = verifyCentralDirectoryParity(tmpFile, localEntries);
            if (parityErr != null) {
                return new ImportResult(Status.INVALID_ARCHIVE, parityErr, null, 0, currentNativeAbi, 0L);
            }

            ParsedManifest manifest = parsePatchManifest(patchJsonText);
            if (manifest == null) {
                return new ImportResult(Status.INVALID_MANIFEST, "Invalid or malformed patch.json",
                        null, 0, currentNativeAbi, 0L);
            }
            if (manifest.minNativeAbi > currentNativeAbi) {
                return new ImportResult(Status.INCOMPATIBLE_NATIVE_ABI,
                        "Patch requires native ABI " + manifest.minNativeAbi
                                + " (current app is ABI " + currentNativeAbi + ")",
                        null, manifest.minNativeAbi, currentNativeAbi, 0L);
            }

            int payloadFileCount = 0;
            for (Map.Entry<String, LocalEntryInfo> e : localEntries.entrySet()) {
                if (!e.getValue().isDirectory && !"patch.json".equals(e.getKey())) {
                    payloadFileCount++;
                }
            }
            if (payloadFileCount == 0) {
                return new ImportResult(Status.INVALID_ENTRIES, "Patch contains no overlay files",
                        null, manifest.minNativeAbi, currentNativeAbi, 0L);
            }

            // Mandatory non-empty sha256 map for format == 1
            for (Map.Entry<String, LocalEntryInfo> e : localEntries.entrySet()) {
                String name = e.getKey();
                LocalEntryInfo info = e.getValue();
                if (info.isDirectory || "patch.json".equals(name)) continue;
                String expected = manifest.sha256Map.get(name);
                if (expected == null) {
                    return new ImportResult(Status.INTEGRITY_MISMATCH,
                            "Unlisted file not present in patch.json sha256 manifest: " + name,
                            null, manifest.minNativeAbi, currentNativeAbi, 0L);
                }
                if (!expected.equals(info.sha256)) {
                    return new ImportResult(Status.INTEGRITY_MISMATCH,
                            "SHA-256 mismatch for file: " + name,
                            null, manifest.minNativeAbi, currentNativeAbi, 0L);
                }
            }
            for (String key : manifest.sha256Map.keySet()) {
                LocalEntryInfo info = localEntries.get(key);
                if (info == null || info.isDirectory || "patch.json".equals(key)) {
                    return new ImportResult(Status.INTEGRITY_MISMATCH,
                            "Missing file listed in patch.json sha256 manifest: " + key,
                            null, manifest.minNativeAbi, currentNativeAbi, 0L);
                }
            }

            String genFilename = "gen_" + System.currentTimeMillis() + "_" + TEMP_SEQ.getAndIncrement() + ".teap";
            File genFile = new File(gensDir, genFilename);

            PatchMetadata stagedMeta = new PatchMetadata(
                    genFilename,
                    archiveSha256,
                    manifest.patchId,
                    manifest.patchVersion,
                    manifest.minNativeAbi,
                    manifest.baseAppVersion,
                    manifest.description,
                    currentBaseFingerprint != null ? currentBaseFingerprint : "",
                    payloadFileCount,
                    requiresTomeConfirm,
                    false,
                    false,
                    0,
                    "");

            synchronized (STATE_FILE_LOCK) {
                atomicMoveReplace(tmpFile, genFile);
                tmpFile = null;
                StateReadResult prevRes = readStateStrict(filesDir);
                boolean stateBroken = (prevRes.kind == StateReadKind.CORRUPT || prevRes.kind == StateReadKind.IO_ERROR);
                PatchMetadata keepActive = (prevRes.kind == StateReadKind.OK && prevRes.state != null)
                        ? prevRes.state.active : null;
                PendingAction newPending = new PendingAction("install", stagedMeta);
                writeStateAtomic(patchesDir, new PatchState(keepActive, newPending));
                deleteQuietly(new File(patchesDir, CORRUPT_STATE_FILENAME));
                if (!stateBroken) {
                    pruneObsoleteGenerations(patchesDir, gensDir, keepActive, stagedMeta);
                }
            }

            return new ImportResult(Status.OK,
                    "Staged patch " + stagedMeta.patchId + " v" + stagedMeta.patchVersion
                            + (displayName != null ? " (" + displayName + ")" : ""),
                    stagedMeta, stagedMeta.minNativeAbi, currentNativeAbi, compressedBytes);
        } catch (LimitExceededException e) {
            return new ImportResult(Status.LIMIT_EXCEEDED, e.getMessage(), null, 0, currentNativeAbi, 0L);
        } catch (IOException e) {
            return new ImportResult(Status.IO_ERROR, "I/O error: " + e.getMessage(), null, 0, currentNativeAbi, 0L);
        } finally {
            deleteQuietly(tmpFile);
        }
    }

    /**
     * Stages a patch rollback for the next startup without deleting the currently mounted
     * generation file in-place. Returns {@code true} only if an active or pending patch existed.
     */
    public static boolean stageRollbackPatch(File filesDir) {
        return stageRollbackPatchInternal(filesDir);
    }

    private static boolean stageRollbackPatchInternal(File filesDir) {
        if (filesDir == null) return false;
        File patchesDir = new File(filesDir, PATCHES_DIR_NAME);
        File corruptFile = new File(patchesDir, CORRUPT_STATE_FILENAME);
        synchronized (STATE_FILE_LOCK) {
            boolean hadCorrupt = corruptFile.exists();
            StateReadResult prevRes = readStateStrict(filesDir);
            if (prevRes.kind != StateReadKind.OK || prevRes.state == null) {
                if (hadCorrupt) {
                    deleteQuietly(corruptFile);
                    pruneObsoleteGenerations(patchesDir, new File(patchesDir, GENERATIONS_DIR_NAME), null, null);
                    return true;
                }
                return false;
            }
            PatchState prev = prevRes.state;
            boolean hadActive = prev.active != null;
            boolean hadPendingInstall = prev.pending != null && "install".equals(prev.pending.action);
            if (!hadActive && !hadPendingInstall) {
                if (hadCorrupt) {
                    deleteQuietly(corruptFile);
                    pruneObsoleteGenerations(patchesDir, new File(patchesDir, GENERATIONS_DIR_NAME), null, null);
                    return true;
                }
                return false;
            }
            try {
                if (!patchesDir.exists() && !patchesDir.mkdirs()) return false;
                deleteQuietly(corruptFile);
                if (hadActive) {
                    writeStateAtomic(patchesDir, new PatchState(prev.active, new PendingAction("rollback", null)));
                } else {
                    // Only a pending install existed (nothing mounted in-process); clear cleanly
                    writeStateAtomic(patchesDir, new PatchState(null, null));
                    pruneObsoleteGenerations(patchesDir, new File(patchesDir, GENERATIONS_DIR_NAME), null, null);
                }
                return true;
            } catch (IOException e) {
                return false;
            }
        }
    }

    public static boolean hasAnyPatchState(File filesDir) {
        if (filesDir == null) return false;
        return new File(new File(filesDir, PATCHES_DIR_NAME), STATE_FILENAME).exists();
    }

    public static boolean hasCorruptPatchState(File filesDir) {
        if (filesDir == null) return false;
        return new File(new File(filesDir, PATCHES_DIR_NAME), CORRUPT_STATE_FILENAME).exists();
    }

    public static boolean clearCorruptPatchState(File filesDir) {
        if (filesDir == null) return false;
        File patchesDir = new File(filesDir, PATCHES_DIR_NAME);
        File corruptFile = new File(patchesDir, CORRUPT_STATE_FILENAME);
        synchronized (STATE_FILE_LOCK) {
            if (!corruptFile.exists()) return false;
            boolean deleted = deleteQuietly(corruptFile);
            StateReadResult sr = readStateStrict(filesDir);
            PatchMetadata keepActive = (sr.kind == StateReadKind.OK && sr.state != null) ? sr.state.active : null;
            PatchMetadata keepPending = (sr.kind == StateReadKind.OK && sr.state != null && sr.state.pending != null)
                    ? sr.state.pending.installMeta : null;
            pruneObsoleteGenerations(patchesDir, new File(patchesDir, GENERATIONS_DIR_NAME), keepActive, keepPending);
            return deleted;
        }
    }

    // -------------------------------------------------------------------------
    // Startup Activation, Base-Fingerprint Gate, & Two-Stage Boot Confirmation
    // -------------------------------------------------------------------------

    public static StartupPatchResult prepareStartupPatch(
            File filesDir,
            int currentNativeAbi,
            String currentBaseFingerprint) {
        if (filesDir == null) {
            return new StartupPatchResult(StartupState.INACTIVE, null, null, null, "");
        }
        File patchesDir = new File(filesDir, PATCHES_DIR_NAME);
        File gensDir = new File(patchesDir, GENERATIONS_DIR_NAME);
        File stateFile = new File(patchesDir, STATE_FILENAME);
        File disabledPatch = new File(patchesDir, DISABLED_PATCH_FILENAME);

        PatchState state;
        long snapEpoch;
        synchronized (STATE_FILE_LOCK) {
            StateReadResult sr = readStateStrict(filesDir);
            if (sr.kind == StateReadKind.ABSENT) {
                // T1: Keep generations/*.teap preserved while state.corrupt.json quarantine exists.
                if (!new File(patchesDir, CORRUPT_STATE_FILENAME).exists()) {
                    pruneObsoleteGenerations(patchesDir, gensDir, null, null);
                }
                return new StartupPatchResult(StartupState.INACTIVE, null, null, null, "");
            }
            if (sr.kind == StateReadKind.CORRUPT) {
                // S3/T1: Preserve existing generations/*.teap; quarantine corrupt state.json.
                try {
                    atomicMoveReplace(stateFile, new File(patchesDir, CORRUPT_STATE_FILENAME));
                } catch (IOException ignored) {
                }
                return new StartupPatchResult(StartupState.CORRUPT_DISABLED, null, null, null,
                        "Patch state.json is corrupt");
            }
            if (sr.kind == StateReadKind.IO_ERROR || sr.state == null) {
                // S3: Transient read error — leave state.json and generations/*.teap untouched.
                return new StartupPatchResult(StartupState.CORRUPT_DISABLED, null, null, null,
                        "Patch state.json could not be read");
            }
            state = sr.state;
            snapEpoch = stateEpoch;
        }

        PatchMetadata active = state.active;
        PendingAction pending = state.pending;
        boolean activeHashAlreadyVerified = false;

        // Phase 1: Apply pending action before mounting (hash verification runs outside STATE_FILE_LOCK)
        if (pending != null) {
            if ("rollback".equals(pending.action)) {
                Runnable hook = testHookBeforeRetireForTesting;
                if (hook != null) hook.run();
                synchronized (STATE_FILE_LOCK) {
                    retireActivePatch(filesDir, patchesDir, gensDir, stateFile, snapEpoch, null);
                    deleteQuietly(disabledPatch);
                }
                return new StartupPatchResult(StartupState.INACTIVE, null, null, null, ROLLBACK_APPLIED);
            } else if ("install".equals(pending.action) && pending.installMeta != null) {
                File stagedFile = resolveSafeGenerationFile(gensDir, pending.installMeta.file);
                boolean stagedValid = stagedFile != null
                        && verifyArchiveSha256(stagedFile, pending.installMeta.archiveSha256);
                synchronized (STATE_FILE_LOCK) {
                    PendingAction preservePending = null;
                    if (stateEpoch != snapEpoch) {
                        StateReadResult latest = readStateStrict(filesDir);
                        if (latest.kind == StateReadKind.OK && latest.state != null) {
                            preservePending = latest.state.pending;
                        }
                    }
                    PatchMetadata keepPendingMeta = (preservePending != null) ? preservePending.installMeta : null;
                    if (stagedValid) {
                        active = pending.installMeta;
                        activeHashAlreadyVerified = true;
                        pending = preservePending;
                        deleteQuietly(disabledPatch);
                        try {
                            writeStateAtomic(patchesDir, new PatchState(active, pending));
                            snapEpoch = stateEpoch;
                        } catch (IOException e) {
                            return new StartupPatchResult(StartupState.CORRUPT_DISABLED, null, null, active,
                                    "Could not promote staged patch");
                        }
                        pruneObsoleteGenerations(patchesDir, gensDir, active, keepPendingMeta);
                    } else {
                        pending = preservePending;
                        try {
                            writeStateAtomic(patchesDir, new PatchState(active, pending));
                            snapEpoch = stateEpoch;
                        } catch (IOException ignored) {
                        }
                        pruneObsoleteGenerations(patchesDir, gensDir, active, keepPendingMeta);
                        if (active == null) {
                            return new StartupPatchResult(StartupState.CORRUPT_DISABLED, null, null, null,
                                    "Staged patch file missing or failed integrity check");
                        }
                    }
                }
            }
        }

        if (active == null) {
            synchronized (STATE_FILE_LOCK) {
                if (stateEpoch == snapEpoch) {
                    pruneObsoleteGenerations(patchesDir, gensDir, null, null);
                }
            }
            return new StartupPatchResult(StartupState.INACTIVE, null, null, null, "");
        }

        // Phase 2: Validate active generation
        if (active.minNativeAbi > currentNativeAbi) {
            Runnable hook = testHookBeforeRetireForTesting;
            if (hook != null) hook.run();
            synchronized (STATE_FILE_LOCK) {
                retireActivePatch(filesDir, patchesDir, gensDir, stateFile, snapEpoch, pending);
            }
            return new StartupPatchResult(StartupState.INCOMPATIBLE_DISABLED, null, null, active,
                    "Active patch requires native ABI " + active.minNativeAbi + " > " + currentNativeAbi);
        }

        String curFp = currentBaseFingerprint != null ? currentBaseFingerprint : "";
        if (!Objects.equals(active.baseFingerprint, curFp)) {
            Runnable hook = testHookBeforeRetireForTesting;
            if (hook != null) hook.run();
            synchronized (STATE_FILE_LOCK) {
                retireActivePatch(filesDir, patchesDir, gensDir, stateFile, snapEpoch, pending);
            }
            return new StartupPatchResult(StartupState.AUTO_RETIRED_BASE_CHANGED, null, null, active,
                    "Base asset pack changed; retired previous hotfix patch");
        }

        File activeFile = resolveSafeGenerationFile(gensDir, active.file);
        if (activeFile == null
                || (!activeHashAlreadyVerified && !verifyArchiveSha256(activeFile, active.archiveSha256))) {
            Runnable hook = testHookBeforeRetireForTesting;
            if (hook != null) hook.run();
            synchronized (STATE_FILE_LOCK) {
                retireActivePatch(filesDir, patchesDir, gensDir, stateFile, snapEpoch, pending);
            }
            return new StartupPatchResult(StartupState.CORRUPT_DISABLED, null, null, active,
                    "Active patch generation missing or failed SHA-256 verification");
        }

        String canonicalPath;
        try {
            canonicalPath = activeFile.getCanonicalPath();
        } catch (IOException e) {
            Runnable hook = testHookBeforeRetireForTesting;
            if (hook != null) hook.run();
            synchronized (STATE_FILE_LOCK) {
                retireActivePatch(filesDir, patchesDir, gensDir, stateFile, snapEpoch, pending);
            }
            return new StartupPatchResult(StartupState.CORRUPT_DISABLED, null, null, active,
                    "Could not resolve active patch path");
        }
        if (canonicalPath.indexOf('|') >= 0) {
            Runnable hook = testHookBeforeRetireForTesting;
            if (hook != null) hook.run();
            synchronized (STATE_FILE_LOCK) {
                retireActivePatch(filesDir, patchesDir, gensDir, stateFile, snapEpoch, pending);
            }
            return new StartupPatchResult(StartupState.CORRUPT_DISABLED, null, null, active,
                    "Active patch path contains forbidden '|' character");
        }

        // Phase 3: Anti-brick boot guard
        if (!active.verified && active.pendingBoots >= MAX_PENDING_BOOTS) {
            Runnable hook = testHookBeforeRetireForTesting;
            if (hook != null) hook.run();
        }
        synchronized (STATE_FILE_LOCK) {
            PendingAction latestPending = pending;
            if (stateEpoch != snapEpoch) {
                StateReadResult latest = readStateStrict(filesDir);
                if (latest.kind == StateReadKind.OK && latest.state != null) {
                    latestPending = latest.state.pending;
                }
            }
            if (!active.verified && active.pendingBoots >= MAX_PENDING_BOOTS) {
                try {
                    atomicMoveReplace(activeFile, disabledPatch);
                } catch (IOException e) {
                    deleteQuietly(activeFile);
                }
                retireActivePatch(filesDir, patchesDir, gensDir, stateFile, snapEpoch, latestPending);
                return new StartupPatchResult(StartupState.AUTO_ROLLED_BACK, null, null, active,
                        "Patch failed to confirm boot " + active.pendingBoots + " times and was rolled back");
            }

            String bootToken = UUID.randomUUID().toString();
            int nextPendingBoots = active.verified ? 0 : (active.pendingBoots + 1);
            PatchMetadata updated = active.withState(active.bootConfirmed, active.verified, nextPendingBoots, bootToken);
            try {
                writeStateAtomic(patchesDir, new PatchState(updated, latestPending));
            } catch (IOException e) {
                retireActivePatch(filesDir, patchesDir, gensDir, stateFile, snapEpoch, latestPending);
                return new StartupPatchResult(StartupState.CORRUPT_DISABLED, null, null, active,
                        "Could not persist startup boot guard state");
            }

            return new StartupPatchResult(StartupState.ACTIVE, canonicalPath, bootToken, updated, "");
        }
    }

    /**
     * Generation-bound, two-stage boot confirmation.
     *
     * <p>Rejects any call whose {@code bootToken} does not match {@code state.active.activeBootToken}
     * (so a newly staged pending patch or a base-booted process can never mark an unbooted patch verified).</p>
     */
    public static boolean confirmPatchBoot(File filesDir, String bootToken, String stage) {
        return confirmPatchBootReceipt(filesDir, bootToken, stage) != null;
    }

    // Return the exact committed generation without a second, potentially racing state read.
    static PatchMetadata confirmPatchBootReceipt(File filesDir, String bootToken, String stage) {
        if (filesDir == null || bootToken == null || bootToken.isEmpty()) return null;
        if (!"boot".equals(stage) && !"tome".equals(stage)) return null;

        File patchesDir = new File(filesDir, PATCHES_DIR_NAME);
        synchronized (STATE_FILE_LOCK) {
            StateReadResult sr = readStateStrict(filesDir);
            if (sr.kind != StateReadKind.OK || sr.state == null || sr.state.active == null) return null;
            PatchState state = sr.state;
            PatchMetadata active = state.active;
            if (!bootToken.equals(active.activeBootToken)) {
                return null;
            }

            boolean newBootConfirmed = true;
            boolean newVerified;
            int newPendingBoots;
            if (active.requiresTomeConfirm) {
                if ("tome".equals(stage)) {
                    newVerified = true;
                    newPendingBoots = 0;
                } else {
                    newVerified = active.verified;
                    newPendingBoots = active.verified ? 0 : active.pendingBoots;
                }
            } else {
                newVerified = true;
                newPendingBoots = 0;
            }

            if (active.bootConfirmed == newBootConfirmed
                    && active.verified == newVerified
                    && active.pendingBoots == newPendingBoots) {
                return active;
            }

            PatchMetadata updated = active.withState(newBootConfirmed, newVerified, newPendingBoots, active.activeBootToken);
            try {
                writeStateAtomic(patchesDir, new PatchState(updated, state.pending));
                return updated;
            } catch (IOException e) {
                return null;
            }
        }
    }

    public static PatchState getPatchState(File filesDir) {
        synchronized (STATE_FILE_LOCK) {
            StateReadResult sr = readStateStrict(filesDir);
            return sr.kind == StateReadKind.OK ? sr.state : null;
        }
    }

    public static PatchMetadata getInstalledPatchMetadata(File filesDir) {
        PatchState st = getPatchState(filesDir);
        return st != null ? st.active : null;
    }

    // -------------------------------------------------------------------------
    // Generation & State File Helpers
    // -------------------------------------------------------------------------

    private static void retireActivePatch(
            File filesDir,
            File patchesDir,
            File gensDir,
            File stateFile,
            long snapEpoch,
            PendingAction fallbackPending) {
        PendingAction preservePending = fallbackPending;
        if (stateEpoch != snapEpoch) {
            StateReadResult latest = readStateStrict(filesDir);
            if (latest.kind == StateReadKind.OK && latest.state != null) {
                preservePending = latest.state.pending;
            }
        }
        PatchMetadata keepPendingMeta = (preservePending != null) ? preservePending.installMeta : null;
        try {
            writeStateAtomic(patchesDir, new PatchState(null, preservePending));
        } catch (IOException ignored) {
            if (preservePending == null) {
                deleteQuietly(stateFile);
            }
        }
        pruneObsoleteGenerations(patchesDir, gensDir, null, keepPendingMeta);
    }

    private static File resolveSafeGenerationFile(File gensDir, String filename) {
        if (gensDir == null || filename == null || !SAFE_GEN_FILENAME_PATTERN.matcher(filename).matches()) {
            return null;
        }
        File candidate = new File(gensDir, filename);
        if (!isRegularNonSymlinkFile(candidate)) return null;
        try {
            Path dirCanon = gensDir.getCanonicalFile().toPath();
            Path fileCanon = candidate.getCanonicalFile().toPath();
            if (!fileCanon.startsWith(dirCanon) || !fileCanon.getParent().equals(dirCanon)) {
                return null;
            }
        } catch (IOException e) {
            return null;
        }
        return candidate;
    }

    private static void pruneObsoleteGenerations(File patchesDir, File gensDir, PatchMetadata keep1, PatchMetadata keep2) {
        if (patchesDir == null || gensDir == null) return;
        Path gensPath = gensDir.toPath();
        if (!Files.isDirectory(gensPath, LinkOption.NOFOLLOW_LINKS) || Files.isSymbolicLink(gensPath)) {
            return;
        }
        try {
            File patchesCanon = patchesDir.getCanonicalFile();
            File gensCanon = gensDir.getCanonicalFile();
            if (!patchesCanon.equals(gensCanon.getParentFile())) {
                return;
            }
        } catch (IOException e) {
            return;
        }
        File[] files = gensDir.listFiles();
        if (files == null) return;
        String f1 = keep1 != null ? keep1.file : null;
        String f2 = keep2 != null ? keep2.file : null;
        for (File f : files) {
            String name = f.getName();
            if (!GEN_FILENAME_PATTERN.matcher(name).matches()) continue;
            if (name.equals(f1) || name.equals(f2)) continue;
            deleteQuietly(f);
        }
    }

    private static boolean verifyArchiveSha256(File file, String expectedHex) {
        if (file == null || expectedHex == null || !SHA256_HEX_PATTERN.matcher(expectedHex).matches()) {
            return false;
        }
        try (InputStream is = new BufferedInputStream(new FileInputStream(file))) {
            MessageDigest md = newSha256();
            byte[] buf = new byte[COPY_BUF_SIZE];
            int n;
            while ((n = is.read(buf)) > 0) {
                md.update(buf, 0, n);
            }
            return expectedHex.equals(toHexLower(md.digest()));
        } catch (IOException e) {
            return false;
        }
    }

    // -------------------------------------------------------------------------
    // ZIP Entry Validation & Path Policy
    // -------------------------------------------------------------------------

    static boolean isSafeZipEntryName(String name) {
        if (name == null || name.isEmpty()) return false;
        if (name.indexOf('\0') >= 0 || name.indexOf('\\') >= 0) return false;
        if (name.startsWith("/")) return false;
        if (name.length() >= 2 && name.charAt(1) == ':') return false;
        for (int i = 0; i < name.length(); i++) {
            char c = name.charAt(i);
            if (c < 0x20 || c == 0x7F) return false;
        }
        String trimmed = name.endsWith("/") ? name.substring(0, name.length() - 1) : name;
        if (trimmed.isEmpty()) return false;
        String[] parts = trimmed.split("/", -1);
        for (String part : parts) {
            if (part.isEmpty() || ".".equals(part) || "..".equals(part)) {
                return false;
            }
        }
        return true;
    }

    static boolean isDiscoveryManifestPath(String name) {
        if ("game/engines/default/engine/version.lua".equals(name)) return true;
        if (name.startsWith("game/modules/") && name.endsWith("/init.lua")) {
            String mid = name.substring("game/modules/".length(), name.length() - "/init.lua".length());
            if (!mid.isEmpty() && mid.indexOf('/') < 0) return true;
        }
        if (name.startsWith("game/engines/default/modules/") && name.endsWith("/init.lua")) {
            String mid = name.substring("game/engines/default/modules/".length(), name.length() - "/init.lua".length());
            if (!mid.isEmpty() && mid.indexOf('/') < 0) return true;
        }
        return false;
    }

    private static boolean isAllowedPatchEntry(String name) {
        if (isDiscoveryManifestPath(name)) return false;
        boolean prefixOk = false;
        for (String prefix : ALLOWED_PATCH_PREFIXES) {
            if (name.startsWith(prefix)) {
                prefixOk = true;
                break;
            }
        }
        if (!prefixOk) return false;
        String lower = name.toLowerCase(Locale.ROOT);
        for (String ext : FORBIDDEN_EXTENSIONS) {
            if (lower.endsWith(ext)) return false;
        }
        return true;
    }

    private static String verifyCentralDirectoryParity(
            File archiveFile,
            Map<String, LocalEntryInfo> localEntries) {
        try (ZipFile zf = new ZipFile(archiveFile)) {
            Set<String> seenCentral = new HashSet<>();
            int centralCount = 0;
            Enumeration<? extends ZipEntry> en = zf.entries();
            while (en.hasMoreElements()) {
                ZipEntry ze = en.nextElement();
                centralCount++;
                String name = ze.getName();
                if (!seenCentral.add(name)) {
                    return "Duplicate central directory entry: " + name;
                }
                LocalEntryInfo loc = localEntries.get(name);
                if (loc == null) {
                    return "Central directory entry missing from local stream: " + name;
                }
                if (ze.isDirectory() != loc.isDirectory) {
                    return "Directory flag mismatch for entry: " + name;
                }
                if (ze.getMethod() != loc.method) {
                    return "Compression method mismatch for entry: " + name;
                }
                if (ze.getSize() != loc.size) {
                    return "Uncompressed size mismatch for entry: " + name;
                }
                if (ze.getCrc() != loc.crc32) {
                    return "CRC-32 mismatch for entry: " + name;
                }
            }
            if (centralCount != localEntries.size()) {
                return "Central directory entry count mismatch";
            }
            return null;
        } catch (IOException | RuntimeException e) {
            return "Invalid ZIP central directory: " + e.getMessage();
        }
    }

    private static int rdLe16(byte[] b, int off) {
        return (b[off] & 0xFF) | ((b[off + 1] & 0xFF) << 8);
    }

    private static long rdLe32(byte[] b, int off) {
        return (b[off] & 0xFFL)
                | ((b[off + 1] & 0xFFL) << 8)
                | ((b[off + 2] & 0xFFL) << 16)
                | ((b[off + 3] & 0xFFL) << 24);
    }

    private static boolean hasZipLocalHeaderSignature(File file) {
        if (file == null || file.length() < 4) return false;
        try (InputStream is = new FileInputStream(file)) {
            return is.read() == 'P' && is.read() == 'K' && is.read() == 0x03 && is.read() == 0x04;
        } catch (IOException e) {
            return false;
        }
    }

    // -------------------------------------------------------------------------
    // Pure-Java Strict UTF-8 & JSON Manifest / State Serialization
    // -------------------------------------------------------------------------

    private static String decodeUtf8Strict(byte[] bytes) throws CharacterCodingException {
        CharsetDecoder dec = StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT);
        CharBuffer cb = dec.decode(ByteBuffer.wrap(bytes));
        return cb.toString();
    }

    private static final class ParsedManifest {
        final String patchId;
        final int patchVersion;
        final int minNativeAbi;
        final String baseAppVersion;
        final String description;
        final Map<String, String> sha256Map;

        ParsedManifest(
                String patchId,
                int patchVersion,
                int minNativeAbi,
                String baseAppVersion,
                String description,
                Map<String, String> sha256Map) {
            this.patchId = patchId;
            this.patchVersion = patchVersion;
            this.minNativeAbi = minNativeAbi;
            this.baseAppVersion = baseAppVersion;
            this.description = description;
            this.sha256Map = sha256Map;
        }
    }

    @SuppressWarnings("unchecked")
    private static ParsedManifest parsePatchManifest(String jsonText) {
        Object rootObj = parseJsonStrict(jsonText);
        if (!(rootObj instanceof Map)) return null;
        Map<String, Object> root = (Map<String, Object>) rootObj;

        Integer format = asPositiveInt(root.get("format"));
        if (format == null || format != 1) return null;

        Object patchIdObj = root.get("patch_id");
        if (!(patchIdObj instanceof String)) return null;
        String patchId = (String) patchIdObj;
        if (!PATCH_ID_PATTERN.matcher(patchId).matches()) return null;

        Integer patchVersion = asPositiveInt(root.get("patch_version"));
        if (patchVersion == null) return null;

        Integer minNativeAbi = asPositiveInt(root.get("min_native_abi"));
        if (minNativeAbi == null) return null;

        String baseAppVersion = "";
        if (root.containsKey("base_app_version") && root.get("base_app_version") != null) {
            if (!(root.get("base_app_version") instanceof String)) return null;
            baseAppVersion = (String) root.get("base_app_version");
            if (baseAppVersion.length() > 64) return null;
        }

        String description = "";
        if (root.containsKey("description") && root.get("description") != null) {
            if (!(root.get("description") instanceof String)) return null;
            description = (String) root.get("description");
            if (description.length() > MAX_DESCRIPTION_CHARS) return null;
        }

        // Mandatory non-empty sha256 map for format == 1
        Object shaObj = root.get("sha256");
        if (!(shaObj instanceof Map)) return null;
        Map<String, Object> rawSha = (Map<String, Object>) shaObj;
        if (rawSha.isEmpty()) return null;
        Map<String, String> sha256Map = new LinkedHashMap<>();
        for (Map.Entry<String, Object> e : rawSha.entrySet()) {
            String k = e.getKey();
            Object v = e.getValue();
            if (!isSafeZipEntryName(k) || !(v instanceof String)) return null;
            String hex = (String) v;
            if (!SHA256_HEX_PATTERN.matcher(hex).matches()) return null;
            sha256Map.put(k, hex);
        }

        return new ParsedManifest(patchId, patchVersion, minNativeAbi, baseAppVersion, description, sha256Map);
    }

    private enum StateReadKind {
        ABSENT,
        OK,
        CORRUPT,
        IO_ERROR
    }

    private static final class StateReadResult {
        final StateReadKind kind;
        final PatchState state;

        StateReadResult(StateReadKind kind, PatchState state) {
            this.kind = kind;
            this.state = state;
        }
    }

    @SuppressWarnings("unchecked")
    private static StateReadResult readStateStrict(File filesDir) {
        if (filesDir == null) return new StateReadResult(StateReadKind.ABSENT, null);
        File stateFile = new File(new File(filesDir, PATCHES_DIR_NAME), STATE_FILENAME);
        if (!stateFile.exists() && !Files.isSymbolicLink(stateFile.toPath())) {
            return new StateReadResult(StateReadKind.ABSENT, null);
        }
        if (!isRegularNonSymlinkFile(stateFile)) {
            return new StateReadResult(StateReadKind.CORRUPT, null);
        }
        byte[] bytes;
        try {
            bytes = Files.readAllBytes(stateFile.toPath());
        } catch (IOException e) {
            return new StateReadResult(StateReadKind.IO_ERROR, null);
        }
        try {
            if (bytes.length == 0 || bytes.length > MAX_PATCH_JSON_BYTES) {
                return new StateReadResult(StateReadKind.CORRUPT, null);
            }
            Object rootObj = parseJsonStrict(decodeUtf8Strict(bytes));
            if (!(rootObj instanceof Map)) return new StateReadResult(StateReadKind.CORRUPT, null);
            Map<String, Object> root = (Map<String, Object>) rootObj;

            PatchMetadata active = null;
            if (root.get("active") != null) {
                if (!(root.get("active") instanceof Map)) return new StateReadResult(StateReadKind.CORRUPT, null);
                active = parseMetaObject((Map<String, Object>) root.get("active"));
                if (active == null) return new StateReadResult(StateReadKind.CORRUPT, null);
            }

            PendingAction pending = null;
            if (root.get("pending") != null) {
                if (!(root.get("pending") instanceof Map)) return new StateReadResult(StateReadKind.CORRUPT, null);
                Map<String, Object> pMap = (Map<String, Object>) root.get("pending");
                Object actObj = pMap.get("action");
                if (!(actObj instanceof String)) return new StateReadResult(StateReadKind.CORRUPT, null);
                String action = (String) actObj;
                if ("rollback".equals(action)) {
                    pending = new PendingAction("rollback", null);
                } else if ("install".equals(action)) {
                    PatchMetadata pm = parseMetaObject(pMap);
                    if (pm == null) return new StateReadResult(StateReadKind.CORRUPT, null);
                    pending = new PendingAction("install", pm);
                } else {
                    return new StateReadResult(StateReadKind.CORRUPT, null);
                }
            }
            return new StateReadResult(StateReadKind.OK, new PatchState(active, pending));
        } catch (CharacterCodingException | RuntimeException e) {
            return new StateReadResult(StateReadKind.CORRUPT, null);
        }
    }

    private static PatchMetadata parseMetaObject(Map<String, Object> m) {
        Object fileObj = m.get("file");
        Object shaObj = m.get("archive_sha256");
        Object patchIdObj = m.get("patch_id");
        if (!(fileObj instanceof String) || !SAFE_GEN_FILENAME_PATTERN.matcher((String) fileObj).matches()) {
            return null;
        }
        if (!(shaObj instanceof String) || !SHA256_HEX_PATTERN.matcher((String) shaObj).matches()) {
            return null;
        }
        if (!(patchIdObj instanceof String) || !PATCH_ID_PATTERN.matcher((String) patchIdObj).matches()) {
            return null;
        }
        Integer patchVersion = asPositiveInt(m.get("patch_version"));
        Integer minNativeAbi = asPositiveInt(m.get("min_native_abi"));
        Integer fileCount = asNonNegativeInt(m.get("file_count"));
        Integer pendingBoots = asNonNegativeInt(m.get("pending_boots"));
        Object reqTomeObj = m.get("requires_tome_confirm");
        Object bootConfObj = m.get("boot_confirmed");
        Object verifiedObj = m.get("verified");
        if (patchVersion == null || minNativeAbi == null || fileCount == null || pendingBoots == null
                || !(reqTomeObj instanceof Boolean) || !(bootConfObj instanceof Boolean)
                || !(verifiedObj instanceof Boolean)) {
            return null;
        }
        String baseAppVersion = m.get("base_app_version") instanceof String ? (String) m.get("base_app_version") : "";
        String description = m.get("description") instanceof String ? (String) m.get("description") : "";
        String baseFp = m.get("base_fingerprint") instanceof String ? (String) m.get("base_fingerprint") : "";
        String bootTok = m.get("active_boot_token") instanceof String ? (String) m.get("active_boot_token") : "";
        return new PatchMetadata(
                (String) fileObj,
                (String) shaObj,
                (String) patchIdObj,
                patchVersion,
                minNativeAbi,
                baseAppVersion,
                description,
                baseFp,
                fileCount,
                (Boolean) reqTomeObj,
                (Boolean) bootConfObj,
                (Boolean) verifiedObj,
                pendingBoots,
                bootTok);
    }

    private static void writeStateAtomic(File patchesDir, PatchState state) throws IOException {
        if (!patchesDir.exists() && !patchesDir.mkdirs()) {
            throw new IOException("Could not create patches directory");
        }
        StringBuilder sb = new StringBuilder(512);
        sb.append("{\n");
        sb.append("  \"active\": ");
        if (state.active != null) {
            appendMetaObject(sb, state.active, null);
        } else {
            sb.append("null");
        }
        sb.append(",\n");
        sb.append("  \"pending\": ");
        if (state.pending != null) {
            if ("rollback".equals(state.pending.action)) {
                sb.append("{ \"action\": \"rollback\" }");
            } else if ("install".equals(state.pending.action) && state.pending.installMeta != null) {
                appendMetaObject(sb, state.pending.installMeta, "install");
            } else {
                sb.append("null");
            }
        } else {
            sb.append("null");
        }
        sb.append("\n}\n");

        File stateFile = new File(patchesDir, STATE_FILENAME);
        File tmp = createTempFile(patchesDir, ".state_tmp_");
        try {
            Files.write(tmp.toPath(), sb.toString().getBytes(StandardCharsets.UTF_8));
            atomicMoveReplace(tmp, stateFile);
            tmp = null;
            stateEpoch++;
        } finally {
            deleteQuietly(tmp);
        }
    }

    private static void appendMetaObject(StringBuilder sb, PatchMetadata meta, String actionField) {
        sb.append("{\n");
        if (actionField != null) {
            sb.append("    \"action\": ").append(jsonEscape(actionField)).append(",\n");
        }
        sb.append("    \"file\": ").append(jsonEscape(meta.file)).append(",\n");
        sb.append("    \"archive_sha256\": ").append(jsonEscape(meta.archiveSha256)).append(",\n");
        sb.append("    \"patch_id\": ").append(jsonEscape(meta.patchId)).append(",\n");
        sb.append("    \"patch_version\": ").append(meta.patchVersion).append(",\n");
        sb.append("    \"min_native_abi\": ").append(meta.minNativeAbi).append(",\n");
        sb.append("    \"base_app_version\": ").append(jsonEscape(meta.baseAppVersion)).append(",\n");
        sb.append("    \"description\": ").append(jsonEscape(meta.description)).append(",\n");
        sb.append("    \"base_fingerprint\": ").append(jsonEscape(meta.baseFingerprint)).append(",\n");
        sb.append("    \"file_count\": ").append(meta.fileCount).append(",\n");
        sb.append("    \"requires_tome_confirm\": ").append(meta.requiresTomeConfirm ? "true" : "false").append(",\n");
        sb.append("    \"boot_confirmed\": ").append(meta.bootConfirmed ? "true" : "false").append(",\n");
        sb.append("    \"verified\": ").append(meta.verified ? "true" : "false").append(",\n");
        sb.append("    \"pending_boots\": ").append(meta.pendingBoots).append(",\n");
        sb.append("    \"active_boot_token\": ").append(jsonEscape(meta.activeBootToken)).append("\n");
        sb.append("  }");
    }

    private static String jsonEscape(String s) {
        StringBuilder sb = new StringBuilder((s != null ? s.length() : 0) + 2);
        sb.append('"');
        if (s != null) {
            for (int i = 0; i < s.length(); i++) {
                char c = s.charAt(i);
                switch (c) {
                    case '"': sb.append("\\\""); break;
                    case '\\': sb.append("\\\\"); break;
                    case '\b': sb.append("\\b"); break;
                    case '\f': sb.append("\\f"); break;
                    case '\n': sb.append("\\n"); break;
                    case '\r': sb.append("\\r"); break;
                    case '\t': sb.append("\\t"); break;
                    default:
                        if (c < 0x20) {
                            sb.append(String.format(Locale.ROOT, "\\u%04x", (int) c));
                        } else {
                            sb.append(c);
                        }
                        break;
                }
            }
        }
        sb.append('"');
        return sb.toString();
    }

    private static Integer asPositiveInt(Object obj) {
        if (!(obj instanceof Long)) return null;
        long v = (Long) obj;
        if (v < 1L || v > Integer.MAX_VALUE) return null;
        return (int) v;
    }

    private static Integer asNonNegativeInt(Object obj) {
        if (!(obj instanceof Long)) return null;
        long v = (Long) obj;
        if (v < 0L || v > Integer.MAX_VALUE) return null;
        return (int) v;
    }

    private static Object parseJsonStrict(String text) {
        if (text == null || text.isEmpty()) return null;
        JsonParser p = new JsonParser(text);
        try {
            Object val = p.parseValue(0);
            p.skipWs();
            if (p.pos != p.len) return null;
            return val;
        } catch (RuntimeException e) {
            return null;
        }
    }

    private static boolean isHexDigit(char c) {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
    }

    private static final class JsonParser {
        private static final int MAX_DEPTH = 16;
        final String s;
        final int len;
        int pos;

        JsonParser(String s) {
            this.s = s;
            this.len = s.length();
            this.pos = (this.len > 0 && s.charAt(0) == '\uFEFF') ? 1 : 0;
        }

        void skipWs() {
            while (pos < len) {
                char c = s.charAt(pos);
                if (c == ' ' || c == '\t' || c == '\r' || c == '\n') pos++;
                else break;
            }
        }

        Object parseValue(int depth) {
            if (depth > MAX_DEPTH) throw new IllegalArgumentException("JSON too deep");
            skipWs();
            if (pos >= len) throw new IllegalArgumentException("Unexpected EOF");
            char c = s.charAt(pos);
            if (c == '{') return parseObject(depth + 1);
            if (c == '"') return parseString();
            if (c == 't') return parseLiteral("true", Boolean.TRUE);
            if (c == 'f') return parseLiteral("false", Boolean.FALSE);
            if (c == 'n') return parseLiteral("null", null);
            if (c == '-' || (c >= '0' && c <= '9')) return parseInteger();
            throw new IllegalArgumentException("Unsupported JSON token at " + pos);
        }

        private Map<String, Object> parseObject(int depth) {
            pos++; // '{'
            Map<String, Object> map = new LinkedHashMap<>();
            skipWs();
            if (pos < len && s.charAt(pos) == '}') {
                pos++;
                return map;
            }
            while (true) {
                skipWs();
                if (pos >= len || s.charAt(pos) != '"') {
                    throw new IllegalArgumentException("Expected object key");
                }
                String key = parseString();
                skipWs();
                if (pos >= len || s.charAt(pos) != ':') {
                    throw new IllegalArgumentException("Expected ':'");
                }
                pos++;
                Object val = parseValue(depth);
                if (map.containsKey(key)) {
                    throw new IllegalArgumentException("Duplicate JSON key: " + key);
                }
                map.put(key, val);
                skipWs();
                if (pos >= len) throw new IllegalArgumentException("Unterminated object");
                char sep = s.charAt(pos++);
                if (sep == '}') return map;
                if (sep != ',') throw new IllegalArgumentException("Expected ',' or '}'");
            }
        }

        private String parseString() {
            pos++; // '"'
            StringBuilder sb = new StringBuilder();
            while (pos < len) {
                char c = s.charAt(pos++);
                if (c == '"') return sb.toString();
                if (c < 0x20) throw new IllegalArgumentException("Unescaped control char");
                if (c == '\\') {
                    if (pos >= len) throw new IllegalArgumentException("Unterminated escape");
                    char esc = s.charAt(pos++);
                    switch (esc) {
                        case '"': sb.append('"'); break;
                        case '\\': sb.append('\\'); break;
                        case '/': sb.append('/'); break;
                        case 'b': sb.append('\b'); break;
                        case 'f': sb.append('\f'); break;
                        case 'n': sb.append('\n'); break;
                        case 'r': sb.append('\r'); break;
                        case 't': sb.append('\t'); break;
                        case 'u':
                            if (pos + 4 > len) throw new IllegalArgumentException("Short unicode escape");
                            for (int h = 0; h < 4; h++) {
                                if (!isHexDigit(s.charAt(pos + h))) {
                                    throw new IllegalArgumentException("Invalid unicode hex digit");
                                }
                            }
                            int code = Integer.parseInt(s.substring(pos, pos + 4), 16);
                            sb.append((char) code);
                            pos += 4;
                            break;
                        default:
                            throw new IllegalArgumentException("Invalid escape: \\" + esc);
                    }
                } else {
                    sb.append(c);
                }
            }
            throw new IllegalArgumentException("Unterminated string");
        }

        private Object parseLiteral(String lit, Object val) {
            if (s.startsWith(lit, pos)) {
                pos += lit.length();
                return val;
            }
            throw new IllegalArgumentException("Invalid literal");
        }

        private Long parseInteger() {
            int start = pos;
            if (s.charAt(pos) == '-') pos++;
            if (pos >= len || s.charAt(pos) < '0' || s.charAt(pos) > '9') {
                throw new IllegalArgumentException("Invalid number");
            }
            if (s.charAt(pos) == '0') {
                pos++;
            } else {
                while (pos < len && s.charAt(pos) >= '0' && s.charAt(pos) <= '9') pos++;
            }
            if (pos < len && (s.charAt(pos) == '.' || s.charAt(pos) == 'e' || s.charAt(pos) == 'E')) {
                throw new IllegalArgumentException("Non-integer number not allowed");
            }
            return Long.parseLong(s.substring(start, pos));
        }
    }

    // -------------------------------------------------------------------------
    // Utility Helpers
    // -------------------------------------------------------------------------

    private static final class LimitExceededException extends IOException {
        LimitExceededException(String msg) {
            super(msg);
        }
    }

    private static final class CancelledException extends IOException {
        CancelledException(String msg) {
            super(msg);
        }
    }

    private static long copyBoundedWithPrefix(
            byte[] prefix,
            InputStream in,
            File outFile,
            long maxBytes,
            long expectedTotalBytes,
            AtomicBoolean cancelFlag,
            PakProgressListener progress) throws IOException {
        long total = 0L;
        long lastReported = 0L;
        byte[] buf = new byte[COPY_BUF_SIZE];
        try (OutputStream out = new BufferedOutputStream(new FileOutputStream(outFile))) {
            if (prefix != null && prefix.length > 0) {
                total += prefix.length;
                if (total > maxBytes) {
                    throw new LimitExceededException("Input file exceeds maximum size (" + maxBytes + " bytes)");
                }
                out.write(prefix);
            }
            if (progress != null) {
                progress.onCopyProgress(total, expectedTotalBytes);
            }
            int n;
            while ((n = in.read(buf)) > 0) {
                if (cancelFlag != null && cancelFlag.get()) {
                    throw new CancelledException("Copy cancelled");
                }
                total += n;
                if (total > maxBytes) {
                    throw new LimitExceededException("Input file exceeds maximum size (" + maxBytes + " bytes)");
                }
                out.write(buf, 0, n);
                if (progress != null && (total - lastReported >= 1024L * 1024L)) {
                    lastReported = total;
                    progress.onCopyProgress(total, expectedTotalBytes);
                }
            }
            out.flush();
            if (progress != null) {
                progress.onCopyProgress(total, expectedTotalBytes);
            }
        }
        return total;
    }

    private static long copyBoundedWithDigest(
            InputStream in,
            File outFile,
            long maxBytes,
            MessageDigest digest) throws IOException {
        long total = 0L;
        byte[] buf = new byte[COPY_BUF_SIZE];
        try (OutputStream out = new BufferedOutputStream(new FileOutputStream(outFile))) {
            int n;
            while ((n = in.read(buf)) > 0) {
                total += n;
                if (total > maxBytes) {
                    throw new LimitExceededException("Input file exceeds maximum size (" + maxBytes + " bytes)");
                }
                digest.update(buf, 0, n);
                out.write(buf, 0, n);
            }
            out.flush();
        }
        return total;
    }

    private static MessageDigest newSha256() {
        try {
            return MessageDigest.getInstance("SHA-256");
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException("SHA-256 unavailable", e);
        }
    }

    private static String toHexLower(byte[] digest) {
        char[] hex = new char[digest.length * 2];
        final char[] digits = "0123456789abcdef".toCharArray();
        for (int i = 0; i < digest.length; i++) {
            int v = digest[i] & 0xFF;
            hex[i * 2] = digits[v >>> 4];
            hex[i * 2 + 1] = digits[v & 0x0F];
        }
        return new String(hex);
    }

    private static File createTempFile(File dir, String prefix) {
        return new File(dir, prefix + System.currentTimeMillis() + "_" + TEMP_SEQ.getAndIncrement());
    }

    private static boolean isRegularNonSymlinkFile(File f) {
        if (f == null) return false;
        Path p = f.toPath();
        return Files.isRegularFile(p, LinkOption.NOFOLLOW_LINKS) && !Files.isSymbolicLink(p);
    }

    private static boolean deleteQuietly(File f) {
        return f != null && f.exists() && f.delete();
    }

    private static void atomicMoveReplace(File src, File dst) throws IOException {
        try {
            Files.move(src.toPath(), dst.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } catch (AtomicMoveNotSupportedException e) {
            Files.move(src.toPath(), dst.toPath(), StandardCopyOption.REPLACE_EXISTING);
        }
    }
}
