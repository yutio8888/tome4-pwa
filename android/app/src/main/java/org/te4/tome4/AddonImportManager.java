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
import java.nio.charset.StandardCharsets;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.Enumeration;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Pattern;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipException;
import java.util.zip.ZipFile;
import java.util.zip.ZipInputStream;

/**
 * Pure-Java validator, atomic installer, lister, and safe deleter for user-imported
 * ToME4 addons (.teaa), official DLC / addon collections (.teaac), and .zip bundles.
 *
 * All user-imported archives are stored under {@code <filesDir>/game/addons/},
 * isolated from {@code .t-engine/4.0/} save data so save import/rollback never
 * removes DLCs and save export never includes DLC archives.
 */
public final class AddonImportManager {
    public static final int MAX_ENTRIES = 20_000;
    public static final long MAX_COMPRESSED_BYTES = 512L * 1024L * 1024L;
    public static final long MAX_UNCOMPRESSED_BYTES = 1024L * 1024L * 1024L;
    public static final int MAX_BATCH_ENTRIES = 40_000;
    public static final long MAX_BATCH_COMPRESSED_BYTES = 1024L * 1024L * 1024L;
    public static final long MAX_BATCH_UNCOMPRESSED_BYTES = 2048L * 1024L * 1024L;
    public static final int MAX_INIT_LUA_BYTES = 64 * 1024;
    public static final int MAX_BATCH_INIT_LUA_BYTES = 4 * 1024 * 1024;
    public static final int MAX_SUBADDONS_PER_COLLECTION = 64;

    private static final int COPY_BUF_SIZE = 16 * 1024;
    private static final AtomicLong TEMP_SEQ = new AtomicLong(1L);
    private static final Pattern SAFE_IDENT_PATTERN = Pattern.compile("^[A-Za-z0-9._-]{1,128}$");

    public enum Status {
        OK,
        CONFLICT,
        NOT_ADDON,
        INVALID_ARCHIVE,
        INVALID_ENTRIES,
        LIMIT_EXCEEDED,
        IO_ERROR
    }

    public static final class AddonKey {
        public final String forModule;
        public final String shortName;

        public AddonKey(String forModule, String shortName) {
            this.forModule = forModule;
            this.shortName = shortName;
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (!(o instanceof AddonKey)) return false;
            AddonKey other = (AddonKey) o;
            return Objects.equals(forModule, other.forModule)
                    && Objects.equals(shortName, other.shortName);
        }

        @Override
        public int hashCode() {
            return Objects.hash(forModule, shortName);
        }

        @Override
        public String toString() {
            return forModule + "-" + shortName;
        }
    }

    public static final class AddonMetadata {
        public final boolean isCollection;
        public final List<AddonKey> addons;
        public final String primaryModule;
        public final String primaryShortName;

        public AddonMetadata(boolean isCollection, List<AddonKey> addons) {
            this.isCollection = isCollection;
            this.addons = Collections.unmodifiableList(new ArrayList<>(addons));
            AddonKey first = addons.isEmpty() ? null : addons.get(0);
            this.primaryModule = first != null ? first.forModule : "";
            this.primaryShortName = first != null ? first.shortName : "";
        }
    }

    public static final class ImportEntryResult {
        public final String sourceName;
        public final Status status;
        public final String installedFilename;
        public final List<String> replacedFiles;
        public final String detail;

        public ImportEntryResult(
                String sourceName,
                Status status,
                String installedFilename,
                List<String> replacedFiles,
                String detail) {
            this.sourceName = sourceName != null ? sourceName : "";
            this.status = status;
            this.installedFilename = installedFilename;
            this.replacedFiles = replacedFiles != null
                    ? Collections.unmodifiableList(new ArrayList<>(replacedFiles))
                    : Collections.emptyList();
            this.detail = detail != null ? detail : "";
        }
    }

    public static final class BatchImportResult {
        public final List<ImportEntryResult> items;

        public BatchImportResult(List<ImportEntryResult> items) {
            this.items = Collections.unmodifiableList(new ArrayList<>(items));
        }

        public int getImportedCount() {
            int n = 0;
            for (ImportEntryResult item : items) {
                if (item.status == Status.OK) n++;
            }
            return n;
        }

        public int getReplacedCount() {
            int n = 0;
            for (ImportEntryResult item : items) {
                if (item.status == Status.OK) n += item.replacedFiles.size();
            }
            return n;
        }

        public int getFailedCount() {
            int n = 0;
            for (ImportEntryResult item : items) {
                if (item.status != Status.OK) n++;
            }
            return n;
        }
    }

    public interface InputSource {
        String getDisplayName();
        InputStream openStream() throws IOException;
    }

    static final class ImportBudget {
        final long maxCompressedPerFile;
        final long maxUncompressedPerArchive;
        final int maxEntriesPerArchive;
        final long maxBatchCompressed;
        final long maxBatchUncompressed;
        final int maxBatchEntries;
        final int maxBatchInitLuaBytes;
        final int maxSubaddonsPerCollection;

        long totalCompressed = 0L;
        long totalUncompressed = 0L;
        int totalEntries = 0;
        int totalInitLuaBytes = 0;

        ImportBudget(
                long maxCompressedPerFile,
                long maxUncompressedPerArchive,
                int maxEntriesPerArchive,
                long maxBatchCompressed,
                long maxBatchUncompressed,
                int maxBatchEntries,
                int maxBatchInitLuaBytes,
                int maxSubaddonsPerCollection) {
            this.maxCompressedPerFile = maxCompressedPerFile;
            this.maxUncompressedPerArchive = maxUncompressedPerArchive;
            this.maxEntriesPerArchive = maxEntriesPerArchive;
            this.maxBatchCompressed = maxBatchCompressed;
            this.maxBatchUncompressed = maxBatchUncompressed;
            this.maxBatchEntries = maxBatchEntries;
            this.maxBatchInitLuaBytes = maxBatchInitLuaBytes;
            this.maxSubaddonsPerCollection = maxSubaddonsPerCollection;
        }

        static ImportBudget defaults() {
            return new ImportBudget(
                    MAX_COMPRESSED_BYTES,
                    MAX_UNCOMPRESSED_BYTES,
                    MAX_ENTRIES,
                    MAX_BATCH_COMPRESSED_BYTES,
                    MAX_BATCH_UNCOMPRESSED_BYTES,
                    MAX_BATCH_ENTRIES,
                    MAX_BATCH_INIT_LUA_BYTES,
                    MAX_SUBADDONS_PER_COLLECTION);
        }

        void addCompressed(long n) throws LimitExceededException {
            totalCompressed += n;
            if (totalCompressed > maxBatchCompressed) {
                throw new LimitExceededException("Batch exceeds maximum total compressed size");
            }
        }

        void addUncompressed(long n) throws LimitExceededException {
            totalUncompressed += n;
            if (totalUncompressed > maxBatchUncompressed) {
                throw new LimitExceededException("Batch exceeds maximum total uncompressed size");
            }
        }

        void addEntry() throws LimitExceededException {
            totalEntries++;
            if (totalEntries > maxBatchEntries) {
                throw new LimitExceededException("Batch exceeds maximum total entry count");
            }
        }

        void addInitLuaBytes(int n) throws LimitExceededException {
            totalInitLuaBytes += n;
            if (totalInitLuaBytes > maxBatchInitLuaBytes) {
                throw new LimitExceededException("Batch exceeds maximum init.lua metadata budget");
            }
        }
    }

    private AddonImportManager() {}

    /**
     * Returns {@code <filesDir>/game/addons}, ensuring parent directories exist.
     */
    public static File ensureAddonsDir(File filesDir) throws IOException {
        if (filesDir == null) {
            throw new IOException("filesDir is null");
        }
        File addonsDir = new File(new File(filesDir, "game"), "addons");
        if (!addonsDir.exists() && !addonsDir.mkdirs() && !addonsDir.isDirectory()) {
            throw new IOException("Failed to create addons directory: " + addonsDir);
        }
        if (!addonsDir.isDirectory()) {
            throw new IOException("Addons path is not a directory: " + addonsDir);
        }
        return addonsDir;
    }

