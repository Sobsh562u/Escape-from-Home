// Supabase Edge Function: gh-login
// 作用：GitHub 免密登录。前端拿到 GitHub 给的一次性 code → 这里换 access_token → 读 /user 与 /user/emails
//       已绑过就直接返回游戏名；没绑过就向该 GitHub 主邮箱发验证码，并告诉前端去起名
// client_secret 只在服务端，绝不下发前端
// 需要的 secrets：GH_CLIENT_ID / GH_CLIENT_SECRET（在 GitHub OAuth App 里拿）

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "逃家游戏 <code@mail.taojia.icu>";
const GH_ID = Deno.env.get("GH_CLIENT_ID") ?? "";
const GH_SECRET = Deno.env.get("GH_CLIENT_SECRET") ?? "";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json; charset=utf-8" },
  });

async function db(path: string, init: RequestInit) {
  return fetch(`${SUPABASE_URL}${path}`, {
    ...init,
    headers: {
      apikey: SERVICE_KEY,
      Authorization: `Bearer ${SERVICE_KEY}`,
      "Content-Type": "application/json",
      ...(init.headers ?? {}),
    },
  });
}

function mask(email: string) {
  return email.replace(/(.)(.*)(@.*)/, (_m, a, _b, c) => a + "***" + c);
}

