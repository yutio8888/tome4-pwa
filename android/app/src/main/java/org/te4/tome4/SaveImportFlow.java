package org.te4.tome4;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.util.List;
import java.util.concurrent.atomic.AtomicLong;

import static org.te4.tome4.DiagnosticLogManager.*;

/** Process-local presentation state. Only the serial worker calls the disk-backed manager. */
final class SaveImportFlow {
    enum Step {
        IMPORT, ROLLBACK, REVIEW, READ, CONFIRM, DISCARD, UNDO, VERIFY_RESTART,
        LAUNCH, PICKING, PREVIEW, WAITING, ASK_UNDO, NOTICE, RESTART, MANUAL, RETURN_GATE, CONTINUE_GATE, CONTINUED, CLOSE
    }

    interface Source { InputStream open() throws IOException; }

    /** Per-render input boundary. Use event down time, never the later release time. */
    static final class PageInput {
        private final long shown;
        private final int doubleTapMillis;

        PageInput(long shown, int doubleTapMillis) {
            this.shown = shown;
            this.doubleTapMillis = doubleTapMillis;
        }

        boolean accepts(Step action, long downTime, int repeats) {
            if (repeats != 0 || downTime < shown) return false;
            switch (action) {
                case CONFIRM:
                case VERIFY_RESTART:
                case ASK_UNDO:
                case UNDO:
                    return downTime - shown >= doubleTapMillis;
                default:
                    return true;
            }
        }
    }

    /** One physical press owns the button until release or irrevocable cancellation. */
    static final class ShortPress {
        private final PageInput page;
        private final Step action;
        private final int timeout;
        private final float slopSquared;
        private long start = -1;
        private int owner;
        private float x, y;

        ShortPress(PageInput page, Step action, int timeout, int slop) {
            this.page = page;
            this.action = action;
            this.timeout = timeout;
            slopSquared = (float) slop * slop;
        }

        boolean pressed() { return start >= 0; }
        void cancel() { start = -1; }

        private void begin(int id, long down) {
            if (pressed() || !page.accepts(action, down, 0)) {
                cancel();
                return;
            }
            owner = id;
            start = down;
        }

        private boolean update(int id, long down, long time, boolean up) {
            if (!pressed() || id != owner || down != start || time < start || time - start >= timeout) {
                cancel();
                return false;
            }
            if (up) cancel();
            return up;
        }

        boolean key(int code, long down, long time, boolean up, int repeats, boolean canceled) {
            if (canceled || repeats != 0) {
                cancel();
                return false;
            }
            if (!up) begin(code, down);
            return update(code, down, time, up);
        }

        // Pointer ids are nonnegative. Complement them to keep them distinct from key codes.
        void touchDown(int pointer, long down, float x, float y) {
            begin(~pointer, down);
            this.x = x;
            this.y = y;
        }

        boolean sample(int pointer, int count, long down, long time, float px, float py,
                int width, int height, boolean up) {
            float dx = px - x, dy = py - y;
            if (count != 1 || !(px >= 0 && px < width && py >= 0 && py < height)
                    || dx * dx + dy * dy > slopSquared) {
                cancel();
                return false;
            }
            return update(~pointer, down, time, up);
        }
    }

    static final class Page {
        final long token;
        final boolean gate;
        final Step step;
        final ImportReview review;
        final String message;

        Page(long token, boolean gate, Step step, ImportReview review, String message) {
            this.token = token;
            this.gate = gate;
            this.step = step;
            this.review = review;
            this.message = message;
        }

        Page next(Step next) { return new Page(token, gate, next, review, message); }

        // UI-thread only. Keep the anchor with this exact page across Activity recreation.
        int firstRow;
        int firstCharacter;

        boolean busy() {
            switch (step) {
                case IMPORT:
                case REVIEW:
                case ROLLBACK:
                case READ:
                case CONFIRM:
                case DISCARD:
                case UNDO:
                case VERIFY_RESTART:
                case CONTINUE_GATE:
                    return true;
                default:
                    return false;
            }
        }

        boolean hasDialog() { return busy() || back() != null; }

        Step back() {
            switch (step) {
                case PREVIEW: return Step.DISCARD;
                case ASK_UNDO: return Step.WAITING;
                case WAITING:
                case NOTICE: return Step.CLOSE;
                default: return null;
            }
        }