    /**
     * Imports a batch of user-selected addon/DLC sources into {@code <filesDir>/game/addons/}.
     */
    public static BatchImportResult importAddons(File filesDir, List<InputSource> sources) {
        return importAddons(filesDir, sources, ImportBudget.defaults());
    }

    /**
     * Imports a batch of sources with configurable per-file and cumulative batch limits.
     */
    public static BatchImportResult importAddons(
            File filesDir,
            List<InputSource> sources,
            long maxCompressedBytes,
            long maxUncompressedBytes,
            int maxEntries) {
        ImportBudget budget = new ImportBudget(
                maxCompressedBytes,
                maxUncompressedBytes,
                maxEntries,
                Math.max(maxCompressedBytes, maxCompressedBytes <= Long.MAX_VALUE / 2 ? maxCompressedBytes * 2 : Long.MAX_VALUE),
                Math.max(maxUncompressedBytes, maxUncompressedBytes <= Long.MAX_VALUE / 2 ? maxUncompressedBytes * 2 : Long.MAX_VALUE),
                Math.max(maxEntries, maxEntries <= Integer.MAX_VALUE / 2 ? maxEntries * 2 : Integer.MAX_VALUE),
                MAX_BATCH_INIT_LUA_BYTES,
                MAX_SUBADDONS_PER_COLLECTION);
        return importAddons(filesDir, sources, budget);
    }

    /**
     * Imports a batch of sources with explicit per-file and batch limits (for unit tests).
     */
    public static BatchImportResult importAddonsWithBatchLimits(
            File filesDir,
            List<InputSource> sources,
            long maxCompressedPerFile,
            long maxUncompressedPerArchive,
            int maxEntriesPerArchive,
            long maxBatchCompressed,
            long maxBatchUncompressed,
            int maxBatchEntries) {
        ImportBudget budget = new ImportBudget(
                maxCompressedPerFile,
                maxUncompressedPerArchive,
                maxEntriesPerArchive,
                maxBatchCompressed,
                maxBatchUncompressed,
                maxBatchEntries,
                MAX_BATCH_INIT_LUA_BYTES,
                MAX_SUBADDONS_PER_COLLECTION);
        return importAddons(filesDir, sources, budget);
    }

    private static BatchImportResult importAddons(
            File filesDir,
            List<InputSource> sources,
            ImportBudget budget) {
        List<ImportEntryResult> results = new ArrayList<>();
        if (sources == null || sources.isEmpty()) {
            return new BatchImportResult(results);
        }
        File addonsDir;
        try {
            addonsDir = ensureAddonsDir(filesDir);
        } catch (IOException e) {
            for (InputSource src : sources) {
                String name = src != null ? safeDisplayName(src.getDisplayName()) : "unknown";
                results.add(new ImportEntryResult(name, Status.IO_ERROR, null, null, e.getMessage()));
            }
            return new BatchImportResult(results);
        }

        for (InputSource src : sources) {
            if (src == null) {
                results.add(new ImportEntryResult("unknown", Status.IO_ERROR, null, null, "null source"));
                continue;
            }
            String displayName = safeDisplayName(src.getDisplayName());
            try (InputStream is = src.openStream()) {
                if (is == null) {
                    results.add(new ImportEntryResult(displayName, Status.IO_ERROR, null, null, "Unable to open input stream"));
                    continue;
                }
                importSingleStream(addonsDir, displayName, is, true, budget, results);
            } catch (IOException e) {
                results.add(new ImportEntryResult(displayName, Status.IO_ERROR, null, null, e.getMessage()));
            }
        }
        return new BatchImportResult(results);
    }

    public static BatchImportResult importAddonStream(
            File filesDir,
            final String displayName,
            final InputStream stream) {
        return importAddonStream(filesDir, displayName, stream, MAX_COMPRESSED_BYTES, MAX_UNCOMPRESSED_BYTES, MAX_ENTRIES);
    }

    public static BatchImportResult importAddonStream(
            File filesDir,
            final String displayName,
            final InputStream stream,
            long maxCompressedBytes,
            long maxUncompressedBytes,
            int maxEntries) {
        List<ImportEntryResult> results = new ArrayList<>();
        File addonsDir;
        try {
            addonsDir = ensureAddonsDir(filesDir);
        } catch (IOException e) {
            results.add(new ImportEntryResult(safeDisplayName(displayName), Status.IO_ERROR, null, null, e.getMessage()));
            return new BatchImportResult(results);
        }
        if (stream == null) {
            results.add(new ImportEntryResult(safeDisplayName(displayName), Status.IO_ERROR, null, null, "null stream"));
            return new BatchImportResult(results);
        }
        ImportBudget budget = new ImportBudget(
                maxCompressedBytes,
                maxUncompressedBytes,
                maxEntries,
                Math.max(maxCompressedBytes, maxCompressedBytes <= Long.MAX_VALUE / 2 ? maxCompressedBytes * 2 : Long.MAX_VALUE),
                Math.max(maxUncompressedBytes, maxUncompressedBytes <= Long.MAX_VALUE / 2 ? maxUncompressedBytes * 2 : Long.MAX_VALUE),
                Math.max(maxEntries, maxEntries <= Integer.MAX_VALUE / 2 ? maxEntries * 2 : Integer.MAX_VALUE),
                MAX_BATCH_INIT_LUA_BYTES,
                MAX_SUBADDONS_PER_COLLECTION);
        importSingleStream(addonsDir, safeDisplayName(displayName), stream, true, budget, results);
        return new BatchImportResult(results);
    }

    /**
     * Lists sorted basenames of user-imported .teaa / .teaac regular files in {@code <filesDir>/game/addons/}.
     */
    public static List<String> listUserImportedAddons(File filesDir) {
        if (filesDir == null) {
            return Collections.emptyList();
        }
        File addonsDir = new File(new File(filesDir, "game"), "addons");
        if (!addonsDir.isDirectory()) {
            return Collections.emptyList();
        }
        File[] files = addonsDir.listFiles();
        if (files == null || files.length == 0) {
            return Collections.emptyList();
        }
        List<String> out = new ArrayList<>();
        for (File f : files) {
            Path p = f.toPath();
            if (Files.isSymbolicLink(p) || !Files.isRegularFile(p, LinkOption.NOFOLLOW_LINKS)) {
                continue;
            }
            String name = f.getName();
            if (name.startsWith(".")) continue;
            String lower = name.toLowerCase(Locale.ROOT);
            if (lower.endsWith(".teaa") || lower.endsWith(".teaac")) {
                out.add(name);
            }
        }
        Collections.sort(out);
        return out;
    }

    /**
     * Safely deletes a single user-imported .teaa or .teaac regular file directly inside
     * {@code <filesDir>/game/addons/}. Strictly rejects symbolic links and path traversal.
     */
    public static boolean deleteUserImportedAddon(File filesDir, String filename) {
        if (filesDir == null || filename == null || filename.isEmpty()) {
            return false;
        }
        if (filename.startsWith(".")
                || filename.indexOf('/') >= 0
                || filename.indexOf('\\') >= 0
                || filename.indexOf('\0') >= 0
                || filename.contains("..")) {
            return false;
        }
        String lower = filename.toLowerCase(Locale.ROOT);
        if (!lower.endsWith(".teaa") && !lower.endsWith(".teaac")) {
            return false;
        }
        File addonsDir = new File(new File(filesDir, "game"), "addons");
        if (!addonsDir.isDirectory()) {
            return false;
        }
        try {
            Path dirReal = addonsDir.toPath().toRealPath();
            Path targetPath = dirReal.resolve(filename);
            if (!dirReal.equals(targetPath.getParent())) {
                return false;
            }
            if (Files.isSymbolicLink(targetPath)) {
                return false;
            }
            if (!Files.isRegularFile(targetPath, LinkOption.NOFOLLOW_LINKS)) {
                return false;
            }
            if (!targetPath.toRealPath().equals(targetPath)) {
                return false;
            }
            return Files.deleteIfExists(targetPath);
        } catch (IOException e) {
            return false;
        }
    }

