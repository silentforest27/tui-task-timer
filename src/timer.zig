const std = @import("std");

fn scaleRemaining(remaining: u32, old_duration: u32, new_duration: u32) u32 {
    if (remaining == 0) return 0;
    if (new_duration == 0) return 0;
    if (old_duration == 0) return new_duration;

    var rem = remaining;
    if (rem > old_duration) rem = old_duration;
    if (rem == 0) return 0;

    const scaled128 = (@as(u128, rem) * @as(u128, new_duration)) / @as(u128, old_duration);
    const scaled: u32 = if (scaled128 > new_duration) new_duration else @intCast(scaled128);
    if (scaled == 0) return 1;
    if (scaled > new_duration) return new_duration;
    return scaled;
}

fn minutesToSeconds(mins: u32) u32 {
    const seconds = @as(u64, mins) * 60;
    if (seconds > std.math.maxInt(u32)) return std.math.maxInt(u32);
    return @intCast(seconds);
}

pub const TimerState = enum {
    Idle,
    Running,
    Paused,
    Break,
};

pub const TaskTimer = struct {
    focus_duration_secs: u32,
    duration_secs: u32,
    remaining_secs: u32,
    state: TimerState,
    paused_from_break: bool = false,

    pub fn init(duration_mins: u32) TaskTimer {
        const secs = minutesToSeconds(duration_mins);
        return TaskTimer{
            .focus_duration_secs = secs,
            .duration_secs = secs,
            .remaining_secs = secs,
            .state = .Idle,
            .paused_from_break = false,
        };
    }

    pub fn start(self: *TaskTimer) void {
        if (self.state == .Paused) {
            if (self.paused_from_break) {
                self.state = .Break;
            } else {
                self.state = .Running;
            }
            if (self.remaining_secs == 0 and self.duration_secs > 0) {
                self.remaining_secs = self.duration_secs;
            }
            self.paused_from_break = false;
            return;
        }

        if (self.state == .Break) {
            // Starting a new focus session aborts the current break.
            self.duration_secs = self.focus_duration_secs;
            self.remaining_secs = self.focus_duration_secs;
        } else if (self.remaining_secs == 0) {
            // Restore the focus duration after a completed focus or break session.
            self.duration_secs = self.focus_duration_secs;
            self.remaining_secs = self.focus_duration_secs;
        }
        // A fresh start is never a resumed break.
        self.paused_from_break = false;
        self.state = .Running;
    }

    pub fn pause(self: *TaskTimer) void {
        if (self.state == .Running or self.state == .Break) {
            self.paused_from_break = self.state == .Break;
            self.state = .Paused;
        }
    }

    pub fn reset(self: *TaskTimer) void {
        self.duration_secs = self.focus_duration_secs;
        self.remaining_secs = self.focus_duration_secs;
        self.state = .Idle;
        self.paused_from_break = false;
    }

    pub fn startBreak(self: *TaskTimer, break_mins: u32) void {
        const secs = minutesToSeconds(break_mins);
        self.duration_secs = secs;
        self.remaining_secs = secs;
        self.state = .Break;
        self.paused_from_break = false;
    }

    pub fn updateFocusDuration(self: *TaskTimer, duration_mins: u32) void {
        const secs = minutesToSeconds(duration_mins);
        self.focus_duration_secs = secs;
        if (self.state == .Idle) {
            self.duration_secs = secs;
            self.remaining_secs = secs;
        } else if (self.state == .Paused and !self.paused_from_break) {
            self.remaining_secs = scaleRemaining(self.remaining_secs, self.duration_secs, secs);
            self.duration_secs = secs;
        }
    }

    pub fn updateBreakDuration(self: *TaskTimer, break_mins: u32) void {
        const secs = minutesToSeconds(break_mins);
        if (self.state == .Break) {
            self.remaining_secs = scaleRemaining(self.remaining_secs, self.duration_secs, secs);
            self.duration_secs = secs;
        } else if (self.state == .Paused and self.paused_from_break) {
            self.remaining_secs = scaleRemaining(self.remaining_secs, self.duration_secs, secs);
            self.duration_secs = secs;
        }
    }

    pub fn elapsedSeconds(self: TaskTimer) u32 {
        if (self.remaining_secs >= self.duration_secs) return 0;
        return self.duration_secs - self.remaining_secs;
    }

    pub fn isFinished(self: TaskTimer) bool {
        return self.remaining_secs == 0;
    }

    pub fn isComplete(self: TaskTimer) bool {
        return self.isFinished();
    }

    pub fn progressPercent(self: TaskTimer) u32 {
        if (self.duration_secs == 0) return 0;
        const elapsed = self.elapsedSeconds();
        return @intCast((@as(u64, elapsed) * 100) / self.duration_secs);
    }

    pub fn remainingPercent(self: TaskTimer) u32 {
        if (self.duration_secs == 0) return 0;
        return 100 - self.progressPercent();
    }

    pub fn elapsedMinutes(self: TaskTimer) u32 {
        return self.elapsedSeconds() / 60;
    }

    pub fn remainingMinutes(self: TaskTimer) u32 {
        return self.remaining_secs / 60;
    }

    pub fn remainingSeconds(self: TaskTimer) u32 {
        return self.remaining_secs;
    }

    pub fn durationSeconds(self: TaskTimer) u32 {
        return self.duration_secs;
    }

    pub fn focusDurationSeconds(self: TaskTimer) u32 {
        return self.focus_duration_secs;
    }

    pub fn durationMinutes(self: TaskTimer) u32 {
        return self.duration_secs / 60;
    }

    pub fn focusDurationMinutes(self: TaskTimer) u32 {
        return self.focus_duration_secs / 60;
    }

    pub fn isIdle(self: TaskTimer) bool {
        return self.state == .Idle;
    }

    pub fn isRunning(self: TaskTimer) bool {
        return self.state == .Running;
    }

    pub fn isPaused(self: TaskTimer) bool {
        return self.state == .Paused;
    }

    pub fn isBreak(self: TaskTimer) bool {
        return self.state == .Break;
    }

    pub fn isActive(self: TaskTimer) bool {
        return self.state == .Running or self.state == .Break or self.state == .Paused;
    }

    pub fn tick(self: *TaskTimer) bool {
        if (self.state == .Running or self.state == .Break) {
            if (self.remaining_secs == 0) {
                self.state = .Idle;
                self.paused_from_break = false;
                return true;
            }

            self.remaining_secs -= 1;
            if (self.remaining_secs == 0) {
                self.state = .Idle;
                self.paused_from_break = false;
                return true;
            }
        }
        return false;
    }

    pub fn formatTime(self: TaskTimer, buf: []u8) ![]const u8 {
        return formatSeconds(buf, self.remaining_secs);
    }

    pub fn formatSeconds(buf: []u8, total_secs: u32) ![]const u8 {
        const hours = total_secs / 3600;
        const mins = (total_secs % 3600) / 60;
        const secs = total_secs % 60;
        if (hours > 0) {
            return std.fmt.bufPrint(buf, "{d:0>2}:{d:0>2}:{d:0>2}", .{ hours, mins, secs });
        } else {
            return std.fmt.bufPrint(buf, "{d:0>2}:{d:0>2}", .{ mins, secs });
        }
    }

    pub fn formatProgressBar(self: TaskTimer, buf: []u8) ![]const u8 {
        const width = 20;
        if (buf.len < 36) return error.BufferTooSmall;

        if (self.duration_secs == 0) return error.InvalidDuration;

        const elapsed: u32 = if (self.remaining_secs >= self.duration_secs)
            0
        else
            self.duration_secs - self.remaining_secs;
        const filled: usize = @intCast((@as(u64, elapsed) * width) / self.duration_secs);
        const percent: u32 = self.progressPercent();

        var out_idx: usize = 0;
        buf[out_idx] = '[';
        out_idx += 1;

        const color_code = switch (self.state) {
            .Running => "\x1b[32m",
            .Paused => "\x1b[33m",
            .Break => "\x1b[35m",
            .Idle => "\x1b[37m",
        };
        const reset_code = "\x1b[0m";

        // Always apply color if we have a bar to draw
        @memcpy(buf[out_idx..][0..color_code.len], color_code);
        out_idx += color_code.len;

        for (0..width) |i| {
            if (i < filled) {
                buf[out_idx] = '=';
                out_idx += 1;
            } else {
                buf[out_idx] = '-';
                out_idx += 1;
            }
        }

        @memcpy(buf[out_idx..][0..reset_code.len], reset_code);
        out_idx += reset_code.len;

        buf[out_idx] = ']';
        out_idx += 1;

        const pct_str = try std.fmt.bufPrint(buf[out_idx..], " {d}%", .{percent});
        out_idx += pct_str.len;

        return buf[0..out_idx];
    }
};

