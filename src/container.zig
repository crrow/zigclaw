// src/container.zig - 容器生命周期管理
const std = @import("std");
const types = @import("types.zig");
const fs = std.fs;
const process = std.process;

pub const ContainerManager = struct {
    allocator: std.mem.Allocator,
    docker_socket: []const u8,
    container_runtime: ContainerRuntime,

    pub const ContainerRuntime = enum { docker, apple_container, none };

    pub fn init(allocator: std.mem.Allocator) ContainerManager {
        return ContainerManager{
            .allocator = allocator,
            .docker_socket = "/var/run/docker.sock",
            .container_runtime = detectRuntime(allocator),
        };
    }

    // 检测可用的容器运行时
    fn detectRuntime(allocator: std.mem.Allocator) ContainerRuntime {
        // 检查 Docker
        if (fs.cwd().access("/var/run/docker.sock", .{})) {
            return .docker;
        }
        // 检查 Apple Container (macOS)
        if (std.mem.eql(u8, std.process.getEnvVar(allocator, "OSTYPE") catch "", "darwin")) {
            return .apple_container;
        }
        return .none;
    }

    // 启动代理容器
    pub fn startAgent(
        self: *ContainerManager,
        group: *const types.RegisteredGroup,
        prompt: []const u8,
        session_id: ?[]const u8,
        group_folder: []const u8,
        chat_jid: []const u8,
        is_main: bool,
        assistant_name: []const u8,
    ) !void {
        switch (self.container_runtime) {
            .docker => try self.startDockerContainer(group, prompt, session_id, group_folder, chat_jid, is_main, assistant_name),
            .apple_container => try self.startAppleContainer(group, prompt, session_id, group_folder, chat_jid, is_main, assistant_name),
            .none => return error.NoContainerRuntime,
        }
    }

    // 使用 Docker 启动容器
    fn startDockerContainer(
        self: *ContainerManager,
        group: *const types.RegisteredGroup,
        prompt: []const u8,
        session_id: ?[]const u8,
        group_folder: []const u8,
        chat_jid: []const u8,
        is_main: bool,
        assistant_name: []const u8,
    ) !void {
        // 构建 docker run 命令
        const container_name = try std.fmt.allocPrint(self.allocator, "zigclaw-{s}", .{group.folder});
        defer self.allocator.free(container_name);

        // 挂载参数
        var mounts = std.ArrayList([]const u8).init(self.allocator);
        defer mounts.deinit();

        // 群组文件夹挂载
        try mounts.append(try std.fmt.allocPrint(self.allocator, "-v", .{}));
        try mounts.append(try std.fmt.allocPrint(self.allocator, "{s}:/workspace/group", .{group.folder}));

        // 全局记忆挂载（非主频道）
        if (!is_main) {
            try mounts.append("-v");
            try mounts.append(try std.fmt.allocPrint(self.allocator, "groups/CLAUDE.md:/workspace/global/CLAUDE.md", .{}));
        }

        // 会话数据挂载
        try mounts.append("-v");
        try mounts.append(try std.fmt.allocPrint(self.allocator, "data/sessions/{s}/.claude:/home/node/.claude", .{group.folder}));

        // 额外挂载
        for (group.container_config.additional_mounts) |mount| {
            try mounts.append("-v");
            try mounts.append(try std.fmt.allocPrint(self.allocator, "{s}:{s}:{s}", .{
                mount.host_path,
                mount.container_path,
                if (mount.read_only) "ro" else "rw",
            }));
        }

        // 环境变量
        var env_vars = std.ArrayList([]const u8).init(self.allocator);
        defer env_vars.deinit();

        try env_vars.append("ANTHROPIC_API_KEY"); // 实际应从 .env 读取
        try env_vars.append("CLAUDE_CODE_OAUTH_TOKEN");
        try env_vars.append("ASSISTANT_NAME");
        try env_vars.append("GROUP_FOLDER");
        try env_vars.append("IS_MAIN");
        try env_vars.append("CHAT_JID");

        // 构建命令
        var cmd = std.ArrayList([]const u8).init(self.allocator);
        defer cmd.deinit();

        try cmd.append("docker");
        try cmd.append("run");
        try cmd.append("--rm");
        try cmd.append("-i"); // 交互模式（stdin）
        try cmd.append("--network");
        try cmd.append("host");
        try cmd.append("--name");
        try cmd.append(container_name);

        // 添加挂载
        for (mounts.items) |mount| {
            try cmd.append(mount);
        }

        // 添加环境变量
        for (env_vars.items) |env| {
            try cmd.append("-e");
            try cmd.append(env);
        }

        try cmd.append("nanoclaw-agent:latest");

        // 执行命令
        std.debug.print("Starting container: {s}\n", .{container_name});
        const result = try process.Child.cmd(&cmd).spawn();
        // 这里需要处理进程 I/O，与容器进行流式通信
        _ = result;
    }

    // 使用 Apple Container 启动容器（macOS）
    fn startAppleContainer(
        self: *ContainerManager,
        group: *const types.RegisteredGroup,
        prompt: []const u8,
        session_id: ?[]const u8,
        group_folder: []const u8,
        chat_jid: []const u8,
        is_main: bool,
        assistant_name: []const u8,
    ) !void {
        // Apple Container 使用 nerdctl 或 docker 兼容层
        // 暂时回退到 Docker 命令格式（如果可用）
        return self.startDockerContainer(group, prompt, session_id, group_folder, chat_jid, is_main, assistant_name);
    }

    // 停止容器
    pub fn stopContainer(self: *ContainerManager, group_folder: []const u8) !void {
        const container_name = try std.fmt.allocPrint(self.allocator, "zigclaw-{s}", .{group_folder});
        defer self.allocator.free(container_name);

        var cmd = std.ArrayList([]const u8).init(self.allocator);
        defer cmd.deinit();

        try cmd.append("docker");
        try cmd.append("stop");
        try cmd.append(container_name);

        _ = try process.Child.cmd(&cmd).spawn();
    }

    // 检查容器是否在运行
    pub fn isContainerRunning(self: *ContainerManager, group_folder: []const u8) !bool {
        const container_name = try std.fmt.allocPrint(self.allocator, "zigclaw-{s}", .{group_folder});
        defer self.allocator.free(container_name);

        var cmd = std.ArrayList([]const u8).init(self.allocator);
        defer cmd.deinit();

        try cmd.append("docker");
        try cmd.append("ps");
        try cmd.append("--format");
        try cmd.append("{{.Names}}");

        const result = try process.Child.cmd(&cmd).spawn();
        // 解析输出检查容器名是否存在
        _ = result;
        return false; // TODO
    }

    // 清理孤立容器（之前运行未正确停止的）
    pub fn cleanupOrphans(self: *ContainerManager) !void {
        // 列出所有 zigclaw-* 容器并停止它们
        var cmd = std.ArrayList([]const u8).init(self.allocator);
        defer cmd.deinit();

        try cmd.append("docker");
        try cmd.append("ps");
        try cmd.append("-a");
        try cmd.append("--filter");
        try cmd.append("name=zigclaw-");
        try cmd.append("--format");
        try cmd.append("{{.Names}}");

        const result = try process.Child.cmd(&cmd).spawn();
        // 解析容器名并停止
        _ = result;
    }
};