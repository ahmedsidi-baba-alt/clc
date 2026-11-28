-- =====================================================================
--  مساري إلى الإعداديّة · مجمع مدارس الحاج امحمد شالانج
--  إعداد قاعدة البيانات في Supabase (يُشغَّل مرّة واحدة في SQL Editor)
--
--  المبدأ: لا يصل أحد إلى الجداول مباشرة. كلّ قراءة وكتابة تمرّ عبر
--  دوالّ آمنة تتحقّق من هويّة المتّصل:
--   • التلميذ: اسم مستخدم + رمز سرّيّ (6 أرقام) تُصدره المدرسة.
--   • الطاقم: حساب Supabase (بريد + كلمة مرور) بدور مدير أو معلّم.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- الجداول ----------
create table if not exists public.classes (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,                 -- مثال: السادسة أ
  code        text not null unique,          -- مثال: 6a (يبدأ به اسم المستخدم)
  created_at  timestamptz not null default now()
);

create table if not exists public.staff (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  email       text not null,
  full_name   text not null default '',
  role        text not null check (role in ('admin','teacher')),
  created_at  timestamptz not null default now()
);

create table if not exists public.class_teachers (
  class_id    uuid not null references public.classes(id) on delete cascade,
  user_id     uuid not null references public.staff(user_id) on delete cascade,
  primary key (class_id, user_id)
);

create table if not exists public.students (
  id           uuid primary key default gen_random_uuid(),
  class_id     uuid not null references public.classes(id) on delete restrict,
  full_name    text not null,
  username     text not null unique,
  pin_hash     text not null,
  active       boolean not null default true,
  failed       int not null default 0,
  locked_until timestamptz,
  created_at   timestamptz not null default now(),
  last_seen    timestamptz,
  student_no   text not null default ''        -- رقم التلميذ في سجلّات المدرسة (اختياريّ)
);
alter table public.students add column if not exists student_no text not null default '';
create index if not exists students_class_idx on public.students(class_id);

create table if not exists public.student_sessions (
  token       uuid primary key default gen_random_uuid(),
  student_id  uuid not null references public.students(id) on delete cascade,
  device      text,
  created_at  timestamptz not null default now(),
  last_used   timestamptz not null default now()
);

create table if not exists public.test_results (
  student_id  uuid not null references public.students(id) on delete cascade,
  test_id     text not null,
  best        real not null,
  last        real not null,
  n           int  not null default 1,
  d           bigint not null default 0,      -- وقت آخر محاولة (ميلّي ثانية)
  updated_at  timestamptz not null default now(),
  primary key (student_id, test_id)
);

create table if not exists public.lesson_progress (
  student_id  uuid not null references public.students(id) on delete cascade,
  k           text not null,                  -- مفتاح الدرس في المتصفّح
  p           real not null default 0,        -- نسبة الإنجاز 0..1
  m           real,                           -- الإتقان من المحاولة الأولى 0..1
  state       text,                           -- حالة الدرس الكاملة (لاستعادتها على جهاز آخر)
  updated_at  timestamptz not null default now(),
  primary key (student_id, k)
);
create index if not exists lesson_progress_upd_idx on public.lesson_progress(student_id, updated_at);

create table if not exists public.student_meta (
  student_id  uuid primary key references public.students(id) on delete cascade,
  days        jsonb not null default '[]'::jsonb,   -- أيّام التدرّب
  seen        jsonb not null default '[]'::jsonb,   -- الأوسمة التي ظهرت
  updated_at  timestamptz not null default now()
);

-- الأمان: تفعيل RLS بلا سياسات = لا وصول مباشر لأيّ دور. الدوالّ أدناه وحدها تقرأ وتكتب.
alter table public.classes          enable row level security;
alter table public.staff            enable row level security;
alter table public.class_teachers   enable row level security;
alter table public.students         enable row level security;
alter table public.student_sessions enable row level security;
alter table public.test_results     enable row level security;
alter table public.lesson_progress  enable row level security;
alter table public.student_meta     enable row level security;

-- ---------- دوالّ مساعدة ----------
create or replace function public._is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from staff where user_id = auth.uid() and role = 'admin');
$$;

create or replace function public._is_staff() returns boolean
language sql stable security definer set search_path = public as $$
  select exists(select 1 from staff where user_id = auth.uid());
$$;

