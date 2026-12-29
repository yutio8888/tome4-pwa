package org.te4.tome4;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.zip.ZipFile;

import static org.te4.tome4.DiagnosticLogManager.*;
import static org.te4.tome4.RecentCrash.*;

/** Run with current Android Java sources and the platform jar. No Android runtime or device. */
public class android_recent_crash_host_test {
    private static final long T = 1700000000000L;
    private static final String SECRET = "private-character-name";
    private static int checks;

    private static void check(boolean condition, String label) {
        if (!condition) throw new AssertionError(label);
        checks++;
    }

    private static File write(File parent, String name, String text) throws IOException {
        File file = new File(parent, name);
        Files.createDirectories(parent.toPath());
        Files.write(file.toPath(), text.getBytes(StandardCharsets.UTF_8));
        return file;
    }

    private static ExportResult unexpected() {
        throw new AssertionError("Unexpected regeneration of a report");
    }

    private static void diagnosticPriority() throws Exception {
        DiagnosticRequests<Object> requests = new DiagnosticRequests<>();
        Object normal = requests.begin(null);
        check(normal != null && requests.begin(null) == null
                && requests.deliver(normal, null, false, false), "ordinary export delivers once");
        check(!requests.deliver(normal, null, false, false), "normal callback cannot replay");
        check(!requests.deliver(requests.begin(null), null, false, true), "normal result respects prompt");

        Object pending = requests.begin(null);
        Object fatal = new Object();
        check(requests.reserveFatal() && !requests.normal() && requests.begin(null) == null,
                "fatal reservation suppresses queued prompt and banner before window creation");
        check(requests.bind(fatal) && !requests.reserveFatal() && !requests.bind(new Object()),
                "duplicate fatal signal cannot replace window or wait");
        Object latest = requests.begin(fatal);
        check(latest != null && !requests.finish(pending) && requests.begin(fatal) == null,
                "fatal export supersedes pending preview without stale release");
        check(!requests.deliver(latest, new Object(), true, false), "stale window cannot consume current result");
        check(requests.deliver(latest, fatal, true, true), "visible fatal window wins over earlier history");
        check(!requests.deliver(latest, fatal, true, false), "cancelled choice cannot replay");
        check(requests.begin(new Object()) == null && !requests.deliver(requests.begin(fatal), fatal, false, false),
                "wrong or hidden fatal window cannot present a chooser");
        check(requests.deliver(requests.begin(fatal), fatal, true, false), "explicit retry after cancellation");
        Object dropped = requests.begin(fatal);
        requests.close();
        requests.awaitExit();
        check(!requests.deliver(dropped, fatal, true, false) && !requests.normal() && requests.window() == null,
                "exit releases native wait and suppresses stale work");

        DiagnosticRequests<Object> first = new DiagnosticRequests<>();
        check(first.reserveFatal() && first.bind(fatal) && !first.normal() && first.begin(null) == null,
                "fatal before history blocks subsequent normal requests");
        check(first.deliver(first.begin(fatal), fatal, true, false), "fatal-first export remains available");
        first.close();
        DiagnosticRequests<Object> destroyed = new DiagnosticRequests<>();
        destroyed.reserveFatal();
        destroyed.close();
        destroyed.awaitExit();
        check(!destroyed.bind(fatal), "destroyed before dialog show");
    }

    private static void rejectDocument(File report, File logs, byte[] receipt) throws Exception {
        try {
            writeDocument(report, logs, true, receipt, () -> {
                throw new AssertionError("Invalid report opened destination");
            });
            throw new AssertionError("Invalid report accepted");
        } catch (Invalid expected) { checks++; }
    }

    private static void documentIdentity(RecentCrash saved, File logs, File manual) throws Exception {
        File file = saved.report(logs);
        byte[] original = saved.verifiedBytes(logs);
        byte[] restored = saved.receipt().clone();
        check(restored.length <= 256, "recreation stores only bounded metadata");
        rejectDocument(file, logs, null);
        rejectDocument(manual, logs, restored);
        byte[] corrupt = restored.clone();
        corrupt[7] ^= 1;
        rejectDocument(file, logs, corrupt);
        Files.delete(file.toPath());
        rejectDocument(file, logs, restored);
        byte[] substitute = original.clone();
        substitute[0] ^= 1;
        Files.write(file.toPath(), substitute);
        rejectDocument(file, logs, restored);
        Files.write(file.toPath(), original);
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
        writeDocument(file, logs, true, restored, () -> {
            Files.write(file.toPath(), substitute);
            return out;
        });
        check(Arrays.equals(out.toByteArray(), original), "write exact verified bytes even after path changes");
        Files.write(file.toPath(), original);
        out.reset();
        writeDocument(manual, logs, false, null, () -> out);
        check(Arrays.equals(out.toByteArray(), Files.readAllBytes(manual.toPath())), "manual export streams normally");
    }

