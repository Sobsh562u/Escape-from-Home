// 逃家 · 云存档客户端（对接已有的 Edge Function cloud-save）
// 后端不需要新建：supabase/functions/cloud-save 已经部署，路径 {pid}/{slot}.zip，5MB/20 个/50MB。
// 这里只负责把网页的存档 zip 发过去、把签名链接拿回来。

const FN = 'https://spvouajdnckiyihhccux.supabase.co/functions/v1/cloud-save';
const APKEY = window.SUPABASE_ANON_KEY || window.__SUPABASE_KEY__ || '';

function headers(player, pwd, slot) {
  const h = {
    'content-type': 'application/zip',
    apikey: APKEY,
    'x-player': encodeURIComponent(player || ''),
    'x-pwd': encodeURIComponent(pwd || ''),
  };
  if (slot) h['x-slot'] = encodeURIComponent(slot);
  return h;
}

async function call(action, player, pwd, { slot, body } = {}) {
  const r = await fetch(`${FN}?action=${action}`, {
    method: 'POST',
    headers: headers(player, pwd, slot),
    body,
  });
  let j = null;
  try { j = await r.json(); } catch (_e) { j = { ok: false, msg: '服务端返回异常 ' + r.status }; }
  if (!j) j = { ok: false, msg: '空响应' };
  return j;
}

/** 列表 + 用量：返回 { ok, items:[{slot,size,updated_at}], count, total, full } */
export function listSaves(player, pwd) {
  return call('list', player, pwd);
}

/** 上传：file 是 zip 的 Blob/File，slot 是存档名（如“原始版”） */
export function uploadSave(player, pwd, slot, file) {
  return call('upload', player, pwd, { slot, body: file });
}

/** 拉回：返回 { ok, url }，url 是 10 分钟有效的签名链接 */
export function downloadSave(player, pwd, slot) {
  return call('download', player, pwd, { slot });
}

/** 删除：调用前必须二次确认 */
export function deleteSave(player, pwd, slot) {
  return call('delete', player, pwd, { slot });
}

/** 上传一个 zip 并直接在浏览器里触发下载（“从云端拉回”按钮直接用这个） */
export async function pullToBrowser(player, pwd, slot) {
  const r = await downloadSave(player, pwd, slot);
  if (!r.ok) return r;
  const a = document.createElement('a');
  a.href = r.url;
  a.download = slot + '.zip';
  a.rel = 'noopener';
  document.body.appendChild(a);
  a.click();
  a.remove();
  return { ok: true, slot, expires_in: r.expires_in };
}

/** 云端满了就照文档说的办：不拦，提示先导出到本地 */
export function tidelHint(usage) {
  if (!usage || !usage.full) return '';
  return '云端已满（20 个文件 / 50MB），先导出一份到本地再继续';
}
