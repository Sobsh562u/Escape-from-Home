#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把「沙滩」玩法接进三端页面。幂等：已经打过补丁的文件会跳过。"""

import io
import sys

CSS_ANCHOR = ".sbloc.on{background:#e8dfc6;border-color:#b9a877}"
CSS_ADD = CSS_ANCHOR + """
.sbchips{display:flex;flex-wrap:wrap;gap:6px;margin:0 0 10px}
.sbchip{font:inherit;font-size:13px;padding:6px 10px;border-radius:8px;border:1px solid #d8d2c4;background:#fffdf6;color:#3f3729;cursor:pointer}
.sbchip.on{background:#e8dfc6;border-color:#b9a877}"""

HTML_ANCHOR = '    <div class="sblog" id="sbLog"></div>'
HTML_ADD = HTML_ANCHOR + """
    <div id="sbBeach" hidden>
      <p class="sbitems" style="margin:0 0 8px">沙滩 · 12 个格子。格子里的东西可能是别人埋的，也可能是系统半夜放的。</p>
      <div class="sbchips" id="bcCells"></div>
      <button class="sbbtn" id="bcDig" type="button" style="margin-left:0">挖一格</button>
      <button class="sbbtn" id="bcBury" type="button">把身上的东西埋进去</button>
      <p class="sbitems" id="bcMsg" style="margin-top:6px">选一个格子，或者直接下铲。</p>
    </div>"""

PLACES_ANCHOR = '    { id: "river", name: "河边", risk: 0.3, danger: true },'
PLACES_ADD = PLACES_ANCHOR + """
    { id: "beach", name: "沙滩", risk: 0.2, danger: true },"""

EV_ANCHOR = '    river: [["河边的风把水面吹出一层皱，你捡了块扁石头打水漂。", "calm"], ["你在河堤上走了很远，鞋底沾了泥。", 0]],'
EV_ADD = EV_ANCHOR + """
    beach: [["海风把沙子吹进鞋里，你脱了鞋走在边上。", "calm"], ["你在湿沙上踩出一串脚印，回头看又被人踩平了。", 0]],"""

JS_ANCHOR = "  var schTimer = null, schClassLeft = 0;"
JS_ADD = JS_ANCHOR + r"""
  /* ===== 沙滩挖宝 ===== */
  var BC = { cell: 0, leftDig: 3, leftBury: 2, busy: false };
  var BC_BASE = "https://spvouajdnckiyihhccux.supabase.co/rest/v1/rpc/";
  function bcClientId() {
    var g = "";
    try { g = localStorage.getItem("ehq_guest") || ""; } catch (e) {}
    return g || "ehq-beach-local-0001";
  }
  function bcApi(fn, body) {
    return fetch(BC_BASE + fn, {
      method: "POST",
      headers: { apikey: SB_KEY, "Authorization": "Bearer " + SB_KEY, "Content-Type": "application/json" },
      body: JSON.stringify(body)
    }).then(function (r) { return r.json(); });
  }
  function bcMsg(t, tone) {
    var el = document.getElementById("bcMsg");
    if (el) { el.textContent = t; el.style.color = tone === "bad" ? "#a33" : (tone === "good" ? "#2b6" : ""); }
  }
  function bcRender() {
    var wrap = document.getElementById("bcCells");
    if (!wrap) return;
    wrap.innerHTML = "";
    for (var i = 1; i <= 12; i++) {
      var b = document.createElement("button");
      b.type = "button"; b.className = "sbchip" + (BC.cell === i ? " on" : "");
      b.textContent = i;
      b.addEventListener("click", (function (n) {
        return function () { BC.cell = n; bcRender(); bcMsg("选了第 " + n + " 格，下铲吧。"); };
      })(i));
      wrap.appendChild(b);
    }
    var d = document.getElementById("bcDig"), u = document.getElementById("bcBury");
    if (d) d.textContent = "挖一格（今天还剩 " + BC.leftDig + " 次）";
    if (u) u.textContent = "埋东西（今天还剩 " + BC.leftBury + " 次）";
  }
  function bcStatus() {
    bcApi("beach_status", { p_client_id: bcClientId() }).then(function (r) {
      if (r && r.ok) {
        BC.leftDig = r.dig_left; BC.leftBury = r.bury_left;
        bcRender();
        bcMsg("沙滩上现在埋着 " + r.buried_count + " 件东西。");
      }
    }).catch(function () {});
  }
  function bcDig() {
    if (BC.busy) return;
    if (BC.leftDig <= 0) { bcMsg("铲子今天挖不动了，明天再来。", "bad"); return; }
    BC.busy = true;
    var cell = BC.cell || (1 + Math.floor(Math.random() * 12));
    bcMsg("下铲…… 第 " + cell + " 格");
    bcApi("beach_dig", { p_client_id: bcClientId(), p_cell: cell }).then(function (r) {
      BC.busy = false;
      if (!r || !r.ok) {
        if (r && r.reason === "no_digs_left") { BC.leftDig = 0; bcRender(); }
        bcMsg("这一铲没挖成：" + ((r && r.reason) || "网络不对"), "bad");
        return;
      }
      BC.leftDig = r.left; BC.cell = 0; bcRender();
      if (!r.found) { bcMsg("第 " + cell + " 格只有湿沙子。", ""); return; }
      if (r.kind === "hp") {
        SCH.hp = Math.min(100, SCH.hp + (r.reward || 15));
        bcMsg("挖到一张饭卡，吃了顿免费的，体力 +" + (r.reward || 15) + "。", "good");
      } else if (r.kind === "coin") {
        SCH.money = (SCH.money || 0) + (r.reward || 3);
        bcMsg("挖到 " + r.item + "，钱 +" + (r.reward || 3) + "。", "good");
      } else {
        schGive(r.item);
        bcMsg("挖到：" + r.item + "。", "good");
        schLine("你在沙滩第 " + cell + " 格挖到" + r.item + "。", "good");
      }
      schSave();
    }).catch(function () { BC.busy = false; bcMsg("网络没连上，等会儿再试。", "bad"); });
  }
  var BC_OK_ITEMS = ["学生证", "饭卡", "校园卡", "一枚硬币", "旧拖鞋", "半块橡皮", "贝壳", "玻璃瓶里的纸条", "公交卡", "零钱"];
  function bcBury() {
    if (BC.busy) return;
    if (BC.leftBury <= 0) { bcMsg("今天埋的次数用完了。", "bad"); return; }
    var cell = BC.cell;
    if (!cell) { bcMsg("先选一个格子再埋。", "bad"); return; }
    var pick = null;
    for (var i = 0; i < SCH.items.length; i++) {
      if (BC_OK_ITEMS.indexOf(SCH.items[i]) >= 0) { pick = SCH.items[i]; break; }
    }
    if (!pick) { bcMsg("身上的东西都不能埋在这里。", "bad"); return; }
    BC.busy = true;
    bcApi("beach_bury", { p_client_id: bcClientId(), p_cell: cell, p_item: pick }).then(function (r) {
      BC.busy = false;
      if (!r || !r.ok) {
        if (r && r.reason === "no_burys_left") { BC.leftBury = 0; bcRender(); }
        bcMsg("没埋进去：" + ((r && r.reason) || "网络不对"), "bad");
        return;
      }
      SCH.items = SCH.items.filter(function (x) { return x !== pick; });
      BC.leftBury = r.left; BC.cell = 0; bcRender();
      schLine("你把" + pick + "埋进了沙滩第 " + cell + " 格，等有缘人来挖。", "");
      bcMsg("埋好了：第 " + cell + " 格，" + pick + "。", "good");
      schSave(); schRender();
    }).catch(function () { BC.busy = false; bcMsg("网络没连上，等会儿再试。", "bad"); });
  }
"""

