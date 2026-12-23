-- 20261223140000_bot_policy.sql
-- 机器人 / 自动化访问：登记表 + 判定 + 申请 + 审批 + 撤销
-- 在 Supabase SQL Editor 整段跑一次。不碰现有任何表的权限。

create table if not exists public.api_rate_limit (
  ip text not null, day date not null default current_date,
  scope text not null default 'default', cnt int not null default 0,
  primary key (ip, day, scope)
);
alter table public.api_rate_limit enable row level security;
revoke all on public.api_rate_limit from anon, authenticated;

create or replace function public.ehq_rate_hit(p_key text, p_scope text, p_limit int)
returns boolean language plpgsql security definer set search_path = public as $$
declare c int;
begin
  insert into public.api_rate_limit(ip, day, scope, cnt)
  values (md5(coalesce(p_key, '')), current_date, p_scope, 1)
  on conflict (ip, day, scope) do update set cnt = api_rate_limit.cnt + 1
  returning cnt into c;
  return c > p_limit;
end $$;
revoke all on function public.ehq_rate_hit(text, text, int) from public;
grant execute on function public.ehq_rate_hit(text, text, int) to anon, authenticated;

create table if not exists public.bot_apps (
  id bigserial primary key,
  name text not null,
  ua text not null,
  contact text default '',
  purpose text default '',
  status text not null default 'pending',
  note text default '',
  created_at timestamptz not null default now(),
  decided_at timestamptz
);
alter table public.bot_apps enable row level security;
revoke all on public.bot_apps from anon, authenticated;

create table if not exists public.bot_ua_rules (
  id bigserial primary key,
  ua text not null unique,
  app_id bigint,
  note text default '',
  created_at timestamptz not null default now()
);
alter table public.bot_ua_rules enable row level security;
revoke all on public.bot_ua_rules from anon, authenticated;

create or replace function public.ua_check(p_ua text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v text := coalesce(p_ua, '');
begin
  if length(v) = 0 then
    return jsonb_build_object('verdict', 'bot', 'authorized', false, 'say', '没有 User-Agent，按未授权自动化处理');
  end if;
  if exists (select 1 from public.bot_ua_rules where ua = v) then
    return jsonb_build_object('verdict', 'authorized', 'authorized', true, 'say', '已登记：适用必要条款，可选条款豁免');
  end if;
  if v ~* '(curl|wget|python|perl|ruby|java|go-http|okhttp|node-fetch|axios|scrapy|spider|crawl|bot|headless|phantom|slurp|httpclient|postman)' then
    return jsonb_build_object('verdict', 'bot', 'authorized', false, 'say', '未登记的自动化：适用全部可选条款，可到机器人申请页登记');
  end if;
  return jsonb_build_object('verdict', 'human', 'authorized', true, 'say', '正常访问');
end $$;
revoke all on function public.ua_check(text) from public;
grant execute on function public.ua_check(text) to anon, authenticated;

create or replace function public.bot_apply(p_name text, p_ua text, p_contact text default '', p_purpose text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_ua   text := btrim(coalesce(p_ua, ''));
  v_id   bigint;
begin
  if length(v_name) = 0 then return jsonb_build_object('ok', false, 'msg', '程序名不能空'); end if;
  if length(v_name) > 40 then return jsonb_build_object('ok', false, 'msg', '程序名最多 40 字'); end if;
  if length(v_ua) < 4 or length(v_ua) > 300 then
    return jsonb_build_object('ok', false, 'msg', 'User-Agent 要 4～300 字符');
  end if;
  if exists (select 1 from public.bot_ua_rules where ua = v_ua) then
    return jsonb_build_object('ok', false, 'msg', '这个 UA 已经在白名单里了');
  end if;
  if exists (select 1 from public.bot_apps where ua = v_ua and status = 'pending') then
    return jsonb_build_object('ok', false, 'msg', '这个 UA 已有待审申请，等审批');
  end if;
  if public.ehq_rate_hit(v_ua, 'bot-apply', 3) then
    return jsonb_build_object('ok', false, 'msg', '同一 UA 今天申请到上限了（3 次）');
  end if;

  insert into public.bot_apps(name, ua, contact, purpose)
  values (v_name, v_ua, coalesce(p_contact, ''), coalesce(p_purpose, ''))
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id, 'msg', '已提交，待审批');
exception when others then
  return jsonb_build_object('ok', false, 'msg', SQLERRM);
end $$;
revoke all on function public.bot_apply(text, text, text, text) from public;
grant execute on function public.bot_apply(text, text, text, text) to anon, authenticated;

create or replace function public.ehq_admin_bot_list(p_key text, p_status text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  if not coalesce(public.ehq_admin_ok(p_key), false) then
    return jsonb_build_object('ok', false, 'msg', '口令不对');
  end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.id desc), '[]'::jsonb) into r
    from (select * from public.bot_apps
           where (p_status = '' or status = p_status)
           order by id desc limit 100) x;
  return jsonb_build_object('ok', true, 'rows', r);