    private static void unavailable(DiagnosticLogProvider.Shares shares, String alias, long now) throws Exception {
        try {
            shares.resolve(BUCKET_INTERNAL, alias, now);
            throw new AssertionError("Expired or unbound report fell back to a path");
        } catch (java.io.FileNotFoundException expected) { checks++; }
    }

    private static void shareIdentity(RecentCrash saved, File logs, File manual) throws Exception {
        DiagnosticLogProvider.Shares shares = new DiagnosticLogProvider.Shares();
        File file = saved.report(logs);
        byte[] original = saved.verifiedBytes(logs);
        RecentCrash.Share first = saved.prepareShare(logs);
        check(first != null && first.size() == original.length && !new File(logs, first.alias).exists(),
                "on-demand share has no disk copy");
        shares.publish(first, T);
        check(shares.resolve(BUCKET_INTERNAL, manual.getName(), T) == null
                && shares.resolve(BUCKET_SAVE_INTERNAL, "archive.zip", T) == null
                && shares.resolve(BUCKET_EXTERNAL, first.alias, T) == null,
                "ordinary files retain existing resolution and other buckets cannot read the snapshot");
        unavailable(shares, file.getName(), T);
        byte[] substitute = original.clone();
        substitute[0] ^= 1;
        Files.delete(file.toPath());
        Files.write(file.toPath(), substitute);
        check(saved.prepareShare(logs) == null, "replacement before sharing fails verification");
        java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
        shares.resolve(BUCKET_INTERNAL, first.alias, T + 1).writeTo(out);
        check(Arrays.equals(out.toByteArray(), original), "delayed recipient reads only selected bytes");
        Files.delete(file.toPath());
        check(saved.prepareShare(logs) == null && shares.resolve(BUCKET_INTERNAL, first.alias, T + 2) == first,
                "cleanup prevents new sharing but does not break an active grant");
        Files.write(file.toPath(), original);
        RecentCrash.Share second = saved.prepareShare(logs);
        shares.publish(second, T + 3);
        shares.discard(first.alias);
        unavailable(shares, first.alias, T + 4);
        check(shares.resolve(BUCKET_INTERNAL, second.alias, T + 4) == second, "stale cleanup cannot revoke retry");
        unavailable(new DiagnosticLogProvider.Shares(), second.alias, T + 4);
        unavailable(shares, second.alias, T + 3 + DiagnosticLogProvider.Shares.LIFETIME_MS);
        RecentCrash.Share cancelled = saved.prepareShare(logs);
        shares.publish(cancelled, T + 5);
        shares.discard(cancelled.alias);
        unavailable(shares, cancelled.alias, T + 6);
    }

    private static void proxyReads(File logs) throws Exception {
        File file = newReport(logs);
        byte[] original = new byte[1024 * 1024];
        for (int i = 0; i < original.length; i++) original[i] = (byte) (i * 37);
        Files.write(file.toPath(), original);
        RecentCrash event = capture(T, Stage.LOAD, file);
        DiagnosticLogProvider.Shares shares = new DiagnosticLogProvider.Shares();
        RecentCrash.Share first = event.prepareShare(logs);
        shares.publish(first, T);
        String idle = first.alias;
        RecentCrash.Share next = event.prepareShare(logs);
        shares.publish(next, T + 10);
        Files.delete(file.toPath());
        byte[] buffer = new byte[4096];
        try {
            shares.read(idle, T + 5, 0, buffer.length, buffer);
            throw new AssertionError("Late callback read a replacement");
        } catch (java.io.FileNotFoundException expected) { checks++; }
        String alias = next.alias;
        check(shares.read(alias, T + 11, 0, 0, buffer) == 0
                && shares.read(alias, T + 11, Long.MAX_VALUE, 10, buffer) == 0, "zero length and EOF");
        check(shares.read(alias, T + 11, original.length - 3, buffer.length, buffer) == 3
                && buffer[2] == original[original.length - 1], "short final range");
        check(shares.read(alias, T + 11, 0, buffer.length, buffer) == buffer.length
                && Arrays.equals(buffer, Arrays.copyOf(original, buffer.length)), "independent read from start");
        buffer[0] ^= 1;
        check(shares.read(alias, T + 11, 0, 1, buffer) == 1 && buffer[0] == original[0],
                "recipient buffer cannot mutate snapshot");
        try {
            shares.read(alias, T + 11, -1, 1, buffer);
            throw new AssertionError("Invalid offset accepted");
        } catch (IllegalArgumentException expected) { checks++; }
        try {
            shares.read(alias, T + 10 + DiagnosticLogProvider.Shares.LIFETIME_MS, 42, 1, buffer);
            throw new AssertionError("Idle descriptor retained expired bytes");
        } catch (java.io.FileNotFoundException expected) { checks++; }
    }

