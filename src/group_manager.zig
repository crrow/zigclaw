// src/group_manager.zig - 群组管理
const std = @import("std");
const types = @import("types.zig");
const db = @import("db.zig");
const memory = @import("memory.zig");
const fs = std.fs;

pub const GroupManager = struct {
    allocator: std.mem.Allocator,
    db_conn: *db.Database,
    groups_dir: []const u8,
    global_memory_path: []const u8,

    pub fn init(allocator: std.mem.Allocator, db_conn: *db.Database, groups_dir: []const u8) !GroupManager {
        const global_memory_path = try std.fmt.allocPrint(allocator, "{s}/CLAUDE.md", .{groups_dir});
        return GroupManager{
            .allocator = allocator,
            .db_conn = db_conn,
            .groups_dir = groups_dir,
            .global_memory_path = global_memory_path,
        };
    }

    pub fn deinit(self: *GroupManager) void {
        self.allocator.free(self.groups_dir);
        self.allocator.free(self.global_memory_path);
    }

    // 注册新群组
    pub fn registerGroup(
        self: *GroupManager,
        jid: []const u8,
        name: []const u8,
        folder: []const u8,
        is_main: bool,
        container_config: ?types.ContainerConfig,
    ) !void {
        // 创建群组文件夹
        const group_path = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.groups_dir, folder });
        defer self.allocator.free(group_path);

        try fs.makeDirAbsolute(group_path);
        try fs.makeDirAbsolute(try std.fmt.allocPrint(self.allocator, "{s}/logs", .{group_path}));

        // 创建群组 CLAUDE.md（如果不存在）
        const claude_path = try std.fmt.allocPrint(self.allocator, "{s}/CLAUDE.md", .{group_path});
        defer self.allocator.free(claude_path);
        if (fs.cwd().access(claude_path, .{})) {
            // 文件已存在，不覆盖
        } else |_| {
            try fs.cwd().writeFile(claude_path, "");
        }

        // 存储到数据库
        const config_json = if (container_config) |cfg| try serializeContainerConfig(cfg) else "{}";
        const sql = "INSERT INTO registered_groups (jid, name, folder, is_main, requires_trigger, container_config) VALUES (?, ?, ?, ?, ?, ?)";
        try self.db_conn.execute(sql, .{
            jid,
            name,
            folder,
            @boolToInt(is_main),
            @boolToInt(true), // requires_trigger
            config_json,
        });
    }

    // 获取所有已注册群组
    pub fn getAllRegisteredGroups(self: *GroupManager) ![]types.RegisteredGroup {
        const sql = "SELECT jid, name, folder, is_main, container_config FROM registered_groups";
        const rows = try self.db_conn.queryAll(self.allocator, sql, .{});
        var groups = std.ArrayList(types.RegisteredGroup).init(self.allocator);

        for (rows) |row| {
            const jid = row.get(0);
            const name = row.get(1);
            const folder = row.get(2);
            const is_main = row.getBool(3);
            const config_json = row.get(4);

            var container_config = types.ContainerConfig{};
            if (config_json.len > 0) {
                container_config = try parseContainerConfig(config_json);
            }

            try groups.append(types.RegisteredGroup{
                .jid = jid,
                .name = name,
                .folder = folder,
                .is_main = is_main,
                .requires_trigger = true,
                .container_config = container_config,
            });
        }

        return groups.toOwnedSlice();
    }

    // 获取群组记忆
    pub fn getGroupMemory(self: *GroupManager, folder: []const u8) !memory.Memory {
        const group_path = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.groups_dir, folder });
        defer self.allocator.free(group_path);

        return memory.Memory.init(self.allocator, group_path, self.groups_dir);
    }

    // 序列化容器配置
    fn serializeContainerConfig(cfg: types.ContainerConfig) ![]const u8 {
        var sb = std.ArrayList(u8).init(std.heap.page_allocator);
        try sb.writer().print("{{\"timeout_ms\": {d}, \"idle_timeout_ms\": {d}, \"additional_mounts\": [", .{
            cfg.timeout_ms,
            cfg.idle_timeout_ms,
        });
        // 简化：只写基本字段， mounts 需要更复杂的 JSON 序列化
        try sb.appendSlice("]}");
        return sb.toOwnedSlice();
    }

    // 解析容器配置
    fn parseContainerConfig(json: []const u8) !types.ContainerConfig {
        // TODO: 实际需要 JSON 解析
        _ = json;
        return types.ContainerConfig{};
    }
};