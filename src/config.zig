// src/config.zig - 配置管理
const std = @import("std");
const types = @import("types.zig");

pub const Config = types.Config;

var global_config: Config = undefined;
var allocator: std.mem.Allocator = undefined;

pub fn init(alloc: std.mem.Allocator) !void {
    allocator = alloc;
    global_config = Config{
        .assistant_name = "Andy",
        .poll_interval_ms = 2000,
        .scheduler_interval_ms = 60000,
        .container_timeout_ms = 1800000,
        .idle_timeout_ms = 1800000,
        .max_concurrent_containers = 5,
        .credential_proxy_port = 8080,
        .proxy_bind_host = "127.0.0.1",
        .timezone = "UTC",
    };

    // 从环境变量加载配置
    if (std.process.getEnvVar(allocator, "ASSISTANT_NAME")) |value| {
        global_config.assistant_name = value;
    } else |_| {}

    if (std.process.getEnvVar(allocator, "POLL_INTERVAL")) |value| {
        global_config.poll_interval_ms = try std.fmt.parseInt(u64, value, 10);
    } else |_| {}

    if (std.process.getEnvVar(allocator, "SCHEDULER_POLL_INTERVAL")) |value| {
        global_config.scheduler_interval_ms = try std.fmt.parseInt(u64, value, 10);
    } else |_| {}

    if (std.process.getEnvVar(allocator, "CONTAINER_TIMEOUT")) |value| {
        global_config.container_timeout_ms = try std.fmt.parseInt(u64, value, 10);
    } else |_| {}

    if (std.process.getEnvVar(allocator, "IDLE_TIMEOUT")) |value| {
        global_config.idle_timeout_ms = try std.fmt.parseInt(u64, value, 10);
    } else |_| {}

    if (std.process.getEnvVar(allocator, "MAX_CONCURRENT_CONTAINERS")) |value| {
        global_config.max_concurrent_containers = try std.fmt.parseInt(u32, value, 10);
    } else |_| {}

    if (std.process.getEnvVar(allocator, "CREDENTIAL_PROXY_PORT")) |value| {
        global_config.credential_proxy_port = try std.fmt.parseInt(u16, value, 10);
    } else |_| {}

    if (std.process.getEnvVar(allocator, "PROXY_BIND_HOST")) |value| {
        global_config.proxy_bind_host = value;
    } else |_| {}

    if (std.process.getEnvVar(allocator, "TIMEZONE")) |value| {
        global_config.timezone = value;
    } else |_| {}
}

pub fn get() Config {
    return global_config;
}

pub fn getTriggerPattern(assistant_name: []const u8) std.mem.Allocator {
    // 构建正则表达式模式：^@Assistant\b
    // 简化版：先不编译正则，只是字符串匹配
    _ = assistant_name;
    return struct {
        pub fn match(text: []const u8) bool {
            // 检查是否以 @assistant_name 开头（不区分大小写）
            const prefix = std.fmt.comptimePrint("s", .{assistant_name});
            if (text.len < prefix.len + 1) return false;
            if (text[0] != '@') return false;
            const name_part = text[1..prefix.len + 1];
            return std.ascii.eqlIgnoreCase(name_part, assistant_name);
        }
    }{};
}