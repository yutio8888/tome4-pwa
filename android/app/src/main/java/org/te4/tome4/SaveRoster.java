package org.te4.tome4;

import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.regex.Pattern;

/** Names from Savefile.lua metadata only. This does not certify that a save can load. */
final class SaveRoster {
    private static final int MAX_DESCRIPTION = 64 * 1024;
    private static final int MAX_NAME = 128;
    // In Savefile.lua, _-. is a reversed Lua pattern range. Both hyphens and dots become underscores.
    private static final Pattern QUICKBIRTH = Pattern.compile("[a-z0-9_]+\\.quickbirth");
    final List<String> names;
    final boolean complete;

    private SaveRoster(List<String> names, boolean complete) {
        Collections.sort(names);
        this.names = Collections.unmodifiableList(names);
        this.complete = complete;
    }

    // Savefile.lua stores these beside character directories, including quickbirth data
    // for sanitized, lower-case short names that may no longer have a corresponding save.
    private static boolean auxiliary(String name) {
        return name.equals("quick_hotkeys") || name.equals("world.teaw")
                || QUICKBIRTH.matcher(name).matches();
    }

    static SaveRoster read(File root, int limit) {
        List<String> names = new ArrayList<>();
        File saves = new File(root, "tome/save");
        if (Files.isSymbolicLink(saves.getParentFile().toPath()) || Files.isSymbolicLink(saves.toPath())) {
            return new SaveRoster(names, false);
        }
        if (Files.notExists(saves.toPath())) return new SaveRoster(names, true);
        boolean complete = true;
        int budget = 4 * 1024 * 1024;
        try (java.nio.file.DirectoryStream<java.nio.file.Path> slots = Files.newDirectoryStream(saves.toPath())) {
            for (java.nio.file.Path path : slots) {
                if (--limit < 0) return new SaveRoster(names, false);
                File slot = path.toFile();
                BasicFileAttributes info;
                try {
                    info = Files.readAttributes(path, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                } catch (IOException unavailable) {
                    complete = false;
                    continue;
                }
                if (!info.isDirectory()) {
                    if (!info.isRegularFile() || !auxiliary(slot.getName())) complete = false;
                    continue;
                }
                File game = new File(slot, "game.teag");
                // Module.listSavefiles requires the archive; LoadGame.resolveSaveCandidate also checks loadable.
                if (Files.isSymbolicLink(game.toPath()) || !game.isFile() || !game.canRead() || game.length() == 0) {
                    complete = false;
                    continue;
                }
                File desc = new File(slot, "desc.lua");
                long size = desc.length();
                if (size <= 0 || size > MAX_DESCRIPTION || size > budget
                        || Files.isSymbolicLink(desc.toPath()) || !desc.isFile()) {
                    complete = false;
                    continue;
                }
                budget -= (int) size;
                try (DataInputStream in = new DataInputStream(new FileInputStream(desc))) {
                    byte[] bytes = new byte[(int) size];
                    in.readFully(bytes);
                    String name = parse(StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString());
                    if (name == null || in.read() != -1) complete = false;
                    else names.add(name);
                } catch (IOException e) {
                    complete = false;
                }
            }
        } catch (IOException | java.nio.file.DirectoryIteratorException e) {
            complete = false;
        }
        return new SaveRoster(names, complete);
    }

    // Accept only the fixed assignment sequence emitted by Savefile.lua. In particular,
    // a line inside the final multiline description is never a name assignment.
    private static String parse(String text) {
        String[] lines = text.split("\n", 9);
        if (lines.length != 9 || !lines[0].matches("module = \"[a-zA-Z0-9_.-]+\"")
                || !lines[1].matches("module_version = \\{[0-9]+,[0-9]+,[0-9]+\\}")
                || !lines[2].startsWith("addons = {") || !lines[2].endsWith("}")
                || !lines[3].startsWith("name = ") || lines[3].length() > 2 * MAX_NAME + 9
                || !lines[4].matches("short_name = \"[a-zA-Z0-9_.-]+\"")
                || !lines[5].matches("timestamp = [0-9]+")
                || !lines[6].equals("loadable = true")
                || !lines[7].matches("cheat = (true|false)")
                || !lines[8].startsWith("description = ") || !lines[8].endsWith("\n")) return null;
        String addons = lines[2].substring(10, lines[2].length() - 1);
        if (!addons.isEmpty()) {
            for (String item : addons.split(", ", -1)) {
                if (!item.matches("'[a-zA-Z0-9_.-]+'")) return null;
            }
        }
        if (quoted(lines[8].substring(14, lines[8].length() - 1), true) == null) return null;
        String name = quoted(lines[3].substring(7), false);
        return name == null || name.trim().isEmpty() || name.length() > MAX_NAME ? null : name;
    }

    private static String quoted(String value, boolean multiline) {
        if (value.length() < 2 || !value.startsWith("\"") || !value.endsWith("\"")) return null;
        StringBuilder out = new StringBuilder();
        for (int i = 1; i < value.length() - 1; i++) {
            char c = value.charAt(i);
            if (c == '"' || c == '\n' || c == '\r') return null;
            if (c == '\\') {
                if (++i >= value.length() - 1) return null;
                c = value.charAt(i);
                if (multiline && c >= '0' && c <= '9') {
                    // LuaJIT consumes at most three decimal digits for a single byte escape.
                    int valueByte = c - '0';
                    for (int digits = 1; digits < 3 && i + 1 < value.length() - 1; digits++) {
                        char next = value.charAt(i + 1);
                        if (next < '0' || next > '9') break;
                        valueByte = valueByte * 10 + next - '0';
                        i++;
                    }
                    if (valueByte > 255) return null;
                    c = (char) valueByte;
                } else if (c != '"' && c != '\\' && !(multiline && (c == '\n' || c == 'r' || c == 'n'))) {
                    return null;
                }
            }
            if (!multiline && (Character.isISOControl(c) || Character.getType(c) == Character.FORMAT
                    || c == '\u2028' || c == '\u2029')) return null;
            out.append(c);
        }
        return out.toString();
    }
}
