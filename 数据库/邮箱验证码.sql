-- 邮箱验证码：注册/发言/上传前的轻量验证
-- 思路：码只在数据库里，发信由 Edge Function 负责（数据库发不了邮件）

create table if not exists public.email_codes (
  id         bigserial primary key,
  email      text not null,
  code       text not null,
  purpose    text not null default 'register',
  expires_at timestamptz not null default now() + interval '10 minutes',
  used       boolean not null default false,
  tries      int not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists email_codes_email_idx on public.email_codes (lower(email), created_at desc);

-- 只允许服务端（Edge Function 的 service_role）调用，前端拿不到
revoke all on public.email_codes from anon, authenticated;

-- 发码：频控 + 失效旧码，返回 {ok, code} 给 Edge Function 去发信
create or replace function public.issue_email_code(p_email text, p_purpose text default 'register')
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  v_code  text;
  v_recent int;
  v_today  int;
begin
  if v_email !~ '^[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}$' then
    return jsonb_build_object('ok', false, 'reason', 'bad_email', 'msg', '邮箱格式不对');
  end if;

  select count(*) into v_recent from public.email_codes
   where email = v_email and created_at > now() - interval '60 seconds';
  if v_recent >= 1 then
    return jsonb_build_object('ok', false, 'reason', 'too_fast', 'msg', '一分钟内只能发一次');
  end if;

  select count(*) into v_today from public.email_codes
   where email = v_email and created_at > now() - interval '1 day';
  if v_today >= 10 then
    return jsonb_build_object('ok', false, 'reason', 'daily_limit', 'msg', '今天这个邮箱发得太多了');
  end if;

  -- 作废该邮箱未用的旧码
  update public.email_codes set used = true where email = v_email and used = false;

  v_code := lpad((floor(random() * 1000000))::int::text, 6, '0');
  insert into public.email_codes (email, code, purpose) values (v_email, v_code, left(coalesce(p_purpose,'register'), 20));

  return jsonb_build_object('ok', true, 'code', v_code, 'email', v_email);
exception when others then
  return jsonb_build_object('ok', false, 'reason', 'server_error', 'msg', sqlerrm);
end $fn$;

-- 验码：通过就把这条码标成已用，错误次数上限 5
create or replace function public.consume_email_code(p_email text, p_code text, p_purpose text default 'register')
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  v_row public.email_codes;
begin
  select * into v_row from public.email_codes
   where email = v_email and used = false and purpose = coalesce(p_purpose, 'register')
   order by created_at desc limit 1;

  if not found then
    return jsonb_build_object('ok', false, 'reason', 'no_code', 'msg', '没有可用的验证码，请重新发送');
  end if;
  if v_row.expires_at < now() then
    return jsonb_build_object('ok', false, 'reason', 'expired', 'msg', '验证码已过期，请重新发送');
  end if;
  if v_row.tries >= 5 then
    return jsonb_build_object('ok', false, 'reason', 'too_many_tries', 'msg', '试错太多次，请重新发送');
  end if;
  if trim(coalesce(p_code, '')) <> v_row.code then
    update public.email_codes set tries = tries + 1 where id = v_row.id;
    return jsonb_build_object('ok', false, 'reason', 'wrong_code', 'msg', '验证码不对');
  end if;

  update public.email_codes set used = true where id = v_row.id;
  return jsonb_build_object('ok', true, 'email', v_email);
exception when others then
  return jsonb_build_object('ok', false, 'reason', 'server_error', 'msg', sqlerrm);
end $fn$;

-- 清理：两天前的码删掉
create or replace function public.purge_email_codes()
returns int language plpgsql security definer set search_path to 'public'
as $fn$
declare n int;
begin
  delete from public.email_codes where created_at < now() - interval '2 days' returning 1 into n;
  return coalesce(n, 0);
end $fn$;

grant execute on function public.issue_email_code(text, text) to service_role;
grant execute on function public.consume_email_code(text, text, text) to anon, authenticated, service_role;
