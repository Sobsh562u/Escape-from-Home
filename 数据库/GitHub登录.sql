-- GitHub 免密登录（第三方登录，唯一免费可行的一条）
alter table public.players add column if not exists github_uid text;
alter table public.players add column if not exists github_login text;
create unique index if not exists players_gh_uid_uniq on public.players (github_uid) where github_uid is not null;

-- ① 用 GitHub 用户 id 查是否已绑定
create or replace function public.account_gh_lookup(p_uid text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare r record;
begin
  if coalesce(btrim(p_uid),'') = '' then
    return jsonb_build_object('ok', false, 'msg', '缺少 GitHub 标识');
  end if;

  select name, player_id, github_login, email into r
  from public.players where github_uid = btrim(p_uid);

  if r.name is null then
    return jsonb_build_object('ok', true, 'bound', false);
  end if;

  update public.players set last_login_at = now() where player_id = r.player_id;

  return jsonb_build_object('ok', true, 'bound', true,
    'name', r.name, 'player_id', r.player_id, 'github_login', r.github_login);
end $$;

-- ② 新玩家：GitHub 身份 + 邮箱验证码 + 自选游戏名 → 建号并绑定
create or replace function public.account_gh_bind(p_uid text, p_login text, p_name text, p_email text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record; v_name text; v_res jsonb; v_pid text;
begin
  v_name := btrim(coalesce(p_name,''));
  if char_length(v_name) < 1 or char_length(v_name) > 4
     or v_name <> regexp_replace(v_name, '\s', '', 'g') then
    return jsonb_build_object('ok', false, 'reason', 'bad_name', 'msg', '游戏名要 1 到 4 个字，不能带空格');
  end if;

  if coalesce(btrim(p_uid),'') = '' then
    return jsonb_build_object('ok', false, 'msg', '缺少 GitHub 标识');
  end if;

  if exists(select 1 from public.players where github_uid = btrim(p_uid)) then
    return jsonb_build_object('ok', false, 'reason', 'already_bound', 'msg', '这个 GitHub 已经绑过账号了，直接登录就行');
  end if;

  if exists(select 1 from public.players where lower(name) = lower(v_name)) then
    return jsonb_build_object('ok', false, 'reason', 'name_taken', 'msg', '这个名字已经有人用了，换一个');
  end if;

  if exists(select 1 from public.players where lower(coalesce(email,'')) = lower(btrim(coalesce(p_email,'')))) then
    return jsonb_build_object('ok', false, 'reason', 'email_used', 'msg', '这个邮箱已经绑过别的账号了');
  end if;

  -- 邮箱验证码必须真的来自这个邮箱（consume 会核验 + 用掉）
  v_res := public.consume_email_code(btrim(coalesce(p_email,'')), btrim(coalesce(p_code,'')), 'ghbind');
  if not coalesce((v_res->>'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'reason', 'bad_code',
      'msg', coalesce(v_res->>'msg', '验证码不对'));
  end if;

  -- 建号：随机密码，玩家以后走 GitHub 免密，也可以自己另设密码
  v_res := public.register_player(v_name, encode(extensions.gen_random_bytes(12), 'hex'));
  if not coalesce((v_res->>'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'msg', coalesce(v_res->>'msg', '建号失败'));
  end if;
  v_pid := v_res->>'player_id';

  update public.players
     set github_uid = btrim(p_uid),
         github_login = btrim(coalesce(p_login,'')),
         email = lower(btrim(coalesce(p_email,''))),
         last_login_at = now()
   where player_id = v_pid;

  return jsonb_build_object('ok', true, 'name', v_name, 'player_id', v_pid,
    'msg', 'GitHub 绑定好了，以后一键登录');
end $$;

-- ③ 已有账号绑定 GitHub（密码确认）
create or replace function public.account_gh_link(p_name text, p_password text, p_uid text, p_login text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record;
begin
  if coalesce(btrim(p_uid),'') = '' then
    return jsonb_build_object('ok', false, 'msg', '缺少 GitHub 标识');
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

  if exists(select 1 from public.players where github_uid = btrim(p_uid) and player_id <> r.player_id) then
    return jsonb_build_object('ok', false, 'reason', 'gh_used', 'msg', '这个 GitHub 已经绑了别的账号');
  end if;

  update public.players
     set github_uid = btrim(p_uid), github_login = btrim(coalesce(p_login,''))
   where player_id = r.player_id;

  return jsonb_build_object('ok', true, 'msg', 'GitHub 绑上了，以后可以一键登录');
end $$;

-- ④ 解除绑定（密码确认）
create or replace function public.account_gh_unlink(p_name text, p_password text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record;
begin
  select name, player_id, pass_hash, github_uid into r
  from public.players where lower(name) = lower(btrim(coalesce(p_name,'')));

  if r.name is null then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'msg', '账号对不上');
  end if;
  if coalesce(r.pass_hash,'') = '' or r.pass_hash <> extensions.crypt(coalesce(p_password,''), r.pass_hash) then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'reason', 'wrong_password', 'msg', '密码不对');
  end if;
  if coalesce(r.github_uid,'') = '' then
    return jsonb_build_object('ok', false, 'msg', '这个账号本来就没绑 GitHub');
  end if;

  update public.players set github_uid = null, github_login = null where player_id = r.player_id;
  return jsonb_build_object('ok', true, 'msg', 'GitHub 解绑了');
end $$;

grant execute on function public.account_gh_lookup(text) to anon, authenticated;
grant execute on function public.account_gh_bind(text, text, text, text, text) to anon, authenticated;
grant execute on function public.account_gh_link(text, text, text, text) to anon, authenticated;
grant execute on function public.account_gh_unlink(text, text) to anon, authenticated;