test "init creates an idle focus timer" {
    const timer = TaskTimer.init(25);
    try std.testing.expectEqual(@as(u32, 25 * 60), timer.remaining_secs);
    try std.testing.expectEqual(TimerState.Idle, timer.state);
    try std.testing.expectEqual(@as(u32, 25 * 60), timer.focus_duration_secs);
}

test "tick counts down and finishes" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.remaining_secs = 2;

    try std.testing.expect(!timer.tick());
    try std.testing.expectEqual(@as(u32, 1), timer.remaining_secs);
    try std.testing.expectEqual(TimerState.Running, timer.state);

    try std.testing.expect(timer.tick());
    try std.testing.expectEqual(@as(u32, 0), timer.remaining_secs);
    try std.testing.expectEqual(TimerState.Idle, timer.state);
}

test "startBreak and tick finish a break" {
    var timer = TaskTimer.init(1);
    timer.startBreak(1);
    timer.remaining_secs = 1;

    try std.testing.expect(timer.tick());
    try std.testing.expectEqual(@as(u32, 0), timer.remaining_secs);
    try std.testing.expectEqual(TimerState.Idle, timer.state);
}

test "formatTime and formatSeconds" {
    var buf: [16]u8 = undefined;
    const long = try TaskTimer.formatSeconds(&buf, 3661);
    try std.testing.expectEqualStrings("01:01:01", long);

    var timer = TaskTimer.init(1);
    timer.remaining_secs = 5;
    const short = try timer.formatTime(&buf);
    try std.testing.expectEqualStrings("00:05", short);
}

