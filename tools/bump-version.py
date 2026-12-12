#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把三端页面版本号统一升到 1.29.0，并往 CHANGELOG 顶部补一条。幂等。"""

import io
import re

NEW = "1.29.0"
PAGES = ["index.html", "网页版/index.html", "安卓/assets/index.html"]
FIXES = [("金币上限收隶", "金币上限收敛"), ("扣 10 体力、柯回家", "扣 10 体力、拎回家")]

ENTRY = """## 网页版 v1.29.0 沙滩挖宝 + 金币上限收敛

- 地图新增「沙滩」：12 个格子，可挖可埋。每天挖 3 次、埋 2 次；去沙滩有 20% 概率被妈妈抓到（扣 10 体力、拎回家）
- 沙滩里的东西分两种：系统每天（当天第一次有人来）自动放 3~4 件（学生证、饭卡、校园卡、硬币、拖鞋、贝壳、纸条）；玩家埋进去的 3 天没人挖就失效
- 饭卡回血：挖到饭卡直接 +15 或 +20 体力；硬币直接加钱
- 格子按服务端判定，客户端只传自己随机到的格号，改前端改不出东西
- 金币上限从 100 万降到无尽版 5000、其余 12 个模式 2000；超限只夹紧并标 suspicious，不拒收
- 公共聊天室加限流：同一玩家 1 分钟 3 条、单条 300 字
- 三端版本号对齐：安卓版从 1.25.0 补到 1.29.0

"""


def main():
    changed = 0
    for path in PAGES:
        try:
            txt = io.open(path, encoding="utf-8").read()
        except FileNotFoundError:
            print("skip missing:", path)
            continue
        new_txt, n = re.subn(r"网页版 v1\.\d+\.\d+", f"网页版 v{NEW}", txt, count=1)
        if n and new_txt != txt:
            io.open(path, "w", encoding="utf-8").write(new_txt)
            changed += 1
            print("version bumped:", path)
        else:
            print("already current:", path)

    try:
        ch = io.open("CHANGELOG.md", encoding="utf-8").read()
    except FileNotFoundError:
        ch = ""

    for bad, good in FIXES:
        if bad in ch:
            ch = ch.replace(bad, good)
            changed += 1
            print("fixed typo:", bad, "->", good)

    if f"v{NEW}" not in ch:
        ch = ENTRY + ch
        changed += 1
        print("changelog updated")
    else:
        print("changelog already has", NEW)

    io.open("CHANGELOG.md", "w", encoding="utf-8").write(ch)
    print("total changed:", changed)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
