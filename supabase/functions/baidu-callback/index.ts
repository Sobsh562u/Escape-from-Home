// Supabase Edge Function: baidu-callback
// 专给“回调地址栏不认问号”的情况用：这个地址里一个 ? 都没有。
// 填给百度的就是这个：https://<项目>.supabase.co/functions/v1/baidu-callback
// 作用：收下 code + state → 换 token → 落库 → 建目录 → 回一个成功页。
// 零依赖。

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const APPID = Deno.env.get("BAIDU_APPID") ?? "";
const APPKEY = Deno.env.get("BAIDU_APPKEY") ?? "";
const SECRET = Deno.env.get("BAIDU_SECRET") ?? "";
const DIR = Deno.env.get("BAIDU_DIR") ?? "/apps/逃家云存档";
const OAUTH = "https://openapi.baidu.com/oauth/2.0";
const XPAN = "https://pan.baidu.com/rest/2.0/xpan";

const svc = (extra: Record<string, string> = {}) => ({
  apikey: SERVICE_KEY,
  Authorization: `Bearer ${SERVICE_KEY}`,
  ...extra,
});

const html = (body: string, status = 200) =>
  new Response(
    `<!doctype html><meta charset="utf-8"><title>百度网盘授权</title>` +
      `<body style="font:16px/1.7 system-ui;padding:48px;text-align:center;max-width:640px;margin:0 auto">${body}</body>`,
    { status, headers: { "Content-Type": "text/html; charset=utf-8" } },
  );

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const code = url.searchParams.get("code") || "";
  const state = url.searchParams.get("state") || "";
  const err = url.searchParams.get("error") || "";

  if (err) return html(`<h2>授权被拒</h2><p>${err}</p>`, 400);
  if (!code || !state) return html("<h2>参数缺失</h2><p>没有收到 code 或 state。</p>", 400);
  if (!SUPABASE_URL || !SERVICE_KEY || !APPKEY || !SECRET) {
    return html("<h2>服务端未配置</h2><p>缺 BAIDU_APPKEY / BAIDU_SECRET。</p>", 500);
  }

  // state → pid
  const st = await fetch(
    `${SUPABASE_URL}/rest/v1/baidu_oauth_state?state=eq.${encodeURIComponent(state)}&select=pid`,
    { headers: svc() },
  ).then((r) => r.json()).catch(() => []);
  const pid = Array.isArray(st) ? st[0]?.pid : null;
  if (!pid) return html("<h2>链接已过期</h2><p>回游戏重新点一次授权。</p>", 400);

  const body = new URLSearchParams({
    grant_type: "authorization_code",
    code,
    client_id: APPKEY,
    client_secret: SECRET,
    redirect_uri: url.origin + url.pathname, // 必须和百度后台填的一字不差
  });
  const t = await fetch(`${OAUTH}/token`, { method: "POST", body }).then((r) => r.json()).catch(() => null);
  if (!t?.access_token) {
    return html(`<h2>换 token 失败</h2><pre style="text-align:left">${JSON.stringify(t)}</pre>`, 400);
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

  // 目录不存在就建
  await fetch(`${XPAN}/file?method=create&access_token=${t.access_token}`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ path: DIR, isdir: "1", rtype: "3" }),
  }).catch(() => null);

  await fetch(`${SUPABASE_URL}/rest/v1/baidu_oauth_state?state=eq.${encodeURIComponent(state)}`, {
    method: "DELETE",
    headers: svc(),
  }).catch(() => null);

  return html(
    `<h2>百度网盘授权成功</h2>` +
      `<p>存档目录：<code>${DIR}</code></p>` +
      `<p>可以关掉这一页，回游戏里刷新。</p>`,
  );
});
