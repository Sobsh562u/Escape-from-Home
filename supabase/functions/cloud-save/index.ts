// Supabase Edge Function: cloud-save
// 云存档后端：手动上传 / 列表 / 拉回（10 分钟有效链接）/ 删除
// 双后端：
//   1) 坚果云 WebDAV —— 配了 JGY_USER / JGY_PASS 就走这条（不占 Supabase 存储额度）
//   2) Supabase Storage bucket `saves` —— 没配 WebDAV 时兜底，行为与旧版一致
// 部署：supabase functions deploy cloud-save --project-ref spvouajdnckiyihhccux --no-verify-jwt
// 鉴权：自建口令 RPC login_player，由本函数用 service_role 验口令，不给前端任何高权限 key
// 约定：路径 {pid}/{base64url(slot)}.zip，单文件 ≤5MB，每人 ≤20 个文件 / ≤50MB

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const JGY_USER = Deno.env.get("JGY_USER") ?? "";
const JGY_PASS = Deno.env.get("JGY_PASS") ?? "";
const JGY_BASE = (Deno.env.get("JGY_BASE") ?? "https://dav.jianguoyun.com/dav/taojia-saves/").replace(/\/?$/, "/");
const USE_DAV = !!(JGY_USER && JGY_PASS);

const BUCKET = "saves";
const MAX_BYTES = 5242880;
const MAX_FILES = 20;
const MAX_TOTAL = 52428800;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-player, x-pwd, x-slot",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

function svcHeaders(extra: Record<string, string> = {}) {
  return {
    "apikey": SERVICE_KEY,
    "Authorization": `Bearer ${SERVICE_KEY}`,
    ...extra,
  };
}