create or replace function public._can_see_class(p_class uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public._is_admin() or exists(select 1 from class_teachers where class_id = p_class and user_id = auth.uid());
$$;

create or replace function public._new_pin() returns text
language sql volatile set search_path = public, extensions as $$
  select lpad(((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint % 1000000))::text, 6, '0');
$$;

create or replace function public._student_from_token(p_token uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare sid uuid;
begin
  select s.student_id into sid from student_sessions s join students st on st.id = s.student_id
   where s.token = p_token and st.active and s.created_at > now() - interval '365 days';
  if sid is null then raise exception 'SESSION_INVALID' using errcode = 'P0001'; end if;
  update student_sessions set last_used = now() where token = p_token;
  update students set last_seen = now() where id = sid;
  return sid;
end $$;

create or replace function public._student_data(sid uuid, p_since timestamptz) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'tests',   coalesce((select jsonb_object_agg(test_id, jsonb_build_object('best',best,'last',last,'n',n,'d',d)) from test_results where student_id = sid), '{}'::jsonb),
    'days',    coalesce((select days from student_meta where student_id = sid), '[]'::jsonb),
    'seen',    coalesce((select seen from student_meta where student_id = sid), '[]'::jsonb),
    'lessons', coalesce((select jsonb_agg(jsonb_build_object('k',k,'p',p,'m',m,'s',state)) from lesson_progress
                          where student_id = sid and (p_since is null or updated_at > p_since)), '[]'::jsonb),
    'now',     now()
  );
$$;

-- =====================================================================
--  دوالّ التلميذ (متاحة للتطبيق دون حساب Supabase)
-- =====================================================================
create or replace function public.student_login(p_username text, p_pin text, p_device text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st students%rowtype; tok uuid; cname text;
begin
  select * into st from students where username = lower(trim(p_username));
  if not found or not st.active then
    perform pg_sleep(0.4);
    return jsonb_build_object('error', 'LOGIN_FAILED');
  end if;
  if st.locked_until is not null and st.locked_until > now() then
    return jsonb_build_object('error', 'LOCKED');
  end if;
  if st.pin_hash <> crypt(trim(p_pin), st.pin_hash) then
    -- يُسجَّل الخطأ ثمّ يُعاد الردّ (لا استثناء، كي لا يُلغى التسجيل)؛ خمس محاولات خاطئة = قفل 15 دقيقة
    update students set
      locked_until = case when failed + 1 >= 5 then now() + interval '15 minutes' else null end,
      failed       = case when failed + 1 >= 5 then 0 else failed + 1 end
     where id = st.id;
    perform pg_sleep(0.4);
    return jsonb_build_object('error', 'LOGIN_FAILED');
  end if;
  update students set failed = 0, locked_until = null, last_seen = now() where id = st.id;
  insert into student_sessions(student_id, device) values (st.id, left(p_device, 120)) returning token into tok;
  select name into cname from classes where id = st.class_id;
  return jsonb_build_object('token', tok,
    'student', jsonb_build_object('id', st.id, 'name', st.full_name, 'username', st.username, 'class', cname),
    'data', public._student_data(st.id, null));
end $$;

create or replace function public.student_sync(p_token uuid, p_tests jsonb, p_days jsonb, p_seen jsonb, p_lessons jsonb, p_since timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare sid uuid; tk text; v jsonb;
begin
  sid := public._student_from_token(p_token);
  -- الاختبارات: أفضل نتيجة تبقى، وآخر محاولة بحسب الوقت
  if jsonb_typeof(p_tests) = 'object' then
    for tk, v in select * from jsonb_each(p_tests) loop
      continue when length(tk) > 40;
      insert into test_results(student_id, test_id, best, last, n, d)
      values (sid, tk, least(1, greatest(0, (v->>'best')::real)), least(1, greatest(0, coalesce((v->>'last')::real, (v->>'best')::real))),
              greatest(1, coalesce((v->>'n')::int, 1)), coalesce((v->>'d')::bigint, 0))
      on conflict (student_id, test_id) do update set
        best = greatest(test_results.best, excluded.best),
        last = case when excluded.d >= test_results.d then excluded.last else test_results.last end,
        n    = greatest(test_results.n, excluded.n),
        d    = greatest(test_results.d, excluded.d),
        updated_at = now();
    end loop;
  end if;
  -- الدروس: يُحفظ الأكثر تقدّمًا
  if jsonb_typeof(p_lessons) = 'array' then
    for v in select * from jsonb_array_elements(p_lessons) loop
      continue when length(v->>'k') > 80 or length(coalesce(v->>'s','')) > 60000;
      insert into lesson_progress(student_id, k, p, m, state)
      values (sid, v->>'k', least(1, greatest(0, coalesce((v->>'p')::real, 0))), (v->>'m')::real, v->>'s')
      on conflict (student_id, k) do update set
        p = excluded.p, m = excluded.m, state = excluded.state, updated_at = now()
        where excluded.p >= lesson_progress.p;
    end loop;
  end if;
  -- الأيّام والأوسمة: اتّحاد
  insert into student_meta(student_id, days, seen) values (sid, '[]', '[]') on conflict do nothing;
  update student_meta set
    days = (select coalesce(jsonb_agg(x order by x), '[]') from (select distinct x from (
              select jsonb_array_elements_text(days) x union select jsonb_array_elements_text(case when jsonb_typeof(p_days)='array' then p_days else '[]' end)) a
            order by x desc limit 400) b),
    seen = (select coalesce(jsonb_agg(distinct x), '[]') from (
              select jsonb_array_elements_text(seen) x union select jsonb_array_elements_text(case when jsonb_typeof(p_seen)='array' then p_seen else '[]' end)) c),
    updated_at = now()
   where student_id = sid;
  return public._student_data(sid, p_since);
end $$;

create or replace function public.student_logout(p_token uuid) returns void
language sql security definer set search_path = public as $$
  delete from student_sessions where token = p_token;
$$;

-- =====================================================================
--  دوالّ الطاقم (تتطلّب تسجيل الدخول بحساب Supabase)
-- =====================================================================
create or replace function public.staff_me() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r staff%rowtype;
begin
  select * into r from staff where user_id = auth.uid();
  if not found then raise exception 'NOT_STAFF' using errcode = 'P0001'; end if;
  return jsonb_build_object('id', r.user_id, 'email', r.email, 'name', r.full_name, 'role', r.role);
end $$;

-- نظرة عامّة: لكلّ قسم أرقام سريعة تُحسب في قاعدة البيانات
create or replace function public.staff_overview() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public._is_staff() then raise exception 'NOT_STAFF' using errcode = 'P0001'; end if;
  return coalesce((select jsonb_agg(row_to_json(t) order by t.code) from (
    select c.id, c.name, c.code,
      (select count(*) from students s where s.class_id = c.id and s.active) as students,
      (select count(*) from students s where s.class_id = c.id and s.active and s.last_seen > now() - interval '7 days') as active7,
      (select count(*) from test_results r join students s on s.id = r.student_id where s.class_id = c.id) as tests_taken,
      (select avg(r.best) from test_results r join students s on s.id = r.student_id where s.class_id = c.id) as avg_best,
      (select count(*) from lesson_progress l join students s on s.id = l.student_id where s.class_id = c.id and l.p >= 0.9) as lessons_done,
      (select coalesce(jsonb_agg(jsonb_build_object('id', st.user_id, 'name', st.full_name, 'email', st.email)), '[]') from class_teachers ct join staff st on st.user_id = ct.user_id where ct.class_id = c.id) as teachers
    from classes c where public._can_see_class(c.id)) t), '[]'::jsonb);
end $$;

-- بيانات قسم كاملة (التلاميذ ونتائجهم وتقدّمهم) — تُحسب الجاهزيّة في المتصفّح بالمنطق نفسه الذي يستعمله التطبيق
create or replace function public.staff_class_data(p_class uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public._can_see_class(p_class) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  return jsonb_build_object(
    'class',    (select jsonb_build_object('id', id, 'name', name, 'code', code) from classes where id = p_class),
    'students', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'username', username, 'no', student_no, 'active', active, 'last_seen', last_seen, 'created_at', created_at) order by full_name) from students where class_id = p_class), '[]'),
    'tests',    coalesce((select jsonb_agg(jsonb_build_array(r.student_id, r.test_id, r.best, r.last, r.n, r.d)) from test_results r join students s on s.id = r.student_id where s.class_id = p_class), '[]'),
    'lessons',  coalesce((select jsonb_agg(jsonb_build_array(l.student_id, l.k, l.p, l.m)) from lesson_progress l join students s on s.id = l.student_id where s.class_id = p_class), '[]'),
    'days',     coalesce((select jsonb_object_agg(m.student_id, m.days) from student_meta m join students s on s.id = m.student_id where s.class_id = p_class), '{}')
  );
