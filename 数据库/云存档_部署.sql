-- 云存档部署脚本（2026-12-14 修订）
-- 与 2026-12-03 版的关键差别：本站账号走自建口令 RPC（login_player），
-- 没有 Supabase Auth，所以 storage.objects 上那套 auth.uid() 策略一行都不管用。
-- 现方案：私有 bucket + 不给 anon/authenticated 任何 policy，
--         全部读写由 Edge Function cloud-save 用 service_role 完成（已部署）。
--         前端永远拿不到 service_role，也拿不到长期链接，只有 10 分钟签名 URL。

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('saves', 'saves', false, 5242880,
        array['application/zip', 'application/x-zip-compressed', 'application/octet-stream'])
on conflict (id) do update
  set public             = false,
      file_size_limit    = 5242880,
      allowed_mime_types = array['application/zip', 'application/x-zip-compressed', 'application/octet-stream'];

-- 确认匿名够不着：下面这条按期望应该一行策略都没有（有就说明历史上开过口子，逐条 drop）
-- select policyname, cmd, qual, with_check
--   from pg_policies
--  where schemaname = 'storage' and tablename = 'objects'
--    and (coalesce(qual,'') like '%saves%' or coalesce(with_check,'') like '%saves%');

-- 自检：桶存在、私有、5MB 上限
-- select id, public, file_size_limit from storage.buckets where id = 'saves';
