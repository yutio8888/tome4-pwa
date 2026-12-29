package org.te4.tome4;

import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;
import java.util.UUID;
import java.util.zip.CRC32;

/** One private event, independent of prompt acknowledgement and of manual log generation. */
final class RecentCrash {
    enum Stage {
        UNKNOWN("未知"), LEAVE("离开区域"), LOAD("加载区域"), ENTER("进入区域"),
        MUSIC("切换区域音乐"), FRAME("显示区域首帧"), LUA("启动脚本引擎"),
        BACKGROUND("切换到后台"), RENDERER("初始化图形引擎");

        final String label;
        Stage(String label) { this.label = label; }
    }

    static final class PreviousRun {
        final long start, logTime;
        final int pid;
        final Stage last;
        final String tail;

        PreviousRun(long start, int pid, long logTime, String tail) {
            this.start = start;
            this.tail = tail;
            this.pid = pid;
            this.logTime = logTime;
            Stage found = Stage.UNKNOWN;
            for (String line : tail.split("\n")) {
                if (line.startsWith("[I] [DIAG_STAGE] LEVEL_LEAVE ")) found = Stage.LEAVE;
                else if (line.startsWith("[I] [DIAG_STAGE] LEVEL_LOAD_BEGIN ")) found = Stage.LOAD;
                else if (line.startsWith("[I] [DIAG_STAGE] LEVEL_ENTERED ")) found = Stage.ENTER;
                else if (line.startsWith("[I] [DIAG_STAGE] LEVEL_MUSIC_CHANGE ")) found = Stage.MUSIC;
                else if (line.startsWith("[I] [DIAG_STAGE] LEVEL_FIRST_FRAME ")) found = Stage.FRAME;
                else if (line.startsWith("[I] [RENDERER] non-GL backend max texture size: ")
                        || line.startsWith("[E] [RENDERER] sdl_gpu initialization failed (")) found = Stage.RENDERER;
                else if (line.startsWith("[I] [LUAJIT] Safe mode: ")) found = Stage.LUA;
                else if (line.startsWith("[E] [APP] game:onAppBackground failed:")) found = Stage.BACKGROUND;
                else if (line.startsWith("[I] [DIAG_STAGE] ")) found = Stage.UNKNOWN;
            }
            last = found;
        }

        boolean matches(long event, int eventPid) {
            return start > 0 && pid > 0 && pid == eventPid && start <= logTime && logTime <= event;
        }
    }

    static final class Event {
        final long time, exitTime, javaTime;
        final int pid;
        final boolean fromExit;
        final boolean includeJava;
        final PreviousRun run;

        Event(long exit, int exitPid, long[] java, PreviousRun previous) {
            exitTime = exit;
            javaTime = java[0];
            time = Math.max(exit, javaTime);
            fromExit = exit > 0 && time == exit;
            pid = fromExit ? exitPid : (int) java[1];
            run = previous != null && previous.matches(time, pid) ? previous : null;
            includeJava = javaTime > 0 && (!fromExit || (pid > 0 && java[1] == pid
                    && time - javaTime <= 60000 && (run == null || run.start <= javaTime)));
        }

        Stage stage() { return run == null ? Stage.UNKNOWN : run.last; }

        boolean pending(long seenExit, long seenJava, RecentCrash saved) {
            // Android may publish the system exit after the same exception was already shown.
            if (fromExit && includeJava && seenJava == javaTime) return false;
            return time > Math.max(seenExit, seenJava) && (saved == null || time >= saved.time);
        }
    }

