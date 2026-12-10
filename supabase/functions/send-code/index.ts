// Supabase Edge Function: send-code
// 作用：生成邮箱验证码（走数据库 RPC 的频控）→ 用 Resend 发信
// 部署：supabase functions deploy send-code --no-verify-jwt
// 密钥：supabase secrets set RESEND_API_KEY=re_xxx
//      可选 supabase secrets set MAIL_FROM="逃家游戏 <code@mail.taojia.icu>"
const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY") ?? "";
const MAIL_FROM = Deno.env.get("MAIL_FROM") ?? "逃家游戏 <code@mail.taojia.icu>";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

// 站点地址：邮件里的链接必须能点开，且和发信品牌对得上
const SITE = "https://sobsh562u.github.io/Escape-from-Home/";
const SITE_REG = `${SITE}注册登录.html`;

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

function mailHtml(code: string) {
  return `<!doctype html>
<html><body style="margin:0;padding:0;background:#f4f5f7">
<div style="display:none;max-height:0;overflow:hidden">逃家游戏验证码 ${code}，10 分钟内有效</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#f4f5f7;padding:28px 12px">
<tr><td align="center">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:520px;background:#ffffff;border:1px solid #e6e8ec;border-radius:12px;overflow:hidden;font-family:-apple-system,Segoe UI,Roboto,'PingFang SC','Microsoft YaHei',sans-serif">
    <tr><td style="padding:22px 24px;border-bottom:1px solid #eef0f3">
      <table role="presentation" cellpadding="0" cellspacing="0"><tr>
        <td style="width:40px;height:40px;background:#111;border-radius:10px;color:#fff;font-size:20px;font-weight:700;text-align:center;line-height:40px">逃</td>
        <td style="padding-left:12px">
          <div style="font-size:16px;font-weight:700;color:#111">逃家游戏</div>
          <div style="font-size:12px;color:#8a8f99">Escape from Home</div>
        </td>
      </tr></table>
    </td></tr>
    <tr><td style="padding:26px 24px 8px">
      <div style="font-size:19px;font-weight:700;color:#111">逃家游戏验证码</div>
      <div style="font-size:14px;color:#5b616b;line-height:1.7;padding-top:10px">
        你在「逃家游戏」注册或登录时申请了邮箱验证码，本次验证码是：
      </div>
      <div style="margin:18px 0 6px;padding:16px 0;text-align:center;background:#f7f8fa;border:1px dashed #d7dbe2;border-radius:10px">
        <span style="font-size:32px;letter-spacing:8px;font-weight:800;color:#111;font-family:Menlo,Consolas,monospace">${code}</span>
      </div>
      <div style="font-size:13px;color:#8a8f99;padding-top:8px">10 分钟内有效，用一次就作废。超时请回站点重新发送。</div>
    </td></tr>
    <tr><td style="padding:6px 24px 0">
      <div style="font-size:13px;color:#5b616b;line-height:1.8">
        游戏地址：
        <a href="${SITE}" style="color:#1a73e8;text-decoration:underline;word-break:break-all">${SITE}</a>
      </div>
      <div style="font-size:13px;color:#5b616b;line-height:1.8;padding-top:4px">
        注册/登录页：
        <a href="${SITE_REG}" style="color:#1a73e8;text-decoration:underline;word-break:break-all">${SITE_REG}</a>
      </div>
    </td></tr>
    <tr><td style="padding:20px 24px 24px">
      <div style="border-top:1px solid #eef0f3;padding-top:14px;font-size:12px;color:#8a8f99;line-height:1.7">
        如果这不是你申请的，请忽略这封邮件，不要把这个验证码告诉任何人。你的邮箱不会被加入任何名单，也不会再收到无关邮件。
      </div>
    </td></tr>
  </table>
  <div style="max-width:520px;font-size:11px;color:#a2a7b0;padding-top:12px;font-family:-apple-system,Segoe UI,sans-serif">
    此邮件由「逃家游戏」自动发送，请勿直接回复。
  </div>
</td></tr></table>
</body></html>`;
}

function mailText(code: string) {
  return [
    "逃家游戏验证码",
    "",
    `你的验证码是：${code}`,
    "",
    "10 分钟内有效，用一次就作废。超时请回站点重新发送。",
    "",
    `游戏地址：${SITE}`,
    `注册/登录页：${SITE_REG}`,
    "",
    "如果这不是你申请的，请忽略这封邮件，不要把这个验证码告诉任何人。",
    "",
    "此邮件由「逃家游戏」自动发送，请勿直接回复。",
  ].join("\n");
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
      subject: `【逃家游戏】验证码 ${issued.code}（10 分钟内有效）`,
      html: mailHtml(issued.code),
      text: mailText(issued.code),
    }),
  });

  if (!mail.ok) {
    const t = await mail.text();
    return json({ ok: false, msg: "发信失败：" + t.slice(0, 120) }, 502);
  }
  return json({ ok: true, msg: "验证码已发出" });
});
