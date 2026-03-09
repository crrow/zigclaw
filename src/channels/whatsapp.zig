// src/channels/whatsapp.zig - WhatsApp 渠道实现
const std = @import("std");
const types = @import("types.zig");
const channel = @import("channel.zig");
const fs = std.fs;

pub const WhatsAppChannel = struct {
    base: types.Channel,
    allocator: std.mem.Allocator,
    opts: channel.ChannelOpts,
    auth_path: []const u8,
    client: ?*std.ChildProcess = null,
    connected: bool = false,

    pub fn init(allocator: std.mem.Allocator, opts: channel.ChannelOpts) !*types.Channel {
        const auth_path = try std.fmt.allocPrint(allocator, "store/auth/whatsapp-session.json", .{});
        errdefer allocator.free(auth_path);

        // 检查凭据是否存在
        if (fs.cwd().access(auth_path, .{})) {
            // 凭据存在，创建通道实例
            const self = try allocator.create(WhatsAppChannel);
            errdefer allocator.destroy(self);

            self.* = .{
                .base = types.Channel{
                    .name = "whatsapp",
                    .connect = connect,
                    .sendMessage = sendMessage,
                    .isConnected = isConnected,
                    .ownsJid = ownsJid,
                    .disconnect = disconnect,
                    .setTyping = setTyping,
                    .syncGroups = syncGroups,
                },
                .allocator = allocator,
                .opts = opts,
                .auth_path = auth_path,
                .client = null,
                .connected = false,
            };
            return &self.base;
        } else |_| {
            allocator.free(auth_path);
            return null; // 凭据缺失
        }
    }

    pub fn deinit(self: *types.Channel, allocator: std.mem.Allocator) void {
        const self_impl = @fieldParentPtr(WhatsAppChannel, "base", self);
        if (self_impl.client) |client| {
            client.kill() catch {};
        }
        allocator.free(self_impl.auth_path);
        allocator.destroy(self_impl);
    }

    // 连接到 WhatsApp
    fn connect(self: *types.Channel) anyerror!void {
        const self_impl = @fieldParentPtr(WhatsAppChannel, "base", self);
        std.debug.print("Connecting WhatsApp channel...\n", .{});

        // 这里应该启动 WhatsApp 客户端（例如使用 Baileys 的 Node.js 版本或 Zig 实现）
        // 简化：启动一个子进程运行 WhatsApp 客户端
        var cmd = std.ArrayList([]const u8).init(self_impl.allocator);
        try cmd.append("node");
        try cmd.append("tools/whatsapp-client.js");
        try cmd.append(self_impl.auth_path);

        self_impl.client = try std.ChildProcess.init(&cmd, self_impl.allocator);
        try self_impl.client.spawn();

        self_impl.connected = true;
        std.debug.print("WhatsApp channel connected\n", .{});
    }

    // 发送消息
    fn sendMessage(self: *types.Channel, jid: []const u8, text: []const u8) anyerror!void {
        const self_impl = @fieldParentPtr(WhatsAppChannel, "base", self);
        std.debug.print("WhatsApp: sending to {s}: {s}\n", .{ jid, text });

        // TODO: 实际发送到 WhatsApp 客户端
        // 可以通过 stdin 发送 JSON 命令给客户端进程
    }

    // 检查是否已连接
    fn isConnected(self: *types.Channel) bool {
        const self_impl = @fieldParentPtr(WhatsAppChannel, "base", self);
        return self_impl.connected;
    }

    // 检查是否拥有此 JID
    fn ownsJid(self: *types.Channel, jid: []const u8) bool {
        // WhatsApp JID 以数字开头，通常包含 @s.whatsapp.net 或 @g.us
        return std.mem.indexOf(u8, jid, "@") != null;
    }

    // 断开连接
    fn disconnect(self: *types.Channel) anyerror!void {
        const self_impl = @fieldParentPtr(WhatsAppChannel, "base", self);
        if (self_impl.client) |client| {
            client.kill() catch {};
            self_impl.client = null;
        }
        self_impl.connected = false;
        std.debug.print("WhatsApp channel disconnected\n", .{});
    }

    // 设置输入状态（可选）
    fn setTyping(self: *types.Channel, jid: []const u8, is_typing: bool) anyerror!void {
        _ = jid;
        _ = is_typing;
        // WhatsApp 支持 typing 状态，但需要客户端实现
    }

    // 同步群组（可选）
    fn syncGroups(self: *types.Channel, force: bool) anyerror!void {
        _ = force;
        // 从 WhatsApp 同步群组列表到数据库
        std.debug.print("WhatsApp: syncing groups...\n", .{});
    }
};