test "formatProgressBar reports elapsed percentage" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.remaining_secs = 30;

    var buf: [64]u8 = undefined;
    const bar = try timer.formatProgressBar(&buf);
    try std.testing.expect(std.mem.indexOf(u8, bar, "50%") != null);
}

test "reset restores the focus duration" {
    var timer = TaskTimer.init(2);
    timer.state = .Running;
    timer.remaining_secs = 10;

    timer.reset();
    try std.testing.expectEqual(@as(u32, 120), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 120), timer.duration_secs);
    try std.testing.expectEqual(TimerState.Idle, timer.state);
}

test "pause and resume preserves a paused focus session" {
    var timer = TaskTimer.init(2);
    timer.state = .Running;
    timer.remaining_secs = 90;
    timer.duration_secs = 120;

    timer.pause();
    try std.testing.expectEqual(TimerState.Paused, timer.state);
    try std.testing.expect(!timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 90), timer.remaining_secs);

    timer.start();
    try std.testing.expectEqual(TimerState.Running, timer.state);
    try std.testing.expectEqual(@as(u32, 90), timer.remaining_secs);
}

test "pause and resume preserves a paused break" {
    var timer = TaskTimer.init(2);
    timer.startBreak(1);
    timer.remaining_secs = 45;
    timer.duration_secs = 60;

    timer.pause();
    try std.testing.expectEqual(TimerState.Paused, timer.state);
    try std.testing.expect(timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 45), timer.remaining_secs);

    timer.start();
    try std.testing.expectEqual(TimerState.Break, timer.state);
    try std.testing.expect(!timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 45), timer.remaining_secs);
}

