// src/types.zig - 核心类型定义
const std = @import("std");

// 消息方向
pub const MessageDirection = enum { incoming, outgoing };

// 消息类型
pub const Message = struct {
    id: u64,
    chat_jid: []const u8,
    sender: []const u8,
    content: []const u8,
    timestamp: []const u8,
    direction: MessageDirection,
    is_from_me: bool,
    is_bot_message: bool,

    pub fn deinit(self: *const Message, allocator: std.mem.Allocator) void {
        allocator.free(self.chat_jid);
        allocator.free(self.sender);
        allocator.free(self.content);
        allocator.free(self.timestamp);
    }
};

// 群组注册信息
pub const RegisteredGroup = struct {
    jid: []const u8,
    name: []const u8,
    folder: []const u8,
    is_main: bool,
    requires_trigger: bool = true,
    container_config: ContainerConfig = .{},

    pub fn deinit(self: *const RegisteredGroup, allocator: std.mem.Allocator) void {
        allocator.free(self.jid);
        allocator.free(self.name);
        allocator.free(self.folder);
    }
};

// 容器配置
pub const ContainerConfig = struct {
    additional_mounts: []const MountSpec = &[_]MountSpec{},
    timeout_ms: u64 = 1800000, // 30分钟
    idle_timeout_ms: u64 = 1800000,

    pub fn deinit(self: *const ContainerConfig, allocator: std.mem.Allocator) void {
        for (self.additional_mounts) |mount| {
            allocator.free(mount.host_path);
            allocator.free(mount.container_path);
        }
        allocator.free(self.additional_mounts);
    }
};

pub const MountSpec = struct {
    host_path: []const u8,
    container_path: []const u8,
    read_only: bool = false,
};

// 会话信息
pub const Session = struct {
    group_folder: []const u8,
    session_id: []const u8,
    last_activity: []const u8,

    pub fn deinit(self: *const Session, allocator: std.mem.Allocator) void {
        allocator.free(self.group_folder);
        allocator.free(self.session_id);
        allocator.free(self.last_activity);
    }
};

// 任务类型
pub const TaskScheduleType = enum { cron, interval, once };

pub const ScheduledTask = struct {
    id: u64,
    group_folder: []const u8,
    prompt: []const u8,
    schedule_type: TaskScheduleType,
    schedule_value: []const u8,
    status: TaskStatus,
    next_run: []const u8,
    last_run: []const u8 = "",
    last_result: []const u8 = "",

    pub fn deinit(self: *const ScheduledTask, allocator: std.mem.Allocator) void {
        allocator.free(self.group_folder);
        allocator.free(self.prompt);
        allocator.free(self.schedule_value);
        allocator.free(self.next_run);
        allocator.free(self.last_run);
        allocator.free(self.last_result);
    }
};

pub const TaskStatus = enum { active, paused, completed, error };

// 渠道接口
pub const Channel = struct {
    name: []const u8,
    connect: *const fn (*Channel) anyerror!void,
    sendMessage: *const fn (*Channel, jid: []const u8, text: []const u8) anyerror!void,
    isConnected: *const fn (*Channel) bool,
    ownsJid: *const fn (*Channel, jid: []const u8) bool,
    disconnect: *const fn (*Channel) anyerror!void,
    setTyping: ?*const fn (*Channel, jid: []const u8, is_typing: bool) anyerror!void = null,
    syncGroups: ?*const fn (*Channel, force: bool) anyerror!void = null,

    pub fn deinit(self: *const Channel, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
    }
};

// 容器输出
pub const ContainerOutput = struct {
    status: enum { success, error },
    result: ?[]const u8 = null,
    error_msg: []const u8 = "",
    new_session_id: ?[]const u8 = null,

    pub fn deinit(self: *const ContainerOutput, allocator: std.mem.Allocator) void {
        if (self.result) |r| allocator.free(r);
        allocator.free(self.error_msg);
        if (self.new_session_id) |sid| allocator.free(sid);
    }
};

// 配置结构
pub const Config = struct {
    assistant_name: []const u8 = "Andy",
    poll_interval_ms: u64 = 2000,
    scheduler_interval_ms: u64 = 60000,
    container_timeout_ms: u64 = 1800000,
    idle_timeout_ms: u64 = 1800000,
    max_concurrent_containers: u32 = 5,
    credential_proxy_port: u16 = 8080,
    proxy_bind_host: []const u8 = "127.0.0.1",
    timezone: []const u8 = "UTC",

    pub fn deinit(self: *const Config, allocator: std.mem.Allocator) void {
        allocator.free(self.assistant_name);
        allocator.free(self.proxy_bind_host);
        allocator.free(self.timezone);
    }
};