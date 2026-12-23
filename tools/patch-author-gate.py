#!/usr/bin/env python3
"""把页面里的作者口令哈希换成云端校验。

改完之后：页面源码里既没有口令，也没有口令哈希；
要开作者模式，必须带上云端环境变量 AUTHOR_PASS 才能通过。
反复跑也安全（找不到目标就跳过）。
"""
import re
import pathlib

FILES = ["index.html", "网页版/index.html", "安卓/assets/index.html"]

PAT = re.compile(r'  var AUTHOR_HASH = "[0-9a-f]{64}";[\s\S]*?\n  \}\);[\n\n]')

NEW = '''  // 作者口令只在云端校验（云函数 game-api?action=author），源码里不留任何口令或哈希
  var authorTaps = 0, authorTimer = null;
  function authorUnlock() {
    els.btnAuthor.hidden = false;
    els.btnInbox.hidden = false;
    els.authorBox.hidden = false;
    line("作者模式已开启。用它的局不上榜。", "day");
  }
  function authorAsk() {
    var k = window.prompt("作者口令：");
    if (!k) return;
    fetch(SB_URL.replace("/rest/v1/scores", "/functions/v1/game-api?action=author"), {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ pwd: String(k).trim() })
    }).then(function (r) { return r.json(); }).then(function (j) {
      if (j && j.ok) authorUnlock(); else line("口令不对。", "bad");
    }).catch(function () { line("作者模式要联网校验，现在连不上服务器。", "bad"); });
  }
  document.querySelector("h1").addEventListener("click", function () {
    authorTaps += 1;
    clearTimeout(authorTimer);
    authorTimer = setTimeout(function () { authorTaps = 0; }, 1600);
    if (authorTaps >= 3) { authorTaps = 0; authorAsk(); }
  });

'''


def patch_html() -> int:
    changed = 0
    for rel in FILES:
        p = pathlib.Path(rel)
        if not p.exists():
            print(f"skip (missing): {rel}")
            continue
        src = p.read_text(encoding="utf-8")
        if "AUTHOR_HASH" not in src:
            print(f"skip (already clean): {rel}")
            continue
        new, n = PAT.subn(NEW, src, count=1)
        if n != 1:
            print(f"WARN pattern not matched, manual fix needed: {rel}")
            continue
        new = new.replace('  var AUTHOR_HASH = ', '  var AUTHOR_HASH_REMOVED = ')
        p.write_text(new, encoding="utf-8")
        changed += 1
        print(f"patched: {rel}")
    return changed


def patch_doc() -> int:
    p = pathlib.Path("文档-规则与结局.md")
    if not p.exists():
        return 0
    src = p.read_text(encoding="utf-8")
    if "12345678" not in src:
        return 0
    src = src.replace("`12345678`", "云端校验的口令")
    src = src.replace("12345678", "云端校验的口令")
    p.write_text(src, encoding="utf-8")
    print("patched: 文档-规则与结局.md")
    return 1


if __name__ == "__main__":
    total = patch_html() + patch_doc()
    print(f"done, {total} file(s) changed")