test "starting after a completed break restores focus duration" {
    var timer = TaskTimer.init(3);
    timer.startBreak(2);
    timer.remaining_secs = 0;
    timer.state = .Idle;

    timer.start();
    try std.testing.expectEqual(TimerState.Running, timer.state);
    try std.testing.expectEqual(@as(u32, 3 * 60), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 3 * 60), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 3 * 60), timer.focus_duration_secs);
}

test "focus duration updates ignore a paused break" {
    var timer = TaskTimer.init(2);
    timer.startBreak(1);
    timer.remaining_secs = 40;
    timer.duration_secs = 60;
    timer.pause();

    timer.updateFocusDuration(5);
    try std.testing.expectEqual(@as(u32, 5 * 60), timer.focus_duration_secs);
    try std.testing.expectEqual(@as(u32, 40), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 60), timer.duration_secs);
}

test "formatProgressBar clamps when remaining exceeds duration" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.duration_secs = 60;
    timer.remaining_secs = 100;

    var buf: [64]u8 = undefined;
    const bar = try timer.formatProgressBar(&buf);
    try std.testing.expect(std.mem.indexOf(u8, bar, "0%") != null);
}

test "start restores a paused focus timer with no remaining time" {
    var timer = TaskTimer.init(2);
    timer.state = .Paused;
    timer.paused_from_break = false;
    timer.duration_secs = 120;
    timer.remaining_secs = 0;

    timer.start();
    try std.testing.expectEqual(TimerState.Running, timer.state);
    try std.testing.expectEqual(@as(u32, 120), timer.remaining_secs);
}

test "start restores a paused break with no remaining time" {
    var timer = TaskTimer.init(2);
    timer.state = .Paused;
    timer.paused_from_break = true;
    timer.duration_secs = 60;
    timer.remaining_secs = 0;

    timer.start();
    try std.testing.expectEqual(TimerState.Break, timer.state);
    try std.testing.expect(!timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 60), timer.remaining_secs);
}

test "focus duration update scales paused remaining time" {
    var timer = TaskTimer.init(2);
    timer.state = .Paused;
    timer.paused_from_break = false;
    timer.duration_secs = 120;
    timer.remaining_secs = 1;

    timer.updateFocusDuration(1);
    try std.testing.expectEqual(@as(u32, 60), timer.focus_duration_secs);
    try std.testing.expectEqual(@as(u32, 60), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 1), timer.remaining_secs);
}

test "break duration update scales an active break" {
    var timer = TaskTimer.init(2);
    timer.startBreak(2);
    timer.remaining_secs = 30;
    timer.duration_secs = 120;

    timer.updateBreakDuration(1);
    try std.testing.expectEqual(TimerState.Break, timer.state);
    try std.testing.expectEqual(@as(u32, 60), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 15), timer.remaining_secs);
}

test "break duration update scales a paused break" {
    var timer = TaskTimer.init(2);
    timer.startBreak(2);
    timer.remaining_secs = 30;
    timer.duration_secs = 120;
    timer.pause();

    timer.updateBreakDuration(1);
    try std.testing.expectEqual(TimerState.Paused, timer.state);
    try std.testing.expect(timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 60), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 15), timer.remaining_secs);
}

test "large durations do not overflow" {
    const timer = TaskTimer.init(std.math.maxInt(u32));
    try std.testing.expectEqual(std.math.maxInt(u32), timer.remaining_secs);
    try std.testing.expectEqual(std.math.maxInt(u32), timer.duration_secs);
    try std.testing.expectEqual(std.math.maxInt(u32), timer.focus_duration_secs);

    var paused = TaskTimer.init(1);
    paused.state = .Paused;
    paused.paused_from_break = false;
    paused.duration_secs = 60;
    paused.remaining_secs = 30;
    paused.updateFocusDuration(std.math.maxInt(u32));
    try std.testing.expectEqual(std.math.maxInt(u32), paused.focus_duration_secs);
    try std.testing.expectEqual(std.math.maxInt(u32), paused.duration_secs);
    try std.testing.expect(paused.remaining_secs <= paused.duration_secs);

    var breaking = TaskTimer.init(1);
    breaking.startBreak(std.math.maxInt(u32));
    try std.testing.expectEqual(std.math.maxInt(u32), breaking.duration_secs);
    try std.testing.expectEqual(std.math.maxInt(u32), breaking.remaining_secs);
}