function mailHtml(code: string, ghLogin: string) {
  return `<!doctype html><html><body style="margin:0;background:#f4f5f7;font-family:-apple-system,Segoe UI,'PingFang SC','Microsoft YaHei',sans-serif">
<table role="presentation" width="100%" style="padding:28px 12px"><tr><td align="center">
<table role="presentation" width="100%" style="max-width:520px;background:#fff;border:1px solid #e6e8ec;border-radius:12px;font-family:inherit">
<tr><td style="padding:22px 24px;border-bottom:1px solid #eef0f3">
<div style="font-size:16px;font-weight:700;color:#111">逃家游戏</div>
<div style="font-size:12px;color:#8a8f99">Escape from Home</div></td></tr>
<tr><td style="padding:26px 24px 8px">
<div style="font-size:19px;font-weight:700;color:#111">用 GitHub 登录</div>
<div style="font-size:14px;color:#5b616b;line-height:1.7;padding-top:10px">
有人正在用 GitHub 账号 <b>${ghLogin}</b> 登录「逃家游戏」并绑定这个邮箱。确认是你本人，就填下面这串：
</div>
<div style="margin:18px 0 6px;padding:16px 0;text-align:center;background:#f7f8fa;border:1px dashed #d7dbe2;border-radius:10px">
<span style="font-size:32px;letter-spacing:8px;font-weight:800;color:#111;font-family:Menlo,Consolas,monospace">${code}</span></div>
<div style="font-size:13px;color:#8a8f99;padding-top:8px">10 分钟内有效，用一次作废。不是你操作的，忽略这封邮件，你的邮箱不会被绑走。</div>
</td></tr></table></td></tr></table></body></html>`;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);

  if (!GH_ID || !GH_SECRET) {
    return json({ ok: false, reason: "no_config", msg: "GitHub 登录还没配置好（缺 client id / secret）" }, 500);
  }

  let body: { code?: string; mode?: string };
  try { body = await req.json(); } catch { return json({ ok: false, msg: "请求格式不对" }, 400); }
  const code = (body.code ?? "").trim();
  const isLink = (body.mode ?? "") === "link";
  if (!code) return json({ ok: false, msg: "缺少授权码" }, 400);

  // ① 用 code 换 token
  const tr = await fetch("https://github.com/login/oauth/access_token", {
    method: "POST",
    headers: { Accept: "application/json", "Content-Type": "application/json" },
    body: JSON.stringify({ client_id: GH_ID, client_secret: GH_SECRET, code }),
  });
  const tj = await tr.json().catch(() => ({}));
  const token = tj.access_token ?? "";
  if (!token) {
    return json({ ok: false, reason: "bad_code", msg: "GitHub 授权失败：" + (tj.error ?? "code 失效") });
  }

  const gh = (p: string) =>
    fetch("https://api.github.com" + p, {
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: "application/vnd.github+json",
        "User-Agent": "taojia-game",
      },
    });

  // ② 读用户
  const ur = await gh("/user");
  if (!ur.ok) return json({ ok: false, msg: "读不到 GitHub 用户信息" }, 502);
  const u = await ur.json().catch(() => ({}));
  const uid = String(u.id ?? "");
  const login = String(u.login ?? "");
  if (!uid) return json({ ok: false, msg: "GitHub 返回缺少用户 id" }, 502);

  // ③ 已绑定就直接登录
  const lr = await db("/rest/v1/rpc/account_gh_lookup", {
    method: "POST",
    body: JSON.stringify({ p_uid: uid }),
  });
  const res = await lr.json().catch(() => ({ ok: false, msg: "服务端返回异常" }));
  if (res && res.ok && res.bound) {
    return json({ ok: true, bound: true, name: res.name, player_id: res.player_id, github_login: login });
  }
  if (!res || !res.ok) return json({ ok: false, msg: (res && res.msg) || "查询绑定状态失败" }, 500);

  // 已有账号要绑 GitHub：不需要邮箱和验证码，直接把这个 GitHub 身份交回去
  if (isLink) {
    return json({ ok: true, bound: false, link_mode: true, uid, github_login: login });
  }

  // ④ 没绑定：取主邮箱（必须 verified）
  let email = "";
  const er = await gh("/user/emails");
  if (er.ok) {
    const list: Array<{ email: string; primary: boolean; verified: boolean }> = await er.json().catch(() => []);
    const hit = (Array.isArray(list) ? list : []).find((x) => x.verified && x.primary) ??
      (Array.isArray(list) ? list : []).find((x) => x.verified);
    if (hit) email = String(hit.email).toLowerCase();
  }
  if (!email && u.email) email = String(u.email).toLowerCase();
  if (!email) {
    return json({
      ok: false,
      reason: "no_email",
      msg: "GitHub 没给出已验证的邮箱，去 GitHub 设置里验证邮箱后再试",
    });
  }

  // ⑤ 这个邮箱已经绑在某个游戏账号上：说明就是同一个人，直接把 GitHub 挂上去并登录
  const q = await db(`/rest/v1/players?email=eq.${encodeURIComponent(email)}&select=name&limit=1`, { method: "GET" });
  const rows: Array<{ name: string }> = q.ok ? await q.json() : [];
  if (Array.isArray(rows) && rows.length > 0) {
    const cr2 = await db("/rest/v1/rpc/account_gh_claim", {
      method: "POST",
      body: JSON.stringify({ p_email: email, p_uid: uid, p_login: login }),
    });
    const cj2 = await cr2.json().catch(() => ({ ok: false, msg: "服务端返回异常" }));
    if (cj2 && cj2.ok) {
      return json({
        ok: true, bound: true, via: "email",
        name: cj2.name, player_id: cj2.player_id, github_login: login,
      });
    }
    return json({
      ok: false,
      reason: cj2.reason || "claim_failed",
      msg: (cj2 && cj2.msg) || "邮箱对上了，但这张 GitHub 挂不上去",
      uid, github_login: login, email_mask: mask(email),
    });
  }

  // ⑥ 生成并发送验证码
  const cr = await db("/rest/v1/rpc/issue_email_code", {
    method: "POST",
    body: JSON.stringify({ p_email: email, p_purpose: "ghbind" }),
  });
  const cj = await cr.json().catch(() => ({ ok: false, msg: "服务端返回异常" }));
  if (!cj.ok) return json({ ok: false, reason: cj.reason, msg: cj.msg || "验证码生成失败" });

  if (!RESEND_API_KEY) return json({ ok: false, msg: "发信密钥没配置" }, 500);

  const mail = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${RESEND_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      from: MAIL_FROM,
      to: [email],
      subject: `【逃家游戏】用 GitHub 登录的验证码 ${cj.code}`,
      html: mailHtml(cj.code, login),
    }),
  });
  if (!mail.ok) {
    const t = await mail.text();
    return json({ ok: false, msg: "邮件发送失败：" + t.slice(0, 120) }, 500);
  }

  return json({
    ok: true,
    bound: false,
    uid,
    github_login: login,
    email: email,
    email_mask: mask(email),
    msg: "验证码已发到 " + mask(email),
  });
});
