-- GitHub 登录时，用 GitHub 主邮箱去认已有的游戏账号（同一邮箱 = 同一个人）
-- 认到了就把 GitHub 身份挂上去，之后一键登录
create or replace function public.account_gh_claim(p_email text, p_uid text, p_login text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare r record; v_email text;
begin
  v_email := lower(btrim(coalesce(p_email,'')));
  if v_email = '' or coalesce(btrim(p_uid),'') = '' then
    return jsonb_build_object('ok', false, 'msg', '缺少邮箱或 GitHub 标识');
  end if;

  select name, player_id, github_uid into r
  from public.players
  where lower(coalesce(email,'')) = v_email
  limit 1;

  if r.name is null then
    return jsonb_build_object('ok', false, 'reason', 'no_account', 'msg', '这个邮箱还没有对应账号');
  end if;

  -- 这个 GitHub 已经挂在别的账号上，不能抢
  if exists(select 1 from public.players where github_uid = btrim(p_uid) and player_id <> r.player_id) then
    return jsonb_build_object('ok', false, 'reason', 'gh_used', 'msg', '这个 GitHub 已经绑在别的账号上');
  end if;

  -- 该账号已绑了另一个 GitHub，不允许悄悄换
  if coalesce(r.github_uid,'') <> '' and r.github_uid <> btrim(p_uid) then
    return jsonb_build_object('ok', false, 'reason', 'other_gh', 'msg', '这个账号绑的是另一个 GitHub 账号');
  end if;

  if coalesce(r.github_uid,'') = '' then
    update public.players
       set github_uid = btrim(p_uid), github_login = btrim(coalesce(p_login,''))
     where player_id = r.player_id;
  end if;

  update public.players set last_login_at = now() where player_id = r.player_id;

  return jsonb_build_object('ok', true, 'name', r.name, 'player_id', r.player_id,
    'msg', '邮箱对上了，直接进');
end $$;

-- 只允许服务端（gh-login 用 service_role）调用：它已用 GitHub 令牌证明了调用者确实控制这个 GitHub 账号，
-- 前端直接调就等于"知道邮箱就能抢号"，所以收回公开权限
revoke execute on function public.account_gh_claim(text, text, text) from public, anon, authenticated;
grant execute on function public.account_gh_claim(text, text, text) to service_role;
