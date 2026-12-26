-- 云函数安全日志表
-- 只允许 service_role（Edge Function 后端）写入；匿名用户和登录用户都不能直接读改。

create table if not exists public.function_logs (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  function_name text not null,
  event text not null,
  level text not null default 'warn',
  ip text,
  user_agent text,
  detail jsonb not null default '{}'::jsonb
);

alter table public.function_logs enable row level security;

-- 明确收回客户端权限；RLS 开启后默认也没有策略，这里是双保险。
revoke all on table public.function_logs from anon, authenticated;

create index if not exists idx_function_logs_created_at
  on public.function_logs (created_at desc);

create index if not exists idx_function_logs_function_event
  on public.function_logs (function_name, event, created_at desc);