test "formatProgressBar accepts a buffer of its actual maximum size" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.remaining_secs = 30;

    var buf: [36]u8 = undefined;
    const bar = try timer.formatProgressBar(&buf);
    try std.testing.expect(bar.len <= buf.len);
    try std.testing.expect(std.mem.indexOf(u8, bar, "50%") != null);

    var small: [35]u8 = undefined;
    try std.testing.expectError(error.BufferTooSmall, timer.formatProgressBar(&small));
}

test "tick finishes a zero-duration focus timer" {
    var timer = TaskTimer.init(0);
    timer.start();

    try std.testing.expect(timer.tick());
    try std.testing.expectEqual(TimerState.Idle, timer.state);
    try std.testing.expectEqual(@as(u32, 0), timer.remaining_secs);
}

test "tick finishes a zero-duration break" {
    var timer = TaskTimer.init(1);
    timer.startBreak(0);

    try std.testing.expect(timer.tick());
    try std.testing.expectEqual(TimerState.Idle, timer.state);
    try std.testing.expectEqual(@as(u32, 0), timer.remaining_secs);
}

test "idle timer tick does not report completion" {
    var timer = TaskTimer.init(1);
    try std.testing.expect(!timer.tick());
    try std.testing.expectEqual(TimerState.Idle, timer.state);
    try std.testing.expectEqual(@as(u32, 60), timer.remaining_secs);
}

test "zero-duration focus timer can be started" {
    var timer = TaskTimer.init(0);
    timer.start();
    try std.testing.expectEqual(TimerState.Running, timer.state);
    try std.testing.expectEqual(@as(u32, 0), timer.remaining_secs);
    try std.testing.expect(timer.tick());
}

test "formatSeconds formats zero seconds" {
    var buf: [8]u8 = undefined;
    const formatted = try TaskTimer.formatSeconds(&buf, 0);
    try std.testing.expectEqualStrings("00:00", formatted);
}

test "formatProgressBar handles a completed session" {
    var timer = TaskTimer.init(1);
    timer.state = .Idle;
    timer.remaining_secs = 0;
    timer.duration_secs = 60;
    var buf: [64]u8 = undefined;
    const bar = try timer.formatProgressBar(&buf);
    try std.testing.expect(std.mem.indexOf(u8, bar, "100%") != null);
}

test "updating focus duration while running preserves the current session" {
    var timer = TaskTimer.init(2);
    timer.state = .Running;
    timer.duration_secs = 120;
    timer.remaining_secs = 90;
    timer.updateFocusDuration(5);
    try std.testing.expectEqual(@as(u32, 5 * 60), timer.focus_duration_secs);
    try std.testing.expectEqual(@as(u32, 120), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 90), timer.remaining_secs);
}

test "rescaling a completed paused timer keeps it complete" {
    var focus = TaskTimer.init(2);
    focus.state = .Paused;
    focus.paused_from_break = false;
    focus.duration_secs = 0;
    focus.remaining_secs = 0;

    focus.updateFocusDuration(3);
    try std.testing.expectEqual(@as(u32, 3 * 60), focus.focus_duration_secs);
    try std.testing.expectEqual(@as(u32, 3 * 60), focus.duration_secs);
    try std.testing.expectEqual(@as(u32, 0), focus.remaining_secs);

    var brk = TaskTimer.init(2);
    brk.startBreak(2);
    brk.remaining_secs = 0;
    brk.duration_secs = 0;
    brk.pause();

    brk.updateBreakDuration(3);
    try std.testing.expectEqual(TimerState.Paused, brk.state);
    try std.testing.expect(brk.paused_from_break);
    try std.testing.expectEqual(@as(u32, 3 * 60), brk.duration_secs);
    try std.testing.expectEqual(@as(u32, 0), brk.remaining_secs);
}