end $$;

-- إضافة تلاميذ إلى قسم: تُولَّد أسماء المستخدمين والرموز السرّيّة، وتُعاد الرموز مرّة واحدة للطباعة
create or replace function public.staff_add_students(p_class uuid, p_names text[])
returns table(student_id uuid, full_name text, username text, pin text)
language plpgsql security definer set search_path = public, extensions as $$
declare c classes%rowtype; nm text; num int; un text; pn text; sid uuid;
begin
  if not public._can_see_class(p_class) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  select * into c from classes where id = p_class;
  select coalesce(max((regexp_match(s.username, '-(\d+)$'))[1]::int), 0) into num from students s where s.class_id = p_class;
  foreach nm in array p_names loop
    nm := trim(regexp_replace(nm, '\s+', ' ', 'g'));
    continue when nm = '';
    loop
      num := num + 1; un := lower(c.code) || '-' || lpad(num::text, 2, '0');
      exit when not exists(select 1 from students s where s.username = un);
    end loop;
    pn := public._new_pin();
    insert into students(class_id, full_name, username, pin_hash) values (p_class, left(nm, 120), un, crypt(pn, gen_salt('bf', 8))) returning id into sid;
    student_id := sid; full_name := nm; username := un; pin := pn; return next;
  end loop;
end $$;

