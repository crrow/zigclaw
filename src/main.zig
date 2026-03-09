// src/main.zig - ZigClaw 主入口
const std = @import("std");
const db = @import("db.zig");
const config = @import("config.zig");
const channel = @import("channel.zig");
const group_manager = @import("group_manager.zig");
const message_queue = @import("message_queue.zig");
const router = @import("router.zig");
const scheduler = @import("scheduler.zig");
const memory = @import("memory.zig");
const container = @import("container.zig");
const types = @import("types.zig");
const fs = std.fs;
const process = std.process;
const Thread = std.Thread;
const time = std.time;

const GlobalAllocator = struct {
    allocator: std.mem.Allocator,
};

var global_allocator: std.mem.Allocator = undefined;
var gpa = std.heap.GeneralPurposeAllocator(.{}){};

pub fn main() anyerror!void {
    global_allocator = gpa.allocator();

    // 初始化配置
    try config.init(global_allocator);
    const cfg = config.get();

    std.debug.print("Starting ZigClaw (trigger: @{s})\n", .{cfg.assistant_name});

    // 初始化数据库
    const db_path = "store/messages.db";
    try fs.makeDirAbsolute("store");
    var database = try db.Database.open(global_allocator, db_path);
    defer database.deinit();

    try initializeDatabase(&database);

    // 初始化群组管理器
    var groups_dir = try std.fmt.allocPrint(global_allocator, "groups", .{});
    var group_mgr = try group_manager.GroupManager.init(global_allocator, &database, groups_dir);
    defer group_mgr.deinit();

    // 确保全局记忆文件存在
    try ensureGlobalMemoryExists(groups_dir);

    // 初始化消息队列
    var queue = message_queue.MessageQueue.init(global_allocator, cfg.max_concurrent_containers);
    defer queue.deinit();

    // 注册渠道
    var channel_opts = channel.ChannelOpts{
        .allocator = global_allocator,
        .onMessage = onMessage,
        .onChatMetadata = onChatMetadata,
        .getRegisteredGroups = getRegisteredGroups,
    };

    try channel.initChannels(channel_opts);
    try channel.connectAll();
    if (channel.getRegisteredChannelNames().len == 0) {
        std.debug.print("Fatal: No channels connected\n", .{});
        process.exit(1);
    }

    // 加载已注册群组
    try loadRegisteredGroups(&group_mgr, &database, &queue);

    // 启动容器运行时
    var container_mgr = container.ContainerManager.init(global_allocator);
    // 清理孤立容器
    try container_mgr.cleanupOrphans();

    // 启动调度器
    var scheduler_obj = try scheduler.Scheduler.init(global_allocator, &database, cfg.scheduler_interval_ms);
    defer scheduler_obj.deinit();

    // 启动消息循环（在单独线程）
    var message_loop_thread = try Thread.spawn(.{}, messageLoop, .{
        &database,
        &group_mgr,
        &queue,
        &container_mgr,
        cfg,
    });
    defer message_loop_thread.join();

    // 启动调度器循环（在单独线程）
    var scheduler_thread = try Thread.spawn(.{}, schedulerLoop, .{
        &scheduler_obj,
        &queue,
    });
    defer scheduler_thread.join();

    // 等待中断信号
    waitForInterrupt();
}

