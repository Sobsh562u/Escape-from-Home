// hCaptcha 服务端校验公共模块。
// 只在 Edge Function 中运行；secret 永远来自环境变量。

export type CaptchaResult = {
  ok: boolean;
  reason?:
    | "captcha_secret_missing"
    | "captcha_request_error"
    | "captcha_bad_response"
    | "captcha_failed";
  codes?: string[];
  hostname?: string;
};

const HCAPTCHA_SECRET = Deno.env.get("HCAPTCHA_SECRET") ?? "";

// sitekey 本来就是前端公开值；这里允许用环境变量覆盖，方便以后换 key。
const EXPECTED_SITEKEY =
  Deno.env.get("HCAPTCHA_SITEKEY") ||
  "ec849c00-2cec-42e2-ac8a-1a22ec3602e2";

export async function verifyCaptcha(
  token: string,
  ip = "",
): Promise<CaptchaResult> {
  if (!HCAPTCHA_SECRET) {
    return { ok: false, reason: "captcha_secret_missing" };
  }

  // hCaptcha 要求 application/x-www-form-urlencoded，不能发 JSON。
  const body = new URLSearchParams({
    secret: HCAPTCHA_SECRET,
    response: token,
    sitekey: EXPECTED_SITEKEY,
  });
  if (ip) body.set("remoteip", ip);

  let res: Response;
  try {
    res = await fetch("https://api.hcaptcha.com/siteverify", {
      method: "POST",
      body,
    });
  } catch (e) {
    return {
      ok: false,
      reason: "captcha_request_error",
      codes: [e instanceof Error ? e.message : String(e)],
    };
  }

  let data: any;
  try {
    data = await res.json();
  } catch {
    return {
      ok: false,
      reason: "captcha_bad_response",
      codes: [`http_${res.status}`],
    };
  }

  if (data?.success === true) {
    return {
      ok: true,
      hostname: typeof data.hostname === "string" ? data.hostname : undefined,
    };
  }

  return {
    ok: false,
    reason: "captcha_failed",
    codes: Array.isArray(data?.["error-codes"]) ? data["error-codes"] : [],
    hostname: typeof data?.hostname === "string" ? data.hostname : undefined,
  };
}