test "tick clears paused-from-break flag on completion" {
    var running = TaskTimer.init(1);
    running.state = .Running;
    running.paused_from_break = true;
    running.remaining_secs = 1;

    try std.testing.expect(running.tick());
    try std.testing.expectEqual(TimerState.Idle, running.state);
    try std.testing.expect(!running.paused_from_break);

    var breaking = TaskTimer.init(1);
    breaking.startBreak(1);
    breaking.paused_from_break = true;
    breaking.remaining_secs = 1;

    try std.testing.expect(breaking.tick());
    try std.testing.expectEqual(TimerState.Idle, breaking.state);
    try std.testing.expect(!breaking.paused_from_break);
}

test "start clears paused-from-break flag when starting fresh" {
    var timer = TaskTimer.init(1);
    timer.paused_from_break = true;
    timer.remaining_secs = 0;

    timer.start();
    try std.testing.expectEqual(TimerState.Running, timer.state);
    try std.testing.expect(!timer.paused_from_break);
}

test "start aborts an active break and restores focus" {
    var timer = TaskTimer.init(2);
    timer.startBreak(1);
    timer.remaining_secs = 45;
    timer.duration_secs = 60;

    timer.start();
    try std.testing.expectEqual(TimerState.Running, timer.state);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.duration_secs);
    try std.testing.expect(!timer.paused_from_break);
}

test "tick does not change a paused timer" {
    var timer = TaskTimer.init(2);
    timer.state = .Paused;
    timer.paused_from_break = true;
    timer.remaining_secs = 45;
    timer.duration_secs = 60;

    try std.testing.expect(!timer.tick());
    try std.testing.expectEqual(TimerState.Paused, timer.state);
    try std.testing.expect(timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 45), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 60), timer.duration_secs);
}

test "updateBreakDuration while idle leaves the timer unchanged" {
    var timer = TaskTimer.init(2);
    const before_remaining = timer.remaining_secs;
    const before_duration = timer.duration_secs;

    timer.updateBreakDuration(5);
    try std.testing.expectEqual(before_remaining, timer.remaining_secs);
    try std.testing.expectEqual(before_duration, timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.focus_duration_secs);
}

test "reset during a break restores focus duration" {
    var timer = TaskTimer.init(2);
    timer.startBreak(1);
    timer.remaining_secs = 30;
    timer.duration_secs = 60;

    timer.reset();
    try std.testing.expectEqual(TimerState.Idle, timer.state);
    try std.testing.expect(!timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.focus_duration_secs);
}

test "reset during a paused break restores focus duration" {
    var timer = TaskTimer.init(2);
    timer.startBreak(1);
    timer.remaining_secs = 30;
    timer.duration_secs = 60;
    timer.pause();

    timer.reset();
    try std.testing.expectEqual(TimerState.Idle, timer.state);
    try std.testing.expect(!timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.focus_duration_secs);
}

test "updateFocusDuration during a break updates only future focus duration" {
    var timer = TaskTimer.init(2);
    timer.startBreak(1);
    timer.remaining_secs = 30;
    timer.duration_secs = 60;

    timer.updateFocusDuration(5);
    try std.testing.expectEqual(@as(u32, 5 * 60), timer.focus_duration_secs);
    try std.testing.expectEqual(@as(u32, 30), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 60), timer.duration_secs);
    try std.testing.expectEqual(TimerState.Break, timer.state);
}

test "updateBreakDuration during running leaves the current focus session unchanged" {
    var timer = TaskTimer.init(2);
    timer.state = .Running;
    timer.remaining_secs = 90;
    timer.duration_secs = 120;

    timer.updateBreakDuration(5);
    try std.testing.expectEqual(TimerState.Running, timer.state);
    try std.testing.expectEqual(@as(u32, 90), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 120), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.focus_duration_secs);
}

test "updateBreakDuration during a paused focus session leaves it unchanged" {
    var timer = TaskTimer.init(2);
    timer.state = .Paused;
    timer.paused_from_break = false;
    timer.remaining_secs = 90;
    timer.duration_secs = 120;

    timer.updateBreakDuration(5);
    try std.testing.expectEqual(TimerState.Paused, timer.state);
    try std.testing.expect(!timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 90), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 120), timer.duration_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.focus_duration_secs);
}