// 初始化数据库表
fn initializeDatabase(database: *db.Database) !void {
    const sql = 
        \\CREATE TABLE IF NOT EXISTS messages (
        \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
        \\  chat_jid TEXT NOT NULL,
        \\  sender TEXT NOT NULL,
        \\  content TEXT NOT NULL,
        \\  timestamp TEXT NOT NULL,
        \\  direction INTEGER NOT NULL,
        \\  is_from_me INTEGER NOT NULL DEFAULT 0,
        \\  is_bot_message INTEGER NOT NULL DEFAULT 0
        \\);
        \\
        \\CREATE TABLE IF NOT EXISTS chats (
        \\  jid TEXT PRIMARY KEY,
        \\  name TEXT,
        \\  channel TEXT,
        \\  is_group INTEGER NOT NULL DEFAULT 0,
        \\  last_message_time TEXT
        \\);
        \\
        \\CREATE TABLE IF NOT EXISTS registered_groups (
        \\  jid TEXT PRIMARY KEY,
        \\  name TEXT NOT NULL,
        \\  folder TEXT NOT NULL,
        \\  is_main INTEGER NOT NULL DEFAULT 0,
        \\  requires_trigger INTEGER NOT NULL DEFAULT 1,
        \\  container_config TEXT NOT NULL DEFAULT '{}',
        \\  added_at TEXT NOT NULL
        \\);
        \\
        \\CREATE TABLE IF NOT EXISTS sessions (
        \\  group_folder TEXT PRIMARY KEY,
        \\  session_id TEXT NOT NULL,
        \\  last_activity TEXT NOT NULL
        \\);
        \\
        \\CREATE TABLE IF NOT EXISTS scheduled_tasks (
        \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
        \\  group_folder TEXT NOT NULL,
        \\  prompt TEXT NOT NULL,
        \\  schedule_type TEXT NOT NULL,
        \\  schedule_value TEXT NOT NULL,
        \\  status TEXT NOT NULL DEFAULT 'active',
        \\  next_run TEXT NOT NULL,
        \\  created_at TEXT NOT NULL,
        \\  last_run TEXT,
        \\  last_result TEXT
        \\);
        \\
        \\CREATE TABLE IF NOT EXISTS task_run_logs (
        \\  id INTEGER PRIMARY KEY AUTOINCREMENT,
        \\  task_id INTEGER NOT NULL,
        \\  started_at TEXT NOT NULL,
        \\  completed_at TEXT,
        \\  status TEXT,
        \\  result TEXT,
        \\  FOREIGN KEY (task_id) REFERENCES scheduled_tasks(id)
        \\);
        \\
        \\CREATE TABLE IF NOT EXISTS router_state (
        \\  key TEXT PRIMARY KEY,
        \\  value TEXT NOT NULL
        \\);
        \\
        \\CREATE INDEX IF NOT EXISTS idx_messages_chat_jid ON messages(chat_jid);
        \\CREATE INDEX IF NOT EXISTS idx_messages_timestamp ON messages(timestamp);
        \\CREATE INDEX IF NOT EXISTS idx_tasks_next_run ON scheduled_tasks(next_run);
    ;

    var statements = std.mem.split(u8, sql, ";");
    while (statements.next()) |stmt| {
        const trimmed = std.mem.trim(u8, stmt);
        if (trimmed.len > 0) {
            try database.exec(trimmed);
        }
    }
}

// 确保全局记忆文件存在
fn ensureGlobalMemoryExists(groups_dir: []const u8) !void {
    const global_claude = try std.fmt.allocPrint(global_allocator, "{s}/CLAUDE.md", .{groups_dir});
    defer global_allocator.free(global_claude);

    if (fs.cwd().access(global_claude, .{})) {
        // 存在
    } else |_| {
        try fs.cwd().writeFile(global_claude, "");
    }
}

// 加载已注册群组
fn loadRegisteredGroups(
    group_mgr: *group_manager.GroupManager,
    database: *db.Database,
    queue: *message_queue.MessageQueue,
) !void {
    const groups = try group_mgr.getAllRegisteredGroups();
    for (groups) |group| {
        std.debug.print("Loaded group: {s} ({s})\n", .{ group.name, group.folder });
        // 恢复队列状态（如果有待处理消息）
        try recoverPendingMessages(database, queue, group);
    }
}

// 恢复未处理的消息
fn recoverPendingMessages(database: *db.Database, queue: *message_queue.MessageQueue, group: types.RegisteredGroup) !void {
    // 查询该群组中未处理的消息
    const sql = "SELECT chat_jid, sender, content, timestamp FROM messages WHERE chat_jid = ? AND direction = ? AND timestamp > (SELECT COALESCE(MAX(timestamp), '') FROM messages WHERE chat_jid = ? AND is_bot_message = 1) ORDER BY timestamp ASC";
    // 简化：实际需要更复杂的恢复逻辑
    _ = database;
    _ = queue;
    _ = group;
}

// 消息回调
fn onMessage(chat_jid: []const u8, msg: types.Message) void {
    // 存储消息到数据库
    // 这里需要数据库连接，简化处理
    std.debug.print("New message from {s} in {s}: {s}\n", .{ msg.sender, chat_jid, msg.content });
}

// 聊天元数据回调
fn onChatMetadata(
    chat_jid: []const u8,
    timestamp: []const u8,
    name: ?[]const u8,
    channel: ?[]const u8,
    is_group: ?bool,
) void {
    std.debug.print("Chat metadata: {s} name={s} channel={s} is_group={any}\n", .{
        chat_jid,
        name orelse "unknown",
        channel orelse "unknown",
        is_group orelse false,
    });
}

// 获取已注册群组（供渠道回调）
fn getRegisteredGroups() std.StringHashMap(types.RegisteredGroup) {
    // 返回全局注册群组映射
    // 这里需要从数据库加载，简化处理
    return std.StringHashMap(types.RegisteredGroup).init(global_allocator);
}

