-- 百度网盘云存档：token 表
-- 2026-12-20
-- 为什么放后端：换 token 要 client_secret，放前端等于公开密钥。
-- 所以浏览器只拿 code，换 token / 续期 / 读写文件全在 Edge Function baidu-save 里用 service_role 干。

-- ---------------------------------------------------------------
-- 1. 玩家授权的 token（每个玩家一行，pid 就是玩家 ID）
-- ---------------------------------------------------------------
create table if not exists public.baidu_tokens (
  pid          text primary key,
  access_token text not null,
  refresh_token text,
  expires_at   timestamptz not null default (now() + interval '30 days'),
  scope        text,
  dir          text default '/apps/逃家云存档',
  updated_at   timestamptz not null default now()
);

alter table public.baidu_tokens enable row level security;
revoke all on table public.baidu_tokens from anon, authenticated;

-- ---------------------------------------------------------------
-- 2. 授权中转 state（浏览器从百度跳回来时没有登录态，靠 state 认出是谁）
-- ---------------------------------------------------------------
create table if not exists public.baidu_oauth_state (
  state      text primary key,
  pid        text not null,
  created_at timestamptz not null default now()
);

alter table public.baidu_oauth_state enable row level security;
revoke all on table public.baidu_oauth_state from anon, authenticated;

-- 过期的 state 自己清掉（Edge Function 每次调用前跑一下也行）
create or replace function public.baidu_state_cleanup()
returns int
language sql
security definer
set search_path to 'public'
as $fn$
  with d as (
    delete from public.baidu_oauth_state where created_at < now() - interval '15 minutes'
    returning 1
  )
  select count(*)::int from d;
$fn$;

revoke all on function public.baidu_state_cleanup() from anon, authenticated;
grant execute on function public.baidu_state_cleanup() to service_role;

-- ---------------------------------------------------------------
-- 3. 自检
-- ---------------------------------------------------------------
-- select count(*) from public.baidu_tokens;
-- select count(*) from public.baidu_oauth_state;
