// Supabase Edge Function: account-code
// 作用：给账号中心用。按 name 找到已绑定邮箱（或指定新邮箱）→ 生成验证码 → 用 Resend 发出去
// 关键：验证码不返回给前端，只走邮件；前端只拿得到 ok/失败原因
// 部署：SUPABASE_ACCESS_TOKEN=sbp_xxx supabase functions deploy account-code --project-ref spvouajdnckiyihhccux --no-verify-jwt

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "逃家游戏 <code@mail.taojia.icu>";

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

const EMAIL_RE = /^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$/;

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

function mailHtml(code: string, purpose: string) {
  return `<!doctype html><html><body style="margin:0;background:#f4f5f7;font-family:-apple-system,Segoe UI,'PingFang SC','Microsoft YaHei',sans-serif">
<table role="presentation" width="100%" style="padding:28px 12px"><tr><td align="center">
<table role="presentation" width="100%" style="max-width:520px;background:#fff;border:1px solid #e6e8ec;border-radius:12px;font-family:inherit">
<tr><td style="padding:22px 24px;border-bottom:1px solid #eef0f3">
<div style="font-size:16px;font-weight:700;color:#111">逃家游戏</div>
<div style="font-size:12px;color:#8a8f99">Escape from Home</div></td></tr>
<tr><td style="padding:26px 24px 8px">
<div style="font-size:19px;font-weight:700;color:#111">账号中心验证码</div>
<div style="font-size:14px;color:#5b616b;line-height:1.7;padding-top:10px">
你在「逃家游戏」的账号中心申请了${purpose}，本次验证码是：
</div>
<div style="margin:18px 0 6px;padding:16px 0;text-align:center;background:#f7f8fa;border:1px dashed #d7dbe2;border-radius:10px">
<span style="font-size:32px;letter-spacing:8px;font-weight:800;color:#111;font-family:Menlo,Consolas,monospace">${code}</span></div>
<div style="font-size:13px;color:#8a8f99;padding-top:8px">10 分钟内有效，用一次作废。不是你操作的，忽略这封邮件即可，密码不会变。</div>
</td></tr></table></td></tr></table></body></html>`;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);

  let body: { name?: string; new_email?: string; purpose?: string };
  try { body = await req.json(); } catch { return json({ ok: false, msg: "请求格式不对" }, 400); }

  const name = (body.name ?? "").trim();
  const newEmail = (body.new_email ?? "").trim().toLowerCase();
  const purposeText = body.purpose === "bind" ? "绑定邮箱" : "修改密码";

  if (!name) return json({ ok: false, msg: "缺少账号名" }, 400);

  const q = await db(
    `/rest/v1/players?name=ilike.${encodeURIComponent(name)}&select=name,email&limit=1`,
    { method: "GET" },
  );
  if (!q.ok) return json({ ok: false, msg: "数据库查询失败" }, 500);
  const rows: Array<{ name: string; email: string | null }> = await q.json();
  if (rows.length === 0) return json({ ok: false, reason: "no_account", msg: "没有这个账号" });

  const boundEmail = (rows[0].email ?? "").trim().toLowerCase();
  const target = newEmail || boundEmail;

  if (!target) {
    return json({ ok: false, reason: "no_email", msg: "这个账号还没绑邮箱，先用原密码改密码，或先绑定邮箱" });
  }
  if (!EMAIL_RE.test(target)) return json({ ok: false, msg: "邮箱格式不对" }, 400);

  // 每个邮箱 10 分钟内最多 3 封，防刷
  const c = await db(
    `/rest/v1/email_codes?email=eq.${encodeURIComponent(target)}&created_at=gt.${encodeURIComponent(new Date(Date.now() - 10 * 60 * 1000).toISOString())}&select=id`,
    { method: "GET", headers: { Prefer: "count=exact" } },
  );
  const list: unknown[] = c.ok ? await c.json() : [];
  if (Array.isArray(list) && list.length >= 3) {
    return json({ ok: false, reason: "too_many", msg: "这个邮箱十分钟内收得太多，等一会再试" });
  }

  const r = await db(`/rest/v1/rpc/issue_email_code`, {
    method: "POST",
    body: JSON.stringify({ p_email: target, p_purpose: "bind" }),
  });
  const res = await r.json().catch(() => ({ ok: false, msg: "服务端返回异常" }));
  if (!res.ok) return json({ ok: false, reason: res.reason, msg: res.msg || "验证码生成失败" });

  if (!RESEND_API_KEY) return json({ ok: false, msg: "发信密钥没配置" }, 500);

  const mail = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${RESEND_API_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      from: MAIL_FROM,
      to: [target],
      subject: `【逃家游戏】账号中心验证码 ${res.code}`,
      html: mailHtml(res.code, purposeText),
    }),
  });

  if (!mail.ok) {
    const t = await mail.text();
    return json({ ok: false, msg: "邮件发送失败：" + t.slice(0, 120) }, 500);
  }

  return json({ ok: true, msg: "验证码已发到 " + target.replace(/(.).+(@.*)/, "$1***$2"), to: target });
});
