-- 20261223_game_api_hardening.sql
-- 目的：让匿名用户只能读公开数据，写一律走云函数；并给 game-api 提供每 IP 计次。
-- 在 Supabase 后台 SQL Editor 里整段执行即可，重复执行也安全。

-- 1) 计次表（不带任何 anon 策略 → 匿名读写全被拒）
create table if not exists public.api_rate_limit (
  ip    text not null,
  day   date not null default current_date,
  scope text not null default 'default',
  cnt   int  not null default 0,
  primary key (ip, day, scope)
);
alter table public.api_rate_limit enable row level security;

-- 2) 原子自增；超过上限返回 true
create or replace function public.bump_rate(p_ip text, p_limit int, p_scope text default 'default')
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare c int;
begin
  insert into public.api_rate_limit(ip, day, scope, cnt)
  values (p_ip, current_date, p_scope, 1)
  on conflict (ip, day, scope) do update set cnt = api_rate_limit.cnt + 1
  returning cnt into c;
  return c > p_limit;
end $$;

revoke all on function public.bump_rate(text, int, text) from anon, authenticated;
grant execute on function public.bump_rate(text, int, text) to service_role;

-- 3) 把所有 public 表的匿名写权限收回，只留 select
--    如果某张表必须匿名直写，后面单独 grant insert 给它。
do $$
declare t record;
begin
  for t in
    select tablename from pg_tables where schemaname = 'public'
  loop
    execute format('revoke insert, update, delete on public.%I from anon', t.tablename);
    execute format('grant select on public.%I to anon', t.tablename);
  end loop;
end $$;

-- 4) 历史数据清理：计次表只留最近 7 天，防止无限长
delete from public.api_rate_limit where day < current_date - 7;
