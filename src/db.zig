// src/db.zig - SQLite 数据库封装
const std = @import("std");
const c = @cImport({
    @cInclude("sqlite3.h");
});

const Allocator = std.mem.Allocator;
const Database = @This();

pub const Error = error{
    OpenFailed,
    PrepareFailed,
    StepFailed,
    BindFailed,
    ColumnCountMismatch,
    InvalidColumnType,
    NotFound,
    ConstraintFailed,
    TransactionFailed,
    Corrupt,
    Unknown,
};

pub const Row = struct {
    cols: []const []const u8,
    allocator: Allocator,

    pub fn deinit(self: *Row) void {
        for (self.cols) |col| {
            self.allocator.free(col);
        }
        self.allocator.free(self.cols);
    }

    pub fn get(self: Row, idx: usize) []const u8 {
        return self.cols[idx];
    }

    pub fn getInt(self: Row, idx: usize) i64 {
        const s = self.get(idx);
        return std.fmt.parseInt(i64, s, 10) catch 0;
    }

    pub fn getBool(self: Row, idx: usize) bool {
        return std.mem.eql(u8, self.get(idx), "1");
    }
};

// 数据库连接
db: *c.sqlite3,
allocator: Allocator,

pub fn open(allocator: Allocator, path: []const u8) !Database {
    var db: *c.sqlite3 = undefined;
    const flags = c.SQLITE_OPEN_READWRITE | c.SQLITE_OPEN_CREATE;
    const rc = c.sqlite3_open_v2(path.ptr, &db, flags, null);
    if (rc != c.SQLITE_OK) {
        std.debug.print("SQLite open error: {s}\n", .{c.sqlite3_errmsg(db)});
        return Error.OpenFailed;
    }
    errdefer c.sqlite3_close(db);

    // 启用 WAL 模式以提高并发性能
    try exec(db, allocator, "PRAGMA journal_mode=WAL;");
    try exec(db, allocator, "PRAGMA synchronous=NORMAL;");
    try exec(db, allocator, "PRAGMA cache_size=10000;");

    return Database{
        .db = db,
        .allocator = allocator,
    };
}

pub fn deinit(self: *Database) void {
    c.sqlite3_close(self.db);
}

// 执行不返回结果的 SQL
pub fn exec(self: Database, comptime sql: []const u8) !void {
    const rc = c.sqlite3_exec(self.db, sql.ptr, null, null, null);
    if (rc != c.SQLITE_OK) {
        std.debug.print("SQLite exec error: {s}\n", .{c.sqlite3_errmsg(self.db)});
        return Error.Unknown;
    }
}

// 准备语句
pub fn prepare(self: Database, comptime sql: []const u8) !*c.sqlite3_stmt {
    var stmt: *c.sqlite3_stmt = undefined;
    const rc = c.sqlite3_prepare_v2(self.db, sql.ptr, @intCast(c_int, sql.len), &stmt, null);
    if (rc != c.SQLITE_OK) {
        std.debug.print("SQLite prepare error: {s}\n", .{c.sqlite3_errmsg(self.db)});
        return Error.PrepareFailed;
    }
    return stmt;
}

// 绑定参数
pub fn bind(stmt: *c.sqlite3_stmt, comptime idx: usize, value: anytype) !void {
    const rc = switch (@TypeOf(value)) {
        i64 => c.sqlite3_bind_int64(stmt, @intCast(c_int, idx), value),
        u64 => c.sqlite3_bind_int64(stmt, @intCast(c_int, idx), @intCast(i64, value)),
        i32 => c.sqlite3_bind_int(stmt, @intCast(c_int, idx), value),
        u32 => c.sqlite3_bind_int(stmt, @intCast(c_int, idx), @intCast(i32, value)),
        bool => c.sqlite3_bind_int(stmt, @intCast(c_int, idx), @boolToInt(value)),
        []const u8 => c.sqlite3_bind_text(stmt, @intCast(c_int, idx), value.ptr, @intCast(c_int, value.len), c.SQLITE_TRANSIENT),
        []const u8 => c.sqlite3_bind_text(stmt, @intCast(c_int, idx), value.ptr, @intCast(c_int, value.len), c.SQLITE_TRANSIENT),
        null => c.sqlite3_bind_null(stmt, @intCast(c_int, idx)),
        else => @compileError("Unsupported bind type"),
    };
    if (rc != c.SQLITE_OK) {
        std.debug.print("SQLite bind error: {s}\n", .{c.sqlite3_errmsg(c.sqlite3_db_handle(stmt))});
        return Error.BindFailed;
    }
}