// 消息循环（在单独线程运行）
fn messageLoop(
    database: *db.Database,
    group_mgr: *group_manager.GroupManager,
    queue: *message_queue.MessageQueue,
    container_mgr: *container.ContainerManager,
    cfg: config.Config,
) void {
    var poll_interval_ns = cfg.poll_interval_ms * 1_000_000;
    var last_timestamp: []const u8 = "";

    while (true) {
        // 检查是否有新消息
        const new_messages = getNewMessages(database, last_timestamp) catch {
            std.debug.print("Error fetching messages, continuing...\n", .{});
            time.sleep(poll_interval_ns);
            continue;
        };

        if (new_messages.len > 0) {
            std.debug.print("Found {d} new messages\n", .{new_messages.len});

            // 按群组分组
            var messages_by_group = std.StringHashMap([]const types.Message).init(global_allocator);
            defer messages_by_group.deinit();

            for (new_messages) |msg| {
                const chat_jid = msg.chat_jid;
                var gop = try messages_by_group.getOrPut(chat_jid);
                if (!gop.found_existing) {
                    gop.value_ptr.* = std.ArrayList(types.Message).init(global_allocator);
                }
                try gop.value_ptr.append(msg);
            }

            // 处理每个群组的消息
            var it = messages_by_group.iterator();
            while (it.next()) |entry| {
                const chat_jid = entry.key_ptr.*;
                const messages = entry.value_ptr.*;

                // 检查是否有容器可用
                if (queue.canProcess()) {
                    // 更新最后时间戳
                    if (messages.items.len > 0) {
                        last_timestamp = messages.items[messages.items.len - 1].timestamp;
                    }

                    // 处理消息（需要检查触发词等）
                    try processGroupMessages(group_mgr, queue, container_mgr, chat_jid, messages.items, cfg);
                } else {
                    // 队列已满，加入等待
                    try queue.waiting_groups.append(try global_allocator.dupe(u8, chat_jid));
                }
            }
        }

        time.sleep(poll_interval_ns);
    }
}

// 调度器循环（在单独线程运行）
fn schedulerLoop(scheduler_obj: *scheduler.Scheduler, queue: *message_queue.MessageQueue) void {
    scheduler_obj.run(queue) catch |err| {
        std.debug.print("Scheduler error: {}\n", .{err});
    };
}

// 处理群组消息
fn processGroupMessages(
    group_mgr: *group_manager.GroupManager,
    queue: *message_queue.MessageQueue,
    container_mgr: *container.ContainerManager,
    chat_jid: []const u8,
    messages: []const types.Message,
    cfg: config.Config,
) !void {
    // 获取群组信息
    const groups = try group_mgr.getAllRegisteredGroups();
    var group_opt: ?types.RegisteredGroup = null;
    for (groups) |group| {
        // 需要根据文件夹映射到 chat_jid，这里简化
        _ = group;
    }
    const group = group_opt orelse {
        std.debug.print("Group not registered for JID: {s}\n", .{chat_jid});
        return;
    };

    // 检查触发词
    if (!group.is_main and group.requires_trigger) {
        var has_trigger = false;
        for (messages) |msg| {
            if (msg.is_from_me) continue; // 自己的消息总是允许
            if (router.matchesTrigger(msg.content, cfg.assistant_name)) {
                has_trigger = true;
                break;
            }
        }
        if (!has_trigger) {
            std.debug.print("No trigger found in messages for group {s}\n", .{group.name});
            return;
        }
    }

    // 格式化消息
    const formatted = try router.formatMessages(messages, cfg.timezone);

    // 启动容器执行
    try container_mgr.startAgent(
        &group,
        formatted,
        null, // session_id
        group.folder,
        chat_jid,
        group.is_main,
        cfg.assistant_name,
    );

    // 将消息加入队列以便容器处理
    try queue.enqueueMessages(chat_jid, messages);
}

// 从数据库获取新消息
fn getNewMessages(database: *db.Database, since_timestamp: []const u8) ![]types.Message {
    const sql = 
        \\SELECT chat_jid, sender, content, timestamp, direction, is_from_me, is_bot_message
        \\FROM messages
        \\WHERE timestamp > ?
        \\ORDER BY timestamp ASC
        \\LIMIT 100
    ;
    const rows = try database.queryAll(global_allocator, sql, .{since_timestamp});
    defer {
        for (rows) |row| {
            row.deinit();
        }
        global_allocator.free(rows);
    }

    var messages = std.ArrayList(types.Message).init(global_allocator);
    for (rows) |row| {
        const chat_jid = row.get(0);
        const sender = row.get(1);
        const content = row.get(2);
        const timestamp = row.get(3);
        const direction_int = row.getInt(4);
        const is_from_me = row.getBool(5);
        const is_bot_message = row.getBool(6);

        const direction = if (direction_int == 0) types.MessageDirection.incoming else .outgoing;

        try messages.append(types.Message{
            .id = 0, // TODO: 从数据库获取
            .chat_jid = chat_jid,
            .sender = sender,
            .content = content,
            .timestamp = timestamp,
            .direction = direction,
            .is_from_me = is_from_me,
            .is_bot_message = is_bot_message,
        });
    }

    return messages.toOwnedSlice();
}

// 等待中断信号
fn waitForInterrupt() void {
    std.debug.print("ZigClaw running. Press Ctrl+C to stop.\n", .{});
    // 简单实现：阻塞主线程
    while (true) {
        time.sleep(1_000_000_000); // 1秒
    }
}