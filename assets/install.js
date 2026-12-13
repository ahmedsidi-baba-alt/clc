/* زرّ «تثبيت التطبيق» المشترك بين تطبيق التلاميذ ولوحة المدرسة.
   • أندرويد (Chrome وما يشبهه): يفتح نافذة التثبيت الرسميّة مباشرة.
   • آيفون وآيباد: لا تسمح Apple للمواقع بالتثبيت التلقائيّ، فيُعرض دليل قصير (مشاركة ← إضافة إلى الشاشة الرئيسيّة).
   لا يحفظ شيئًا على الجهاز ولا يعمل دون اتّصال: الأيقونة تفتح الموقع نفسه من الإنترنت. */
(function(){
  "use strict";
  var deferred = null, subs = [];
  var ua = navigator.userAgent || "";
  var isIOS = /iPhone|iPad|iPod/.test(ua) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
  var inApp = /FBAN|FBAV|Instagram|Line\/|Snapchat|TikTok|WhatsApp/i.test(ua);
  var standalone = function(){ return (window.matchMedia && matchMedia("(display-mode: standalone)").matches) || navigator.standalone === true; };
  var notify = function(){ subs.forEach(function(f){ try{ f(); }catch(e){} }); };

  window.addEventListener("beforeinstallprompt", function(e){ e.preventDefault(); deferred = e; notify(); });
  window.addEventListener("appinstalled", function(){ deferred = null; close(); notify(); });

  var css = ".ai-btn{display:inline-flex;align-items:center;justify-content:center;gap:8px;border:0;border-radius:999px;padding:0 20px;min-height:46px;background:#1B2A7A;color:#fff;font:600 15px var(--fh,system-ui);cursor:pointer;transition:transform .2s ease,box-shadow .2s ease,background .2s ease}"+
    ".ai-btn:hover{transform:translateY(-2px);box-shadow:0 10px 22px -12px rgba(27,42,122,.6)}.ai-btn:active{transform:scale(.97)}.ai-btn:focus-visible{outline:2px solid #E9A23B;outline-offset:3px}"+
    ".ai-btn svg{width:20px;height:20px;flex:none}"+
    ".ai-ov{position:fixed;inset:0;z-index:2147483000;background:rgba(14,18,52,.55);display:flex;align-items:flex-end;justify-content:center;padding:12px;animation:ai-f .2s ease}"+
    ".ai-sh{width:min(440px,100%);background:#fff;color:#141B4D;border-radius:26px;padding:22px 20px calc(18px + env(safe-area-inset-bottom,0px));box-shadow:0 30px 60px -20px rgba(0,0,0,.45);animation:ai-u .28s cubic-bezier(.2,.8,.2,1);font:15px/1.7 var(--fb,system-ui);direction:rtl;text-align:right}"+
    ".ai-sh h2{margin:0 0 4px;font:600 19px var(--fh,system-ui)}.ai-sh p{margin:0 0 14px;color:#56618A;font-size:14px}"+
    ".ai-st{list-style:none;margin:0 0 16px;padding:0;display:grid;gap:10px}.ai-st li{display:flex;align-items:center;gap:12px;background:#F2F5FB;border-radius:16px;padding:10px 12px}"+
    ".ai-st .n{flex:none;width:26px;height:26px;border-radius:50%;background:#1B2A7A;color:#fff;display:grid;place-items:center;font:600 13px var(--fh,system-ui)}"+
    ".ai-st .k{flex:none;display:grid;place-items:center;width:34px;height:34px;border-radius:10px;background:#fff;color:#0A84FF;box-shadow:0 0 0 1px #DCE3F0}.ai-st .k svg{width:20px;height:20px}"+
    ".ai-st b{font-weight:600}.ai-x{width:100%;border:0;border-radius:999px;min-height:46px;background:#E9F0FA;color:#1B2A7A;font:600 15px var(--fh,system-ui);cursor:pointer}"+
    "@keyframes ai-f{from{opacity:0}}@keyframes ai-u{from{transform:translateY(30px);opacity:0}}"+
    "@media (prefers-reduced-motion:reduce){.ai-ov,.ai-sh{animation:none}.ai-btn{transition:none}.ai-btn:hover{transform:none}}";
  var st = document.createElement("style"); st.textContent = css; (document.head || document.documentElement).appendChild(st);

  var I = {
    dl: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="6.5" y="2.5" width="11" height="19" rx="2.5"/><path d="M12 8v6M9.5 11.5 12 14l2.5-2.5M10.5 18.5h3"/></svg>',
    share: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3v12M8 7l4-4 4 4"/><path d="M7 11H6a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-6a2 2 0 0 0-2-2h-1"/></svg>',
    plus: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="4" y="4" width="16" height="16" rx="4"/><path d="M12 8.5v7M8.5 12h7"/></svg>',
    dots: '<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><circle cx="12" cy="5.5" r="1.7"/><circle cx="12" cy="12" r="1.7"/><circle cx="12" cy="18.5" r="1.7"/></svg>',
    ok: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>'
  };
  var step = function(n, icon, html){ return '<li><span class="n">'+n+'</span>'+(icon?'<span class="k">'+I[icon]+'</span>':'')+'<span>'+html+'</span></li>'; };

  function close(){ var o = document.querySelector(".ai-ov"); if(o) o.remove(); }
  function sheet(title, lead, steps){
    close();
    var o = document.createElement("div"); o.className = "ai-ov";
    o.innerHTML = '<div class="ai-sh" role="dialog" aria-modal="true" aria-labelledby="ai-t"><h2 id="ai-t">'+title+'</h2><p>'+lead+'</p><ol class="ai-st">'+steps+'</ol><button type="button" class="ai-x">حسنًا</button></div>';
    o.addEventListener("click", function(e){ if(e.target === o || e.target.classList.contains("ai-x")) close(); });
    document.addEventListener("keydown", function esc(e){ if(e.key === "Escape"){ close(); document.removeEventListener("keydown", esc); } });
    document.body.appendChild(o); o.querySelector(".ai-x").focus();
  }

  async function install(){
    if(deferred){
      var d = deferred; deferred = null;
      try{ await d.prompt(); var r = await d.userChoice; if(r && r.outcome !== "accepted") deferred = d; }catch(e){}
      notify(); return;
    }
    if(isIOS && inApp) return sheet("افتح الصفحة في Safari أوّلًا", "لا يمكن إضافة الأيقونة من داخل هذا التطبيق.",
      step(1, "dots", "اضغط زرّ القائمة <b>⋯</b> أعلى الشاشة أو أسفلها.") + step(2, "", "اختر <b>فتح في Safari</b>.") + step(3, "dl", "في Safari، اضغط <b>تثبيت التطبيق</b> من جديد."));
    if(isIOS) return sheet("أضف التطبيق إلى شاشة هاتفك", "خطوتان في Safari، ثمّ تجد الأيقونة بين تطبيقاتك.",
      step(1, "share", "اضغط زرّ <b>المشاركة</b> أسفل الشاشة (أو أعلاها في الآيباد).") +
      step(2, "plus", "مرّر القائمة واختر <b>إضافة إلى الشاشة الرئيسيّة</b>.") +
      step(3, "ok", "اضغط <b>إضافة</b> أعلى الشاشة."));
    return sheet("أضف التطبيق إلى شاشة هاتفك", "إن لم تظهر نافذة التثبيت، يمكنك إضافته من قائمة المتصفّح:",
      step(1, "dots", "اضغط زرّ القائمة <b>⋮</b> أعلى المتصفّح.") +
      step(2, "dl", "اختر <b>تثبيت التطبيق</b> أو <b>إضافة إلى الشاشة الرئيسيّة</b>.") +
      step(3, "ok", "أكّد بالضغط على <b>تثبيت</b>."));
  }

  window.AppInstall = {
    installed: standalone,                        // يعمل الآن من الأيقونة؟
    show: function(){ return !standalone(); },    // هل نعرض الزرّ؟
    button: function(label){ return standalone() ? "" : '<button type="button" class="ai-btn" onclick="AppInstall.install()">'+I.dl+'<span>'+(label||"تثبيت التطبيق")+'</span></button>'; },
    install: install,
    onChange: function(f){ subs.push(f); }
  };
})();
