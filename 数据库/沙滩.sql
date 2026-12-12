-- 逃家游戏 · 沙滩挖宝（在 Supabase 控制台 → SQL Editor 里执行）
-- 版本：2026-12-12
--
-- 玩法：
--   沙滩 12 个格子。系统每天（当天第一次有人来沙滩时）自动往空格里放 3~4 件东西，
--   学生证、饭卡（回血）、校园卡、硬币、拖鞋、贝壳之类。
--   玩家每天可以挖 3 次、埋 2 次。挖的时候自己随机选一个格子，格子里有没有东西由数据库说了算，
--   客户端伪造结果没用——命中判定和给东西都在服务端。
--   埋进去的东西别人挖到就归别人，3 天后没人挖走自动失效。

-- ───────── 1) 埋着的东西 ─────────
create table if not exists public.beach_items (
  id         uuid primary key default gen_random_uuid(),
  cell       smallint not null check (cell between 1 and 12),
  item       text not null,
  kind       text not null default 'item',      -- item / coin / hp
  reward     integer not null default 0,        -- hp 类的回血值、coin 类的金额
  buried_by  text,                              -- null = 系统每天放的
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '3 days',
  found_by   text,
  found_at   timestamptz
);
-- 一个格子同时只能埋一件没被挖走的东西
create unique index if not exists beach_items_cell_live on public.beach_items (cell) where found_by is null;
create index if not exists beach_items_open on public.beach_items (expires_at) where found_by is null;

-- ───────── 2) 每天的次数账 ─────────
create table if not exists public.beach_log (
  client_id  text not null,
  kind       text not null,              -- dig / bury
  created_at timestamptz not null default now()
);
create index if not exists beach_log_client on public.beach_log (client_id, created_at desc);

create table if not exists public.beach_state (
  k text primary key,
  v text not null
);

-- ───────── 3) 每天补货 ─────────
-- 不依赖 pg_cron（免费版不一定有）：当天第一次有人来沙滩时补一次，效果和 0 点自动放一样。
create or replace function public.beach_daily_spawn(p_force boolean default false)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_today text := to_char(now() at time zone 'Asia/Shanghai', 'YYYY-MM-DD');
  v_last  text;
  v_free  smallint[];
  v_n     int;
  v_cell  smallint;
  v_idx   int;
  v_base  int := 0;
  v_pool  text[][] := array[
    ['学生证','item','0'], ['饭卡','hp','15'], ['校园卡','item','0'],
    ['一枚硬币','coin','3'], ['旧拖鞋','item','0'], ['半块橡皮','item','0'],
    ['贝壳','item','0'], ['玻璃瓶里的纸条','item','0'], ['饭卡','hp','20'], ['公交卡','item','0']
  ];
begin
  if not p_force then
    select v into v_last from public.beach_state where k = 'last_spawn';
    if v_last = v_today then return 0; end if;
  end if;

  -- 清掉过期没被挖走的
  delete from public.beach_items where found_by is null and expires_at < now();

  select array_agg(g) into v_free from generate_series(1,12) g
   where not exists (select 1 from public.beach_items b where b.cell = g and b.found_by is null);
  if v_free is null then
    insert into public.beach_state (k,v) values ('last_spawn', v_today)
    on conflict (k) do update set v = excluded.v;
    return 0;
  end if;

  v_n := least(3 + (random()*2)::int, array_length(v_free,1));
  for i in 1..v_n loop
    v_cell := v_free[1 + (random()*(array_length(v_free,1)-1))::int];
    v_idx  := 1 + (random()*9)::int;
    insert into public.beach_items (cell, item, kind, reward)
    values (v_cell, v_pool[v_idx][1], v_pool[v_idx][2], v_pool[v_idx][3]::int)
    on conflict do nothing;
    v_base := v_base + 1;
    select array_agg(g) into v_free from generate_series(1,12) g
     where not exists (select 1 from public.beach_items b where b.cell = g and b.found_by is null);
    if v_free is null then exit; end if;
  end loop;

  insert into public.beach_state (k,v) values ('last_spawn', v_today)
  on conflict (k) do update set v = excluded.v;
  return v_base;
end $fn$;

-- ───────── 4) 挖 ─────────
-- 客户端传它随机到的格子，服务端只认这个格子有没有东西，给了什么也由服务端返回。
create or replace function public.beach_dig(p_client_id text, p_cell integer)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_today_start timestamptz := date_trunc('day', now() at time zone 'Asia/Shanghai') at time zone 'Asia/Shanghai';
  v_used int;
  v_item public.beach_items;
