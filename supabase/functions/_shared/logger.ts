// 统一安全日志：
// 1) 先输出结构化 JSON 到 Supabase Function Logs；
// 2) 如果已建 public.function_logs 表，再尽力写库，方便长期查询。
// 日志永远不记录密码、captcha token、密钥等敏感字段。

export type LogLevel = "debug" | "info" | "warn" | "error";

export interface LogOptions {
  level?: LogLevel;
  ip?: string;
  userAgent?: string;
  detail?: unknown;
}

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const BLOCKED_KEYS = new Set([
  "password",
  "pwd",
  "passwd",
  "token",
  "captcha",
  "response",
  "secret",
  "hcaptcha_secret",
  "authorization",
  "apikey",
  "api_key",
  "cookie",
]);

function serializeError(value: unknown): unknown {
  if (!(value instanceof Error)) return value;
  return {
    name: value.name,
    message: value.message,
    stack: (value.stack ?? "").slice(0, 1200),
  };
}

function sanitize(value: unknown, depth = 0): unknown {
  if (depth > 5) return "[Truncated]";
  if (value instanceof Error) return serializeError(value);
  if (Array.isArray(value)) return value.map((item) => sanitize(item, depth + 1));
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [key, raw] of Object.entries(value as Record<string, unknown>)) {
      if (BLOCKED_KEYS.has(key.toLowerCase())) {
        out[key] = "[REDACTED]";
      } else {
        out[key] = sanitize(raw, depth + 1);
      }
    }
    return out;
  }
  if (typeof value === "string" && value.length > 1200) {
    return value.slice(0, 1200) + "...[Truncated]";
  }
  return value;
}

// null = 还没试过；true = 可写；false = 表不存在或无权限，本实例不再反复写库
let dbAvailable: boolean | null = null;

async function persistToDb(entry: Record<string, unknown>): Promise<void> {
  if (dbAvailable === false) return;
  if (!SUPABASE_URL || !SERVICE_KEY) return;

  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 1500);
    const res = await fetch(`${SUPABASE_URL}/rest/v1/function_logs`, {
      method: "POST",
      headers: {
        apikey: SERVICE_KEY,
        Authorization: `Bearer ${SERVICE_KEY}`,
        "Content-Type": "application/json",
        Prefer: "return=minimal",
      },
      body: JSON.stringify({
        function_name: entry.function,
        event: entry.event,
        level: entry.level,
        ip: entry.ip || null,
        user_agent: entry.user_agent || null,
        detail: entry.detail ?? {},
      }),
      signal: controller.signal,
    });
    clearTimeout(timer);

    if (res.status === 404 || res.status === 401 || res.status === 403) {
      // 404：表还没建；401/403：service role 配置异常。不要影响正常业务。
      dbAvailable = false;
    } else if (res.ok) {
      dbAvailable = true;
    }
  } catch {
    // 数据库写日志失败时只保留控制台日志，且不递归调用 logEvent。
    dbAvailable = null;
  }
}

export async function logEvent(
  functionName: string,
  event: string,
  options: LogOptions = {},
): Promise<void> {
  const level: LogLevel = options.level ?? "warn";
  const entry = {
    time: new Date().toISOString(),
    function: functionName,
    event,
    level,
    ip: options.ip ?? "",
    user_agent: (options.userAgent ?? "").slice(0, 300),
    detail: sanitize(options.detail ?? {}),
  };

  const line = JSON.stringify(entry);
  if (level === "error") console.error(line);
  else if (level === "info" || level === "debug") console.info(line);
  else console.warn(line);

  // 日志写入失败不能让注册/成绩接口本身失败。
  try {
    await persistToDb(entry);
  } catch {
    // 已在 persistToDb 内吞掉异常。
  }
}
