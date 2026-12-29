package org.te4.tome4;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.concurrent.atomic.AtomicLong;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

import static org.te4.tome4.DiagnosticLogManager.*;
import static org.te4.tome4.SaveImportFlow.*;
import static org.te4.tome4.SaveImportFlow.Step.*;

/** Exercise the actual Activity coordinator and transaction manager with synthetic documents. */
public class android_save_import_flow_host_test {
    private static int checks;
    private final AtomicLong active = new AtomicLong();
    private final SaveImportFlow flow = new SaveImportFlow(active);
    private final File files;
    private final File root;

    private android_save_import_flow_host_test(File files) {
        this.files = files;
        root = new File(files, ".t-engine/4.0");
    }

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
        checks++;
    }

    private static byte[] zip(String... content) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (ZipOutputStream stream = new ZipOutputStream(out)) {
            for (int i = 0; i < content.length; i += 2) {
                stream.putNextEntry(new ZipEntry(content[i]));
                stream.write(content[i + 1].getBytes(StandardCharsets.UTF_8));
                stream.closeEntry();
            }
        }
        return out.toByteArray();
    }

    private static String desc(String name) {
        return "module = \"tome\"\nmodule_version = {1,7,6}\naddons = {}\nname = \"" + name
                + "\"\nshort_name = \"slot\"\ntimestamp = 123\nloadable = true\ncheat = false\ndescription = \"hero\"\n";
    }

    private File write(String name, byte[] data) throws IOException {
        File file = new File(files, name);
        Files.createDirectories(file.getParentFile().toPath());
        Files.write(file.toPath(), data);
        return file;
    }

    private Page execute(Page work) {
        check(work != null && active.get() == work.token, "worker owns slot");
        flow.execute(files, work, null);
        return flow.page();
    }

    private Page start(Step step) { return execute(flow.begin(step, false)); }

    private Page picker() {
        Page launch = start(IMPORT);
        check(launch.step == LAUNCH, "launch only when empty");
        Page picking = flow.advance(launch, PICKING);
        check(flow.advance(launch, PICKING) == null && flow.page() == picking, "launch once");
        return picking;
    }

    private Page select(byte[] data) {
        Page picking = picker();
        Page read = flow.pickerResult(picking.token, true);
        check(read.step == READ && flow.pickerResult(picking.token, true) == null, "single SAF delivery");
        flow.execute(files, read, () -> {
            check(flow.begin(ROLLBACK, false) == null && flow.page() == read, "busy while provider is open");
            return new ByteArrayInputStream(data);
        });
        return flow.page();
    }

    private void close(Page page) {
        flow.advance(page, CLOSE);
        check(flow.page() == null && active.get() == 0, "released");
    }

    private static void modalInput() {
        for (Step step : new Step[]{IMPORT, REVIEW, ROLLBACK, READ, CONFIRM, DISCARD, UNDO,
                VERIFY_RESTART, CONTINUE_GATE}) {
            Page work = new Page(1, false, step, null, "");
            check(work.hasDialog() && work.busy() && work.back() == null && !work.allows(CLOSE),
                    "non-cancelable modal worker: " + step);
        }
        for (Step step : new Step[]{LAUNCH, PICKING, RESTART, MANUAL, RETURN_GATE, CONTINUED}) {
            check(!new Page(1, false, step, null, "").hasDialog(), "configuration cannot replay " + step);
        }
        PageInput waiting = new PageInput(1000, 300);
        check(!waiting.accepts(VERIFY_RESTART, 999, 0), "release from prior page");
        check(!waiting.accepts(VERIFY_RESTART, 1100, 0), "second tap cannot restart after confirmation");
        check(!waiting.accepts(ASK_UNDO, 1100, 0), "second tap cannot begin withdrawal");
        check(waiting.accepts(CLOSE, 1001, 0), "safe exit remains immediately available");
        check(waiting.accepts(VERIFY_RESTART, 1300, 0), "fresh restart gesture");
        check(!waiting.accepts(VERIFY_RESTART, 1500, 1), "held activation key cannot restart");
        PageInput question = new PageInput(1800, 300);
        check(!question.accepts(UNDO, 1790, 0) && !question.accepts(UNDO, 2099, 0),
                "cross-page hold and double tap cannot withdraw");
        check(!question.accepts(UNDO, 2200, 4) && question.accepts(UNDO, 2200, 0),
                "fresh keyboard or accessibility activation after repeats");
        check(question.accepts(WAITING, 1810, 0), "keep pending immediately");
        PageInput rebuilt = new PageInput(2300, 400);
        check(!rebuilt.accepts(CONFIRM, 2200, 0) && !rebuilt.accepts(CONFIRM, 2650, 0)
                && rebuilt.accepts(CONFIRM, 2700, 0), "new render uses the supplied double-tap interval");
    }

    private static void shortPresses() {
        PageInput page = new PageInput(1000, 300);
        for (Step action : new Step[]{CONFIRM, VERIFY_RESTART, ASK_UNDO, UNDO}) {
            ShortPress press = new ShortPress(page, action, 500, 8);
            press.touchDown(1, 1200, 20, 20);
            check(!press.sample(1, 1, 1200, 1400, 20, 20, 90, 50, true) && !press.pressed(),
                    "late release cannot arm a cross-page tap");
            press.touchDown(1, 2000, 20, 20);
            check(press.pressed() && !press.sample(1, 1, 2000, 2500, 20, 20, 90, 50, true)
                    && !press.pressed(), "touch at long-press threshold: " + action);
            press.touchDown(1, 3000, 20, 20);
            check(!press.sample(1, 1, 3000, 3800, 20, 20, 90, 50, true) && !press.pressed(),
                    "stationary touch hold without moves");
            press.touchDown(1, 4000, 20, 20);
            check(press.sample(1, 1, 4000, 4499, 23, 24, 90, 50, true) && !press.pressed(),
                    "fresh short tap tolerates small drift");
            check(!press.sample(1, 1, 4000, 4499, 23, 24, 90, 50, true), "duplicate up");
            check(!press.key(66, 5000, 5000, false, 0, false) && press.pressed(), "key down only arms");
            check(!press.key(66, 5000, 5500, true, 0, false) && !press.pressed(),
                    "key hold without repeat: " + action);
            press.key(66, 6000, 6000, false, 0, false);
            check(!press.key(66, 6000, 6100, false, 1, false) && !press.pressed()
                    && !press.key(66, 6000, 6200, true, 0, false), "repeat disarms even a clean key up");
            press.key(66, 7000, 7000, false, 0, false);
            check(!press.key(66, 7000, 7100, true, 0, true) && !press.pressed()
                    && !press.key(66, 7000, 7200, true, 0, false), "canceled key cannot click");
            check(page.accepts(action, 7300, 0), "independent accessibility click after cancellation");
            press.key(66, 8000, 8000, false, 0, false);
            check(press.key(66, 8000, 8100, true, 0, false) && !press.pressed(),
                    "new key press works after cancellation");
        }

        ShortPress tap = new ShortPress(page, UNDO, 800, 8);
        tap.touchDown(0, 2000, 30, 5);
        tap.cancel();
        check(!tap.pressed() && !tap.sample(0, 1, 2000, 2100, 30, 5, 90, 50, true), "cancel then up");
        tap.touchDown(0, 3000, 30, 5);
        tap.sample(0, 2, 3000, 3020, 30, 5, 90, 50, false);
        check(!tap.pressed() && !tap.sample(0, 1, 3000, 3060, 30, 5, 90, 50, true), "second finger");
        tap.touchDown(0, 4000, 30, 5);
        check(!tap.sample(1, 1, 4000, 4020, 30, 5, 90, 50, true) && !tap.pressed(), "pointer changed");
        tap.touchDown(0, 5000, 30, 5);
        tap.sample(0, 1, 5000, 5010, 30, -1, 90, 50, false);
        check(!tap.pressed() && !tap.sample(0, 1, 5000, 5040, 30, 5, 90, 50, true), "exit then return");
        tap.touchDown(0, 6000, 30, 5);
        check(!tap.sample(0, 1, 6000, 6010, 36, 11, 90, 50, true) && !tap.pressed(),
                "diagonal drag first seen at up");
        tap.touchDown(0, 7000, 30, 5);
        check(tap.sample(0, 1, 7000, 7700, 30, 5, 90, 50, true), "system timeout is configurable");
        tap.touchDown(0, 8000, 30, 5);
        check(!tap.key(66, 8000, 8010, true, 0, false) && !tap.pressed(), "key cannot finish touch");
        tap.key(66, 9000, 9000, false, 0, false);
        check(!tap.key(23, 9000, 9020, true, 0, false) && !tap.pressed(), "wrong activation key");
    }

    private void slowProvider() throws Exception {
        resetStartupImportStateForTest();
        check(applyPendingSavesImportOnStartup(files).status == ImportStatus.OK, "startup ready");
        Page read = flow.pickerResult(picker().token, true);
        java.util.concurrent.CountDownLatch entered = new java.util.concurrent.CountDownLatch(1);
        java.util.concurrent.CountDownLatch resume = new java.util.concurrent.CountDownLatch(1);
        byte[] data = zip("settings/test", "input");
        Thread worker = new Thread(() -> flow.execute(files, read, () -> new ByteArrayInputStream(data) {
            @Override public int read(byte[] buffer, int off, int len) {
                entered.countDown();
                try {
                    if (!resume.await(5, java.util.concurrent.TimeUnit.SECONDS)) throw new AssertionError("blocked UI");
                } catch (InterruptedException failure) {
                    throw new AssertionError(failure);
                }
                return super.read(buffer, off, len);
            }
        }));
        worker.start();
        try {
            check(entered.await(3, java.util.concurrent.TimeUnit.SECONDS), "read inside transaction lock");
            check(flow.status() == Status.NONE && !flow.pending() && flow.begin(REVIEW, false) == null,
                    "menu snapshot and admission remain available during provider I/O");
            check(applyPendingSavesImportOnStartup(files).status == ImportStatus.OK && worker.isAlive(),
                    "recreation does not wait for import or run startup twice");
        } finally {
            resume.countDown();
            worker.join();
        }
        Page arrived = flow.page();
        check(arrived.step == PREVIEW && active.get() == arrived.token, "completion survives missing UI");
        execute(flow.advance(arrived, DISCARD));
    }

    private void longRoster() throws Exception {
        String[] entries = new String[40 * 4];
        for (int i = 0; i < 40; i++) {
            String slot = "tome/save/" + i + "/";
            entries[i * 4] = slot + "game.teag";
            entries[i * 4 + 1] = "save";
            entries[i * 4 + 2] = slot + "desc.lua";
            entries[i * 4 + 3] = desc("角色" + (100 + i));
        }
        Page roster = select(zip(entries));
        check(roster.review.incoming.complete && roster.review.incoming.names.size() == 40,
                "long roster is complete");
        check(roster.message.contains("角色107\n角色108") && roster.message.contains("角色139"),
                "list rows wrap without truncating names");
        roster.firstRow = 8;
        roster.firstCharacter = 16;
        check(flow.page().hasDialog() && flow.page().firstRow == 8 && flow.page().firstCharacter == 16,
                "reading anchor stays on the retained page");
        Page discard = flow.advance(roster, DISCARD);
        check(discard.firstRow == 0 && discard.firstCharacter == 0, "new pages cannot inherit a stale anchor");
        execute(discard);
    }

    private void normal() throws Exception {
        byte[] settings = zip("settings/a", "v");
        write(".t-engine/4.0/tome/save/slot/game.teag", new byte[]{1});
        write(".t-engine/4.0/tome/save/slot/desc.lua", desc("莱恩").getBytes(StandardCharsets.UTF_8));
        Page stale = start(REVIEW);
        check(stale.step == NOTICE && !stale.allows(PICKING), "review-only never opens picker");
        close(stale);
        Page first = picker();
        flow.pickerResult(first.token, false);
        check(active.get() == 0 && flow.status() == Status.NONE, "picker cancellation");
        Page second = picker();
        check(flow.pickerResult(first.token, true) == null && flow.page() == second, "stale picker result");
        Page read = flow.pickerResult(second.token, true);
        flow.execute(files, read, () -> { throw new IOException("/private/source"); });
        check(flow.page().step == NOTICE && !flow.page().message.contains("/private"), "no raw I/O error");
        close(flow.page());
        Page bad = select(new byte[]{1});
        check(bad.step == NOTICE && !bad.allows(CONFIRM) && flow.status() == Status.NONE, "invalid archive");
        close(bad);
        Page preview = select(settings);
        check(preview.step == PREVIEW && flow.status() == Status.PREVIEW && !flow.pending()
                && importState(files) == ImportState.PREVIEW, "SAF publishes only a preview");
        check(preview.message.contains("整体替换：设置") && preview.message.contains("保持不变：存档、档案")
                && preview.message.contains("重启后预计角色：莱恩") && !preview.message.contains("不合并角色"),
                "settings preserve characters");
        check(preview.back() == DISCARD && !preview.allows(UNDO), "preview back cancels");
        execute(flow.advance(preview, preview.back()));
        check(flow.page() == null && active.get() == 0 && flow.status() == Status.NONE, "discard released");
        Page hero = select(zip("tome/save/slot/game.teag", "new", "tome/save/slot/desc.lua", desc("诺亚"),
                "tome/save/missing/game.teag", "unknown"));
        check(hero.message.contains("当前可辨认角色：莱恩") && hero.message.contains("重启后预计角色：诺亚")
                && hero.message.contains("无法确认完整名单") && hero.message.contains("3 个文件")
                && hero.message.contains("重启前新增"), "partial roster and replacement warning");
        flow.release(hero);
        Page reopened = start(ROLLBACK);
        check(reopened.step == PREVIEW && reopened.review.transactionId.equals(hero.review.transactionId),
                "existing preview takes precedence over rollback");
        check(flow.advance(hero, CONFIRM) == null && flow.page() == reopened, "detached page ignored");
        Page confirm = flow.advance(reopened, CONFIRM);
        check(flow.advance(reopened, CONFIRM) == null, "double confirmation ignored");
        Page waiting = execute(confirm);
        check(waiting.step == WAITING && waiting.back() == CLOSE && flow.status() == Status.IMPORT
                && importState(files) == ImportState.PENDING, "waiting follows durable publication");
        close(waiting);
        Page pending = start(IMPORT);
        check(pending.step == WAITING && pending.review.transactionId.equals(waiting.review.transactionId),
                "pending entry does not open picker");
        Page restart = execute(flow.advance(pending, VERIFY_RESTART));
        check(restart.step == RESTART && !restart.allows(UNDO), "restart requires revalidation");
        Page again = flow.advance(restart, WAITING);
        check(again.message.equals(pending.message), "restart failure preserves review");
        Page ask = flow.advance(again, ASK_UNDO);
        check(ask.back() == WAITING && !again.allows(UNDO), "second confirmation required");
        Page kept = flow.advance(ask, ask.back());
        check(flow.pending() && flow.advance(ask, UNDO) == null, "back keeps task");
        Page failure = flow.advance(kept, ASK_UNDO);
        check(root.setWritable(false), "deny withdrawal");
        try {
            Page notice = execute(flow.advance(failure, UNDO));
            check(notice.step == NOTICE && notice.message.contains("撤销未完成") && flow.pending()
                    && importState(files) == ImportState.PENDING, "failed undo preserves status");
            close(notice);
        } finally {
            check(root.setWritable(true), "restore withdrawal");
        }
        Page question = flow.advance(start(REVIEW), ASK_UNDO);
        Page undo = flow.advance(question, UNDO);
        check(flow.advance(question, UNDO) == null, "duplicate undo ignored");
        Page done = execute(undo);
        check(done.message.contains("已撤销") && flow.status() == Status.NONE
                && importState(files) == ImportState.NONE, "success follows actual withdrawal");
        close(done);
    }

    private static void completePreview(Page page, boolean rollback, String before, String after) {
        check(page.step == PREVIEW && page.review.isRollback == rollback, "expected review mode");
        check(page.review.current.complete && page.review.incoming.complete
                && page.review.current.names.equals(java.util.Collections.singletonList(before))
                && page.review.incoming.names.equals(java.util.Collections.singletonList(after)),
                "normal save files must not obscure either roster: " + page.message);
        check(page.message.contains("当前可辨认角色：" + before) && page.message.contains("重启后预计角色：" + after)
                && !page.message.contains("无法确认完整名单"), "complete preview text");
    }

    private void rosterRoundTrip() throws Exception {
        resetStartupImportStateForTest();
        String path = ".t-engine/4.0/tome/save/";
        for (String file : new String[]{"slot/game.teag", "slot/last_log.txt", "quick_hotkeys", "world.teaw",
                "slot.quickbirth"}) {
            write(path + file, "local".getBytes(StandardCharsets.UTF_8));
        }
        write(path + "slot/desc.lua", desc("莱恩").getBytes(StandardCharsets.UTF_8));
        Page preview = select(zip("tome/save/slot/game.teag", "incoming", "tome/save/slot/desc.lua", desc("诺亚"),
                "tome/save/slot/last_log.txt", "log", "tome/save/world.teaw", "world",
                "tome/save/quick_hotkeys", "keys", "tome/save/slot.quickbirth", "birth"));
        completePreview(preview, false, "莱恩", "诺亚");
        close(execute(flow.advance(preview, CONFIRM)));
        check(applyPendingSavesImportOnStartup(files).applied && confirmHealthyStartup(files), "install and back up");
        flow.refresh(files);
        Page rollback = start(ROLLBACK);
        completePreview(rollback, true, "诺亚", "莱恩");
        execute(flow.advance(rollback, DISCARD));
    }

    private void rollback() throws Exception {
        File backup = write("backups/before-import.zip", zip("settings/config", "old"));
        flow.refresh(files);
        check(flow.hasBackup(), "backup cached");
        Page partial = start(ROLLBACK);
        check(partial.step == PREVIEW && partial.message.contains("整体替换：存档、档案、设置")
                && partial.message.contains("将清空：存档、档案") && partial.message.contains("重启后预计角色：无"),
                "partial backup clears other roots");
        Page pending = execute(flow.advance(partial, CONFIRM));
        check(pending.step == WAITING && flow.pending() && flow.status() == Status.ROLLBACK, "pending rollback");
        close(pending);
        SaveImportFlow replacement = new SaveImportFlow(new AtomicLong());
        replacement.refresh(files);
        check(replacement.status() == Status.ROLLBACK, "rebuild snapshot from disk");
        Page ask = flow.advance(start(IMPORT), ASK_UNDO);
        close(execute(flow.advance(ask, UNDO)));
        check(backup.isFile(), "undo preserves backup");
        Files.delete(backup.toPath());
        write("backups/before-import.empty", new byte[]{1});
        File marker = write("backups/.import-unconfirmed", "boot_attempts=2\n".getBytes(StandardCharsets.UTF_8));
        check(flow.begin(CONTINUE_GATE, false) == null, "ordinary entry cannot continue a gate");
        Page blocked = start(ROLLBACK);
        check(blocked.step == NOTICE && importState(files) == ImportState.NONE, "ordinary path cannot bypass gate");
        close(blocked);
        File empty = new File(files, "backups/before-import.empty");
        Files.delete(empty.toPath());
        Page error = execute(flow.begin(ROLLBACK, true));
        check(error.step == RETURN_GATE && !error.message.isEmpty(), "gate failure retains feedback");
        close(error);
        write("backups/before-import.empty", new byte[]{1});
        Page gate = execute(flow.begin(ROLLBACK, true));
        check(gate.gate && gate.step == PREVIEW && gate.message.contains("将清空：存档、档案、设置")
                && gate.message.contains("0 个文件"), "gate reviews empty backup");
        Page returned = execute(flow.advance(gate, DISCARD));
        check(returned.step == RETURN_GATE && marker.isFile(), "cancel returns to blocking gate");
        check(!gate.message.isEmpty() && returned.message.isEmpty() && returned.review == null,
                "cancel drops the previous roster and scope");
        close(returned);
        Page continued = execute(flow.begin(CONTINUE_GATE, true));
        check(continued.step == CONTINUED && !marker.exists(), "explicit pre-staging continue");
        flow.release(continued);
        write("backups/.import-unconfirmed", "boot_attempts=2\n".getBytes(StandardCharsets.UTF_8));
        Page retry = execute(flow.begin(ROLLBACK, true));
        try {
            continueFromRollbackGate(files);
            throw new AssertionError("gate continued with outstanding preview");
        } catch (IOException expected) {
            check(marker.isFile(), "outstanding gate preview protects health marker");
        }
        Page restart = execute(flow.advance(retry, CONFIRM));
        check(restart.step == RESTART && !restart.allows(WAITING) && !restart.allows(CLOSE)
                && !restart.allows(UNDO) && marker.isFile(), "staged forced rollback cannot continue");
        Page manual = flow.advance(restart, MANUAL);
        check(manual.back() == null && !manual.allows(CLOSE) && flow.begin(IMPORT, false) == null,
                "restart failure remains blocked");
        Page occupied = replacement.begin(CONTINUE_GATE, true);
        replacement.execute(files, occupied, null);
        check(replacement.page().step == MANUAL && marker.isFile(), "existing forced task cannot be bypassed");
    }

    public static void main(String[] args) throws Exception {
        File files = Files.createTempDirectory("flow").toFile();
        try {
            android_save_import_flow_host_test test = new android_save_import_flow_host_test(files);
            modalInput();
            shortPresses();
            test.slowProvider();
            test.longRoster();
            test.normal();
            test.rollback();
            new android_save_import_flow_host_test(new File(files, "round-trip")).rosterRoundTrip();
            System.out.println("android_save_import_flow_host_test: ALL " + checks + " CHECKS PASSED");
        } finally {
            deleteRecursivelyStrict(files);
        }
    }
}