-- إضافة تلاميذ من جدول (رقم التلميذ + الاسم)؛ يتجاهل رقمًا مسجَّلًا من قبل
create or replace function public.staff_add_students_rows(p_class uuid, p_rows jsonb)
returns table(student_id uuid, full_name text, username text, pin text, student_no text, skipped boolean)
language plpgsql security definer set search_path = public, extensions as $$
declare c classes%rowtype; r jsonb; nm text; sno text; num int; un text; pn text; sid uuid;
begin
  if not public._can_see_class(p_class) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) > 500 then raise exception 'TOO_MANY' using errcode = 'P0001'; end if;
  select * into c from classes where id = p_class;
  select coalesce(max((regexp_match(s.username, '-(\d+)$'))[1]::int), 0) into num from students s where s.class_id = p_class;
  for r in select * from jsonb_array_elements(p_rows) loop
    nm := left(trim(regexp_replace(coalesce(r->>'name',''), '\s+', ' ', 'g')), 120);
    sno := left(trim(coalesce(r->>'no','')), 40);
    continue when nm = '';
    if sno <> '' then
      select s.id, s.full_name, s.username into sid, full_name, username from students s where s.student_no = sno limit 1;
      if found then student_id := sid; pin := null; student_no := sno; skipped := true; return next; continue; end if;
    end if;
    loop
      num := num + 1; un := lower(c.code) || '-' || lpad(num::text, 2, '0');
      exit when not exists(select 1 from students s where s.username = un);
    end loop;
    pn := public._new_pin();
    insert into students(class_id, full_name, username, pin_hash, student_no) values (p_class, nm, un, crypt(pn, gen_salt('bf', 8)), sno) returning id into sid;
    student_id := sid; full_name := nm; username := un; pin := pn; student_no := sno; skipped := false; return next;
  end loop;
end $$;

create or replace function public.staff_reset_pin(p_student uuid) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare cid uuid; pn text;
begin
  select class_id into cid from students where id = p_student;
  if cid is null or not public._can_see_class(cid) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  pn := public._new_pin();
  update students set pin_hash = crypt(pn, gen_salt('bf', 8)), failed = 0, locked_until = null where id = p_student;
  delete from student_sessions where student_id = p_student;   -- تسجيل الخروج من كلّ الأجهزة
  return pn;
end $$;

create or replace function public.staff_update_student(p_student uuid, p_name text, p_active boolean) returns void
language plpgsql security definer set search_path = public as $$
declare cid uuid;
begin
  select class_id into cid from students where id = p_student;
  if cid is null or not public._can_see_class(cid) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  update students set full_name = coalesce(nullif(trim(p_name), ''), full_name), active = coalesce(p_active, active) where id = p_student;
  if p_active = false then delete from student_sessions where student_id = p_student; end if;
end $$;

-- حذف تلميذ نهائيًّا مع كلّ بياناته (المدير فقط)
create or replace function public.admin_delete_student(p_student uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  delete from students where id = p_student;
end $$;

create or replace function public.admin_save_class(p_id uuid, p_name text, p_code text) returns uuid
language plpgsql security definer set search_path = public as $$
declare cid uuid; cd text := lower(regexp_replace(trim(p_code), '[^a-zA-Z0-9]', '', 'g'));
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if cd = '' then raise exception 'BAD_CODE' using errcode = 'P0001'; end if;
  if p_id is null then insert into classes(name, code) values (trim(p_name), cd) returning id into cid;
  else update classes set name = trim(p_name) where id = p_id returning id into cid; end if;  -- لا يتغيّر الرمز بعد الإنشاء
  return cid;
end $$;

create or replace function public.admin_delete_class(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if exists(select 1 from students where class_id = p_id) then raise exception 'CLASS_NOT_EMPTY' using errcode = 'P0001'; end if;
  delete from classes where id = p_id;
end $$;

-- الطاقم: يُنشأ الحساب أوّلًا في Supabase (Authentication ← Add user)، ثمّ يُضاف هنا بدوره
create or replace function public.admin_list_staff() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.user_id, 'email', s.email, 'name', s.full_name, 'role', s.role,
           'classes', coalesce((select jsonb_agg(ct.class_id) from class_teachers ct where ct.user_id = s.user_id), '[]')) order by s.role, s.full_name) from staff s), '[]');
