// Supabase Edge Function: game-api
//
// 这份代码公开没关系：里面没有任何密钥，全部从环境变量读。
// 作者口令也不再写在网页源码里，改由这里校验（环境变量 AUTHOR_PASS）。
//
// 关卡 1：来源白名单（origin 不等于自己的域名 → 403）
// 关卡 2：每 IP 每天限次（计数器落库）
// 关卡 3：读写全部走 service_role，前端不持任何能直连数据库的 key
// 关卡 4：作者口令校验在云端，源码里只有哈希也换成了没有
//
// 部署：supabase functions deploy game-api --no-verify-jwt
// 环境变量：ALLOWED_ORIGINS、DAILY_LIMIT（80）、AUTHOR_PASS（作者口令）、AUTHOR_TRIES（默认 10）

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const DAILY_LIMIT = Number(Deno.env.get("DAILY_LIMIT") ?? "80");
const AUTHOR_PASS = Deno.env.get("AUTHOR_PASS") ?? "";
const AUTHOR_TRIES = Number(Deno.env.get("AUTHOR_TRIES") ?? "10");

const BASE_ALLOWED = ["https://taojia.icu", "https://www.taojia.icu"];

const ENV_ALLOWED = (Deno.env.get("ALLOWED_ORIGINS") ?? "")
  .split(",")
  .map((s) => s.trim().replace(/\/$/, ""))
  .filter(Boolean);

const ALLOWED = [...BASE_ALLOWED, ...ENV_ALLOWED];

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

// 定长比较，不因为前缀对就提前返回
const sameSecret = (a: string, b: string) => {
  if (!a || !b || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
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

  const url = new URL(req.url);
  const action = url.searchParams.get("action") ?? "ping";

  // 限次：口令接口卡得更紧，防止拿字典刷
  const isAuthor = action === "author";
  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim() || "0.0.0.0";
  const rl = await rest("rpc/bump_rate", {
    method: "POST",
    body: JSON.stringify({
      p_ip: ip,
      p_limit: isAuthor ? AUTHOR_TRIES : DAILY_LIMIT,
      p_scope: isAuthor ? "author" : "game-api",
    }),
  }).catch(() => null);
  if (rl && rl.ok) {
    const over = await rl.json().catch(() => false);
    if (over === true) {
      return json({ ok: false, error: isAuthor ? "too_many_tries" : "daily_limit" }, 429, cors);
    }
  }

  if (req.method === "GET" && action === "ping") {
    return json({ ok: true, pong: true, allow_origin: allowOrigin }, 200, cors);
  }

  const body = await req.json().catch(() => ({})) as Record<string, unknown>;

  switch (action) {
    // 作者口令：只对比环境变量，源码里一个字都不留
    case "author": {
      if (!AUTHOR_PASS) return json({ ok: false, error: "author_pass_not_set" }, 503, cors);
      const pwd = typeof body.pwd === "string" ? body.pwd : "";
      if (!sameSecret(pwd, AUTHOR_PASS)) {
        return json({ ok: false, error: "bad_password" }, 401, cors);
      }
      return json({ ok: true }, 200, cors);
    }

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

    // 写存档走 service_role，匿名 key 已无写权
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
