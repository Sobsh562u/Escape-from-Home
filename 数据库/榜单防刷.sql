-- 逃家游戏 · 榜单防刷（在 Supabase 控制台 → SQL Editor 里执行）
-- 版本：2026-12-12
--
-- 解决什么：token 只能证明"这个请求带着谁的钥匙"，证明不了背后是人还是脚本。
-- 所以防线不放在"识别 AI"，放在"人类做不到的行为"上：
--   1) 开局发一次性局号，结算必须带，且只能用一次
--   2) 局号 30 分钟过期，串号、重放、伪造一律硬拒
--   3) 提交太快、数值离谱不进黑名单，只降级为"待核"，前端标灰
--
-- 2026-12-12 调整金币上限：原来统一 1000000，实际游戏内单局金币只有几十到几百，
-- 100 万等于没有限制。现改为 普通模式 2000 / 无尽 5000，贴近真实可达范围。
-- 旁路实现，不动现有 submit_score；先在测试库跑通再决定切换。

-- ───────── 1) scores 补两个标记列 ─────────
alter table public.scores
  add column if not exists verified   boolean not null default true,
  add column if not exists suspicious boolean not null default false;

comment on column public.scores.verified   is '是否通过防刷校验；老数据默认 true';
comment on column public.scores.suspicious is '是否待核，前端给这类成绩标灰';

-- ───────── 2) 局号表 ─────────
-- client_id 与 submit_score_log 口径一致，是前端本来就持有的设备标识
create table if not exists public.score_runs (
  run_id     uuid primary key default gen_random_uuid(),
  client_id  text        not null,
  player_id  text,
  mode       text        not null default '',
  seed       integer     not null,
  started_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '30 minutes',
  used       boolean     not null default false,
  used_at    timestamptz
);
create index if not exists score_runs_client_idx  on public.score_runs (client_id, started_at desc);
create index if not exists score_runs_cleanup_idx on public.score_runs (expires_at);

-- ───────── 3) 各难度上限 ─────────
-- 只挡"明显不可能"的数值，宁可放宽：误伤真人比漏放刷子更亏。
-- 想改数值直接 update 这张表，不用改函数。
create table if not exists public.score_caps (
  mode      text primary key,
  max_days   integer not null,
  max_stations integer not null,
  max_money  integer not null
);

insert into public.score_caps (mode, max_days, max_stations, max_money) values
  ('endless', 20000, 20000, 5000),
  ('original', 400,  400,   2000),
  ('reverse',  400,  400,   2000),
  ('hard',     400,  400,   2000),
  ('extreme',  400,  400,   2000),
  ('escape',   400,  400,   2000),
  ('school',   400,  400,   2000),
  ('phone',    400,  400,   2000),
  ('blackout', 400,  400,   2000),
  ('summer',   400,  400,   2000),
  ('newyear',  400,  400,   2000),
  ('winter',   400,  400,   2000),
  ('checkup',  400,  400,   2000)
on conflict (mode) do update set max_days = excluded.max_days,
                                max_stations = excluded.max_stations,
                                max_money = excluded.max_money;

-- ───────── 4) 开局 ─────────
create or replace function public.start_run(p_client_id text, p_mode text default 'endless')
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare v_run public.score_runs; v_pid text;
begin
  if length(coalesce(p_client_id, '')) < 8 then
    return jsonb_build_object('ok', false, 'reason', 'bad_client');
  end if;

  select player_id into v_pid from public.players where client_id = p_client_id limit 1;

  -- 同一设备只留一个未用局号，堵住"连开十个局号并发提交"
  update public.score_runs set used = true, used_at = now()
   where client_id = p_client_id and used = false;

  insert into public.score_runs (client_id, player_id, mode, seed)
  values (p_client_id, v_pid, left(coalesce(p_mode, 'endless'), 20), (random() * 2000000000)::integer)
  returning * into v_run;

  return jsonb_build_object('ok', true, 'run_id', v_run.run_id,
                            'seed', v_run.seed, 'expires_at', v_run.expires_at);
end $fn$;

grant execute on function public.start_run(text, text) to anon, authenticated;

-- ───────── 5) 提分（v2） ─────────
-- 校验顺序：局号存在 → 归属 → 用过没 → 过期没 → 难度一致 → 数值上限 → 提交间隔
-- 前五项失败硬拒（局号是伪造/重放，没有讨论价值）
-- 后两项失败照收，但 verified=false、suspicious=true
create or replace function public.submit_score_v2(
  p_run_id    uuid,
  p_name      text,
  p_client_id text,
  p_mode      text,
  p_ending    text,
  p_days      integer,
  p_stations  integer,
  p_money     integer,
  p_mod_code  text default ''
) returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_run public.score_runs;
  v_cap public.score_caps;
  v_pid text;
  v_best record;
  v_recent int;
  v_day int;
  v_raw_days int := p_days;
  v_raw_stations int := p_stations;
  v_raw_money int := p_money;
  v_reasons text[] := '{}';
  v_ok boolean := true;