    private static void importSingleStream(
            File addonsDir,
            String displayName,
            InputStream stream,
            boolean allowZipBundle,
            ImportBudget budget,
            List<ImportEntryResult> results) {
        String lower = displayName.toLowerCase(Locale.ROOT);
        boolean isTeaaExt = lower.endsWith(".teaa");
        boolean isTeaacExt = lower.endsWith(".teaac");
        boolean isZipExt = lower.endsWith(".zip");
        if (!isTeaaExt && !isTeaacExt && !(allowZipBundle && isZipExt)) {
            results.add(new ImportEntryResult(
                    displayName, Status.NOT_ADDON, null, null,
                    "Unsupported extension (expected .teaa, .teaac, or .zip)"));
            return;
        }

        File tempFile = createTempFile(addonsDir);
        try {
            try {
                copyBounded(stream, tempFile, budget);
            } catch (LimitExceededException e) {
                results.add(new ImportEntryResult(displayName, Status.LIMIT_EXCEEDED, null, null, e.getMessage()));
                return;
            } catch (IOException e) {
                results.add(new ImportEntryResult(displayName, Status.IO_ERROR, null, null, e.getMessage()));
                return;
            }

            if (isTeaaExt) {
                validateAndInstallArchive(addonsDir, tempFile, displayName, ArchiveKind.TEAA, budget, results);
            } else if (isTeaacExt) {
                validateAndInstallArchive(addonsDir, tempFile, displayName, ArchiveKind.TEAAC, budget, results);
            } else {
                inspectAndInstallZip(addonsDir, tempFile, displayName, budget, results);
            }
        } finally {
            if (tempFile.exists()) {
                //noinspection ResultOfMethodCallIgnored
                tempFile.delete();
            }
        }
    }

    private enum ArchiveKind {
        TEAA,
        TEAAC
    }

    private static final class ScanResult {
        Status status = Status.OK;
        String detail = "";
        String rootInitLua = null;
        final Map<String, String> subaddonInitLuas = new LinkedHashMap<>();
        final List<String> embeddedAddonEntries = new ArrayList<>();
    }

    private static void inspectAndInstallZip(
            File addonsDir,
            File zipTempFile,
            String displayName,
            ImportBudget budget,
            List<ImportEntryResult> results) {
        ScanResult scan = scanZipArchive(zipTempFile, budget, true);
        if (scan.status != Status.OK) {
            results.add(new ImportEntryResult(displayName, scan.status, null, null, scan.detail));
            return;
        }

        if (scan.rootInitLua != null) {
            AddonKey key = parseInitLuaMetadata(scan.rootInitLua);
            if (key == null) {
                results.add(new ImportEntryResult(
                        displayName, Status.NOT_ADDON, null, null,
                        "init.lua is missing valid short_name, for_module, or version"));
                return;
            }
            AddonMetadata meta = new AddonMetadata(false, Collections.singletonList(key));
            String targetName = normalizeTeaaFilename(displayName, key, true);
            installValidatedTempFile(addonsDir, zipTempFile, displayName, targetName, meta, results);
            return;
        }

        if (!scan.subaddonInitLuas.isEmpty()) {
            AddonMetadata meta = parseSubaddonMetadata(scan.subaddonInitLuas);
            if (meta == null) {
                results.add(new ImportEntryResult(
                        displayName, Status.NOT_ADDON, null, null,
                        "Sub-addon init.lua is missing valid short_name, for_module, or version"));
                return;
            }
            String targetName = normalizeTeaacFilename(displayName, meta);
            installValidatedTempFile(addonsDir, zipTempFile, displayName, targetName, meta, results);
            return;
        }

        if (!scan.embeddedAddonEntries.isEmpty()) {
            try (ZipFile zf = new ZipFile(zipTempFile)) {
                for (String entryName : scan.embeddedAddonEntries) {
                    ZipEntry entry = zf.getEntry(entryName);
                    if (entry == null || entry.isDirectory()) {
                        continue;
                    }
                    String baseName = basenameOf(entryName);
                    try (InputStream eis = zf.getInputStream(entry)) {
                        importSingleStream(addonsDir, baseName, eis, false, budget, results);
                    } catch (IOException e) {
                        results.add(new ImportEntryResult(baseName, Status.IO_ERROR, null, null, e.getMessage()));
                    }
                }
            } catch (IOException e) {
                results.add(new ImportEntryResult(displayName, Status.INVALID_ARCHIVE, null, null, e.getMessage()));
            }
            return;
        }

        results.add(new ImportEntryResult(
                displayName, Status.NOT_ADDON, null, null,
                "ZIP archive does not contain a ToME4 addon or DLC"));
    }

    private static void validateAndInstallArchive(
            File addonsDir,
            File tempFile,
            String displayName,
            ArchiveKind kind,
            ImportBudget budget,
            List<ImportEntryResult> results) {
        ScanResult scan = scanZipArchive(tempFile, budget, false);
        if (scan.status != Status.OK) {
            results.add(new ImportEntryResult(displayName, scan.status, null, null, scan.detail));
            return;
        }

        if (kind == ArchiveKind.TEAA) {
            if (scan.rootInitLua == null) {
                results.add(new ImportEntryResult(
                        displayName, Status.NOT_ADDON, null, null,
                        "Missing root init.lua in .teaa archive"));
                return;
            }
            AddonKey key = parseInitLuaMetadata(scan.rootInitLua);
            if (key == null) {
                results.add(new ImportEntryResult(
                        displayName, Status.NOT_ADDON, null, null,
                        "init.lua is missing valid short_name, for_module, or version"));
                return;
            }
            AddonMetadata meta = new AddonMetadata(false, Collections.singletonList(key));
            String targetName = normalizeTeaaFilename(displayName, key, false);
            installValidatedTempFile(addonsDir, tempFile, displayName, targetName, meta, results);
        } else {
            if (scan.subaddonInitLuas.isEmpty()) {
                results.add(new ImportEntryResult(
                        displayName, Status.NOT_ADDON, null, null,
                        "Missing <subaddon>/init.lua in .teaac collection archive"));
                return;
            }
            AddonMetadata meta = parseSubaddonMetadata(scan.subaddonInitLuas);
            if (meta == null) {
                results.add(new ImportEntryResult(
                        displayName, Status.NOT_ADDON, null, null,
                        "Sub-addon init.lua is missing valid short_name, for_module, or version"));
                return;
            }
            String targetName = normalizeTeaacFilename(displayName, meta);
            installValidatedTempFile(addonsDir, tempFile, displayName, targetName, meta, results);
        }
    }

    private static void installValidatedTempFile(
            File addonsDir,
            File tempFile,
            String sourceName,
            String targetFilename,
            AddonMetadata newMeta,
            List<ImportEntryResult> results) {
        File destFile = new File(addonsDir, targetFilename);
        Set<AddonKey> newKeys = new HashSet<>(newMeta.addons);

        // Pre-overwrite safety check: never silently clobber an existing file whose addon set
        // is not a subset of the incoming archive or cannot be parsed cleanly.
        if (destFile.exists()) {
            Path destPath = destFile.toPath();
            if (Files.isSymbolicLink(destPath) || !Files.isRegularFile(destPath, LinkOption.NOFOLLOW_LINKS)) {
                results.add(new ImportEntryResult(
                        sourceName, Status.CONFLICT, null, null,
                        "Existing target " + targetFilename + " is not a regular file"));
                return;
            }
            boolean destIsCollection = targetFilename.toLowerCase(Locale.ROOT).endsWith(".teaac");
            AddonMetadata existingMeta = readInstalledMetadataStrict(destFile, destIsCollection);
            if (existingMeta == null || existingMeta.addons.isEmpty() || !newKeys.containsAll(existingMeta.addons)) {
                results.add(new ImportEntryResult(
                        sourceName, Status.CONFLICT, null, null,
                        "Target " + targetFilename + " already exists with unrelated or extra addons"));
                return;
            }
        }

        try {
            atomicMoveReplace(tempFile, destFile);
        } catch (IOException e) {
            results.add(new ImportEntryResult(sourceName, Status.IO_ERROR, null, null, e.getMessage()));
            return;
        }

        List<String> replaced = new ArrayList<>();
        StringBuilder note = new StringBuilder();
        resolveDuplicateShortNameConflicts(addonsDir, targetFilename, newMeta, replaced, note);
        results.add(new ImportEntryResult(sourceName, Status.OK, targetFilename, replaced, note.toString()));
    }

