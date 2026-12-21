const std = @import("std");
const Event = @import("events.zig").Event;
const KeyCode = @import("events.zig").KeyCode;
const Mods = @import("events.zig").Mods;

pub const Input = struct {
    fd: std.posix.fd_t,
    original: std.posix.termios,

    pub fn enable() !Input {
        const fd = std.posix.STDIN_FILENO;
        const original = try std.posix.tcgetattr(fd);
        var raw = original;

        raw.lflag.ECHO = false;
        raw.lflag.ICANON = false;
        raw.lflag.ISIG = false;
        raw.lflag.IEXTEN = false;

        raw.iflag.IXON = false;
        raw.iflag.ICRNL = false;
        raw.iflag.BRKINT = false;
        raw.iflag.INPCK = false;
        raw.iflag.ISTRIP = false;

        raw.cc[@backingInt(std.posix.V.MIN)] = 1;
        raw.cc[@backingInt(std.posix.V.TIME)] = 0;

        try std.posix.tcsetattr(fd, .FLUSH, raw);
        return .{ .fd = fd, .original = original };
    }

    pub fn disable(self: *Input) void {
        std.posix.tcsetattr(self.fd, .FLUSH, self.original) catch {};
    }

    fn readByte(self: *Input) !u8 {
        var buf: [1]u8 = undefined;

        while (true) {
            const n = std.posix.read(self.fd, &buf) catch |err| switch (err) {
                error.InputOutput => continue,
                else => return err,
            };

            if (n == 0) return error.EndOfStream;
            return buf[0];
        }
    }

    pub fn readEvent(self: *Input) !Event {
        const b = try self.readByte();
        return self.parseByte(b);
    }

    fn parseByte(self: *Input, b: u8) !Event {
        return switch (b) {
            0x1b => self.parseEscape(),
            '\r', '\n' => key(.enter),
            0x7f, 0x08 => key(.backspace),
            '\t' => key(.tab),
            0x01...0x07, 0x0b...0x0c, 0x0e...0x1a => {
                // Ctrl-A..Ctrl-Z, include Ctrl-C & Ctrl-Q
                const c: u21 = @as(u21, b - 1) + 'a';
                return keyMods(.{ .char = c }, .{ .ctrl = true });
            },
            0x20...0x7e => key(.{ .char = b }),
            0x80...0xff => self.parseUtf8(b),
            else => key(.escape),
        };
    }

    fn parseEscape(self: *Input) !Event {
        var pfd = [_]std.posix.pollfd{.{
            .fd = self.fd,
            .events = std.posix.POLL.IN,
            .revents = 0,
        }};
        const n = std.posix.poll(&pfd, 50) catch 0;
        if (n == 0) return key(.escape);

        const b1 = try self.readByte();
        if (b1 == '[') return self.parseCsi();
        if (b1 == 'O') return self.parseSs3();

        return .{ .key = .{ .code = .{ .char = b1 }, .mods = .{ .alt = true } } };
    }

    fn parseSs3(self: *Input) !Event {
        const b = try self.readByte();
        return switch (b) {
            'A' => key(.up),
            'B' => key(.down),
            'C' => key(.right),
            'D' => key(.left),
            'H' => key(.home),
            'F' => key(.end),
            else => key(.escape),
        };
    }

    fn parseCsi(self: *Input) !Event {
        const b = try self.readByte();

        return switch (b) {
            'A' => key(.up),
            'B' => key(.down),
            'C' => key(.right),
            'D' => key(.left),
            'H' => key(.home),
            'F' => key(.end),
            '3' => blk: {
                _ = try self.readByte();
                break :blk key(.delete);
            },
            '5' => blk: {
                _ = try self.readByte();
                break :blk key(.page_up);
            },
            '6' => blk: {
                _ = try self.readByte();
                break :blk key(.page_down);
            },
            else => key(.escape),
        };
    }

    fn parseUtf8(self: *Input, first: u8) !Event {
        var buf: [4]u8 = undefined;
        buf[0] = first;
        const len = std.unicode.utf8ByteSequenceLength(first) catch return key(.escape);

        var i: usize = 1;
        while (i < len) : (i += 1) buf[i] = try self.readByte();

        const cp = std.unicode.utf8Decode(buf[0..len]) catch return key(.escape);
        return key(.{ .char = cp });
    }
};

fn key(code: KeyCode) Event {
    return .{ .key = .{ .code = code } };
}