// 执行查询并返回单行
pub fn queryRow(self: Database, allocator: Allocator, comptime sql: []const u8, params: anytype) !Row {
    var stmt = try self.prepare(sql);
    defer _ = c.sqlite3_finalize(stmt);

    var param_idx: c_int = 1;
    inline for (params) |param| {
        try bind(stmt, param_idx, param);
        param_idx += 1;
    }

    const rc = c.sqlite3_step(stmt);
    if (rc != c.SQLITE_ROW) {
        if (rc == c.SQLITE_DONE) {
            return Error.NotFound;
        }
        std.debug.print("SQLite step error: {s}\n", .{c.sqlite3_errmsg(self.db)});
        return Error.StepFailed;
    }

    const col_count = c.sqlite3_column_count(stmt);
    var cols = try allocator.alloc([]const u8, col_count);

    for (0..col_count) |i| {
        const col_type = c.sqlite3_column_type(stmt, @intCast(c_int, i));
        cols[i] = switch (col_type) {
            c.SQLITE_INTEGER, c.SQLITE_FLOAT => blk: {
                const text = c.sqlite3_column_text(stmt, @intCast(c_int, i));
                const len = c.sqlite3_column_bytes(stmt, @intCast(c_int, i));
                const slice = @as([*]const u8, @ptrCast(text))[0..len];
                const dup = try allocator.dupe(u8, slice);
                break :blk dup;
            },
            c.SQLITE_TEXT => blk: {
                const text = c.sqlite3_column_text(stmt, @intCast(c_int, i));
                const len = c.sqlite3_column_bytes(stmt, @intCast(c_int, i));
                const slice = @as([*]const u8, @ptrCast(text))[0..len];
                const dup = try allocator.dupe(u8, slice);
                break :blk dup;
            },
            c.SQLITE_BLOB => blk: {
                const blob = c.sqlite3_column_blob(stmt, @intCast(c_int, i));
                const len = c.sqlite3_column_bytes(stmt, @intCast(c_int, i));
                const slice = @as([*]const u8, @ptrCast(blob))[0..len];
                const dup = try allocator.dupe(u8, slice);
                break :blk dup;
            },
            c.SQLITE_NULL => "",
            else => "",
        };
    }

    return Row{
        .cols = cols,
        .allocator = allocator,
    };
}

// 执行查询并返回所有行
pub fn queryAll(self: Database, allocator: Allocator, comptime sql: []const u8, params: anytype) ![]Row {
    var stmt = try self.prepare(sql);
    defer _ = c.sqlite3_finalize(stmt);

    var param_idx: c_int = 1;
    inline for (params) |param| {
        try bind(stmt, param_idx, param);
        param_idx += 1;
    }

    var rows = std.ArrayList(Row).init(allocator);
    defer rows.deinit();

    while (true) {
        const rc = c.sqlite3_step(stmt);
        if (rc == c.SQLITE_DONE) break;
        if (rc != c.SQLITE_ROW) {
            std.debug.print("SQLite step error: {s}\n", .{c.sqlite3_errmsg(self.db)});
            return Error.StepFailed;
        }

        const col_count = c.sqlite3_column_count(stmt);
        var cols = try allocator.alloc([]const u8, col_count);

        for (0..col_count) |i| {
            const col_type = c.sqlite3_column_type(stmt, @intCast(c_int, i));
            cols[i] = switch (col_type) {
                c.SQLITE_INTEGER, c.SQLITE_FLOAT, c.SQLITE_TEXT => blk: {
                    const text = c.sqlite3_column_text(stmt, @intCast(c_int, i));
                    const len = c.sqlite3_column_bytes(stmt, @intCast(c_int, i));
                    const slice = @as([*]const u8, @ptrCast(text))[0..len];
                    const dup = try allocator.dupe(u8, slice);
                    break :blk dup;
                },
                c.SQLITE_BLOB => blk: {
                    const blob = c.sqlite3_column_blob(stmt, @intCast(c_int, i));
                    const len = c.sqlite3_column_bytes(stmt, @intCast(c_int, i));
                    const slice = @as([*]const u8, @ptrCast(blob))[0..len];
                    const dup = try allocator.dupe(u8, slice);
                    break :blk dup;
                },
                c.SQLITE_NULL => "",
            };
        }

        try rows.append(Row{
            .cols = cols,
            .allocator = allocator,
        });
    }

    return try rows.toOwnedSlice();
}

// 执行插入/更新/删除
pub fn execute(self: Database, comptime sql: []const u8, params: anytype) !void {
    var stmt = try self.prepare(sql);
    defer _ = c.sqlite3_finalize(stmt);

    var param_idx: c_int = 1;
    inline for (params) |param| {
        try bind(stmt, param_idx, param);
        param_idx += 1;
    }

    const rc = c.sqlite3_step(stmt);
    if (rc != c.SQLITE_DONE) {
        std.debug.print("SQLite execute error: {s}\n", .{c.sqlite3_errmsg(self.db)});
        return Error.StepFailed;
    }
}

// 开始事务
pub fn beginTransaction(self: Database) !void {
    try exec(self, "BEGIN TRANSACTION;");
}

pub fn commit(self: Database) !void {
    try exec(self, "COMMIT;");
}

pub fn rollback(self: Database) !void {
    try exec(self, "ROLLBACK;");
}

// 辅助函数：直接执行 SQL 并返回结果
pub fn exec(self: Database, comptime sql: []const u8) !void {
    const rc = c.sqlite3_exec(self.db, sql.ptr, null, null, null);
    if (rc != c.SQLITE_OK) {
        std.debug.print("SQLite exec error: {s}\n", .{c.sqlite3_errmsg(self.db)});
        return Error.Unknown;
    }
}