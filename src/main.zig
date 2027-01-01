const std = @import("std");
const Timer = @import("timer.zig");

// Termios imports for raw mode on Unix
const termios = std.os.linux.termios;
const tcgetattr = std.os.linux.tcgetattr;
const tcsetattr = std.os.linux.tcsetattr;
const STDIN_FILENO = std.os.linux.STDIN_FILENO;

const ISIG = @as(u32, 0x00000001);
const ICANON = @as(u32, 0x00000002);
const ECHO = @as(u32, 0x00000008);

var original_termios: termios = undefined;
var has_original_termios: bool = false;
var original_stdin_flags: c_int = 0;
var has_original_stdin_flags: bool = false;

fn enableRawMode() !void {
    var term: termios = undefined;
    if (tcgetattr(STDIN_FILENO, &term) != 0) return error.TermiosGetFailed;

    original_termios = term;
    has_original_termios = true;

    // Disable signals, canonical input, and echo for interactive single-key input.
    term.c_lflag &= ~(ISIG | ICANON | ECHO);

    if (tcsetattr(STDIN_FILENO, 0, &term) != 0) {
        has_original_termios = false;
        return error.TermiosSetFailed;
    }

    const flags = std.os.linux.fcntl(STDIN_FILENO, std.os.linux.F_GETFL, 0);
    if (@as(isize, @bitCast(flags)) < 0) {
        _ = tcsetattr(STDIN_FILENO, 0, &original_termios);
        has_original_termios = false;
        return error.FcntlFailed;
    }
    original_stdin_flags = @intCast(flags);
    has_original_stdin_flags = true;

    // Set STDIN to non-blocking for the read call
    if (@as(isize, @bitCast(std.os.linux.fcntl(STDIN_FILENO, std.os.linux.F_SETFL, original_stdin_flags | std.os.linux.O_NONBLOCK))) < 0) {
        _ = tcsetattr(STDIN_FILENO, 0, &original_termios);
        _ = std.os.linux.fcntl(STDIN_FILENO, std.os.linux.F_SETFL, original_stdin_flags);
        has_original_termios = false;
        has_original_stdin_flags = false;
        return error.FcntlFailed;
    }
}

fn disableRawMode() !void {
    if (has_original_termios) {
        _ = tcsetattr(STDIN_FILENO, 0, &original_termios);
    } else {
        var term: termios = undefined;
        if (tcgetattr(STDIN_FILENO, &term) == 0) {
            term.c_lflag |= (ISIG | ICANON | ECHO);
            _ = tcsetattr(STDIN_FILENO, 0, &term);
        }
    }

    if (has_original_stdin_flags) {
        _ = std.os.linux.fcntl(STDIN_FILENO, std.os.linux.F_SETFL, original_stdin_flags);
    }

    has_original_termios = false;
    has_original_stdin_flags = false;
}

pub const Stats = struct {
    sessions: u32,
    focus_secs: u32,
};

pub fn parseStats(content: []const u8) Stats {
    var sessions: u32 = 0;
    var focus_secs: u32 = 0;
    var count: usize = 0;
    var i: usize = 0;

    while (i < content.len and count < 2) {
        while (i < content.len and (content[i] == ' ' or content[i] == '\t' or content[i] == '\n' or content[i] == '\r')) {
            i += 1;
        }
        if (i >= content.len) break;

        const start = i;
        while (i < content.len and !(content[i] == ' ' or content[i] == '\t' or content[i] == '\n' or content[i] == '\r')) {
            i += 1;
        }

        const value = std.fmt.parseInt(u32, content[start..i], 10) catch 0;
        if (count == 0) {
            sessions = value;
        } else {
            focus_secs = value;
        }
        count += 1;
    }

    return Stats{ .sessions = sessions, .focus_secs = focus_secs };
}