fn keyMods(code: KeyCode, mods: Mods) Event {
    return .{ .key = .{ .code = code, .mods = mods } };
}

const testing = std.testing;

const PipeInput = struct {
    input: Input,
    fds: [2]std.posix.fd_t,

    fn init(bytes: []const u8) !PipeInput {
        var fds: [2]std.posix.fd_t = undefined;
        if (std.c.pipe(&fds) != 0) return error.PipeFailed;
        errdefer {
            _ = std.c.close(fds[0]);
            _ = std.c.close(fds[1]);
        }

        if (bytes.len > 0) {
            var written: usize = 0;
            while (written < bytes.len) {
                const rc = std.c.write(fds[1], bytes.ptr + written, bytes.len - written);
                if (rc < 0) return error.WriteFailed;
                written += @intCast(rc);
            }
        }

        return .{ .input = .{ .fd = fds[0], .original = undefined }, .fds = fds };
    }

    fn deinit(self: *PipeInput) void {
        _ = std.c.close(self.fds[0]);
        _ = std.c.close(self.fds[1]);
    }

    fn read(self: *PipeInput) !Event {
        return self.input.readEvent();
    }
};

fn expectChar(bytes: []const u8, expected: u21) !void {
    var pi = try PipeInput.init(bytes);
    defer pi.deinit();
    const ev = try pi.read();
    switch (ev) {
        .key => |k| {
            try testing.expectEqual(KeyCode.char, std.meta.activeTag(k.code));
            try testing.expectEqual(expected, k.code.char);
            try testing.expectEqual(Mods{}, k.mods);
        },
    }
}

fn expectCode(bytes: []const u8, expected: KeyCode) !void {
    var pi = try PipeInput.init(bytes);
    defer pi.deinit();
    const ev = try pi.read();
    switch (ev) {
        .key => |k| {
            try testing.expectEqual(std.meta.activeTag(expected), std.meta.activeTag(k.code));
            try testing.expectEqual(Mods{}, k.mods);
        },
    }
}

fn expectCtrlChar(byte: u8, expected: u21) !void {
    const bytes = [_]u8{byte};
    var pi = try PipeInput.init(&bytes);
    defer pi.deinit();
    const ev = try pi.read();
    switch (ev) {
        .key => |k| {
            try testing.expectEqual(@as(u21, expected), k.code.char);
            try testing.expectEqual(Mods{ .ctrl = true }, k.mods);
        },
    }
}

test "parse ascii printable" {
    try expectChar("a", 'a');
    try expectChar("Z", 'Z');
    try expectChar("7", '7');
    try expectChar(" ", ' ');
}

test "parse enter tab backspace" {
    try expectCode("\r", .enter);
    try expectCode("\n", .enter);
    try expectCode("\t", .tab);
    try expectCode("\x7f", .backspace);
    try expectCode("\x08", .backspace);
}

test "parse ctrl keys" {
    try expectCtrlChar(0x01, 'a');
    try expectCtrlChar(0x03, 'c');
    try expectCtrlChar(0x11, 'q');
    try expectCtrlChar(0x1a, 'z');
}

test "parse utf8" {
    try expectChar("é", 0x00E9);
    try expectChar("€", 0x20AC);
}

test "parse csi arrows and navigation" {
    try expectCode("\x1b[A", .up);
    try expectCode("\x1b[B", .down);
    try expectCode("\x1b[C", .right);
    try expectCode("\x1b[D", .left);
    try expectCode("\x1b[H", .home);
    try expectCode("\x1b[F", .end);
    try expectCode("\x1b[3~", .delete);
    try expectCode("\x1b[5~", .page_up);
    try expectCode("\x1b[6~", .page_down);
}

test "parse ss3 arrows and navigation" {
    try expectCode("\x1bOA", .up);
    try expectCode("\x1bOB", .down);
    try expectCode("\x1bOC", .right);
    try expectCode("\x1bOD", .left);
    try expectCode("\x1bOH", .home);
    try expectCode("\x1bOF", .end);
}

test "parse escape alone" {
    try expectCode("\x1b", .escape);
}

test "parse alt key" {
    var pi = try PipeInput.init("\x1ba");
    defer pi.deinit();
    const ev = try pi.read();
    switch (ev) {
        .key => |k| {
            try testing.expectEqual(@as(u21, 'a'), k.code.char);
            try testing.expectEqual(Mods{ .alt = true }, k.mods);
        },
    }
}

test "parse unknown csi falls back to escape" {
    try expectCode("\x1b[Z", .escape);
}
