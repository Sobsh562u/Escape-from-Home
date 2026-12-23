// Supabase Edge Function: game-api
// 作用：给《逃家》页面用的统一接口入口。
// 关卡 1：只认白名单来源（域名不是自己的仓库/腾讯云部署域名，一律 403）
// 关卡 2：每 IP 每天限次，计数器落库，防别人克隆页面白嫖你的数据库
// 零依赖，只用 fetch + SUPABASE_REST。
//
// 部署：supabase functions deploy game-api --no-verify-jwt
// 环境变量（不要写进前端）：
//   ALLOWED_ORIGINS  —— 额外允许的来源，逗号分隔，例如：
//                       https://你的用户名.github.io,https://你的腾讯云域名
//   DAILY_LIMIT      —— 每 IP 每天次数，默认 80

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const DAILY_LIMIT = Number(Deno.env.get("DAILY_LIMIT") ?? "80");

// 固定白名单：你自己的主站
const BASE_ALLOWED = ["https://taojia.icu", "https://www.taojia.icu"];

// 额外白名单从环境变量读，避免把仓库地址、腾讯云地址硬编码进代码
const ENV_ALLOWED = (Deno.env.get("ALLOWED_ORIGINS") ?? "")
  .split(",")
  .map((s) => s.trim().replace(/\/$/, ""))
  .filter(Boolean);

const ALLOWED = [...BASE_ALLOWED, ...ENV_ALLOWED];

// 腾讯云托管域名后缀兜底（CloudBase / EdgeOne），只放行这几类后缀
const TENCENT_SUFFIX = [".tcloudbaseapp.com", ".tcloudbase.com", ".edgeone.app", ".webapps.tcloudbase.com"];

const json = (data: unknown, status = 200, extra: Record<string, string> = {}) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", ...extra },
  });

const isAllowed = (origin: string) => {
  if (!origin) return false;
  const o = origin.replace(/\/$/, "");
  if (ALLOWED.includes(o)) return true;
  try {
    const host = new URL(o).hostname;
    return TENCENT_SUFFIX.some((s) => host.endsWith(s));
  } catch {
    return false;
  }
};

const rest = (path: string, init: RequestInit = {}) =>
  fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: {
      apikey: SERVICE_KEY,
      Authorization: `Bearer ${SERVICE_KEY}`,
      "content-type": "application/json",
      ...(init.headers as Record<string, string> | undefined),
    },
  });

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") ?? "";
  const allowOrigin = isAllowed(origin) ? origin.replace(/\/$/, "") : BASE_ALLOWED[0];
  const cors = {
    "Access-Control-Allow-Origin": allowOrigin,
    "Access-Control-Allow-Headers": "content-type, authorization",
    "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
    Vary: "Origin",
  };

  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });

  // 关卡 1：来源必须是自己的站
  if (!isAllowed(origin)) {
    return json({ ok: false, error: "origin_not_allowed", origin }, 403, cors);
  }

  if (!SUPABASE_URL || !SERVICE_KEY) {
    return json({ ok: false, error: "server_not_configured" }, 500, cors);
  }

  // 关卡 2：每 IP 每天限次
  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim() || "0.0.0.0";
  const rl = await rest("rpc/bump_rate", {
    method: "POST",
    body: JSON.stringify({ p_ip: ip, p_limit: DAILY_LIMIT, p_scope: "game-api" }),
  }).catch(() => null);
  if (rl && rl.ok) {
    const over = await rl.json().catch(() => false);
    if (over === true) return json({ ok: false, error: "daily_limit", limit: DAILY_LIMIT }, 429, cors);
  }

  const url = new URL(req.url);
  const action = url.searchParams.get("action") ?? "ping";

  if (req.method === "GET" && action === "ping") {
    return json({ ok: true, pong: true, origin, allow_origin: allowOrigin }, 200, cors);
  }

  const body = await req.json().catch(() => ({}));

  // 业务分支：按 action 分发，存/读都走 service_role，匿名 key 只用来读公开数据
  switch (action) {
    case "save": {
      const { user_id, slot, data } = body as { user_id?: string; slot?: number; data?: unknown };
      if (!user_id || data === undefined) return json({ ok: false, error: "bad_request" }, 400, cors);
      const r = await rest("saves", {
        method: "POST",
        headers: { Prefer: "resolution=merge-duplicates,return=minimal" },
        body: JSON.stringify([{ user_id, slot: slot ?? 1, data, updated_at: new Date().toISOString() }]),
      });
      if (!r.ok) return json({ ok: false, error: "db_write_failed", detail: await r.text() }, 500, cors);
      return json({ ok: true }, 200, cors);
    }
    default:
      return json({ ok: true, action, echo: body }, 200, cors);
  }
});
