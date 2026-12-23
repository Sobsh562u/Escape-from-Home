#!/usr/bin/env python3
"""在机器人策略 SQL 里补一段"站点构建 agent 默认授权"，并在服务条款里加 N8。

作者已确认：创建与维护本站的 agent 属于默认授权范围，不需要单独审批。
反复跑安全。
"""
import pathlib

UA = "EscapeAgent-Doubao/1.0"
SQL = pathlib.Path("supabase/migrations/20261223140000_bot_policy.sql")
TERMS = pathlib.Path("服务条款.html")

SQL_TAIL = """

-- 7) 默认授权：本站创建与维护用的 agent（作者已授权，视为已登记）
insert into public.bot_apps(name, ua, status, purpose, note, decided_at)
select '逃家站点构建 agent', '%s', 'approved', '创建与维护本网站', '作者默认授权', now()
where not exists (select 1 from public.bot_apps where ua = '%s');

insert into public.bot_ua_rules(ua, note)
values ('%s', '作者默认授权的站点构建 agent')
on conflict (ua) do nothing;
""" % (UA, UA, UA)

N8 = '<p><span class="tag must">必要</span>N8 本网站的创建与维护方（作者本人及其使用的构建 agent，登记 UA 为 <code>EscapeAgent-Doubao/1.0</code>）属于默认授权范围，视为已登记，无需另行申请；但仍须遵守 N1～N7，且服务端技术限次照旧。</p>'

BULLET = '<li>网站创建与维护 agent 默认在名单内（N8），不用申请。</li>'


def main() -> int:
    if SQL.exists():
        s = SQL.read_text(encoding="utf-8")
        if UA not in s:
            SQL.write_text(s.rstrip() + SQL_TAIL, encoding="utf-8")
            print("sql: appended default authorization")

    if TERMS.exists():
        t = TERMS.read_text(encoding="utf-8")
        if "N8" not in t:
            anchor = '<p><span class="tag opt">可选</span>O1'
            if anchor in t:
                t = t.replace(anchor, N8 + "\n  " + anchor, 1)
            anchor2 = "<li>登记通过的："
            if anchor2 in t:
                t = t.replace(anchor2, BULLET + "\n    " + anchor2, 1)
            TERMS.write_text(t, encoding="utf-8")
            print("terms: added N8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