end $$;

create or replace function public.admin_save_staff(p_email text, p_name text, p_role text, p_classes uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare uid uuid;
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if p_role not in ('admin','teacher') then raise exception 'BAD_ROLE' using errcode = 'P0001'; end if;
  select id into uid from auth.users where lower(email) = lower(trim(p_email));
  if uid is null then raise exception 'USER_NOT_FOUND' using errcode = 'P0001'; end if;
  if uid = auth.uid() and p_role <> 'admin' then raise exception 'CANNOT_DEMOTE_SELF' using errcode = 'P0001'; end if;
  insert into staff(user_id, email, full_name, role) values (uid, lower(trim(p_email)), trim(coalesce(p_name, '')), p_role)
    on conflict (user_id) do update set full_name = excluded.full_name, role = excluded.role, email = excluded.email;
  delete from class_teachers where user_id = uid;
  if p_classes is not null then insert into class_teachers(class_id, user_id) select unnest(p_classes), uid on conflict do nothing; end if;
end $$;

create or replace function public.admin_remove_staff(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if p_user = auth.uid() then raise exception 'CANNOT_REMOVE_SELF' using errcode = 'P0001'; end if;
  delete from staff where user_id = p_user;
end $$;

-- أوّل مدير: يُشغَّل مرّة واحدة من SQL Editor فقط (غير متاح للتطبيق)
create or replace function public.make_first_admin(p_email text, p_name text default '') returns text
language plpgsql security definer set search_path = public as $$
declare uid uuid;
begin
  if exists(select 1 from staff where role = 'admin') then return 'يوجد مدير بالفعل؛ أضف الطاقم من لوحة المتابعة.'; end if;
  select id into uid from auth.users where lower(email) = lower(trim(p_email));
  if uid is null then return 'لم يُعثر على هذا البريد في Authentication ← Users. أنشئ المستخدم أوّلًا.'; end if;
  insert into staff(user_id, email, full_name, role) values (uid, lower(trim(p_email)), p_name, 'admin');
  return 'تمّ: هذا الحساب مدير الآن.';
end $$;

-- ---------- الصلاحيات ----------
revoke all on all functions in schema public from public, anon, authenticated;
grant execute on function public.student_login(text, text, text)                              to anon, authenticated;
grant execute on function public.student_sync(uuid, jsonb, jsonb, jsonb, jsonb, timestamptz)  to anon, authenticated;
grant execute on function public.student_logout(uuid)                                          to anon, authenticated;
grant execute on function public.staff_me()                                                    to authenticated;
grant execute on function public.staff_overview()                                              to authenticated;
grant execute on function public.staff_class_data(uuid)                                        to authenticated;
grant execute on function public.staff_add_students(uuid, text[])                              to authenticated;
grant execute on function public.staff_add_students_rows(uuid, jsonb)                          to authenticated;
grant execute on function public.staff_reset_pin(uuid)                                         to authenticated;
grant execute on function public.staff_update_student(uuid, text, boolean)                     to authenticated;
grant execute on function public.admin_delete_student(uuid)                                    to authenticated;
grant execute on function public.admin_save_class(uuid, text, text)                            to authenticated;
grant execute on function public.admin_delete_class(uuid)                                      to authenticated;
grant execute on function public.admin_list_staff()                                            to authenticated;
grant execute on function public.admin_save_staff(text, text, text, uuid[])                    to authenticated;
grant execute on function public.admin_remove_staff(uuid)                                      to authenticated;
-- make_first_admin تبقى لصاحب المشروع وحده (SQL Editor)

-- =====================================================================
--  بعد التشغيل: أنشئ حسابك في Authentication ← Users ← Add user، ثمّ شغّل:
--    select public.make_first_admin('your-email@example.com', 'الاسم');
-- =====================================================================
