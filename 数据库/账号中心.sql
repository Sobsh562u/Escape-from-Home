-- 账号中心：改密码 / 绑定邮箱
-- 全部校验放在 SECURITY DEFINER 函数里，前端只拿得到结果，拿不到 pass_hash

alter table public.players add column if not exists email text;

-- ① 账号信息（只回公开字段）
create or replace function public.account_info(p_name text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $$
declare r record;
begin
  select name, player_id, email, created_at into r
  from public.players where lower(name) = lower(btrim(coalesce(p_name,'')));
  if r.name is null then
    return jsonb_build_object('ok', false, 'msg', '没有这个账号');
  end if;
  return jsonb_build_object('ok', true, 'name', r.name, 'player_id', r.player_id,
    'email_masked', case when coalesce(r.email,'') = '' then '' else
      left(r.email, 2) || repeat('*', greatest(0, position('@' in r.email) - 3)) || substring(r.email from position('@' in r.email))
    end,
    'has_email', coalesce(r.email,'') <> '',
    'created_at', r.created_at);
end $$;

-- ② 改密码：两种验证方式
--    mode = 'password'   → secret 是原密码
--    mode = 'email_code' → secret 是发到已绑定邮箱的验证码（purpose='bind'）
create or replace function public.account_change_password(p_name text, p_mode text, p_secret text, p_new_password text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record; v_res jsonb;
begin
  if char_length(coalesce(p_new_password,'')) < 8 or char_length(p_new_password) > 32 then
    return jsonb_build_object('ok', false, 'msg', '新密码要 8 到 32 位');
  end if;
  if coalesce(p_new_password,'') = coalesce(p_secret,'') then
    return jsonb_build_object('ok', false, 'msg', '新密码不能和原来的相同');
  end if;

  select name, pass_hash, email into r
  from public.players where lower(name) = lower(btrim(coalesce(p_name,'')));

  if r.name is null then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'msg', '账号对不上');
  end if;

  if p_mode = 'password' then
    if coalesce(r.pass_hash,'') = '' or r.pass_hash <> extensions.crypt(coalesce(p_secret,''), r.pass_hash) then
      perform pg_sleep(0.2);
      return jsonb_build_object('ok', false, 'reason', 'wrong_password', 'msg', '原密码不对');
    end if;
  elsif p_mode = 'email_code' then
    if coalesce(r.email,'') = '' then
      return jsonb_build_object('ok', false, 'reason', 'no_email', 'msg', '这个账号还没绑邮箱，先用原密码改');
    end if;
    v_res := public.consume_email_code(r.email, btrim(coalesce(p_secret,'')), 'bind');
    if not coalesce((v_res->>'ok')::boolean, false) then
      return jsonb_build_object('ok', false, 'reason', v_res->>'reason', 'msg', coalesce(v_res->>'msg','验证码没通过'));
    end if;
  else
    return jsonb_build_object('ok', false, 'msg', '验证方式不对');
  end if;

  update public.players
     set pass_hash = extensions.crypt(p_new_password, extensions.gen_salt('bf'))
   where lower(name) = lower(r.name);

  return jsonb_build_object('ok', true, 'msg', '密码已改，下次用新密码登录');
end $$;

-- ③ 绑定 / 更换邮箱：必须同时有密码 + 新邮箱收到的验证码
create or replace function public.account_bind_email(p_name text, p_password text, p_new_email text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path to 'public', 'extensions'
as $$
declare r record; v_email text; v_res jsonb;
begin
  v_email := lower(btrim(coalesce(p_new_email,'')));

  select name, pass_hash into r
  from public.players where lower(name) = lower(btrim(coalesce(p_name,'')));

  if r.name is null then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'msg', '账号对不上');
  end if;

  if coalesce(r.pass_hash,'') = '' or r.pass_hash <> extensions.crypt(coalesce(p_password,''), r.pass_hash) then
    perform pg_sleep(0.2);
    return jsonb_build_object('ok', false, 'reason', 'wrong_password', 'msg', '密码不对');
  end if;

  if v_email !~ '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$' then
    return jsonb_build_object('ok', false, 'msg', '邮箱格式不对');
  end if;

  v_res := public.consume_email_code(v_email, btrim(coalesce(p_code,'')), 'bind');
  if not coalesce((v_res->>'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'reason', v_res->>'reason', 'msg', coalesce(v_res->>'msg','验证码没通过'));
  end if;

  update public.players set email = v_email where lower(name) = lower(r.name);

  return jsonb_build_object('ok', true, 'msg', '邮箱已绑定，以后可以用邮箱验证码改密码', 'email', v_email);
end $$;

grant execute on function public.account_info(text) to anon, authenticated;
grant execute on function public.account_change_password(text, text, text, text) to anon, authenticated;
grant execute on function public.account_bind_email(text, text, text, text) to anon, authenticated;
