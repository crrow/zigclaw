// src/channel.zig - 渠道接口和注册
const std = @import("std");
const types = @import("types.zig");

pub const ChannelOpts = struct {
    allocator: std.mem.Allocator,
    onMessage: *const fn (chat_jid: []const u8, msg: types.Message) void,
    onChatMetadata: *const fn (
        chat_jid: []const u8,
        timestamp: []const u8,
        name: ?[]const u8,
        channel: ?[]const u8,
        is_group: ?bool,
    ) void,
    getRegisteredGroups: *const fn () std.StringHashMap(types.RegisteredGroup),
};

var channel_registry = std.StringHashMap(ChannelFactory).init(std.heap.page_allocator);
var channels = std.ArrayList(*types.Channel).init(std.heap.page_allocator);

pub const ChannelFactory = *const fn (opts: ChannelOpts) ?*types.Channel;

// 注册渠道工厂
pub fn registerChannel(name: []const u8, factory: ChannelFactory) !void {
    try channel_registry.put(name, factory);
}

// 获取所有已注册渠道名称
pub fn getRegisteredChannelNames() []const []const u8 {
    return channel_registry.keys();
}

// 获取渠道工厂
pub fn getChannelFactory(name: []const u8) ?ChannelFactory {
    return channel_registry.get(name);
}

// 初始化所有渠道
pub fn initChannels(opts: ChannelOpts) !void {
    const names = getRegisteredChannelNames();
    for (names) |name| {
        const factory = getChannelFactory(name).?;
        const channel = factory(opts);
        if (channel) |ch| {
            try channels.append(ch);
        }
    }
}

// 连接所有渠道
pub fn connectAll() !void {
    for (channels.items) |channel| {
        try channel.connect().?;
    }
}

// 断开所有渠道
pub fn disconnectAll() void {
    for (channels.items) |channel| {
        channel.disconnect() catch {};
    }
}

// 查找拥有指定 JID 的渠道
pub fn findChannel(jid: []const u8) ?*types.Channel {
    for (channels.items) |channel| {
        if (channel.ownsJid(jid)) {
            return channel;
        }
    }
    return null;
}

// 发送消息到指定 JID
pub fn sendMessage(jid: []const u8, text: []const u8) !void {
    const channel = findChannel(jid) orelse {
        std.debug.print("No channel owns JID: {s}\n", .{jid});
        return error.ChannelNotFound;
    };
    try channel.sendMessage(jid, text);
}

// 设置输入状态（如果渠道支持）
pub fn setTyping(jid: []const u8, is_typing: bool) !void {
    const channel = findChannel(jid) orelse return;
    if (channel.setTyping) |setTypingFn| {
        try setTypingFn(channel, jid, is_typing);
    }
}

// 同步群组（如果渠道支持）
pub fn syncGroups(force: bool) !void {
    for (channels.items) |channel| {
        if (channel.syncGroups) |syncFn| {
            try syncFn(channel, force);
        }
    }
}

pub fn deinit() void {
    for (channels.items) |channel| {
        channel.deinit(std.heap.page_allocator);
    }
    channels.deinit();
    channel_registry.deinit();
}