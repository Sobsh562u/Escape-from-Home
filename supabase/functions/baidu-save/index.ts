// Supabase Edge Function: baidu-save
// 百度网盘云存档后端：授权 / 续期 / 列目录 / 上传 / 拉回 / 删除
// 部署：supabase functions deploy baidu-save --project-ref spvouajdnckiyihhccux
// 环境变量（supabase secrets set）：
//   BAIDU_APPID / BAIDU_APPKEY / BAIDU_SECRET
//   BAIDU_REDIRECT = https://<项目>.supabase.co/functions/v1/baidu-save?action=callback
//   BAIDU_DIR      = /apps/逃家云存档   （不填就用这个默认值）
// 前置：数据库/百度云存档.sql 已跑过（baidu_tokens / baidu_oauth_state）
// 零依赖：不引任何外部库，MD5 自己算（Deno 没有内置 MD5，百度 block_list 又必须给）

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const APPID = Deno.env.get("BAIDU_APPID") ?? "";
const APPKEY = Deno.env.get("BAIDU_APPKEY") ?? "";
const SECRET = Deno.env.get("BAIDU_SECRET") ?? "";
const REDIRECT = Deno.env.get("BAIDU_REDIRECT") ?? "";
const DIR = Deno.env.get("BAIDU_DIR") ?? "/apps/逃家云存档";

const OAUTH = "https://openapi.baidu.com/oauth/2.0";
const XPAN = "https://pan.baidu.com/rest/2.0/xpan";
const MAX_BYTES = 5242880;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-player, x-pwd, x-slot",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

const svc = (extra: Record<string, string> = {}) => ({
  apikey: SERVICE_KEY,
  Authorization: `Bearer ${SERVICE_KEY}`,
  ...extra,
});

/* ---------------- MD5（仅用于百度分片 block_list） ---------------- */
const S = [7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
           5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
           4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
           6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21];
const K = new Uint32Array(64);
for (let i = 0; i < 64; i++) K[i] = Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296);

function md5Hex(input: Uint8Array): string {
  const len = input.length;
  const bitLen = len * 8;
  const total = ((len + 8) >> 6) * 64 + 64;
  const buf = new Uint8Array(total);
  buf.set(input);
  buf[len] = 0x80;
  const dv = new DataView(buf.buffer);
  dv.setUint32(total - 8, bitLen >>> 0, true);
  dv.setUint32(total - 4, Math.floor(bitLen / 4294967296), true);

  let a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;
  for (let off = 0; off < total; off += 64) {
    const M = new Uint32Array(16);
    for (let j = 0; j < 16; j++) M[j] = dv.getUint32(off + j * 4, true);
    let A = a0, B = b0, C = c0, D = d0;
    for (let i = 0; i < 64; i++) {
      let F: number, g: number;
      if (i < 16) { F = (B & C) | (~B & D); g = i; }
      else if (i < 32) { F = (D & B) | (~D & C); g = (5 * i + 1) % 16; }
      else if (i < 48) { F = B ^ C ^ D; g = (3 * i + 5) % 16; }
      else { F = C ^ (B | ~D); g = (7 * i) % 16; }
      F = (F + A + K[i] + M[g]) >>> 0;
      A = D; D = C; C = B;
      B = (B + ((F << S[i]) | (F >>> (32 - S[i])))) >>> 0;
    }
    a0 = (a0 + A) >>> 0; b0 = (b0 + B) >>> 0; c0 = (c0 + C) >>> 0; d0 = (d0 + D) >>> 0;
  }
  const out = new DataView(new ArrayBuffer(16));
  out.setUint32(0, a0, true); out.setUint32(4, b0, true);
  out.setUint32(8, c0, true); out.setUint32(12, d0, true);
  let hex = "";
  for (let i = 0; i < 16; i++) hex += out.getUint8(i).toString(16).padStart(2, "0");
  return hex;
}

