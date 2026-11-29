// Supabase Edge Function: register
// 作用：收 name / pwd / captcha token → 先用 secret 向 Google 校验 → 通过了才调 register_player 建号
// 部署：supabase functions deploy register --project-ref spvouajdnckiyihhccux
// 密钥：supabase secrets set RECAPTCHA_SECRET=<你的通讯密钥>
// 注意：SUPABASE_URL 与 SUPABASE_SERVICE_ROLE_KEY 由平台自动注入，不用自己配

const RECAPTCHA_SECRET = Deno.env.get("RECAPTCHA_SECRET") ?? "";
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

/* 向 Google 校验 token。境外走 google.com，失败再退到 recaptcha.net 镜像 */
async function verifyCaptcha(token: string, ip: string): Promise<boolean> {
  if (!RECAPTCHA_SECRET) return false;
  const body = new URLSearchParams({ secret: RECAPTCHA_SECRET, response: token });
  if (ip) body.set("remoteip", ip);

  const urls = [
    "https://www.google.com/recaptcha/api/siteverify",
    "https://recaptcha.net/recaptcha/api/siteverify",
  ];
  for (const url of urls) {
    try {
      const r = await fetch(url, { method: "POST", body });
      const data = await r.json();
      if (data && data.success === true) return true;
      if (data && data.success === false) return false;   // 明确失败，别再试
    } catch (_e) { /* 换下一个域名 */ }
  }
  return false;
}

/* 调数据库里的建号函数，用 service_role 身份，客户端拿不到这个权限 */
async function createPlayer(name: string, pwd: string) {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/register_player`, {
    method: "POST",
    headers: {
      "apikey": SERVICE_KEY,
      "Authorization": `Bearer ${SERVICE_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ p_name: name, p_password: pwd }),
  });
  const text = await r.text();
  try { return JSON.parse(text); } catch (_e) { return { ok: false, msg: "服务端返回异常" }; }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);

  let payload: { name?: string; pwd?: string; token?: string };
  try { payload = await req.json(); } catch { return json({ ok: false, msg: "请求格式不对" }, 400); }

  const name = (payload.name ?? "").trim();
  const pwd = payload.pwd ?? "";
  const token = payload.token ?? "";

  if (name.length < 2 || name.length > 12 || /\s/.test(name)) {
    return json({ ok: false, msg: "名字要 2 到 12 个字，不能带空格" }, 400);
  }
  if (pwd.length < 8 || pwd.length > 32) {
    return json({ ok: false, msg: "密码要 8 到 32 位" }, 400);
  }
  if (!token) {
    return json({ ok: false, msg: "缺少人机验证结果" }, 400);
  }

  const ip = req.headers.get("x-forwarded-for")?.split(",")[0].trim() ?? "";
  if (!(await verifyCaptcha(token, ip))) {
    return json({ ok: false, msg: "人机验证没通过，再试一次" }, 403);
  }

  const result = await createPlayer(name, pwd);
  return json(result, result && result.ok ? 200 : 400);
});
