package org.te4.tome4;

import java.io.File;
import java.util.concurrent.Executor;
import java.util.concurrent.atomic.AtomicReference;

import static org.te4.tome4.DiagnosticLogManager.*;

/** One process-wide save barrier. The UI reads snapshots and never acquires the import lock. */
final class SaveStartup {
    static final class State {
        final ImportPhase phase;
        final ImportApplyResult result;
        final boolean rollbackGate;
        final boolean notice;
        final String steps;

        private State(ImportPhase phase, ImportApplyResult result, boolean rollbackGate, boolean notice) {
            this(phase, result, rollbackGate, notice, "");
        }

        private State(ImportPhase phase, ImportApplyResult result, boolean rollbackGate, boolean notice, String steps) {
            this.steps = steps;
            this.phase = phase;
            this.result = result;
            this.rollbackGate = rollbackGate;
            this.notice = notice;
        }

        boolean running() { return result == null; }
        boolean failed() { return result != null && result.status == ImportStatus.IO_ERROR; }
        boolean permitsAssets() { return !running() && !failed() && !notice && !rollbackGate; }

        String message() {
            if (steps.isEmpty()) return description();
            return running() ? steps : steps + "\n\n" + description();
        }

        private static String label(ImportPhase phase) {
            switch (phase) {
                case BACKUP: return "备份当前数据";
                case REPLACE: return "替换目录";
                case VERIFY: return "确认结果";
                case RESTORE: return "中断后恢复原数据";
                case FINALIZE_RECOVERY: return "确认原数据恢复结果";
                case FINALIZE_COMMIT: return "确认上次已完成的替换";
                default: return "核对暂存";
            }
        }

        private String description() {
            if (running()) return label(phase);
            switch (result.status) {
                case OK:
                    if (!result.applied) return "";
                    if (result.isRollback) return result.clearedAll
                            ? "已恢复导入前的空备份，存档、档案和设置已清空。"
                            : "已恢复导入前的自动备份。";
                    return "导入已生效。可在设置中恢复导入前的自动备份。";
                case RECOVERED:
                    return result.isRollback ? "恢复备份时替换中断，已恢复回滚前的本机数据。"
                            : "导入时替换中断，已恢复原始数据。";
                case BACKUP_FAILED: return "备份失败，已停止导入并保留原数据。请检查存储空间并重新选包。";
                case IO_ERROR: return "存档任务尚未完成，已暂停启动。请检查存储空间和文件权限后重试。";
                default: return "暂存数据损坏或不完整，未替换本机数据。请重新选包。";
            }
        }
    }

    private final Executor worker;
    private final SaveImportFlow flow;
    private final Runnable signal;
    private final AtomicReference<State> current = new AtomicReference<>();
    // Only accessed by the serial worker. A failed snapshot refresh must not replay a transaction.
    private ImportApplyResult completed;
    private Boolean healthGate;
    private String steps = "";

    SaveStartup(Executor worker, SaveImportFlow flow, Runnable signal) {
        this.worker = worker;
        this.flow = flow;
        this.signal = signal;
    }

    State state() { return current.get(); }

    void start(File files) { schedule(files, null); }

    boolean retry(File files, State expected) {
        return expected != null && expected.failed() && schedule(files, expected);
    }

    boolean acknowledge(State expected) {
        return expected != null && expected.notice && current.compareAndSet(expected,
                new State(null, expected.result, expected.rollbackGate, false));
    }

    // Called only after the original health gate has explicitly authorized continuing.
    boolean continued(State expected) {
        return expected != null && expected.rollbackGate && !expected.notice && current.compareAndSet(expected,
                new State(null, expected.result, false, false));
    }

    private boolean schedule(File files, State previous) {
        State checking = new State(ImportPhase.CHECK, null, false, false);
        if (!current.compareAndSet(previous, checking)) return false;
        try {
            worker.execute(() -> run(files, previous != null));
        } catch (RuntimeException rejected) {
            fail();
        }
        return true;
    }

    private void run(File files, boolean retry) {
        try {
            if (completed == null) {
                ImportApplyResult result = runStartupImport(files, retry, this::progress);
                if (result.status == ImportStatus.IO_ERROR) {
                    publish(new State(null, result, false, false));
                    return;
                }
                completed = result;
            }
            if (healthGate == null) healthGate = recordStartupAndCheckRollbackGate(files);
            flow.refresh(files);
            boolean notice = completed.applied || completed.status != ImportStatus.OK;
            publish(new State(null, completed, healthGate, notice, notice ? steps : ""));
        } catch (Throwable failure) {
            fail();
        }
    }

    private void progress(ImportPhase phase) {
        if (phase == ImportPhase.CHECK) steps = "";
        String label = State.label(phase);
        steps = steps.isEmpty() ? label : steps + " → " + label;
        publish(new State(phase, null, false, false, steps));
    }

    private void fail() {
        publish(new State(null, new ImportApplyResult(false, ImportStatus.IO_ERROR, false, false, null),
                false, false));
    }

    private void publish(State state) {
        current.set(state);
        try {
            // The production signal only posts to the main looper. It must never wait on UI work.
            signal.run();
        } catch (RuntimeException ignored) {
            // The current state is still available on resume.
        }
    }
}
