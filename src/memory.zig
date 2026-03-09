// src/memory.zig - CLAUDE.md 记忆系统
const std = @import("std");
const fs = std.fs;
const Allocator = std.mem.Allocator;

pub const Memory = struct {
    allocator: Allocator,
    group_folder: []const u8,
    global_folder: []const u8,

    pub fn init(allocator: Allocator, group_folder: []const u8, global_folder: []const u8) Memory {
        return Memory{
            .allocator = allocator,
            .group_folder = group_folder,
            .global_folder = global_folder,
        };
    }

    // 读取全局记忆（所有群组共享）
    pub fn readGlobal(self: Memory) ![]const u8 {
        const global_path = try self.getGlobalPath();
        defer self.allocator.free(global_path);
        return try readFile(self.allocator, global_path);
    }

    // 写入全局记忆（仅主频道）
    pub fn writeGlobal(self: Memory, content: []const u8) !void {
        const global_path = try self.getGlobalPath();
        defer self.allocator.free(global_path);
        try writeFile(self.allocator, global_path, content);
    }

    // 读取群组记忆
    pub fn readGroup(self: Memory) ![]const u8 {
        const group_path = try self.getGroupPath();
        defer self.allocator.free(group_path);
        return try readFile(self.allocator, group_path);
    }

    // 写入群组记忆
    pub fn writeGroup(self: Memory, content: []const u8) !void {
        const group_path = try self.getGroupPath();
        defer self.allocator.free(group_path);
        try writeFile(self.allocator, group_path, content);
    }

    // 追加到群组记忆
    pub fn appendGroup(self: Memory, content: []const u8) !void {
        const group_path = try self.getGroupPath();
        defer self.allocator.free(group_path);
        try appendFile(self.allocator, group_path, content);
    }

    // 获取全局记忆路径
    fn getGlobalPath(self: Memory) ![]const u8 {
        return std.fmt.allocPrint(self.allocator, "{s}/CLAUDE.md", .{self.global_folder});
    }

    // 获取群组记忆路径
    fn getGroupPath(self: Memory) ![]const u8 {
        return std.fmt.allocPrint(self.allocator, "{s}/CLAUDE.md", .{self.group_folder});
    }

    // 读取文件
    fn readFile(allocator: Allocator, path: []const u8) ![]const u8 {
        const file = try fs.cwd().openFile(path, .{});
        defer file.close();
        const stat = try file.stat();
        const content = try allocator.alloc(u8, stat.size);
        const bytes_read = try file.readAll(content);
        if (bytes_read != stat.size) {
            return error.IncompleteRead;
        }
        return content;
    }

    // 写入文件
    fn writeFile(allocator: Allocator, path: []const u8, content: []const u8) !void {
        _ = allocator;
        const file = try fs.cwd().createFile(path, .{});
        defer file.close();
        try file.writeAll(content);
    }

    // 追加文件
    fn appendFile(allocator: Allocator, path: []const u8, content: []const u8) !void {
        _ = allocator;
        const file = try fs.cwd().openFile(path, .{ .mode = .append });
        defer file.close();
        try file.writeAll(content);
    }

    // 列出群组文件夹中的所有 markdown 文件
    pub fn listGroupFiles(self: Memory) ![][]const u8 {
        const dir = try fs.cwd().openIterableDir(self.group_folder, .{});
        defer dir.close();

        var files = std.ArrayList([]const u8).init(self.allocator);
        var iter = dir.iterate();
        while (try iter.next()) |entry| {
            if (entry.kind == .file and std.mem.endsWith(u8, entry.name, ".md")) {
                const path = try std.fmt.allocPrint(self.allocator, "{s}/{s}", .{ self.group_folder, entry.name });
                try files.append(path);
            }
        }
        return files.toOwnedSlice();
    }
};