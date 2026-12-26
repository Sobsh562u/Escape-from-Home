// Supabase Edge Function: submit-score
// 作用：先验 hCaptcha，再把成绩转给 submit_score_v2
// secret 只从环境变量读，绝不写进代码

import { logEvent } from "../_shared/logger.ts";
import { verifyCaptcha } from "../_shared/captcha.ts";

const FUNCTION_NAME = "submit-score";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(o: unknown, status = 200) {
  return new Response(JSON.stringify(o), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  const ip = req.headers.get("x-forwarded-for")?.split(",")[0].trim() ?? "";
  const userAgent = req.headers.get("user-agent") ?? "";
  const log = (
    event: string,
    level: "debug" | "info" | "warn" | "error" = "warn",
    detail: unknown = {},
  ) => logEvent(FUNCTION_NAME, event, { level, ip, userAgent, detail });

  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, reason: "method" }, 405);

  try {
    const body = await req.json();
    const token = String(body.p_captcha || "");

    if (!token) {
      await log("captcha_missing", "warn", { body_keys: Object.keys(body || {}) });
      return json({ ok: false, reason: "captcha_missing" }, 400);
    }

    const captcha = await verifyCaptcha(token, ip);
    if (!captcha.ok) {
      const serverError =
        captcha.reason === "captcha_request_error" ||
        captcha.reason === "captcha_bad_response" ||
        captcha.reason === "captcha_secret_missing";
      await log(captcha.reason || "captcha_failed", serverError ? "error" : "warn", {
        codes: captcha.codes ?? [],
        hostname: captcha.hostname ?? null,
      });
      return json(
        {
          ok: false,
          reason: captcha.reason || "captcha_failed",
          codes: captcha.codes ?? [],
        },
        captcha.reason === "captcha_failed" ? 403 : 502,
      );
    }

    delete body.p_captcha;

    const url = Deno.env.get("SUPABASE_URL") || "";
    const key =
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ||
      Deno.env.get("SUPABASE_ANON_KEY") ||
      "";

    let upstream: Response;
    let text = "";
    try {
      upstream = await fetch(url + "/rest/v1/rpc/submit_score_v2", {
        method: "POST",
        headers: {
          apikey: key,
          Authorization: "Bearer " + key,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(body),
      });
      text = await upstream.text();
    } catch (e) {
      await log("score_rpc_request_error", "error", { error: e });
      return json({ ok: false, reason: "score_service_unavailable" }, 502);
    }

    if (!upstream.ok) {
      await log("score_rpc_error", "error", {
        http_status: upstream.status,
        upstream_body: text.slice(0, 800),
        body_keys: Object.keys(body || {}),
      });
    }

    return new Response(text || "{}", {
      status: upstream.status,
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  } catch (e) {
    await log("unhandled_exception", "error", { error: e });
    return json({ ok: false, reason: "server_error" }, 500);
  }
});
