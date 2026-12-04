-- ============================================================
-- 逃家游戏 · Supabase 安全加固脚本
-- 在 Supabase 控制台 → SQL Editor 里整段粘贴执行，可重复跑。
-- 目的：关掉「任何人拿网页里的 key 就能直接改/删排行榜」这个洞。
-- ============================================================

-- ---------- 1. 排行榜：开 RLS，只允许读 ----------
alter table public.scores enable row level security;

drop policy if exists scores_read on public.scores;
create policy scores_read on public.scores
  for select
  to anon, authenticated
  using (true);

-- 不建 insert / update / delete 策略 = 匿名角色一个写操作都做不了。
-- 所有写入必须走 SECURITY DEFINER 的 RPC（submit_score 等）。

-- ---------- 2. 把写入类 RPC 固定成 SECURITY DEFINER，并锁死 search_path ----------
do $$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in (
        'submit_score', 'register_player', 'login_player', 'report_player',
        'my_feedback', 'submit_feedback', 'delete_my_score',
        'request_password_reset', 'log_visit', 'mod_get', 'mod_get_by_code'
      )
  loop
    execute format('alter function %s security definer', r.sig);
    execute format('alter function %s set search_path = public, pg_temp', r.sig);
    raise notice '已加固 %', r.sig;
  end loop;
end $$;

-- ---------- 3. 即使 RPC 里漏了校验，插入时再兜一层 ----------
create or replace function public.ehq_check_score()
returns trigger
language plpgsql
as $$
declare
  recent int;
begin
  if new.mode is null or new.mode not in (
    'orig','revert','endless','run','school','phone','storm',
    'summer','newyear','winter','checkup','parentmeet'
  ) then
    raise exception '非法模式';
  end if;

  new.days := coalesce(new.days, 0);
  new.stations := coalesce(new.stations, 0);
  new.money := coalesce(new.money, 0);

  if new.days < 0 or new.days > 30000 then
    raise exception '天数越界';
  end if;
  if new.stations < 0 or new.stations > 200000 then
    raise exception '站数越界';
  end if;
  if new.money < 0 or new.money > 1000000 then
    raise exception '金币越界';
  end if;
  if new.name is null or length(new.name) = 0 or length(new.name) > 24 then
    raise exception '名字长度不合法';
  end if;

  -- 同一个玩家 3 秒内只能提交一次
  select count(*) into recent
  from public.scores
  where player_id = new.player_id
    and created_at > now() - interval '3 seconds';
  if recent > 0 then
    raise exception '提交太频繁';
  end if;

  return new;
end $$;

drop trigger if exists trg_check_score on public.scores;
create trigger trg_check_score
  before insert on public.scores
  for each row execute function public.ehq_check_score();

-- ---------- 4. 群聊：写入保留，但禁改禁删 + 加长度和频率限制 ----------
revoke update, delete on public.ehq_group_msgs from anon, authenticated;

create or replace function public.ehq_check_msg()
returns trigger
language plpgsql
as $$
declare
  recent int;
begin
  if new.body is null or length(new.body) = 0 then
    raise exception '空消息';
  end if;
  if length(new.body) > 300 then
    raise exception '消息太长';
  end if;
  if new.room is null or length(new.room) > 24 then
    raise exception '房间名不合法';
  end if;

  select count(*) into recent
  from public.ehq_group_msgs
  where pid = new.pid
    and created_at > now() - interval '3 seconds';
  if recent > 0 then
    raise exception '发得太频繁';
  end if;

  return new;
end $$;

drop trigger if exists trg_check_msg on public.ehq_group_msgs;
create trigger trg_check_msg
  before insert on public.ehq_group_msgs
  for each row execute function public.ehq_check_msg();

-- ---------- 5. 自检（执行完看结果） ----------
select schemaname, tablename, policyname, cmd
from pg_policies
where schemaname = 'public'
order by tablename, policyname;
