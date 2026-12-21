const std = @import("std");
const zui = @import("zui");

const App = struct {
    running: bool = true,
    text: std.ArrayList(u8) = .empty,

    fn deinit(self: *App, allocator: std.mem.Allocator) void {
        self.text.deinit(allocator);
    }

    fn handleEvent(self: *App, allocator: std.mem.Allocator, event: zui.keyboard.event.Event) void {
        switch (event) {
            .key => |k| self.handleKey(allocator, k),
        }
    }

    fn handleKey(self: *App, allocator: std.mem.Allocator, k: zui.keyboard.event.Key) void {
        if (k.mods.ctrl) {
            switch (k.code) {
                .char => |c| switch (c) {
                    'c', 'q' => self.running = false,
                    else => {},
                },
                else => {},
            }
            return;
        }

        switch (k.code) {
            .char => |cp| {
                var buf: [4]u8 = undefined;
                const len = std.unicode.utf8Encode(cp, &buf) catch return;
                self.text.appendSlice(allocator, buf[0..len]) catch {};
            },
            .enter => self.text.append(allocator, '\n') catch {},
            .backspace => self.popChar(),
            .escape => self.running = false,
            else => {},
        }
    }

    fn popChar(self: *App) void {
        if (self.text.items.len == 0) return;
        var i: usize = self.text.items.len - 1;
        while (i > 0 and (self.text.items[i] & 0b1100_0000) == 0b1000_0000) : (i += 1) {}
        self.text.shrinkRetainingCapacity(i);
    }
};

fn render(app: *App, frame: *zui.terminal.Frame) void {
    const screen = frame.size();

    const horizontal_chunks = zui.Layout.init(&.{
        .{ .Length = 8 }, // number
        .{ .Fill = 1 }, // buffer
    })
        .dir(.Horizontal)
        .split(frame.allocator, screen) catch return;

    const number_area = horizontal_chunks[0];
    const buffer_area = horizontal_chunks[1];

    var lines: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    for (app.text.items, 0..) |c, i| {
        if (c == '\n') {
            lines.append(frame.allocator, app.text.items[start..i]) catch return;
            start = i + 1;
        }
    }
    lines.append(frame.allocator, app.text.items[start..]) catch return;

    const tab = frame.allocator.alloc([]u8, @max(lines.items.len, 1)) catch return;
    for (tab, 0..) |*cell, i| {
        cell.* = frame.allocator.print("{d}", .{i + 1}) catch return;
    }

    const numbers: zui.widgets.List = .{
        .items = tab,
        .block = .{ .borders = .{ .right = true } },
        .alignement = .Right,
    };
    numbers.render(number_area, frame.buffer);

    // Texte (rendu direct ligne par ligne)
    for (lines.items, 0..) |line, i| {
        if (i >= buffer_area.height) break;
        const y = buffer_area.y + @as(u16, @intCast(i));
        const end = @min(line.len, buffer_area.width);
        frame.buffer.setString(buffer_area.x, y, line[0..end], .{});
        const col = std.unicode.utf8CountCodepoints(line) catch line.len;
        const cursor_x = buffer_area.x + @min(@as(u16, @intCast(col)), buffer_area.width -| 1);
        const cursor_y = buffer_area.y + @as(u16, @intCast(i));
        frame.setCursor(cursor_x, cursor_y);
    }
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var stoudt_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(init.io, &stoudt_buf);
    const stdout = &stdout_writer.interface;

    var term: zui.terminal.Terminal = try .init(gpa, stdout, .{
        .hide_cursor = false,
    });
    defer term.deinit();

    var input = try zui.keyboard.Input.enable();
    defer input.disable();

    var app = App{};
    defer app.deinit(gpa);

    while (app.running) {
        try term.draw(&app, render);

        const ev = try input.readEvent();
        app.handleEvent(gpa, ev);
    }
}
