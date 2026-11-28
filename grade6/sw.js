/* عامل الخدمة: يجعل التطبيق يعمل دون اتّصال، ويضيف زرّ العودة إلى التطبيق داخل الدروس */
const VERSION = "emch-v3";
const CORE = ["./", "./index.html", "./config.js", "./prep-data.js", "./school-logo.jpg", "./manifest.webmanifest",
  "./icons/icon-192.png", "./icons/icon-512.png", "./icons/icon-180.png"];
const NETWORK_FIRST = /\/(index\.html|config\.js|prep-data\.js|admin\.html|manifest\.webmanifest)?$/;

self.addEventListener("install", e => {
  e.waitUntil(caches.open(VERSION).then(c => c.addAll(CORE)).then(() => self.skipWaiting()));
});
self.addEventListener("activate", e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== VERSION && k.startsWith("emch-")).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});

const scopeURL = () => new URL(self.registration.scope);
const isLesson = url => url.pathname.endsWith(".html") && !/\/(index|admin)\.html$/.test(url.pathname) && url.pathname.startsWith(scopeURL().pathname);

// زرّ صغير يظهر داخل الدرس عند تشغيل التطبيق مثبّتًا (حيث لا يوجد زرّ رجوع في المتصفّح)
const BACK = (home) => `<script>(function(){try{var sa=(window.matchMedia&&matchMedia('(display-mode: standalone)').matches)||navigator.standalone;if(!sa)return;
var a=document.createElement('a');a.href=${JSON.stringify(home)};a.setAttribute('aria-label','العودة إلى التطبيق');a.textContent='⌂';
a.style.cssText='position:fixed;z-index:2147483000;left:12px;bottom:calc(14px + env(safe-area-inset-bottom,0px));width:48px;height:48px;border-radius:16px;background:#1C1957;color:#fff;font:700 26px/48px system-ui;text-align:center;text-decoration:none;box-shadow:0 6px 18px rgba(0,0,0,.25);opacity:.92';
document.addEventListener('DOMContentLoaded',function(){document.body.appendChild(a)});if(document.body)document.body.appendChild(a);}catch(e){}})();</script>`;

async function withBackButton(res) {
  if (!res || !res.ok) return res;
  const type = res.headers.get("content-type") || "";
  if (!type.includes("text/html")) return res;
  const html = await res.text();
  const home = new URL("index.html", scopeURL()).href;
  const out = html.includes("</head>") ? html.replace("</head>", BACK(home) + "</head>") : BACK(home) + html;
  return new Response(out, { status: res.status, headers: { "content-type": "text/html; charset=utf-8" } });
}

self.addEventListener("fetch", e => {
  const req = e.request;
  if (req.method !== "GET") return;
  const url = new URL(req.url);
  // الخطوط من Google: من الذاكرة أوّلًا
  if (/fonts\.(googleapis|gstatic)\.com$/.test(url.hostname)) {
    e.respondWith(caches.open(VERSION).then(async c => (await c.match(req)) || fetch(req).then(r => { c.put(req, r.clone()); return r; })));
    return;
  }
  if (url.origin !== location.origin) return;
  // ملفّات التطبيق الأساسيّة: الشبكة أوّلًا (لتصل التحديثات)، ثمّ الذاكرة دون اتّصال
  if (NETWORK_FIRST.test(url.pathname)) {
    e.respondWith(fetch(req).then(r => { if (r.ok) caches.open(VERSION).then(c => c.put(req, r.clone())); return r; })
      .catch(() => caches.match(req, { ignoreSearch: true }).then(r => r || caches.match("./index.html"))));
    return;
  }
  // الدروس والصور: من الذاكرة أوّلًا، مع تحديث في الخلفيّة
  e.respondWith(caches.open(VERSION).then(async c => {
    const hit = await c.match(req, { ignoreSearch: true });
    const net = fetch(req).then(r => { if (r.ok) c.put(req, r.clone()); return r; }).catch(() => null);
    const res = hit || await net || new Response("دون اتّصال: لم يُنزَّل هذا الملفّ بعد.", { status: 503, headers: { "content-type": "text/plain; charset=utf-8" } });
    return isLesson(url) ? withBackButton(res.clone ? res.clone() : res) : res;
  }));
});

// تنزيل كلّ الدروس والصور للعمل دون اتّصال
self.addEventListener("message", e => {
  if (!e.data || e.data.type !== "cache-all") return;
  const urls = e.data.urls || [];
  const port = e.ports[0];
  e.waitUntil((async () => {
    const c = await caches.open(VERSION); let done = 0, failed = 0;
    for (let i = 0; i < urls.length; i += 6) {
      await Promise.all(urls.slice(i, i + 6).map(async u => {
        try { if (!(await c.match(u))) { const r = await fetch(u); if (r.ok) await c.put(u, r); else failed++; } } catch (err) { failed++; }
        done++;
      }));
      port && port.postMessage({ done, total: urls.length, failed });
    }
    port && port.postMessage({ done, total: urls.length, failed, finished: true });
  })());
});