begin
  if length(coalesce(p_client_id,'')) < 8 then
    return jsonb_build_object('ok', false, 'reason', 'bad_client');
  end if;

  perform public.beach_daily_spawn(false);

  select count(*) into v_used from public.beach_log
   where client_id = p_client_id and kind = 'dig' and created_at >= v_today_start;
  if v_used >= 3 then
    return jsonb_build_object('ok', false, 'reason', 'no_digs_left', 'left', 0);
  end if;

  insert into public.beach_log (client_id, kind) values (p_client_id, 'dig');

  if p_cell is null or p_cell < 1 or p_cell > 12 then
    return jsonb_build_object('ok', false, 'reason', 'bad_cell', 'left', greatest(0, 2 - v_used));
  end if;

  select * into v_item from public.beach_items
   where cell = p_cell and found_by is null and expires_at > now()
   order by created_at limit 1;

  if v_item.id is null then
    return jsonb_build_object('ok', true, 'found', false, 'msg', '铲子下去只翻出湿沙子。',
                              'left', greatest(0, 2 - v_used));
  end if;

  update public.beach_items set found_by = p_client_id, found_at = now()
   where id = v_item.id;

  return jsonb_build_object('ok', true, 'found', true, 'item', v_item.item,
                            'kind', v_item.kind, 'reward', v_item.reward,
                            'buried_by_other', v_item.buried_by is not null,
                            'left', greatest(0, 2 - v_used));
end $fn$;

-- ───────── 5) 埋 ─────────
create or replace function public.beach_bury(p_client_id text, p_cell integer, p_item text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_today_start timestamptz := date_trunc('day', now() at time zone 'Asia/Shanghai') at time zone 'Asia/Shanghai';
  v_used int;
  v_ok_items text[] := array['学生证','饭卡','校园卡','一枚硬币','旧拖鞋','半块橡皮','贝壳','玻璃瓶里的纸条','公交卡','零钱'];
begin
  if length(coalesce(p_client_id,'')) < 8 then
    return jsonb_build_object('ok', false, 'reason', 'bad_client');
  end if;
  if p_cell is null or p_cell < 1 or p_cell > 12 then
    return jsonb_build_object('ok', false, 'reason', 'bad_cell');
  end if;
  if not (coalesce(p_item,'') = any(v_ok_items)) then
    return jsonb_build_object('ok', false, 'reason', 'bad_item');
  end if;

  select count(*) into v_used from public.beach_log
   where client_id = p_client_id and kind = 'bury' and created_at >= v_today_start;
  if v_used >= 2 then
    return jsonb_build_object('ok', false, 'reason', 'no_burys_left', 'left', 0);
  end if;

  insert into public.beach_items (cell, item, kind, reward, buried_by)
  values (p_cell,
          p_item,
          case when p_item = '饭卡' then 'hp'
               when p_item = '一枚硬币' or p_item = '零钱' then 'coin'
               else 'item' end,
          case when p_item = '饭卡' then 15
               when p_item = '一枚硬币' or p_item = '零钱' then 3
               else 0 end,
          p_client_id)
  on conflict do nothing;

  insert into public.beach_log (client_id, kind) values (p_client_id, 'bury');

  return jsonb_build_object('ok', true, 'cell', p_cell, 'item', p_item,
                            'left', greatest(0, 1 - v_used));
end $fn$;

-- ───────── 6) 状态 ─────────
create or replace function public.beach_status(p_client_id text)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $fn$
declare
  v_today_start timestamptz := date_trunc('day', now() at time zone 'Asia/Shanghai') at time zone 'Asia/Shanghai';
  v_dig int; v_bury int; v_live int;
begin
  perform public.beach_daily_spawn(false);
  select count(*) into v_dig  from public.beach_log where client_id = p_client_id and kind='dig'  and created_at >= v_today_start;
  select count(*) into v_bury from public.beach_log where client_id = p_client_id and kind='bury' and created_at >= v_today_start;
  select count(*) into v_live from public.beach_items where found_by is null and expires_at > now();
  return jsonb_build_object('ok', true,
    'dig_left', greatest(0, 3 - v_dig),
    'bury_left', greatest(0, 2 - v_bury),
    'buried_count', v_live);
end $fn$;

-- ───────── 7) 权限 ─────────
-- 表本身不给 anon 直读直写，只能走上面三个函数
grant execute on function public.beach_dig(text, integer) to anon, authenticated;
grant execute on function public.beach_bury(text, integer, text) to anon, authenticated;
grant execute on function public.beach_status(text) to anon, authenticated;
revoke all on public.beach_items, public.beach_log, public.beach_state from anon, authenticated;