    private static void resolveDuplicateShortNameConflicts(
            File addonsDir,
            String installedFilename,
            AddonMetadata newMeta,
            List<String> replacedOut,
            StringBuilder noteOut) {
        if (newMeta == null || newMeta.addons.isEmpty()) {
            return;
        }
        Set<AddonKey> newKeys = new HashSet<>(newMeta.addons);
        File[] existing = addonsDir.listFiles();
        if (existing == null) {
            return;
        }
        for (File candidate : existing) {
            Path candPath = candidate.toPath();
            if (Files.isSymbolicLink(candPath) || !Files.isRegularFile(candPath, LinkOption.NOFOLLOW_LINKS)) {
                continue;
            }
            String name = candidate.getName();
            if (name.startsWith(".") || name.equals(installedFilename)) continue;
            String lower = name.toLowerCase(Locale.ROOT);
            if (!lower.endsWith(".teaa") && !lower.endsWith(".teaac")) continue;

            AddonMetadata oldMeta = readInstalledMetadataStrict(candidate, lower.endsWith(".teaac"));
            if (oldMeta == null || oldMeta.addons.isEmpty()) continue;

            if (!oldMeta.isCollection && oldMeta.addons.size() == 1) {
                if (newKeys.contains(oldMeta.addons.get(0))) {
                    if (candidate.delete()) {
                        replacedOut.add(name);
                    } else {
                        appendNote(noteOut, "Failed to remove older duplicate " + name);
                    }
                }
            } else {
                Set<AddonKey> oldKeys = new HashSet<>(oldMeta.addons);
                if (newKeys.containsAll(oldKeys)) {
                    if (candidate.delete()) {
                        replacedOut.add(name);
                    } else {
                        appendNote(noteOut, "Failed to remove older collection " + name);
                    }
                } else {
                    boolean anyOverlap = false;
                    for (AddonKey k : oldKeys) {
                        if (newKeys.contains(k)) {
                            anyOverlap = true;
                            break;
                        }
                    }
                    if (anyOverlap) {
                        appendNote(noteOut, "Partial overlap with existing collection " + name);
                    }
                }
            }
        }
        Collections.sort(replacedOut);
    }

    private static void appendNote(StringBuilder sb, String msg) {
        if (sb.length() > 0) sb.append("; ");
        sb.append(msg);
    }

    private static final class LocalEntryInfo {
        final boolean isDirectory;
        final int method;
        final long size;
        final long crc32;

        LocalEntryInfo(boolean isDirectory, int method, long size, long crc32) {
            this.isDirectory = isDirectory;
            this.method = method;
            this.size = size;
            this.crc32 = crc32;
        }
    }

    private static AddonMetadata readInstalledMetadataStrict(File file, boolean isCollection) {
        try (ZipFile zf = new ZipFile(file)) {
            if (!isCollection) {
                ZipEntry init = zf.getEntry("init.lua");
                if (init == null || init.isDirectory()) return null;
                String text = readEntryTextStrict(zf.getInputStream(init), MAX_INIT_LUA_BYTES);
                if (text == null) return null;
                AddonKey key = parseInitLuaMetadata(text);
                return key != null ? new AddonMetadata(false, Collections.singletonList(key)) : null;
            } else {
                Map<String, String> subs = new LinkedHashMap<>();
                Enumeration<? extends ZipEntry> entries = zf.entries();
                while (entries.hasMoreElements()) {
                    ZipEntry e = entries.nextElement();
                    if (e.isDirectory()) continue;
                    String en = e.getName();
                    if (isSubaddonInitLuaPath(en)) {
                        if (subs.size() >= MAX_SUBADDONS_PER_COLLECTION) return null;
                        String subDir = en.substring(0, en.indexOf('/'));
                        String text = readEntryTextStrict(zf.getInputStream(e), MAX_INIT_LUA_BYTES);
                        if (text == null) return null;
                        subs.put(subDir, text);
                    }
                }
                return subs.isEmpty() ? null : parseSubaddonMetadata(subs);
            }
        } catch (IOException | RuntimeException e) {
            return null;
        }
    }

    private static ScanResult scanZipArchive(
            File archiveFile,
            ImportBudget budget,
            boolean collectEmbeddedAddons) {
        ScanResult result = new ScanResult();
        if (!hasZipLocalHeaderSignature(archiveFile)) {
            result.status = Status.INVALID_ARCHIVE;
            result.detail = "File is not a valid ZIP archive";
            return result;
        }

        int entryCount = 0;
        long totalUncompressed = 0L;
        Set<String> normalizedNames = new HashSet<>();
        Map<String, LocalEntryInfo> localEntries = new LinkedHashMap<>();
        byte[] buf = new byte[COPY_BUF_SIZE];

        try (ZipInputStream zis = new ZipInputStream(new BufferedInputStream(new FileInputStream(archiveFile)))) {
            ZipEntry entry;
            while ((entry = zis.getNextEntry()) != null) {
                entryCount++;
                if (entryCount > budget.maxEntriesPerArchive) {
                    result.status = Status.LIMIT_EXCEEDED;
                    result.detail = "Archive exceeds maximum entry count (" + budget.maxEntriesPerArchive + ")";
                    return result;
                }
                budget.addEntry();

                String name = entry.getName();
                if (!isSafeZipEntryName(name)) {
                    result.status = Status.INVALID_ENTRIES;
                    result.detail = "Unsafe ZIP entry path: " + name;
                    return result;
                }
                String normalized = name.endsWith("/") ? name.substring(0, name.length() - 1) : name;
                if (!normalizedNames.add(normalized)) {
                    result.status = Status.INVALID_ENTRIES;
                    result.detail = "Duplicate ZIP entry path: " + normalized;
                    return result;
                }

                boolean isRootInit = !entry.isDirectory() && "init.lua".equals(name);
                boolean isSubInit = !entry.isDirectory() && isSubaddonInitLuaPath(name);
                if (isSubInit && result.subaddonInitLuas.size() >= budget.maxSubaddonsPerCollection) {
                    result.status = Status.LIMIT_EXCEEDED;
                    result.detail = "Collection exceeds maximum sub-addon count (" + budget.maxSubaddonsPerCollection + ")";
                    return result;
                }
                ByteArrayOutputStream initCapture = (isRootInit || isSubInit) ? new ByteArrayOutputStream() : null;
                CRC32 crc = new CRC32();
                long entryBytes = 0L;

                int n;
                while ((n = zis.read(buf)) > 0) {
                    entryBytes += n;
                    totalUncompressed += n;
                    if (totalUncompressed > budget.maxUncompressedPerArchive) {
                        result.status = Status.LIMIT_EXCEEDED;
                        result.detail = "Archive exceeds maximum uncompressed size (" + budget.maxUncompressedPerArchive + " bytes)";
                        return result;
                    }
                    budget.addUncompressed(n);
                    crc.update(buf, 0, n);
                    if (initCapture != null) {
                        if (initCapture.size() + n > MAX_INIT_LUA_BYTES) {
                            throw new LimitExceededException(
                                    "init.lua exceeds maximum size (" + MAX_INIT_LUA_BYTES + " bytes)");
                        }
                        budget.addInitLuaBytes(n);
                        initCapture.write(buf, 0, n);
                    }
                }
                zis.closeEntry();

                localEntries.put(name, new LocalEntryInfo(
                        entry.isDirectory(), entry.getMethod(), entryBytes, crc.getValue()));

                if (isRootInit && initCapture != null) {
                    result.rootInitLua = new String(initCapture.toByteArray(), StandardCharsets.UTF_8);
                } else if (isSubInit && initCapture != null) {
                    String subDir = name.substring(0, name.indexOf('/'));
                    result.subaddonInitLuas.put(subDir, new String(initCapture.toByteArray(), StandardCharsets.UTF_8));
                } else if (collectEmbeddedAddons && !entry.isDirectory() && isEmbeddedAddonEntry(name)) {
                    result.embeddedAddonEntries.add(name);
                }
            }
        } catch (LimitExceededException e) {
            result.status = Status.LIMIT_EXCEEDED;
            result.detail = e.getMessage();
            return result;
        } catch (ZipException e) {
            result.status = Status.INVALID_ARCHIVE;
            result.detail = "Corrupt ZIP archive: " + e.getMessage();
            return result;
        } catch (IOException e) {
            result.status = Status.INVALID_ARCHIVE;
            result.detail = "Unreadable ZIP archive: " + e.getMessage();
            return result;
        }

        if (entryCount == 0) {
            result.status = Status.INVALID_ARCHIVE;
            result.detail = "Empty or invalid ZIP archive";
            return result;
        }

        // Verify central directory integrity and exact dual-view parity (name, dir flag, method, size, CRC32).
        try (ZipFile zf = new ZipFile(archiveFile)) {
            Set<String> seenCentralRaw = new HashSet<>();
            int centralCount = 0;
            Enumeration<? extends ZipEntry> en = zf.entries();
            while (en.hasMoreElements()) {
                ZipEntry ze = en.nextElement();
                centralCount++;
                if (centralCount > budget.maxEntriesPerArchive) {
                    result.status = Status.LIMIT_EXCEEDED;
                    result.detail = "Central directory exceeds maximum entry count";
                    return result;
                }
                String rawName = ze.getName();
                if (!seenCentralRaw.add(rawName)) {
                    result.status = Status.INVALID_ARCHIVE;
                    result.detail = "Duplicate central directory entry: " + rawName;
                    return result;
                }
                LocalEntryInfo li = localEntries.get(rawName);
                if (li == null
                        || li.isDirectory != ze.isDirectory()
                        || li.method != ze.getMethod()
                        || ze.getSize() != li.size
                        || ze.getCrc() != li.crc32) {
                    result.status = Status.INVALID_ARCHIVE;
                    result.detail = "ZIP local header and central directory mismatch for entry: " + rawName;
                    return result;
                }
            }
            if (centralCount != entryCount) {
                result.status = Status.INVALID_ARCHIVE;
                result.detail = "ZIP local header and central directory entry counts differ";
                return result;
            }
        } catch (IOException e) {
            result.status = Status.INVALID_ARCHIVE;
            result.detail = "Truncated or invalid ZIP central directory: " + e.getMessage();
            return result;
        }

        return result;
    }

