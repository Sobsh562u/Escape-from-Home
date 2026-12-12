-- ============================================================
-- 逃家游戏 · 全库权限收口 v2
-- Supabase 控制台 → SQL Editor → 整段粘贴 → Run。
-- 幂等：可以反复跑；跑完看最后那张自检表。
--
-- 治的病（2026-12-05 实测）：
--   scores / ehq_group_msgs / ehq_msgs / mods / admin_keys /
--   wallets / dev_tokens / dev_pairs / pw_resets / score_submit_log
--   这 10 张表，拿网页里的 publishable key 就能读能写。
--   其中 admin_keys 里是管理员口令的无盐 SHA-256，dev_tokens 是设备令牌。
-- ============================================================

begin;

-- ------------------------------------------------------------
-- 0. 动手前先留一份现状（结果会打印在下面的 Messages/Results 里）
-- ------------------------------------------------------------
select t.tablename,
       t.rowsecurity as rls_on,
       coalesce((select string_agg(g.privilege_type, ',' order by g.privilege_type)
                   from information_schema.role_table_grants g
                  where g.table_schema = 'public'
                    and g.table_name = t.tablename
                    and g.grantee = 'anon'), '—') as anon_权限
  from pg_tables t
 where t.schemaname = 'public'
 order by t.tablename;

-- ------------------------------------------------------------
-- 1. 一把全关：public 下所有表/序列，收回 anon 和 authenticated 的一切权限
-- ------------------------------------------------------------
revoke all on all tables    in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

-- 以后新建的表默认也是闭的
alter default privileges in schema public revoke all on tables    from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;

-- ------------------------------------------------------------
-- 2. 全部打开 RLS
-- ------------------------------------------------------------
do $$
declare r record;
begin
  for r in select tablename from pg_tables where schemaname = 'public'
  loop
    execute format('alter table public.%I enable row level security', r.tablename);
  end loop;
end $$;

-- ------------------------------------------------------------
-- 3. 清空所有历史策略（避免残留的宽松策略继续放行）
-- ------------------------------------------------------------
do $$
declare
  pols text[][];
  i int;
begin
  select array_agg(array[policyname, tablename]) into pols
    from pg_policies where schemaname = 'public';
  if pols is not null then
    for i in 1 .. array_length(pols, 1) loop
      execute format('drop policy if exists %I on public.%I', pols[i][1], pols[i][2]);
    end loop;
  end if;
end $$;

-- ------------------------------------------------------------
-- 4. 只给 3 张「本来就该公开」的表开口子
--    其余 11 张表：不建任何策略 + 已收回 grant = 匿名一律 401
-- ------------------------------------------------------------

-- 4.1 排行榜：只读（写入走 submit_score / delete_my_score 这两个 RPC）
create policy p_scores_read on public.scores
  for select to anon, authenticated using (true);
grant select on public.scores to anon, authenticated;

-- 4.2 模组市场：只读（上架走 submit_mod 等 RPC）
create policy p_mods_read on public.mods
  for select to anon, authenticated using (true);
grant select on public.mods to anon, authenticated;

-- 4.3 群聊：能读、能发，不能改不能删；发之前先过长度检查
create policy p_grp_read on public.ehq_group_msgs
  for select to anon, authenticated using (true);

create policy p_grp_insert on public.ehq_group_msgs
  for insert to anon, authenticated
  with check (
        char_length(coalesce(name, '')) between 1 and 12
    and char_length(coalesce(body, '')) between 1 and 300
    and char_length(coalesce(room, '')) between 1 and 24
    and char_length(coalesce(pid , '')) between 1 and 64
  );

grant select, insert on public.ehq_group_msgs to anon, authenticated;

-- 群聊的 id 如果是自增序列，需要给序列使用权，否则插入会报权限错
do $$
begin
  if exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
              where n.nspname = 'public' and c.relkind = 'S'
                and c.relname = 'ehq_group_msgs_id_seq') then
    execute 'grant usage, select on sequence public.ehq_group_msgs_id_seq to anon, authenticated';
  end if;
end $$;

