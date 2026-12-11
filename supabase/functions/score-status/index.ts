// Supabase Edge Function: score-status
// 作用：按 player_id 查成绩，用状态码表达三种情况
//   200 = 成绩还在（正常）
//   404 = 从来没提交过成绩
//   410 = 曾经有，但已被作者永久删除（Gone）
// 部署：SUPABASE_ACCESS_TOKEN=sbp_xxx supabase functions deploy score-status --project-ref spvouajdnckiyihhccux --no-verify-jwt

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
};

function send(status: number, body: unknown) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json; charset=utf-8" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });

  let pid = "";
  if (req.method === "GET") {
    pid = new URL(req.url).searchParams.get("player_id") ?? "";
  } else if (req.method === "POST") {
    const body = await req.json().catch(() => ({} as Record<string, unknown>));
    pid = String((body as Record<string, unknown>).player_id ?? "");
  } else {
    return send(405, { ok: false, msg: "只接受 GET / POST" });
  }

  pid = pid.trim();
  if (!pid) {
    return send(400, { ok: false, msg: "缺少 player_id" });
  }

  const url = `${SUPABASE_URL}/rest/v1/scores?player_id=eq.${encodeURIComponent(pid)}`
    + `&select=name,days,stations,money,mode,ending,created_at,deleted_at&limit=20`;

  const res = await fetch(url, {
    headers: { apikey: SERVICE_KEY, Authorization: `Bearer ${SERVICE_KEY}` },
  });
  if (!res.ok) return send(500, { ok: false, msg: "数据库查询失败" });

  const rows: Array<Record<string, unknown>> = await res.json();

  const alive = rows.filter((x) => !x.deleted_at);
  const gone = rows.filter((x) => x.deleted_at);

  if (alive.length > 0) {
    return send(200, { ok: true, status: "alive", score: alive[0] });
  }

  if (gone.length > 0) {
    return send(410, {
      ok: false,
      status: "gone",
      msg: "这份成绩已被作者永久删除，不会恢复",
      removed_at: gone[0].deleted_at,
    });
  }

  return send(404, { ok: false, status: "missing", msg: "没有这个玩家的上榜成绩" });
});
