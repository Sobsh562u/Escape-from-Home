// Supabase Edge Function: submit-score
// 作用：先验 hCaptcha，再把成绩转给 submit_score_v2
// secret 只从环境变量读，绝不写进代码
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
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, reason: "method" }, 405);

  try {
    const body = await req.json();
    const token = String(body.p_captcha || "");
    if (!token) return json({ ok: false, reason: "captcha_missing" }, 400);

    const secret = Deno.env.get("HCAPTCHA_SECRET") || "";
    const verify = await fetch("https://api.hcaptcha.com/siteverify", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ secret, response: token }),
    });
    const v = await verify.json();
    if (!v.success) {
      return json({ ok: false, reason: "captcha_failed", codes: v["error-codes"] || [] }, 403);
    }

    delete body.p_captcha;

    const url = Deno.env.get("SUPABASE_URL") || "";
    const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ||
      Deno.env.get("SUPABASE_ANON_KEY") || "";
    const r = await fetch(url + "/rest/v1/rpc/submit_score_v2", {
      method: "POST",
      headers: {
        apikey: key,
        Authorization: "Bearer " + key,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(body),
    });
    const text = await r.text();
    return new Response(text || "{}", {
      status: r.status,
      headers: { ...CORS, "Content-Type": "application/json" },
    });
  } catch (e) {
    return json({ ok: false, reason: "server_error", msg: String(e) }, 500);
  }
});
