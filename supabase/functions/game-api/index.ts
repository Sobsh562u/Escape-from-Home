// Supabase Edge Function: game-api
//
// 只干两件事：① 作者口令校验（口令只在环境变量 AUTHOR_PASS，源码里没有）
//             ② 来源白名单 + 每 IP 计次
// 存档/登录/提交成绩都有现成的专用函数（cloud-save / submit-score），不经这里。
//
// 部署：supabase functions deploy game-api --no-verify-jwt
// 环境变量：AUTHOR_PASS（必填）、ALLOWED_ORIGINS、DAILY_LIMIT（80）、AUTHOR_TRIES（10）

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

const sameSecret = (a: string, b: string) => {
  if (!a || !b || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
};

const bump = async (ip: string, scope: string, limit: number) => {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/bump_rate`, {
    method: "POST",
    headers: {
      apikey: SERVICE_KEY,
      Authorization: `Bearer ${SERVICE_KEY}`,
      "content-type": "application/json",
    },
    body: JSON.stringify({ p_ip: ip, p_limit: limit, p_scope: scope }),
  }).catch(() => null);
  if (!r || !r.ok) return false;
  return (await r.json().catch(() => false)) === true;
};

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

  if (req.method === "GET" && action === "ping") {
    return json({ ok: true, pong: true, allow_origin: allowOrigin }, 200, cors);
  }

  if (action !== "author") return json({ ok: false, error: "unknown_action" }, 400, cors);

  const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim() || "0.0.0.0";
  if (await bump(ip, "author", AUTHOR_TRIES)) {
    return json({ ok: false, error: "too_many_tries" }, 429, cors);
  }

  if (!AUTHOR_PASS) return json({ ok: false, error: "author_pass_not_set" }, 503, cors);

  const body = await req.json().catch(() => ({})) as Record<string, unknown>;
  const pwd = typeof body.pwd === "string" ? body.pwd : "";
  if (!sameSecret(pwd, AUTHOR_PASS)) return json({ ok: false, error: "bad_password" }, 401, cors);

  return json({ ok: true }, 200, cors);
});
