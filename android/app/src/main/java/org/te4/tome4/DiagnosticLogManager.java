package org.te4.tome4;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.ApplicationExitInfo;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.widget.Toast;

import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PrintWriter;
import java.io.RandomAccessFile;
import java.io.StringReader;
import java.io.StringWriter;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.FileVisitResult;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.SimpleFileVisitor;
import java.nio.file.attribute.BasicFileAttributes;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.Enumeration;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Properties;
import java.util.Set;
import java.util.TreeSet;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.zip.CRC32;
import java.util.zip.ZipEntry;
import java.util.zip.ZipException;
import java.util.zip.ZipFile;
import java.util.zip.ZipOutputStream;

/**
 * Collects ToME4 Android diagnostic & crash reports (device info, Android 11+
 * ApplicationExitInfo + native tombstone/ANR trace, Java uncaught exception,
 * latest Lua error log, and rolling native engine logs) and shares them via
 * the system chooser without external dependencies.
 */
public final class DiagnosticLogManager {
    private static final String PREFS_NAME = "te4_diag_prefs";
    private static final String KEY_LAST_SEEN_EXIT_TS = "last_seen_exit_ts";
    private static final String KEY_LAST_SEEN_JAVA_TS = "last_seen_java_crash_ts";
    private static final String JAVA_CRASH_FILENAME = "crash-java.txt";
    private static final String LOG_SUBDIR = "logs";
    private static final String EXPORTS_SUBDIR = "exports";
    static final String BUCKET_EXTERNAL = "ext";
    static final String BUCKET_INTERNAL = "int";
    static final String BUCKET_SAVE_EXTERNAL = "save-ext";
    static final String BUCKET_SAVE_INTERNAL = "save-int";
    private static final int MAX_RETAINED_LOGS = 10;
    private static final int MAX_RAW_TRACE_BYTES = 512 * 1024;
    static final int EXIT_REASON_CRASH_NATIVE = 5;
    static final int EXIT_REASON_ANR = 6;
    private static final int MAX_RETAINED_SAVE_ARCHIVES = 5;
    private static final int MAX_ARCHIVE_FILES = 5000;
    private static final long MAX_ARCHIVE_UNCOMPRESSED_BYTES = 256L * 1024L * 1024L;
    private static final int MAX_IMPORT_FILES = 5000;
    private static final long MAX_IMPORT_BYTES = 256L * 1024L * 1024L;
    private static final long MAX_IMPORT_COMPRESSED_BYTES = MAX_IMPORT_BYTES + 16L * 1024L * 1024L;
    private static final int MAX_IMPORT_PATH_LENGTH = 512;
    private static final String BACKUPS_SUBDIR = "backups";
    private static final String BACKUP_ZIP_NAME = "before-import.zip";
    private static final String BACKUP_EMPTY_NAME = "before-import.empty";
    private static final String IMPORT_UNCONFIRMED_MARKER = ".import-unconfirmed";
    private static final String IMPORT_ARCHIVE_TMP = ".import-archive.tmp";
    private static final String IMPORT_PREVIEW_DIR = ".import-preview.tmp";
    private static final String INVALID_IMPORT_DIR = ".import-invalid.tmp";
    private static final String IMPORT_RETIRED_DIR = ".import-retired.tmp";
    private static final String IMPORT_STAGING_DIR = ".import-staging.tmp";
    private static final String PENDING_IMPORT_DIR = ".pending-import";
    private static final String PENDING_IMPORT_OLD_DIR = ".pending-import.old.tmp";
    private static final String ROLLBACK_PREV_DIR = ".rollback-prev.tmp";
    private static final String FAILED_INCOMING_DIR = ".import-failed-incoming.tmp";
    private static final String IMPORT_TX_FILE = ".import-tx.properties";
    private static final String READY_MARKER_NAME = ".ready";
    private static final String SAFE_MODE_NOJIT_FLAG = "safe_mode_nojit.flag";
    private static final int MAX_ENGINE_STAGE_LINES = 24;
    private static volatile boolean EFFECTIVE_NOJIT_APPLIED = false;
    private static final String IGNORED_ENTRY_SENTINEL = "\0IGNORED";
    private static final String[] SAVE_ARCHIVE_WHITELIST = new String[] {
            "tome/save",
            "profiles",
            "settings",
    };

    private static final int MAX_TRACE_BYTES = 64 * 1024;
    private static final int MAX_JAVA_CRASH_BYTES = 24 * 1024;
    private static final int MAX_LUA_ERROR_BYTES = 24 * 1024;
    private static final int MAX_ENGINE_LOG_BYTES = 32 * 1024;

    private enum StartupImportState {
        NOT_RUN,
        APPLYING,
        READY,
        BLOCKED
    }

    private static final AtomicBoolean crashHandlerInstalled = new AtomicBoolean(false);
    private static final long PROCESS_START = System.currentTimeMillis();
    private static volatile boolean rotated;
    private static volatile RecentCrash.PreviousRun previousRun;
    private static final AtomicBoolean STARTUP_LOG_ROTATED = new AtomicBoolean(false);
    private static final Object STARTUP_IMPORT_LOCK = DiagnosticLogManager.class;
    private static volatile StartupImportState startupImportState = StartupImportState.NOT_RUN;
    private static ImportApplyResult lastStartupImportResult = null;
    private static final AtomicBoolean WRITING_JAVA_CRASH = new AtomicBoolean(false);

    private DiagnosticLogManager() {
    }

    /** The SDL thread reserves fatal UI before posting to the main looper. No UI work under this lock. */
    static final class DiagnosticRequests<W> {
        private final java.util.concurrent.CountDownLatch exit = new java.util.concurrent.CountDownLatch(1);
        private boolean terminal;
        private W fatal;
        private Object active;

        synchronized boolean normal() { return !terminal; }

        synchronized boolean reserveFatal() {
            if (terminal) return false;
            terminal = true;
            active = null;
            return true;
        }

        synchronized boolean bind(W window) {
            if (!terminal || fatal != null || exit.getCount() == 0) return false;
            fatal = window;
            return true;
        }

        synchronized W window() { return fatal; }

        synchronized boolean owns(W window) {
            return terminal ? window != null && window == fatal : window == null;
        }

        synchronized Object begin(W window) {
            if (active != null || !owns(window)) return null;
            return active = new Object();
        }

        synchronized boolean finish(Object request) {
            if (request == null || request != active) return false;
            active = null;
            return true;
        }

        synchronized boolean deliver(Object request, W window, boolean visible, boolean historyShowing) {
            return owns(window) && finish(request) && (window == null ? !historyShowing : visible);
        }

        synchronized void close() {
            terminal = true;
            fatal = null;
            active = null;
            exit.countDown();
        }

        void awaitExit() throws InterruptedException { exit.await(); }
    }

    /** Main-looper SAF ownership. Preserve the legacy archive request and rotate log requests. */
    static final class DocumentRequests {
        private static int lastLog;
        private final int base, limit;
        private int pending;

        DocumentRequests(int base, int limit) {
            this.base = base;
            this.limit = limit;
        }

        int begin(boolean log) {
            if (pending != 0) throw new IllegalStateException("Export already pending");
            if (log) {
                lastLog = lastLog <= base || lastLog + 1 >= limit ? base + 1 : lastLog + 1;
            }
            pending = log ? lastLog : base;
            return pending;
        }

        boolean restore(int request) {
            if (request < base || request >= limit) return false;
            lastLog = Math.max(lastLog, request);
            pending = request;
            return true;
        }

        int pending() { return pending; }

        boolean consume(int request) {
            if (request == 0 || request != pending) return false;
            pending = 0;
            return true;
        }
    }

    public static final class ExportResult {
        public final File file;
        public final boolean isExternal;
        public final String previewText;
        public final String triggerTag;

        public ExportResult(File file, boolean isExternal, String previewText, String triggerTag) {
            this.file = file;
            this.isExternal = isExternal;
            this.previewText = previewText;
            this.triggerTag = triggerTag;
        }
    }

    public static final class PendingCrashReport {
        public final ExportResult report;
        final RecentCrash recent;
        final boolean persisted;
        public final long pendingExitTs;
        public final long pendingJavaCrashTs;

        public PendingCrashReport(ExportResult report, long pendingExitTs, long pendingJavaCrashTs) {
            this(report, pendingExitTs, pendingJavaCrashTs, null, false);
        }

        PendingCrashReport(ExportResult report, long pendingExitTs, long pendingJavaCrashTs, RecentCrash recent, boolean persisted) {
            this.persisted = persisted;
            this.recent = recent;
            this.report = report;
            this.pendingExitTs = pendingExitTs;
            this.pendingJavaCrashTs = pendingJavaCrashTs;
        }
    }

    public enum ArchiveStatus {
        OK,
        EMPTY,
        CHANGED_DURING_EXPORT,
        LIMIT_EXCEEDED,
        IO_ERROR
    }

    public enum ImportStatus {
        OK,
        RECOVERED,
        INVALID_ARCHIVE,
        INVALID_ENTRIES,
        EMPTY_ARCHIVE,
        LIMIT_EXCEEDED,
        BACKUP_FAILED,
        NO_BACKUP,
        IO_ERROR
    }

    public static final class ImportStageResult {
        public final ImportStatus status;
        public final int fileCount;
        public final long totalBytes;
        public final boolean isRollback;
        public final String errorMessage;

        public ImportStageResult(
                ImportStatus status, int fileCount, long totalBytes, boolean isRollback, String errorMessage) {
            this.status = status;
            this.fileCount = fileCount;
            this.totalBytes = totalBytes;
            this.isRollback = isRollback;
            this.errorMessage = errorMessage;
        }
    }

    public static final class ImportApplyResult {
        public final boolean applied;
        public final ImportStatus status;
        public final boolean isRollback;
        public final boolean clearedAll;
        public final String errorMessage;

        public ImportApplyResult(
                boolean applied, ImportStatus status, boolean isRollback, boolean clearedAll, String errorMessage) {
            this.applied = applied;
            this.status = status;
            this.isRollback = isRollback;
            this.clearedAll = clearedAll;
            this.errorMessage = errorMessage;
        }
    }

    public static final class ArchiveExportResult {
        public final ArchiveStatus status;
        public final File file;
        public final boolean isExternal;
        public final int fileCount;
        public final long totalBytes;
        public final boolean empty;
        public final String errorMessage;

        public ArchiveExportResult(
                ArchiveStatus status,
                File file,
                boolean isExternal,
                int fileCount,
                long totalBytes,
                String errorMessage) {
            this.status = status;
            this.file = file;
            this.isExternal = isExternal;
            this.fileCount = fileCount;
            this.totalBytes = totalBytes;
            this.empty = (status == ArchiveStatus.EMPTY);
            this.errorMessage = errorMessage;
        }
    }

    private static final class ArchiveEntrySource {
        final File file;
        final String zipEntryName;
        final long size;
        final long lastModified;

        ArchiveEntrySource(File file, String zipEntryName, long size, long lastModified) {
            this.file = file;
            this.zipEntryName = zipEntryName;
            this.size = size;
            this.lastModified = lastModified;
        }
    }

    private static final class ArchiveChangedException extends IOException {
        ArchiveChangedException(String msg) {
            super(msg);
        }
    }

    private static final class ArchiveLimitException extends IOException {
        ArchiveLimitException(String msg) {
            super(msg);
        }
    }

    /**
     * Rotates the previous run's te4_log.txt to te4_log.prev.txt once per
     * process before crash inspection and SDL native thread startup.
     */
    public static void rotateEngineLogOnStartup(Context ctx) {
        if (ctx == null || !STARTUP_LOG_ROTATED.compareAndSet(false, true)) {
            return;
        }
        try {
            rotated = rotateEngineLogInDir(ctx.getApplicationContext().getFilesDir());
        } catch (Throwable ignored) {
        }
    }

    // Called on the serialized asset worker before SDL can rotate prev again.
    static void capturePreviousRun(Context app) {
        if (previousRun != null) return;
        try {
            SharedPreferences prefs = app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
            long start = prefs.getLong("engine_start", 0);
            int pid = prefs.getInt("engine_pid", 0);
            File log = new File(app.getFilesDir(), "te4_log.prev.txt");
            boolean valid = rotated && Files.isRegularFile(log.toPath(), LinkOption.NOFOLLOW_LINKS);
            previousRun = new RecentCrash.PreviousRun(start, pid, valid ? log.lastModified() : 0,
                    valid ? readTailUtf8(log, MAX_ENGINE_LOG_BYTES) : "");
            prefs.edit().putLong("engine_start", PROCESS_START)
                    .putInt("engine_pid", android.os.Process.myPid()).apply();
        } catch (RuntimeException ignored) {
            previousRun = null;
        }
    }

    static boolean rotateEngineLogInDir(File filesDir) {
        if (filesDir == null || !filesDir.isDirectory()) {
            return false;
        }
        File cur = new File(filesDir, "te4_log.txt");
        if (!cur.isFile() || cur.length() <= 0L) {
            return false;
        }
        File prev = new File(filesDir, "te4_log.prev.txt");
        try {
            Files.move(cur.toPath(), prev.toPath(), StandardCopyOption.REPLACE_EXISTING);
            return true;
        } catch (IOException ignored) {
            // Never pre-delete prev on failure.
            return false;
        }
    }

    /**
     * Installs a chained Java uncaught-exception handler once per process.
     */
    public static void installCrashHandler(Context context) {
        if (context == null || !crashHandlerInstalled.compareAndSet(false, true)) {
            return;
        }
        final Context appCtx = context.getApplicationContext();
        final Thread.UncaughtExceptionHandler previous = Thread.getDefaultUncaughtExceptionHandler();
        Thread.setDefaultUncaughtExceptionHandler((thread, throwable) -> {
            if (WRITING_JAVA_CRASH.compareAndSet(false, true)) {
                try {
                    File out = new File(appCtx.getFilesDir(), JAVA_CRASH_FILENAME);
                    StringWriter sw = new StringWriter();
                    PrintWriter pw = new PrintWriter(sw);
                    long event = System.currentTimeMillis();
                    pw.println("Timestamp: " + formatTimestamp(event));
                    pw.println("Event: " + event + " " + android.os.Process.myPid());
                    pw.println("Thread: " + (thread != null ? thread.getName() : "unknown"));
                    if (throwable != null) {
                        throwable.printStackTrace(pw);
                    }
                    pw.flush();
                    writeUtf8File(out, sw.toString());
                } catch (Throwable ignored) {
                    // Never swallow or break default crash handling.
                } finally {
                    WRITING_JAVA_CRASH.set(false);
                }
            }
            if (previous != null) {
                previous.uncaughtException(thread, throwable);
            }
        });
    }

    private static File getExternalFilesDirSafe(Context ctx) {
        if (ctx == null) {
            return null;
        }
        try {
            return ctx.getExternalFilesDir(null);
        } catch (RuntimeException ignored) {
            return null;
        }
    }

    static File[] getCandidateLogDirs(Context ctx) {
        File extBase = getExternalFilesDirSafe(ctx);
        File extLogs = (extBase != null) ? new File(extBase, LOG_SUBDIR) : null;
        File intLogs = new File(ctx.getFilesDir(), LOG_SUBDIR);
        return new File[] { extLogs, intLogs };
    }

    static File[] getCandidateExportDirs(Context ctx) {
        File extBase = getExternalFilesDirSafe(ctx);
        File extExports = (extBase != null) ? new File(extBase, EXPORTS_SUBDIR) : null;
        File intExports = new File(ctx.getFilesDir(), EXPORTS_SUBDIR);
        return new File[] { extExports, intExports };
    }

    public static boolean isNoJitSafeModeEnabled(File filesDir) {
        if (filesDir == null) {
            return false;
        }
        return new File(filesDir, SAFE_MODE_NOJIT_FLAG).isFile();
    }

    public static void setEffectiveNoJitApplied(boolean applied) {
        EFFECTIVE_NOJIT_APPLIED = applied;
    }

    public static boolean isEffectiveNoJitApplied() {
        return EFFECTIVE_NOJIT_APPLIED;
    }

    public static boolean setNoJitSafeModeEnabled(File filesDir, boolean enabled) {
        if (filesDir == null) {
            return false;
        }
        File flag = new File(filesDir, SAFE_MODE_NOJIT_FLAG);
        if (!enabled) {
            return !flag.exists() || flag.delete();
        }
        if (!ensureDir(filesDir)) {
            return false;
        }
        try {
            writeUtf8File(flag, "1\n");
            return flag.isFile();
        } catch (IOException e) {
            return false;
        }
    }

    static String extractLastEngineStages(String logText, int maxLines) {
        if (logText == null || logText.isEmpty() || maxLines <= 0) {
            return "";
        }
        List<String> matched = new ArrayList<>();
        int start = 0;
        int len = logText.length();
        while (start < len) {
            int end = logText.indexOf('\n', start);
            if (end < 0) {
                end = len;
            }
            String line = logText.substring(start, end);
            if (line.endsWith("\r")) {
                line = line.substring(0, line.length() - 1);
            }
            if (!line.isEmpty() && (line.contains("[DIAG_STAGE]")
                    || line.contains("[RENDERER]")
                    || line.contains("[APP]")
                    || line.contains("[LUAJIT]"))) {
                matched.add(line);
            }
            start = end + 1;
        }
        if (matched.isEmpty()) {
            return "";
        }
        int from = Math.max(0, matched.size() - maxLines);
        StringBuilder sb = new StringBuilder();
        for (int i = from; i < matched.size(); i++) {
            if (i > from) {
                sb.append('\n');
            }
            sb.append(matched.get(i));
        }
        return sb.toString();
    }

    private static boolean ensureDir(File dir) {
        return dir != null && (dir.isDirectory() || dir.mkdirs());
    }