/* ---------------- 玩家校验（同 cloud-save） ---------------- */
async function verifyPlayer(name: string, pwd: string) {
  if (!name || !pwd) return { ok: false, msg: "缺少用户名或口令" };
  const r = await fetch(`${SUPABASE_URL}/rest/v1/rpc/login_player`, {
    method: "POST",
    headers: svc({ "Content-Type": "application/json" }),
    body: JSON.stringify({ p_name: name, p_password: pwd }),
  });
  const text = await r.text();
  let d: any = null;
  try { d = JSON.parse(text); } catch { return { ok: false, msg: "服务端返回异常" }; }
  if (d?.ok === false) return { ok: false, msg: d?.msg || "用户名或口令不对" };
  const pid = d?.pid ?? d?.player_id ?? d?.id;
  if (!pid) return { ok: false, msg: "登录成功但拿不到玩家 ID" };
  return { ok: true, pid: String(pid) };
}

/* ---------------- token 存取 / 续期 ---------------- */
async function getToken(pid: string) {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/baidu_tokens?pid=eq.${encodeURIComponent(pid)}&select=*`, {
    headers: svc(),
  });
  const arr = await r.json().catch(() => []);
  const row = Array.isArray(arr) ? arr[0] : null;
  if (!row) return null;
  if (new Date(row.expires_at).getTime() - 60_000 > Date.now()) return row;

  const body = new URLSearchParams({
    grant_type: "refresh_token",
    refresh_token: row.refresh_token || "",
    client_id: APPKEY,
    client_secret: SECRET,
  });
  const t = await fetch(`${OAUTH}/token`, { method: "POST", body }).then((x) => x.json()).catch(() => null);
  if (!t?.access_token) return null;

  const next = {
    pid,
    access_token: t.access_token,
    refresh_token: t.refresh_token || row.refresh_token,
    expires_at: new Date(Date.now() + (t.expires_in || 2592000) * 1000).toISOString(),
    scope: t.scope || row.scope,
    dir: row.dir || DIR,
    updated_at: new Date().toISOString(),
  };
  await fetch(`${SUPABASE_URL}/rest/v1/baidu_tokens`, {
    method: "POST",
    headers: svc({ "Content-Type": "application/json", Prefer: "resolution=merge-duplicates" }),
    body: JSON.stringify([next]),
  });
  return next;
}

async function saveToken(pid: string, t: any) {
  const row = {
    pid,
    access_token: t.access_token,
    refresh_token: t.refresh_token || null,
    expires_at: new Date(Date.now() + (t.expires_in || 2592000) * 1000).toISOString(),
    scope: t.scope || null,
    dir: DIR,
    updated_at: new Date().toISOString(),
  };
  await fetch(`${SUPABASE_URL}/rest/v1/baidu_tokens`, {
    method: "POST",
    headers: svc({ "Content-Type": "application/json", Prefer: "resolution=merge-duplicates" }),
    body: JSON.stringify([row]),
  });
  return row;
}

/* ---------------- 百度文件操作 ---------------- */
function safeSlot(raw: string) {
  const s = (raw || "").trim().replace(/[\\/:*?"<>|]/g, "_");
  return Array.from(s).slice(0, 40).join("") || "默认";
}

async function ensureDir(token: string) {
  await fetch(`${XPAN}/file?method=create&access_token=${token}`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ path: DIR, isdir: "1", rtype: "3" }),
  }).catch(() => null);
}

async function listSaves(token: string) {
  const r = await fetch(
    `${XPAN}/file?method=list&dir=${encodeURIComponent(DIR)}&access_token=${token}&limit=200&order=time`,
  );
  const d = await r.json().catch(() => null);
  if (!d) throw new Error("百度返回异常");
  if (d.errno === -7 || d.errno === -9) throw new Error("百度授权失效，请重新授权");
  if (d.errno === 0 || d.errno === undefined) {
    const items = (d.list || [])
      .filter((f: any) => !f.isdir)
      .map((f: any) => ({
        slot: String(f.server_filename).replace(/\.zip$/i, ""),
        file: f.server_filename,
        size: f.size,
        updated_at: new Date((f.server_mtime || 0) * 1000).toISOString(),
        fs_id: f.fs_id,
      }));
    return { ok: true, items, count: items.length, dir: DIR };
  }
  // errno=2 表示目录不存在，当成空
  if (d.errno === 2) return { ok: true, items: [], count: 0, dir: DIR };
  throw new Error("百度列目录失败 errno=" + d.errno);
}

async function uploadSave(token: string, slot: string, bytes: Uint8Array) {
  const path = `${DIR}/${slot}.zip`;
  const md5 = md5Hex(bytes);
  const size = bytes.length;

  const pre = await fetch(`${XPAN}/file?method=precreate&access_token=${token}`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      path, size: String(size), isdir: "0", autoinit: "1", rtype: "3",
      block_list: JSON.stringify([md5]),
    }),
  }).then((r) => r.json());
  if (pre.errno !== 0) throw new Error("precreate 失败 errno=" + pre.errno);

  const fd = new FormData();
  fd.append("file", new Blob([bytes], { type: "application/octet-stream" }), "blob");
  const up = await fetch(
    `https://d.pcs.baidu.com/rest/2.0/pcs/superfile2?method=upload&access_token=${token}` +
      `&type=tmpfile&path=${encodeURIComponent(path)}&uploadid=${encodeURIComponent(pre.uploadid)}&partseq=0`,
    { method: "POST", body: fd },
  ).then((r) => r.json()).catch(() => null);
  if (up?.error_code) throw new Error("分片上传失败 " + up.error_code);

  const cr = await fetch(`${XPAN}/file?method=create&access_token=${token}`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      path, size: String(size), isdir: "0", rtype: "3",
      block_list: JSON.stringify([md5]), uploadid: pre.uploadid,
    }),
  }).then((r) => r.json());
  if (cr.errno !== 0) throw new Error("create 失败 errno=" + cr.errno);
  return { ok: true, slot, size, fs_id: cr.fs_id, path };
}

