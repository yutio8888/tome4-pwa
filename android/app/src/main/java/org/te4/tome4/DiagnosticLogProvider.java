package org.te4.tome4;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.ParcelFileDescriptor;
import android.os.ProxyFileDescriptorCallback;
import android.os.SystemClock;
import android.os.storage.StorageManager;
import android.provider.OpenableColumns;
import android.system.ErrnoException;
import android.system.OsConstants;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.IOException;
import java.util.List;
import java.util.regex.Pattern;

/**
 * Zero-dependency read-only ContentProvider for sharing exported ToME4
 * diagnostic log files via system ACTION_SEND without requiring storage
 * permissions or AndroidX FileProvider.
 */
public class DiagnosticLogProvider extends ContentProvider {
    private static final Pattern SAFE_TXT_NAME_PATTERN = Pattern.compile("^[A-Za-z0-9][A-Za-z0-9._-]*\\.txt$");
    private static final Pattern SAFE_ZIP_NAME_PATTERN = Pattern.compile("^[A-Za-z0-9][A-Za-z0-9._-]*\\.zip$");

    // Reserve an internal, non-file alias. An expired grant must never resolve to a disk file.
    static final class Shares {
        static final long LIFETIME_MS = 10 * 60 * 1000L;
        private RecentCrash.Share current;
        private long published;

        synchronized void publish(RecentCrash.Share share, long now) {
            current = share;
            published = now;
        }

        synchronized void discard(String alias) {
            if (current != null && current.alias.equals(alias)) current = null;
        }

        synchronized RecentCrash.Share resolve(String bucket, String name, long now) throws FileNotFoundException {
            if (!DiagnosticLogManager.BUCKET_INTERNAL.equals(bucket)) return null;
            if (name.startsWith("tome4-log-crash-")) throw new FileNotFoundException("Report requires a snapshot");
            if (!name.startsWith("tome4-share-")) return null;
            if (current == null || !current.alias.equals(name)) throw new FileNotFoundException("Unknown report");
            if (now < published || now - published >= LIFETIME_MS) {
                current = null;
                throw new FileNotFoundException("Expired report");
            }
            return current;
        }

        int read(String alias, long now, long offset, int size, byte[] data) throws FileNotFoundException {
            if (offset < 0 || size < 0 || size > data.length) throw new IllegalArgumentException("Invalid range");
            RecentCrash.Share share = resolve(DiagnosticLogManager.BUCKET_INTERNAL, alias, now);
            if (share == null) throw new FileNotFoundException("Invalid alias");
            return share.read(offset, size, data);
        }
    }

    // One lazily started looper for all read callbacks. No producer waits for a recipient.
    private static final class Reads {
        static final Handler HANDLER;
        static {
            HandlerThread thread = new HandlerThread("DiagnosticReportReads");
            thread.start();
            HANDLER = new Handler(thread.getLooper());
        }
    }

    // An open descriptor retains only its alias, never the report or an Activity.
    private static final class ReportReader extends ProxyFileDescriptorCallback {
        private final String alias;

        ReportReader(String alias) { this.alias = alias; }

        @Override public long onGetSize() throws ErrnoException {
            try {
                return SHARES.resolve(DiagnosticLogManager.BUCKET_INTERNAL, alias, SystemClock.elapsedRealtime()).size();
            } catch (FileNotFoundException expired) {
                throw new ErrnoException("Expired report", OsConstants.ENOENT);
            }
        }

        @Override public int onRead(long offset, int size, byte[] data) throws ErrnoException {
            try {
                return SHARES.read(alias, SystemClock.elapsedRealtime(), offset, size, data);
            } catch (FileNotFoundException expired) {
                throw new ErrnoException("Expired report", OsConstants.ENOENT);
            } catch (IllegalArgumentException invalid) {
                throw new ErrnoException("Invalid report range", OsConstants.EINVAL);
            }
        }

        @Override public void onRelease() {
            // Other readers may still use the same grant until it expires.
        }
    }

    private static final Shares SHARES = new Shares();

    static void publish(RecentCrash.Share share) {
        String alias = share.alias;
        SHARES.publish(share, SystemClock.elapsedRealtime());
        new android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(
                () -> SHARES.discard(alias), Shares.LIFETIME_MS);
    }

    static void discard(String alias) { SHARES.discard(alias); }

    private static RecentCrash.Share sharedReport(Uri uri) throws FileNotFoundException {
        if (uri == null) throw new FileNotFoundException("Missing URI");
        List<String> parts = uri.getPathSegments();
        if (parts.size() != 2) throw new FileNotFoundException("Invalid URI");
        return SHARES.resolve(parts.get(0), parts.get(1), SystemClock.elapsedRealtime());
    }

    @Override
    public boolean onCreate() {
        return true;
    }

    private File resolveSafeLogFile(Uri uri) throws FileNotFoundException {
        Context ctx = getContext();
        if (ctx == null || uri == null) {
            throw new FileNotFoundException("Missing context or URI");
        }
        List<String> segments = uri.getPathSegments();
        if (segments == null || segments.size() != 2) {
            throw new SecurityException("Invalid diagnostic log URI path");
        }
        File[] logRoots = DiagnosticLogManager.getCandidateLogDirs(ctx);
        File[] exportRoots = DiagnosticLogManager.getCandidateExportDirs(ctx);
        return resolveSafeFileFromRoots(
                logRoots[0], logRoots[1], exportRoots[0], exportRoots[1], segments.get(0), segments.get(1));
    }