    private static boolean hasZipLocalHeaderSignature(File file) {
        if (file == null || file.length() < 4) {
            return false;
        }
        try (InputStream is = new FileInputStream(file)) {
            int b0 = is.read();
            int b1 = is.read();
            int b2 = is.read();
            int b3 = is.read();
            return b0 == 'P' && b1 == 'K' && b2 == 0x03 && b3 == 0x04;
        } catch (IOException e) {
            return false;
        }
    }

    static boolean isSafeZipEntryName(String name) {
        if (name == null || name.isEmpty()) {
            return false;
        }
        if (name.indexOf('\0') >= 0 || name.indexOf('\\') >= 0) {
            return false;
        }
        if (name.startsWith("/")) {
            return false;
        }
        if (name.length() >= 2 && name.charAt(1) == ':') {
            return false;
        }
        String trimmed = name.endsWith("/") ? name.substring(0, name.length() - 1) : name;
        if (trimmed.isEmpty()) {
            return false;
        }
        String[] parts = trimmed.split("/", -1);
        for (String part : parts) {
            if (part.isEmpty() || ".".equals(part) || "..".equals(part)) {
                return false;
            }
        }
        return true;
    }

    private static boolean isSubaddonInitLuaPath(String name) {
        int slash = name.indexOf('/');
        if (slash <= 0) return false;
        if (name.indexOf('/', slash + 1) >= 0) return false;
        String subDir = name.substring(0, slash);
        if ("__MACOSX".equals(subDir) || "boot-screen".equalsIgnoreCase(subDir) || !subDir.contains("-")) return false;
        return "init.lua".equals(name.substring(slash + 1));
    }

    private static boolean isEmbeddedAddonEntry(String name) {
        if (name.startsWith("__MACOSX/") || name.contains("/__MACOSX/")) {
            return false;
        }
        String base = basenameOf(name);
        if (base.startsWith("._") || base.startsWith(".")) {
            return false;
        }
        String lower = base.toLowerCase(Locale.ROOT);
        return lower.endsWith(".teaa") || lower.endsWith(".teaac");
    }

    private static String basenameOf(String path) {
        int idx = path.lastIndexOf('/');
        return idx >= 0 ? path.substring(idx + 1) : path;
    }

    private static AddonMetadata parseSubaddonMetadata(Map<String, String> subaddonInitLuas) {
        Set<AddonKey> keys = new LinkedHashSet<>();
        for (String initContent : subaddonInitLuas.values()) {
            AddonKey key = parseInitLuaMetadata(initContent);
            if (key == null) {
                return null;
            }
            keys.add(key);
        }
        if (keys.isEmpty()) {
            return null;
        }
        return new AddonMetadata(true, new ArrayList<>(keys));
    }

    // -------------------------------------------------------------------------
    // Focused Lua lexical parser for addon init.lua metadata (M1 + M2)
    // -------------------------------------------------------------------------

    private enum TokKind {
        IDENT,
        STRING,
        NUMBER,
        PUNCT
    }

    private static final class LuaTok {
        final TokKind kind;
        final String text;
        final boolean hasInvalidEscape;

        LuaTok(TokKind kind, String text) {
            this(kind, text, false);
        }

        LuaTok(TokKind kind, String text, boolean hasInvalidEscape) {
            this.kind = kind;
            this.text = text;
            this.hasInvalidEscape = hasInvalidEscape;
        }
    }