        boolean allows(Step action) {
            if (action == null) return false;
            if (action == back()) return true;
            switch (step) {
                case LAUNCH: return action == Step.PICKING;
                case PICKING: return action == Step.READ || action == Step.CLOSE;
                case PREVIEW: return action == Step.CONFIRM;
                case WAITING: return !gate && (action == Step.ASK_UNDO || action == Step.VERIFY_RESTART);
                case ASK_UNDO: return !gate && action == Step.UNDO;
                case RESTART: return action == (gate ? Step.MANUAL : Step.WAITING);
                case RETURN_GATE: return action == Step.CLOSE;
                default: return false;
            }
        }
    }

    enum Status { NONE, PREVIEW, IMPORT, ROLLBACK, UNKNOWN_PENDING }

    private final AtomicLong active;
    private long nextToken = (System.nanoTime() & 0x3fffffffL) + 1;
    private volatile Page page;
    private volatile Status status = Status.NONE;
    private volatile boolean backup;

    SaveImportFlow(AtomicLong active) { this.active = active; }
    Page page() { return page; }
    Status status() { return status; }
    boolean hasBackup() { return backup; }
    boolean pending() {
        Status value = status;
        return value == Status.IMPORT || value == Status.ROLLBACK || value == Status.UNKNOWN_PENDING;
    }

    synchronized Page begin(Step entry, boolean gate) {
        if (gate) {
            if (entry != Step.ROLLBACK && entry != Step.CONTINUE_GATE) return null;
        } else if (entry != Step.IMPORT && entry != Step.ROLLBACK && entry != Step.REVIEW) return null;
        long token = nextToken++;
        if (page != null || !active.compareAndSet(0L, token)) return null;
        // An entry that looked occupied must never turn into an unprompted picker.
        if (!gate && status != Status.NONE) entry = Step.REVIEW;
        return page = new Page(token, gate, entry, null, "");
    }

    synchronized Page advance(Page expected, Step action) {
        if (expected == null || expected != page || !expected.allows(action)) return null;
        if (action == Step.CLOSE) {
            release(expected);
            return null;
        }
        return page = expected.next(action);
    }

    synchronized Page pickerResult(long token, boolean selected) {
        if (page == null || page.step != Step.PICKING || page.token != token) return null;
        return advance(page, selected ? Step.READ : Step.CLOSE);
    }

    synchronized void release(Page expected) {
        if (expected == null || expected != page) return;
        page = null;
        active.compareAndSet(expected.token, 0L);
    }

    private synchronized void publish(Page work, Page result) {
        if (page != work) return;
        if (result == null) release(work);
        else page = result;
    }

    private void remember(ImportReview review) {
        status = review.state == ImportState.PREVIEW ? Status.PREVIEW
                : review.isRollback ? Status.ROLLBACK : Status.IMPORT;
    }

    // Run on the same executor as execute(), including after startup recovery.
    void refresh(File files) {
        backup = hasImportBackup(files);
        ImportState state = importState(files);
        if (state == ImportState.NONE) status = Status.NONE;
        else if (state == ImportState.PREVIEW) status = Status.PREVIEW;
        else if (state == ImportState.PENDING) {
            try {
                remember(reviewImport(files));
            } catch (IOException ignored) {
                if (!pending()) status = Status.UNKNOWN_PENDING;
            }
        }
    }

    void failed(Page work) {
        String msg;
        switch (work.step) {
            case UNDO: msg = "撤销未完成。请检查存储空间和文件权限，重新进入导入存档核对暂存。"; break;
            case DISCARD: msg = "未能清除预览。请重新核对或重启应用。"; break;
            case CONFIRM: msg = "未能确认暂存结果。请重新进入导入存档核对状态。"; break;
            case READ: msg = "无法读取或校验文件。请检查文件权限和存储空间。"; break;
            default: msg = "暂时无法核对存档任务。请检查存储空间，稍后重试。";
        }
        Step step = work.gate ? (pending() ? Step.MANUAL : Step.RETURN_GATE) : Step.NOTICE;
        publish(work, new Page(work.token, work.gate, step, null, msg));
    }

    void execute(File files, Page work, Source source) {
        if (work == null || work != page) return;
        try {
            Page result = perform(files, work, source);
            publish(work, result);
        } catch (IOException | RuntimeException error) {
            try { refresh(files); } finally { failed(work); }
        }
    }

