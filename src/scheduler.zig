// src/scheduler.zig - 定时任务调度器
const std = @import("std");
const types = @import("types.zig");
const db = @import("db.zig");
const Allocator = std.mem.Allocator;

pub const Scheduler = struct {
    allocator: Allocator,
    db_conn: *db.Database,
    running: bool = true,
    tick_interval_ms: u64 = 60000, // 1分钟
    ticker: std.time.Timer,

    pub fn init(allocator: Allocator, db_conn: *db.Database, interval_ms: u64) !Scheduler {
        var ticker = try std.time.Timer.start();
        return Scheduler{
            .allocator = allocator,
            .db_conn = db_conn,
            .tick_interval_ms = interval_ms,
            .ticker = ticker,
        };
    }

    pub fn deinit(self: *Scheduler) void {
        self.running = false;
    }

    // 主调度循环
    pub fn run(self: *Scheduler, queue: *MessageQueue) !void {
        while (self.running) {
            try self.checkAndRunTasks(queue);
            try self.sleep();
        }
    }

    // 检查并运行到期的任务
    fn checkAndRunTasks(self: *Scheduler, queue: *MessageQueue) !void {
        const now = std.time.timestamp();
        const now_str = try std.fmt.allocPrint(self.allocator, "{d}", .{now});

        // 查询所有 active 状态且 next_run <= now 的任务
        const sql = "SELECT id, group_folder, prompt, schedule_type, schedule_value FROM scheduled_tasks WHERE status = 'active' AND next_run <= ?";
        const rows = try self.db_conn.queryAll(self.allocator, sql, .{now_str});
        defer {
            for (rows) |row| {
                row.deinit();
            }
            self.allocator.free(rows);
        }

        for (rows) |row| {
            const task_id = row.getInt(0);
            const group_folder = row.get(1);
            const prompt = row.get(2);
            const schedule_type_str = row.get(3);
            const schedule_value = row.get(4);

            // 创建任务执行记录
            try self.recordTaskStart(task_id);

            // 将任务加入队列执行
            try queue.enqueueTask(.{
                .id = @intCast(u64, task_id),
                .group_folder = try self.allocator.dupe(u8, group_folder),
                .prompt = try self.allocator.dupe(u8, prompt),
            });

            // 计算下一次运行时间
            try self.updateNextRun(@intCast(u64, task_id), schedule_type_str, schedule_value);
        }
    }

    // 记录任务开始
    fn recordTaskStart(self: *Scheduler, task_id: i64) !void {
        const now = std.time.timestamp();
        const now_str = try std.fmt.allocPrint(self.allocator, "{d}", .{now});
        const sql = "INSERT INTO task_run_logs (task_id, started_at) VALUES (?, ?)";
        try self.db_conn.execute(sql, .{ task_id, now_str });
    }

    // 更新任务的下次运行时间
    fn updateNextRun(self: *Scheduler, task_id: u64, schedule_type: []const u8, schedule_value: []const u8) !void {
        const next_run = computeNextRun(schedule_type, schedule_value) catch {
            // 如果无法计算，设置为 1 小时后（避免频繁失败）
            const one_hour = std.time.timestamp() + 3600;
            return self.setTaskNextRun(task_id, one_hour);
        };
        try self.setTaskNextRun(task_id, next_run);
    }

    fn setTaskNextRun(self: *Scheduler, task_id: u64, next_run: i64) !void {
        const sql = "UPDATE scheduled_tasks SET next_run = ? WHERE id = ?";
        const next_run_str = try std.fmt.allocPrint(self.allocator, "{d}", .{next_run});
        try self.db_conn.execute(sql, .{ next_run_str, task_id });
    }

    // 休眠直到下一个 tick
    fn sleep(self: *Scheduler) !void {
        const elapsed = self.ticker.read();
        const remaining = self.tick_interval_ms * 1_000_000 - elapsed;
        if (remaining > 0) {
            std.time.sleep(remaining);
        }
        self.ticker.reset();
    }
};

// 计算下一次运行时间（基于 schedule_type 和 schedule_value）
fn computeNextRun(schedule_type: []const u8, schedule_value: []const u8) !i64 {
    const now = std.time.timestamp();

    if (std.mem.eql(u8, schedule_type, "once")) {
        // 一次性任务，不再运行
        return now + 365 * 24 * 3600; // 1年后
    } else if (std.mem.eql(u8, schedule_type, "interval")) {
        // 间隔任务：schedule_value 是毫秒数
        const interval_ms = try std.fmt.parseInt(u64, schedule_value, 10);
        return now + @intCast(i64, interval_ms / 1000);
    } else if (std.mem.eql(u8, schedule_type, "cron")) {
        // cron 任务：需要解析 cron 表达式
        // 这里简化：返回 1 分钟后（实际需要 cron 解析库）
        return now + 60;
    }

    return error.UnsupportedScheduleType;
}