// Supabase Edge Function: cloud-save
// 云存档后端：手动上传 / 列表 / 拉回（短时签名 URL）/ 删除
// 部署：supabase functions deploy cloud-save --project-ref spvouajdnckiyihhccux
// 依赖：库里有 storage bucket `saves`（数据库/云存档_部署.sql 里那条 insert）
// 鉴权：账号是自建口令 RPC（login_player），没有 auth.uid()，
//       所以由本函数用 service_role 验口令后直接读写 storage，不给前端任何高权限 key。
// 约定：路径 {pid}/{slot}.zip，单文件 ≤5MB，每人 ≤20 个文件 / ≤50MB（超了只提示，不拦删）

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const BUCKET = "saves";
const MAX_BYTES = 5242880;
const MAX_FILES = 20;
const MAX_TOTAL = 52428800;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-player, x-pwd, x-slot",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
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

/* 用 service_role 校验玩家口令，成功返回 pid */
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

/* storage 的 key 只吃 ASCII（中文路径直接 400 InvalidKey），
   所以槽位名在磁盘上用 base64url 编码，读回来再解码，玩家看到的仍是"原始版"这类名字 */
function encKey(slot: string): string {
  const bytes = new TextEncoder().encode(slot);
  let bin = "";
  bytes.forEach((b) => (bin += String.fromCharCode(b)));
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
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
    return base; // 老文件或非编码名，原样返回
  }
}

/* 对象路径：{pid}/{base64url(slot)}.zip */
function pathOf(pid: string, slot: string): string {
  return `${pid}/${encKey(slot)}.zip`;
}

async function listFiles(pid: string) {
  const r = await fetch(`${SUPABASE_URL}/storage/v1/object/list/${BUCKET}`, {
    method: "POST",
    headers: svcHeaders({ "Content-Type": "application/json" }),
    body: JSON.stringify({ prefix: `${pid}/`, limit: 100, offset: 0 }),
  });
  const arr = await r.json().catch(() => []);
  return (Array.isArray(arr) ? arr : []).filter((o: any) => o && o.name);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);
  if (!SUPABASE_URL || !SERVICE_KEY) return json({ ok: false, msg: "服务端未配置密钥" }, 500);

  const url = new URL(req.url);
  const action = (url.searchParams.get("action") || "").toLowerCase();
  // 中文用户名不能直接进 header（非法字节），前端统一 encodeURIComponent 后再传
  const hdr = (k: string) => {
    const raw = req.headers.get(k) || "";
    try { return decodeURIComponent(raw); } catch (_e) { return raw; }
  };
  const name = hdr("x-player");
  const pwd = hdr("x-pwd");

  const auth = await verifyPlayer(name, pwd);
  if (!auth.ok) return json({ ok: false, msg: auth.msg }, 401);
  const pid = auth.pid!;

  // ---- 列表 + 用量 ----
  if (action === "list") {
    const files = await listFiles(pid);
    let total = 0;
    const items = files.map((o: any) => {
      const size = Number(o?.metadata?.size ?? 0);
      total += size;
      return {
        slot: decKey(String(o.name)),
        file: o.name,
        size,
        updated_at: o.updated_at || o.created_at || o?.metadata?.lastModified || "",
      };
    }).sort((a: any, b: any) => String(b.updated_at).localeCompare(String(a.updated_at)));
    return json({
      ok: true,
      items,
      count: items.length,
      total: total,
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

    const existing = await listFiles(pid);
    const isSame = existing.some((o: any) => o.name === `${encKey(slot)}.zip`);
    if (!isSame && existing.length >= MAX_FILES) {
      return json({ ok: false, msg: "云端已满（20 个文件），先导出一份到本地再继续" }, 409);
    }

    const path = pathOf(pid, slot);
    const r = await fetch(`${SUPABASE_URL}/storage/v1/object/${BUCKET}/${path}`, {
      method: "POST",
      headers: svcHeaders({ "Content-Type": "application/zip", "x-upsert": "true", "cache-control": "max-age=0" }),
      body: bytes,
    });
    if (!r.ok) {
      const t = await r.text();
      return json({ ok: false, msg: "上传失败：" + t.slice(0, 120) }, 502);
    }
    const after = await listFiles(pid);
    const total = after.reduce((s: number, o: any) => s + Number(o?.metadata?.size ?? 0), 0);
    return json({
      ok: true,
      slot,
      size: bytes.byteLength,
      count: after.length,
      total,
      full: after.length >= MAX_FILES || total >= MAX_TOTAL,
    });
  }

  // ---- 拉回：签一个 10 分钟有效的下载链接 ----
  if (action === "download") {
    const slot = safeSlot(hdr("x-slot"));
    const path = pathOf(pid, slot);
    const r = await fetch(`${SUPABASE_URL}/storage/v1/object/sign/${BUCKET}/${path}`, {
      method: "POST",
      headers: svcHeaders({ "Content-Type": "application/json" }),
      body: JSON.stringify({ expiresIn: 600 }),
    });
    const data: any = await r.json().catch(() => null);
    if (!r.ok || !data || !data.signedURL) return json({ ok: false, msg: "云端没有这个存档" }, 404);
    return json({ ok: true, slot, url: `${SUPABASE_URL}/storage/v1${data.signedURL}`, expires_in: 600 });
  }

  // ---- 删除（前端必须二次确认） ----
  if (action === "delete") {
    const slot = safeSlot(hdr("x-slot"));
    const r = await fetch(`${SUPABASE_URL}/storage/v1/object/${BUCKET}/${pathOf(pid, slot)}`, {
      method: "DELETE",
      headers: svcHeaders(),
    });
    if (!r.ok) return json({ ok: false, msg: "删除失败" }, 502);
    return json({ ok: true, slot });
  }

  return json({ ok: false, msg: "未知操作 action=" + action }, 400);
});
