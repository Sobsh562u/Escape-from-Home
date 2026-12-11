-- 账号中心扩充：成绩统计 / 改名 / 注销 / 最近登录
alter table public.players add column if not exists last_login_at timestamptz;

-- 登录时记一笔最近登录时间（其余逻辑与原函数一致）
create or replace function public.login_player(p_name text, p_password text)
returns json
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record; b json;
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
  update public.players set last_login_at = now() where player_id = r.player_id;
  return json_build_object('ok', true, 'name', r.name, 'player_id', r.player_id, 'client_id', r.client_id);
end $$;

-- ① 成绩统计：最好成绩、榜上排名、上榜条数
create or replace function public.account_stats(p_name text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare r record; v_best record; v_rank int; v_total int; v_rows int; v_modes int;
begin
  select name, player_id, created_at, last_login_at, email into r
  from public.players where lower(name) = lower(btrim(coalesce(p_name,'')));

  if r.name is null then
    return jsonb_build_object('ok', false, 'msg', '没有这个账号');
  end if;

  select days, stations, money, mode, ending into v_best
  from public.scores
  where player_id = r.player_id and deleted_at is null
  order by days desc, stations desc limit 1;

  select count(*) into v_rows from public.scores
  where player_id = r.player_id and deleted_at is null;

  select count(distinct player_id) into v_total from public.scores
  where deleted_at is null;

  select count(distinct mode) into v_modes from public.scores
  where player_id = r.player_id and deleted_at is null;

  if v_best.days is not null then
    select 1 + count(*) into v_rank from public.scores
    where deleted_at is null
      and (days > v_best.days or (days = v_best.days and stations > v_best.stations));
  end if;

  return jsonb_build_object(
    'ok', true,
    'name', r.name,
    'player_id', r.player_id,
    'created_at', r.created_at,
    'last_login_at', r.last_login_at,
    'has_email', coalesce(r.email,'') <> '',
    'best_days', v_best.days,
    'best_stations', v_best.stations,
    'best_money', v_best.money,
    'best_mode', v_best.mode,
    'best_ending', v_best.ending,
    'rank', v_rank,
    'board_players', v_total,
    'my_rows', coalesce(v_rows, 0),
    'my_modes', coalesce(v_modes, 0)
  );
end $$;

-- ② 改名（密码校验 + 重名检查 + 同步榜单里的名字）
create or replace function public.account_rename(p_name text, p_password text, p_new_name text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record; v_new text;
begin
  v_new := btrim(coalesce(p_new_name,''));
  if char_length(v_new) < 2 or char_length(v_new) > 12 or v_new <> regexp_replace(v_new, '\s', '', 'g') then
    return jsonb_build_object('ok', false, 'msg', '新名字要 2 到 12 个字，不能带空格');
  end if;

  select name, player_id, pass_hash into r
  from public.players where lower(name) = lower(btrim(coalesce(p_name,'')));

  if r.name is null then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'msg', '账号对不上');
  end if;
  if coalesce(r.pass_hash,'') = '' or r.pass_hash <> extensions.crypt(coalesce(p_password,''), r.pass_hash) then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'reason', 'wrong_password', 'msg', '密码不对');
  end if;

  if exists(select 1 from public.players where lower(name) = lower(v_new) and player_id <> r.player_id) then
    return jsonb_build_object('ok', false, 'reason', 'name_taken', 'msg', '这个名字已经有人用了');
  end if;

  update public.players set name = v_new where player_id = r.player_id;
  update public.scores set name = v_new where player_id = r.player_id;

  return jsonb_build_object('ok', true, 'msg', '名字改好了', 'name', v_new);
end $$;

-- ③ 注销账号（密码 + 输入「注销」两个确认，成绩一并清掉）
create or replace function public.account_delete(p_name text, p_password text, p_confirm text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record;
begin
  if btrim(coalesce(p_confirm,'')) <> '注销' then
    return jsonb_build_object('ok', false, 'msg', '确认词不对，要原样输入「注销」两个字');
  end if;

  select name, player_id, pass_hash into r
  from public.players where lower(name) = lower(btrim(coalesce(p_name,'')));

  if r.name is null then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'msg', '账号对不上');
  end if;
  if coalesce(r.pass_hash,'') = '' or r.pass_hash <> extensions.crypt(coalesce(p_password,''), r.pass_hash) then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'reason', 'wrong_password', 'msg', '密码不对');
  end if;

  delete from public.scores where player_id = r.player_id;
  delete from public.players where player_id = r.player_id;

  return jsonb_build_object('ok', true, 'msg', '账号和成绩都删掉了');
end $$;

grant execute on function public.account_stats(text) to anon, authenticated;
grant execute on function public.account_rename(text, text, text) to anon, authenticated;
grant execute on function public.account_delete(text, text, text) to anon, authenticated;
