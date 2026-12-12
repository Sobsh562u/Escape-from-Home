-- 逃家游戏 · 公共聊天室限流（在 Supabase 控制台 → SQL Editor 里执行）
-- 2026-12-12
-- 闸门：同一个玩家 1 分钟内最多 3 条，单条最多 300 字。
-- 之前 ehq_group_msgs 对匿名是 INSERT 开着的，不卡一下谁都能刷屏。

create or replace function public.ehq_msg_rate_check()
returns trigger
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare n int;
begin
  if length(coalesce(new.body, '')) > 300 then
    raise exception '单条最多 300 字';
  end if;

  select count(*) into n from public.ehq_group_msgs
   where pid = new.pid and created_at > now() - interval '1 minute';
  if n >= 3 then
    raise exception '发得太快了，等一分钟再发';
  end if;

  return new;
end $fn$;

drop trigger if exists trg_ehq_msg_rate on public.ehq_group_msgs;
create trigger trg_ehq_msg_rate before insert on public.ehq_group_msgs
  for each row execute function public.ehq_msg_rate_check();