-- ------------------------------------------------------------
-- 5. 触发器兜底：就算哪天策略又被改宽，值也不合法 / 刷得太快会被拦
-- ------------------------------------------------------------
create or replace function public.ehq_check_score()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare recent int;
begin
  if new.mode is null or new.mode not in (
    'orig','revert','endless','run','school','phone','storm',
    'summer','newyear','winter','checkup','parentmeet'
  ) then
    raise exception '非法模式';
  end if;

  new.days     := coalesce(new.days, 0);
  new.stations := coalesce(new.stations, 0);
  new.money    := coalesce(new.money, 0);

  if new.days     < 0 or new.days     > 30000   then raise exception '天数越界'; end if;
  if new.stations < 0 or new.stations > 200000  then raise exception '站数越界'; end if;
  if new.money    < 0 or new.money    > 1000000 then raise exception '金币越界'; end if;
  if new.name is null or length(new.name) = 0 or length(new.name) > 24 then
    raise exception '名字长度不合法';
  end if;

  select count(*) into recent
    from public.scores
   where player_id = new.player_id
     and created_at > now() - interval '3 seconds';
  if recent > 0 then raise exception '提交太频繁'; end if;

  return new;
end $$;

drop trigger if exists trg_check_score on public.scores;
create trigger trg_check_score
  before insert on public.scores
  for each row execute function public.ehq_check_score();

create or replace function public.ehq_check_msg()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare recent int;
begin
  if new.body is null or length(new.body) = 0  then raise exception '空消息';   end if;
  if length(new.body) > 300                    then raise exception '消息太长'; end if;
  if new.room is null or length(new.room) > 24 then raise exception '房间名不合法'; end if;

  select count(*) into recent
    from public.ehq_group_msgs
   where pid = new.pid
     and created_at > now() - interval '3 seconds';
  if recent > 0 then raise exception '发得太频繁'; end if;

  return new;
end $$;

drop trigger if exists trg_check_msg on public.ehq_group_msgs;
create trigger trg_check_msg
  before insert on public.ehq_group_msgs
  for each row execute function public.ehq_check_msg();

-- ------------------------------------------------------------
-- 6. 所有 public 函数：锁定 search_path，并统一成 SECURITY DEFINER
--    （表权限已经收回，RPC 必须以属主身份跑，否则前端全挂）
-- ------------------------------------------------------------
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.prokind in ('f', 'p')
  loop
    execute format('alter function %s security definer', r.sig);
    execute format('alter function %s set search_path = public, extensions, pg_temp', r.sig);
  end loop;
end $$;

-- ------------------------------------------------------------
-- 7. 管理员口令已经裸奔过（admin_keys 可读），换一个新的
--    注意：这里只写哈希，不写明文。
--    明文口令只保存在你自己的本机（不进仓库、不发链接、不发网盘）。
--    哈希 = sha256(新口令)，小写十六进制；本机可这样算（PowerShell）：
--      $n='你的新口令'; $h=[Security.Cryptography.SHA256]::Create()
--      ([BitConverter]::ToString($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($n))) -replace '-','').ToLower()
-- ------------------------------------------------------------
update public.admin_keys
   set pw_hash = 'a2340c71e525cb51c733bbf219b98cf4f7b1e5e71f8766fb9a7afb7db772fd54'
 where name in ('admin', 'inbox');

-- ------------------------------------------------------------
-- 8. 自检：跑完看这张表
--    rls_on 应该全是 true；
--    anon_权限 只有 scores=SELECT、mods=SELECT、ehq_group_msgs=SELECT,INSERT 这三行有值
-- ------------------------------------------------------------
select t.tablename,
       t.rowsecurity as rls_on,
       coalesce((select string_agg(p.policyname || '[' || p.cmd || ']', ', ')
                   from pg_policies p
                  where p.schemaname = 'public' and p.tablename = t.tablename), '—') as 策略,
       coalesce((select string_agg(g.privilege_type, ',' order by g.privilege_type)
                   from information_schema.role_table_grants g
                  where g.table_schema = 'public'
                    and g.table_name = t.tablename
                    and g.grantee = 'anon'), '—') as anon_权限
  from pg_tables t
 where t.schemaname = 'public'
 order by t.tablename;

commit;

-- ============================================================
-- 附：跑完之后，从外网再验一遍（浏览器地址栏/curl 都行）
--   POST   .../rest/v1/scores                       → 要 401/403
--   DELETE .../rest/v1/scores?id=eq.1               → 要 401/403
--   GET    .../rest/v1/scores?select=*&limit=1      → 应该还是 200
--   GET    .../rest/v1/admin_keys                   → 要 401
--   POST   .../rest/v1/wallets                      → 要 401
-- ============================================================
