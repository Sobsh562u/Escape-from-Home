-- 优质存档库：玩家自己上传，每人最多 10 个，人工审核后进入公开列表
-- 2026-12-03

-- 定位：不是“所有存档”的备份盘，是筛选过的展示库。
-- 典型内容是：无尽版挂到 300 关以上、极限版全结局、某个很离谱的通关路线。

-- ---------------------------------------------------------------
-- 1. 表
-- ---------------------------------------------------------------
create table if not exists public.elite_saves (
  id           bigserial primary key,
  owner_uid    uuid not null,
  owner_name   text,
  title        text not null,
  slot         text,          -- 难度：原始/反转/困难/极限/跑路/无尽/校园/手机/停电/暑假/过年/寒假/体检
  days         integer,       -- 通到第几天，可空
  milestone    text,          -- 一句话亮点，如“无尽版 312 关”“极限版全 38 结局”
  summary      text,          -- 自述，≤120 字
  file_path    text not null, -- {uid}/{id}.zip 在 bucket elite 下
  file_size    bigint,
  status       text not null default 'pending'
               check (status in ('pending', 'approved', 'rejected')),
  reject_reason text,
  downloads    integer not null default 0,
  created_at   timestamptz not null default now(),
  approved_at  timestamptz
);

create index if not exists elite_saves_status_idx on public.elite_saves (status, downloads desc);
create index if not exists elite_saves_owner_idx  on public.elite_saves (owner_uid);

-- 表本身只读：写入只能走下面的 RPC
alter table public.elite_saves enable row level security;

revoke all on public.elite_saves from anon, authenticated;
grant select on public.elite_saves to anon, authenticated;

-- ---------------------------------------------------------------
-- 2. 配额：每人最多 10 个（含待审，不含被拒）
-- ---------------------------------------------------------------
create or replace function public.elite_quota_guard()
returns trigger
language plpgsql
as $fn$
declare n integer;
begin
  select count(*) into n
    from public.elite_saves
   where owner_uid = new.owner_uid
     and status <> 'rejected';
  if n >= 10 then
    raise exception '每人最多 10 个存档，先删一个或等审核';
  end if;
  return new;
end $fn$;

drop trigger if exists elite_quota_guard_trg on public.elite_saves;
create trigger elite_quota_guard_trg
  before insert on public.elite_saves
  for each row execute function public.elite_quota_guard();

-- ---------------------------------------------------------------
-- 3. 上传（玩家端）
--    文件先进 bucket elite，调本函数提交记录
-- ---------------------------------------------------------------
create or replace function public.elite_upload(
  p_title text,
  p_file_path text,
  p_file_size bigint default null,
  p_slot text default null,
  p_days integer default null,
  p_milestone text default null,
  p_summary text default null
) returns jsonb
language plpgsql
security definer
set search_path to 'public', 'storage'
as $fn$
declare v_uid uuid := auth.uid(); v_id bigint;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'msg', '先登录');
  end if;

  if coalesce(btrim(p_title), '') = '' then
    return jsonb_build_object('ok', false, 'msg', '标题不能空');
  end if;

  -- 路径必须是自己的目录，防止贴别人文件
  if p_file_path not like v_uid::text || '/%' then
    return jsonb_build_object('ok', false, 'msg', '文件路径不对');
  end if;

  if coalesce(p_file_size, 0) > 5242880 then
    return jsonb_build_object('ok', false, 'msg', '单个存档不能超 5MB');
  end if;

  insert into public.elite_saves (
    owner_uid, title, slot, days, milestone, summary, file_path, file_size
  ) values (
    v_uid,
    left(p_title, 60),
    left(p_slot, 20),
    least(greatest(coalesce(p_days, 0), 0), 99999),
    left(coalesce(p_milestone, ''), 40),
    left(coalesce(p_summary, ''), 120),
    p_file_path,
    coalesce(p_file_size, 0)
  )
  returning id into v_id;

  return jsonb_build_object('ok', true, 'id', v_id, 'msg', '已提交，等待审核');

exception when others then
  return jsonb_build_object('ok', false, 'msg', sqlerrm);
end $fn$;

-- ---------------------------------------------------------------
-- 4. 公开列表（只给 approved）
-- ---------------------------------------------------------------
create or replace function public.elite_list(
  p_order text default 'hot', p_limit integer default 30
) returns jsonb
language sql
security definer
set search_path to 'public'
as $fn$
  select coalesce(jsonb_agg(x), '[]'::jsonb)
  from (
    select jsonb_build_object(
             'id', id, 'title', title, 'slot', slot, 'days', days,
             'milestone', milestone, 'summary', summary,
             'dest', file_path, 'size', file_size,
             'downloads', downloads, 'approved_at', approved_at
           ) as x
    from public.elite_saves
    where status = 'approved'
    order by case when p_order = 'new' then 0 else downloads end desc,
             approved_at desc
    limit greatest(1, least(coalesce(p_limit, 30), 100))
  ) t;
$fn$;

-- ---------------------------------------------------------------
-- 5. 删自己的（被拒的也算，删了就腾出名额）
-- ---------------------------------------------------------------
create or replace function public.elite_delete(p_id bigint)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare v_uid uuid := auth.uid(); v_path text;
begin
  if v_uid is null then
    return jsonb_build_object('ok', false, 'msg', '先登录');
  end if;

  select file_path into v_path
    from public.elite_saves
   where id = p_id and owner_uid = v_uid;

  if v_path is null then
    return jsonb_build_object('ok', false, 'msg', '没有这个存档');
  end if;

  delete from public.elite_saves where id = p_id and owner_uid = v_uid;
  return jsonb_build_object('ok', true, 'path', v_path, 'msg', '已删除，前端自行清除 bucket 里的文件');
end $fn$;

-- ---------------------------------------------------------------
-- 6. 审核（复用现有口令函数 ehq_admin_ok）
-- ---------------------------------------------------------------
create or replace function public.elite_review(
  p_key text, p_id bigint, p_pass boolean, p_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
begin
  if not ehq_admin_ok(p_key) then
    return jsonb_build_object('ok', false, 'msg', '口令不对');
  end if;

  update public.elite_saves
     set status        = case when p_pass then 'approved' else 'rejected' end,
         reject_reason = case when p_pass then null else left(coalesce(p_reason, ''), 100) end,
         approved_at   = case when p_pass then now() else null end
   where id = p_id;

  return jsonb_build_object('ok', true);
end $fn$;

-- ---------------------------------------------------------------
-- 7. 下载计数
-- ---------------------------------------------------------------
create or replace function public.elite_take(p_id bigint)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
begin
  update public.elite_saves set downloads = downloads + 1
   where id = p_id and status = 'approved';
  return jsonb_build_object('ok', true);
end $fn$;

-- ---------------------------------------------------------------
-- 8. 自检
-- ---------------------------------------------------------------
-- select public.elite_list('hot', 10);
-- select status, count(*) from public.elite_saves group by 1;
