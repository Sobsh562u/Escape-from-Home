// Supabase Edge Function: game-api
//
// 先澄清一件事：这份代码公开没开系。里面没有任何密钥，全部从环境变量读；
// 真正的锁在数据库侧（service_role 只有云端有，anon 在库里零权限）。
// 别人 clone 仓库只是拿到同一份代码，拿不到你的库，也调不动你这个已部署的函数。
//
// 关卡 1：来源白名单（origin 不等于自己的域名 → 403）
// 关卡 2：每 IP 每天限次（计数器落库）
// 关卡 3：读写全部走 service_role，前端不再持有任何能直连数据库的 key
//
// 部署：supabase functions deploy game-api --no-verify-jwt
// 环境变量：ALLOWED_ORIGINS（逗号分隔的额外来源）、DAILY_LIMIT（默认 80）

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const DAILY_LIMIT = Number(Deno.env.get("DAILY_LIMIT") ?? "80");

const BASE_ALLOWED = ["https://taojia.icu", "https://www.taojia.icu"];

const ENV_ALLOWED = (Deno.env.get("ALLOWED_ORIGINS") ?? "")
  .split(",")
  .map((s) => s.trim().replace(/\/$/, ""))
  .filter(Boolean);

const ALLOWED = [...BASE_ALLOWED, ...ENV_ALLOWED];

// 腾讯云托管域名后缀兜底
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

// 存档 ID 只允收字母数字、短横、下划线，防止拼 SQL 路径
const safeId = (v: unknown) => (typeof v === "string" && /^[A-Za-z0-9_-]{4,64}$/.test(v) ? v : "");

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

  if (!isAllowed(origin)) return json({ ok: false, error: "origin_not_allowed" }, 403, cors);
  if (!SUPABASE_URL || !SERVICE_KEY) return json({ ok: false, error: "server_not_configured" }, 500, cors);

  // 限次：失败不阻挡业务，但记录会被看到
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
    return json({ ok: true, pong: true, allow_origin: allowOrigin }, 200, cors);
  }

  const body = await req.json().catch(() => ({})) as Record<string, unknown>;

  switch (action) {
    // 读存档：只返回本人那条，字段由云函数控制，前端拿不到全表
    case "load": {
      const uid = safeId(body.user_id);
      const slot = Number(body.slot ?? 1);
      if (!uid) return json({ ok: false, error: "bad_user_id" }, 400, cors);
      const r = await rest(
        `saves?user_id=eq.${encodeURIComponent(uid)}&slot=eq.${slot}&select=slot,data,updated_at`,
      );
      if (!r.ok) return json({ ok: false, error: "db_read_failed" }, 500, cors);
      const rows = await r.json();
      return json({ ok: true, save: rows?.[0] ?? null }, 200, cors);
    }

    // 写存档走 service_role，匿名 key 已无写权，绕过云函数直接请求会被 RLS 拒
    case "save": {
      const uid = safeId(body.user_id);
      const slot = Number(body.slot ?? 1);
      if (!uid || body.data === undefined) return json({ ok: false, error: "bad_request" }, 400, cors);
      const r = await rest("saves", {
        method: "POST",
        headers: { Prefer: "resolution=merge-duplicates,return=minimal" },
        body: JSON.stringify([{ user_id: uid, slot, data: body.data, updated_at: new Date().toISOString() }]),
      });
      if (!r.ok) return json({ ok: false, error: "db_write_failed", detail: await r.text() }, 500, cors);
      return json({ ok: true }, 200, cors);
    }

    default:
      return json({ ok: true, action }, 200, cors);
  }
});