    private static List<LuaTok> tokenizeLua(String src) {
        List<LuaTok> tokens = new ArrayList<>();
        if (src == null || src.isEmpty()) {
            return tokens;
        }
        int len = src.length();
        int i = 0;
        if (src.charAt(0) == '\uFEFF') {
            i = 1;
        }
        while (i < len) {
            char c = src.charAt(i);
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\f') {
                i++;
                continue;
            }
            // Comments: -- or --[=[ ... ]=] (fail-closed on unclosed long comment)
            if (c == '-' && i + 1 < len && src.charAt(i + 1) == '-') {
                i += 2;
                int openEq = matchLongBracketOpen(src, i);
                if (openEq >= 0) {
                    i += openEq + 2;
                    int next = skipLongBracketBody(src, i, openEq, null);
                    if (next < 0) return null; // Unterminated long comment
                    i = next;
                } else {
                    while (i < len && src.charAt(i) != '\n' && src.charAt(i) != '\r') {
                        i++;
                    }
                }
                continue;
            }
            // Long-bracket string literal: [=[ ... ]=]
            if (c == '[') {
                int openEq = matchLongBracketOpen(src, i);
                if (openEq >= 0) {
                    i += openEq + 2;
                    StringBuilder sb = new StringBuilder();
                    int next = skipLongBracketBody(src, i, openEq, sb);
                    if (next < 0) return null; // Unterminated long string
                    i = next;
                    tokens.add(new LuaTok(TokKind.STRING, sb.toString()));
                    continue;
                }
            }
            // Quoted string literal: "..." or '...'
            if (c == '"' || c == '\'') {
                char quote = c;
                i++;
                StringBuilder sb = new StringBuilder();
                boolean closed = false;
                boolean invalidEsc = false;
                while (i < len) {
                    char sc = src.charAt(i++);
                    if (sc == quote) {
                        closed = true;
                        break;
                    }
                    if (sc == '\\') {
                        if (i >= len) return null;
                        char esc = src.charAt(i++);
                        switch (esc) {
                            case 'n': sb.append('\n'); break;
                            case 'r': sb.append('\r'); break;
                            case 't': sb.append('\t'); break;
                            case 'a': sb.append('\u0007'); break;
                            case 'b': sb.append('\b'); break;
                            case 'f': sb.append('\f'); break;
                            case 'v': sb.append('\u000B'); break;
                            case '\\': sb.append('\\'); break;
                            case '"': sb.append('"'); break;
                            case '\'': sb.append('\''); break;
                            case '\n': sb.append('\n'); break;
                            case '\r':
                                if (i < len && src.charAt(i) == '\n') i++;
                                sb.append('\n');
                                break;
                            case 'x': {
                                if (i + 1 < len) {
                                    int hi = Character.digit(src.charAt(i), 16);
                                    int lo = Character.digit(src.charAt(i + 1), 16);
                                    if (hi >= 0 && lo >= 0) {
                                        sb.append((char) ((hi << 4) | lo));
                                        i += 2;
                                    } else {
                                        invalidEsc = true;
                                    }
                                } else {
                                    invalidEsc = true;
                                }
                                break;
                            }
                            default:
                                if (esc >= '0' && esc <= '9') {
                                    int val = esc - '0';
                                    for (int d = 0; d < 2 && i < len; d++) {
                                        char dc = src.charAt(i);
                                        if (dc >= '0' && dc <= '9') {
                                            val = val * 10 + (dc - '0');
                                            i++;
                                        } else {
                                            break;
                                        }
                                    }
                                    if (val <= 255) {
                                        sb.append((char) val);
                                    } else {
                                        invalidEsc = true;
                                    }
                                } else {
                                    invalidEsc = true;
                                    sb.append(esc);
                                }
                                break;
                        }
                    } else if (sc == '\n' || sc == '\r') {
                        return null; // Unterminated short string
                    } else {
                        sb.append(sc);
                    }
                }
                if (!closed) return null;
                tokens.add(new LuaTok(TokKind.STRING, sb.toString(), invalidEsc));
                continue;
            }
            // Identifier
            if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_') {
                int start = i;
                i++;
                while (i < len) {
                    char nc = src.charAt(i);
                    if ((nc >= 'A' && nc <= 'Z') || (nc >= 'a' && nc <= 'z')
                            || (nc >= '0' && nc <= '9') || nc == '_') {
                        i++;
                    } else {
                        break;
                    }
                }
                tokens.add(new LuaTok(TokKind.IDENT, src.substring(start, i)));
                continue;
            }
            // Number literal
            if ((c >= '0' && c <= '9') || (c == '.' && i + 1 < len && src.charAt(i + 1) >= '0' && src.charAt(i + 1) <= '9')) {
                int start = i;
                i++;
                while (i < len) {
                    char nc = src.charAt(i);
                    if ((nc >= '0' && nc <= '9') || nc == '.' || nc == 'e' || nc == 'E'
                            || nc == 'x' || nc == 'X' || (nc >= 'a' && nc <= 'f') || (nc >= 'A' && nc <= 'F')) {
                        i++;
                    } else if ((nc == '+' || nc == '-') && (src.charAt(i - 1) == 'e' || src.charAt(i - 1) == 'E')) {
                        i++;
                    } else {
                        break;
                    }
                }
                tokens.add(new LuaTok(TokKind.NUMBER, src.substring(start, i)));
                continue;
            }
            // Multi-char operators
            if (i + 1 < len) {
                String two = src.substring(i, i + 2);
                if ("..".equals(two) || "==".equals(two) || "~=".equals(two)
                        || "<=".equals(two) || ">=".equals(two)) {
                    tokens.add(new LuaTok(TokKind.PUNCT, two));
                    i += 2;
                    continue;
                }
            }
            tokens.add(new LuaTok(TokKind.PUNCT, String.valueOf(c)));
            i++;
        }
        return tokens;
    }

    private static int matchLongBracketOpen(String src, int pos) {
        int len = src.length();
        if (pos >= len || src.charAt(pos) != '[') return -1;
        int j = pos + 1;
        int eq = 0;
        while (j < len && src.charAt(j) == '=') {
            eq++;
            j++;
        }
        if (j < len && src.charAt(j) == '[') {
            return eq;
        }
        return -1;
    }

    private static int skipLongBracketBody(String src, int start, int eqCount, StringBuilder out) {
        int len = src.length();
        int i = start;
        // Per Lua spec, an immediate newline after opening long bracket is ignored.
        if (i < len && src.charAt(i) == '\r') {
            i++;
            if (i < len && src.charAt(i) == '\n') i++;
        } else if (i < len && src.charAt(i) == '\n') {
            i++;
        }
        StringBuilder closePat = new StringBuilder(eqCount + 2);
        closePat.append(']');
        for (int k = 0; k < eqCount; k++) closePat.append('=');
        closePat.append(']');
        int closeIdx = src.indexOf(closePat.toString(), i);
        if (closeIdx < 0) {
            return -1;
        }
        if (out != null) {
            out.append(src, i, closeIdx);
        }
        return closeIdx + closePat.length();
    }

    private static boolean isExprContinuationToken(LuaTok tok) {
        if (tok == null) return false;
        if (tok.kind == TokKind.IDENT) {
            return "and".equals(tok.text) || "or".equals(tok.text);
        }
        if (tok.kind != TokKind.PUNCT) return false;
        String p = tok.text;
        return "..".equals(p) || "+".equals(p) || "-".equals(p) || "*".equals(p)
                || "/".equals(p) || "%".equals(p) || "^".equals(p)
                || "(".equals(p) || "[".equals(p) || ".".equals(p) || ":".equals(p)
                || "==".equals(p) || "~=".equals(p) || "<".equals(p) || ">".equals(p)
                || "<=".equals(p) || ">=".equals(p);
    }

    private static boolean isCleanStatementTerminator(LuaTok tok) {
        if (tok == null) return true;
        if (tok.kind == TokKind.PUNCT) {
            return ";".equals(tok.text);
        }
        if (tok.kind == TokKind.IDENT) {
            return !"and".equals(tok.text) && !"or".equals(tok.text);
        }
        return false;
    }

    private static boolean isMetadataKey(String ident) {
        return "short_name".equals(ident)
                || "for_module".equals(ident)
                || "version".equals(ident)
                || "weight".equals(ident);
    }

    private enum BlockKind {
        END_BLOCK,
        REPEAT
    }

    /**
     * Parses and validates top-level engine-required fields from a ToME4 addon {@code init.lua}:
     * {@code for_module}, {@code short_name}, {@code version = {maj, min, patch}}, and numeric {@code weight}.
     * Fails closed on unclosed strings/comments, mismatched/unbalanced blocks, local shadowing of
     * metadata keys, multi-variable LHS assignments touching metadata keys, scoped assignments,
     * dynamic/compound RHS expressions, or invalid escape sequences.
     */
    static AddonKey parseInitLuaMetadata(String initLua) {
        if (initLua == null || initLua.isEmpty()) {
            return null;
        }
        List<LuaTok> tokens = tokenizeLua(initLua);
        if (tokens == null || tokens.isEmpty()) {
            return null;
        }

        String shortName = null;
        String forModule = null;
        boolean hasValidVersion = false;
        boolean uncertain = false;

        Deque<BlockKind> blockStack = new ArrayDeque<>();
        int braceDepth = 0;
        int parenDepth = 0;
        int bracketDepth = 0;
        boolean inLocalLhs = false;
        int n = tokens.size();

        for (int i = 0; i < n; i++) {
            LuaTok tok = tokens.get(i);
            if (tok.kind == TokKind.PUNCT) {
                if ("{".equals(tok.text)) {
                    braceDepth++;
                    inLocalLhs = false;
                } else if ("}".equals(tok.text)) {
                    braceDepth--;
                    if (braceDepth < 0) return null;
                    inLocalLhs = false;
                } else if ("(".equals(tok.text)) {
                    parenDepth++;
                    inLocalLhs = false;
                } else if (")".equals(tok.text)) {
                    parenDepth--;
                    if (parenDepth < 0) return null;
                    inLocalLhs = false;
                } else if ("[".equals(tok.text)) {
                    bracketDepth++;
                    inLocalLhs = false;
                } else if ("]".equals(tok.text)) {
                    bracketDepth--;
                    if (bracketDepth < 0) return null;
                    inLocalLhs = false;
                } else if (",".equals(tok.text)) {
                    // Preserve inLocalLhs across comma-separated local variable names
                } else {
                    inLocalLhs = false;
                }
                continue;
            }

            if (tok.kind == TokKind.IDENT) {
                LuaTok prev = i > 0 ? tokens.get(i - 1) : null;
                boolean isMemberAccess = prev != null && prev.kind == TokKind.PUNCT
                        && (".".equals(prev.text) || ":".equals(prev.text));

                if (!isMemberAccess) {
                    // Reject dynamic environment/eval escape hatches at ALL depths (B1/M1)
                    if ("_G".equals(tok.text) || "_ENV".equals(tok.text)
                            || "rawset".equals(tok.text) || "setfenv".equals(tok.text)
                            || "getfenv".equals(tok.text) || "load".equals(tok.text)
                            || "loadstring".equals(tok.text) || "dofile".equals(tok.text)) {
                        return null;
                    }
                    if ("function".equals(tok.text)) {
                        // Reject `function short_name()` / `local function short_name()` at any depth (M1)
                        LuaTok nextTok = (i + 1 < n) ? tokens.get(i + 1) : null;
                        if (nextTok != null && nextTok.kind == TokKind.IDENT && isMetadataKey(nextTok.text)) {
                            return null;
                        }
                        blockStack.push(BlockKind.END_BLOCK);
                        inLocalLhs = false;
                        continue;
                    }
                    if ("if".equals(tok.text) || "do".equals(tok.text)) {
                        blockStack.push(BlockKind.END_BLOCK);
                        inLocalLhs = false;
                        continue;
                    }
                    if ("repeat".equals(tok.text)) {
                        blockStack.push(BlockKind.REPEAT);
                        inLocalLhs = false;
                        continue;
                    }
                    if ("end".equals(tok.text)) {
                        if (blockStack.isEmpty() || blockStack.pop() != BlockKind.END_BLOCK) {
                            return null;
                        }
                        inLocalLhs = false;
                        continue;
                    }
                    if ("until".equals(tok.text)) {
                        if (blockStack.isEmpty() || blockStack.pop() != BlockKind.REPEAT) {
                            return null;
                        }
                        inLocalLhs = false;
                        continue;
                    }
                    if ("local".equals(tok.text)) {
                        inLocalLhs = true;
                        continue;
                    }
                }

                // Reject any local declaration shadowing a metadata key at any depth (B1)
                if (inLocalLhs && !isMemberAccess) {
                    if (isMetadataKey(tok.text)) {
                        return null;
                    }
                    if (i + 1 < n && tokens.get(i + 1).kind == TokKind.PUNCT && "=".equals(tokens.get(i + 1).text)) {
                        inLocalLhs = false;
                    }
                    continue;
                }

                // Check blockStack BEFORE delimiter depth so `(function() short_name = ... end)()`
                // and `{ f = function() short_name = ... end }` always fail closed (B1)
                if (!blockStack.isEmpty() && !isMemberAccess && isMetadataKey(tok.text)) {
                    LuaTok nextTok = (i + 1 < n) ? tokens.get(i + 1) : null;
                    boolean nextAssignOrComma = nextTok != null && nextTok.kind == TokKind.PUNCT
                            && ("=".equals(nextTok.text) || ",".equals(nextTok.text));
                    boolean prevComma = prev != null && prev.kind == TokKind.PUNCT && ",".equals(prev.text);
                    if (nextAssignOrComma || prevComma) {
                        return null;
                    }
                }

                // Pure data table / paren expression outside any executable block: skip inner fields
                if (blockStack.isEmpty() && (braceDepth > 0 || parenDepth > 0 || bracketDepth > 0)) {
                    continue;
                }

                // Detect multi-variable LHS assignments (`a, b = ...`) at top-level
                if (!isMemberAccess
                        && i + 1 < n
                        && tokens.get(i + 1).kind == TokKind.PUNCT
                        && ",".equals(tokens.get(i + 1).text)) {
                    if (isMultiAssignTouchingMetadata(tokens, i)) {
                        return null;
                    }
                }

                boolean isAssignment = !isMemberAccess
                        && i + 1 < n
                        && tokens.get(i + 1).kind == TokKind.PUNCT
                        && "=".equals(tokens.get(i + 1).text);

                if (isAssignment) {
                    if (!isMetadataKey(tok.text)) {
                        continue;
                    }
                    if (!blockStack.isEmpty()) {
                        return null;
                    }
                    // Reject multi-variable assignments like `a, short_name = ...`
                    if (prev != null && prev.kind == TokKind.PUNCT && ",".equals(prev.text)) {
                        return null;
                    }

                    String key = tok.text;
                    int valIdx = i + 2;
                    if ("short_name".equals(key) || "for_module".equals(key)) {
                        LuaTok nextTok = (valIdx + 1 < n) ? tokens.get(valIdx + 1) : null;
                        if (valIdx < n
                                && tokens.get(valIdx).kind == TokKind.STRING
                                && !tokens.get(valIdx).hasInvalidEscape
                                && !isExprContinuationToken(nextTok)
                                && isCleanStatementTerminator(nextTok)) {
                            String val = tokens.get(valIdx).text;
                            if ("short_name".equals(key)) shortName = val;
                            else forModule = val;
                            i = valIdx;
                        } else {
                            uncertain = true;
                        }
                    } else if ("weight".equals(key)) {
                        int endIdx = parseNumberLiteralEnd(tokens, valIdx);
                        if (endIdx >= 0) {
                            LuaTok nextTok = (endIdx + 1 < n) ? tokens.get(endIdx + 1) : null;
                            if (!isExprContinuationToken(nextTok) && isCleanStatementTerminator(nextTok)) {
                                i = endIdx;
                            } else {
                                uncertain = true;
                            }
                        } else {
                            uncertain = true;
                        }
                    } else if ("version".equals(key)) {
                        int closeBraceIdx = parseVersionTableCloseIdx(tokens, valIdx);
                        if (closeBraceIdx >= 0) {
                            LuaTok nextTok = (closeBraceIdx + 1 < n) ? tokens.get(closeBraceIdx + 1) : null;
                            if (!isExprContinuationToken(nextTok) && isCleanStatementTerminator(nextTok)) {
                                hasValidVersion = true;
                                i = closeBraceIdx;
                            } else {
                                uncertain = true;
                            }
                        } else {
                            uncertain = true;
                        }
                    }
                }
            } else {
                inLocalLhs = false;
            }
        }

        if (!blockStack.isEmpty() || braceDepth != 0 || parenDepth != 0 || bracketDepth != 0) {
            return null;
        }
        if (uncertain || !hasValidVersion) {
            return null;
        }
        if (!isSafeIdentifier(shortName) || !isSafeIdentifier(forModule)) {
            return null;
        }
        return new AddonKey(forModule, shortName);
    }

    /**
     * Checks whether a comma-separated LHS starting at {@code startIdx} forms a multi-variable
     * assignment (`lhs1, lhs2, ... = ...`) that includes any metadata key as a bare target.
     */
    private static boolean isMultiAssignTouchingMetadata(List<LuaTok> tokens, int startIdx) {
        int n = tokens.size();
        int cur = startIdx;
        boolean sawMetadata = false;
        int br = 0;
        while (cur < n) {
            LuaTok t = tokens.get(cur);
            if (br == 0 && t.kind == TokKind.PUNCT && "=".equals(t.text)) {
                return sawMetadata;
            }
            if (br == 0 && t.kind == TokKind.IDENT) {
                LuaTok prev = cur > startIdx ? tokens.get(cur - 1) : null;
                boolean member = prev != null && prev.kind == TokKind.PUNCT && ".".equals(prev.text);
                if (!member && isMetadataKey(t.text)) {
                    sawMetadata = true;
                }
                cur++;
                continue;
            }
            if (t.kind == TokKind.PUNCT) {
                String p = t.text;
                if ("[".equals(p)) {
                    br++;
                } else if ("]".equals(p)) {
                    br--;
                    if (br < 0) return false;
                } else if (br == 0 && !(",".equals(p) || ".".equals(p))) {
                    return false;
                }
                cur++;
                continue;
            }
            if (br > 0) {
                cur++;
                continue;
            }
            return false;
        }
        return false;
    }

    private static int parseNumberLiteralEnd(List<LuaTok> tokens, int idx) {
        int n = tokens.size();
        if (idx >= n) return -1;
        int cur = idx;
        if (tokens.get(cur).kind == TokKind.PUNCT && "-".equals(tokens.get(cur).text)) {
            cur++;
        }
        if (cur >= n || tokens.get(cur).kind != TokKind.NUMBER) return -1;
        try {
            double v = Double.parseDouble(tokens.get(cur).text);
            return Double.isFinite(v) ? cur : -1;
        } catch (NumberFormatException e) {
            return -1;
        }
    }

    /**
     * Parses {@code { n1, n2, n3 [, extra_literal...] }} where the first 3 elements are
     * non-negative integers (matching {@code engine/Module.lua}) and any optional trailing
     * elements are simple literals (number, string, or boolean). Returns the token index of
     * the closing {@code }}, or -1 if invalid.
     */
    private static int parseVersionTableCloseIdx(List<LuaTok> tokens, int idx) {
        int n = tokens.size();
        if (idx >= n || tokens.get(idx).kind != TokKind.PUNCT || !"{".equals(tokens.get(idx).text)) {
            return -1;
        }
        int cur = idx + 1;
        for (int elem = 0; elem < 3; elem++) {
            if (cur >= n || tokens.get(cur).kind != TokKind.NUMBER || !isNonNegativeInteger(tokens.get(cur).text)) {
                return -1;
            }
            cur++;
            if (elem < 2) {
                if (cur >= n || tokens.get(cur).kind != TokKind.PUNCT || !",".equals(tokens.get(cur).text)) {
                    return -1;
                }
                cur++;
            }
        }
        if (cur < n && tokens.get(cur).kind == TokKind.PUNCT && "}".equals(tokens.get(cur).text)) {
            return cur;
        }
        if (cur >= n || tokens.get(cur).kind != TokKind.PUNCT || !",".equals(tokens.get(cur).text)) {
            return -1;
        }
        cur++;
        while (cur < n) {
            LuaTok t = tokens.get(cur);
            if (t.kind == TokKind.PUNCT && "}".equals(t.text)) {
                return cur;
            }
            int numEnd = parseNumberLiteralEnd(tokens, cur);
            if (numEnd >= 0) {
                cur = numEnd + 1;
            } else if (t.kind == TokKind.STRING && !t.hasInvalidEscape) {
                cur++;
            } else if (t.kind == TokKind.IDENT && ("true".equals(t.text) || "false".equals(t.text))) {
                cur++;
            } else {
                return -1;
            }
            if (cur >= n) {
                return -1;
            }
            LuaTok sep = tokens.get(cur);
            if (sep.kind == TokKind.PUNCT && "}".equals(sep.text)) {
                return cur;
            }
            if (sep.kind == TokKind.PUNCT && ",".equals(sep.text)) {
                cur++;
                continue;
            }
            return -1;
        }
        return -1;
    }

    private static boolean isNonNegativeInteger(String s) {
        if (s == null || s.isEmpty()) return false;
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c < '0' || c > '9') return false;
        }
        try {
            return Long.parseLong(s) >= 0L;
        } catch (NumberFormatException e) {
            return false;
        }
    }

    private static boolean isSafeIdentifier(String s) {
        return s != null && SAFE_IDENT_PATTERN.matcher(s).matches() && !s.contains("..") && !s.startsWith(".");
    }

    private static String normalizeTeaaFilename(String displayName, AddonKey key, boolean forceFromKey) {
        String prefix = key.forModule + "-";
        if (!forceFromKey) {
            String stem = stripExtension(displayName);
            String safeStem = sanitizeStem(stem);
            if (!safeStem.isEmpty() && safeStem.startsWith(prefix)) {
                return safeStem + ".teaa";
            }
        }
        String safeShort = sanitizeStem(key.shortName);
        if (safeShort.isEmpty()) {
            safeShort = "addon";
        }
        return prefix + safeShort + ".teaa";
    }

    private static String normalizeTeaacFilename(String displayName, AddonMetadata meta) {
        String stem = stripExtension(displayName);
        String safeStem = sanitizeStem(stem);
        if (!safeStem.isEmpty()) {
            return safeStem + ".teaac";
        }
        String safeMod = sanitizeStem(meta.primaryModule);
        String safeShort = sanitizeStem(meta.primaryShortName);
        if (safeMod.isEmpty()) safeMod = "tome";
        if (safeShort.isEmpty()) safeShort = "dlc";
        return safeMod + "-" + safeShort + ".teaac";
    }

    private static String stripExtension(String name) {
        String base = basenameOf(name.replace('\\', '/'));
        int dot = base.lastIndexOf('.');
        return dot > 0 ? base.substring(0, dot) : base;
    }

    private static String sanitizeStem(String stem) {
        if (stem == null || stem.isEmpty()) {
            return "";
        }
        StringBuilder sb = new StringBuilder(stem.length());
        for (int i = 0; i < stem.length(); i++) {
            char c = stem.charAt(i);
            if ((c >= 'A' && c <= 'Z')
                    || (c >= 'a' && c <= 'z')
                    || (c >= '0' && c <= '9')
                    || c == '.' || c == '_' || c == '-') {
                sb.append(c);
            } else if (c == ' ') {
                sb.append('_');
            }
        }
        String out = sb.toString();
        while (out.startsWith(".")) {
            out = out.substring(1);
        }
        while (out.contains("..")) {
            out = out.replace("..", "_");
        }
        if (out.length() > 120) {
            out = out.substring(0, 120);
        }
        return out;
    }

    private static String safeDisplayName(String name) {
        if (name == null || name.trim().isEmpty()) {
            return "unknown";
        }
        return basenameOf(name.replace('\\', '/').trim());
    }

    private static File createTempFile(File addonsDir) {
        long seq = TEMP_SEQ.getAndIncrement();
        return new File(addonsDir, ".import_tmp_" + System.currentTimeMillis() + "_" + seq);
    }

    private static final class LimitExceededException extends IOException {
        LimitExceededException(String msg) {
            super(msg);
        }
    }

    private static void copyBounded(InputStream in, File outFile, ImportBudget budget) throws IOException {
        long fileBytes = 0L;
        byte[] buf = new byte[COPY_BUF_SIZE];
        try (OutputStream out = new BufferedOutputStream(new FileOutputStream(outFile))) {
            int n;
            while ((n = in.read(buf)) > 0) {
                fileBytes += n;
                if (fileBytes > budget.maxCompressedPerFile) {
                    throw new LimitExceededException(
                            "Input file exceeds maximum size (" + budget.maxCompressedPerFile + " bytes)");
                }
                budget.addCompressed(n);
                out.write(buf, 0, n);
            }
            out.flush();
        }
    }

    private static String readEntryTextStrict(InputStream in, int maxBytes) throws IOException {
        try (InputStream stream = in) {
            ByteArrayOutputStream baos = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int total = 0;
            int n;
            while ((n = stream.read(buf)) > 0) {
                total += n;
                if (total > maxBytes) {
                    return null;
                }
                baos.write(buf, 0, n);
            }
            return new String(baos.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static void atomicMoveReplace(File src, File dst) throws IOException {
        try {
            Files.move(src.toPath(), dst.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } catch (AtomicMoveNotSupportedException e) {
            Files.move(src.toPath(), dst.toPath(), StandardCopyOption.REPLACE_EXISTING);
        }
    }
}
