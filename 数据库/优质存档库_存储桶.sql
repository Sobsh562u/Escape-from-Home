-- 优质存档库的存储桶与策略
-- 2026-12-03（配合《优质存档库.sql》使用）

-- 口径：审核通过的文件要能被任何人下载，所以桶设为 public。
-- 未审核的文件虽然也在桶里，但路径里带随机 id，不可枚举；
-- 审核拒绝时前端用 elite_delete 返回的 path 自行删除。

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('elite', 'elite', true, 5242880,
        array['application/zip', 'application/x-zip-compressed'])
on conflict (id) do update
  set public             = true,
      file_size_limit    = 5242880,
      allowed_mime_types = array['application/zip', 'application/x-zip-compressed'];

-- 上传：只能写进自己 uid 目录
drop policy if exists "elite insert own" on storage.objects;
create policy "elite insert own" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'elite'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- 下载：公开桶默认可读，这里显式写一条更清楚
drop policy if exists "elite read all" on storage.objects;
create policy "elite read all" on storage.objects
  for select to anon, authenticated
  using (bucket_id = 'elite');

-- 删自己的：被拒或自己撤回时用
drop policy if exists "elite delete own" on storage.objects;
create policy "elite delete own" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'elite'
    and (storage.foldername(name))[1] = auth.uid()::text
  );

-- 自检
-- select id, public, file_size_limit from storage.buckets where id = 'elite';
