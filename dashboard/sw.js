/* عامل خدمة لوحة المدرسة: يجعلها قابلة للتثبيت على الهاتف فقط.
   لا يحفظ شيئًا على الجهاز: كلّ طلب يذهب إلى الشبكة مباشرة، واللوحة تحتاج إلى الإنترنت. */
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", e => e.waitUntil(self.clients.claim()));
self.addEventListener("fetch", e => {
  if (e.request.mode !== "navigate") return;            // الملفّات الأخرى من الشبكة دون تدخّل
  e.respondWith(fetch(e.request).catch(() => new Response(
    "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><body dir=rtl style='font:18px system-ui;padding:24px;color:#141B4D'>لوحة المدرسة تحتاج إلى الاتّصال بالإنترنت. تأكّد من الاتّصال ثمّ أعد المحاولة.",
    { status: 503, headers: { "content-type": "text/html; charset=utf-8" } })));
});