fn loadStats() Stats {
    const file = std.fs.cwd().openFile("stats.txt", .{ .mode = .read_only }) catch return Stats{ .sessions = 0, .focus_secs = 0 };
    defer file.close();

    const content = file.readToEndAlloc(std.heap.page_allocator, 8 * 1024 * 1024) catch return Stats{ .sessions = 0, .focus_secs = 0 };
    defer std.heap.page_allocator.free(content);
    return parseStats(content);
}

fn saveStats(sessions: u32, focus_secs: u32) void {
    var buf: [64]u8 = undefined;
    const data = std.fmt.bufPrint(&buf, "{d} {d}\n", .{ sessions, focus_secs }) catch return;
    std.fs.cwd().writeFile("stats.txt", data) catch {};
}

fn logSessionAppend(task_label: []const u8, duration_mins: u32) void {
    const file = std.fs.cwd().createFile("history.log", .{ .truncate = false }) catch return;
    defer file.close();

    file.seekToEnd() catch return;

    var buf: [2048]u8 = undefined;
    const data = std.fmt.bufPrint(&buf, "Task: {s}, Duration: {d}m\n", .{ task_label, duration_mins }) catch return;
    _ = file.writeAll(data) catch {};
}

pub fn main() !void {
    var stdout = std.io.getStdOut().writer();
    var stdin = std.io.getStdIn().reader();

    var duration_mins: u32 = 25;
    var break_mins: u32 = 5;

    var task_label_buf: [1024]u8 = undefined;
    var task_label_len: usize = 0;
    const default_task_label = "Focus Session";
    @memcpy(task_label_buf[0..default_task_label.len], default_task_label);
    task_label_len = default_task_label.len;
    var task_label: []const u8 = task_label_buf[0..task_label_len];

    const args = try std.process.argsAlloc(
        std.heap.page_allocator,
    );
    defer std.process.argsFree(std.heap.page_allocator, args);

    const prog_name = if (args.len > 0) args[0] else "tui-task-timer";

    if (args.len > 1) {
        if (std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "-h")) {
            try stdout.print(
                "TUI Task Timer\n\n" ++
                    "Usage:\n" ++
                    "  {s} [--help|-h|--stats|--reset-stats]\n" ++
                    "  {s} [focus_minutes] [task_label] [break_minutes]\n\n" ++
                    "Options:\n" ++
                    "  -h, --help   Show this help and exit\n" ++
                    "  --stats      Print saved stats and session history, then exit\n" ++
                    "  --reset-stats Clear saved stats and session history, then exit\n\n" ++
                    "Controls:\n" ++
                    "  s start/resume  p pause  r reset  b break  +/- adjust focus\n" ++
                    "  U/I adjust break  n rename task  C clear stats/history  q quit\n",
                .{ prog_name, prog_name },
            );
            return;
        }

        if (std.mem.eql(u8, args[1], "--stats")) {
            const loaded = loadStats();
            var total_buf: [16]u8 = undefined;
            const total_formatted = Timer.TaskTimer.formatSeconds(&total_buf, loaded.focus_secs) catch "00:00";
            try stdout.print("Sessions: {d}\nTotal focus: {s}\n", .{ loaded.sessions, total_formatted });

            if (std.fs.cwd().openFile("history.log", .{ .mode = .read_only })) |file| {
                defer file.close();
                var buf: [8192]u8 = undefined;
                while (true) {
                    const bytes_read = file.read(&buf) catch break;
                    if (bytes_read == 0) break;
                    try stdout.writeAll(buf[0..bytes_read]);
                }
            } else |_| {}
            return;
        }

        if (std.mem.eql(u8, args[1], "--reset-stats") or std.mem.eql(u8, args[1], "--clear-stats") or std.mem.eql(u8, args[1], "--clear")) {
            saveStats(0, 0);
            std.fs.cwd().writeFile("history.log", "") catch {};
            try stdout.print("Stats and history cleared.\n", .{});
            return;
        }

        if (std.mem.startsWith(u8, args[1], "-")) {
            try stdout.print("Unknown option: {s}\nRun with --help for usage.\n", .{args[1]});
            return;
        }
    }

    if (args.len > 1) {
        if (std.fmt.parseInt(u32, args[1], 10)) |val| {
            if (val > 0) {
                duration_mins = val;
            } else {
                try stdout.print("Invalid duration provided. Using default 25m.\n", .{});
            }
        } else {
            try stdout.print("Invalid duration provided. Using default 25m.\n", .{});
        }
    }

    if (args.len > 2) {
        const arg_label = args[2];
        const n = @min(arg_label.len, task_label_buf.len);
        @memcpy(task_label_buf[0..n], arg_label[0..n]);
        task_label_len = n;
        task_label = task_label_buf[0..task_label_len];
    }

    if (args.len > 3) {
        if (std.fmt.parseInt(u32, args[3], 10)) |val| {
            if (val > 0) {
                break_mins = val;
            } else {
                try stdout.print("Invalid break duration provided. Using default 5m.\n", .{});
            }
        } else {
            try stdout.print("Invalid break duration provided. Using default 5m.\n", .{});
        }
    }

    var timer = Timer.TaskTimer.init(duration_mins);
    var time_buf: [16]u8 = undefined;
    var bar_buf: [64]u8 = undefined;
    var total_buf: [16]u8 = undefined;
    var task_name_buf: [1024]u8 = undefined;

    defer stdout.print("\x1b[?25h", .{}) catch {};
    defer disableRawMode() catch {};

    // Set terminal to raw mode and non-blocking input
    enableRawMode() catch |err| {
        try stdout.print("Failed to enable raw terminal mode: {}\n", .{err});
        return;
    };

    // Clear screen and move cursor to top-left
    try stdout.print("\x1b[2J\x1b[H", .{});

    try stdout.print("\x1b[1m\x1b[36m╔══════════════════════════════════════════════════════╗\x1b[0m\n", .{});
    try stdout.print("\x1b[1m\x1b[36m║\x1b[0m  \x1b[1mTUI Task Timer (Zig)\x1b[0m                                  \x1b[1m\x1b[36m║\x1b[0m\n", .{});
    try stdout.print("\x1b[1m\x1b[36m╠══════════════════════════════════════════════════════╣\x1b[0m\n", .{});
    try stdout.print("\x1b[1m\x1b[36m║\x1b[0m  Task: \x1b[33m{s}\x1b[0m                                      \x1b[1m\x1b[36m║\x1b[0m\n", .{task_label});
    try stdout.print("\x1b[1m\x1b[36m║\x1b[0m  Duration: {d} mins | Break: {d} mins                \x1b[1m\x1b[36m║\x1b[0m\n", .{ duration_mins, break_mins });
    try stdout.print("\x1b[1m\x1b[36m╚══════════════════════════════════════════════════════╝\x1b[0m\n", .{});
    try stdout.print("\nControls: [s]tart, [p]ause, [r]eset, [b]reak, [+/-] adj focus, [U/I] adj break, [n]ame, [C]lear stats, [q]uit\n", .{});
    try stdout.print("\x1b[2m-----------------------------------------------------\x1b[0m\n", .{});

    // Hide cursor
    try stdout.print("\x1b[?25l", .{});

    var is_running = false;
    var last_tick_ns = std.time.nanoTimestamp();

    var sessions_completed: u32 = 0;
    var total_focus_secs: u32 = 0;
    {
        const loaded = loadStats();
        sessions_completed = loaded.sessions;
        total_focus_secs = loaded.focus_secs;
    }

    while (true) {
        const formatted_time = timer.formatTime(&time_buf) catch "00:00";
        const total_formatted = Timer.TaskTimer.formatSeconds(&total_buf, total_focus_secs) catch "00:00";

        const status_text = switch (timer.state) {
            .Running => "\x1b[32mRUNNING\x1b[0m",
            .Paused => "\x1b[33mPAUSED \x1b[0m",
            .Break => "\x1b[35mBREAK  \x1b[0m",
            .Idle => "\x1b[34mIDLE   \x1b[0m",
        };

        const type_text = if (timer.state == .Break) "\x1b[35m[Break]\x1b[0m" else "\x1b[32m[Focus]\x1b[0m";
        const progress_bar = timer.formatProgressBar(&bar_buf) catch "[----------]";

        // Move cursor to a fixed line for status and another for stats to prevent flicker/overlap
        try stdout.print("\r\x1b[K\x1b[1mSession:\x1b[0m {s: <15} | {s} Status: {s} | Time: {s} | {s} ", .{
            task_label,
            type_text,
            status_text,
            formatted_time,
            progress_bar,
        });

        // Print stats on the next line, then move cursor back up
        try stdout.print("\n\x1b[K\x1b[2mTotal sessions: {d} | Total focus: {s}\x1b[0m", .{
            sessions_completed,
            total_formatted,
        });
        try stdout.print("\x1b[1A", .{});

        if (is_running) {
            const now = std.time.nanoTimestamp();

            // Catch up every whole second that elapsed while the main loop was delayed.
            while (is_running and now - last_tick_ns >= std.time.ns_per_s) {
                last_tick_ns += std.time.ns_per_s;

                const was_break = timer.state == .Break;

                // Count elapsed focus time before advancing the timer.
                if (timer.state == .Running and timer.remaining_secs > 0) {
                    total_focus_secs += 1;
                    if (total_focus_secs % 30 == 0) {
                        saveStats(sessions_completed, total_focus_secs);
                    }
                }

                if (timer.tick()) {
                    if (was_break) {
                        try stdout.print("\a", .{});
                        try stdout.print("\n\x1b[35m\x1b[1m ★ Break Finished! Ready to focus. ★ \x1b[0m\n", .{});
                        is_running = false;
                    } else {
                        timer.startBreak(break_mins);
                        try stdout.print("\a", .{});
                        try stdout.print("\n\x1b[32m\x1b[1m ★ Focus Session Complete! Starting Break... ★ \x1b[0m\n", .{});
                        sessions_completed += 1;
                        is_running = true;
                        saveStats(sessions_completed, total_focus_secs);
                        logSessionAppend(task_label, duration_mins);
                    }
                }
            }

            // Complete zero-duration phases without waiting for a full second.
            while (is_running and timer.remaining_secs == 0 and (timer.state == .Running or timer.state == .Break)) {
                last_tick_ns = now;
                const was_break = timer.state == .Break;

                if (timer.tick()) {
                    if (was_break) {
                        try stdout.print("\a", .{});
                        try stdout.print("\n\x1b[35m\x1b[1m ★ Break Finished! Ready to focus. ★ \x1b[0m\n", .{});
                        is_running = false;
                    } else {
                        timer.startBreak(break_mins);
                        try stdout.print("\a", .{});
                        try stdout.print("\n\x1b[32m\x1b[1m ★ Focus Session Complete! Starting Break... ★ \x1b[0m\n", .{});
                        sessions_completed += 1;
                        is_running = true;
                        saveStats(sessions_completed, total_focus_secs);
                        logSessionAppend(task_label, duration_mins);
                    }
                } else {
                    break;
                }
            }
        }

        while (true) {
            const key = stdin.readByte() catch break;
            switch (key) {
                's' => {
                    if (timer.state != .Running) {
                        timer.start();
                        is_running = true;
                        last_tick_ns = std.time.nanoTimestamp();
                    }
                },
                'p' => {
                    if (timer.state == .Running or timer.state == .Break) {
                        timer.pause();
                        is_running = false;
                        saveStats(sessions_completed, total_focus_secs);
                        try stdout.print("\x1b[5m\x1b[0m", .{});
                    }
                },
                'r' => {
                    timer.reset();
                    is_running = false;
                    saveStats(sessions_completed, total_focus_secs);
                },
                'b' => {
                    timer.startBreak(break_mins);
                    is_running = true;
                    last_tick_ns = std.time.nanoTimestamp();
                    saveStats(sessions_completed, total_focus_secs);
                },
                '+' => {
                    if (timer.state == .Idle or timer.state == .Paused) {
                        if (duration_mins < std.math.maxInt(u32)) {
                            duration_mins += 1;
                            timer.updateFocusDuration(duration_mins);
                            try stdout.print("\a", .{});
                        }
                    }
                },
                '-' => {
                    if (timer.state == .Idle or timer.state == .Paused) {
                        if (duration_mins > 1) {
                            duration_mins -= 1;
                            timer.updateFocusDuration(duration_mins);
                            try stdout.print("\a", .{});
                        }
                    }
                },
                'U' => {
                    if (timer.state == .Idle or timer.state == .Paused or timer.state == .Break) {
                        if (break_mins < std.math.maxInt(u32)) {
                            break_mins += 1;
                            timer.updateBreakDuration(break_mins);
                            try stdout.print("\a", .{});
                        }
                    }
                },
                'I' => {
                    if (timer.state == .Idle or timer.state == .Paused or timer.state == .Break) {
                        if (break_mins > 1) {
                            break_mins -= 1;
                            timer.updateBreakDuration(break_mins);
                            try stdout.print("\a", .{});
                        }
                    }
                },
                'n' => {
                    // Temporarily restore canonical input for naming.
                    disableRawMode() catch {};
                    try stdout.print("\x1b[?25h\n\x1b[1mEnter new task name: \x1b[0m", .{});

                    if (stdin.readUntilDelimiterOrEof(&task_name_buf, '\n') catch null) |name| {
                        const trimmed = std.mem.trim(u8, name, "\r\n");
                        if (trimmed.len > 0) {
                            const n = @min(trimmed.len, task_label_buf.len);
                            @memcpy(task_label_buf[0..n], trimmed[0..n]);
                            task_label_len = n;
                            task_label = task_label_buf[0..task_label_len];
                        }
                    }

                    enableRawMode() catch {};
                    try stdout.print("\x1b[?25l", .{}); // Re-hide cursor
                },
                'C' => {
                    sessions_completed = 0;
                    total_focus_secs = 0;
                    saveStats(0, 0);
                    std.fs.cwd().writeFile("history.log", "") catch {};
                    try stdout.print("\n\x1b[31m\x1b[1m ★ Stats and History Cleared ★ \x1b[0m\n", .{});
                },
                'q', 3 => {
                    saveStats(sessions_completed, total_focus_secs);
                    try stdout.print("\x1b[?25h\n\x1b[0mExiting...\n", .{});
                    return;
                },
                else => {},
            }
        }

        std.time.sleep(10 * std.time.ns_per_ms);
    }

    try stdout.print("\x1b[?25h", .{});
    try stdout.print("\nExiting...\n", .{});
}

test "parseStats returns zeros for empty input" {
    const stats = parseStats("");
    try std.testing.expectEqual(@as(u32, 0), stats.sessions);
    try std.testing.expectEqual(@as(u32, 0), stats.focus_secs);
}

test "parseStats parses session and focus seconds" {
    const stats = parseStats("3 1800");
    try std.testing.expectEqual(@as(u32, 3), stats.sessions);
    try std.testing.expectEqual(@as(u32, 1800), stats.focus_secs);
}

test "parseStats handles whitespace and ignores extra tokens" {
    const stats = parseStats("  7\n  4200 extra  ");
    try std.testing.expectEqual(@as(u32, 7), stats.sessions);
    try std.testing.expectEqual(@as(u32, 4200), stats.focus_secs);
}

test "parseStats treats malformed tokens as zero" {
    const stats = parseStats("abc def");
    try std.testing.expectEqual(@as(u32, 0), stats.sessions);
    try std.testing.expectEqual(@as(u32, 0), stats.focus_secs);
}