begin
  -- 整段包一层异常兜底：任何意料之外的错都转成 ok:false，绝不给前端抛 500。
  begin
  -- 身份：和现有 submit_score 一致，靠 name + client_id 换 player_id
  select player_id into v_pid from public.players
   where name = p_name and client_id = p_client_id;
  if v_pid is null then
    return jsonb_build_object('ok', false, 'reason', 'account_mismatch', 'msg', '账号对不上，请重新登录');
  end if;

  select * into v_run from public.score_runs where run_id = p_run_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'run_not_found');
  end if;
  if v_run.client_id <> p_client_id then
    return jsonb_build_object('ok', false, 'reason', 'run_owner_mismatch');
  end if;
  if v_run.used then
    return jsonb_build_object('ok', false, 'reason', 'run_already_used');
  end if;
  if v_run.expires_at < now() then
    return jsonb_build_object('ok', false, 'reason', 'run_expired');
  end if;
  if coalesce(v_run.mode, '') <> coalesce(p_mode, '') then
    return jsonb_build_object('ok', false, 'reason', 'mode_mismatch');
  end if;

  -- 这一局用掉了，不管后面判定成什么
  update public.score_runs set used = true, used_at = now() where run_id = p_run_id;

  -- 数值上限：先看原始值有没有越界，再按现有规则夹紧
  select * into v_cap from public.score_caps where mode = p_mode;
  if not found then
    -- 难度名对不上就不做上限判定，交给最后一次 clamp；宁可放过也不 500
    v_cap.max_days := 20000; v_cap.max_stations := 20000; v_cap.max_money := 2000;
  end if;
  if v_raw_days is null or v_raw_days < 0 or v_raw_days > v_cap.max_days then
    v_ok := false; v_reasons := array_append(v_reasons, 'days_out_of_range');
  end if;
  if v_raw_stations is null or v_raw_stations < 0 or v_raw_stations > v_cap.max_stations then
    v_ok := false; v_reasons := array_append(v_reasons, 'stations_out_of_range');
  end if;
  if v_raw_money is null or v_raw_money < 0 or v_raw_money > v_cap.max_money then
    v_ok := false; v_reasons := array_append(v_reasons, 'money_out_of_range');
  end if;

  p_days     := greatest(0, least(coalesce(p_days, 0), 20000));
  p_stations := greatest(0, least(coalesce(p_stations, 0), 20000));
  p_money    := greatest(0, least(coalesce(p_money, 0), v_cap.max_money));

  -- 提交节奏用 score_submit_log 判断（scores 会被"只留最好"删行，时间戳不可靠）
  delete from public.score_submit_log where created_at < now() - interval '2 days';
  select count(*) into v_recent from public.score_submit_log
   where client_id = p_client_id and created_at > now() - interval '1 minute';
  if v_recent >= 1 then
    v_ok := false; v_reasons := array_append(v_reasons, 'too_fast');
  end if;

  select count(*) into v_day from public.score_submit_log
   where client_id = p_client_id and created_at > now() - interval '1 day';
  if v_day >= 20 then
    v_ok := false; v_reasons := array_append(v_reasons, 'daily_limit');
  end if;

  insert into public.score_submit_log(client_id) values (p_client_id);

  -- 和现有逻辑一致：只留最好的一局，没超过就什么也不写
  select id, days, stations into v_best from public.scores
   where player_id = v_pid and deleted_at is null
   order by days desc, stations desc limit 1;
  if v_best.id is not null and (v_best.days > p_days
      or (v_best.days = p_days and v_best.stations > p_stations)) then
    return jsonb_build_object('ok', true, 'updated', false, 'best_days', v_best.days,
                              'best_stations', v_best.stations, 'verified', v_ok,
                              'reasons', to_jsonb(v_reasons));
  end if;

  delete from public.scores where player_id = v_pid and deleted_at is null;
  insert into public.scores (mode, ending, days, stations, money, name, client_id,
                             player_id, mod_code, verified, suspicious)
  values (left(coalesce(p_mode, 'endless'), 20), left(coalesce(p_ending, 'died'), 20),
          p_days, p_stations, p_money, p_name, p_client_id, v_pid,
          coalesce(p_mod_code, ''), v_ok, not v_ok);

  return jsonb_build_object('ok', true, 'updated', true, 'days', p_days,
                            'stations', p_stations, 'verified', v_ok,
                            'suspicious', not v_ok, 'reasons', to_jsonb(v_reasons));

  exception when others then
    -- 记一笔，方便你去库里查是哪个值把函数炸了
    raise warning 'submit_score_v2 failed: % (run=%, client=%)', sqlerrm, p_run_id, p_client_id;
    return jsonb_build_object(
      'ok', false,
      'reason', 'server_error',
      'msg', '这局成绩没记上，是服务器的问题，不是你操作错了'
    );
  end;
end $fn$;

grant execute on function public.submit_score_v2(uuid, text, text, text, text, integer, integer, integer, text)
  to anon, authenticated;

-- ───────── 6) 两张榜 ─────────
-- 已验证榜：只放干净的，排行榜默认读这张
create or replace view public.leaderboard_verified as
select mode, name, days, stations, money, ending, mod_code, created_at
  from public.scores
 where verified = true and deleted_at is null
 order by days desc, stations desc, created_at asc
 limit 50;

-- 全部榜：含待核，前端把 suspicious 的标灰并显示"待核"
create or replace view public.leaderboard_all as
select mode, name, days, stations, money, ending, mod_code, verified, suspicious, created_at
  from public.scores
 where deleted_at is null
 order by days desc, stations desc, created_at asc
 limit 50;

grant select on public.leaderboard_verified, public.leaderboard_all to anon, authenticated;

-- ───────── 7) 清理过期局号 ─────────
-- 建议每天跑一次：select public.purge_score_runs();
create or replace function public.purge_score_runs()
returns integer
language sql
security definer
set search_path to 'public'
as $fn$
  with gone as (
    delete from public.score_runs where expires_at < now() - interval '1 day' returning 1
  )
  select count(*)::integer from gone;
$fn$;
