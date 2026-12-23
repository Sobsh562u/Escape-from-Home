-- 20261223121500_rate_limit_only.sql
-- 只加"每 IP 计次"这一件事，不动任何现有表的权限。
-- 现有库在 2026-12-05 已经整库收口过（安全加固_v2_全库.sql），
-- 所以这里绝对不能再碰其他表的 grant。

create table if not exists public.api_rate_limit (
  ip    text not null,
  day   date not null default current_date,
  scope text not null default 'default',
  cnt   int  not null default 0,
  primary key (ip, day, scope)
);

alter table public.api_rate_limit enable row level security;
revoke all on public.api_rate_limit from anon, authenticated;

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

delete from public.api_rate_limit where day < current_date - 7;