    // Legacy exception files have no PID. Their original mtime remains the deduplication key.
    static long[] javaEvent(File file, long started) {
        try {
            if (!Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS)) return new long[2];
            long modified = candidate(file.lastModified(), started);
            if (modified == 0) return new long[2];
            byte[] prefix = new byte[(int) Math.min(4096, file.length())];
            try (DataInputStream in = new DataInputStream(Files.newInputStream(file.toPath(), LinkOption.NOFOLLOW_LINKS))) {
                in.readFully(prefix);
            }
            String[] lines = new String(prefix, java.nio.charset.StandardCharsets.UTF_8).split("\n", 5);
            if (lines.length < 3 || !lines[0].matches("Timestamp: [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}"))
                return new long[2];
            java.time.LocalDateTime.parse(lines[0].substring(11).replace(' ', 'T'));
            if (lines[1].startsWith("Thread: ") && !lines[2].isEmpty()) return new long[]{modified, 0};
            if (lines.length < 4 || !lines[2].startsWith("Thread: ") || lines[3].isEmpty()) return new long[2];
            String[] fields = lines[1].split(" ");
            if (fields.length == 3 && fields[0].equals("Event:")) {
                long time = candidate(Long.parseLong(fields[1]), started);
                int pid = Integer.parseInt(fields[2]);
                if (pid > 0 && time > 0 && Math.abs(time - modified) <= 60000) return new long[]{time, pid};
            }
        } catch (IOException | RuntimeException ignored) {
            // An unreadable exception file is not evidence of a new crash.
        }
        return new long[2];
    }

    static long candidate(long time, long started) {
        return time > 0 && time <= started ? time : 0;
    }

    private static final String NAME = "recent-crash.bin";
    private static final int VERSION = 1;
    private static final int LIMIT = 1024 * 1024;
    final long time;
    final Stage stage;
    private final String name;
    private final byte[] digest;

    private RecentCrash(long time, Stage stage, String name, byte[] digest) {
        this.time = time;
        this.stage = stage;
        this.name = name;
        this.digest = digest;
    }

    String summary() {
        return "异常时间：" + new SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.CHINA).format(new Date(time))
                + "\n最后记录的阶段：" + stage.label;
    }

    static RecentCrash capture(long event, Stage stage, File report) {
        if (report != null && validName(report.getName())) {
            try {
                return new RecentCrash(event, stage, report.getName(), hash(read(report, LIMIT)));
            } catch (IOException | RuntimeException ignored) {
                // The event can outlive a missing or oversized report.
            }
        }
        return new RecentCrash(event, stage, "", new byte[32]);
    }

    private static boolean validName(String value) {
        return value.matches("tome4-log-crash-[a-f0-9]{32}\\.txt");
    }

    static File newReport(File internalLogs) throws IOException {
        if (!internalLogs.isDirectory() && !internalLogs.mkdirs()) throw new IOException("No log directory");
        if (Files.isSymbolicLink(internalLogs.toPath())) throw new IOException("Invalid log directory");
        File file = new File(internalLogs, "tome4-log-crash-" + UUID.randomUUID().toString().replace("-", "") + ".txt");
        if (!file.createNewFile()) throw new IOException("Report already exists");
        return file;
    }

    File report(File internalLogs) {
        return name.isEmpty() ? null : new File(internalLogs, name);
    }

    byte[] verifiedBytes(File internalLogs) {
        File file = report(internalLogs);
        try {
            if (file == null || Files.isSymbolicLink(internalLogs.toPath())) return null;
            byte[] bytes = read(file, LIMIT);
            return MessageDigest.isEqual(digest, hash(bytes)) ? bytes : null;
        } catch (IOException | RuntimeException ignored) {
            return null;
        }
    }

    /** The provider receives only the bytes verified for this explicit share action. */
    static final class Share {
        final String alias = "tome4-share-" + UUID.randomUUID().toString().replace("-", "") + ".txt";
        private final byte[] content;

        private Share(byte[] content) { this.content = content; }

        int size() { return content.length; }

        int read(long offset, int size, byte[] destination) {
            if (offset >= content.length) return 0;
            int count = Math.min(size, content.length - (int) offset);
            System.arraycopy(content, (int) offset, destination, 0, count);
            return count;
        }

        void writeTo(java.io.OutputStream out) throws IOException { out.write(content); }
    }

    Share prepareShare(File logs) {
        byte[] bytes = verifiedBytes(logs);
        return bytes == null ? null : new Share(bytes);
    }

    private static byte[] hash(byte[] bytes) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(bytes);
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    private static byte[] read(File file, int limit) throws IOException {
        Path path = file.toPath();
        if (!Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)) throw new IOException("Missing file");
        long size = Files.size(path);
        if (size <= 0 || size > limit) throw new IOException("Invalid length");
        byte[] data = new byte[(int) size];
        try (DataInputStream in = new DataInputStream(Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS))) {
            in.readFully(data);
            if (in.read() != -1) throw new IOException("File changed");
        }
        return data;
    }

    static final class Invalid extends IOException {
        Invalid() { super("Invalid recent event"); }
    }

    static synchronized RecentCrash load(File privateDir) throws IOException {
        if (privateDir == null || !privateDir.isDirectory()) throw new IOException("No private directory");
        File file = new File(privateDir, NAME);
        if (Files.notExists(file.toPath(), LinkOption.NOFOLLOW_LINKS)) return null;
        if (Files.isRegularFile(file.toPath(), LinkOption.NOFOLLOW_LINKS)
                && (Files.size(file.toPath()) == 0 || Files.size(file.toPath()) > 256)) throw new Invalid();
        byte[] bytes = read(file, 256);
        try {
            return decode(bytes);
        } catch (IOException malformed) {
            throw new Invalid();
        }
    }

    private static RecentCrash decode(byte[] bytes) throws IOException {
        DataInputStream in = new DataInputStream(new java.io.ByteArrayInputStream(bytes));
        if (in.readInt() != VERSION) throw new IOException("Unsupported record");
        long time = in.readLong();
        int stage = in.readUnsignedByte();
        String name = in.readUTF();
        byte[] digest = new byte[32];
        in.readFully(digest);
        int checksum = in.readInt();
        CRC32 crc = new CRC32();
        crc.update(bytes, 0, bytes.length - 4);
        if (time <= 0 || stage >= Stage.values().length || (!name.isEmpty() && !validName(name))
                || in.read() != -1 || checksum != (int) crc.getValue()) throw new IOException("Invalid record");
        return new RecentCrash(time, Stage.values()[stage], name, digest);
    }

    // Also used in saved instance state. Never parcel the technical report itself.
    byte[] receipt() throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream out = new DataOutputStream(bytes);
        out.writeInt(VERSION);
        out.writeLong(time);
        out.writeByte(stage.ordinal());
        out.writeUTF(name);
        out.write(digest);
        CRC32 crc = new CRC32();
        crc.update(bytes.toByteArray());
        out.writeInt((int) crc.getValue());
        return bytes.toByteArray();
    }

    static boolean isReport(File file) {
        return file != null && validName(file.getName());
    }

    static byte[] verifyExport(File logs, File source, byte[] receipt) throws Invalid {
        if (receipt == null || receipt.length > 256) throw new Invalid();
        try {
            RecentCrash expected = decode(receipt);
            File report = expected.report(logs);
            if (source != null && report != null && source.getName().equals(expected.name)
                    && !Files.isSymbolicLink(source.toPath())
                    && source.getCanonicalFile().equals(report.getCanonicalFile())) {
                byte[] bytes = expected.verifiedBytes(logs);
                if (bytes != null) return bytes;
            }
        } catch (IOException | RuntimeException ignored) {
            // Fail closed before opening or truncating the selected document.
        }
        throw new Invalid();
    }

    static synchronized RecentCrash store(File privateDir, RecentCrash next) throws IOException {
        RecentCrash current;
        try {
            current = load(privateDir);
        } catch (Invalid malformed) {
            current = null;
        }
        if (current != null && current.time >= next.time) return current;
        byte[] bytes = next.receipt();
        Path tmp = new File(privateDir, NAME + ".tmp").toPath();
        Files.deleteIfExists(tmp);
        Files.createFile(tmp);
        try {
            try (FileOutputStream stream = new FileOutputStream(tmp.toFile())) {
                stream.write(bytes);
                stream.getFD().sync();
            }
            Files.move(tmp, new File(privateDir, NAME).toPath(),
                    StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } finally {
            Files.deleteIfExists(tmp);
        }
        return next;
    }
}
