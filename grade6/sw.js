/* عامل الخدمة (الإصدار 4): لا يحفظ شيئًا على الجهاز؛ التطبيق يحتاج إلى الإنترنت.
   يحذف ما حُفظ سابقًا، ويُبقي فقط زرّ العودة إلى التطبيق داخل الدروس لمن ثبّته من قبل. */
const VERSION = "emch-v4-online";
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", e => {
  e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k.startsWith("emch-")).map(k => caches.delete(k)))).then(() => self.clients.claim()));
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
  if (url.origin !== location.origin || !isLesson(url)) return;   // كلّ شيء آخر من الشبكة مباشرة
  e.respondWith(fetch(req).then(withBackButton).catch(() =>
    new Response("<!doctype html><meta charset=utf-8><body dir=rtl style='font:18px system-ui;padding:24px'>أحتاج إلى الاتّصال بالإنترنت لفتح الدرس.", { status: 503, headers: { "content-type": "text/html; charset=utf-8" } })));
});
