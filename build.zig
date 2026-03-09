// build.zig - ZigClaw 构建脚本
const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "zigclaw",
        .root_source_file = .{ .path = "src/main.zig" },
        .target = target,
        .optimize = optimize,
    });

    // 链接 SQLite3
    exe.linkSystemLibrary("sqlite3");

    // 链接 libcurl（用于 HTTP 请求，如果需要）
    // exe.linkSystemLibrary("curl");

    // 链接 pthread（线程支持）
    exe.linkSystemLibrary("pthread");

    exe.install();

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());

    const run_step = b.step("run", "Run the zigclaw server");
    run_step.dependOn(&run_cmd.step);

    // 测试步骤
    const test_step = b.step("test", "Run tests");
    const tests = exe.createTest(.{ .optimize = optimize });
    const run_tests = b.addRunArtifact(tests);
    test_step.dependOn(&run_tests.step);
}