test "tick with zero remaining running time clears paused-from-break flag" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.paused_from_break = true;
    timer.remaining_secs = 0;

    try std.testing.expect(timer.tick());
    try std.testing.expectEqual(TimerState.Idle, timer.state);
    try std.testing.expectEqual(@as(u32, 0), timer.remaining_secs);
    try std.testing.expect(!timer.paused_from_break);
}

test "start from an active break with zero remaining time starts focus" {
    var timer = TaskTimer.init(2);
    timer.startBreak(1);
    timer.remaining_secs = 0;
    timer.state = .Break;

    timer.start();
    try std.testing.expectEqual(TimerState.Running, timer.state);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 2 * 60), timer.duration_secs);
    try std.testing.expect(!timer.paused_from_break);
}

test "pause from idle is a no-op" {
    var timer = TaskTimer.init(2);
    timer.remaining_secs = 60;
    timer.duration_secs = 120;

    timer.pause();
    try std.testing.expectEqual(TimerState.Idle, timer.state);
    try std.testing.expect(!timer.paused_from_break);
    try std.testing.expectEqual(@as(u32, 60), timer.remaining_secs);
    try std.testing.expectEqual(@as(u32, 120), timer.duration_secs);
}

test "elapsedSeconds reports elapsed time for a running timer" {
    var timer = TaskTimer.init(2);
    timer.state = .Running;
    timer.duration_secs = 120;
    timer.remaining_secs = 90;

    try std.testing.expectEqual(@as(u32, 30), timer.elapsedSeconds());
}

test "elapsedSeconds reports elapsed time for a break" {
    var timer = TaskTimer.init(2);
    timer.startBreak(1);
    timer.duration_secs = 60;
    timer.remaining_secs = 15;

    try std.testing.expectEqual(@as(u32, 45), timer.elapsedSeconds());
}

test "elapsedSeconds clamps when remaining exceeds duration" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.duration_secs = 60;
    timer.remaining_secs = 100;

    try std.testing.expectEqual(@as(u32, 0), timer.elapsedSeconds());
}

test "elapsedSeconds reports full duration when complete" {
    var timer = TaskTimer.init(1);
    timer.state = .Idle;
    timer.duration_secs = 60;
    timer.remaining_secs = 0;

    try std.testing.expectEqual(@as(u32, 60), timer.elapsedSeconds());
}

test "elapsedSeconds handles a zero-duration timer" {
    var timer = TaskTimer.init(0);
    timer.state = .Running;
    timer.duration_secs = 0;
    timer.remaining_secs = 0;

    try std.testing.expectEqual(@as(u32, 0), timer.elapsedSeconds());
}

test "isFinished reflects remaining time" {
    var timer = TaskTimer.init(1);
    timer.remaining_secs = 5;
    try std.testing.expect(!timer.isFinished());

    timer.remaining_secs = 0;
    try std.testing.expect(timer.isFinished());
}

test "progressPercent reports elapsed percentage" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.duration_secs = 60;
    timer.remaining_secs = 30;

    try std.testing.expectEqual(@as(u32, 50), timer.progressPercent());
}

test "progressPercent clamps when remaining exceeds duration" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.duration_secs = 60;
    timer.remaining_secs = 100;

    try std.testing.expectEqual(@as(u32, 0), timer.progressPercent());
}

test "progressPercent reports full duration when complete" {
    var timer = TaskTimer.init(1);
    timer.state = .Idle;
    timer.duration_secs = 60;
    timer.remaining_secs = 0;

    try std.testing.expectEqual(@as(u32, 100), timer.progressPercent());
}

test "progressPercent handles a zero-duration timer" {
    var timer = TaskTimer.init(0);
    timer.state = .Running;
    timer.duration_secs = 0;
    timer.remaining_secs = 0;

    try std.testing.expectEqual(@as(u32, 0), timer.progressPercent());
}

test "isIdle reports idle state" {
    var timer = TaskTimer.init(1);
    try std.testing.expect(timer.isIdle());
    timer.state = .Running;
    try std.testing.expect(!timer.isIdle());
}

