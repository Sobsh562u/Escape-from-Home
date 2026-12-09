// Supabase Edge Function: send-code
// 作用：生成邮箱验证码（走数据库 RPC 的频控）→ 用 Resend 发信
// 部署：supabase functions deploy send-code --no-verify-jwt
// 密钥：supabase secrets set RESEND_API_KEY=re_xxx
//      可选 supabase secrets set MAIL_FROM="逃家游戏 <noreply@你的域名>"
const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "Escape <onboarding@resend.dev>";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);
  if (!RESEND_API_KEY) return json({ ok: false, msg: "服务端没配发信密钥" }, 500);

  let body: { email?: string; purpose?: string };
  try { body = await req.json(); } catch { return json({ ok: false, msg: "请求格式不对" }, 400); }

  const email = (body.email ?? "").trim().toLowerCase();
  const purpose = (body.purpose ?? "register").slice(0, 20);
  if (!email) return json({ ok: false, msg: "缺邮箱" }, 400);

  // 生成码（含一分钟一次、一天十次的频控）
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/issue_email_code`, {
    method: "POST",
    headers: {
      "apikey": SERVICE_KEY,
      "Authorization": `Bearer ${SERVICE_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ p_email: email, p_purpose: purpose }),
  });
  const issued = await r.json().catch(() => null);
  if (!issued || !issued.ok) {
    return json({ ok: false, msg: issued?.msg || "发码失败，稍后再试" }, 429);
  }

  const mail = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${RESEND_API_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      from: MAIL_FROM,
      to: [email],
      subject: `验证码 ${issued.code}（10 分钟内有效）`,
      html: `<div style="font-family:system-ui;padding:24px">
        <p>你的验证码是：</p>
        <p style="font-size:28px;letter-spacing:6px;font-weight:700">${issued.code}</p>
        <p style="color:#666;font-size:13px">10 分钟内有效，用一次就作废。不是你本人操作就忽略这封邮件。</p>
      </div>`,
    }),
  });

  if (!mail.ok) {
    const t = await mail.text();
    return json({ ok: false, msg: "发信失败：" + t.slice(0, 120) }, 502);
  }
  return json({ ok: true, msg: "验证码已发出" });
});
