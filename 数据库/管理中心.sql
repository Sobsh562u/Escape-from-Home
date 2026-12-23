-- 管理中心 · 数据库部分（在 Supabase SQL Editor 里整段跑一次即可）
-- 作用：给 p7k2m9x 那个后台加「直接建玩家」的能力。
-- 不部署任何云函数，全部走数据库函数；管理口令沿用 ehq_admin_ok。

-- 1) 计次表（如果还没有）
create table if not exists public.api_rate_limit (
  ip    text not null,
  day   date not null default current_date,
  scope text not null default 'default',
  cnt   int  not null default 0,
  primary key (ip, day, scope)
);
alter table public.api_rate_limit enable row level security;
revoke all on public.api_rate_limit from anon, authenticated;

-- 2) 计次：按口令的 md5 计（不存原文），每个口令每天每类操作有上限
create or replace function public.ehq_rate_hit(p_key text, p_scope text, p_limit int)
returns boolean language plpgsql security definer set search_path = public as $$
declare c int;
begin
  insert into public.api_rate_limit(ip, day, scope, cnt)
  values (md5(coalesce(p_key, '')), current_date, p_scope, 1)
  on conflict (ip, day, scope) do update set cnt = api_rate_limit.cnt + 1
  returning cnt into c;
  return c > p_limit;
end $$;
revoke all on function public.ehq_rate_hit(text, text, int) from public;
grant execute on function public.ehq_rate_hit(text, text, int) to anon, authenticated;

-- 3) 建玩家：复用 register_player，口令哈希、玩家 ID、钱包全走原链路
create or replace function public.ehq_admin_create_player(p_key text, p_name text, p_password text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_res  jsonb;
begin
  if not coalesce(public.ehq_admin_ok(p_key), false) then
    return jsonb_build_object('ok', false, 'msg', '管理口令不对');
  end if;

  if length(v_name) = 0 then
    return jsonb_build_object('ok', false, 'msg', '用户名不能空');
  end if;
  if length(v_name) > 16 then
    return jsonb_build_object('ok', false, 'msg', '用户名最多 16 个字');
  end if;
  if length(coalesce(p_password, '')) < 4 then
    return jsonb_build_object('ok', false, 'msg', '口令至少 4 位');
  end if;

  -- 批量注册特征：名字里连续 6 位以上数字，或者纯数字
  if v_name ~ '[0-9]{6,}' or v_name ~ '^[0-9]+$' then
    return jsonb_build_object('ok', false, 'msg', '这个名字像机器批量注册的，换一个');
  end if;

  -- 每天最多建 20 个，防刷
  if public.ehq_rate_hit(p_key, 'admin-create', 20) then
    return jsonb_build_object('ok', false, 'msg', '今天建号到上限了（20 个），明天再来');
  end if;

  v_res := public.register_player(v_name, p_password);
  if not coalesce((v_res->>'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'msg', coalesce(v_res->>'msg', '建号失败'));
  end if;

  return jsonb_build_object('ok', true, 'msg', '建好了',
                            'name', v_name, 'player_id', v_res->>'player_id');
exception when others then
  return jsonb_build_object('ok', false, 'msg', SQLERRM);
end $$;
revoke all on function public.ehq_admin_create_player(text, text, text) from public;
grant execute on function public.ehq_admin_create_player(text, text, text) to anon, authenticated;
