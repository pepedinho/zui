const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const zui_mod = b.addModule("zui", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_step = b.step("test", "Run library tests");
    const modules = [_]struct { name: []const u8, path: []const u8 }{
        .{ .name = "buffer", .path = "src/buffer.zig" },
        .{ .name = "layout", .path = "src/layout.zig" },
        .{ .name = "style", .path = "src/style.zig" },
        .{ .name = "text", .path = "src/text.zig" },
        .{ .name = "keyboard", .path = "src/keyboard/parsing.zig" },
    };

    for (modules) |m| {
        const t = b.addTest(.{
            .name = m.name,
            .root_module = b.createModule(.{
                .root_source_file = b.path(m.path),
                .target = target,
                .optimize = optimize,
                .link_libc = std.mem.eql(u8, m.name, "keyboard"),
            }),
        });
        const run_t = b.addRunArtifact(t);

        const named = b.step(b.fmt("test-{s}", .{m.name}), b.fmt("Run {s} tests", .{m.name}));
        named.dependOn(&run_t.step);
        test_step.dependOn(&run_t.step);
    }

    const demo_exe = b.addExecutable(.{
        .name = "demo",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/demo.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    demo_exe.root_module.addImport("zui", zui_mod);

    const install_demo = b.addInstallArtifact(demo_exe, .{});

    const run_demo_cmd = b.addRunArtifact(demo_exe);
    run_demo_cmd.step.dependOn(&install_demo.step);

    run_demo_cmd.addPassthruArgs();

    const run_demo_step = b.step("run-demo", "Run the demo example");
    run_demo_step.dependOn(&run_demo_cmd.step);
}
