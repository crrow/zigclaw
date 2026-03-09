// src/message_queue.zig - 带并发限制的群组消息队列
const std = @import("std");
const types = @import("types.zig");

pub const MessageQueue = struct {
    allocator: std.mem.Allocator,
    max_concurrent: u32,
    active_containers: std.StringHashMap(ContainerInfo),
    message_queue: std.StringHashMap(std.ArrayList(types.Message)),
    waiting_groups: std.ArrayList([]const u8),

    pub const ContainerInfo = struct {
        process: std.ChildProcess,
        container_name: []const u8,
        group_folder: []const u8,
        stdin: std.fs.File,
        stdout: std.fs.File,
        stderr: std.fs.File,
    };

    pub fn init(allocator: std.mem.Allocator, max_concurrent: u32) MessageQueue {
        return MessageQueue{
            .allocator = allocator,
            .max_concurrent = max_concurrent,
            .active_containers = std.StringHashMap(ContainerInfo).init(allocator),
            .message_queue = std.StringHashMap(std.ArrayList(types.Message)).init(allocator),
            .waiting_groups = std.ArrayList([]const u8).init(allocator),
        };
    }

    pub fn deinit(self: *MessageQueue) void {
        var it = self.active_containers.iterator();
        while (it.next()) |entry| {
            const info = entry.value_ptr.*;
            info.process.kill() catch {};
            info.stdin.close();
            info.stdout.close();
            info.stderr.close();
            self.allocator.free(entry.key_ptr.*);
            self.allocator.free(info.container_name);
            self.allocator.free(info.group_folder);
        }
        self.active_containers.deinit();

        var queue_it = self.message_queue.iterator();
        while (queue_it.next()) |entry| {
            entry.value_ptr.deinit();
            self.allocator.free(entry.key_ptr.*);
        }
        self.message_queue.deinit();

        for (self.waiting_groups.items) |group| {
            self.allocator.free(group);
        }
        self.waiting_groups.deinit();
    }

    // 检查是否可以处理新消息（是否有可用容器槽位）
    pub fn canProcess(self: *MessageQueue) bool {
        return self.active_containers.count() < self.max_concurrent;
    }

    // 将消息加入队列
    pub fn enqueueMessages(self: *MessageQueue, chat_jid: []const u8, messages: []const types.Message) !void {
        const chat_jid_dup = try self.allocator.dupe(u8, chat_jid);
        errdefer self.allocator.free(chat_jid_dup);

        var gop = try self.message_queue.getOrPut(chat_jid_dup);
        if (!gop.found_existing) {
            gop.value_ptr.* = std.ArrayList(types.Message).init(self.allocator);
        }

        for (messages) |msg| {
            try gop.value_ptr.append(msg);
        }
    }

    // 处理队列中的消息（如果有槽位）
    pub fn processQueue(self: *MessageQueue) !void {
        if (!self.canProcess()) return;

        // 查找等待的群组
        if (self.waiting_groups.items.len == 0) return;

        const chat_jid = self.waiting_groups.pop();
        defer self.allocator.free(chat_jid);

        const messages_opt = self.message_queue.get(chat_jid);
        if (messages_opt == null) return; // 没有待处理消息

        const messages = messages_opt.?;
        if (messages.items.len == 0) {
            self.message_queue.remove(chat_jid);
            return;
        }

        // 这里应该启动容器并发送消息
        // 简化：先打印日志
        std.debug.print("Processing {d} messages for group {s}\n", .{ messages.items.len, chat_jid });

        // 发送后清空队列
        for (messages.items) |msg| {
            // TODO: 实际上消息需要传递给容器
            _ = msg;
        }
        self.message_queue.remove(chat_jid);
    }

    // 注册进程（容器）
    pub fn registerProcess(
        self: *MessageQueue,
        chat_jid: []const u8,
        proc: std.ChildProcess,
        container_name: []const u8,
        group_folder: []const u8,
    ) !void {
        const chat_jid_dup = try self.allocator.dupe(u8, chat_jid);
        errdefer self.allocator.free(chat_jid_dup);

        const container_name_dup = try self.allocator.dupe(u8, container_name);
        errdefer self.allocator.free(container_name_dup);

        const group_folder_dup = try self.allocator.dupe(u8, group_folder);
        errdefer self.allocator.free(group_folder_dup);

        try self.active_containers.put(chat_jid_dup, .{
            .process = proc,
            .container_name = container_name_dup,
            .group_folder = group_folder_dup,
            .stdin = undefined, // TODO: 设置
            .stdout = undefined,
            .stderr = undefined,
        });
    }

    // 通知容器空闲（处理完消息）
    pub fn notifyIdle(self: *MessageQueue, chat_jid: []const u8) void {
        // 可以关闭容器 stdin 以触发空闲超时
        if (self.active_containers.get(chat_jid)) |info| {
            // TODO: 关闭 stdin
            _ = info;
        }
    }

    // 关闭容器的 stdin
    pub fn closeStdin(self: *MessageQueue, chat_jid: []const u8) void {
        if (self.active_containers.get(chat_jid)) |info| {
            info.stdin.close();
        }
    }

    // 优雅关闭所有容器
    pub fn shutdown(self: *MessageQueue, timeout_ms: u64) void {
        var it = self.active_containers.iterator();
        while (it.next()) |entry| {
            const info = entry.value_ptr.*;
            // 先发送 SIGTERM
            info.process.term() catch {};
        }

        // 等待 timeout
        std.time.sleep(timeout_ms * 1_000_000);

        // 强制杀死仍在运行的容器
        it = self.active_containers.iterator();
        while (it.next()) |entry| {
            const info = entry.value_ptr.*;
            info.process.kill() catch {};
        }
    }
};