    private Page perform(File files, Page work, Source source) throws IOException {
        ImportState state = importState(files);
        ImportStageResult staged = null;
        switch (work.step) {
            case CONTINUE_GATE:
                // Only the original gate offers this choice, never a staged recovery page.
                if (state == ImportState.NONE) {
                    continueFromRollbackGate(files);
                    return work.next(Step.CONTINUED);
                }
                break;
            case IMPORT:
                if (state == ImportState.NONE) return work.next(Step.LAUNCH);
                break;
            case ROLLBACK:
                if (state == ImportState.NONE) {
                    staged = work.gate ? previewGateRollback(files) : previewRollback(files);
                }
                break;
            case REVIEW:
                if (state == ImportState.NONE) {
                    status = Status.NONE;
                    return new Page(work.token, false, Step.NOTICE, null, "当前没有待核对的导入任务。");
                }
                break;
            case READ:
                if (state == ImportState.NONE) {
                    try (InputStream input = source.open()) {
                        staged = previewImport(files, input);
                    }
                }
                break;
            case CONFIRM:
                if (work.gate) finishGatePreview(files, work.review, true);
                else confirmImport(files, work.review);
                status = work.review.isRollback ? Status.ROLLBACK : Status.IMPORT;
                if (work.gate) return work.next(Step.RESTART);
                break;
            case DISCARD:
                if (work.gate) finishGatePreview(files, work.review, false);
                else discardPreview(files, work.review);
                status = Status.NONE;
                return work.gate ? new Page(work.token, true, Step.RETURN_GATE, null, "") : null;
            case UNDO:
                undoPendingImport(files, work.review);
                status = Status.NONE;
                return new Page(work.token, false, Step.NOTICE, null, "已撤销暂存。本机数据和原文件均已保留。");
            case VERIFY_RESTART:
                verifyPending(files, work.review);
                return work.next(Step.RESTART);
            default: throw new IllegalStateException("Unexpected worker action");
        }
        if (staged != null && staged.status != ImportStatus.OK) {
            return new Page(work.token, work.gate, work.gate ? Step.RETURN_GATE : Step.NOTICE,
                    null, failure(staged.status));
        }
        if (staged != null) status = Status.PREVIEW;
        ImportReview review = reviewImport(files, work.gate);
        remember(review);
        Step step = review.state == ImportState.PREVIEW ? Step.PREVIEW : work.gate ? Step.MANUAL : Step.WAITING;
        return new Page(work.token, work.gate, step, review, summary(review));
    }

    private static String failure(ImportStatus status) {
        switch (status) {
            case INVALID_ARCHIVE: return "压缩包损坏或不是完整的 ZIP 文件。";
            case INVALID_ENTRIES: return "压缩包包含不支持、重复或冲突的文件。";
            case EMPTY_ARCHIVE: return "压缩包内没有可导入的存档、档案或设置。";
            case LIMIT_EXCEEDED: return "压缩包超过 5000 个条目或 256 MB 解压限制。";
            case NO_BACKUP: return "未找到导入前自动备份。";
            default: return "读取或写入失败，请检查存储空间后重试。";
        }
    }

    private static String roots(List<String> paths) {
        StringBuilder result = new StringBuilder();
        for (String path : paths) {
            if (result.length() > 0) result.append("、");
            result.append("tome/save".equals(path) ? "存档" : "profiles".equals(path) ? "档案" : "设置");
        }
        return result.length() == 0 ? "无" : result.toString();
    }

    private static String names(SaveRoster roster) {
        StringBuilder lines = new StringBuilder();
        for (int i = 0; i < roster.names.size(); i++) {
            if (i > 0) lines.append(i % 8 == 0 ? "\n" : "、");
            lines.append(roster.names.get(i));
        }
        String text = lines.toString();
        if (!roster.complete) return text.isEmpty() ? "无法确认完整名单" : text + "（无法确认完整名单）";
        return text.isEmpty() ? "无" : text;
    }

    static String summary(ImportReview review) {
        StringBuilder out = new StringBuilder();
        out.append(review.isRollback ? "恢复导入前自动备份" : "导入压缩包")
                .append(" · ").append(review.fileCount).append(" 个文件")
                .append("\n整体替换：").append(roots(review.replacedRoots))
                .append("\n保持不变：").append(roots(review.preservedRoots));
        if (review.isRollback) {
            java.util.ArrayList<String> missing = new java.util.ArrayList<>(review.replacedRoots);
            missing.removeAll(review.incomingRoots);
            if (!missing.isEmpty()) out.append("\n备份中缺失，将清空：").append(roots(missing));
            out.append("\n恢复会覆盖备份之后的变动，原备份保留。");
        }
        if (review.replacedRoots.contains("tome/save")) {
            out.append("\n存档目录整体替换，不合并角色。重启前新增的进度也会被替换。");
        } else {
            out.append("\n角色存档保持不变。重启前对替换目录的修改将被覆盖。");
        }
        out.append("\n\n当前可辨认角色：").append(names(review.current))
                .append("\n重启后预计角色：").append(names(review.afterRestart()))
                .append("\n仅依据存档描述，未验证能否载入。");
        return out.toString();
    }
}
