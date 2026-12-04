/* 逃家游戏离线缓存：第一次打开后，断网也能玩 */
var CACHE = "ehq-v1";
var CORE = [
  "./",
  "./index.html",
  "./about.html",
  "./新手入门.html",
  "./玩法与难度.html",
  "./结局图鉴.html",
  "./存档与账号.html",
  "./模组工坊.html",
  "./常见问题.html",
  "./注册登录.html",
  "./网页版/index.html"
];

self.addEventListener("install", function (e) {
  self.skipWaiting();
  e.waitUntil(
    caches.open(CACHE).then(function (c) {
      return Promise.all(CORE.map(function (u) {
        return c.add(new Request(u, { cache: "reload" })).catch(function () {});
      }));
    })
  );
});

self.addEventListener("activate", function (e) {
  e.waitUntil(
    caches.keys().then(function (ks) {
      return Promise.all(ks.filter(function (k) { return k !== CACHE; })
        .map(function (k) { return caches.delete(k); }));
    }).then(function () { return self.clients.claim(); })
  );
});

self.addEventListener("fetch", function (e) {
  var req = e.request;
  if (req.method !== "GET") return;
  var url = new URL(req.url);
  // 只缓存同源静态页；Supabase 等接口一律放行，不缓存
  if (url.origin !== self.location.origin) return;

  e.respondWith(
    caches.match(req, { ignoreSearch: true }).then(function (hit) {
      if (hit) {
        // 后台顺手更新，下次打开就是新版
        fetch(req).then(function (res) {
          if (res && res.ok) caches.open(CACHE).then(function (c) { c.put(req, res.clone()); });
        }).catch(function () {});
        return hit;
      }
      return fetch(req).then(function (res) {
        if (res && res.ok && (req.destination === "document" || /\.(html|js|css|png|jpg|svg|json)$/.test(url.pathname))) {
          var copy = res.clone();
          caches.open(CACHE).then(function (c) { c.put(req, copy); });
        }
        return res;
      }).catch(function () {
        // 断网且没缓存：给个能看懂的兜底页
        return new Response(
          "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'>" +
          "<body style='font:16px/1.7 -apple-system,sans-serif;padding:40px 22px;background:#f7f3ea;color:#2a2620'>" +
          "<h2 style='margin:0 0 12px'>现在是离线状态</h2>" +
          "<p>这一页还没被缓存过，联网打开一次之后就能离线用了。</p>" +
          "<p style='color:#7a7060'>已经下载的安卓版不受影响，APK 里是完整离线包。</p></body>",
          { headers: { "Content-Type": "text/html; charset=utf-8" } }
        );
      });
    })
  );
});
