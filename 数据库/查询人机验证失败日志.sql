-- 最近 100 条警告/错误日志
select
  created_at,
  function_name,
  event,
  level,
  ip,
  user_agent,
  detail
from public.function_logs
where level in ('warn', 'error')
order by created_at desc
limit 100;

-- 只看人机验证失败
select
  created_at,
  function_name,
  event,
  ip,
  detail->'codes' as hcaptcha_codes,
  user_agent
from public.function_logs
where event in ('captcha_failed', 'captcha_missing', 'captcha_request_error', 'captcha_secret_missing')
order by created_at desc
limit 100;

-- 按事件统计最近 24 小时次数
select
  function_name,
  event,
  level,
  count(*) as count
from public.function_logs
where created_at >= now() - interval '24 hours'
group by function_name, event, level
order by count desc;