    static File resolveSafeLogFileFromRoots(File extRoot, File intRoot, String bucket, String fileName)
            throws FileNotFoundException {
        return resolveSafeFileFromRoots(extRoot, intRoot, null, null, bucket, fileName);
    }

    static File resolveSafeFileFromRoots(
            File extLogRoot,
            File intLogRoot,
            File extExportRoot,
            File intExportRoot,
            String bucket,
            String fileName) throws FileNotFoundException {
        File root;
        Pattern namePattern;
        if (DiagnosticLogManager.BUCKET_EXTERNAL.equals(bucket)) {
            root = extLogRoot;
            namePattern = SAFE_TXT_NAME_PATTERN;
        } else if (DiagnosticLogManager.BUCKET_INTERNAL.equals(bucket)) {
            root = intLogRoot;
            namePattern = SAFE_TXT_NAME_PATTERN;
        } else if (DiagnosticLogManager.BUCKET_SAVE_EXTERNAL.equals(bucket)) {
            root = extExportRoot;
            namePattern = SAFE_ZIP_NAME_PATTERN;
        } else if (DiagnosticLogManager.BUCKET_SAVE_INTERNAL.equals(bucket)) {
            root = intExportRoot;
            namePattern = SAFE_ZIP_NAME_PATTERN;
        } else {
            throw new SecurityException("Invalid diagnostic provider bucket");
        }
        if (fileName == null || !namePattern.matcher(fileName).matches() || fileName.contains("..")) {
            throw new SecurityException("Invalid diagnostic provider file name");
        }
        if (root == null || !root.isDirectory()) {
            throw new FileNotFoundException("Diagnostic provider root unavailable");
        }
        try {
            File canonicalRoot = root.getCanonicalFile();
            File candidate = new File(canonicalRoot, fileName).getCanonicalFile();
            if (!canonicalRoot.equals(candidate.getParentFile())) {
                throw new SecurityException("Path traversal rejected");
            }
            if (candidate.isFile() && candidate.canRead()) {
                return candidate;
            }
        } catch (IOException e) {
            throw new FileNotFoundException("Diagnostic provider I/O error: " + fileName);
        }
        throw new FileNotFoundException("Diagnostic provider file not found: " + fileName);
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        if (mode == null || !"r".equals(mode)) {
            throw new SecurityException("Read-only provider");
        }
        RecentCrash.Share share = sharedReport(uri);
        if (share != null) {
            Context context = getContext();
            StorageManager storage = context == null ? null : context.getSystemService(StorageManager.class);
            if (storage == null) throw new FileNotFoundException("Storage service unavailable");
            try {
                return storage.openProxyFileDescriptor(ParcelFileDescriptor.MODE_READ_ONLY,
                        new ReportReader(share.alias), Reads.HANDLER);
            } catch (IOException | RuntimeException unavailable) {
                throw new FileNotFoundException("Cannot open shared report");
            }
        }
        File file = resolveSafeLogFile(uri);
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY);
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] selectionArgs, String sortOrder) {
        String displayName;
        long size;
        try {
            RecentCrash.Share share = sharedReport(uri);
            if (share != null) {
                displayName = "tome4-crash.txt";
                size = share.size();
            } else {
                File file = resolveSafeLogFile(uri);
                displayName = file.getName();
                size = file.length();
            }
        } catch (FileNotFoundException | SecurityException e) {
            return null;
        }
        String[] cols = (projection != null && projection.length > 0)
                ? projection
                : new String[] { OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE };
        String[] outCols = new String[cols.length];
        Object[] values = new Object[cols.length];
        int count = 0;
        for (String col : cols) {
            if (OpenableColumns.DISPLAY_NAME.equals(col)) {
                outCols[count] = OpenableColumns.DISPLAY_NAME;
                values[count] = displayName;
                count++;
            } else if (OpenableColumns.SIZE.equals(col)) {
                outCols[count] = OpenableColumns.SIZE;
                values[count] = size;
                count++;
            }
        }
        String[] finalCols = new String[count];
        Object[] finalVals = new Object[count];
        System.arraycopy(outCols, 0, finalCols, 0, count);
        System.arraycopy(values, 0, finalVals, 0, count);
        MatrixCursor cursor = new MatrixCursor(finalCols, 1);
        cursor.addRow(finalVals);
        return cursor;
    }

    @Override
    public String getType(Uri uri) {
        if (uri != null) {
            List<String> segments = uri.getPathSegments();
            if (segments != null && segments.size() == 2) {
                String bucket = segments.get(0);
                if (DiagnosticLogManager.BUCKET_SAVE_EXTERNAL.equals(bucket)
                        || DiagnosticLogManager.BUCKET_SAVE_INTERNAL.equals(bucket)) {
                    return "application/zip";
                }
            }
        }
        return "text/plain";
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        throw new UnsupportedOperationException("Read-only provider");
    }

    @Override
    public int delete(Uri uri, String selection, String[] selectionArgs) {
        throw new UnsupportedOperationException("Read-only provider");
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] selectionArgs) {
        throw new UnsupportedOperationException("Read-only provider");
    }
}
