-- 账号信息里补上 GitHub 绑定状态（账号中心要显示"已绑 / 未绑"）
create or replace function public.account_info(p_name text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare r record;
begin
  select name, player_id, email, created_at, github_uid, github_login into r
  from public.players where lower(name) = lower(btrim(coalesce(p_name,'')));

  if r.name is null then
    return jsonb_build_object('ok', false, 'msg', '没有这个账号');
  end if;

  return jsonb_build_object('ok', true, 'name', r.name, 'player_id', r.player_id,
    'email_masked', case when coalesce(r.email,'') = '' then '' else
      left(r.email, 2) || repeat('*', greatest(0, position('@' in r.email) - 3)) || substring(r.email from position('@' in r.email))
    end,
    'has_email', coalesce(r.email,'') <> '',
    'has_github', coalesce(r.github_uid,'') <> '',
    'github_login', coalesce(r.github_login,''),
    'created_at', r.created_at);
end $$;

grant execute on function public.account_info(text) to anon, authenticated;
