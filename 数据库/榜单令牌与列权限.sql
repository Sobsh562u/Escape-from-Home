-- 排行榜加固：登录令牌 + 列权限收紧 + 读榜走视图
-- 用法：Supabase → SQL Editor → 整段粘贴执行（可重复执行，幂等）
-- 前置：本文件不删除任何旧函数，旧 submit_score_v2 保持可用，出问题可随时回滚到它

-- ───── 1) 令牌表 ─────
create table if not exists public.player_tokens (
  player_id  text primary key,
  token      text not null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '60 days'
);
revoke all on public.player_tokens from anon, authenticated;
grant select, insert, update, delete on public.player_tokens to service_role;

-- ───── 2) 登录时发令牌（其余逻辑与原来一致） ─────
create or replace function public.login_player(p_name text, p_password text)
returns json
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record; b json; v_token text;
begin
  select name, player_id, client_id into r
  from public.players
  where lower(name) = lower(btrim(p_name))
    and pass_hash = extensions.crypt(coalesce(p_password, ''), pass_hash);
  if r is null then
    perform pg_sleep(0.15);
    return json_build_object('ok', false, 'msg', '名字或密码不对');
  end if;
  b := public.ehq_ban_check(r.name, r.player_id);
  if (b->>'banned')::boolean then
    return json_build_object('ok', false, 'banned', true,
      'until', b->>'until_text',
      'msg', '账号已被封禁，到期：' || (b->>'until_text') ||
             case when coalesce(b->>'reason','') <> '' then '（' || (b->>'reason') || '）' else '' end);
  end if;
  v_token := encode(extensions.gen_random_bytes(24), 'hex');
  insert into public.player_tokens(player_id, token, created_at, expires_at)
  values (r.player_id, v_token, now(), now() + interval '60 days')
  on conflict (player_id) do update
     set token = excluded.token, created_at = now(), expires_at = now() + interval '60 days';
  update public.players set last_login_at = now() where player_id = r.player_id;
  return json_build_object('ok', true, 'name', r.name, 'player_id', r.player_id,
                           'client_id', r.client_id, 'token', v_token);
end $$;

-- ───── 3) 带令牌的新提交函数 v3（旧 v2 保留，前端自动优先用 v3） ─────
create or replace function public.submit_score_v3(
  p_run_id    uuid,
  p_name      text,
  p_client_id text,
  p_mode      text,
  p_ending    text,
  p_days      integer,
  p_stations  integer,
  p_money     integer,
  p_mod_code  text default '',
  p_token     text default ''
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

  -- 令牌校验：光知道 name + client_id 不算本人，必须是登录时拿到的令牌
  if not exists (select 1 from public.player_tokens
                  where player_id = v_pid and token = coalesce(p_token, '')
                    and expires_at > now()) then
    return jsonb_build_object('ok', false, 'reason', 'token_mismatch',
                              'msg', '登录状态失效，请重新登录后再提交');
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

grant execute on function public.submit_score_v3(uuid, text, text, text, text, integer, integer, integer, text, text)
  to anon, authenticated;

-- ───── 4) 读榜视图补 player_id 并重授权 ─────
drop view if exists public.leaderboard_all;
create view public.leaderboard_all as
select mode, name, player_id, days, stations, money, ending, mod_code, verified, suspicious, created_at
  from public.scores
 where deleted_at is null
 order by days desc, stations desc, created_at asc
 limit 50;
grant select on public.leaderboard_all to anon, authenticated;

-- ───── 5) 收紧 scores 表：匿名不能再读 client_id ─────
revoke select on public.scores from anon, authenticated;
grant select (id, mode, ending, days, stations, money, name, player_id, created_at, deleted_at, mod_code, verified, suspicious)
  on public.scores to anon, authenticated;

-- 说明：现存的 3 条老记录（作者/豆包/深度求索）的 client_id 已经被人读走过，
--      收紧列权限只能防以后的泄露；冒名提交这条路已经被 v3 的令牌校验堵死。
