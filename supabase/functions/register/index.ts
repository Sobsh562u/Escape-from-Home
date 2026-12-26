// Supabase Edge Function: register
// 作用：收 name / pwd / captcha token → 先用 secret 向 hCaptcha 校验 → 通过了才调 register_player 建号
// 部署：supabase functions deploy register --project-ref spvouajdnckiyihhccux
// 密钥：supabase secrets set HCAPTCHA_SECRET=<你的密钥>
// 注意：SUPABASE_URL 与 SUPABASE_SERVICE_ROLE_KEY 由平台自动注入，不用自己配

import { logEvent } from "../_shared/logger.ts";
import { verifyCaptcha } from "../_shared/captcha.ts";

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

/* 调数据库里的建号函数，用 service_role 身份，客户端拿不到这个权限 */
async function createPlayer(name: string, pwd: string) {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/register_player`, {
    method: "POST",
    headers: {
      "apikey": SERVICE_KEY,
      Authorization: `Bearer ${SERVICE_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ p_name: name, p_password: pwd }),
  });
  const text = await r.text();
  try {
    return JSON.parse(text);
  } catch (_e) {
    return { ok: false, msg: "服务端返回异常", upstream_status: r.status };
  }
}

/* 校验邮箱验证码：码由 send-code 函数发到邮箱，这里只做消费 */
async function consumeEmailCode(email: string, code: string): Promise<{ ok: boolean; msg?: string }> {
  if (!email || !code) return { ok: false, msg: "缺少邮箱或验证码" };
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/consume_email_code`, {
    method: "POST",
    headers: {
      "apikey": SERVICE_KEY,
      Authorization: `Bearer ${SERVICE_KEY}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ p_email: email, p_code: code, p_purpose: "register" }),
  });
  const text = await r.text();
  try {
    const j = JSON.parse(text);
    return { ok: !!j.ok, msg: j.msg || "" };
  } catch (_e) {
    return { ok: false, msg: "服务端返回异常" };
  }
}

Deno.serve(async (req) => {
  const ip = req.headers.get("x-forwarded-for")?.split(",")[0].trim() ?? "";
  const userAgent = req.headers.get("user-agent") ?? "";
  const log = (
    event: string,
    level: "debug" | "info" | "warn" | "error" = "warn",
    detail: unknown = {},
  ) => logEvent("register", event, { level, ip, userAgent, detail });

  try {
    if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
    if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);

    let payload: { name?: string; pwd?: string; token?: string; email?: string; ecode?: string };
    try {
      payload = await req.json();
    } catch (e) {
      await log("invalid_json", "info", { error: e });
      return json({ ok: false, msg: "请求格式不对" }, 400);
    }

    const name = (payload.name ?? "").trim();
    const pwd = payload.pwd ?? "";
    const token = payload.token ?? "";
    const email = (payload.email ?? "").trim().toLowerCase();
    const ecode = (payload.ecode ?? "").trim();

    if (name.length < 2 || name.length > 12 || /\s/.test(name)) {
      return json({ ok: false, msg: "名字要 2 到 12 个字，不能带空格" }, 400);
    }
    if (pwd.length < 8 || pwd.length > 32) {
      return json({ ok: false, msg: "密码要 8 到 32 位" }, 400);
    }

    if (!token) {
      await log("captcha_missing", "warn", { name_length: name.length });
      return json({ ok: false, msg: "缺少人机验证结果" }, 400);
    }

    const captcha = await verifyCaptcha(token, ip);
    if (!captcha.ok) {
      const serverError = captcha.reason !== "captcha_failed";
      await log(captcha.reason || "captcha_failed", serverError ? "error" : "warn", {
        codes: captcha.codes ?? [],
        hostname: captcha.hostname ?? null,
        name_length: name.length,
      });
      return json({ ok: false, msg: "人机验证没通过，再试一次" }, 403);
    }

    if (email || ecode) {
      const cv = await consumeEmailCode(email, ecode);
      if (!cv.ok) {
        await log("email_code_failed", "warn", { email_present: !!email, reason: cv.msg || "" });
        return json({ ok: false, msg: cv.msg || "邮箱验证码没通过" }, 403);
      }
    }

    let result: any;
    try {
      result = await createPlayer(name, pwd);
    } catch (e) {
      await log("register_rpc_request_error", "error", { error: e });
      return json({ ok: false, msg: "建号服务暂时不可用，请稍后再试" }, 502);
    }

    if (!result || result.ok !== true) {
      await log("register_rpc_rejected", "warn", {
        upstream_status: result?.upstream_status ?? null,
        msg: result?.msg ?? "",
      });
      return json(result || { ok: false, msg: "建号失败" }, 400);
    }

    return json(result, 200);
  } catch (e) {
    await log("unhandled_exception", "error", { error: e });
    return json({ ok: false, msg: "服务器开小差了，请稍后再试" }, 500);
  }
});
