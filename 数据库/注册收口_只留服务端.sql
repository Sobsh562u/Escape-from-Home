-- 注册收口：建号只能由服务端（Edge Function，service_role 身份）调用
-- 目的：让浏览器无法绕过页面和人机验证直接 POST rpc/register_player
-- 执行位置：Supabase SQL Editor，一次性执行

revoke execute on function public.register_player(text, text) from anon, authenticated;

grant execute on function public.register_player(text, text) to service_role;

-- 说明：
-- 1) 执行完以后，index.html 里原来直连 rpc/register_player 的注册会失效（返回权限错误）
--    这是预期结果，注册入口统一改成 functions/v1/register
-- 2) login_player 不动，它不建号，不涉及人机验证
-- 3) 想回滚：grant execute on function public.register_player(text, text) to anon, authenticated;