    private static void run(File root) throws Exception {
        diagnosticPriority();
        File storage = new File(root, "no_backup");
        File files = new File(root, "files");
        File logs = new File(files, "logs");
        proxyReads(logs);
        check(storage.mkdir() && load(storage) == null, "clean installation");
        String tail = "[I] [DIAG_STAGE] LEVEL_LEAVE zone=old\n[I] [DIAG_STAGE] LEVEL_LOAD_BEGIN zone="
                + SECRET + "\n[I] arbitrary [DIAG_STAGE] LEVEL_FIRST_FRAME zone=bogus\n";
        File live = write(files, "te4_log.txt", tail);
        check(live.setLastModified(T - 1000) && rotateEngineLogInDir(files), "rotate genuine engine file");
        File previous = new File(files, "te4_log.prev.txt");
        PreviousRun run = new PreviousRun(T - 2000, 12, previous.lastModified(),
                new String(Files.readAllBytes(previous.toPath()), StandardCharsets.UTF_8));
        write(files, "te4_log.txt", "[I] [DIAG_STAGE] LEVEL_ENTERED zone=new\n");
        check(rotateEngineLogInDir(files), "later rotation changes the previous file");
        check(candidate(T + 5, T) == 0 && candidate(-1, T) == 0, "future and missing signals");
        String header = "Timestamp: 2023-11-14 22:13:20\n";
        File error = write(files, "crash-java.txt", header + "Event: " + T + " 12\nThread: main\n" + SECRET);
        check(error.setLastModified(T + 20), "fixture mtime");
        long[] java = javaEvent(error, T + 1000);
        check(java[0] == T && java[1] == 12, "exception time precedes file completion");
        Event event = new Event(T - 4000, 15, java, run);
        check(!event.fromExit && event.time == T && event.stage() == Stage.LOAD, "select latest Java event");
        check(new Event(T + 100, 12, java, run).fromExit, "newer OS exit wins");
        check(prepareCrash(storage, logs, new Event(T + 100, 12, java, run), 0, T,
                android_recent_crash_host_test::unexpected) == null, "late OS signal for already shown exception");
        check(new Event(T + 100, 15, java, run).pending(0, T, null), "different process is a distinct event");
        check(new Event(T + 100, 15, java, run).stage() == Stage.UNKNOWN, "unrelated PID");
        check(new Event(T - 1500, 12, new long[2], run).stage() == Stage.UNKNOWN, "log after event");
        check(new Event(T, 12, java, new PreviousRun(T, 12, T - 1, tail)).stage() == Stage.UNKNOWN,
                "stale log before launch");
        check(new Event(T, 12, java, new PreviousRun(T - 100, 12, T,
                "[E] [RENDERER] sdl_gpu initialization failed (unknown): " + SECRET)).stage() == Stage.RENDERER,
                "startup renderer marker is recognized without its details");
        check(new Event(T, 12, java, null).stage() == Stage.UNKNOWN, "missing rotation");
        write(files, "crash-java.txt", header + "Thread: main\nlegacy");
        check(error.setLastModified(T) && javaEvent(error, T + 1000)[0] == T
                && javaEvent(error, T + 1000)[1] == 0, "legacy timestamp, no guessed PID");
        write(files, "crash-java.txt", header + "Event: 123");
        check(error.setLastModified(T) && javaEvent(error, T + 1000)[0] == 0, "partial crash ignored");

        PendingCrashReport pending = prepareCrash(storage, logs, event, 0, 0,
                () -> writeCrashReport(logs, tail, SECRET, "crash-JAVA"));
        RecentCrash saved = load(storage);
        String summary = saved.summary();
        check(pending.persisted && pending.pendingJavaCrashTs == T && saved.time == T
                && summary.contains("加载区域") && summary.contains("2023-")
                && !summary.contains(SECRET) && !summary.contains(root.getPath()), "private summary");
        File record = new File(storage, "recent-crash.bin");
        check(record.length() <= 256 && !new String(Files.readAllBytes(record.toPath()),
                StandardCharsets.UTF_8).contains(SECRET), "bounded metadata only");
        check(prepareCrash(storage, logs, new Event(0, 0, java, null), 0, 0,
                android_recent_crash_host_test::unexpected).recent.summary().equals(summary),
                "recreation before acknowledgement keeps original stage");
        check(prepareCrash(storage, logs, event, pending.pendingExitTs, pending.pendingJavaCrashTs,
                android_recent_crash_host_test::unexpected) == null, "dismissed prompt not repeated");
        check(prepareCrash(storage, logs, new Event(T - 3000, 8, new long[2], null), 0, T,
                android_recent_crash_host_test::unexpected) == null, "older signal from another source");
        byte[] original = saved.verifiedBytes(logs);
        check(Arrays.equals(original, tail.getBytes(StandardCharsets.UTF_8)), "preview correct report");
        check(DiagnosticLogProvider.resolveSafeLogFileFromRoots(null, logs, "int",
                saved.report(logs).getName()).equals(pending.report.file), "existing provider bucket");
        DocumentRequests picker = new DocumentRequests(48005, 49000);
        int cancelled = picker.begin(true);
        check(picker.consume(cancelled) && !picker.consume(cancelled), "cancel releases exactly once");
        int next = picker.begin(true);
        DocumentRequests restored = new DocumentRequests(48005, 49000);
        check(restored.restore(next) && !restored.consume(cancelled) && restored.pending() == next,
                "stale cancellation cannot release restored export");
        check(restored.consume(next) && restored.begin(false) == 48005 && restored.consume(48005),
                "next export available after recreation and cancellation");
        check(Arrays.equals(load(storage).verifiedBytes(logs), original), "abandoned export leaves report intact");
        File manual = writeReportToDirs(new File[]{null, logs}, T + 7000, "manual", new boolean[1]);
        check(manual != null && load(storage).summary().equals(summary)
                && Arrays.equals(load(storage).verifiedBytes(logs), original), "manual export independent");
        shareIdentity(saved, logs, manual);
        check(load(storage).summary().equals(summary), "direct sharing preserves history");
        documentIdentity(saved, logs, manual);
        check(load(storage).summary().equals(summary), "SAF replacement does not discard summary");
        File home = new File(files, ".t-engine/4.0");
        write(new File(home, "settings"), "fixture.cfg", "fixture");
        ArchiveExportResult archive = exportSavesArchiveFromDir(home, null, new File(files, "exports"), T);
        try (ZipFile zip = new ZipFile(archive.file)) {
            check(zip.size() == 1 && zip.getEntry("settings/fixture.cfg") != null, "save export isolation");
        }
        File report = saved.report(logs);
        check(report.setLastModified(T - 10000), "old report fixture");
        for (int i = 0; i < 11; i++) writeReportToDirs(new File[]{null, logs}, T + i, "rotate", null);
        check(!report.exists() && saved.verifiedBytes(logs) == null && load(storage).summary().equals(summary),
                "retention expiry does not replace the report");
        write(logs, report.getName(), "new report");
        check(saved.verifiedBytes(logs) == null, "same name with changed contents rejected");
        Files.delete(report.toPath());
        Files.createSymbolicLink(report.toPath(), manual.toPath());
        check(saved.verifiedBytes(logs) == null, "symlink rejected");
        Event newer = new Event(T + 9000, 99, java, run);
        PendingCrashReport replacement = prepareCrash(storage, logs, newer, 0, T, () -> null);
        check(replacement.recent.stage == Stage.UNKNOWN && replacement.recent.time == newer.time
                && replacement.recent.verifiedBytes(logs) == null, "latest event without technical report");
        check(store(storage, saved).time == newer.time && load(storage).time == newer.time,
                "late writer and clock rollback cannot replace newer event");
        byte[] bytes = Files.readAllBytes(record.toPath());
        bytes[9] ^= 1;
        Files.write(record.toPath(), bytes);
        try {
            load(storage);
            throw new AssertionError("Damaged metadata accepted");
        } catch (Invalid expected) { checks++; }
        Files.write(record.toPath(), new byte[]{1});
        try {
            load(storage);
            throw new AssertionError("Truncation accepted");
        } catch (Invalid expected) { checks++; }
        check(store(storage, replacement.recent).time == newer.time && load(storage).time == newer.time,
                "replace corrupt metadata atomically");
        check(!prepareCrash(record, logs, event, 0, 0, () -> null).persisted,
                "storage failure leaves recovery available");
    }

    private static void clean(File file) throws IOException {
        if (!Files.isSymbolicLink(file.toPath())) {
            File[] children = file.listFiles();
            if (children != null) for (File child : children) clean(child);
        }
        Files.delete(file.toPath());
    }

    public static void main(String[] args) throws Exception {
        File root = Files.createTempDirectory("recent-").toFile();
        try {
            run(root);
            System.out.println("Recent crash checks passed: " + checks);
        } finally {
            clean(root);
        }
    }
}
