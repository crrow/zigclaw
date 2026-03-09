# SQLite 数据库模式，兼容 NanoClaw

# 消息表
CREATE TABLE IF NOT EXISTS messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  chat_jid TEXT NOT NULL,
  sender TEXT NOT NULL,
  content TEXT NOT NULL,
  timestamp TEXT NOT NULL,
  direction INTEGER NOT NULL,
  is_from_me INTEGER NOT NULL DEFAULT 0,
  is_bot_message INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_messages_chat_jid ON messages(chat_jid);
CREATE INDEX IF NOT EXISTS idx_messages_timestamp ON messages(timestamp);

# 聊天元数据表
CREATE TABLE IF NOT EXISTS chats (
  jid TEXT PRIMARY KEY,
  name TEXT,
  channel TEXT,
  is_group INTEGER NOT NULL DEFAULT 0,
  last_message_time TEXT
);

CREATE INDEX IF NOT EXISTS idx_chats_channel ON chats(channel);

# 注册群组表
CREATE TABLE IF NOT EXISTS registered_groups (
  jid TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  folder TEXT NOT NULL,
  is_main INTEGER NOT NULL DEFAULT 0,
  requires_trigger INTEGER NOT NULL DEFAULT 1,
  container_config TEXT NOT NULL DEFAULT '{}',
  added_at TEXT NOT NULL
);

# 会话表
CREATE TABLE IF NOT EXISTS sessions (
  group_folder TEXT PRIMARY KEY,
  session_id TEXT NOT NULL,
  last_activity TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_sessions_last_activity ON sessions(last_activity);

# 定时任务表
CREATE TABLE IF NOT EXISTS scheduled_tasks (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  group_folder TEXT NOT NULL,
  prompt TEXT NOT NULL,
  schedule_type TEXT NOT NULL,
  schedule_value TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'active',
  next_run TEXT NOT NULL,
  created_at TEXT NOT NULL,
  last_run TEXT,
  last_result TEXT
);

CREATE INDEX IF NOT EXISTS idx_tasks_next_run ON scheduled_tasks(next_run);
CREATE INDEX IF NOT EXISTS idx_tasks_group_folder ON scheduled_tasks(group_folder);

# 任务执行日志表
CREATE TABLE IF NOT EXISTS task_run_logs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  task_id INTEGER NOT NULL,
  started_at TEXT NOT NULL,
  completed_at TEXT,
  status TEXT,
  result TEXT,
  FOREIGN KEY (task_id) REFERENCES scheduled_tasks(id)
);

CREATE INDEX IF NOT EXISTS idx_task_run_logs_task_id ON task_run_logs(task_id);

# 路由器状态表（存储最后时间戳等）
CREATE TABLE IF NOT EXISTS router_state (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

# 插入默认路由器状态
INSERT OR REPLACE INTO router_state (key, value) VALUES ('last_timestamp', '');
INSERT OR REPLACE INTO router_state (key, value) VALUES ('last_agent_timestamp', '{}');