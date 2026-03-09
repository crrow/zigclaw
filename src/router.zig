// src/router.zig - 消息路由和格式化
const std = @import("std");
const types = @import("types.zig");
const config = @import("config.zig");

pub const Router = struct {
    allocator: std.mem.Allocator,
    config: config.Config,

    pub fn init(allocator: std.mem.Allocator, cfg: config.Config) Router {
        return Router{
            .allocator = allocator,
            .config = cfg,
        };
    }

    // 格式化消息为代理可读的对话格式
    pub fn formatMessages(messages: []const types.Message, timezone: []const u8) ![]const u8 {
        var sb = std.ArrayList(u8).init(allocator);
        defer sb.deinit();

        for (messages) |msg| {
            // 格式: [HH:MM AM/PM] Sender: content
            const time_str = try formatTimestamp(msg.timestamp, timezone);
            try sb.writer().print("[{s}] {s}: {s}\n", .{
                time_str,
                msg.sender,
                msg.content,
            });
        }

        return sb.toOwnedSlice();
    }

    // 格式化输出消息（添加助手名前缀）
    pub fn formatOutbound(text: []const u8, assistant_name: []const u8) ![]const u8 {
        var sb = std.ArrayList(u8).init(allocator);
        defer sb.deinit();

        try sb.writer().print("{s}: {s}", .{ assistant_name, text });
        return sb.toOwnedSlice();
    }

    // 匹配触发词（简化：检查是否以@Assistant开头）
    pub fn matchesTrigger(content: []const u8, assistant_name: []const u8) bool {
        if (content.len < 1 + assistant_name.len) return false;
        if (content[0] != '@') return false;
        const name_part = content[1..1 + assistant_name.len];
        return std.ascii.eqlIgnoreCase(name_part, assistant_name);
    }

    // 格式化时间戳（简化：直接返回原始时间戳）
    fn formatTimestamp(timestamp: []const u8, timezone: []const u8) ![]const u8 {
        _ = timezone;
        // TODO: 实际实现需要解析 ISO 时间戳并转换为本地时间
        // 这里暂时返回原始时间戳的前 5 位 (HH:MM)
        if (timestamp.len >= 5) {
            return timestamp[0..5];
        }
        return timestamp;
    }
};