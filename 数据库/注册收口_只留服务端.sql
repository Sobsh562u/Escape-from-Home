-- 注册收口：建号只能由服务端（Edge Function register，service_role 身份）调用
-- 目的：浏览器绕过页面和人机验证直接 POST rpc/register_player 会被拒
-- 已于 2026-11-29 在项目 spvouajdnckiyihhccux 执行，线上已生效

-- 注意：Postgres 默认把 EXECUTE 授给 PUBLIC，只 revoke anon/authenticated 关不住，
-- 必须连 public 一起收，否则匿名调用仍然能建号
revoke execute on function public.register_player(text, text) from public, anon, authenticated;

grant execute on function public.register_player(text, text) to service_role;

-- 核验（应返回 anon_can=false, sa_can=true）：
-- select has_function_privilege('anon','public.register_player(text,text)','execute') as anon_can,
--        has_function_privilege('service_role','public.register_player(text,text)','execute') as sa_can;

-- 回滚：grant execute on function public.register_player(text, text) to public, anon, authenticated;
