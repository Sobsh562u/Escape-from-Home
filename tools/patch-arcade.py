#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""三端加「游戏厅扭蛋机」。幂等：已含 sbArcade 就跳过。"""

import io

PAGES = ["index.html", "网页版/index.html", "安卓/assets/index.html"]

HTML_BLOCK = '''    <div id="sbArcade" hidden>
      <p class="sbitems" style="margin:0 0 8px">游戏厅 · 扭蛋机。投 1 个零钱（身上没零钱就扣 4 点体力），一天抽 3 次。</p>
      <div class="sbchips" id="acPool"></div>
      <button class="sbbtn" id="acDraw" type="button" style="margin-left:0">投币抽一发</button>
      <p class="sbitems" id="acMsg" style="margin-top:6px">机器里亮着灯，玻璃球一个叠一个。</p>
    </div>
'''

JS_BLOCK = '''  /* ===== 游戏厅扭蛋机 ===== */
  var ARC = { day: 0, used: 0 };
  (function () {
    try { var s = localStorage.getItem("ehq_arcade"); if (s) ARC = JSON.parse(s) || ARC; } catch (e) {}
  })();
  function arcSave() { try { localStorage.setItem("ehq_arcade", JSON.stringify(ARC)); } catch (e) {} }
  var ARC_POOL = [
    ["谢谢惠顾，滚出来一颗玻璃珠。", "none", 30],
    ["抽到一张饭卡，背面写着「充过 20」。", "hp12", 11],
    ["抽到一小瓶冰水，喝完舒服点。", "hp6", 12],
    ["抽到半块橡皮，跟学校抽屉里那块一模一样。", "item:半块橡皮", 10],
    ["抽到一包纸巾，老板说这个不算奖。", "item:纸巾", 10],
    ["机器吐出来 3 个零钱。", "coin", 10],
    ["抽到一枚游戏币，老板说可以再抽一次。", "again", 9],
    ["抽到一只旧拖鞋，另一只不知道在哪。", "item:旧拖鞋", 6],
    ["金色奖券！老板看了一眼，给你换了 8 点体力。", "hp8", 2]
  ];
  function arcLeft() { return ARC.day === SCH.day ? Math.max(0, 3 - ARC.used) : 3; }
  function arcMsg(t) { var m = document.getElementById("acMsg"); if (m) m.textContent = t; }
  function arcRender() {
    var pool = document.getElementById("acPool");
    if (pool && !pool.innerHTML) {
      ["饭卡", "小瓶水", "橡皮", "纸巾", "零钱", "游戏币", "金券"].forEach(function (n) {
        var c = document.createElement("span"); c.className = "sbchip"; c.textContent = n; pool.appendChild(c);
      });
    }
    var left = arcLeft();
    var btn = document.getElementById("acDraw");
    if (btn) {
      btn.textContent = left > 0 ? ("投币抽一发（剩 " + left + " 次）") : "今天抽完了";
      btn.disabled = left <= 0;
    }
  }
  function arcDraw() {
    var box = document.getElementById("sbArcade");
    if (!box || box.hidden) return;
    if (arcLeft() <= 0) { arcMsg("老板把帘子拉上了：「今天抽完了，明天再来。」"); return; }
    var hasCoin = schHas("零钱");
    if (!hasCoin && SCH.hp < 6) { arcMsg("身上连零钱都没有，体力也撑不住了。"); return; }
    if (hasCoin) { SCH.items.splice(SCH.items.indexOf("零钱"), 1); }
    else { SCH.hp -= 4; }
    if (ARC.day !== SCH.day) { ARC.day = SCH.day; ARC.used = 0; }
    ARC.used += 1; arcSave();
    var total = 0; ARC_POOL.forEach(function (x) { total += x[2]; });
    var r = Math.random() * total, pick = ARC_POOL[0];
    for (var i = 0; i < ARC_POOL.length; i++) { if (r < ARC_POOL[i][2]) { pick = ARC_POOL[i]; break; } r -= ARC_POOL[i][2]; }
    schLine(pick[0], "good");
    var kind = pick[1];
    if (kind === "again") {
      ARC.used = Math.max(0, ARC.used - 1); arcSave();
      schLine("（这一发不算数，再来）", "");
    } else if (kind === "coin") {
      schGive("零钱"); schLine("（零钱进了口袋）", "good");
    } else if (kind.indexOf("hp") === 0) {
      SCH.hp = Math.min(100, SCH.hp + parseInt(kind.slice(2), 10));
      schLine("（体力 +" + kind.slice(2) + "）", "good");
    } else if (kind.indexOf("item:") === 0) {
      schGive(kind.slice(5)); schLine("（拿到：" + kind.slice(5) + "）", "good");
    }
    if (SCH.hp <= 0) { SCH.hp = 60; schLine("你在机器前站太久，眼前一黑，回家躺了半天。", "bad"); }
    schSave(); arcRender(); schRender();
  }

'''

ANCHOR_HTML = '    <div class="sbfoot">'
ANCHOR_JS = '  function schRender() {'
ANCHOR_RENDER = '    if (SCH.at === "beach" && bcb && !bcb.hidden) bcRender();'
ANCHOR_BIND = '  if (bcb2) bcb2.addEventListener("click", bcBury);'

RENDER_ADD = (
    '    if (SCH.at === "beach" && bcb && !bcb.hidden) bcRender();\n'
    '    var acb = document.getElementById("sbArcade");\n'
    '    if (acb) acb.hidden = SCH.at !== "arcade";\n'
    '    if (SCH.at === "arcade" && acb && !acb.hidden) arcRender();'
)

BIND_ADD = (
    '  if (bcb2) bcb2.addEventListener("click", bcBury);\n'
    '  var acbtn = document.getElementById("acDraw");\n'
    '  if (acbtn) acbtn.addEventListener("click", arcDraw);'
)


def main():
    ok = 0
    for path in PAGES:
        try:
            txt = io.open(path, encoding="utf-8").read()
        except FileNotFoundError:
            print("skip missing:", path)
            continue
        if 'id="sbArcade"' in txt:
            print("already patched:", path)
            ok += 1
            continue
        hits = []
        if ANCHOR_HTML in txt:
            txt = txt.replace(ANCHOR_HTML, HTML_BLOCK + ANCHOR_HTML, 1)
            hits.append("html")
        if ANCHOR_JS in txt:
            txt = txt.replace(ANCHOR_JS, JS_BLOCK + ANCHOR_JS, 1)
            hits.append("js")
        if ANCHOR_RENDER in txt:
            txt = txt.replace(ANCHOR_RENDER, RENDER_ADD, 1)
            hits.append("render")
        if ANCHOR_BIND in txt:
            txt = txt.replace(ANCHOR_BIND, BIND_ADD, 1)
            hits.append("bind")
        if len(hits) == 4:
            io.open(path, "w", encoding="utf-8").write(txt)
            ok += 1
            print("patched:", path, hits)
        else:
            print("WARN:", path, "only", hits)
            io.open(path, "w", encoding="utf-8").write(txt)
    print("files patched:", ok)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