test "isRunning reports running state" {
    var timer = TaskTimer.init(1);
    try std.testing.expect(!timer.isRunning());
    timer.state = .Running;
    try std.testing.expect(timer.isRunning());
}

test "isPaused reports paused state" {
    var timer = TaskTimer.init(1);
    try std.testing.expect(!timer.isPaused());
    timer.state = .Paused;
    try std.testing.expect(timer.isPaused());
}

test "isBreak reports break state" {
    var timer = TaskTimer.init(1);
    try std.testing.expect(!timer.isBreak());
    timer.startBreak(1);
    try std.testing.expect(timer.isBreak());
}

test "isActive reports any non-idle session" {
    var timer = TaskTimer.init(1);
    try std.testing.expect(!timer.isActive());
    timer.state = .Running;
    try std.testing.expect(timer.isActive());
    timer.state = .Paused;
    try std.testing.expect(timer.isActive());
    timer.state = .Break;
    try std.testing.expect(timer.isActive());
    timer.state = .Idle;
    try std.testing.expect(!timer.isActive());
}

test "remainingPercent reports remaining percentage" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.duration_secs = 60;
    timer.remaining_secs = 30;

    try std.testing.expectEqual(@as(u32, 50), timer.remainingPercent());
}

test "remainingPercent clamps when remaining exceeds duration" {
    var timer = TaskTimer.init(1);
    timer.state = .Running;
    timer.duration_secs = 60;
    timer.remaining_secs = 100;

    try std.testing.expectEqual(@as(u32, 100), timer.remainingPercent());
}

test "remainingPercent reports zero when complete" {
    var timer = TaskTimer.init(1);
    timer.state = .Idle;
    timer.duration_secs = 60;
    timer.remaining_secs = 0;

    try std.testing.expectEqual(@as(u32, 0), timer.remainingPercent());
}

test "remainingPercent handles a zero-duration timer" {
    var timer = TaskTimer.init(0);
    timer.state = .Running;
    timer.duration_secs = 0;
    timer.remaining_secs = 0;

    try std.testing.expectEqual(@as(u32, 0), timer.remainingPercent());
}

test "elapsedMinutes reports elapsed whole minutes" {
    var timer = TaskTimer.init(2);
    timer.state = .Running;
    timer.duration_secs = 120;
    timer.remaining_secs = 30;

    try std.testing.expectEqual(@as(u32, 1), timer.elapsedMinutes());
}

test "remainingMinutes reports remaining whole minutes" {
    var timer = TaskTimer.init(2);
    timer.state = .Running;
    timer.duration_secs = 120;
    timer.remaining_secs = 90;

    try std.testing.expectEqual(@as(u32, 1), timer.remainingMinutes());
}

test "remainingSeconds reports remaining seconds" {
    var timer = TaskTimer.init(2);
    timer.state = .Running;
    timer.duration_secs = 120;
    timer.remaining_secs = 90;

    try std.testing.expectEqual(@as(u32, 90), timer.remainingSeconds());
}

test "durationSeconds reports current duration seconds" {
    var timer = TaskTimer.init(2);
    timer.duration_secs = 120;

    try std.testing.expectEqual(@as(u32, 120), timer.durationSeconds());
}

test "focusDurationSeconds reports focus duration seconds" {
    var timer = TaskTimer.init(2);
    timer.focus_duration_secs = 300;

    try std.testing.expectEqual(@as(u32, 300), timer.focusDurationSeconds());
}

test "durationMinutes reports current duration minutes" {
    var timer = TaskTimer.init(2);
    timer.duration_secs = 120;

    try std.testing.expectEqual(@as(u32, 2), timer.durationMinutes());
}

test "focusDurationMinutes reports focus duration minutes" {
    var timer = TaskTimer.init(2);
    timer.focus_duration_secs = 300;

    try std.testing.expectEqual(@as(u32, 5), timer.focusDurationMinutes());
}

test "isComplete mirrors isFinished" {
    var timer = TaskTimer.init(1);
    timer.remaining_secs = 5;
    try std.testing.expect(!timer.isComplete());

    timer.remaining_secs = 0;
    try std.testing.expect(timer.isComplete());
}
