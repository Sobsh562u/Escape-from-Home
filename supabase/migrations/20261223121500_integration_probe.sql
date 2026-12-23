-- 20261223121500_integration_probe.sql
-- 探针：如果 Supabase 的 GitHub 集成真的接上了，这张表和这行数据会自动出现在库里。
-- 看到 note = 'github-integration-ok' 就说明链路通了。

create table if not exists public.integration_probe (
  id   int primary key,
  note text,
  at   timestamptz not null default now()
);

insert into public.integration_probe (id, note)
values (1, 'github-integration-ok')
on conflict (id) do update set note = excluded.note, at = now();

grant select on public.integration_probe to anon;
