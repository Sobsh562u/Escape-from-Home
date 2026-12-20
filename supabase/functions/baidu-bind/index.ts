// Supabase Edge Function: baidu-bind
// 给“个人应用没有回调地址可填”的情况用：redirect_uri=oob 授权码模式。
// 流程：
//   1) POST ?action=url  → 返回百度授权链接（redirect_uri=oob）
//   2) 玩家在百度页面点同意，页面上直接显示一串 code，复制
//   3) POST ?action=bind，把 code 放在 x-code 头里 → 后端换 token 并落库
//   4) 之后读写全部走 baidu-save（它读同一张 baidu_tokens 表）
// 零依赖、不用改 baidu-save、不用填任何回调地址。

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const APPID = Deno.env.get("BAIDU_APPID") ?? "";
const APPKEY = Deno.env.get("BAIDU_APPKEY") ?? "";
const SECRET = Deno.env.get("BAIDU_SECRET") ?? "";
const DIR = Deno.env.get("BAIDU_DIR") ?? "/apps/逃家云存档";
const OAUTH = "https://openapi.baidu.com/oauth/2.0";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-player, x-pwd, x-code",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

const svc = (extra: Record<string, string> = {}) => ({
  apikey: SERVICE_KEY,
  Authorization: `Bearer ${SERVICE_KEY}`,
  ...extra,
});

async function verifyPlayer(name: string, pwd: string) {
  if (!name || !pwd) return { ok: false, msg: "缺少用户名或口令" };
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/login_player`, {
    method: "POST",
    headers: svc({ "Content-Type": "application/json" }),
    body: JSON.stringify({ p_name: name, p_password: pwd }),
  });
  const t = await r.text();
  let d: any = null;
  try { d = JSON.parse(t); } catch { return { ok: false, msg: "服务端返回异常" }; }
  if (d?.ok === false) return { ok: false, msg: d?.msg || "用户名或口令不对" };
  const pid = d?.pid ?? d?.player_id ?? d?.id;
  if (!pid) return { ok: false, msg: "登录成功但拿不到玩家 ID" };
  return { ok: true, pid: String(pid) };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);
  if (!SUPABASE_URL || !SERVICE_KEY || !APPKEY || !SECRET) {
    return json({ ok: false, msg: "服务端缺 BAIDU_APPKEY / BAIDU_SECRET / SUPABASE_*" }, 500);
  }

  const hdr = (k: string) => {
    const raw = req.headers.get(k) || "";
    try { return decodeURIComponent(raw); } catch { return raw; }
  };
  const auth = await verifyPlayer(hdr("x-player"), hdr("x-pwd"));
  if (!auth.ok) return json({ ok: false, msg: auth.msg }, 401);
  const pid = auth.pid!;

  const action = (new URL(req.url).searchParams.get("action") || "").toLowerCase();

  // ---- 1. 拿 oob 授权链接 ----
  if (action === "url") {
    const u = `${OAUTH}/authorize?response_type=code` +
      `&client_id=${encodeURIComponent(APPKEY)}` +
      `&redirect_uri=oob` +
      `&scope=basic,netdisk` +
      (APPID ? `&device_id=${encodeURIComponent(APPID)}` : "") +
      `&display=page`;
    return json({ ok: true, url: u, mode: "oob", dir: DIR });
  }

  // ---- 3. 拿 code 换 token ----
  if (action === "bind") {
    const code = hdr("x-code").trim();
    if (!code) return json({ ok: false, msg: "没收到 code" }, 400);

    const body = new URLSearchParams({
      grant_type: "authorization_code",
      code,
      client_id: APPKEY,
      client_secret: SECRET,
      redirect_uri: "oob",
    });
    const t = await fetch(`${OAUTH}/token`, { method: "POST", body }).then((r) => r.json()).catch(() => null);
    if (!t?.access_token) {
      return json({ ok: false, msg: "换 token 失败：" + (t?.error_description || t?.error || "未知") }, 400);
    }

    const row = {
      pid,
      access_token: t.access_token,
      refresh_token: t.refresh_token || null,
      expires_at: new Date(Date.now() + (t.expires_in || 2592000) * 1000).toISOString(),
      scope: t.scope || null,
      dir: DIR,
      updated_at: new Date().toISOString(),
    };
    await fetch(`${SUPABASE_URL}/rest/v1/baidu_tokens`, {
      method: "POST",
      headers: svc({ "Content-Type": "application/json", Prefer: "resolution=merge-duplicates" }),
      body: JSON.stringify([row]),
    });

    // 目录不存在就建，失败不影响绑定
    await fetch(`${OAUTH.replace("openapi.baidu.com/oauth/2.0", "pan.baidu.com/rest/2.0/xpan")}/file?method=create&access_token=${t.access_token}`, {
      method: "POST",
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ path: DIR, isdir: "1", rtype: "3" }),
    }).catch(() => null);

    return json({ ok: true, pid, dir: DIR, expires_at: row.expires_at });
  }

  return json({ ok: false, msg: "未知操作 action=" + action }, 400);
});