function b64(bytes: Uint8Array): string {
  let bin = "";
  for (let i = 0; i < bytes.length; i += 0x8000) {
    bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(bin);
}

function b64url(bytes: Uint8Array): string {
  return b64(bytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/* ---------- 鉴权：口令换 pid ---------- */
async function verifyPlayer(name: string, pwd: string): Promise<{ ok: boolean; pid?: string; msg?: string }> {
  if (!name || !pwd) return { ok: false, msg: "缺少用户名或口令" };
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/login_player`, {
    method: "POST",
    headers: svcHeaders({ "Content-Type": "application/json" }),
    body: JSON.stringify({ p_name: name, p_password: pwd }),
  });
  let data: any = null;
  const text = await r.text();
  try { data = JSON.parse(text); } catch (_e) { return { ok: false, msg: "服务端返回异常" }; }
  if (JSON.stringify(data).indexOf('"ok":false') >= 0 || data?.ok === false) {
    return { ok: false, msg: (data && data.msg) || "用户名或口令不对" };
  }
  const pid = data?.pid ?? data?.player_id ?? data?.id;
  if (!pid) return { ok: false, msg: "登录成功但拿不到玩家 ID" };
  return { ok: true, pid: String(pid) };
}

/* 安全化槽位名：只允许中文/字母/数字/-/_，最长 40，防止路径穿越 */
function safeSlot(raw: string): string {
  const s = (raw || "").trim().replace(/[\\/:*?"<>|]/g, "_");
  const cut = Array.from(s).slice(0, 40).join("");
  return cut || "默认";
}

/* 槽位在磁盘上用 base64url 编码，避免中文/空格在 WebDAV 与 storage 上的兼容问题 */
function encKey(slot: string): string {
  return b64url(new TextEncoder().encode(slot));
}

function decKey(file: string): string {
  const base = file.replace(/\.zip$/i, "").replace(/-/g, "+").replace(/_/g, "/");
  const pad = base + "=".repeat((4 - (base.length % 4)) % 4);
  try {
    const bin = atob(pad);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return new TextDecoder().decode(bytes);
  } catch (_e) {
    return base;
  }
}

/* ============ 后端 A：坚果云 WebDAV ============ */
const BASIC = "Basic " + b64(new TextEncoder().encode(`${JGY_USER}:${JGY_PASS}`));

async function dav(
  method: string,
  pathOrUrl: string,
  opts: { body?: BodyInit | null; headers?: Record<string, string> } = {},
) {
  const url = pathOrUrl.startsWith("http") ? pathOrUrl : JGY_BASE + pathOrUrl.replace(/^\//, "");
  return await fetch(url, {
    method,
    headers: { "Authorization": BASIC, ...(opts.headers ?? {}) },
    body: opts.body ?? undefined,
  });
}

const PROPFIND_BODY = '<?xml version="1.0" encoding="utf-8"?>' +
  '<d:propfind xmlns:d="DAV:"><d:prop>' +
  "<d:getcontentlength/><d:getlastmodified/><d:resourcetype/>" +
  "</d:prop></d:propfind>";

async function ensureDir(pid: string) {
  // MKCOL 目录已存在会返回 405，忽略即可
  await dav("MKCOL", "").catch(() => null);
  await dav("MKCOL", `${pid}/`).catch(() => null);
}

async function davList(pid: string): Promise<Array<{ file: string; size: number; time: string }>> {
  const r = await dav("PROPFIND", `${pid}/`, {
    headers: { "Depth": "1", "Content-Type": "application/xml; charset=utf-8" },
    body: PROPFIND_BODY,
  });
  if (r.status === 404) return [];
  if (!r.ok) throw new Error("PROPFIND " + r.status);
  const xml = await r.text();
  const blocks = xml.split(/<(?:\w+:)?response\b/gi).slice(1);
  const out: Array<{ file: string; size: number; time: string }> = [];
  for (const b of blocks) {
    const href = (b.match(/<(?:\w+:)?href>([^<]+)</i) || [])[1] || "";
    if (!/\.zip$/i.test(href)) continue;
    const name = decodeURIComponent(href.split("/").filter(Boolean).pop() || "");
    if (!name) continue;
    const size = Number((b.match(/<(?:\w+:)?getcontentlength>(\d+)</i) || [])[1] || 0);
    const time = (b.match(/<(?:\w+:)?getlastmodified>([^<]+)</i) || [])[1] || "";
    out.push({ file: name, size, time });
  }
  return out;
}

/* ============ 后端 B：Supabase Storage（兜底，与旧版一致） ============ */
function pathOf(pid: string, slot: string): string {
  return `${pid}/${encKey(slot)}.zip`;
}

async function sbList(pid: string) {
  const r = await fetch(`${SUPABASE_URL}/storage/v1/object/list/${BUCKET}`, {
    method: "POST",
    headers: svcHeaders({ "Content-Type": "application/json" }),
    body: JSON.stringify({ prefix: `${pid}/`, limit: 100, offset: 0 }),
  });
  const arr = await r.json().catch(() => []);
  return (Array.isArray(arr) ? arr : []).filter((o: any) => o && o.name);
}

/* ============ 短时下载链接的签名 ============ */
async function signToken(pid: string, slot: string, exp: number): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(`${JGY_PASS}|${SERVICE_KEY}`),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${pid}|${slot}|${exp}`));
  return b64url(new Uint8Array(sig));
}

/* ============ 主入口 ============ */
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (!SUPABASE_URL || !SERVICE_KEY) return json({ ok: false, msg: "服务端未配置密钥" }, 500);

  const url = new URL(req.url);
  const action = (url.searchParams.get("action") || "").toLowerCase();
  const hdr = (k: string) => {
    const raw = req.headers.get(k) || "";
    try { return decodeURIComponent(raw); } catch (_e) { return raw; }
  };

  // ---- 下载正文（GET，凭签名，10 分钟有效）----
  if (req.method === "GET" && action === "file") {
    if (!USE_DAV) return json({ ok: false, msg: "未启用网盘后端" }, 400);
    const pid = url.searchParams.get("pid") || "";
    const slot = safeSlot(url.searchParams.get("slot") || "");
    const exp = Number(url.searchParams.get("exp") || 0);
    const sig = url.searchParams.get("sig") || "";
    if (!pid || !sig) return json({ ok: false, msg: "参数缺失" }, 400);
    if (!exp || Date.now() > exp) return json({ ok: false, msg: "链接已过期，重新拉一次" }, 410);
    const want = await signToken(pid, slot, exp);
    if (want !== sig) return json({ ok: false, msg: "链接签名不对" }, 403);
    const r = await dav("GET", `${pid}/${encKey(slot)}.zip`);
    if (r.status === 404) return json({ ok: false, msg: "云端没有这个存档" }, 404);
    if (!r.ok) return json({ ok: false, msg: "网盘读取失败：" + r.status }, 502);
    const buf = await r.arrayBuffer();
    return new Response(buf, {
      headers: { ...CORS, "Content-Type": "application/zip", "Content-Length": String(buf.byteLength) },
    });
  }

  if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);

  const name = hdr("x-player");
  const pwd = hdr("x-pwd");
  const auth = await verifyPlayer(name, pwd);
  if (!auth.ok) return json({ ok: false, msg: auth.msg }, 401);
  const pid = auth.pid!;

  // ---- 列表 + 用量 ----
  if (action === "list") {
    let items: any[] = [];
    let total = 0;
    try {
      if (USE_DAV) {
        const files = await davList(pid);
        items = files.map((f) => ({
          slot: decKey(f.file),
          file: f.file,
          size: f.size,
          updated_at: f.time,
        }));
        total = files.reduce((s, f) => s + f.size, 0);
      } else {
        const files = await sbList(pid);
        items = files.map((o: any) => {
          const size = Number(o?.metadata?.size ?? 0);
          total += size;
          return {
            slot: decKey(String(o.name)),
            file: o.name,
            size,
            updated_at: o.updated_at || o.created_at || o?.metadata?.lastModified || "",
          };
        });
      }
    } catch (e) {
      return json({ ok: false, msg: "列目录失败：" + String((e as Error).message || e).slice(0, 120) }, 502);
    }
    items.sort((a: any, b: any) => String(b.updated_at).localeCompare(String(a.updated_at)));
    return json({
      ok: true,
      items,
      count: items.length,
      total,
      backend: USE_DAV ? "jianguoyun" : "supabase",
      full: items.length >= MAX_FILES || total >= MAX_TOTAL,
      quota: { files: MAX_FILES, bytes: MAX_TOTAL },
    });
  }

  // ---- 上传（body 为 zip 原始字节） ----
  if (action === "upload") {
    const slot = safeSlot(hdr("x-slot"));
    const bytes = await req.arrayBuffer();
    if (!bytes || bytes.byteLength === 0) return json({ ok: false, msg: "内容是空的" }, 400);
    if (bytes.byteLength > MAX_BYTES) return json({ ok: false, msg: "超过 5MB，存档异常，先本地导出检查" }, 413);

    try {
      if (USE_DAV) {
        await ensureDir(pid);
        const before = await davList(pid);
        const target = `${encKey(slot)}.zip`;
        const isSame = before.some((f) => f.file === target);
        if (!isSame && before.length >= MAX_FILES) {
          return json({ ok: false, msg: `网盘里已经有 ${MAX_FILES} 份存档，先删一份再传` }, 409);
        }
        const totalBefore = before.reduce((s, f) => s + f.size, 0);
        if (!isSame && totalBefore + bytes.byteLength > MAX_TOTAL) {
          return json({ ok: false, msg: "网盘存档总量到 50MB 了，先删几份旧的" }, 409);
        }
        const r = await dav("PUT", `${pid}/${target}`, {
          headers: { "Content-Type": "application/zip" },
          body: new Blob([bytes], { type: "application/zip" }),
        });
        if (!r.ok) {
          const t = await r.text();
          return json({ ok: false, msg: "传到坚果云失败：" + (r.status + " " + t).slice(0, 120) }, 502);
        }
        const after = await davList(pid);
        const total = after.reduce((s, f) => s + f.size, 0);
        return json({
          ok: true,
          slot,
          size: bytes.byteLength,
          count: after.length,
          total,
          backend: "jianguoyun",
          full: after.length >= MAX_FILES || total >= MAX_TOTAL,
        });
      }

      const existing = await sbList(pid);
      const isSame = existing.some((o: any) => o.name === `${encKey(slot)}.zip`);
      if (!isSame && existing.length >= MAX_FILES) {
        return json({ ok: false, msg: `云端已满（${MAX_FILES} 个文件），先导出一份到本地再继续` }, 409);
      }
      const r = await fetch(`${SUPABASE_URL}/storage/v1/object/${BUCKET}/${pathOf(pid, slot)}`, {
        method: "POST",
        headers: svcHeaders({ "Content-Type": "application/zip", "x-upsert": "true", "cache-control": "max-age=0" }),
        body: bytes,
      });
      if (!r.ok) {
        const t = await r.text();
        return json({ ok: false, msg: "上传失败：" + t.slice(0, 120) }, 502);
      }
      const after = await sbList(pid);
      const total = after.reduce((s: number, o: any) => s + Number(o?.metadata?.size ?? 0), 0);
      return json({
        ok: true,
        slot,
        size: bytes.byteLength,
        count: after.length,
        total,
        backend: "supabase",
        full: after.length >= MAX_FILES || total >= MAX_TOTAL,
      });
    } catch (e) {
      return json({ ok: false, msg: "上传异常：" + String((e as Error).message || e).slice(0, 120) }, 502);
    }
  }

  // ---- 拉回：给一个 10 分钟有效的链接 ----
  if (action === "download") {
    const slot = safeSlot(hdr("x-slot"));

    if (USE_DAV) {
      const files = await davList(pid).catch(() => []);
      if (!files.some((f) => f.file === `${encKey(slot)}.zip`)) {
        return json({ ok: false, msg: "云端没有这个存档" }, 404);
      }
      const exp = Date.now() + 600000;
      const sig = await signToken(pid, slot, exp);
      const q = new URLSearchParams({ action: "file", pid, slot, exp: String(exp), sig });
      return json({
        ok: true,
        slot,
        backend: "jianguoyun",
        url: `${SUPABASE_URL}/functions/v1/cloud-save?${q.toString()}`,
        expires_in: 600,
      });
    }

    const r = await fetch(`${SUPABASE_URL}/storage/v1/object/sign/${BUCKET}/${pathOf(pid, slot)}`, {
      method: "POST",
      headers: svcHeaders({ "Content-Type": "application/json" }),
      body: JSON.stringify({ expiresIn: 600 }),
    });
    const data: any = await r.json().catch(() => null);
    if (!r.ok || !data || !data.signedURL) return json({ ok: false, msg: "云端没有这个存档" }, 404);
    return json({
      ok: true,
      slot,
      backend: "supabase",
      url: `${SUPABASE_URL}/storage/v1${data.signedURL}`,
      expires_in: 600,
    });
  }

  // ---- 删除（前端必须二次确认） ----
  if (action === "delete") {
    const slot = safeSlot(hdr("x-slot"));
    if (USE_DAV) {
      const r = await dav("DELETE", `${pid}/${encKey(slot)}.zip`).catch(() => null);
      if (!r || (r.status !== 404 && !r.ok)) return json({ ok: false, msg: "删除失败" }, 502);
      return json({ ok: true, slot, backend: "jianguoyun" });
    }
    const r = await fetch(`${SUPABASE_URL}/storage/v1/object/${BUCKET}/${pathOf(pid, slot)}`, {
      method: "DELETE",
      headers: svcHeaders(),
    });
    if (!r.ok) return json({ ok: false, msg: "删除失败" }, 502);
    return json({ ok: true, slot, backend: "supabase" });
  }

  return json({ ok: false, msg: "未知操作 action=" + action }, 400);
});