RENDER_ANCHOR = '    document.getElementById("sbItems").textContent = SCH.items.length ? ("身上：" + SCH.items.join("、")) : "身上没东西";'
RENDER_ADD = RENDER_ANCHOR + """
    var bcb = document.getElementById("sbBeach");
    if (bcb) bcb.hidden = SCH.at !== "beach";
    if (SCH.at === "beach" && bcb && !bcb.hidden) bcRender();"""

BIND_ANCHOR = '  document.getElementById("sbClass").addEventListener("click", schClassStart);'
BIND_ADD = BIND_ANCHOR + """
  var bcd = document.getElementById("bcDig"), bcb2 = document.getElementById("bcBury");
  if (bcd) bcd.addEventListener("click", bcDig);
  if (bcb2) bcb2.addEventListener("click", bcBury);"""

TRAVEL_ANCHOR = '    if (SCH.at === id) { schLine("你已经在" + p.name + "了。", ""); return; }'
TRAVEL_ADD = TRAVEL_ANCHOR + """
    if (id === "beach") bcStatus();"""

OPEN_ANCHOR = """    schRender();
    box.scrollIntoView({ behavior: "smooth", block: "start" });"""
OPEN_ADD = """    if (SCH.at === "beach") bcStatus();
    schRender();
    box.scrollIntoView({ behavior: "smooth", block: "start" });"""

PATCHES = [
    ("css", CSS_ANCHOR, CSS_ADD),
    ("html", HTML_ANCHOR, HTML_ADD),
    ("places", PLACES_ANCHOR, PLACES_ADD),
    ("events", EV_ANCHOR, EV_ADD),
    ("js", JS_ANCHOR, JS_ADD),
    ("render", RENDER_ANCHOR, RENDER_ADD),
    ("bind", BIND_ANCHOR, BIND_ADD),
    ("travel", TRAVEL_ANCHOR, TRAVEL_ADD),
    ("open", OPEN_ANCHOR, OPEN_ADD),
]

TARGETS = ["index.html", "网页版/index.html", "安卓/assets/index.html"]


def main():
    changed = 0
    for path in TARGETS:
        try:
            txt = io.open(path, encoding="utf-8").read()
        except FileNotFoundError:
            print("skip missing:", path)
            continue
        if "sbBeach" in txt:
            print("already patched:", path)
            continue
        miss = [n for n, a, _ in PATCHES if a not in txt]
        if miss or txt.count(JS_ANCHOR) != 1:
            print("anchor mismatch, skip:", path, miss)
            continue
        for _, a, b in PATCHES:
            txt = txt.replace(a, b, 1)
        io.open(path, "w", encoding="utf-8").write(txt)
        changed += 1
        print("patched:", path, len(txt))
    print("total changed:", changed)
    return 0


if __name__ == "__main__":
    sys.exit(main())
