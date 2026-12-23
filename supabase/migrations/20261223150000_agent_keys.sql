-- 20261223150000_agent_keys.sql
-- 已登记 agent 的身份 + 密钥校验（密钥只在后端存哈希，对不上直接 403）
-- 在 Supabase SQL Editor 整段跑一次。

create extension if not exists pgcrypto with schema extensions;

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
  name text not null, ua text not null,
  contact text default '', purpose text default '',
  status text not null default 'pending', note text default '',
  created_at timestamptz not null default now(), decided_at timestamptz
);
alter table public.bot_apps enable row level security;
revoke all on public.bot_apps from anon, authenticated;

create table if not exists public.bot_ua_rules (
  id bigserial primary key, ua text not null unique,
  app_id bigint, note text default '',
  created_at timestamptz not null default now()
);
alter table public.bot_ua_rules enable row level security;
revoke all on public.bot_ua_rules from anon, authenticated;

-- 1) 密钥表（只存 sha256）
create table if not exists public.agent_keys (
  ua text primary key,
  key_hash text not null,
  app_id bigint,
  email text default '',
  created_at timestamptz not null default now(),
  rotated_at timestamptz
);
alter table public.agent_keys enable row level security;
revoke all on public.agent_keys from anon, authenticated;

create or replace function public.agent_verify(p_ua text, p_key text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare h text;
begin
  select key_hash into h from public.agent_keys where ua = coalesce(p_ua, '');
  if h is null or coalesce(p_key, '') = '' then return false; end if;
  return encode(extensions.digest(p_key, 'sha256'), 'hex') = h;
end $$;
revoke all on function public.agent_verify(text, text) from public;
grant execute on function public.agent_verify(text, text) to anon, authenticated;

-- 2) 判定：两类 agent 必须带对密钥
 drop function if exists public.ua_check(text);

create or replace function public.ua_check(p_ua text, p_key text default '')
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v text := coalesce(p_ua, ''); k text := coalesce(p_key, '');
begin
  if v in ('Agent_Creation_Website_Doubao', 'Agent_Approved') then
    if public.agent_verify(v, k) then
      return jsonb_build_object('verdict', 'authorized', 'authorized', true, 'http', 200,
                                'say', '已登记 agent，密钥校验通过；适用必要条款，可选条款豁免');
    end if;
    return jsonb_build_object('verdict', 'key_required', 'authorized', false, 'http', 403,
                              'say', '缺密钥或密钥不对，403');
  end if;

  if length(v) = 0 then
    return jsonb_build_object('verdict', 'bot', 'authorized', false, 'say', '没有 User-Agent，按未授权自动化处理');
  end if;
  if exists (select 1 from public.bot_ua_rules where ua = v) then
    return jsonb_build_object('verdict', 'authorized', 'authorized', true, 'say', 'UA 已登记');
  end if;
  if v ~* '(curl|wget|python|perl|ruby|java|go-http|okhttp|node-fetch|axios|scrapy|spider|crawl|bot|headless|phantom|slurp|httpclient|postman)' then
    return jsonb_build_object('verdict', 'bot', 'authorized', false, 'say', '未登记的自动化：适用全部可选条款');
  end if;
  return jsonb_build_object('verdict', 'human', 'authorized', true, 'say', '正常访问');
end $$;
revoke all on function public.ua_check(text, text) from public;
grant execute on function public.ua_check(text, text) to anon, authenticated;

-- 3) 领取密钥：批准后凭申请编号 + UA + 联系方式领一次
create or replace function public.bot_claim_key(p_id bigint, p_ua text, p_contact text default '')
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_ua text; v_contact text; v_status text; v_key text;
begin
  select ua, coalesce(contact, ''), status into v_ua, v_contact, v_status
    from public.bot_apps where id = p_id;
  if v_ua is null then return jsonb_build_object('ok', false, 'msg', '没有这个申请'); end if;
  if v_status <> 'approved' then return jsonb_build_object('ok', false, 'msg', '还没被批准'); end if;
  if btrim(coalesce(p_ua, '')) <> v_ua then
    return jsonb_build_object('ok', false, 'msg', 'UA 和申请时填的不一致');
  end if;
  if v_contact <> '' and btrim(coalesce(p_contact, '')) <> v_contact then
    return jsonb_build_object('ok', false, 'msg', '联系方式对不上');
  end if;
  if public.ehq_rate_hit(v_ua, 'claim-key', 3) then
    return jsonb_build_object('ok', false, 'msg', '今天领取次数到上限了');
  end if;

  v_key := encode(extensions.gen_random_bytes(24), 'hex');
  insert into public.agent_keys(ua, key_hash, app_id, email)
  values (v_ua, encode(extensions.digest(v_key, 'sha256'), 'hex'), p_id, v_contact)
  on conflict (ua) do update
    set key_hash = excluded.key_hash, app_id = excluded.app_id,
        email = excluded.email, rotated_at = now();

  return jsonb_build_object('ok', true, 'key', v_key, 'ua', v_ua,
                            'msg', '已发放，明文只显示这一次');
exception when others then
  return jsonb_build_object('ok', false, 'msg', SQLERRM);
end $$;
revoke all on function public.bot_claim_key(bigint, text, text) from public;
grant execute on function public.bot_claim_key(bigint, text, text) to anon, authenticated;

-- 4) 预置：本站创建与维护 agent（作者默认授权），只存哈希
insert into public.agent_keys(ua, key_hash, email)
values ('Agent_Creation_Website_Doubao', '5c85838491ba70296abff35a42e470c0913880caef0b505b5460fe3cdeebdaa4', '')
on conflict (ua) do update set key_hash = excluded.key_hash, rotated_at = now();
