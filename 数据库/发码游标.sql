-- 发码游标改到 Supabase（原来每次发码都要往 KV 写一次 idx，这就是额度报警的第二个源头）
-- 2026-12-20

create table if not exists public.code_cursor (
  id int primary key,
  n  int not null default 0
);

alter table public.code_cursor enable row level security;
revoke all on table public.code_cursor from anon, authenticated;

insert into public.code_cursor (id, n) values (1, 0)
  on conflict (id) do nothing;

-- 原子取下一个下标（0 开始），返回的是“本次该用的那一枚”
create or replace function public.code_next()
returns int
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare v int;
begin
  update public.code_cursor
     set n = n + 1
   where id = 1
  returning n - 1 into v;
  return coalesce(v, 0);
end
$fn$;

revoke all on function public.code_next() from anon, authenticated;
grant execute on function public.code_next() to service_role;

-- 当前游标（/stats 用）
create or replace function public.code_cursor_get()
returns int
language sql
security definer
set search_path to 'public'
as $fn$
  select coalesce((select n from public.code_cursor where id = 1), 0);
$fn$;

revoke all on function public.code_cursor_get() from anon, authenticated;
grant execute on function public.code_cursor_get() to service_role;

-- 自检：
-- select public.code_next();  -- 0
-- select public.code_next();  -- 1
-- select public.code_cursor_get(); -- 2