end $$;
revoke all on function public.ehq_admin_bot_list(text, text) from public;
grant execute on function public.ehq_admin_bot_list(text, text) to anon, authenticated;

create or replace function public.ehq_admin_bot_decide(p_key text, p_id bigint, p_approve boolean, p_note text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_ua text;
begin
  if not coalesce(public.ehq_admin_ok(p_key), false) then
    return jsonb_build_object('ok', false, 'msg', '口令不对');
  end if;
  select ua into v_ua from public.bot_apps where id = p_id;
  if v_ua is null then return jsonb_build_object('ok', false, 'msg', '没有这个申请'); end if;

  if p_approve then
    update public.bot_apps set status = 'approved', note = coalesce(p_note, ''), decided_at = now() where id = p_id;
    insert into public.bot_ua_rules(ua, app_id, note)
    values (v_ua, p_id, coalesce(p_note, ''))
    on conflict (ua) do nothing;
    return jsonb_build_object('ok', true, 'msg', '已通过，UA 进白名单');
  else
    update public.bot_apps set status = 'rejected', note = coalesce(p_note, ''), decided_at = now() where id = p_id;
    return jsonb_build_object('ok', true, 'msg', '已驳回');
  end if;
end $$;
revoke all on function public.ehq_admin_bot_decide(text, bigint, boolean, text) from public;
grant execute on function public.ehq_admin_bot_decide(text, bigint, boolean, text) to anon, authenticated;

create or replace function public.ehq_admin_bot_revoke(p_key text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_ua text;
begin
  if not coalesce(public.ehq_admin_ok(p_key), false) then
    return jsonb_build_object('ok', false, 'msg', '口令不对');
  end if;
  select ua into v_ua from public.bot_apps where id = p_id;
  if v_ua is null then return jsonb_build_object('ok', false, 'msg', '没有这个申请'); end if;
  delete from public.bot_ua_rules where ua = v_ua;
  update public.bot_apps set status = 'revoked', decided_at = now() where id = p_id;
  return jsonb_build_object('ok', true, 'msg', '已撤销，豁免取消');
end $$;
revoke all on function public.ehq_admin_bot_revoke(text, bigint) from public;
grant execute on function public.ehq_admin_bot_revoke(text, bigint) to anon, authenticated;

-- 7) 默认授权：本站创建与维护用的 agent（作者已授权，视为已登记）
insert into public.bot_apps(name, ua, status, purpose, note, decided_at)
select '逃家站点构建 agent', 'EscapeAgent-Doubao/1.0', 'approved', '创建与维护本网站', '作者默认授权', now()
where not exists (select 1 from public.bot_apps where ua = 'EscapeAgent-Doubao/1.0');

insert into public.bot_ua_rules(ua, note)
values ('EscapeAgent-Doubao/1.0', '作者默认授权的站点构建 agent')
on conflict (ua) do nothing;
