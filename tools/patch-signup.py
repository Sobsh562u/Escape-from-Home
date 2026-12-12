#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""注册页：把「人机验证必过」改成「验证控件或邮箱验证码二选一」。幂等。"""

import io

PAGE = "注册登录.html"

PAIRS = [
    (
        "<small>刷新页面重试</small>",
        "<small>可以直接用下面的邮箱验证码提交，不用等它</small>",
    ),
    (
        "  if (!captchaDone){\n"
        "    notice('bad', '先过一下人机验证。这一步是为了挡住在后台批量建号的脚本。');\n"
        "    return;\n"
        "  }",
        "  /* 人机验证不是唯一门槛：注册还认邮箱验证码，登录根本不需要验证码。\n"
        "     内嵌浏览器（豆包、微信之类）经常加载不出验证控件，不能因此把人挡在门外。 */\n"
        "  if (mode === 'reg' && !captchaDone){\n"
        "    var emOk = /^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$/.test(emailInput.value.trim());\n"
        "    var codeOk = /^\\d{6}$/.test(ecodeInput.value.trim());\n"
        "    if (!(emOk && codeOk)){\n"
        "      notice('bad', '验证控件没过，那就把邮箱和 6 位验证码填上，一样能注册。');\n"
        "      return;\n"
        "    }\n"
        "  }",
    ),
    (
        "<p>人机验证用 hCaptcha。校验在 Supabase Edge Function 里做，secret 存在函数的环境变量里，页面不碰它。</p>",
        "<p>人机验证有两种：验证控件（hCaptcha）或者邮箱验证码，过其中一种就行。校验在 Supabase Edge Function 里做，密钥存在函数的环境变量里，页面不碰它。</p>",
    ),
]


def main():
    try:
        txt = io.open(PAGE, encoding="utf-8").read()
    except FileNotFoundError:
        print("missing:", PAGE)
        return 0

    hit = 0
    for old, new in PAIRS:
        if new in txt:
            print("already applied: %d chars" % len(new))
            hit += 1
        elif old in txt:
            txt = txt.replace(old, new)
            hit += 1
            print("patched: %d -> %d chars" % (len(old), len(new)))
        else:
            print("WARN: anchor not found, skipped")

    io.open(PAGE, "w", encoding="utf-8").write(txt)
    print("applied", hit, "of", len(PAIRS))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
