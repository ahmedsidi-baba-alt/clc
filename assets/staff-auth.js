/* جلسة الطاقم المشتركة بين لوحة المدرسة (dashboard) وصفحات المتابعة (grade6/admin.html…)
   نوعان من الدخول:
   • مدير فرع / معلّم: اسم مستخدم + كلمة مرور ← رمز جلسة يُرسل مع كلّ طلب (p_tok)
   • المشرف العامّ: بريد + كلمة مرور عبر Supabase Auth ← رمز JWT يُجدَّد تلقائيًّا */
(function(){
  "use strict";
  const CFG = window.SITE_CONFIG || window.PREP_CONFIG || {};
  const KEY = "emch-staff-session";
  let S = null; try{ S = JSON.parse(localStorage.getItem(KEY)||"null"); }catch(e){}
  if(S && !S.t) S = S.at ? Object.assign({t:"jwt"}, S) : null;      // جلسة من الإصدار الأوّل
  const base = ()=>String(CFG.supabaseUrl||"").replace(/\/+$/,"");
  const save = s=>{ S=s; if(s) localStorage.setItem(KEY, JSON.stringify(s)); else localStorage.removeItem(KEY); };
  const fail = (code, msg)=>Object.assign(new Error(msg||code), {code});
  let onExpired = ()=>{};

  async function authReq(path, body){
    const r = await fetch(base()+path, {method:"POST", headers:{apikey:CFG.supabaseKey, "Content-Type":"application/json"}, body:JSON.stringify(body)});
    const j = await r.json().catch(()=>({})); if(!r.ok) throw fail("AUTH", j.error_description||j.msg); return j;
  }
  const keepJwt = j=>save({t:"jwt", at:j.access_token, rt:j.refresh_token, exp:Date.now()+((j.expires_in||3600)-60)*1000});
  async function refresh(){ keepJwt(await authReq("/auth/v1/token?grant_type=refresh_token", {refresh_token:S.rt})); }
  function expire(){ save(null); onExpired(); return fail("EXPIRED"); }

  async function call(fn, body){
    const r = await fetch(base()+"/rest/v1/rpc/"+fn, {method:"POST",
      headers:{apikey:CFG.supabaseKey, Authorization:"Bearer "+(S&&S.t==="jwt"?S.at:CFG.supabaseKey), "Content-Type":"application/json"}, body:JSON.stringify(body||{})});
    const t = await r.text(); let j=null; try{ j=t?JSON.parse(t):null; }catch(e){}
    return {r, j};
  }
  async function rpc(fn, body, retry){
    body = Object.assign({}, body||{});
    if(S && S.t==="tok") body.p_tok = S.tok;
    if(S && S.t==="jwt" && Date.now()>S.exp){ try{ await refresh(); }catch(e){ throw expire(); } }
    const {r, j} = await call(fn, body);
    if(r.status===401 && S && S.t==="jwt" && !retry){ try{ await refresh(); return rpc(fn, body, true); }catch(e){ throw expire(); } }
    if(!r.ok){
      const code = j && j.message;
      if(S && (code==="SESSION_INVALID" || code==="NOT_STAFF")) throw expire();
      throw fail(code || "HTTP "+r.status);
    }
    return j;
  }
  // يقبل اسم مستخدم أو بريدًا
  async function login(id, password){
    id = String(id||"").trim();
    if(id.includes("@")){
      try{ keepJwt(await authReq("/auth/v1/token?grant_type=password", {email:id, password})); }
      catch(e){ throw fail("LOGIN_FAILED"); }
      try{ return await rpc("staff_me"); }catch(e){ save(null); throw fail(e.code==="EXPIRED"?"NOT_STAFF":e.code); }
    }
    save(null);
    const {r, j} = await call("staff_login", {p_username:id, p_password:password});
    if(!r.ok) throw fail((j&&j.message)||"NETWORK");
    if(j.error) throw fail(j.error);
    save({t:"tok", tok:j.token});
    return j.me;
  }
  async function logout(){
    const s = S; save(null);
    try{
      if(s && s.t==="tok") await call("staff_logout", {p_tok:s.tok});
      if(s && s.t==="jwt") await fetch(base()+"/auth/v1/logout", {method:"POST", headers:{apikey:CFG.supabaseKey, Authorization:"Bearer "+s.at}});
    }catch(e){}
  }
  window.StaffAuth = {
    cfg: CFG,
    configured: ()=>!!(CFG.supabaseUrl && CFG.supabaseKey),
    has: ()=>!!S,
    kind: ()=>S && S.t,
    rpc, login, logout,
    onExpired: f=>{ onExpired = f; },
    ROLES: {super:"المشرف العامّ", branch_admin:"مدير الفرع", teacher:"معلّم"}
  };
})();