async function downloadSave(token: string, slot: string) {
  const list = await listSaves(token);
  const hit = (list.items as any[]).find((f) => f.slot === slot);
  if (!hit) throw new Error("云端没有这个存档");

  const meta = await fetch(
    `${XPAN}/multimedia?method=filemetas&fsids=[${hit.fs_id}]&dlink=1&access_token=${token}`,
  ).then((r) => r.json());
  const item = (meta.list || [])[0];
  if (!item?.dlink) throw new Error("拿不到下载直链");
  const r = await fetch(item.dlink + "&access_token=" + token);
  if (!r.ok) throw new Error("下载失败 " + r.status);
  return new Response(r.body, {
    headers: { ...CORS, "Content-Type": "application/zip", "x-slot": encodeURIComponent(slot) },
  });
}

async function deleteSave(token: string, slot: string) {
  const r = await fetch(`${XPAN}/file?method=filemanager&opera=delete&access_token=${token}`, {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ async: "0", filelist: JSON.stringify([{ path: `${DIR}/${slot}.zip` }]) }),
  }).then((x) => x.json()).catch(() => null);
  if (!r || (r.errno !== 0 && r.errno !== 12)) throw new Error("删除失败");
  return { ok: true, slot };
}

/* ---------------- 入口 ---------------- */
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (!SUPABASE_URL || !SERVICE_KEY) return json({ ok: false, msg: "服务端未配置密钥" }, 500);
  if (!APPID || !APPKEY || !SECRET) return json({ ok: false, msg: "百度环境变量未配置" }, 500);

  const url = new URL(req.url);
  const action = (url.searchParams.get("action") || "").toLowerCase();

  // ---- 百度授权回调（浏览器直接 GET 过来，没有登录态，靠 state 认人） ----
  if (action === "callback") {
    const code = url.searchParams.get("code") || "";
    const state = url.searchParams.get("state") || "";
    if (!code || !state) return new Response("授权被取消或参数缺失", { status: 400 });

    const st = await fetch(
      `${SUPABASE_URL}/rest/v1/baidu_oauth_state?state=eq.${encodeURIComponent(state)}&select=pid`,
      { headers: svc() },
    ).then((r) => r.json()).catch(() => []);
    const pid = Array.isArray(st) ? st[0]?.pid : null;
    if (!pid) return new Response("state 已过期，回游戏重新点授权", { status: 400 });

    const body = new URLSearchParams({
      grant_type: "authorization_code",
      code,
      client_id: APPKEY,
      client_secret: SECRET,
      redirect_uri: REDIRECT,
    });
    const t = await fetch(`${OAUTH}/token`, { method: "POST", body }).then((r) => r.json()).catch(() => null);
    if (!t?.access_token) return new Response("换取 token 失败：" + JSON.stringify(t), { status: 400 });

    await saveToken(pid, t);
    await ensureDir(t.access_token);
    await fetch(`${SUPABASE_URL}/rest/v1/baidu_oauth_state?state=eq.${encodeURIComponent(state)}`, {
      method: "DELETE", headers: svc(),
    }).catch(() => null);

    return new Response(
      `<!doctype html><meta charset="utf-8"><title>授权成功</title>` +
        `<body style="font:16px/1.7 system-ui;padding:48px;text-align:center">` +
        `<h2>百度网盘授权成功</h2><p>存档会写到你网盘的 <code>${DIR}</code> 目录。</p>` +
        `<p>可以关掉这一页，回游戏刷新。</p></body>`,
      { headers: { "Content-Type": "text/html; charset=utf-8" } },
    );
  }

  if (req.method !== "POST") return json({ ok: false, msg: "只接受 POST" }, 405);

  const hdr = (k: string) => {
    const raw = req.headers.get(k) || "";
    try { return decodeURIComponent(raw); } catch { return raw; }
  };
  const name = hdr("x-player");
  const pwd = hdr("x-pwd");
  const slot = safeSlot(hdr("x-slot"));

  const auth = await verifyPlayer(name, pwd);
  if (!auth.ok) return json({ ok: false, msg: auth.msg }, 401);
  const pid = auth.pid!;

  // ---- 拿授权地址（前端 location.href 过去） ----
  if (action === "url") {
    const state = crypto.randomUUID().replace(/-/g, "");
    await fetch(`${SUPABASE_URL}/rest/v1/baidu_oauth_state`, {
      method: "POST",
      headers: svc({ "Content-Type": "application/json" }),
      body: JSON.stringify([{ state, pid }]),
    });
    const u = `${OAUTH}/authorize?response_type=code` +
      `&client_id=${encodeURIComponent(APPKEY)}` +
      `&redirect_uri=${encodeURIComponent(REDIRECT)}` +
      `&scope=basic,netdisk&device_id=${encodeURIComponent(APPID)}` +
      `&state=${state}`;
    return json({ ok: true, url: u, dir: DIR });
  }

  // ---- 其余操作都要已有 token（到期自动续） ----
  const tok = await getToken(pid);
  if (!tok) return json({ ok: false, code: "need_auth", msg: "还没授权百度网盘" }, 401);
  const token = tok.access_token;

  try {
    if (action === "status") {
      return json({ ok: true, dir: tok.dir || DIR, expires_at: tok.expires_at });
    }
    if (action === "list") return json(await listSaves(token));

    if (action === "upload") {
      const bytes = new Uint8Array(await req.arrayBuffer());
      if (!bytes.length) return json({ ok: false, msg: "内容是空的" }, 400);
      if (bytes.length > MAX_BYTES) return json({ ok: false, msg: "超过 5MB，先本地导出检查" }, 413);
      return json(await uploadSave(token, slot, bytes));
    }

    if (action === "download") return await downloadSave(token, slot);
    if (action === "delete") return json(await deleteSave(token, slot));

    return json({ ok: false, msg: "未知操作 action=" + action }, 400);
  } catch (e) {
    const msg = (e as Error)?.message || String(e);
    const needAuth = msg.indexOf("授权失效") >= 0;
    return json({ ok: false, code: needAuth ? "need_auth" : "error", msg }, needAuth ? 401 : 502);
  }
});