    /**
     * Checks whether a new abnormal process exit or Java crash occurred since
     * the last shown prompt. Does NOT mark the crash as seen yet; caller must
     * invoke {@link #markCrashReportShown(Context, long, long)} only after the
     * crash dialog has been displayed to the user.
     */
    public static PendingCrashReport checkPendingCrashReport(Context ctx) {
        if (ctx == null) {
            return null;
        }
        Context appCtx = ctx.getApplicationContext();
        SharedPreferences prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
        long lastSeenExitTs = prefs.getLong(KEY_LAST_SEEN_EXIT_TS, 0L);
        long lastSeenJavaTs = prefs.getLong(KEY_LAST_SEEN_JAVA_TS, 0L);

        long newestAbnormalExitTs = 0L;
        String abnormalReason = null;
        int exitPid = 0;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                ActivityManager am = (ActivityManager) appCtx.getSystemService(Context.ACTIVITY_SERVICE);
                if (am != null) {
                    List<ApplicationExitInfo> exits = am.getHistoricalProcessExitReasons(appCtx.getPackageName(), 0, 5);
                    if (exits != null) {
                        for (ApplicationExitInfo info : exits) {
                            if (info != null && appCtx.getPackageName().equals(info.getProcessName())
                                    && RecentCrash.candidate(info.getTimestamp(), PROCESS_START) > 0
                                    && isAbnormalExitReason(info.getReason())) {
                                if (info.getTimestamp() > newestAbnormalExitTs) {
                                    newestAbnormalExitTs = info.getTimestamp();
                                    exitPid = info.getPid();
                                    abnormalReason = exitReasonName(info.getReason());
                                }
                            }
                        }
                    }
                }
            } catch (Throwable ignored) {
                // Ignore platform/security restrictions.
            }
        }

        File javaCrashFile = new File(appCtx.getFilesDir(), JAVA_CRASH_FILENAME);
        long[] javaEvent = RecentCrash.javaEvent(javaCrashFile, PROCESS_START);
        RecentCrash.Event source = new RecentCrash.Event(newestAbnormalExitTs, exitPid, javaEvent, previousRun);
        String tag = source.fromExit ? "crash-" + abnormalReason : "crash-JAVA";
        return prepareCrash(appCtx.getNoBackupFilesDir(), new File(appCtx.getFilesDir(), LOG_SUBDIR),
                source, lastSeenExitTs, lastSeenJavaTs,
                () -> exportDiagnosticReport(appCtx, true, tag, source));
    }

    static RecentCrash history(Context app) throws IOException {
        RecentCrash saved = RecentCrash.load(app.getNoBackupFilesDir());
        if (saved != null) {
            SharedPreferences prefs = app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
            if (saved.time < Math.max(prefs.getLong(KEY_LAST_SEEN_EXIT_TS, 0),
                    prefs.getLong(KEY_LAST_SEEN_JAVA_TS, 0))) throw new IOException("Superseded record");
        }
        return saved;
    }

    static PendingCrashReport prepareCrash(File privateDir, File logs, RecentCrash.Event source,
            long lastSeenExitTs, long lastSeenJavaTs, java.util.function.Supplier<ExportResult> generate) {
        long event = source.time;
        boolean persisted = true;
        RecentCrash saved = null;
        try {
            saved = RecentCrash.load(privateDir);
        } catch (IOException | RuntimeException ignored) {
            // Preserve startup recovery even when history storage is unavailable.
        }
        if (!source.pending(lastSeenExitTs, lastSeenJavaTs, saved)) return null;
        ExportResult report = null;
        if (saved == null || saved.time != event) {
            try {
                report = generate.get();
            } catch (RuntimeException ignored) {
                // A summary and recovery actions are still useful without a technical report.
            }
            saved = RecentCrash.capture(event, source.stage(), report == null ? null : report.file);
            try {
                saved = RecentCrash.store(privateDir, saved);
                if (saved.time != event) return null;
            } catch (IOException | RuntimeException ignored) {
                persisted = false;
            }
        } else {
            File file = saved.report(logs);
            if (file != null) report = new ExportResult(file, false, saved.summary(), "crash");
        }
        return new PendingCrashReport(report, source.exitTime, source.javaTime, saved, persisted);
    }

    /**
     * Persists the seen crash timestamps after the crash prompt dialog has been
     * successfully shown to the user.
     */
    public static void markCrashReportShown(Context ctx, long exitTs, long javaCrashTs) {
        if (ctx == null || (exitTs <= 0L && javaCrashTs <= 0L)) {
            return;
        }
        try {
            Context appCtx = ctx.getApplicationContext();
            SharedPreferences prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE);
            SharedPreferences.Editor editor = prefs.edit();
            boolean changed = false;
            if (exitTs > 0L && exitTs > prefs.getLong(KEY_LAST_SEEN_EXIT_TS, 0L)) {
                editor.putLong(KEY_LAST_SEEN_EXIT_TS, exitTs);
                changed = true;
            }
            if (javaCrashTs > 0L && javaCrashTs > prefs.getLong(KEY_LAST_SEEN_JAVA_TS, 0L)) {
                editor.putLong(KEY_LAST_SEEN_JAVA_TS, javaCrashTs);
                changed = true;
            }
            if (changed) {
                editor.apply();
            }
        } catch (Throwable ignored) {
        }
    }

    /**
     * Generates a complete UTF-8 diagnostic report in external app files
     * (or internal files fallback) and prunes old reports to keep at most 10.
     */
    public static ExportResult exportDiagnosticReport(Context ctx, boolean includePrevLog, String triggerTag) {
        return exportDiagnosticReport(ctx, includePrevLog, triggerTag, null);
    }

    private static ExportResult exportDiagnosticReport(Context ctx, boolean includePrevLog, String triggerTag,
                                                       RecentCrash.Event source) {
        if (ctx == null) {
            return null;
        }
        Context appCtx = ctx.getApplicationContext();
        long now = System.currentTimeMillis();
        String safeTag = (triggerTag != null && !triggerTag.isEmpty()) ? triggerTag : "manual";

        StringBuilder report = new StringBuilder(16 * 1024);
        StringBuilder preview = new StringBuilder(1024);

        report.append("=== ToME4 Android Diagnostic Report ===\n");
        report.append("Generated: ").append(formatTimestamp(now)).append('\n');
        report.append("Trigger: ").append(safeTag).append('\n');
        if (source != null) report.append("Event: ").append(formatTimestamp(source.time)).append('\n');

        // 1. Device & App Info
        String appVersion = readAppVersion(appCtx);
        String memInfoStr = readMemorySummary(appCtx);
        report.append("\n--- Device & Application ---\n");
        report.append("App: ").append(appVersion).append('\n');
        report.append("Package: ").append(appCtx.getPackageName()).append('\n');
        report.append("Android: ").append(Build.VERSION.RELEASE)
                .append(" (API ").append(Build.VERSION.SDK_INT).append(')');
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && Build.VERSION.SECURITY_PATCH != null) {
            report.append(" patch=").append(Build.VERSION.SECURITY_PATCH);
        }
        report.append('\n');
        report.append("Device: ").append(Build.MANUFACTURER).append(' ').append(Build.MODEL)
                .append(" (hardware=").append(Build.HARDWARE);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && Build.SOC_MODEL != null) {
            report.append(", soc=").append(Build.SOC_MODEL);
        }
        report.append(")\n");
        report.append("ABIs: ").append(Arrays.toString(Build.SUPPORTED_ABIS)).append('\n');
        report.append("Memory: ").append(memInfoStr).append('\n');
        boolean noJitFlag = isNoJitSafeModeEnabled(appCtx.getFilesDir());
        boolean noJitApplied = isEffectiveNoJitApplied();
        report.append("LuaJIT Safe Mode (no-JIT): flag=")
                .append(noJitFlag ? "enabled" : "disabled")
                .append(", applied=")
                .append(noJitApplied ? "yes" : "no")
                .append('\n');

        preview.append("应用: ").append(appVersion).append('\n');
        preview.append("设备: ").append(Build.MANUFACTURER).append(' ').append(Build.MODEL)
                .append(" / Android ").append(Build.VERSION.RELEASE).append(" (API ").append(Build.VERSION.SDK_INT).append(")\n");
        preview.append("内存: ").append(memInfoStr).append('\n');
        if (noJitApplied) {
            preview.append("运行模式: 无 JIT 安全模式\n");
        } else if (noJitFlag) {
            preview.append("运行模式: 无 JIT 标志已设（本次未生效）\n");
        }

        // Pre-read rolling engine logs once for both stage summary and full tails.
        String prevLogText = null;
        if (source != null) {
            if (source.run != null) prevLogText = source.run.tail;
        } else if (includePrevLog) {
            File prevLog = new File(appCtx.getFilesDir(), "te4_log.prev.txt");
            if (prevLog.isFile() && prevLog.length() > 0) {
                prevLogText = readTailUtf8(prevLog, MAX_ENGINE_LOG_BYTES);
            }
        }
        String curLogText = null;
        File curLog = new File(appCtx.getFilesDir(), "te4_log.txt");
        if (source == null && curLog.isFile() && curLog.length() > 0) {
            curLogText = readTailUtf8(curLog, MAX_ENGINE_LOG_BYTES);
        }

        // 1b. Last Engine Stages summary ([DIAG_STAGE], [RENDERER], [APP], [LUAJIT])
        String prevStages = extractLastEngineStages(prevLogText, MAX_ENGINE_STAGE_LINES);
        String curStages = extractLastEngineStages(curLogText, MAX_ENGINE_STAGE_LINES);
        if (!prevStages.isEmpty() || !curStages.isEmpty()) {
            report.append("\n=== Last Engine Stages ===\n");
            if (!prevStages.isEmpty()) {
                report.append("[prev]\n").append(prevStages).append('\n');
            }
            if (!curStages.isEmpty()) {
                report.append("[cur]\n").append(curStages).append('\n');
            }
        }

        // 2. Android 11+ ApplicationExitInfo
        String exitSummaryLine = appendExitReasons(appCtx, report, source);
        if (exitSummaryLine != null) {
            preview.append("最近异常: ").append(exitSummaryLine).append('\n');
        }

        // 3. Java uncaught crash file
        File javaCrash = new File(appCtx.getFilesDir(), JAVA_CRASH_FILENAME);
        if ((source == null || source.includeJava) && javaCrash.isFile() && javaCrash.length() > 0) {
            report.append("\n--- Java Uncaught Exception (").append(javaCrash.getName()).append(") ---\n");
            String javaText = readTailUtf8(javaCrash, MAX_JAVA_CRASH_BYTES);
            report.append(javaText).append('\n');
            if (exitSummaryLine == null) {
                preview.append("Java 异常: ").append(firstLine(javaText)).append('\n');
            }
        }

        // 4. Latest ToME4 Lua error log
        File luaErrDir = new File(appCtx.getFilesDir(), ".t-engine/4.0/tome/error-logs");
        File newestLuaErr = source == null || source.run != null ? findNewestTxtRecursive(luaErrDir) : null;
        if (newestLuaErr != null && newestLuaErr.isFile() && (source == null || (source.run != null
                && newestLuaErr.lastModified() >= source.run.start && newestLuaErr.lastModified() <= source.time))) {
            report.append("\n--- Latest Lua Error Log (").append(newestLuaErr.getName())
                    .append(", ").append(formatTimestamp(newestLuaErr.lastModified())).append(") ---\n");
            report.append(readTailUtf8(newestLuaErr, MAX_LUA_ERROR_BYTES)).append('\n');
            preview.append("Lua 报错日志: ").append(newestLuaErr.getName()).append('\n');
        }

        // 5. Rolling native engine logs
        if (prevLogText != null && !prevLogText.isEmpty()) {
            report.append("\n--- Previous Engine Log Tail (te4_log.prev.txt) ---\n");
            report.append(prevLogText).append('\n');
        }
        if (curLogText != null && !curLogText.isEmpty()) {
            report.append("\n--- Current Engine Log Tail (te4_log.txt) ---\n");
            report.append(curLogText).append('\n');
        }

        if (source != null) return writeCrashReport(new File(appCtx.getFilesDir(), LOG_SUBDIR),
                report.toString(), preview.toString(), safeTag);

        // Manual exports still prefer external app storage.
        boolean[] outIsExternal = new boolean[] { false };
        File outFile = writeReportToDirs(getCandidateLogDirs(appCtx), now, report.toString(), outIsExternal);
        if (outFile == null) return null;
        preview.append("日志文件: ").append(outFile.getName()).append(" (").append(outFile.length()).append(" B)");
        return new ExportResult(outFile, outIsExternal[0], preview.toString(), safeTag);
    }

    static ExportResult writeCrashReport(File logs, String report, String preview, String tag) {
        File file = null;
        try {
            file = RecentCrash.newReport(logs);
            writeUtf8File(file, report);
            pruneOldReports(logs);
            return new ExportResult(file, false, preview, tag);
        } catch (IOException e) {
            if (file != null) file.delete();
            return null;
        }
    }

    static File createUniqueLogFile(File dir, long nowMillis) throws IOException {
        String base = "tome4-log-" + new SimpleDateFormat("yyyyMMdd-HHmmss-SSS", Locale.US).format(new Date(nowMillis));
        for (int suffix = 0; suffix < 1000; suffix++) {
            String name = (suffix == 0) ? (base + ".txt") : (base + "-" + suffix + ".txt");
            File candidate = new File(dir, name);
            if (candidate.createNewFile()) {
                return candidate;
            }
        }
        throw new IOException("Exhausted unique log file suffixes for " + base);
    }

    static File writeReportToDirs(File[] candidateDirs, long nowMillis, String content, boolean[] outIsExternal) {
        if (candidateDirs == null) {
            return null;
        }
        for (int i = 0; i < candidateDirs.length; i++) {
            File dir = candidateDirs[i];
            if (!ensureDir(dir)) {
                continue;
            }
            File outFile = null;
            try {
                outFile = createUniqueLogFile(dir, nowMillis);
                writeUtf8File(outFile, content);
                pruneOldReports(dir);
                if (outIsExternal != null && outIsExternal.length > 0) {
                    outIsExternal[0] = (i == 0);
                }
                return outFile;
            } catch (IOException ignored) {
                if (outFile != null) {
                    //noinspection ResultOfMethodCallIgnored
                    outFile.delete();
                }
                // Fall through to next candidate directory.
            }
        }
        return null;
    }

    static Uri buildShareUri(String pkg, String filename, boolean isExternal) {
        String bucket = isExternal ? BUCKET_EXTERNAL : BUCKET_INTERNAL;
        return Uri.parse("content://" + pkg + ".logprovider/" + bucket + "/" + filename);
    }

    static Uri buildArchiveShareUri(String pkg, String filename, boolean isExternal) {
        String bucket = isExternal ? BUCKET_SAVE_EXTERNAL : BUCKET_SAVE_INTERNAL;
        return Uri.parse("content://" + pkg + ".logprovider/" + bucket + "/" + filename);
    }

    /**
     * Packages whitelisted ToME4 save/profile/settings directories under
     * {@code <filesDir>/.t-engine/4.0/} into a bounded ZIP archive for sharing.
     */
    public static ArchiveExportResult exportSavesArchive(Context ctx) {
        if (ctx == null) {
            return new ArchiveExportResult(ArchiveStatus.IO_ERROR, null, false, 0, 0L, "Missing context");
        }
        Context appCtx = ctx.getApplicationContext();
        File home40Dir = new File(appCtx.getFilesDir(), ".t-engine/4.0");
        File[] exportDirs = getCandidateExportDirs(appCtx);
        return exportSavesArchiveFromDir(home40Dir, exportDirs[0], exportDirs[1], System.currentTimeMillis());
    }

    static ArchiveExportResult exportSavesArchiveFromDir(
            File home40Dir, File externalExportsDir, File internalExportsDir, long nowMillis) {
        return exportSavesArchiveFromDir(
                home40Dir,
                externalExportsDir,
                internalExportsDir,
                nowMillis,
                MAX_ARCHIVE_FILES,
                MAX_ARCHIVE_UNCOMPRESSED_BYTES,
                null);
    }

    static ArchiveExportResult exportSavesArchiveFromDir(
            File home40Dir,
            File externalExportsDir,
            File internalExportsDir,
            long nowMillis,
            int maxFiles,
            long maxBytes,
            Runnable beforeWriteHook) {
        if (home40Dir == null || !home40Dir.isDirectory()) {
            return new ArchiveExportResult(ArchiveStatus.EMPTY, null, false, 0, 0L, null);
        }

        List<ArchiveEntrySource> sources = new ArrayList<>();
        long[] totalBytes = new long[] { 0L };
        try {
            scanWhitelistedTree(home40Dir, sources, totalBytes, maxFiles, maxBytes);
        } catch (ArchiveChangedException e) {
            return new ArchiveExportResult(
                    ArchiveStatus.CHANGED_DURING_EXPORT, null, false, sources.size(), totalBytes[0], e.getMessage());
        } catch (ArchiveLimitException e) {
            return new ArchiveExportResult(
                    ArchiveStatus.LIMIT_EXCEEDED, null, false, sources.size(), totalBytes[0], e.getMessage());
        } catch (IOException e) {
            return new ArchiveExportResult(
                    ArchiveStatus.IO_ERROR, null, false, sources.size(), totalBytes[0], e.getMessage());
        }

        if (sources.isEmpty()) {
            return new ArchiveExportResult(ArchiveStatus.EMPTY, null, false, 0, 0L, null);
        }

        File[] candidateDirs = new File[] { externalExportsDir, internalExportsDir };
        for (int i = 0; i < candidateDirs.length; i++) {
            File dir = candidateDirs[i];
            if (!ensureDir(dir)) {
                continue;
            }
            File tmpFile = null;
            File finalFile = null;
            boolean published = false;
            try {
                tmpFile = File.createTempFile(".tome4-saves-tmp-", ".zip", dir);
                if (beforeWriteHook != null) {
                    beforeWriteHook.run();
                }
                long writtenBytes = writeZipArchiveStrict(tmpFile, sources, maxBytes);

                // Re-scan whitelisted directories to verify no concurrent save mutations occurred.
                List<ArchiveEntrySource> afterSources = new ArrayList<>();
                long[] afterBytes = new long[] { 0L };
                scanWhitelistedTree(home40Dir, afterSources, afterBytes, maxFiles, maxBytes);
                if (!snapshotsMatch(sources, afterSources)) {
                    throw new ArchiveChangedException("Save files changed during export");
                }

                finalFile = createUniqueArchiveFile(dir, nowMillis);
                Files.move(tmpFile.toPath(), finalFile.toPath(), StandardCopyOption.REPLACE_EXISTING);
                published = true;
                pruneOldArchivesAcrossDirs(candidateDirs, finalFile);
                return new ArchiveExportResult(
                        ArchiveStatus.OK, finalFile, i == 0, sources.size(), writtenBytes, null);
            } catch (ArchiveChangedException e) {
                return new ArchiveExportResult(
                        ArchiveStatus.CHANGED_DURING_EXPORT, null, false, sources.size(), totalBytes[0], e.getMessage());
            } catch (ArchiveLimitException e) {
                return new ArchiveExportResult(
                        ArchiveStatus.LIMIT_EXCEEDED, null, false, sources.size(), totalBytes[0], e.getMessage());
            } catch (IOException ignored) {
                // Fall through to next candidate directory.
            } finally {
                if (!published) {
                    if (tmpFile != null) {
                        //noinspection ResultOfMethodCallIgnored
                        tmpFile.delete();
                    }
                    if (finalFile != null) {
                        //noinspection ResultOfMethodCallIgnored
                        finalFile.delete();
                    }
                }
            }
        }
        return new ArchiveExportResult(
                ArchiveStatus.IO_ERROR, null, false, sources.size(), totalBytes[0], "Failed to write archive");
    }

    private static void scanWhitelistedTree(
            File home40Dir, List<ArchiveEntrySource> out, long[] totalBytes, int maxFiles, long maxBytes)
            throws IOException {
        for (String relRoot : SAVE_ARCHIVE_WHITELIST) {
            File sub = new File(home40Dir, relRoot);
            if (!sub.exists() || Files.isSymbolicLink(sub.toPath()) || !sub.isDirectory()) {
                continue;
            }
            collectArchiveSources(sub, relRoot, out, totalBytes, maxFiles, maxBytes);
        }
    }

    private static void collectArchiveSources(
            File dir, String relPrefix, List<ArchiveEntrySource> out, long[] totalBytes, int maxFiles, long maxBytes)
            throws IOException {
        File[] children = dir.listFiles();
        if (children == null) {
            throw new IOException("Failed to enumerate directory: " + relPrefix);
        }
        Arrays.sort(children, Comparator.comparing(File::getName));
        for (File child : children) {
            if (child == null || Files.isSymbolicLink(child.toPath())) {
                continue;
            }
            String name = child.getName();
            if (name == null || name.isEmpty() || name.contains("..") || name.indexOf('/') >= 0 || name.indexOf('\\') >= 0) {
                continue;
            }
            if (child.isDirectory()) {
                if ("error-logs".equals(name) || "error-reports".equals(name)) {
                    continue;
                }
                collectArchiveSources(child, relPrefix + "/" + name, out, totalBytes, maxFiles, maxBytes);
            } else if (child.isFile()) {
                if (name.toLowerCase(Locale.US).endsWith(".tmp")) {
                    throw new ArchiveChangedException("Active temporary save file present: " + name);
                }
                if (out.size() >= maxFiles) {
                    throw new ArchiveLimitException("Archive file count limit exceeded (" + maxFiles + ")");
                }
                long len = Math.max(0L, child.length());
                if (totalBytes[0] + len > maxBytes) {
                    throw new ArchiveLimitException("Archive size limit exceeded");
                }
                String entryName = relPrefix + "/" + name;
                if (entryName.startsWith("/") || entryName.contains("..")) {
                    continue;
                }
                out.add(new ArchiveEntrySource(child, entryName, len, child.lastModified()));
                totalBytes[0] += len;
            }
        }
    }

    private static boolean snapshotsMatch(List<ArchiveEntrySource> a, List<ArchiveEntrySource> b) {
        if (a.size() != b.size()) {
            return false;
        }
        for (int i = 0; i < a.size(); i++) {
            ArchiveEntrySource sa = a.get(i);
            ArchiveEntrySource sb = b.get(i);
            if (!sa.zipEntryName.equals(sb.zipEntryName)
                    || sa.size != sb.size
                    || sa.lastModified != sb.lastModified) {
                return false;
            }
        }
        return true;
    }

    static File createUniqueArchiveFile(File dir, long nowMillis) throws IOException {
        String base = "tome4-saves-" + new SimpleDateFormat("yyyyMMdd-HHmmss-SSS", Locale.US).format(new Date(nowMillis));
        for (int suffix = 0; suffix < 1000; suffix++) {
            String name = (suffix == 0) ? (base + ".zip") : (base + "-" + suffix + ".zip");
            File candidate = new File(dir, name);
            if (candidate.createNewFile()) {
                return candidate;
            }
        }
        throw new IOException("Exhausted unique archive file suffixes for " + base);
    }

    private static long writeZipArchiveStrict(File outFile, List<ArchiveEntrySource> sources, long maxBytes)
            throws IOException {
        long writtenBytes = 0L;
        int writtenCount = 0;
        byte[] buf = new byte[16 * 1024];
        try (ZipOutputStream zos = new ZipOutputStream(new BufferedOutputStream(new FileOutputStream(outFile, false)))) {
            for (ArchiveEntrySource src : sources) {
                if (!src.file.isFile() || Files.isSymbolicLink(src.file.toPath())) {
                    throw new ArchiveChangedException("Source vanished or became non-regular file: " + src.zipEntryName);
                }
                ZipEntry entry = new ZipEntry(src.zipEntryName);
                if (src.lastModified > 0L) {
                    entry.setTime(src.lastModified);
                }
                zos.putNextEntry(entry);
                long entryBytes = 0L;
                try (FileInputStream fis = new FileInputStream(src.file)) {
                    int n;
                    while ((n = fis.read(buf)) > 0) {
                        entryBytes += n;
                        writtenBytes += n;
                        if (writtenBytes > maxBytes) {
                            throw new ArchiveLimitException("Archive size limit exceeded");
                        }
                        zos.write(buf, 0, n);
                    }
                }
                zos.closeEntry();
                if (entryBytes != src.size || src.file.lastModified() != src.lastModified) {
                    throw new ArchiveChangedException("Source modified while archiving: " + src.zipEntryName);
                }
                writtenCount++;
            }
            zos.finish();
        }
        if (writtenCount != sources.size() || writtenCount <= 0) {
            throw new IOException("Incomplete archive entry count: " + writtenCount + "/" + sources.size());
        }
        return writtenBytes;
    }

    static void pruneOldArchivesAcrossDirs(File[] dirs, File keepFile) {
        if (dirs == null) {
            return;
        }
        List<File> all = new ArrayList<>();
        for (File dir : dirs) {
            if (dir == null || !dir.isDirectory()) {
                continue;
            }
            File[] files = dir.listFiles((d, name) -> name.startsWith("tome4-saves-") && name.endsWith(".zip"));
            if (files != null) {
                all.addAll(Arrays.asList(files));
            }
        }
        if (all.size() <= MAX_RETAINED_SAVE_ARCHIVES) {
            return;
        }
        File keepCanonical = null;
        if (keepFile != null) {
            try {
                keepCanonical = keepFile.getCanonicalFile();
            } catch (IOException ignored) {
                keepCanonical = keepFile;
            }
        }
        all.sort(Comparator.comparingLong(File::lastModified).reversed()
                .thenComparing(Comparator.comparing(File::getName).reversed()));
        boolean keepPresent = false;
        if (keepCanonical != null) {
            for (File f : all) {
                try {
                    if (keepCanonical.equals(f.getCanonicalFile())) {
                        keepPresent = true;
                        break;
                    }
                } catch (IOException ignored) {
                    if (keepCanonical.equals(f)) {
                        keepPresent = true;
                        break;
                    }
                }
            }
        }
        int nonKeepBudget = keepPresent ? (MAX_RETAINED_SAVE_ARCHIVES - 1) : MAX_RETAINED_SAVE_ARCHIVES;
        int nonKeepKept = 0;
        for (File f : all) {
            boolean isKeep = false;
            if (keepCanonical != null) {
                try {
                    isKeep = keepCanonical.equals(f.getCanonicalFile());
                } catch (IOException ignored) {
                    isKeep = keepCanonical.equals(f);
                }
            }
            if (isKeep) {
                continue;
            }
            if (nonKeepKept < nonKeepBudget) {
                nonKeepKept++;
            } else {
                //noinspection ResultOfMethodCallIgnored
                f.delete();
            }
        }
    }

    /**
     * Launches the Android system share chooser for an exported save archive.
     */
    public static void shareArchiveFile(Activity activity, File file, boolean isExternal, int fileCount) {
        if (activity == null || file == null || !file.isFile()) {
            return;
        }
        Uri uri = buildArchiveShareUri(activity.getPackageName(), file.getName(), isExternal);
        try {
            Intent sendIntent = new Intent(Intent.ACTION_SEND);
            sendIntent.setType("application/zip");
            sendIntent.putExtra(Intent.EXTRA_STREAM, uri);
            sendIntent.putExtra(Intent.EXTRA_SUBJECT, "ToME4 存档备份 - " + file.getName());
            sendIntent.putExtra(Intent.EXTRA_TEXT, "ToME4 存档备份（共 " + fileCount + " 个文件）");
            sendIntent.setClipData(ClipData.newUri(activity.getContentResolver(), file.getName(), uri));
            sendIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);

            Intent chooser = Intent.createChooser(sendIntent, "分享 ToME4 存档备份");
            chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            activity.startActivity(chooser);
        } catch (Throwable t) {
            Toast.makeText(activity, "无法打开分享面板，存档已保存: " + file.getAbsolutePath(), Toast.LENGTH_LONG).show();
        }
    }

    /**
     * Launches the Android system share chooser for the exported diagnostic log,
     * leaving clipboard access exclusively to the explicit copy action.
     */
    public static void shareLogFile(Activity activity, File file, boolean isExternal, String summary) {
        if (activity == null || file == null || !file.isFile()) {
            return;
        }
        if (RecentCrash.isReport(file)) return;
        sendLog(activity, buildShareUri(activity.getPackageName(), file.getName(), isExternal), file.getName(), summary);
    }

    static void shareCrash(Activity activity, RecentCrash.Share share, String summary) {
        Uri uri = buildShareUri(activity.getPackageName(), share.alias, false);
        DiagnosticLogProvider.publish(share);
        if (!sendLog(activity, uri, "tome4-crash.txt", summary)) DiagnosticLogProvider.discard(share.alias);
    }

    private static boolean sendLog(Activity activity, Uri uri, String displayName, String summary) {
        try {
            Intent sendIntent = new Intent(Intent.ACTION_SEND);
            sendIntent.setType("text/plain");
            sendIntent.putExtra(Intent.EXTRA_STREAM, uri);
            sendIntent.putExtra(Intent.EXTRA_SUBJECT, "ToME4 诊断日志 - " + displayName);
            if (summary != null && !summary.isEmpty()) {
                sendIntent.putExtra(Intent.EXTRA_TEXT, summary);
            }
            sendIntent.setClipData(ClipData.newUri(activity.getContentResolver(), displayName, uri));
            sendIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);

            Intent chooser = Intent.createChooser(sendIntent, "分享 ToME4 诊断日志");
            chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            activity.startActivity(chooser);
            return true;
        } catch (Throwable t) {
            Toast.makeText(activity, "无法打开分享面板，请改用「保存到设备」。", Toast.LENGTH_LONG).show();
            return false;
        }
    }

    public static void copyToClipboard(Context ctx, String text) {
        if (ctx == null || text == null) {
            return;
        }
        try {
            ClipboardManager cm = (ClipboardManager) ctx.getSystemService(Context.CLIPBOARD_SERVICE);
            if (cm != null) {
                cm.setPrimaryClip(ClipData.newPlainText("ToME4 Diagnostic Summary", text));
                Toast.makeText(ctx, "诊断摘要已复制到剪贴板", Toast.LENGTH_SHORT).show();
            }
        } catch (Throwable ignored) {
        }
    }

    interface Destination {
        OutputStream open() throws IOException;
    }

    static void writeDocument(File source, File logs, boolean recent, byte[] receipt, Destination destination)
            throws IOException {
        byte[] snapshot = recent || receipt != null || RecentCrash.isReport(source)
                ? RecentCrash.verifyExport(logs, source, receipt) : null;
        try (OutputStream out = destination.open()) {
            if (out == null) throw new IOException("Missing output stream");
            if (snapshot != null) out.write(snapshot);
            else copyFileToOutputStream(source, out);
        }
    }

    /**
     * Streams a regular file into an {@link OutputStream} (used for SAF
     * {@code ACTION_CREATE_DOCUMENT} "Save to Device" exports).
     */
    public static long copyFileToOutputStream(File srcFile, OutputStream dst) throws IOException {
        if (srcFile == null || dst == null || !srcFile.isFile()) {
            throw new IOException("Invalid source file or destination stream");
        }
        long total = 0L;
        byte[] buf = new byte[64 * 1024];
        try (InputStream in = new FileInputStream(srcFile)) {
            int n;
            while ((n = in.read(buf)) > 0) {
                dst.write(buf, 0, n);
                total += n;
            }
        }
        dst.flush();
        return total;
    }

    /**
     * Clamps flat {@code [left, top, right, bottom, ...]} gesture exclusion rectangles
     * to view bounds and strictly enforces Android's per-edge vertical height cap
     * ({@code 200dp} on API 29+). Pure Java for host JVM testing.
     */
    public static int[] clampGestureExclusionRects(
            int[] flatRects,
            int viewWidth,
            int viewHeight,
            int maxEdgeHeightPx,
            int edgeStripPx) {
        if (flatRects == null || flatRects.length < 4 || viewWidth <= 0 || viewHeight <= 0 || maxEdgeHeightPx <= 0) {
            return new int[0];
        }
        int strip = Math.max(1, edgeStripPx);
        int count = flatRects.length / 4;
        int[] out = new int[count * 4];
        int outLen = 0;
        int leftUsed = 0;
        int rightUsed = 0;
        for (int i = 0; i < count; i++) {
            int l = Math.max(0, Math.min(viewWidth, flatRects[i * 4]));
            int t = Math.max(0, Math.min(viewHeight, flatRects[i * 4 + 1]));
            int r = Math.max(0, Math.min(viewWidth, flatRects[i * 4 + 2]));
            int b = Math.max(0, Math.min(viewHeight, flatRects[i * 4 + 3]));
            if (r <= l || b <= t) continue;

            boolean touchesLeft = (l <= strip);
            boolean touchesRight = (r >= viewWidth - strip);
            if (!touchesLeft && !touchesRight) {
                continue;
            }
            int avail = maxEdgeHeightPx;
            if (touchesLeft) {
                avail = Math.min(avail, maxEdgeHeightPx - leftUsed);
            }
            if (touchesRight) {
                avail = Math.min(avail, maxEdgeHeightPx - rightUsed);
            }
            if (avail <= 0) {
                continue;
            }
            int h = b - t;
            if (h > avail) {
                // Anchor to the bottom of the control so bottom-corner D-pad/hotkeys remain protected.
                t = b - avail;
                h = avail;
            }
            if (h <= 0) continue;
            if (touchesLeft) leftUsed += h;
            if (touchesRight) rightUsed += h;
            out[outLen++] = l;
            out[outLen++] = t;
            out[outLen++] = r;
            out[outLen++] = b;
        }
        if (outLen == out.length) {
            return out;
        }
        return Arrays.copyOf(out, outLen);
    }

    private static String appendExitReasons(Context appCtx, StringBuilder report, RecentCrash.Event source) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return null;
        }
        String summary = null;
        try {
            ActivityManager am = (ActivityManager) appCtx.getSystemService(Context.ACTIVITY_SERVICE);
            if (am == null) {
                return null;
            }
            List<ApplicationExitInfo> exits = am.getHistoricalProcessExitReasons(appCtx.getPackageName(), 0, 5);
            if (exits == null || exits.isEmpty()) {
                return null;
            }
            report.append("\n--- Historical Process Exit Reasons (Android 11+) ---\n");
            ApplicationExitInfo newestAbnormal = null;
            for (int i = 0; i < exits.size(); i++) {
                ApplicationExitInfo info = exits.get(i);
                if (info == null || (source != null && (!source.fromExit || info.getTimestamp() != source.time
                        || info.getPid() != source.pid))) continue;
                String reason = exitReasonName(info.getReason());
                long pssMb = info.getPss() / 1024L;
                long rssMb = info.getRss() / 1024L;
                String line = String.format(Locale.US,
                        "#%d [%s] reason=%s status=%d pss=%dMB rss=%dMB desc=%s",
                        i + 1,
                        formatTimestamp(info.getTimestamp()),
                        reason,
                        info.getStatus(),
                        pssMb,
                        rssMb,
                        info.getDescription() != null ? info.getDescription() : "(none)");
                report.append(line).append('\n');
                if (newestAbnormal == null && isAbnormalExitReason(info.getReason())) {
                    newestAbnormal = info;
                    summary = reason + " @ " + formatTimestamp(info.getTimestamp())
                            + (info.getDescription() != null ? " (" + info.getDescription() + ")" : "");
                }
            }
            if (newestAbnormal != null) {
                InputStream is = null;
                try {
                    is = newestAbnormal.getTraceInputStream();
                    if (is != null) {
                        int reasonCode = newestAbnormal.getReason();
                        int rawLimit = (reasonCode == ApplicationExitInfo.REASON_CRASH_NATIVE)
                                ? MAX_RAW_TRACE_BYTES
                                : MAX_TRACE_BYTES;
                        byte[] rawTrace = readStreamHeadBytes(is, rawLimit);
                        String trace = formatExitTrace(rawTrace, reasonCode, MAX_TRACE_BYTES);
                        if (!trace.isEmpty()) {
                            report.append("\n--- Latest Abnormal Exit Trace (up to 64 KiB) ---\n");
                            report.append(trace).append('\n');
                        }
                    }
                } catch (Throwable ignored) {
                } finally {
                    if (is != null) {
                        try {
                            is.close();
                        } catch (IOException ignored) {
                        }
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        return summary;
    }

    private static boolean isAbnormalExitReason(int reason) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return false;
        }
        return reason == ApplicationExitInfo.REASON_CRASH
                || reason == ApplicationExitInfo.REASON_CRASH_NATIVE
                || reason == ApplicationExitInfo.REASON_ANR
                || reason == ApplicationExitInfo.REASON_LOW_MEMORY
                || reason == ApplicationExitInfo.REASON_SIGNALED
                || reason == ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE;
    }

    private static String exitReasonName(int reason) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return String.valueOf(reason);
        }
        switch (reason) {
            case ApplicationExitInfo.REASON_EXIT_SELF: return "EXIT_SELF";
            case ApplicationExitInfo.REASON_SIGNALED: return "SIGNALED";
            case ApplicationExitInfo.REASON_LOW_MEMORY: return "LOW_MEMORY";
            case ApplicationExitInfo.REASON_CRASH: return "CRASH";
            case ApplicationExitInfo.REASON_CRASH_NATIVE: return "CRASH_NATIVE";
            case ApplicationExitInfo.REASON_ANR: return "ANR";
            case ApplicationExitInfo.REASON_INITIALIZATION_FAILURE: return "INIT_FAILURE";
            case ApplicationExitInfo.REASON_PERMISSION_CHANGE: return "PERMISSION_CHANGE";
            case ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE: return "EXCESSIVE_RESOURCE_USAGE";
            case ApplicationExitInfo.REASON_USER_REQUESTED: return "USER_REQUESTED";
            case ApplicationExitInfo.REASON_USER_STOPPED: return "USER_STOPPED";
            case ApplicationExitInfo.REASON_DEPENDENCY_DIED: return "DEPENDENCY_DIED";
            case ApplicationExitInfo.REASON_OTHER: return "OTHER";
            default: return "UNKNOWN(" + reason + ")";
        }
    }

    private static byte[] readStreamHeadBytes(InputStream is, int maxBytes) throws IOException {
        if (is == null || maxBytes <= 0) {
            return new byte[0];
        }
        ByteArrayOutputStream out = new ByteArrayOutputStream(Math.min(maxBytes, 16384));
        byte[] buf = new byte[8192];
        int remaining = maxBytes;
        while (remaining > 0) {
            int n = is.read(buf, 0, Math.min(buf.length, remaining));
            if (n < 0) {
                break;
            }
            if (n > 0) {
                out.write(buf, 0, n);
                remaining -= n;
            }
        }
        return out.toByteArray();
    }

    /**
     * Formats an Android 11+ ApplicationExitInfo trace stream into bounded human-readable text.
     * Decodes binary AOSP Tombstone protobuf payloads for REASON_CRASH_NATIVE while passing
     * plain UTF-8 text traces (e.g. REASON_ANR) through cleanly.
     */
    static String formatExitTrace(byte[] rawBytes, int exitReason, int maxOutputBytes) {
        if (rawBytes == null || rawBytes.length == 0 || maxOutputBytes <= 0) {
            return "";
        }
        boolean isPlainText = looksLikePlainUtf8Text(rawBytes);
        if (exitReason != EXIT_REASON_CRASH_NATIVE && isPlainText) {
            return decodeBoundedPlainUtf8(rawBytes, maxOutputBytes);
        }
        String decoded = decodeTombstoneProtobuf(rawBytes, maxOutputBytes);
        if (decoded != null && !decoded.isEmpty()) {
            return decoded;
        }
        if (isPlainText) {
            return decodeBoundedPlainUtf8(rawBytes, maxOutputBytes);
        }
        return formatBinaryFallbackHex(rawBytes, maxOutputBytes);
    }

    private static String decodeBoundedPlainUtf8(byte[] rawBytes, int maxOutputBytes) {
        int len = Math.min(rawBytes.length, maxOutputBytes);
        if (len <= 0) {
            return "";
        }
        // Trim any incomplete trailing UTF-8 multi-byte sequence at the cut boundary.
        int end = len;
        if (end < rawBytes.length || (rawBytes[end - 1] & 0x80) != 0) {
            int back = 0;
            while (end - 1 - back >= 0 && back < 4 && (rawBytes[end - 1 - back] & 0xC0) == 0x80) {
                back++;
            }
            int leadIdx = end - 1 - back;
            if (leadIdx >= 0) {
                int lead = rawBytes[leadIdx] & 0xFF;
                int expected = 1;
                if ((lead & 0xE0) == 0xC0) expected = 2;
                else if ((lead & 0xF0) == 0xE0) expected = 3;
                else if ((lead & 0xF8) == 0xF0) expected = 4;
                if (expected > 1 && (end - leadIdx) < expected) {
                    end = leadIdx;
                }
            }
        }
        return new String(rawBytes, 0, end, StandardCharsets.UTF_8);
    }

    private static boolean looksLikePlainUtf8Text(byte[] data) {
        int checkLen = Math.min(data.length, 4096);
        int i = 0;
        while (i < checkLen) {
            int b = data[i] & 0xFF;
            if (b == 0) {
                return false;
            }
            if (b < 0x20) {
                if (b != '\n' && b != '\r' && b != '\t') {
                    return false;
                }
                i++;
            } else if (b < 0x80) {
                i++;
            } else if ((b & 0xE0) == 0xC0) {
                if (b < 0xC2) {
                    return false; // overlong 2-byte sequence
                }
                if (i + 2 > checkLen) {
                    if (data.length > checkLen) break;
                    return false;
                }
                if ((data[i + 1] & 0xC0) != 0x80) {
                    return false;
                }
                i += 2;
            } else if ((b & 0xF0) == 0xE0) {
                if (i + 3 > checkLen) {
                    if (data.length > checkLen) break;
                    return false;
                }
                int b1 = data[i + 1] & 0xFF;
                int b2 = data[i + 2] & 0xFF;
                if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80) {
                    return false;
                }
                if (b == 0xE0 && b1 < 0xA0) return false; // overlong 3-byte
                if (b == 0xED && b1 >= 0xA0) return false; // UTF-16 surrogates U+D800..U+DFFF
                i += 3;
            } else if ((b & 0xF8) == 0xF0) {
                if (b > 0xF4) {
                    return false; // > U+10FFFF
                }
                if (i + 4 > checkLen) {
                    if (data.length > checkLen) break;
                    return false;
                }
                int b1 = data[i + 1] & 0xFF;
                int b2 = data[i + 2] & 0xFF;
                int b3 = data[i + 3] & 0xFF;
                if ((b1 & 0xC0) != 0x80 || (b2 & 0xC0) != 0x80 || (b3 & 0xC0) != 0x80) {
                    return false;
                }
                if (b == 0xF0 && b1 < 0x90) return false; // overlong 4-byte
                if (b == 0xF4 && b1 > 0x8F) return false; // > U+10FFFF
                i += 4;
            } else {
                return false;
            }
        }
        return true;
    }

    private static String sanitizeProtoString(String s, int maxChars) {
        if (s == null || s.isEmpty() || maxChars <= 0) {
            return "";
        }
        StringBuilder out = new StringBuilder(Math.min(s.length(), maxChars));
        for (int i = 0; i < s.length() && out.length() < maxChars; i++) {
            char c = s.charAt(i);
            if (c == '\0') {
                continue;
            }
            if (c < 0x20 && c != '\t' && c != '\n' && c != '\r') {
                continue;
            }
            out.append(c);
        }
        return out.toString().trim();
    }

    private static String truncateUtf8Text(String text, int maxOutputBytes) {
        if (text == null || text.isEmpty() || maxOutputBytes <= 0) {
            return "";
        }
        byte[] bytes = text.getBytes(StandardCharsets.UTF_8);
        if (bytes.length <= maxOutputBytes) {
            return text;
        }
        int end = maxOutputBytes;
        while (end > 0 && (bytes[end] & 0xC0) == 0x80) {
            end--;
        }
        return new String(bytes, 0, end, StandardCharsets.UTF_8);
    }

    private static String formatBinaryFallbackHex(byte[] data, int maxOutputBytes) {
        StringBuilder sb = new StringBuilder();
        sb.append("[Binary exit trace: ").append(data.length)
                .append(" bytes, unable to decode protobuf tombstone]\n");
        int dumpLen = Math.min(data.length, 512);
        for (int off = 0; off < dumpLen; off += 16) {
            int rowLen = Math.min(16, dumpLen - off);
            StringBuilder line = new StringBuilder();
            line.append(String.format(Locale.US, "%04x: ", off));
            for (int j = 0; j < 16; j++) {
                if (j < rowLen) {
                    line.append(String.format(Locale.US, "%02x ", data[off + j] & 0xFF));
                } else {
                    line.append("   ");
                }
            }
            line.append(" |");
            for (int j = 0; j < rowLen; j++) {
                int c = data[off + j] & 0xFF;
                line.append((c >= 0x20 && c < 0x7F) ? (char) c : '.');
            }
            line.append("|\n");
            if (sb.length() + line.length() > maxOutputBytes) {
                break;
            }
            sb.append(line);
        }
        return truncateUtf8Text(sb.toString(), maxOutputBytes);
    }

    private static final class ProtoReader {
        final byte[] buf;
        int pos;
        final int limit;
        int stepsRemaining;
        boolean failed;
        boolean budgetExhausted;

        ProtoReader(byte[] buf, int off, int len, int maxSteps) {
            this.buf = buf;
            this.pos = off;
            this.limit = Math.min(buf.length, off + Math.max(0, len));
            this.stepsRemaining = maxSteps;
        }

        boolean hasMore() {
            if (failed || pos >= limit) {
                return false;
            }
            if (stepsRemaining <= 0) {
                budgetExhausted = true;
                return false;
            }
            return true;
        }

        long readVarint() {
            long result = 0L;
            int shift = 0;
            for (int count = 0; count < 10; count++) {
                if (pos >= limit) {
                    failed = true;
                    return 0L;
                }
                int b = buf[pos++] & 0xFF;
                if (count == 9) {
                    if ((b & 0x80) != 0 || b > 0x01) {
                        failed = true;
                        return 0L;
                    }
                }
                result |= (long) (b & 0x7F) << shift;
                if ((b & 0x80) == 0) {
                    return result;
                }
                shift += 7;
            }
            failed = true;
            return 0L;
        }

        int readLength() {
            long len = readVarint();
            if (failed || len < 0 || len > (limit - pos)) {
                failed = true;
                pos = limit;
                return -1;
            }
            return (int) len;
        }

        boolean skipField(int wireType) {
            if (failed || stepsRemaining <= 0) {
                failed = true;
                return false;
            }
            switch (wireType) {
                case 0:
                    readVarint();
                    return !failed;
                case 1:
                    if (limit - pos < 8) {
                        failed = true;
                        pos = limit;
                        return false;
                    }
                    pos += 8;
                    return true;
                case 2: {
                    int len = readLength();
                    if (len < 0) {
                        return false;
                    }
                    pos += len;
                    return true;
                }
                case 5:
                    if (limit - pos < 4) {
                        failed = true;
                        pos = limit;
                        return false;
                    }
                    pos += 4;
                    return true;
                default:
                    failed = true;
                    pos = limit;
                    return false;
            }
        }

        String readUtf8String(int len) {
            if (failed || len < 0 || len > limit - pos) {
                failed = true;
                pos = limit;
                return null;
            }
            String s = new String(buf, pos, len, StandardCharsets.UTF_8);
            pos += len;
            return s;
        }
    }

    private static final class TombstoneSignal {
        int number;
        String name = "";
        int code;
        String codeName = "";
        boolean hasFaultAddress;
        long faultAddress;
    }

    private static final class TombstoneRegister {
        String name = "";
        long u64;
    }

    private static final class TombstoneFrame {
        long relPc;
        long pc;
        String functionName = "";
        long functionOffset;
        String fileName = "";
        long fileMapOffset;
        String buildId = "";
    }

    private static final class TombstoneThread {
        int id;
        String name = "";
        final List<TombstoneRegister> registers = new ArrayList<>();
        final List<TombstoneFrame> backtrace = new ArrayList<>();
    }

    private static final class TombstoneData {
        String buildFingerprint = "";
        String revision = "";
        int abi = -1;
        int pid;
        int tid;
        int uid = -1;
        String selinuxLabel = "";
        final List<String> commandLine = new ArrayList<>();
        TombstoneSignal signalInfo;
        String abortMessage = "";
        final List<String> causes = new ArrayList<>();
        TombstoneThread crashingThread;
        final List<TombstoneThread> threads = new ArrayList<>();
        String timestamp = "";
        boolean anyKnownField;
        boolean rootTruncated;
    }

    private static String tombstoneAbiName(int abi) {
        switch (abi) {
            case 0: return "arm";
            case 1: return "arm64";
            case 2: return "x86";
            case 3: return "x86_64";
            case 4: return "riscv64";
            default: return "abi(" + abi + ")";
        }
    }

    private static TombstoneSignal parseTombstoneSignal(byte[] buf, int off, int len, int[] budget) {
        TombstoneSignal sig = new TombstoneSignal();
        ProtoReader r = new ProtoReader(buf, off, len, budget[0]);
        while (r.hasMore()) {
            r.stepsRemaining--;
            long tag = r.readVarint();
            if (r.failed || tag <= 0) break;
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 7);
            if (field == 1 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) sig.number = (int) v;
            } else if (field == 2 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) break;
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) sig.name = sanitizeProtoString(s, 64);
            } else if (field == 3 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) sig.code = (int) v;
            } else if (field == 4 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) break;
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) sig.codeName = sanitizeProtoString(s, 64);
            } else if (field == 8 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) sig.hasFaultAddress = (v != 0);
            } else if (field == 9 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) sig.faultAddress = v;
            } else {
                if (!r.skipField(wire)) break;
            }
        }
        budget[0] = r.stepsRemaining;
        return sig;
    }

    private static String parseTombstoneCause(byte[] buf, int off, int len, int[] budget) {
        String cause = "";
        ProtoReader r = new ProtoReader(buf, off, len, budget[0]);
        while (r.hasMore()) {
            r.stepsRemaining--;
            long tag = r.readVarint();
            if (r.failed || tag <= 0) break;
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 7);
            if (field == 1 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) break;
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) cause = sanitizeProtoString(s, 512);
            } else {
                if (!r.skipField(wire)) break;
            }
        }
        budget[0] = r.stepsRemaining;
        return cause;
    }

    private static TombstoneRegister parseTombstoneRegister(byte[] buf, int off, int len, int[] budget) {
        TombstoneRegister reg = new TombstoneRegister();
        ProtoReader r = new ProtoReader(buf, off, len, budget[0]);
        while (r.hasMore()) {
            r.stepsRemaining--;
            long tag = r.readVarint();
            if (r.failed || tag <= 0) break;
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 7);
            if (field == 1 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) break;
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) reg.name = sanitizeProtoString(s, 32);
            } else if (field == 2 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) reg.u64 = v;
            } else {
                if (!r.skipField(wire)) break;
            }
        }
        budget[0] = r.stepsRemaining;
        return reg;
    }

    private static TombstoneFrame parseTombstoneFrame(byte[] buf, int off, int len, int[] budget) {
        TombstoneFrame f = new TombstoneFrame();
        ProtoReader r = new ProtoReader(buf, off, len, budget[0]);
        while (r.hasMore()) {
            r.stepsRemaining--;
            long tag = r.readVarint();
            if (r.failed || tag <= 0) break;
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 7);
            if (field == 1 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) f.relPc = v;
            } else if (field == 2 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) f.pc = v;
            } else if (field == 4 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) break;
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) f.functionName = sanitizeProtoString(s, 256);
            } else if (field == 5 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) f.functionOffset = v;
            } else if (field == 6 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) break;
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) f.fileName = sanitizeProtoString(s, 256);
            } else if (field == 7 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) f.fileMapOffset = v;
            } else if (field == 8 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) break;
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) f.buildId = sanitizeProtoString(s, 128);
            } else {
                if (!r.skipField(wire)) break;
            }
        }
        budget[0] = r.stepsRemaining;
        return f;
    }

    private static TombstoneThread parseTombstoneThread(
            byte[] buf, int off, int len, int mapKey, boolean parseRegisters, int[] budget) {
        TombstoneThread th = new TombstoneThread();
        th.id = mapKey;
        ProtoReader r = new ProtoReader(buf, off, len, budget[0]);
        while (r.hasMore()) {
            r.stepsRemaining--;
            long tag = r.readVarint();
            if (r.failed || tag <= 0) break;
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 7);
            if (field == 1 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) th.id = (int) v;
            } else if (field == 2 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) break;
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) th.name = sanitizeProtoString(s, 128);
            } else if (field == 3 && wire == 2) {
                int mlen = r.readLength();
                if (mlen < 0) break;
                if (parseRegisters && th.registers.size() < 128) {
                    int[] sub = new int[] { r.stepsRemaining };
                    th.registers.add(parseTombstoneRegister(buf, r.pos, mlen, sub));
                    r.stepsRemaining = sub[0];
                }
                r.pos += mlen;
            } else if (field == 4 && wire == 2) {
                int mlen = r.readLength();
                if (mlen < 0) break;
                if (th.backtrace.size() < 256) {
                    int[] sub = new int[] { r.stepsRemaining };
                    th.backtrace.add(parseTombstoneFrame(buf, r.pos, mlen, sub));
                    r.stepsRemaining = sub[0];
                }
                r.pos += mlen;
            } else {
                if (!r.skipField(wire)) break;
            }
        }
        budget[0] = r.stepsRemaining;
        return th;
    }

    private static void parseTombstoneThreadMapEntry(
            byte[] buf, int off, int len, TombstoneData td, int[] budget) {
        int key = 0;
        int valOff = -1;
        int valLen = 0;
        ProtoReader r = new ProtoReader(buf, off, len, budget[0]);
        while (r.hasMore()) {
            r.stepsRemaining--;
            long tag = r.readVarint();
            if (r.failed || tag <= 0) break;
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 7);
            if (field == 1 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) key = (int) v;
            } else if (field == 2 && wire == 2) {
                int mlen = r.readLength();
                if (mlen < 0) break;
                valOff = r.pos;
                valLen = mlen;
                r.pos += mlen;
            } else {
                if (!r.skipField(wire)) break;
            }
        }
        budget[0] = r.stepsRemaining;
        if (valOff < 0) {
            return;
        }
        boolean isCrashing = (td.tid != 0 && key == td.tid);
        if (isCrashing) {
            // Always parse crashing thread with a dedicated register/backtrace budget even if >=128 threads seen.
            int[] crashBudget = new int[] { Math.max(budget[0], 20_000) };
            TombstoneThread th = parseTombstoneThread(buf, valOff, valLen, key, true, crashBudget);
            if (th != null) {
                td.crashingThread = th;
                td.anyKnownField = true;
            }
        } else if (td.threads.size() < 128) {
            // Skip registers on non-crashing threads when tid is already known (AOSP field 6 < field 16).
            boolean parseRegs = (td.tid == 0);
            TombstoneThread th = parseTombstoneThread(buf, valOff, valLen, key, parseRegs, budget);
            if (th != null) {
                td.threads.add(th);
                td.anyKnownField = true;
            }
        }
    }

    private static void appendFormattedFrame(StringBuilder sb, int index, TombstoneFrame f) {
        sb.append(String.format(Locale.US, "    #%02d pc %016x  ", index, f.relPc));
        if (f.fileName != null && !f.fileName.isEmpty()) {
            sb.append(f.fileName);
        } else {
            sb.append("<anonymous>");
        }
        if (f.functionName != null && !f.functionName.isEmpty()) {
            sb.append(" (").append(f.functionName);
            if (f.functionOffset != 0) {
                sb.append('+').append(f.functionOffset);
            }
            sb.append(')');
        }
        if (f.buildId != null && !f.buildId.isEmpty()) {
            sb.append(" (BuildId: ").append(f.buildId).append(')');
        }
        sb.append('\n');
    }

    private static int scanRootTid(byte[] rawBytes) {
        ProtoReader r = new ProtoReader(rawBytes, 0, rawBytes.length, 50_000);
        int tid = 0;
        while (r.hasMore()) {
            r.stepsRemaining--;
            long tag = r.readVarint();
            if (r.failed || tag <= 0) break;
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 7);
            if (field == 6 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) {
                    tid = (int) v;
                }
            } else {
                if (!r.skipField(wire)) break;
            }
        }
        return tid;
    }

    private static String decodeTombstoneProtobuf(byte[] rawBytes, int maxOutputBytes) {
        TombstoneData td = new TombstoneData();
        // R3: Pre-scan root field 6 (tid) so out-of-order field 16 (threads) before field 6 still retains crashingThread.
        td.tid = scanRootTid(rawBytes);
        int[] budget = new int[] { 100_000 };
        ProtoReader r = new ProtoReader(rawBytes, 0, rawBytes.length, budget[0]);
        int cmdlineChars = 0;
        int causesChars = 0;
        while (r.hasMore()) {
            r.stepsRemaining--;
            long tag = r.readVarint();
            if (r.failed || tag <= 0) {
                td.rootTruncated = true;
                break;
            }
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 7);
            if (field == 1 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) {
                    td.abi = (int) v;
                    td.anyKnownField = true;
                }
            } else if (field == 2 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) { td.rootTruncated = true; break; }
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) {
                    td.buildFingerprint = sanitizeProtoString(s, 256);
                    td.anyKnownField = true;
                }
            } else if (field == 3 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) { td.rootTruncated = true; break; }
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) {
                    td.revision = sanitizeProtoString(s, 128);
                    td.anyKnownField = true;
                }
            } else if (field == 4 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) { td.rootTruncated = true; break; }
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) {
                    td.timestamp = sanitizeProtoString(s, 128);
                    td.anyKnownField = true;
                }
            } else if (field == 5 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) {
                    td.pid = (int) v;
                    td.anyKnownField = true;
                }
            } else if (field == 6 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) {
                    td.tid = (int) v;
                    td.anyKnownField = true;
                }
            } else if (field == 7 && wire == 0) {
                long v = r.readVarint();
                if (!r.failed) {
                    td.uid = (int) v;
                    td.anyKnownField = true;
                }
            } else if (field == 8 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) { td.rootTruncated = true; break; }
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) {
                    td.selinuxLabel = sanitizeProtoString(s, 256);
                    td.anyKnownField = true;
                }
            } else if (field == 9 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) { td.rootTruncated = true; break; }
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) {
                    String clean = sanitizeProtoString(s, 256);
                    if (!clean.isEmpty() && td.commandLine.size() < 32 && cmdlineChars + clean.length() <= 1024) {
                        td.commandLine.add(clean);
                        cmdlineChars += clean.length();
                    }
                    td.anyKnownField = true;
                }
            } else if (field == 10 && wire == 2) {
                int mlen = r.readLength();
                if (mlen < 0) { td.rootTruncated = true; break; }
                int[] sub = new int[] { r.stepsRemaining };
                td.signalInfo = parseTombstoneSignal(rawBytes, r.pos, mlen, sub);
                r.stepsRemaining = sub[0];
                r.pos += mlen;
                td.anyKnownField = true;
            } else if (field == 14 && wire == 2) {
                int slen = r.readLength();
                if (slen < 0) { td.rootTruncated = true; break; }
                String s = r.readUtf8String(slen);
                if (!r.failed && s != null) {
                    td.abortMessage = sanitizeProtoString(s, 1024);
                    td.anyKnownField = true;
                }
            } else if (field == 15 && wire == 2) {
                int mlen = r.readLength();
                if (mlen < 0) { td.rootTruncated = true; break; }
                int[] sub = new int[] { r.stepsRemaining };
                String c = parseTombstoneCause(rawBytes, r.pos, mlen, sub);
                r.stepsRemaining = sub[0];
                if (c != null && !c.isEmpty() && td.causes.size() < 16 && causesChars + c.length() <= 2048) {
                    td.causes.add(c);
                    causesChars += c.length();
                }
                r.pos += mlen;
                td.anyKnownField = true;
            } else if (field == 16 && wire == 2) {
                int mlen = r.readLength();
                if (mlen < 0) { td.rootTruncated = true; break; }
                int[] sub = new int[] { r.stepsRemaining };
                parseTombstoneThreadMapEntry(rawBytes, r.pos, mlen, td, sub);
                r.stepsRemaining = sub[0];
                r.pos += mlen;
            } else {
                // Skip field 17 (memory_mappings), field 18 (log_buffers), and any unknown fields cleanly.
                if (!r.skipField(wire)) {
                    td.rootTruncated = true;
                    break;
                }
            }
        }
        if (r.failed || r.budgetExhausted) {
            td.rootTruncated = true;
        }

        if (!td.anyKnownField
                || (td.pid == 0 && td.tid == 0 && td.signalInfo == null
                    && td.crashingThread == null && td.threads.isEmpty()
                    && td.abortMessage.isEmpty() && td.causes.isEmpty()
                    && td.commandLine.isEmpty())) {
            return null;
        }

        StringBuilder sb = new StringBuilder(Math.min(maxOutputBytes, 16384));
        sb.append("*** *** *** *** *** *** *** *** *** *** *** *** *** *** *** ***\n");
        if (!td.buildFingerprint.isEmpty()) {
            sb.append("Build fingerprint: '").append(td.buildFingerprint).append("'\n");
        }
        if (!td.revision.isEmpty()) {
            sb.append("Revision: '").append(td.revision).append("'\n");
        }
        if (td.abi >= 0) {
            sb.append("ABI: '").append(tombstoneAbiName(td.abi)).append("'\n");
        }
        if (!td.timestamp.isEmpty()) {
            sb.append("Timestamp: ").append(td.timestamp).append('\n');
        }
        String processName = !td.commandLine.isEmpty() ? td.commandLine.get(0) : "";
        sb.append("pid: ").append(td.pid).append(", tid: ").append(td.tid);
        if (td.uid >= 0) {
            sb.append(", uid: ").append(td.uid);
        }
        if (!processName.isEmpty()) {
            sb.append(", process: ").append(processName);
        }
        sb.append('\n');
        if (!td.selinuxLabel.isEmpty()) {
            sb.append("SELinux: ").append(td.selinuxLabel).append('\n');
        }
        if (!td.commandLine.isEmpty()) {
            sb.append("Cmdline:");
            for (String arg : td.commandLine) {
                sb.append(' ').append(arg);
            }
            sb.append('\n');
        }
        if (td.signalInfo != null) {
            TombstoneSignal s = td.signalInfo;
            sb.append("signal ").append(s.number)
                    .append(" (").append(s.name).append("), code ").append(s.code)
                    .append(" (").append(s.codeName).append("), fault addr ");
            if (s.hasFaultAddress) {
                sb.append(String.format(Locale.US, "0x%016x", s.faultAddress));
            } else {
                sb.append("--------");
            }
            sb.append('\n');
        }
        if (!td.abortMessage.isEmpty()) {
            sb.append("Abort message: '").append(td.abortMessage).append("'\n");
        }
        for (String c : td.causes) {
            sb.append("Cause: ").append(c).append('\n');
        }

        // Emit crashing thread (id == tid) FIRST with registers and full backtrace.
        TombstoneThread crashing = td.crashingThread;
        if (crashing == null && td.tid != 0) {
            for (TombstoneThread th : td.threads) {
                if (th.id == td.tid) {
                    crashing = th;
                    break;
                }
            }
        }
        if (crashing != null) {
            sb.append("\n--- Crashing Thread: tid=").append(crashing.id)
                    .append(" name=").append(crashing.name).append(" ---\n");
            if (!crashing.registers.isEmpty()) {
                for (int i = 0; i < crashing.registers.size(); i++) {
                    TombstoneRegister reg = crashing.registers.get(i);
                    sb.append(String.format(Locale.US, "    %-4s %016x", reg.name, reg.u64));
                    if ((i + 1) % 4 == 0 || i == crashing.registers.size() - 1) {
                        sb.append('\n');
                    }
                }
            }
            sb.append("backtrace:\n");
            for (int i = 0; i < crashing.backtrace.size(); i++) {
                appendFormattedFrame(sb, i, crashing.backtrace.get(i));
            }
        } else if (rawBytes.length >= MAX_RAW_TRACE_BYTES || td.rootTruncated) {
            sb.append("\n[... raw trace truncated at ").append(rawBytes.length)
                    .append(" bytes; crashing thread or trailing fields omitted ...]\n");
        }

        // Emit remaining threads concisely (backtraces only, skipping huge memory dumps).
        boolean truncated = false;
        int reserveTail = 80;
        for (TombstoneThread th : td.threads) {
            if (th == crashing) continue;
            StringBuilder thBuf = new StringBuilder();
            thBuf.append("\n--- Thread: tid=").append(th.id)
                    .append(" name=").append(th.name).append(" ---\n");
            for (int i = 0; i < th.backtrace.size(); i++) {
                appendFormattedFrame(thBuf, i, th.backtrace.get(i));
            }
            if (sb.length() + thBuf.length() + reserveTail > maxOutputBytes) {
                truncated = true;
                break;
            }
            sb.append(thBuf);
        }
        if (truncated) {
            sb.append("\n... [remaining threads omitted due to size limit] ...\n");
        } else if (crashing != null && (td.rootTruncated || rawBytes.length >= MAX_RAW_TRACE_BYTES)) {
            sb.append("\n[... trace decode incomplete/truncated at ").append(rawBytes.length)
                    .append(" bytes; some trailing fields/threads may be omitted ...]\n");
        }
        return truncateUtf8Text(sb.toString(), maxOutputBytes);
    }

    @SuppressWarnings("deprecation")
    private static String readAppVersion(Context ctx) {
        try {
            PackageManager pm = ctx.getPackageManager();
            PackageInfo pi = pm.getPackageInfo(ctx.getPackageName(), 0);
            long code = (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) ? pi.getLongVersionCode() : pi.versionCode;
            return (pi.versionName != null ? pi.versionName : "?") + " (" + code + ")";
        } catch (Throwable t) {
            return "unknown";
        }
    }

    private static String readMemorySummary(Context ctx) {
        try {
            ActivityManager am = (ActivityManager) ctx.getSystemService(Context.ACTIVITY_SERVICE);
            if (am != null) {
                ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
                am.getMemoryInfo(mi);
                long availMb = mi.availMem / (1024L * 1024L);
                long totalMb = mi.totalMem / (1024L * 1024L);
                return availMb + " MB free / " + totalMb + " MB total (lowMemory=" + mi.lowMemory + ")";
            }
        } catch (Throwable ignored) {
        }
        return "unknown";
    }

    private static File findNewestTxtRecursive(File dir) {
        if (dir == null || !dir.isDirectory()) {
            return null;
        }
        File[] children = dir.listFiles();
        if (children == null) {
            return null;
        }
        File newest = null;
        for (File child : children) {
            if (child.isDirectory()) {
                File sub = findNewestTxtRecursive(child);
                if (sub != null && (newest == null || sub.lastModified() > newest.lastModified())) {
                    newest = sub;
                }
            } else if (child.isFile() && child.getName().endsWith(".txt")) {
                if (newest == null || child.lastModified() > newest.lastModified()) {
                    newest = child;
                }
            }
        }
        return newest;
    }

    private static String readTailUtf8(File file, int maxBytes) {
        if (file == null || !file.isFile() || maxBytes <= 0) {
            return "";
        }
        try (RandomAccessFile raf = new RandomAccessFile(file, "r")) {
            long len = raf.length();
            long start = Math.max(0L, len - maxBytes);
            int toRead = (int) (len - start);
            byte[] buf = new byte[toRead];
            raf.seek(start);
            raf.readFully(buf);
            String text = new String(buf, StandardCharsets.UTF_8);
            if (start > 0L) {
                int nl = text.indexOf('\n');
                if (nl >= 0 && nl + 1 < text.length()) {
                    text = "[... truncated ...]\n" + text.substring(nl + 1);
                }
            }
            return text;
        } catch (IOException e) {
            return "(failed to read: " + e.getMessage() + ")";
        }
    }

    private static void writeUtf8File(File file, String content) throws IOException {
        try (FileOutputStream fos = new FileOutputStream(file, false)) {
            fos.write(content.getBytes(StandardCharsets.UTF_8));
            fos.flush();
        }
    }

    private static void pruneOldReports(File dir) {
        File[] files = dir.listFiles((d, name) -> name.startsWith("tome4-log-") && name.endsWith(".txt"));
        if (files == null || files.length <= MAX_RETAINED_LOGS) {
            return;
        }
        Arrays.sort(files, Comparator.comparingLong(File::lastModified).reversed());
        for (int i = MAX_RETAINED_LOGS; i < files.length; i++) {
            //noinspection ResultOfMethodCallIgnored
            files[i].delete();
        }
    }

    private static String formatTimestamp(long millis) {
        return new SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(new Date(millis));
    }

    private static String firstLine(String s) {
        if (s == null) {
            return "";
        }
        int idx = s.indexOf('\n');
        return (idx >= 0) ? s.substring(0, idx) : s;
    }

    // -------------------------------------------------------------------------
    // Batch 48: SAF Save Archive Import (Two-Phase Staging + Persistent TX + Rollback)
    // -------------------------------------------------------------------------

    enum ImportState { NONE, PREVIEW, PENDING, RECOVERY }

    /** Immutable UI snapshot. Keep the object for confirmation or withdrawal, never just the phase. */
    static final class ImportReview {
        final ImportState state;
        final String transactionId;
        final boolean isRollback;
        final int fileCount;
        final List<String> incomingRoots;
        final List<String> replacedRoots;
        final List<String> preservedRoots;
        final SaveRoster current;
        final SaveRoster incoming;
        private final String fingerprint;

        private ImportReview(File root, File dir, ImportState state, String id, boolean rollback,
                int count, List<String> roots, String fingerprint) {
            this.state = state;
            transactionId = id;
            isRollback = rollback;
            fileCount = count;
            this.fingerprint = fingerprint;
            incomingRoots = Collections.unmodifiableList(roots);
            List<String> replaced = new ArrayList<>();
            List<String> preserved = new ArrayList<>();
            for (String name : SAVE_ARCHIVE_WHITELIST) {
                (rollback || roots.contains(name) ? replaced : preserved).add(name);
            }
            replacedRoots = Collections.unmodifiableList(replaced);
            preservedRoots = Collections.unmodifiableList(preserved);
            current = SaveRoster.read(root, MAX_IMPORT_FILES);
            incoming = SaveRoster.read(dir, MAX_IMPORT_FILES);
        }

        SaveRoster afterRestart() {
            return replacedRoots.contains("tome/save") ? incoming : current;
        }
    }

    private static boolean present(File file) {
        return !Files.notExists(file.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS);
    }

    private static File dataRoot(File filesDir) {
        return new File(java.util.Objects.requireNonNull(filesDir), ".t-engine/4.0");
    }

    private static boolean recoveryRequired(File root) {
        return startupImportState == StartupImportState.BLOCKED || startupImportState == StartupImportState.APPLYING
                || present(new File(root, IMPORT_TX_FILE));
    }

    private static boolean hasPending(File root) {
        return present(new File(root, PENDING_IMPORT_DIR)) || present(new File(root, PENDING_IMPORT_OLD_DIR));
    }

    // Cheap presence check for menus. A damaged marker still reserves the slot.
    static synchronized ImportState importState(File filesDir) {
        File root = dataRoot(filesDir);
        if (recoveryRequired(root)) return ImportState.RECOVERY;
        if (hasPending(root)) return ImportState.PENDING;
        return present(new File(root, IMPORT_PREVIEW_DIR)) ? ImportState.PREVIEW : ImportState.NONE;
    }

    private static void requireReviewAccess(File filesDir) throws IOException {
        if (recoveryRequired(dataRoot(filesDir))
                || present(new File(new File(filesDir, BACKUPS_SUBDIR), IMPORT_UNCONFIRMED_MARKER))) {
            throw new IOException("Finish startup recovery first");
        }
    }

    static synchronized ImportStageResult previewImport(File filesDir, InputStream stream) throws IOException {
        requireEmptySlot(filesDir);
        return prepareArchive(dataRoot(filesDir), stream, false, MAX_IMPORT_FILES, MAX_IMPORT_BYTES,
                MAX_IMPORT_COMPRESSED_BYTES, true);
    }

    static synchronized ImportStageResult previewRollback(File filesDir) throws IOException {
        requireEmptySlot(filesDir);
        return prepareRollback(filesDir, true);
    }

    private static void requireEmptySlot(File filesDir) throws IOException {
        requireReviewAccess(filesDir);
        if (importState(filesDir) != ImportState.NONE) throw new IOException("Review the existing task first");
    }

    static synchronized ImportReview reviewImport(File filesDir) throws IOException {
        return reviewImport(filesDir, false);
    }

    private static void requireGateRollback(File filesDir) throws IOException {
        if (recoveryRequired(dataRoot(filesDir))
                || !new File(new File(filesDir, BACKUPS_SUBDIR), IMPORT_UNCONFIRMED_MARKER).isFile()) {
            throw new IOException("No active rollback gate");
        }
    }

    static synchronized void continueFromRollbackGate(File filesDir) throws IOException {
        requireGateRollback(filesDir);
        if (importState(filesDir) != ImportState.NONE || !confirmHealthyStartup(filesDir)) {
            throw new IOException("Cannot leave rollback gate");
        }
    }

    static synchronized ImportStageResult previewGateRollback(File filesDir) throws IOException {
        requireGateRollback(filesDir);
        if (importState(filesDir) != ImportState.NONE) throw new IOException("Import slot occupied");
        return prepareRollback(filesDir, true);
    }

    static synchronized ImportReview reviewImport(File filesDir, boolean gate) throws IOException {
        if (gate) requireGateRollback(filesDir);
        else requireReviewAccess(filesDir);
        File root = dataRoot(filesDir);
        ImportState state = importState(filesDir);
        if (state != ImportState.PENDING && state != ImportState.PREVIEW) throw new IOException("No import task");
        File dir = taskDirectory(root, state);
        ValidatedImport task = new ValidatedImport(filesDir, dir);
        if (gate && !task.rollback) throw new IOException("Expected a rollback");
        if (state == ImportState.PREVIEW && !task.id.startsWith(PREVIEW_PREFIX)) {
            throw new IOException("Unknown preview");
        }
        return new ImportReview(root, dir, state, task.id, task.rollback, task.count,
                task.clear ? Collections.emptyList() : task.roots, task.fingerprint);
    }

    private static final String REVIEW_PREFIX = "review-v1-";
    // A leftover preview cannot be confirmed by a later process even if startup cleanup fails.
    private static final String PREVIEW_PREFIX = REVIEW_PREFIX + UUID.randomUUID() + "-";

    private static final class InvalidTask extends IOException {
        InvalidTask(String message) { super(message); }
    }

    // Review, publication, withdrawal and startup must agree on the exact same valid tree.
    private static final class ValidatedImport {
        final String id;
        final boolean rollback;
        final boolean clear;
        final int count;
        final List<String> roots;
        final String fingerprint;

        ValidatedImport(File filesDir, File dir) throws IOException {
            File marker = new File(dir, READY_MARKER_NAME);
            if (!attributes(dir).isDirectory()) {
                throw new InvalidTask("Invalid task path");
            }
            Properties p = readImportProperties(marker);
            if (p == null) throw new InvalidTask("Missing or invalid import marker");
            if (ambiguousScope(p)) throw new IOException("Ambiguous import marker");
            id = p.getProperty("transaction_id", "").trim();
            Boolean rb = parseStrictBoolean(p.getProperty("rollback"));
            Boolean clearAll = parseStrictBoolean(p.getProperty("clear_all"));
            Integer files = parseNonNegativeInt(p.getProperty("file_count"));
            roots = parseWhitelistRoots(p.getProperty("roots"));
            if (id.isEmpty() || rb == null || clearAll == null || files == null
                    || files > MAX_IMPORT_FILES || roots == null || roots.isEmpty()) {
                throw new InvalidTask("Incomplete .ready metadata");
            }
            rollback = rb;
            clear = clearAll;
            count = files;
            if (clear ? !rollback || count != 0 || !validEmptyBackup(filesDir) : count == 0) {
                throw new InvalidTask("Inconsistent import task");
            }
            // Legacy tasks also need a successful payload read before live directories can move.
            fingerprint = taskFingerprint(dir, p, clear ? Collections.emptySet() : new HashSet<>(roots), count);
            if (id.startsWith(REVIEW_PREFIX) && !id.endsWith("." + fingerprint)) {
                throw new InvalidTask("Import contents changed");
            }
        }
    }

    private static boolean validEmptyBackup(File filesDir) throws IOException {
        File backups = new File(filesDir, BACKUPS_SUBDIR);
        BasicFileAttributes empty = attributesIfPresent(new File(backups, BACKUP_EMPTY_NAME));
        return empty != null && empty.isRegularFile() && attributesIfPresent(new File(backups, BACKUP_ZIP_NAME)) == null;
    }

    private static File taskDirectory(File root, ImportState state) {
        if (state == ImportState.PREVIEW) return new File(root, IMPORT_PREVIEW_DIR);
        File pending = new File(root, PENDING_IMPORT_DIR);
        return present(pending) ? pending : new File(root, PENDING_IMPORT_OLD_DIR);
    }

    private static void checkMatch(File filesDir, ImportReview expected, ImportState state) throws IOException {
        checkMatch(filesDir, expected, state, false);
    }

    private static void checkMatch(File filesDir, ImportReview expected, ImportState state, boolean gate)
            throws IOException {
        if (expected == null || expected.state != state) throw new IOException("Wrong task phase");
        if (gate) {
            requireGateRollback(filesDir);
            if (!expected.isRollback) throw new IOException("Expected a rollback");
        } else requireReviewAccess(filesDir);
        if (importState(filesDir) != state) throw new IOException("Import phase changed");
        ValidatedImport actual = new ValidatedImport(filesDir, taskDirectory(dataRoot(filesDir), state));
        if (!actual.id.equals(expected.transactionId) || !actual.fingerprint.equals(expected.fingerprint)) {
            throw new IOException("Import task changed");
        }
    }

    static synchronized void finishGatePreview(File filesDir, ImportReview preview, boolean confirm)
            throws IOException {
        checkMatch(filesDir, preview, ImportState.PREVIEW, true);
        File root = dataRoot(filesDir);
        if (confirm) publishStagingToPending(root, new File(root, IMPORT_PREVIEW_DIR));
        else retireTask(root, ImportState.PREVIEW);
    }

    static synchronized void verifyPending(File filesDir, ImportReview pending) throws IOException {
        checkMatch(filesDir, pending, ImportState.PENDING);
    }

    static synchronized void confirmImport(File filesDir, ImportReview preview) throws IOException {
        checkMatch(filesDir, preview, ImportState.PREVIEW);
        File root = dataRoot(filesDir);
        publishStagingToPending(root, new File(root, IMPORT_PREVIEW_DIR));
    }

    static synchronized void discardPreview(File filesDir, ImportReview preview) throws IOException {
        checkMatch(filesDir, preview, ImportState.PREVIEW);
        retireTask(dataRoot(filesDir), ImportState.PREVIEW);
    }

    static synchronized void undoPendingImport(File filesDir, ImportReview pending) throws IOException {
        checkMatch(filesDir, pending, ImportState.PENDING);
        File root = dataRoot(filesDir);
        if (present(new File(root, PENDING_IMPORT_DIR)) && present(new File(root, PENDING_IMPORT_OLD_DIR))) {
            throw new IOException("Interrupted publish requires startup recovery");
        }
        retireTask(root, ImportState.PENDING);
    }

    private static void retireTask(File root, ImportState state) throws IOException {
        File retired = new File(root, IMPORT_RETIRED_DIR);
        if (!deleteRecursivelyStrict(retired)) throw new IOException("Cannot clear retired task");
        // The rename commits withdrawal. Interrupted garbage collection cannot recreate a pending task.
        Files.move(taskDirectory(root, state).toPath(), retired.toPath(), StandardCopyOption.ATOMIC_MOVE);
        deleteRecursively(retired);
    }

    // Bind the reviewed scope and payload to the existing transaction ID without changing ZIP layout.
    private static String taskFingerprint(File dir, Properties p, Set<String> roots, int count) throws IOException {
        java.security.MessageDigest hash;
        try {
            hash = java.security.MessageDigest.getInstance("SHA-256");
        } catch (java.security.NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
        for (String key : Arrays.asList("rollback", "clear_all", "file_count", "roots")) {
            hash.update(p.getProperty(key).getBytes(StandardCharsets.UTF_8));
            hash.update((byte) 0);
        }
        List<String> paths = collectPendingFiles(dir, roots, count);
        Collections.sort(paths);
        byte[] buf = new byte[32768];
        long remaining = MAX_IMPORT_BYTES;
        for (String path : paths) {
            File file = new File(dir, path);
            long size = attributes(file).size();
            hash.update(path.getBytes(StandardCharsets.UTF_8));
            hash.update((byte) 0);
            hash.update(java.nio.ByteBuffer.allocate(8).putLong(size).array());
            try (InputStream in = new FileInputStream(file)) {
                int n;
                while ((n = in.read(buf)) != -1) {
                    remaining -= n;
                    size -= n;
                    if (remaining < 0) throw new InvalidTask("Staged data exceeds bounds");
                    hash.update(buf, 0, n);
                }
                if (size != 0) throw new IOException("Staged file changed during read");
            }
        }
        return java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(hash.digest());
    }

    private static void finishStage(File root, File staging, Properties props, boolean preview) throws IOException {
        if (preview) {
            Set<String> roots = Boolean.parseBoolean(props.getProperty("clear_all"))
                    ? Collections.emptySet() : new HashSet<>(parseWhitelistRoots(props.getProperty("roots")));
            int count = Integer.parseInt(props.getProperty("file_count"));
            props.setProperty("transaction_id", PREVIEW_PREFIX + props.getProperty("transaction_id")
                    + "." + taskFingerprint(staging, props, roots, count));
        }
        writePropertiesAtomic(staging, new File(staging, READY_MARKER_NAME), props);
        if (preview) {
            File dest = new File(root, IMPORT_PREVIEW_DIR);
            if (hasPending(root) || present(dest) || recoveryRequired(root)) throw new IOException("Task exists");
            Files.move(staging.toPath(), dest.toPath(), StandardCopyOption.ATOMIC_MOVE);
        } else {
            publishStagingToPending(root, staging);
        }
    }

    /**
     * Validates and extracts a save ZIP stream into {@code <dataRootDir>/.pending-import}
     * without touching live save files. Uses bounded copy to a private temp file and
     * {@link ZipFile} to validate the full central directory / EOCD (rejecting truncated ZIPs),
     * enforces unified entry & byte budgets across all entries (including ignored ones),
     * detects duplicate/file-vs-dir path collisions, and publishes atomically preserving
     * any previous pending import on failure.
     */
    public static ImportStageResult stageSavesArchiveImport(
            File dataRootDir, InputStream zipStream, boolean isRollback) {
        return stageSavesArchiveImport(
                dataRootDir, zipStream, isRollback, MAX_IMPORT_FILES, MAX_IMPORT_BYTES, MAX_IMPORT_COMPRESSED_BYTES);
    }

    static ImportStageResult stageSavesArchiveImport(
            File dataRootDir, InputStream zipStream, boolean isRollback, int maxEntries, long maxBytes) {
        return stageSavesArchiveImport(
                dataRootDir, zipStream, isRollback, maxEntries, maxBytes,
                Math.max(MAX_IMPORT_COMPRESSED_BYTES, maxBytes + 16L * 1024L * 1024L));
    }

    static ImportStageResult stageSavesArchiveImport(
            File dataRootDir, InputStream zipStream, boolean isRollback,
            int maxEntries, long maxBytes, long maxCompressedBytes) {
        synchronized (STARTUP_IMPORT_LOCK) {
            return prepareArchive(dataRootDir, zipStream, isRollback, maxEntries, maxBytes, maxCompressedBytes, false);
        }
    }

    private static ImportStageResult prepareArchive(File dataRootDir, InputStream zipStream, boolean isRollback,
            int maxEntries, long maxBytes, long maxCompressedBytes, boolean preview) {
        if (dataRootDir == null || zipStream == null) {
            return new ImportStageResult(ImportStatus.IO_ERROR, 0, 0L, isRollback, "Missing root or stream");
        }
        // B1/N290: Refuse staging any new import while an unfinalized transaction log exists.
        if (recoveryRequired(dataRootDir) || present(new File(dataRootDir, IMPORT_PREVIEW_DIR))) {
            return new ImportStageResult(
                    ImportStatus.IO_ERROR, 0, 0L, isRollback,
                    "An existing import or recovery must be resolved first");
        }
        if (!ensureDir(dataRootDir)) {
            return new ImportStageResult(ImportStatus.IO_ERROR, 0, 0L, isRollback, "Failed to prepare data dir");
        }

        File archiveTmp = new File(dataRootDir, IMPORT_ARCHIVE_TMP);
        File stagingDir = new File(dataRootDir, IMPORT_STAGING_DIR);
        if (!deleteRecursivelyStrict(archiveTmp) || !deleteRecursivelyStrict(stagingDir)) {
            return new ImportStageResult(
                    ImportStatus.IO_ERROR, 0, 0L, isRollback, "Failed to clean previous staging artifacts");
        }
        if (!ensureDir(stagingDir)) {
            return new ImportStageResult(ImportStatus.IO_ERROR, 0, 0L, isRollback, "Failed to create staging dir");
        }

        boolean published = false;
        int fileCount = 0;
        long totalBytes = 0L;
        try {
            // 1. Bounded stream copy to private temp file + full 4-byte ZIP magic verification (M38/M43/N278/N295).
            ImportStatus copyStatus = copyZipStreamBounded(zipStream, archiveTmp, maxCompressedBytes);
            if (copyStatus != ImportStatus.OK) {
                return new ImportStageResult(
                        copyStatus, 0, 0L, isRollback,
                        copyStatus == ImportStatus.LIMIT_EXCEEDED
                                ? "Compressed archive exceeds size limit"
                                : "Not a valid ZIP archive");
            }

            // 2. Open with ZipFile so truncated/corrupt central directory or EOCD throws ZipException (M38).
            String canonStagingRoot = stagingDir.getCanonicalPath() + File.separator;
            Set<String> seenFiles = new HashSet<>();
            TreeSet<String> seenPaths = new TreeSet<>();
            Set<String> presentRoots = new LinkedHashSet<>();
            byte[] buf = new byte[16384];

            try (ZipFile zf = new ZipFile(archiveTmp)) {
                int expectedEntries = zf.size();
                if (expectedEntries > maxEntries) {
                    return new ImportStageResult(
                            ImportStatus.LIMIT_EXCEEDED, 0, 0L, isRollback,
                            "Archive exceeds maximum entry count (" + maxEntries + ")");
                }
                int seenEntries = 0;
                Enumeration<? extends ZipEntry> entries = zf.entries();
                while (entries.hasMoreElements()) {
                    ZipEntry entry = entries.nextElement();
                    seenEntries++;
                    if (seenEntries > maxEntries) {
                        return new ImportStageResult(
                                ImportStatus.LIMIT_EXCEEDED, fileCount, totalBytes, isRollback,
                                "Archive exceeds maximum entry count (" + maxEntries + ")");
                    }

                    String rawName = entry.getName();
                    if (entry.isDirectory()) {
                        String dirPath = normalizeImportDirectoryPath(rawName);
                        if (dirPath == null) {
                            return new ImportStageResult(
                                    ImportStatus.INVALID_ENTRIES, fileCount, totalBytes, isRollback,
                                    "Invalid directory entry: " + rawName);
                        }
                        if (!dirPath.isEmpty()) {
                            if (seenFiles.contains(dirPath) || hasAncestorInSet(dirPath, seenFiles)) {
                                return new ImportStageResult(
                                        ImportStatus.INVALID_ENTRIES, fileCount, totalBytes, isRollback,
                                        "Directory conflicts with file: " + rawName);
                            }
                            seenPaths.add(dirPath + "/");
                        }
                        continue;
                    }

                    String relPath = normalizeImportEntryPath(rawName);
                    if (relPath == null) {
                        return new ImportStageResult(
                                ImportStatus.INVALID_ENTRIES, fileCount, totalBytes, isRollback,
                                "Disallowed entry: " + rawName);
                    }
                    if (IGNORED_ENTRY_SENTINEL.equals(relPath)) {
                        // Still charge actual uncompressed bytes & verify CRC32/size of ignored entries (M39/N283).
                        CRC32 crc = new CRC32();
                        long entryBytes = 0L;
                        try (InputStream eis = zf.getInputStream(entry)) {
                            int n;
                            while ((n = eis.read(buf)) > 0) {
                                totalBytes += n;
                                entryBytes += n;
                                crc.update(buf, 0, n);
                                if (totalBytes > maxBytes) {
                                    return new ImportStageResult(
                                            ImportStatus.LIMIT_EXCEEDED, fileCount, totalBytes, isRollback,
                                            "Archive exceeds maximum uncompressed size (" + maxBytes + " B)");
                                }
                            }
                        }
                        if (!verifyEntryIntegrity(entry, entryBytes, crc.getValue())) {
                            return new ImportStageResult(
                                    ImportStatus.INVALID_ARCHIVE, fileCount, totalBytes, isRollback,
                                    "Corrupt ZIP entry CRC/size: " + rawName);
                        }
                        continue;
                    }

                    // Duplicate normalized path & file/dir collision detection (M39).
                    if (seenFiles.contains(relPath) || hasDescendant(seenPaths, relPath)
                            || hasAncestorInSet(relPath, seenFiles)) {
                        return new ImportStageResult(
                                ImportStatus.INVALID_ENTRIES, fileCount, totalBytes, isRollback,
                                "Duplicate or conflicting path: " + rawName);
                    }
                    seenPaths.add(relPath);
                    seenFiles.add(relPath);

                    File dest = new File(stagingDir, relPath);
                    String canonDest = dest.getCanonicalPath();
                    if (!canonDest.startsWith(canonStagingRoot)) {
                        return new ImportStageResult(
                                ImportStatus.INVALID_ENTRIES, fileCount, totalBytes, isRollback,
                                "Path escapes staging directory: " + rawName);
                    }

                    File parent = dest.getParentFile();
                    if (!ensureDir(parent)) {
                        return new ImportStageResult(
                                ImportStatus.IO_ERROR, fileCount, totalBytes, isRollback,
                                "Failed to create parent directory");
                    }

                    CRC32 crc = new CRC32();
                    long entryBytes = 0L;
                    try (InputStream eis = zf.getInputStream(entry);
                         OutputStream rawOut = Files.newOutputStream(
                                 dest.toPath(), StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE);
                         BufferedOutputStream bos = new BufferedOutputStream(rawOut)) {
                        int n;
                        while ((n = eis.read(buf)) > 0) {
                            totalBytes += n;
                            entryBytes += n;
                            crc.update(buf, 0, n);
                            if (totalBytes > maxBytes) {
                                return new ImportStageResult(
                                        ImportStatus.LIMIT_EXCEEDED, fileCount, totalBytes, isRollback,
                                        "Archive exceeds maximum uncompressed size (" + maxBytes + " B)");
                            }
                            bos.write(buf, 0, n);
                        }
                        bos.flush();
                    }
                    if (!verifyEntryIntegrity(entry, entryBytes, crc.getValue())) {
                        return new ImportStageResult(
                                ImportStatus.INVALID_ARCHIVE, fileCount, totalBytes, isRollback,
                                "Corrupt ZIP entry CRC/size: " + rawName);
                    }
                    String root = matchWhitelistRoot(relPath);
                    if (root != null) {
                        presentRoots.add(root);
                    }
                    fileCount++;
                }

                if (seenEntries != expectedEntries) {
                    return new ImportStageResult(
                            ImportStatus.INVALID_ARCHIVE, fileCount, totalBytes, isRollback,
                            "ZIP entry count mismatch");
                }
            }

            if (fileCount == 0) {
                return new ImportStageResult(
                        ImportStatus.EMPTY_ARCHIVE, 0, 0L, isRollback, "No whitelisted save files found");
            }

            Properties readyProps = new Properties();
            readyProps.setProperty("transaction_id", generateTransactionId());
            readyProps.setProperty("rollback", isRollback ? "true" : "false");
            readyProps.setProperty("clear_all", "false");
            readyProps.setProperty("file_count", String.valueOf(fileCount));
            readyProps.setProperty("roots", joinRoots(presentRoots));
            finishStage(dataRootDir, stagingDir, readyProps, preview);
            published = true;
            return new ImportStageResult(ImportStatus.OK, fileCount, totalBytes, isRollback, null);
        } catch (ZipException e) {
            return new ImportStageResult(
                    ImportStatus.INVALID_ARCHIVE, fileCount, totalBytes, isRollback, e.getMessage());
        } catch (IOException e) {
            return new ImportStageResult(
                    ImportStatus.IO_ERROR, fileCount, totalBytes, isRollback, e.getMessage());
        } finally {
            deleteRecursively(archiveTmp);
            if (!published) {
                deleteRecursively(stagingDir);
            }
        }
    }

    private static ImportStatus copyZipStreamBounded(InputStream src, File dest, long maxCompressedBytes)
            throws IOException {
        byte[] magic = new byte[4];
        int magicRead = 0;
        while (magicRead < 4) {
            int n = src.read(magic, magicRead, 4 - magicRead);
            if (n < 0) {
                break;
            }
            if (n > 0) {
                magicRead += n;
            }
        }
        boolean isZipMagic = (magicRead == 4)
                && magic[0] == 'P' && magic[1] == 'K'
                && ((magic[2] == 3 && magic[3] == 4) || (magic[2] == 5 && magic[3] == 6));
        if (!isZipMagic) {
            return ImportStatus.INVALID_ARCHIVE;
        }
        long written = 4L;
        if (written > maxCompressedBytes) {
            return ImportStatus.LIMIT_EXCEEDED;
        }
        byte[] buf = new byte[16384];
        try (FileOutputStream fos = new FileOutputStream(dest, false);
             BufferedOutputStream bos = new BufferedOutputStream(fos)) {
            bos.write(magic, 0, 4);
            int n;
            while ((n = src.read(buf)) > 0) {
                written += n;
                if (written > maxCompressedBytes) {
                    return ImportStatus.LIMIT_EXCEEDED;
                }
                bos.write(buf, 0, n);
            }
            bos.flush();
        }
        return ImportStatus.OK;
    }

    static synchronized void publishStagingToPending(File dataRootDir, File stagingDir) throws IOException {
        if (recoveryRequired(dataRootDir) || hasPending(dataRootDir)) {
            throw new IOException("An existing import must be resolved first");
        }
        Files.move(stagingDir.toPath(), new File(dataRootDir, PENDING_IMPORT_DIR).toPath(),
                StandardCopyOption.ATOMIC_MOVE);
    }

    private static boolean verifyEntryIntegrity(ZipEntry entry, long actualBytes, long actualCrc) {
        long declaredSize = entry.getSize();
        if (declaredSize >= 0L && declaredSize != actualBytes) {
            return false;
        }
        long declaredCrc = entry.getCrc();
        if (declaredCrc >= 0L && declaredCrc != actualCrc) {
            return false;
        }
        return true;
    }

    /**
     * Validates that a ZIP file on disk will be accepted by the importer (M43/N283):
     * checks central directory, entry/byte budgets, whitelist paths, collisions, and CRC32/size.
     */
    static boolean validateSavesZipFile(File zipFile, int maxEntries, long maxBytes) {
        if (zipFile == null || !zipFile.isFile()) {
            return false;
        }
        long maxCompressed = Math.max(MAX_IMPORT_COMPRESSED_BYTES, maxBytes + 16L * 1024L * 1024L);
        if (zipFile.length() < 4L || zipFile.length() > maxCompressed) {
            return false;
        }
        Set<String> seenFiles = new HashSet<>();
        TreeSet<String> seenPaths = new TreeSet<>();
        byte[] buf = new byte[16384];
        int fileCount = 0;
        long totalBytes = 0L;
        try (ZipFile zf = new ZipFile(zipFile)) {
            int expected = zf.size();
            if (expected > maxEntries) {
                return false;
            }
            int seen = 0;
            Enumeration<? extends ZipEntry> entries = zf.entries();
            while (entries.hasMoreElements()) {
                ZipEntry entry = entries.nextElement();
                seen++;
                if (seen > maxEntries) {
                    return false;
                }
                String rawName = entry.getName();
                if (entry.isDirectory()) {
                    String dirPath = normalizeImportDirectoryPath(rawName);
                    if (dirPath == null) {
                        return false;
                    }
                    if (!dirPath.isEmpty()) {
                        if (seenFiles.contains(dirPath) || hasAncestorInSet(dirPath, seenFiles)) {
                            return false;
                        }
                        seenPaths.add(dirPath + "/");
                    }
                    continue;
                }
                String relPath = normalizeImportEntryPath(rawName);
                if (relPath == null) {
                    return false;
                }
                CRC32 crc = new CRC32();
                long entryBytes = 0L;
                try (InputStream eis = zf.getInputStream(entry)) {
                    int n;
                    while ((n = eis.read(buf)) > 0) {
                        totalBytes += n;
                        entryBytes += n;
                        crc.update(buf, 0, n);
                        if (totalBytes > maxBytes) {
                            return false;
                        }
                    }
                }
                if (!verifyEntryIntegrity(entry, entryBytes, crc.getValue())) {
                    return false;
                }
                if (IGNORED_ENTRY_SENTINEL.equals(relPath)) {
                    continue;
                }
                if (seenFiles.contains(relPath) || hasDescendant(seenPaths, relPath)
                        || hasAncestorInSet(relPath, seenFiles)) {
                    return false;
                }
                seenPaths.add(relPath);
                seenFiles.add(relPath);
                fileCount++;
            }
            return seen == expected && fileCount > 0;
        } catch (IOException e) {
            return false;
        }
    }

    /**
     * Validates and normalizes an explicit ZIP directory entry.
     * Returns {@code ""} if it is just {@code ".t-engine/"} or {@code ".t-engine/4.0/"},
     * normalized relative directory path otherwise, or {@code null} if invalid.
     */
    private static String normalizeImportDirectoryPath(String rawName) {
        if (rawName == null || rawName.isEmpty() || rawName.length() > MAX_IMPORT_PATH_LENGTH) {
            return null;
        }
        if (rawName.indexOf('\\') >= 0 || rawName.startsWith("/")) {
            return null;
        }
        for (int i = 0; i < rawName.length(); i++) {
            char c = rawName.charAt(i);
            if (c < 0x20 || c == 0x7f) {
                return null;
            }
        }
        String trimmed = rawName;
        while (trimmed.endsWith("/")) {
            trimmed = trimmed.substring(0, trimmed.length() - 1);
        }
        if (trimmed.isEmpty()) {
            return null;
        }
        if (".t-engine".equals(trimmed) || ".t-engine/4.0".equals(trimmed)) {
            return "";
        }
        if (trimmed.startsWith(".t-engine/4.0/")) {
            trimmed = trimmed.substring(".t-engine/4.0/".length());
        }
        if (trimmed.isEmpty()) {
            return "";
        }
        String[] parts = trimmed.split("/", -1);
        for (String seg : parts) {
            if (seg.isEmpty() || ".".equals(seg) || "..".equals(seg)) {
                return null;
            }
        }
        return trimmed;
    }

    /**
     * Normalizes a ZIP entry name to a safe relative path under {@code .t-engine/4.0/}.
     * Returns {@code IGNORED_ENTRY_SENTINEL} for benign skippable files ({@code *.tmp},
     * {@code error-logs/...}, {@code error-reports/...}), or {@code null} if invalid
     * or outside the whitelist.
     */
    static String normalizeImportEntryPath(String rawName) {
        if (rawName == null || rawName.isEmpty() || rawName.length() > MAX_IMPORT_PATH_LENGTH) {
            return null;
        }
        if (rawName.indexOf('\\') >= 0 || rawName.startsWith("/") || rawName.endsWith("/")) {
            return null;
        }
        for (int i = 0; i < rawName.length(); i++) {
            char c = rawName.charAt(i);
            if (c < 0x20 || c == 0x7f) {
                return null;
            }
        }
        String normalized = rawName;
        if (normalized.startsWith(".t-engine/4.0/")) {
            normalized = normalized.substring(".t-engine/4.0/".length());
        }
        if (normalized.isEmpty()) {
            return null;
        }
        String[] parts = normalized.split("/", -1);
        for (String seg : parts) {
            if (seg.isEmpty() || ".".equals(seg) || "..".equals(seg)) {
                return null;
            }
        }
        String lower = normalized.toLowerCase(Locale.US);
        if (lower.endsWith(".tmp")
                || normalized.startsWith("error-logs/")
                || normalized.startsWith("error-reports/")) {
            return IGNORED_ENTRY_SENTINEL;
        }
        if (matchWhitelistRoot(normalized) != null) {
            return normalized;
        }
        return null;
    }

    private static String matchWhitelistRoot(String relPath) {
        for (String root : SAVE_ARCHIVE_WHITELIST) {
            String prefix = root + "/";
            if (relPath.startsWith(prefix) && relPath.length() > prefix.length()) {
                return root;
            }
        }
        return null;
    }

    private static boolean hasAncestorInSet(String path, Set<String> set) {
        int idx = path.indexOf('/');
        while (idx > 0) {
            if (set.contains(path.substring(0, idx))) {
                return true;
            }
            idx = path.indexOf('/', idx + 1);
        }
        return false;
    }

    // Store one path per entry instead of retaining every prefix of every deeply nested path.
    private static boolean hasDescendant(TreeSet<String> seenPaths, String file) {
        String prefix = file + "/";
        String next = seenPaths.ceiling(prefix);
        return next != null && next.startsWith(prefix);
    }

    public static boolean hasImportBackup(File filesDir) {
        if (filesDir == null) {
            return false;
        }
        File backupsDir = new File(filesDir, BACKUPS_SUBDIR);
        File backupZip = new File(backupsDir, BACKUP_ZIP_NAME);
        File backupEmpty = new File(backupsDir, BACKUP_EMPTY_NAME);
        // N289: Any simultaneous existence (including 0-byte zip) is ambiguous -> fail closed.
        if (backupZip.exists() && backupEmpty.exists()) {
            return false;
        }
        return (backupZip.isFile() && backupZip.length() > 0L) || backupEmpty.isFile();
    }

    /**
     * Stages a rollback from {@code <filesDir>/backups/before-import.zip} (or
     * {@code before-import.empty}) into {@code .pending-import} without modifying
     * the backup artifact itself.
     */
    public static synchronized ImportStageResult stageSavesRollback(File filesDir) {
        return prepareRollback(filesDir, false);
    }

    private static ImportStageResult prepareRollback(File filesDir, boolean preview) {
        if (filesDir == null) {
            return new ImportStageResult(ImportStatus.IO_ERROR, 0, 0L, true, "Missing filesDir");
        }
        File backupsDir = new File(filesDir, BACKUPS_SUBDIR);
        File backupZip = new File(backupsDir, BACKUP_ZIP_NAME);
        File backupEmpty = new File(backupsDir, BACKUP_EMPTY_NAME);
        File dataRoot = new File(filesDir, ".t-engine/4.0");
        // B1/N290: Refuse staging rollback while an unfinalized transaction log exists.
        if (recoveryRequired(dataRoot) || hasPending(dataRoot) || present(new File(dataRoot, IMPORT_PREVIEW_DIR))) {
            return new ImportStageResult(
                    ImportStatus.IO_ERROR, 0, 0L, true,
                    "An existing import or recovery must be resolved first");
        }

        // N289: Consistent ambiguity rejection even if before-import.zip is 0 bytes.
        if (backupZip.exists() && backupEmpty.exists()) {
            return new ImportStageResult(
                    ImportStatus.IO_ERROR, 0, 0L, true,
                    "Ambiguous backup state: both before-import.zip and before-import.empty exist");
        }
        if (backupZip.isFile() && backupZip.length() > 0L) {
            try (FileInputStream fis = new FileInputStream(backupZip)) {
                return prepareArchive(dataRoot, fis, true, MAX_IMPORT_FILES, MAX_IMPORT_BYTES,
                        MAX_IMPORT_COMPRESSED_BYTES, preview);
            } catch (IOException e) {
                return new ImportStageResult(ImportStatus.IO_ERROR, 0, 0L, true, e.getMessage());
            }
        }
        if (backupEmpty.isFile()) {
            if (!ensureDir(dataRoot)) {
                return new ImportStageResult(ImportStatus.IO_ERROR, 0, 0L, true, "Failed to prepare data dir");
            }
            File stagingDir = new File(dataRoot, IMPORT_STAGING_DIR);
            if (!deleteRecursivelyStrict(stagingDir)) {
                return new ImportStageResult(
                        ImportStatus.IO_ERROR, 0, 0L, true, "Failed to clean previous staging dir");
            }
            if (!ensureDir(stagingDir)) {
                return new ImportStageResult(ImportStatus.IO_ERROR, 0, 0L, true, "Failed to create staging dir");
            }
            boolean published = false;
            try {
                Properties readyProps = new Properties();
                readyProps.setProperty("transaction_id", generateTransactionId());
                readyProps.setProperty("rollback", "true");
                readyProps.setProperty("clear_all", "true");
                readyProps.setProperty("file_count", "0");
                readyProps.setProperty("roots", joinRoots(Arrays.asList(SAVE_ARCHIVE_WHITELIST)));
                finishStage(dataRoot, stagingDir, readyProps, preview);
                published = true;
                return new ImportStageResult(ImportStatus.OK, 0, 0L, true, null);
            } catch (IOException e) {
                return new ImportStageResult(ImportStatus.IO_ERROR, 0, 0L, true, e.getMessage());
            } finally {
                if (!published) {
                    deleteRecursively(stagingDir);
                }
            }
        }
        return new ImportStageResult(ImportStatus.NO_BACKUP, 0, 0L, true, "No pre-import backup available");
    }

    enum ImportPhase { CHECK, BACKUP, REPLACE, VERIFY, RESTORE, FINALIZE_RECOVERY, FINALIZE_COMMIT }

    interface ImportProgress {
        void phase(ImportPhase phase);
    }

    public static ImportApplyResult applyPendingSavesImportOnStartup(File filesDir) {
        return runStartupImport(filesDir, false, phase -> {});
    }

    public static ImportApplyResult retryInterruptedImportRecovery(File filesDir) {
        return runStartupImport(filesDir, true, phase -> {});
    }

    // One successful cold start per process. Even a stale retry cannot consume an in-game task.
    static ImportApplyResult runStartupImport(File filesDir, boolean retry, ImportProgress progress) {
        if (startupImportState == StartupImportState.READY) {
            return new ImportApplyResult(false, ImportStatus.OK, false, false, null);
        }
        synchronized (STARTUP_IMPORT_LOCK) {
            if (startupImportState == StartupImportState.READY) {
                return new ImportApplyResult(false, ImportStatus.OK, false, false, null);
            }
            if (!retry && startupImportState == StartupImportState.BLOCKED) return lastStartupImportResult;
            startupImportState = StartupImportState.APPLYING;
            ImportApplyResult result;
            try {
                result = applyPendingSavesImportInternal(filesDir, progress);
            } catch (RuntimeException failure) {
                result = new ImportApplyResult(false, ImportStatus.IO_ERROR, false, false, "Import check failed");
            }
            lastStartupImportResult = result;
            startupImportState = result.status == ImportStatus.IO_ERROR
                    ? StartupImportState.BLOCKED : StartupImportState.READY;
            return result;
        }
    }

    /**
     * Package-private test-only helper to reset the process-level startup state machine.
     */
    static void resetStartupImportStateForTest() {
        synchronized (STARTUP_IMPORT_LOCK) {
            startupImportState = StartupImportState.NOT_RUN;
            lastStartupImportResult = null;
        }
    }

    /**
     * Native post-import health startup gate (M45): increments {@code boot_attempts}
     * in {@code backups/.import-unconfirmed}. Returns {@code true} once {@code boot_attempts >= 2}
     * (meaning the previous launch after import exited before healthy confirmation),
     * independently of {@code ApplicationExitInfo} or crash reports.
     */
    public static synchronized boolean recordStartupAndCheckRollbackGate(File filesDir) {
        if (filesDir == null) {
            return false;
        }
        File backupsDir = new File(filesDir, BACKUPS_SUBDIR);
        File marker = new File(backupsDir, IMPORT_UNCONFIRMED_MARKER);
        if (!marker.isFile()) {
            return false;
        }
        if (!hasImportBackup(filesDir)) {
            //noinspection ResultOfMethodCallIgnored
            marker.delete();
            return false;
        }
        Properties p = parsePropertiesStrict(marker);
        if (p == null) {
            // M50: Corrupt/unreadable health marker -> fail conservatively to native recovery gate.
            return true;
        }
        Integer parsed = parseNonNegativeInt(p.getProperty("boot_attempts"));
        if (parsed == null) {
            return true;
        }
        int attempts = parsed + 1;
        Properties next = new Properties();
        next.setProperty("boot_attempts", String.valueOf(attempts));
        try {
            writePropertiesAtomic(backupsDir, marker, next);
        } catch (IOException e) {
            // M50: Unable to persist incremented boot_attempts -> conservatively trigger native recovery gate!
            return true;
        }
        return attempts >= 2;
    }

    /**
     * Clears the post-import unconfirmed startup marker once the app has reached an
     * interactive UI state (M48/M50). Returns {@code true} only if the marker is confirmed absent.
     */
    public static synchronized boolean confirmHealthyStartup(File filesDir) {
        if (filesDir == null) {
            return false;
        }
        File marker = new File(new File(filesDir, BACKUPS_SUBDIR), IMPORT_UNCONFIRMED_MARKER);
        if (!marker.exists()) {
            return true;
        }
        return marker.delete() && !marker.exists();
    }

    /**
     * Package-private testable entry point without the process-global once guard.
     * Enforces crash-safe recovery via persistent {@code .import-tx.properties} (B1),
     * full pre-backup {@code .ready}/staging verification (M44), and verifiable backups (M43).
     */
    static synchronized ImportApplyResult applyPendingSavesImportInternal(File filesDir) {
        return applyPendingSavesImportInternal(filesDir, phase -> {});
    }

    private static ImportApplyResult applyPendingSavesImportInternal(File filesDir, ImportProgress progress) {
        progress.phase(ImportPhase.CHECK);
        if (filesDir == null) {
            return new ImportApplyResult(false, ImportStatus.IO_ERROR, false, false, "Missing filesDir");
        }
        File dataRoot = new File(filesDir, ".t-engine/4.0");
        File pendingDir = new File(dataRoot, PENDING_IMPORT_DIR);
        File oldPendingDir = new File(dataRoot, PENDING_IMPORT_OLD_DIR);
        File prevDir = new File(dataRoot, ROLLBACK_PREV_DIR);
        File txFile = new File(dataRoot, IMPORT_TX_FILE);

        // Only ENOENT establishes absence. Never promote an old task on an uncertain lookup.
        Properties txProps;
        boolean hasTransaction;
        try {
            hasTransaction = attributesIfPresent(txFile) != null;
            txProps = hasTransaction ? readImportProperties(txFile) : null;
            if (hasTransaction) {
                validateTransactionHeader(txProps);
                if (!"SWAPPING".equals(txProps.getProperty("state"))) {
                    verifyTerminalEvidence(dataRoot, txProps, prevDir, pendingDir, oldPendingDir);
                }
            } else {
                resolveOldPending(pendingDir, oldPendingDir);
            }
        } catch (IOException e) {
            return new ImportApplyResult(false, ImportStatus.IO_ERROR, false, false, e.getMessage());
        }

        // Step 0 (B1/M48/M50/N290): Check persistent transaction log BEFORE any backup or new import.
        if (hasTransaction) {
            String state = txProps.getProperty("state");
            String txId = txProps.getProperty("transaction_id");
            if ("RECOVERED".equals(state)) {
                progress.phase(ImportPhase.FINALIZE_RECOVERY);
                boolean recoveredRollback = "true".equals(txProps.getProperty("rollback"));
                try {
                    verifyRestoredRoots(dataRoot, originalRoots(txProps));
                } catch (IOException e) {
                    return new ImportApplyResult(false, ImportStatus.IO_ERROR, recoveredRollback, false,
                            "Cannot verify recovered directories");
                }
                if (!finalizeTerminalTransaction(dataRoot, txFile, prevDir, pendingDir, txId)) {
                    return new ImportApplyResult(
                            false, ImportStatus.IO_ERROR, recoveredRollback, false,
                            "Failed to finalize RECOVERED transaction cleanup");
                }
                return new ImportApplyResult(false, ImportStatus.RECOVERED, recoveredRollback, false, null);
            }
            if ("COMMITTED".equals(state)) {
                progress.phase(ImportPhase.FINALIZE_COMMIT);
                boolean committedRollback = "true".equals(txProps.getProperty("rollback"));
                File backupsDir = new File(filesDir, BACKUPS_SUBDIR);
                File unconfirmed = new File(backupsDir, IMPORT_UNCONFIRMED_MARKER);
                if (committedRollback) {
                    // M50: Rollback COMMITTED recovery must also clean any lingering .import-unconfirmed marker.
                    if (unconfirmed.exists() && (!unconfirmed.delete() || unconfirmed.exists())) {
                        return new ImportApplyResult(
                                false, ImportStatus.IO_ERROR, true, false,
                                "Failed to clear stale health marker after rollback");
                    }
                } else if ("true".equals(txProps.getProperty("needs_health_marker")) && hasImportBackup(filesDir)) {
                    // M48: If crash happened between COMMITTED and writing .import-unconfirmed, create it first!
                    if (!unconfirmed.isFile()) {
                        try {
                            if (!ensureDir(backupsDir)) {
                                throw new IOException("Failed to prepare backups dir for health marker");
                            }
                            Properties up = new Properties();
                            up.setProperty("boot_attempts", "0");
                            writePropertiesAtomic(backupsDir, unconfirmed, up);
                        } catch (IOException e) {
                            return new ImportApplyResult(
                                    false, ImportStatus.IO_ERROR, false, false,
                                    "Failed to create post-import health marker: " + e.getMessage());
                        }
                    }
                }
                if (!finalizeTerminalTransaction(dataRoot, txFile, prevDir, pendingDir, txId)) {
                    return new ImportApplyResult(
                            false, ImportStatus.IO_ERROR, committedRollback, false,
                            "Failed to finalize COMMITTED transaction cleanup");
                }
                return new ImportApplyResult(true, ImportStatus.OK, committedRollback,
                        "true".equals(txProps.getProperty("clear_all")), null);
            }
            // Never infer newly introduced directories from a missing or damaged target list.
            boolean wasRollback = "true".equals(txProps.getProperty("rollback"));
            try {
                progress.phase(ImportPhase.RESTORE);
                Set<String> origPresentRoots = originalRoots(txProps);
                List<String> recoverRoots = recoveryTargets(txProps, origPresentRoots, prevDir);
                Set<String> incoming = possibleIncoming(txProps, recoverRoots, origPresentRoots != null,
                        pendingDir, oldPendingDir);
                recoverSwapFromPrevDir(dataRoot, prevDir, recoverRoots, origPresentRoots, incoming);
                // Persist terminal RECOVERED state BEFORE cleanup so a failed delete never re-runs SWAPPING (B1).
                Properties recProps = new Properties();
                recProps.setProperty("state", "RECOVERED");
                if (origPresentRoots != null) {
                    recProps.setProperty("originally_present_roots", joinRoots(origPresentRoots));
                }
                recProps.setProperty("rollback", wasRollback ? "true" : "false");
                if (txId != null && !txId.isEmpty()) {
                    recProps.setProperty("transaction_id", txId);
                }
                progress.phase(ImportPhase.FINALIZE_RECOVERY);
                writePropertiesAtomic(dataRoot, txFile, recProps);

                if (!finalizeTerminalTransaction(dataRoot, txFile, prevDir, pendingDir, txId)) {
                    return new ImportApplyResult(
                            false, ImportStatus.IO_ERROR, wasRollback, false,
                            "Recovered saves but failed to finalize cleanup; retry on next launch");
                }
                return new ImportApplyResult(
                        false, ImportStatus.RECOVERED, wasRollback, false,
                        "Recovered original saves after interrupted import");
            } catch (IOException e) {
                // Preserve prevDir, txFile, and backups/before-import.zip intact for retry/manual recovery!
                return new ImportApplyResult(
                        false, ImportStatus.IO_ERROR, wasRollback, false,
                        "Failed to recover interrupted import: " + e.getMessage());
            }
        }

        // Clean only abandoned staging artifacts; NEVER touch .rollback-prev.tmp or .import-tx.properties here.
        deleteRecursively(new File(dataRoot, IMPORT_RETIRED_DIR));
        deleteRecursively(new File(dataRoot, IMPORT_STAGING_DIR));
        deleteRecursively(new File(dataRoot, IMPORT_ARCHIVE_TMP));

        // A preview belongs to the previous process and cannot be reviewed or confirmed here.
        if (!deleteRecursivelyStrict(new File(dataRoot, IMPORT_PREVIEW_DIR))) {
            return new ImportApplyResult(false, ImportStatus.IO_ERROR, false, false,
                    "Cannot clear abandoned import preview; retry startup");
        }

        // Quarantine only after recovery, outside both names recognized by legacy startup.
        File invalidDir = new File(dataRoot, INVALID_IMPORT_DIR);
        ValidatedImport task;
        try {
            boolean interruptedCleanup = attributesIfPresent(invalidDir) != null;
            if (interruptedCleanup && !deleteRecursivelyStrict(invalidDir)) {
                throw new IOException("Cannot clean invalid import");
            }
            if (attributesIfPresent(pendingDir) == null) {
                return interruptedCleanup ? invalidImportResult()
                        : new ImportApplyResult(false, ImportStatus.OK, false, false, null);
            }
            try {
                task = new ValidatedImport(filesDir, pendingDir);
            } catch (InvalidTask invalid) {
                Files.move(pendingDir.toPath(), invalidDir.toPath(), StandardCopyOption.ATOMIC_MOVE);
                if (!deleteRecursivelyStrict(invalidDir)) throw new IOException("Cannot clean invalid import");
                return invalidImportResult();
            }
        } catch (IOException e) {
            return new ImportApplyResult(false, ImportStatus.IO_ERROR, false, false, e.getMessage());
        }
        String txId = task.id;
        boolean isRollback = task.rollback;
        boolean clearAll = task.clear;

        // Step 1: On forward import (not rollback), back up existing saves FIRST and verify backup (M43).
        if (!isRollback) progress.phase(ImportPhase.BACKUP);
        if (!isRollback && !createPreImportBackup(filesDir, dataRoot)) {
            // Never report cancellation while either startup slot can still apply the task.
            try {
                if (present(txFile) || present(oldPendingDir) || attributesIfPresent(pendingDir) == null) {
                    throw new IOException("Import state changed");
                }
                retireTask(dataRoot, ImportState.PENDING);
            } catch (IOException e) {
                return new ImportApplyResult(false, ImportStatus.IO_ERROR, false, false,
                        "Backup failed and import retirement was not confirmed; retry startup: " + e.getMessage());
            }
            return new ImportApplyResult(false, ImportStatus.BACKUP_FAILED, false, false,
                    "Failed to back up existing saves. Select the archive again.");
        }

        // Step 2: Determine whitelist roots to swap.
        List<String> targetRoots = new ArrayList<>();
        if (clearAll || isRollback) {
            targetRoots.addAll(Arrays.asList(SAVE_ARCHIVE_WHITELIST));
        } else {
            targetRoots.addAll(task.roots);
        }

        // Step 3: Record originally present roots & persist SWAPPING transaction log BEFORE touching live dirs (B1).
        // Preparation errors are retryable. Keep the entire validated task until SWAPPING owns it.
        if (!deleteRecursivelyStrict(prevDir) || !ensureDir(prevDir)) {
            return new ImportApplyResult(
                    false, ImportStatus.IO_ERROR, isRollback, clearAll, "Failed to prepare rollback temp dir");
        }
        List<String> originallyPresent = new ArrayList<>();
        for (String root : targetRoots) {
            try {
                if (attributesIfPresent(new File(dataRoot, root)) != null) originallyPresent.add(root);
            } catch (IOException e) {
                return new ImportApplyResult(false, ImportStatus.IO_ERROR, isRollback, clearAll,
                        "Cannot check original directory");
            }
        }
        txProps = new Properties();
        txProps.setProperty("transaction_id", txId);
        txProps.setProperty("state", "SWAPPING");
        txProps.setProperty("roots", joinRoots(targetRoots));
        txProps.setProperty("originally_present_roots", joinRoots(originallyPresent));
        txProps.setProperty("rollback", isRollback ? "true" : "false");
        txProps.setProperty("clear_all", clearAll ? "true" : "false");
        try {
            writePropertiesAtomic(dataRoot, txFile, txProps);
        } catch (IOException e) {
            return new ImportApplyResult(
                    false, ImportStatus.IO_ERROR, isRollback, clearAll, "Failed to persist transaction log");
        }

        // Step 4: Transactional swap -> persist COMMITTED -> cleanup only AFTER COMMITTED is durable.
        progress.phase(ImportPhase.REPLACE);
        try {
            for (String root : targetRoots) {
                File cur = new File(dataRoot, root);
                if (originallyPresent.contains(root)) {
                    File dstPrev = new File(prevDir, root);
                    if (!ensureDir(dstPrev.getParentFile())) {
                        throw new IOException("Failed to prepare backup slot for " + root);
                    }
                    moveDirectoryStrict(cur, dstPrev);
                }
            }
            if (!clearAll) {
                for (String root : task.roots) {
                    File dstLive = new File(dataRoot, root);
                    if (!ensureDir(dstLive.getParentFile())) {
                        throw new IOException("Failed to prepare live parent for " + root);
                    }
                    moveDirectoryStrict(new File(pendingDir, root), dstLive);
                }
            }
            progress.phase(ImportPhase.VERIFY);
            // The payload was fingerprinted before the moves. Check both installed and cleared
            // roots while SWAPPING still owns the original directories.
            for (String root : targetRoots) {
                BasicFileAttributes live = attributesIfPresent(new File(dataRoot, root));
                boolean expected = !clearAll && task.roots.contains(root);
                if (expected ? live == null || !live.isDirectory() : live != null) {
                    throw new IOException("Unexpected live directory after swap");
                }
            }
            txProps.setProperty("state", "COMMITTED");
            txProps.setProperty("needs_health_marker", isRollback ? "false" : "true");
            writePropertiesAtomic(dataRoot, txFile, txProps);

            // M48: Health marker is part of the commit protocol; fail if unconfirmed marker cannot be persisted!
            File backupsDir = new File(filesDir, BACKUPS_SUBDIR);
            File unconfirmed = new File(backupsDir, IMPORT_UNCONFIRMED_MARKER);
            if (!isRollback) {
                if (!ensureDir(backupsDir)) {
                    return new ImportApplyResult(
                            false, ImportStatus.IO_ERROR, false, clearAll,
                            "Failed to prepare backups dir for health marker");
                }
                Properties up = new Properties();
                up.setProperty("boot_attempts", "0");
                try {
                    writePropertiesAtomic(backupsDir, unconfirmed, up);
                } catch (IOException hmErr) {
                    // Keep txFile (COMMITTED + needs_health_marker=true) so next startup finishes creating it!
                    return new ImportApplyResult(
                            false, ImportStatus.IO_ERROR, false, clearAll,
                            "Failed to persist post-import health marker: " + hmErr.getMessage());
                }
            } else if (unconfirmed.exists()) {
                // M50: Rollback must strictly clear stale .import-unconfirmed (preserve txFile on failure).
                if (!unconfirmed.delete() || unconfirmed.exists()) {
                    return new ImportApplyResult(
                            false, ImportStatus.IO_ERROR, true, clearAll,
                            "Failed to clear stale post-import health marker after rollback");
                }
            }

            // B1/N290: Strictly ordered terminal cleanup; never delete txFile unless prevDir & matching pendingDir are gone.
            if (!finalizeTerminalTransaction(dataRoot, txFile, prevDir, pendingDir, txId)) {
                return new ImportApplyResult(
                        false, ImportStatus.IO_ERROR, isRollback, clearAll,
                        "Import committed but failed to clean temporary artifacts; restart to finalize");
            }
            return new ImportApplyResult(true, ImportStatus.OK, isRollback, clearAll, null);
        } catch (IOException swapErr) {
            Set<String> origSet = new HashSet<>(originallyPresent);
            try {
                progress.phase(ImportPhase.RESTORE);
                Set<String> incoming = new HashSet<>();
                if (!clearAll) {
                    for (String root : task.roots) {
                        if (!recoveryDirectory(pendingDir, root)) incoming.add(root);
                    }
                }
                recoverSwapFromPrevDir(dataRoot, prevDir, targetRoots, origSet, incoming);
                Properties recProps = new Properties();
                recProps.setProperty("transaction_id", txId);
                recProps.setProperty("state", "RECOVERED");
                recProps.setProperty("originally_present_roots", joinRoots(originallyPresent));
                recProps.setProperty("rollback", isRollback ? "true" : "false");
                progress.phase(ImportPhase.FINALIZE_RECOVERY);
                writePropertiesAtomic(dataRoot, txFile, recProps);
                if (!finalizeTerminalTransaction(dataRoot, txFile, prevDir, pendingDir, txId)) {
                    return new ImportApplyResult(
                            false, ImportStatus.IO_ERROR, isRollback, clearAll,
                            "Swap failed (" + swapErr.getMessage() + "); cleanup incomplete");
                }
                return new ImportApplyResult(false, ImportStatus.RECOVERED, isRollback, false, swapErr.getMessage());
            } catch (IOException recoverErr) {
                // Do NOT swallow recoverErr; preserve prevDir and txFile for next-startup recovery (B1).
                return new ImportApplyResult(
                        false, ImportStatus.IO_ERROR, isRollback, clearAll,
                        "Swap failed (" + swapErr.getMessage() + "); recovery failed (" + recoverErr.getMessage() + ")");
            }
        }
    }

    private static String generateTransactionId() {
        return System.currentTimeMillis() + "-" + UUID.randomUUID().toString();
    }

    private static ImportApplyResult invalidImportResult() {
        return new ImportApplyResult(false, ImportStatus.INVALID_ENTRIES, false, false,
                "Incomplete or invalid import discarded. Select the archive again.");
    }

    // An unresolved swap must leave both pending slots intact for scope verification and retry.
    private static void resolveOldPending(File pendingDir, File oldPendingDir) throws IOException {
        BasicFileAttributes pending = attributesIfPresent(pendingDir);
        BasicFileAttributes old = attributesIfPresent(oldPendingDir);
        if (pending == null && old != null && old.isDirectory()) {
            Files.move(oldPendingDir.toPath(), pendingDir.toPath(), StandardCopyOption.ATOMIC_MOVE);
        } else if (old != null && !deleteRecursivelyStrict(oldPendingDir)) {
            throw new IOException("Cannot retire obsolete pending import");
        }
    }

    /**
     * Strictly ordered terminal cleanup for {@code COMMITTED} and {@code RECOVERED} states (B1/N290):
     * 1. Delete {@code prevDir} and {@code .import-failed-incoming.tmp}; abort without deleting {@code txFile} on failure.
     * 2. Remove only the matching task, keeping its identity until payload cleanup succeeds.
     * 3. Clear abandoned previews after recovery, retaining the terminal marker for cleanup retries.
     * 4. Delete {@code txFile} last and verify {@code !txFile.exists()}.
     */
    private static boolean finalizeTerminalTransaction(
            File dataRoot, File txFile, File prevDir, File pendingDir, String txId) {
        try {
            List<File> cleanup = new ArrayList<>();
            for (File slot : new File[]{pendingDir, new File(dataRoot, PENDING_IMPORT_OLD_DIR)}) {
                Properties ready = pendingIdentity(slot);
                if (ready == null || (txId != null && txId.trim().equals(ready.getProperty("transaction_id").trim()))) {
                    cleanup.add(slot);
                }
            }
            if (!deleteRecursivelyStrict(prevDir)
                    || !deleteRecursivelyStrict(new File(dataRoot, FAILED_INCOMING_DIR))) return false;
            for (File slot : cleanup) {
                if (attributesIfPresent(slot) == null) continue;
                File[] children = slot.listFiles();
                if (children == null) return false;
                for (File child : children) {
                    if (!READY_MARKER_NAME.equals(child.getName()) && !deleteRecursivelyStrict(child)) return false;
                }
                if (!deleteRecursivelyStrict(new File(slot, READY_MARKER_NAME)) || !slot.delete()) return false;
            }
        } catch (IOException e) {
            return false;
        }
        if (!deleteRecursivelyStrict(new File(dataRoot, IMPORT_PREVIEW_DIR))) {
            return false;
        }
        if (txFile != null && txFile.exists()) {
            if (!txFile.delete() && txFile.exists()) {
                return false;
            }
        }
        return true;
    }

    // Terminal cleanup removes the whole previous tree. Inspect only the two levels above
    // managed content so an unregistered copy cannot disappear during that cleanup.
    private static List<String> retainedRoots(File previous) throws IOException {
        return retainedRoots(previous, false);
    }

    private static List<String> retainedRoots(File previous, boolean staged) throws IOException {
        List<String> retained = new ArrayList<>();
        BasicFileAttributes info = attributesIfPresent(previous);
        if (info == null) return retained;
        if (!info.isDirectory()) throw new IOException("Invalid recovery source");
        try (java.nio.file.DirectoryStream<Path> entries = Files.newDirectoryStream(previous.toPath())) {
            for (Path entry : entries) {
                String name = entry.getFileName().toString();
                if (staged && READY_MARKER_NAME.equals(name)) continue;
                if (!attributes(entry.toFile()).isDirectory()) throw new IOException("Invalid retained directory");
                if ("tome".equals(name)) {
                    try (java.nio.file.DirectoryStream<Path> children = Files.newDirectoryStream(entry)) {
                        for (Path child : children) {
                            if (!"save".equals(child.getFileName().toString()) || !attributes(child.toFile()).isDirectory()) {
                                throw new IOException("Invalid retained save root");
                            }
                            retained.add("tome/save");
                        }
                    }
                } else if (Arrays.asList(SAVE_ARCHIVE_WHITELIST).contains(name)) {
                    retained.add(name);
                } else {
                    throw new IOException("Unknown recovery root");
                }
            }
        } catch (java.nio.file.DirectoryIteratorException e) {
            throw e.getCause();
        }
        return retained;
    }

    private static List<String> recoveryTargets(Properties tx, Set<String> originals, File previous) throws IOException {
        List<String> targets = parseRecoveryRoots(tx.getProperty("roots"));
        if (originals != null && (targets == null || !targets.containsAll(originals))) {
            throw new IOException("Invalid swap scope");
        }
        List<String> retained = retainedRoots(previous);
        if (targets != null && !targets.containsAll(retained)) throw new IOException("Unexpected old root");

        // Legacy markers cannot identify newly created directories. Only a retained original
        // authorizes a move, even if the marker names additional targets.
        return originals == null ? retained : targets;
    }

    private static void validateTransactionHeader(Properties tx) throws IOException {
        if (tx == null || ambiguousScope(tx)) throw new IOException("Ambiguous transaction metadata");
        String state = tx.getProperty("state");
        if (!"SWAPPING".equals(state) && !"COMMITTED".equals(state) && !"RECOVERED".equals(state)) {
            throw new IOException("Unknown transaction state");
        }
        for (String key : new String[]{"rollback", "clear_all", "needs_health_marker"}) {
            if (tx.containsKey(key) && parseStrictBoolean(tx.getProperty(key)) == null) {
                throw new IOException("Invalid transaction flag");
            }
        }
        if ((tx.containsKey("transaction_id") && tx.getProperty("transaction_id").trim().isEmpty())
                || ("true".equals(tx.getProperty("clear_all")) && !"true".equals(tx.getProperty("rollback")))
                || ("true".equals(tx.getProperty("needs_health_marker"))
                        && (!"COMMITTED".equals(state) || "true".equals(tx.getProperty("rollback"))))) {
            throw new IOException("Inconsistent transaction metadata");
        }
    }

    private static Properties pendingIdentity(File slot) throws IOException {
        BasicFileAttributes info = attributesIfPresent(slot);
        if (info == null) return null;
        if (!info.isDirectory()) throw new IOException("Invalid pending directory");
        File marker = new File(slot, READY_MARKER_NAME);
        if (attributesIfPresent(marker) == null) {
            // A cleanup retry can encounter an empty directory after removing its marker.
            if (!retainedRoots(slot).isEmpty()) throw new IOException("Unidentified pending data");
            return null;
        }
        Properties ready = readImportProperties(marker);
        if (ready == null || ambiguousScope(ready) || ready.getProperty("transaction_id", "").trim().isEmpty()) {
            throw new IOException("Ambiguous pending identity");
        }
        return ready;
    }

    // All originals move out before payload directories move in. A root still in the matching
    // slot, or omitted by a rollback, cannot explain a live directory that we would discard.
    private static Set<String> possibleIncoming(Properties tx, List<String> targets, boolean exact,
            File pending, File oldPending) throws IOException {
        String id = tx.getProperty("transaction_id", "").trim();
        boolean committed = "COMMITTED".equals(tx.getProperty("state"));
        boolean clear = "true".equals(tx.getProperty("clear_all"));
        Set<String> incoming = new HashSet<>(Arrays.asList(SAVE_ARCHIVE_WHITELIST));
        boolean matched = false;
        int unrelated = 0;
        for (File slot : new File[]{pending, oldPending}) {
            Properties ready = pendingIdentity(slot);
            if (ready == null) continue;
            if (!id.equals(ready.getProperty("transaction_id").trim())) {
                if (++unrelated > 1) throw new IOException("Multiple unrelated pending tasks");
                continue;
            }
            if (matched) throw new IOException("Repeated pending transaction");
            matched = true;
            for (String key : new String[]{"rollback", "clear_all"}) {
                String value = ready.getProperty(key);
                if (value != null && (parseStrictBoolean(value) == null
                        || (tx.containsKey(key) && !value.equals(tx.getProperty(key))))) {
                    throw new IOException("Conflicting pending flags");
                }
            }
            boolean rollback = "true".equals(ready.getProperty("rollback", tx.getProperty("rollback")));
            clear |= "true".equals(ready.getProperty("clear_all"));
            List<String> payload = parseRecoveryRoots(ready.getProperty("roots"));
            if (payload == null || (clear && !rollback)) throw new IOException("Invalid pending payload");
            if (ready.containsKey("file_count")) {
                Integer count = parseNonNegativeInt(ready.getProperty("file_count"));
                if (count == null || count > MAX_IMPORT_FILES || (clear ? count != 0 : count < payload.size())) {
                    throw new IOException("Invalid pending file count");
                }
            }
            List<String> expected = rollback ? Arrays.asList(SAVE_ARCHIVE_WHITELIST) : payload;
            if (targets != null && (!expected.containsAll(targets) || (exact && targets.size() != expected.size()))) {
                throw new IOException("Swap scope conflicts with matching pending task");
            }
            incoming.retainAll(payload);
            List<String> staged = retainedRoots(slot, true);
            if ((!staged.isEmpty() && (committed || clear)) || !payload.containsAll(staged)) {
                throw new IOException("Staged payload contradicts transaction");
            }
            // Incoming moves follow marker order. Only terminal cleanup may delete some
            // of the remaining staged roots without moving them into the live tree.
            boolean reachedStaged = false;
            for (String root : payload) {
                if (staged.contains(root)) {
                    reachedStaged = true;
                    incoming.remove(root);
                } else if (reachedStaged && "SWAPPING".equals(tx.getProperty("state"))) {
                    throw new IOException("Out-of-order incoming directories");
                }
            }
            if (committed && !clear) {
                for (String root : payload) {
                    if (!recoveryDirectory(slot.getParentFile(), root)) throw new IOException("Missing installed payload");
                }
            }
        }
        if (clear) incoming.clear();
        return incoming;
    }

    private static void verifyTerminalEvidence(File dataRoot, Properties tx, File previous,
            File pending, File oldPending) throws IOException {
        boolean recovered = "RECOVERED".equals(tx.getProperty("state"));
        List<String> retained = retainedRoots(previous);
        List<String> targets = parseRecoveryRoots(tx.getProperty("roots"));
        Set<String> originals = originalRoots(tx);
        if ((tx.containsKey("roots") && targets == null)
                || (recovered && !retained.isEmpty())
                || (originals != null && !originals.containsAll(retained))
                || (targets != null && (!targets.containsAll(retained)
                        || (originals != null && !targets.containsAll(originals))))) {
            throw new IOException("Terminal state contradicts retained originals");
        }
        Set<String> incoming = possibleIncoming(tx, targets, true, pending, oldPending);
        List<String> quarantined = retainedRoots(new File(dataRoot, FAILED_INCOMING_DIR));
        if (!incoming.containsAll(quarantined) || (!recovered && !quarantined.isEmpty())) {
            throw new IOException("Terminal state contradicts quarantined payload");
        }
        if (recovered) return;
        // COMMITTED permits partial cleanup, but every known installed root must be live.
        if ("false".equals(tx.getProperty("rollback"))) {
            for (String root : targets != null ? targets : retained) {
                if (!recoveryDirectory(dataRoot, root)) throw new IOException("Missing committed root");
            }
        }
    }

    // Legacy markers without this field cannot distinguish unmoved roots from absent ones.
    private static Set<String> originalRoots(Properties transaction) throws IOException {
        if (transaction == null || !transaction.containsKey("originally_present_roots")) return null;
        String csv = transaction.getProperty("originally_present_roots");
        Set<String> roots = parseWhitelistRootsAllowEmpty(csv);
        if (roots == null || (!"RECOVERED".equals(transaction.getProperty("state"))
                && !roots.isEmpty() && roots.size() != csv.split(",", -1).length)) {
            throw new IOException("Invalid original directory list");
        }
        return roots;
    }

    private static boolean recoveryDirectory(File base, String root) throws IOException {
        File dir = new File(base, root);
        for (File parent = dir.getParentFile(); !parent.equals(base); parent = parent.getParentFile()) {
            BasicFileAttributes info = attributesIfPresent(parent);
            if (info != null && !info.isDirectory()) throw new IOException("Invalid recovery parent");
        }
        BasicFileAttributes info = attributesIfPresent(dir);
        if (info == null) return false;
        if (!info.isDirectory() || !Files.isReadable(dir.toPath()) || !Files.isExecutable(dir.toPath())) {
            throw new IOException("Inaccessible recovery directory");
        }
        return true;
    }

    private static void verifyRestoredRoots(File dataRoot, Set<String> originals) throws IOException {
        if (originals == null) return;
        for (String root : originals) {
            if (!recoveryDirectory(dataRoot, root)) throw new IOException("Missing restored directory");
        }
    }

    private static void recoverSwapFromPrevDir(
            File dataRoot, File prevDir, List<String> roots, Set<String> originals, Set<String> incoming) throws IOException {
        if (originals != null && !roots.containsAll(originals)) throw new IOException("Invalid recovery scope");
        BasicFileAttributes previous = attributesIfPresent(prevDir);
        if (previous != null && !previous.isDirectory()) throw new IOException("Invalid recovery source");

        // Check every root before moving even the first one. A previous attempt may already
        // have restored some originals, or the interruption may have preceded their first move.
        File failedIncoming = new File(dataRoot, FAILED_INCOMING_DIR);
        BasicFileAttributes failed = attributesIfPresent(failedIncoming);
        List<String> quarantined = failed != null && failed.isDirectory()
                ? retainedRoots(failedIncoming) : Collections.emptyList();
        if (!incoming.containsAll(quarantined) || (originals != null && !roots.containsAll(quarantined))) {
            throw new IOException("Quarantine conflicts with incoming payload");
        }
        Set<String> restore = new HashSet<>();
        Set<String> quarantine = new HashSet<>();
        for (String root : roots) {
            boolean saved = recoveryDirectory(prevDir, root);
            boolean live = recoveryDirectory(dataRoot, root);
            boolean absent = originals != null && !originals.contains(root);
            if (saved && absent) throw new IOException("Unexpected previous directory");
            if (!saved && !live && originals != null && !absent) throw new IOException("Missing original directory");
            if (saved) restore.add(root);
            if (live && (saved || absent)) {
                if (!incoming.contains(root) || quarantined.contains(root)) {
                    throw new IOException("Live root cannot be incoming data");
                }
                quarantine.add(root);
            }
        }

        for (String root : roots) {
            File dstLive = new File(dataRoot, root);
            if (quarantine.contains(root)) {
                File slot = new File(failedIncoming, root);
                if (!ensureDir(slot.getParentFile()) || attributesIfPresent(slot) != null) {
                    throw new IOException("Failed to create quarantine dir for " + root);
                }
                moveDirectoryStrict(dstLive, slot);
            }
            if (restore.contains(root)) {
                if (!ensureDir(dstLive.getParentFile())) {
                    throw new IOException("Failed to prepare parent for restoring " + root);
                }
                moveDirectoryStrict(new File(prevDir, root), dstLive);
            }
        }
        verifyRestoredRoots(dataRoot, originals);
    }

    static boolean validatePendingTreeStrict(File dir, Set<String> roots, int count) {
        try {
            if (dir == null) return false;
            collectPendingFiles(dir, roots, count);
            return true;
        } catch (IOException e) {
            return false;
        }
    }

    // walkFileTree propagates failed stat, directory open and iteration through SimpleFileVisitor.
    // Only observed structural conflicts qualify for retirement.
    private static List<String> collectPendingFiles(File dir, Set<String> roots, int count) throws IOException {
        Path base = dir.toPath();
        Set<String> actual = new HashSet<>();
        List<String> files = new ArrayList<>();
        Files.walkFileTree(base, new SimpleFileVisitor<Path>() {
            @Override public FileVisitResult preVisitDirectory(Path path, BasicFileAttributes attrs)
                    throws IOException {
                if (path.equals(base)) return FileVisitResult.CONTINUE;
                String name = base.relativize(path).toString();
                if ("tome".equals(name)) {
                    if (!roots.contains("tome/save")) throw new InvalidTask("Unexpected tome directory");
                } else if (!roots.contains(name)) {
                    String root = matchWhitelistRoot(name);
                    if (root == null || !roots.contains(root)) throw new InvalidTask("Unexpected import directory");
                }
                return FileVisitResult.CONTINUE;
            }

            @Override public FileVisitResult visitFile(Path path, BasicFileAttributes attrs) throws IOException {
                if (!attrs.isRegularFile()) throw new InvalidTask("Unexpected import file type");
                String name = base.relativize(path).toString();
                if (READY_MARKER_NAME.equals(name)) return FileVisitResult.CONTINUE;
                String root = matchWhitelistRoot(name);
                if (root == null || !roots.contains(root) || files.size() >= count || files.size() >= MAX_IMPORT_FILES
                        || !name.equals(normalizeImportEntryPath(name))) {
                    throw new InvalidTask("Unexpected import file");
                }
                files.add(name);
                actual.add(root);
                return FileVisitResult.CONTINUE;
            }
        });
        if (!actual.equals(roots) || files.size() != count) throw new InvalidTask("Inconsistent import tree");
        return files;
    }

    private static boolean createPreImportBackup(File filesDir, File dataRoot) {
        File backupsDir = new File(filesDir, BACKUPS_SUBDIR);
        if (!ensureDir(backupsDir)) {
            return false;
        }
        File backupZip = new File(backupsDir, BACKUP_ZIP_NAME);
        File backupEmpty = new File(backupsDir, BACKUP_EMPTY_NAME);

        List<ArchiveEntrySource> sources = new ArrayList<>();
        long[] totalBytes = new long[] { 0L };
        if (dataRoot.isDirectory()) {
            try {
                scanWhitelistedTree(dataRoot, sources, totalBytes, MAX_ARCHIVE_FILES, MAX_ARCHIVE_UNCOMPRESSED_BYTES);
            } catch (IOException e) {
                return false;
            }
        }

        if (sources.isEmpty()) {
            File tmpEmpty = null;
            try {
                tmpEmpty = File.createTempFile(".before-import-empty-", ".tmp", backupsDir);
                writeUtf8File(tmpEmpty, "empty=true\n");
                Files.move(tmpEmpty.toPath(), backupEmpty.toPath(), StandardCopyOption.REPLACE_EXISTING);
                if (backupZip.exists() && !backupZip.delete()) {
                    return false;
                }
                return true;
            } catch (IOException e) {
                if (tmpEmpty != null) {
                    //noinspection ResultOfMethodCallIgnored
                    tmpEmpty.delete();
                }
                return false;
            }
        }

        File tmpZip = null;
        try {
            tmpZip = File.createTempFile(".before-import-", ".zip.tmp", backupsDir);
            writeZipArchiveStrict(tmpZip, sources, MAX_ARCHIVE_UNCOMPRESSED_BYTES);
            // Self-verify that the backup archive passes the exact importer validation (M43).
            if (!validateSavesZipFile(tmpZip, MAX_IMPORT_FILES, MAX_IMPORT_BYTES)) {
                //noinspection ResultOfMethodCallIgnored
                tmpZip.delete();
                return false;
            }
            Files.move(tmpZip.toPath(), backupZip.toPath(), StandardCopyOption.REPLACE_EXISTING);
            if (backupEmpty.exists() && !backupEmpty.delete()) {
                return false;
            }
            return true;
        } catch (IOException e) {
            if (tmpZip != null) {
                //noinspection ResultOfMethodCallIgnored
                tmpZip.delete();
            }
            return false;
        }
    }

    private static void writePropertiesAtomic(File dir, File target, Properties props) throws IOException {
        File tmp = File.createTempFile(".te4-props-", ".tmp", dir);
        boolean moved = false;
        try {
            StringWriter sw = new StringWriter();
            props.store(sw, null);
            try (FileOutputStream fos = new FileOutputStream(tmp, false)) {
                fos.write(sw.toString().getBytes(StandardCharsets.UTF_8));
                fos.flush();
                fos.getFD().sync();
            }
            Files.move(tmp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING);
            moved = true;
        } finally {
            if (!moved) {
                //noinspection ResultOfMethodCallIgnored
                tmp.delete();
            }
        }
    }

    private static BasicFileAttributes attributes(File file) throws IOException {
        return Files.readAttributes(file.toPath(), BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
    }

    private static BasicFileAttributes attributesIfPresent(File file) throws IOException {
        try {
            return attributes(file);
        } catch (NoSuchFileException missing) {
            return null;
        }
    }

    // Properties.load normally hides duplicate keys by taking the last value.
    private static final class ImportProperties extends Properties {
        boolean duplicateScope;

        @Override public synchronized Object put(Object key, Object value) {
            Object old = super.put(key, value);
            if (old != null && ("roots".equals(key) || "originally_present_roots".equals(key)
                    || "transaction_id".equals(key) || "rollback".equals(key) || "state".equals(key)
                    || "clear_all".equals(key) || "needs_health_marker".equals(key)
                    || "file_count".equals(key))) duplicateScope = true;
            return old;
        }
    }

    private static boolean ambiguousScope(Properties properties) {
        return properties instanceof ImportProperties && ((ImportProperties) properties).duplicateScope;
    }

    private static Properties readImportProperties(File file) throws IOException {
        BasicFileAttributes info = attributesIfPresent(file);
        if (info == null || !info.isRegularFile() || info.size() > 65536) return null;
        byte[] bytes = Files.readAllBytes(file.toPath());
        if (bytes.length != info.size()) throw new IOException("Import marker changed during read");
        try {
            Properties props = new ImportProperties();
            props.load(new StringReader(new String(bytes, StandardCharsets.UTF_8)));
            return props;
        } catch (IllegalArgumentException malformed) {
            return null;
        }
    }

    private static Properties parsePropertiesStrict(File file) {
        try {
            return readImportProperties(file);
        } catch (IOException e) {
            return null;
        }
    }

    private static Boolean parseStrictBoolean(String val) {
        if ("true".equals(val)) {
            return Boolean.TRUE;
        }
        if ("false".equals(val)) {
            return Boolean.FALSE;
        }
        return null;
    }

    private static Integer parseNonNegativeInt(String val) {
        if (val == null || val.trim().isEmpty()) {
            return null;
        }
        try {
            int n = Integer.parseInt(val.trim());
            return (n >= 0) ? n : null;
        } catch (NumberFormatException e) {
            return null;
        }
    }

    private static Set<String> parseWhitelistRootsAllowEmpty(String csv) {
        if (csv == null) {
            return null;
        }
        String trimmed = csv.trim();
        if (trimmed.isEmpty()) {
            return new HashSet<>();
        }
        List<String> parsed = parseWhitelistRoots(trimmed);
        return (parsed != null) ? new HashSet<>(parsed) : null;
    }

    private static List<String> parseRecoveryRoots(String csv) {
        List<String> roots = parseWhitelistRoots(csv);
        // Legacy ZIP staging tolerates duplicates. A recovery scope must be unambiguous.
        return roots != null && roots.size() == csv.split(",", -1).length ? roots : null;
    }

    private static List<String> parseWhitelistRoots(String csv) {
        if (csv == null || csv.trim().isEmpty()) {
            return null;
        }
        Set<String> allowed = new HashSet<>(Arrays.asList(SAVE_ARCHIVE_WHITELIST));
        List<String> out = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        for (String raw : csv.split(",", -1)) {
            String item = raw.trim();
            if (!allowed.contains(item)) {
                return null;
            }
            if (seen.add(item)) {
                out.add(item);
            }
        }
        return out;
    }

    private static String joinRoots(Iterable<String> roots) {
        StringBuilder sb = new StringBuilder();
        for (String r : roots) {
            if (sb.length() > 0) {
                sb.append(',');
            }
            sb.append(r);
        }
        return sb.toString();
    }

    private static void moveDirectoryStrict(File src, File dst) throws IOException {
        try {
            Files.move(src.toPath(), dst.toPath(), StandardCopyOption.REPLACE_EXISTING);
        } catch (IOException e) {
            if (!src.renameTo(dst)) {
                throw e;
            }
        }
    }

    /**
     * Recursively deletes {@code target}, checking every child and root delete return value (N290).
     */
    static boolean deleteRecursivelyStrict(File target) {
        if (target == null || !present(target)) {
            return true;
        }
        if (Files.isSymbolicLink(target.toPath())) {
            return target.delete() || !present(target);
        }
        boolean ok = true;
        if (target.isDirectory()) {
            File[] children = target.listFiles();
            if (children == null) {
                return false;
            }
            for (File child : children) {
                if (!deleteRecursivelyStrict(child)) {
                    ok = false;
                }
            }
        }
        if (!target.delete() && present(target)) {
            ok = false;
        }
        return ok;
    }

    static void deleteRecursively(File target) {
        if (target == null || !target.exists()) {
            return;
        }
        if (Files.isSymbolicLink(target.toPath())) {
            //noinspection ResultOfMethodCallIgnored
            target.delete();
            return;
        }
        if (target.isDirectory()) {
            File[] children = target.listFiles();
            if (children != null) {
                for (File child : children) {
                    deleteRecursively(child);
                }
            }
        }
        //noinspection ResultOfMethodCallIgnored
        target.delete();
    }
}
