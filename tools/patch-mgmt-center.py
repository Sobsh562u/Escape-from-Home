#!/usr/bin/env python3
"""把「举报中心」页升级成「管理中心」：改名 + 加一个直接建玩家的卡片。

走的是数据库 RPC（ehq_admin_create_player），不需要部署任何云函数。
反复跑安全：第二次进来看到已经打好就跳过。
"""
import pathlib

PAGE = pathlib.Path("p7k2m9x/index.html")

RENAMES = [
    ("<title>举报中心</title>", "<title>管理中心</title>"),
    ("<h1>举报中心</h1>", "<h1>管理中心</h1>"),
    ("这个页面不在导航里，搜索引擎也抓不到。进来先对口令，才能看举报、封人。",
     "这个页面不在导航里，搜索引擎也抓不到。进来先对口令：能建号、看举报、封人。"),
]

CARD = '''  <div class="card">
    <b>建一个玩家</b>
    <p class="kv">走的是和网页注册同一条链路（register_player），口令自动哈希，玩家 ID 和钱包一起建好，不用对方自己去注册。</p>
    <p>
      <label>用户名 <input id="npName" style="width:150px" placeholder="比如 小明"></label>
      <label>口令 <input id="npPwd" style="width:150px" placeholder="至少 4 位"></label>
      <button class="primary" id="npGo">建号</button>
      <span class="msg" id="npMsg"></span>
    </p>
  </div>
'''

JS = '''async function createPlayer(){
  const name = el("npName").value.trim();
  const pwd  = el("npPwd").value.trim();
  if(!name){ npSay("先填用户名", "red"); return; }
  if(pwd.length < 4){ npSay("口令至少 4 位", "red"); return; }
  el("npGo").disabled = true; npSay("建号中…");
  const r = await rpc("ehq_admin_create_player", {p_key: PWD, p_name: name, p_password: pwd}).catch(() => null);
  el("npGo").disabled = false;
  if(r && r.ok){
    npSay("建好了：" + name + "，玩家号 " + (r.player_id || "?") + "（口令记得发给对方）", "green");
    el("npName").value = ""; el("npPwd").value = "";
  } else {
    npSay((r && r.msg) || "建号失败：数据库函数可能还没跑，或者口令不对", "red");
  }
}
function npSay(t, cls){ const m = el("npMsg"); if(!m) return; m.className = "msg " + (cls || ""); m.textContent = t; }
if(document.getElementById("npGo")) el("npGo").addEventListener("click", createPlayer);

'''

EXTRA = ["隐私政策.html"]


def rename_extra() -> None:
    for rel in EXTRA:
        f = pathlib.Path(rel)
        if not f.exists():
            continue
        t = f.read_text(encoding="utf-8")
        if "举报中心" not in t:
            continue
        f.write_text(t.replace("举报中心", "管理中心"), encoding="utf-8")
        print(f"renamed in {rel}")


def main() -> int:
    if not PAGE.exists():
        print("page missing")
        return 1
    src = PAGE.read_text(encoding="utf-8")

    if "ehq_admin_create_player" in src:
        print("already patched, nothing to do")
        rename_extra()
        return 0

    for a, b in RENAMES:
        src = src.replace(a, b)

    anchor_main = '  <div id="main" hidden>\n'
    if anchor_main in src and "建一个玩家" not in src:
        src = src.replace(anchor_main, anchor_main + CARD, 1)

    anchor_js = "function el(id){"
    if anchor_js in src:
        src = src.replace(anchor_js, JS + anchor_js, 1)

    PAGE.write_text(src, encoding="utf-8")
    print("patched p7k2m9x/index.html")
    rename_extra()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
