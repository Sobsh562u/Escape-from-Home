-- 云存档：只做手动上传/下载，不做自动同步
-- 2026-12-03

-- 设计要点
-- 1) 云端只是副本，原件永远在玩家手里（导出总包）
-- 2) 路径约定：{user_id}/{slot}.zip，只允许本人读写
-- 3) 配额：每人 20 个文件 / 50MB，超了提示导出，不硬拦
-- 4) 不做：跨设备自动同步、定时快照、版本历史、冲突合并

-- ---------------------------------------------------------------
-- 1. 私有存储桶（单个存档 zip 很小，5MB 上限够用）
-- ---------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('saves', 'saves', false, 5242880,
        array['application/zip', 'application/x-zip-compressed'])
on conflict (id) do update
  set public             = false,
      file_size_limit    = 5242880,
      allowed_mime_types = array['application/zip', 'application/x-zip-compressed'];

-- ---------------------------------------------------------------
-- 2. 访问策略：只允许本人读、写、删
--    前提是账号走 Supabase Auth（JWT 里有 sub = 用户 id）。
--    若你的账号是自建口令 RPC（没有 auth.uid()），这段不生效，
--    改走 Edge Function + service_role 签发短时签名 URL。
-- ---------------------------------------------------------------
drop policy if exists "saves insert own" on storage.objects;
drop policy if exists "saves select own" on storage.objects;
drop policy if exists "saves update own" on storage.objects;
drop policy if exists "saves delete own" on storage.objects;

create policy "saves insert own" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'saves'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "saves select own" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'saves'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "saves update own" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'saves'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

create policy "saves delete own" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'saves'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- ---------------------------------------------------------------
-- 3. 用量查询：前端据此判断要不要提示导出
-- ---------------------------------------------------------------
create or replace function public.my_storage_usage()
returns jsonb
language sql
security definer
set search_path to 'public', 'storage'
as $fn$
  select jsonb_build_object(
    'files', count(*),
    'bytes', coalesce(sum((metadata->>'size')::bigint), 0),
    'limit_files', 20,
    'limit_bytes', 52428800,
    'full', (count(*) >= 20 or coalesce(sum((metadata->>'size')::bigint), 0) >= 52428800)
  )
  from storage.objects
  where bucket_id = 'saves'
    and (storage.foldername(name))[1] = auth.uid()::text;
$fn$;

-- ---------------------------------------------------------------
-- 4. 我的存档列表（按时间倒序，给下拉框用）
-- ---------------------------------------------------------------
create or replace function public.my_saves()
returns jsonb
language sql
security definer
set search_path to 'public', 'storage'
as $fn$
  select coalesce(jsonb_agg(x), '[]'::jsonb)
  from (
    select jsonb_build_object(
             'name', split_part(name, '/', 2),
             'slot', replace(split_part(name, '/', 2), '.zip', ''),
             'size', (metadata->>'size')::bigint,
             'updated_at', updated_at
           ) as x
    from storage.objects
    where bucket_id = 'saves'
      and (storage.foldername(name))[1] = auth.uid()::text
    order by updated_at desc
    limit 200
  ) t;
$fn$;

-- ---------------------------------------------------------------
-- 5. 自检
-- ---------------------------------------------------------------
-- select public.my_storage_usage();
-- select public.my_saves();
