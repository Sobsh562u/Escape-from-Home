-- 发码限流改到 Supabase（Cloudflare KV 免费额度每天只有 1000 次写入，机器人会被写爆）
-- 2026-12-20
-- 背景：worker/index.js 里 quota() 每发一枚码就往 KV 写两次（d:uid:day 和 idx），
--       群里人多时半天就把 1000 次/天写完，Cloudflare 开始发“已用 50%”的邮件。
-- 现方案：计数落到 Postgres，用一条原子 upsert 完成，Worker 只读一次 RPC。

-- ---------------------------------------------------------------
-- 1. 计数表：每人每天一行
-- ---------------------------------------------------------------
create table if not exists public.code_quota (
  uid  bigint not null,
  day  date   not null default ((now() at time zone 'Asia/Shanghai')::date),
  n    int    not null default 0,
  updated_at timestamptz not null default now(),
  primary key (uid, day)
);

alter table public.code_quota enable row level security;
revoke all on table public.code_quota from anon, authenticated;

-- ---------------------------------------------------------------
-- 2. 原子取一次额度：没超就 +1，超了就不动
--    返回 { ok, left, used, limit }
-- ---------------------------------------------------------------
create or replace function public.code_take(p_uid bigint, p_limit int default 2)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_day date := (now() at time zone 'Asia/Shanghai')::date;
  v_n   int;
begin
  insert into public.code_quota as q (uid, day, n)
  values (p_uid, v_day, 1)
  on conflict (uid, day) do update
    set n = q.n + 1, updated_at = now()
    where q.n < p_limit
  returning q.n into v_n;

  if v_n is null then        -- 走到这里说明已经到上限，没加
    select n into v_n from public.code_quota where uid = p_uid and day = v_day;
    return jsonb_build_object('ok', false, 'left', 0, 'used', coalesce(v_n, 0), 'limit', p_limit);
  end if;

  return jsonb_build_object('ok', true, 'left', greatest(p_limit - v_n, 0), 'used', v_n, 'limit', p_limit);
end
$fn$;

revoke all on function public.code_take(bigint, int) from anon, authenticated;
grant execute on function public.code_take(bigint, int) to service_role;

-- ---------------------------------------------------------------
-- 3. 顺手清 30 天前的计数（可选，定时或手跑都行）
-- ---------------------------------------------------------------
create or replace function public.code_quota_cleanup()
returns int
language sql
security definer
set search_path to 'public'
as $fn$
  with d as (
    delete from public.code_quota
     where day < ((now() at time zone 'Asia/Shanghai')::date - 30)
    returning 1
  )
  select count(*)::int from d;
$fn$;

revoke all on function public.code_quota_cleanup() from anon, authenticated;
grant execute on function public.code_quota_cleanup() to service_role;

-- ---------------------------------------------------------------
-- 4. 自检
-- ---------------------------------------------------------------
-- select public.code_take(123456789, 2);   -- 第一次 {ok:true,left:1}
-- select public.code_take(123456789, 2);   -- 第二次 {ok:true,left:0}
-- select public.code_take(123456789, 2);   -- 第三次 {ok:false,left:0}
