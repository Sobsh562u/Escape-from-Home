-- 敏感表最小权限收口（2026-12-26）
--
-- 背景：安全反馈指出 admin_keys、dev_tokens 等表曾可被匿名读取。
-- 当前线上这些表已经没有 anon/authenticated 的表级授权；这里再补一层
-- RLS 和显式 REVOKE，避免以后误授权后直接暴露。
--
-- 注意：
-- 1. 不改动 scores、mods、ehq_group_msgs：它们分别承担公开排行榜、
--    模组只读展示和游戏内学校群聊，已有各自策略/触发器。
-- 2. 管理、登录、成绩等 RPC 都是 SECURITY DEFINER，由 postgres 属主执行，
--    开启 RLS 不会让正常 RPC 失效。
-- 3. 不在这里轮换管理员口令；口令轮换需要管理员确认新口令保存方式。

do $$
declare
  t text;
begin
  foreach t in array array[
    'admin_keys',
    'dev_pairs',
    'dev_tokens',
    'score_runs',
    'wallets'
  ]
  loop
    if to_regclass(format('public.%I', t)) is not null then
      execute format('alter table public.%I enable row level security', t);
      execute format('revoke all on public.%I from anon, authenticated', t);
    end if;
  end loop;
end $$;

-- 自检：以下表的 rls 应为 true，anon_select/anon_insert 应为 false。
select
  c.relname as table_name,
  c.relrowsecurity as rls_enabled,
  has_table_privilege('anon', c.oid, 'SELECT') as anon_select,
  has_table_privilege('anon', c.oid, 'INSERT') as anon_insert,
  has_table_privilege('authenticated', c.oid, 'SELECT') as authenticated_select
from pg_class c
join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public'
  and c.relname in (
    'admin_keys',
    'dev_pairs',
    'dev_tokens',
    'score_runs',
    'wallets'
  )
order by c.relname;
