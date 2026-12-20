// 逃家 · 云存档客户端
// 两个后端都属于同一套账号（玩家名 + 口令），不碰任何密钥：
//   官方  cloud-save  —— Supabase 私有 bucket，5MB / 20 个 / 50MB
//   百度  baidu-save  —— 写玩家自己的网盘 /apps/逃家云存档，单文件 5MB

const BASE = 'https://spvouajdnckiyihhccux.supabase.co/functions/v1';
const FN = BASE + '/cloud-save';
const BD = BASE + '/baidu-save';
const APKEY = window.SUPABASE_ANON_KEY || window.__SUPABASE_KEY__ || '';

function headers(player, pwd, slot, zip = true) {
  const h = {
    'content-type': zip ? 'application/zip' : 'application/json',
    apikey: APKEY,
    'x-player': encodeURIComponent(player || ''),
    'x-pwd': encodeURIComponent(pwd || ''),
  };
  if (slot) h['x-slot'] = encodeURIComponent(slot);
  return h;
}

async function call(fn, action, player, pwd, { slot, body, zip } = {}) {
  const r = await fetch(`${fn}?action=${action}`, {
    method: 'POST',
    headers: headers(player, pwd, slot, zip),
    body,
  });
  // 拉回时后端直接回 zip 字节，不绕 JSON
  const ct = r.headers.get('content-type') || '';
  if (ct.indexOf('application/zip') >= 0) return r;

  let j = null;
  try { j = await r.json(); } catch (_e) { j = { ok: false, msg: '服务端返回异常 ' + r.status }; }
  return j || { ok: false, msg: '空响应' };
}

const saveBlob = (blob, filename) => {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = filename;
  a.rel = 'noopener';
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(a.href), 3000);
};

/* ================= 官方（Supabase） ================= */
export const official = {
  id: 'official',
  name: '官方云存档',
  list: (p, w) => call(FN, 'list', p, w),
  upload: (p, w, slot, zipBlob) => call(FN, 'upload', p, w, { slot, body: zipBlob }),
  download: (p, w, slot) => call(FN, 'download', p, w, { slot }),
  remove: (p, w, slot) => call(FN, 'delete', p, w, { slot }),
  async pull(p, w, slot) {
    const r = await call(FN, 'download', p, w, { slot });
    if (!r || !r.ok) return r;
    saveBlob(await fetch(r.url).then((x) => x.blob()), slot + '.zip');
    return { ok: true, slot, via: 'signed-url' };
  },
};

/* ================= 百度网盘 ================= */
export const baidu = {
  id: 'baidu',
  name: '百度网盘',
  /** 拿授权地址，前端 location.href = r.url */
  authUrl: (p, w) => call(BD, 'url', p, w, { zip: false }),
  status: (p, w) => call(BD, 'status', p, w, { zip: false }),
  list: (p, w) => call(BD, 'list', p, w, { zip: false }),
  upload: (p, w, slot, zipBlob) => call(BD, 'upload', p, w, { slot, body: zipBlob }),
  remove: (p, w, slot) => call(BD, 'delete', p, w, { slot, zip: false }),
  /** 后端把字节直接回给浏览器，不经过百度直链 */
  async pull(p, w, slot) {
    const r = await call(BD, 'download', p, w, { slot });
    if (!(r instanceof Response)) return r;
    if (!r.ok) return { ok: false, msg: '拉回失败 ' + r.status };
    saveBlob(await r.blob(), slot + '.zip');
    return { ok: true, slot, via: 'stream' };
  },
  /** 一步到位：没授权先去授权，回来再刷新 */
  async ensureAuth(p, w) {
    const s = await call(BD, 'status', p, w, { zip: false });
    if (s && s.ok) return { ok: true };
    const a = await call(BD, 'url', p, w, { zip: false });
    if (!a || !a.ok) return a;
    location.href = a.url;
    return { ok: false, redirected: true };
  },
};

/* ================= 兼容旧调用（默认官方） ================= */
export const listSaves = (p, w) => official.list(p, w);
export const uploadSave = (p, w, slot, file) => official.upload(p, w, slot, file);
export const downloadSave = (p, w, slot) => official.download(p, w, slot);
export const deleteSave = (p, w, slot) => official.remove(p, w, slot);
export const pullToBrowser = (p, w, slot) => official.pull(p, w, slot);

/** 云端满了按文档说的办：不拦，提示先导出一份到本地 */
export function tidelHint(usage) {
  if (!usage || !usage.full) return '';
  const q = usage.quota || {};
  return `云端已满（${usage.count}/${q.files || 20} 个，${Math.round((usage.total || 0) / 1048576)}MB），先导出一份到本地再继续`;
}
