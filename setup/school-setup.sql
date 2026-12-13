-- =====================================================================
--  مجمع مدارس الحاج امحمد شالانج · Groupe Scolaire Hadj M'hamed Challenge
--  قاعدة بيانات المدرسة كاملة (الإصدار 2: الفروع والمستويات وأدوار الطاقم)
--
--  يُشغَّل في Supabase ← SQL Editor. يصلح للحالتين:
--   • مشروع جديد: شغّله وحده.
--   • مشروع شُغّل فيه الإصدار الأوّل (supabase-setup.sql و site-setup.sql):
--     شغّله كما هو؛ ينقل البيانات الموجودة دون حذف التلاميذ ونتائجهم.
--  يمكن تشغيله أكثر من مرّة دون ضرر.
--
--  الأدوار:
--   • super        : المشرف العامّ (يدخل بالبريد عبر Supabase). يرى كلّ شيء ويدير كلّ شيء.
--   • branch_admin : مدير فرع (اسم مستخدم + كلمة مرور). يسجّل التلاميذ في فرعه ويتابعهم
--                    وينشر أخبار فرعه ويتابع طلبات التسجيل لفرعه. يُنشئ معلّمي فرعه ويُسند إليهم
--                    أقسام فرعه وموادّها. لا يُنشئ أقسامًا ولا مستويات ولا مديرين.
--   • teacher      : معلّم (اسم مستخدم + كلمة مرور). يرى نتائج أقسامه في موادّه فقط.
--  المبدأ: لا يصل أحد إلى الجداول مباشرة. كلّ شيء يمرّ عبر دوالّ آمنة.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---------- الفروع والمستويات والموادّ ----------
create table if not exists public.branches (
  id          uuid primary key default gen_random_uuid(),
  name_ar     text not null,
  name_fr     text not null default '',
  code        text not null unique,              -- حروف لاتينيّة قصيرة، تدخل في أسماء مستخدمي الطاقم
  sort        int  not null default 100,
  created_at  timestamptz not null default now()
);

create table if not exists public.grades (
  id          uuid primary key default gen_random_uuid(),
  branch_id   uuid not null references public.branches(id) on delete restrict,
  name        text not null,                     -- مثال: السنة السادسة ابتدائيّة
  app         text,                              -- منصّة المتابعة المرتبطة (مثال: grade6) أو فارغ
  sort        int  not null default 100,
  created_at  timestamptz not null default now()
);
create index if not exists grades_branch_idx on public.grades(branch_id);

-- موادّ كلّ منصّة، وكيف تُعرف دروسها واختباراتها (لتصفية ما يراه المعلّم)
create table if not exists public.app_subjects (
  app       text not null,
  subject   text not null,                       -- يطابق الجزء الثاني من رقم الاختبار: w3-ma-1
  name      text not null,
  icon      text not null default '',
  prefixes  text[] not null default '{}',        -- بدايات مفاتيح الدروس
  sort      int  not null default 100,
  primary key (app, subject)
);

insert into public.branches(name_ar, name_fr, code, sort)
select * from (values ('فرع لكصر','Ksar','ksr',1), ('فرع تيارت','Teyarett','tey',2)) v(a,b,c,d)
where not exists (select 1 from public.branches x where x.code = v.c);

insert into public.grades(branch_id, name, app, sort)
select b.id, 'السنة السادسة ابتدائيّة', 'grade6', 60 from public.branches b
where b.code in ('ksr','tey') and not exists (select 1 from public.grades g where g.branch_id = b.id and g.app = 'grade6');

insert into public.app_subjects(app, subject, name, icon, prefixes, sort) values
  ('grade6','ar','اللغة العربيّة','📖','{ar6-r,ar6-g,ar6-s,ar6-e}',1),
  ('grade6','fr','اللغة الفرنسيّة','🔤','{fr6-u}',2),
  ('grade6','ma','الرياضيّات','➗','{math6-lesson}',3),
  ('grade6','sc','العلوم الطبيعيّة','🔬','{sci6-lesson}',4),
  ('grade6','im','التربية الإسلاميّة','🕌','{ar6-q,ar6-i}',5),
  ('grade6','hi','التاريخ','🏛️','{ar6-h}',6),
  ('grade6','ge','الجغرافيا','🌍','{ar6-o}',7),
  ('grade6','cv','التربية المدنيّة','🤝','{ar6-c}',8)
on conflict (app, subject) do update set name = excluded.name, icon = excluded.icon, prefixes = excluded.prefixes, sort = excluded.sort;

-- ---------- الأقسام والتلاميذ ----------
create table if not exists public.classes (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,                     -- مثال: السادسة أ
  code        text not null unique,              -- مثال: tey6a (يبدأ به اسم مستخدم التلميذ)
  created_at  timestamptz not null default now()
);
alter table public.classes add column if not exists grade_id uuid references public.grades(id) on delete restrict;
-- الأقسام القديمة (قبل الفروع) تُوضع في السادسة بفرع تيارت؛ يمكن نقلها من اللوحة
update public.classes set grade_id = (select g.id from public.grades g join public.branches b on b.id = g.branch_id where b.code = 'tey' and g.app = 'grade6' limit 1)
 where grade_id is null;
create index if not exists classes_grade_idx on public.classes(grade_id);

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
  student_no   text not null default ''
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
  d           bigint not null default 0,
  updated_at  timestamptz not null default now(),
  primary key (student_id, test_id)
);

create table if not exists public.lesson_progress (
  student_id  uuid not null references public.students(id) on delete cascade,
  k           text not null,
  p           real not null default 0,
  m           real,
  state       text,
  updated_at  timestamptz not null default now(),
  primary key (student_id, k)
);
create index if not exists lesson_progress_upd_idx on public.lesson_progress(student_id, updated_at);

create table if not exists public.student_meta (
  student_id  uuid primary key references public.students(id) on delete cascade,
  days        jsonb not null default '[]'::jsonb,
  seen        jsonb not null default '[]'::jsonb,
  updated_at  timestamptz not null default now()
);

-- ---------- الطاقم (الإصدار 2) ----------
-- نقل جدول الطاقم القديم (المرتبط بحسابات Supabase) إن وُجد
do $$ begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'staff' and column_name = 'user_id') then
    alter table public.staff rename to staff_v1;
    alter table public.staff_v1 rename constraint staff_pkey to staff_v1_pkey;
  end if;
end $$;

create table if not exists public.staff (
  id            uuid primary key default gen_random_uuid(),
  auth_user     uuid unique,                     -- للمشرف العامّ (حساب Supabase بالبريد)
  email         text not null default '',
  username      text unique,                     -- لمدير الفرع والمعلّم
  pass_hash     text,
  full_name     text not null default '',
  role          text not null check (role in ('super','branch_admin','teacher')),
  branch_id     uuid references public.branches(id) on delete restrict,
  active        boolean not null default true,
  failed        int not null default 0,
  locked_until  timestamptz,
  created_at    timestamptz not null default now(),
  last_seen     timestamptz
);

create table if not exists public.staff_sessions (
  token       uuid primary key default gen_random_uuid(),
  staff_id    uuid not null references public.staff(id) on delete cascade,
  created_at  timestamptz not null default now(),
  last_used   timestamptz not null default now()
);

create table if not exists public.teacher_classes (
  staff_id  uuid not null references public.staff(id) on delete cascade,
  class_id  uuid not null references public.classes(id) on delete cascade,
  subjects  text[] not null default '{*}',       -- '*' = كلّ الموادّ
  primary key (staff_id, class_id)
);

do $$ begin
  if to_regclass('public.staff_v1') is not null then
    insert into public.staff(auth_user, email, full_name, role, branch_id)
    select v.user_id, v.email, v.full_name,
           case when v.role = 'admin' then 'super' else 'teacher' end,
           case when v.role = 'admin' then null else (select id from public.branches where code = 'tey') end
      from public.staff_v1 v
     where not exists (select 1 from public.staff s where s.auth_user = v.user_id);
    if to_regclass('public.class_teachers') is not null then
      insert into public.teacher_classes(staff_id, class_id, subjects)
      select s.id, ct.class_id, '{*}' from public.class_teachers ct join public.staff s on s.auth_user = ct.user_id
      on conflict do nothing;
      drop table public.class_teachers;
    end if;
    drop table public.staff_v1;
  end if;
end $$;

-- ---------- جداول الموقع ----------
create table if not exists public.site_apps (
  id          uuid primary key default gen_random_uuid(),
  grade       text not null default '',
  title_ar    text not null,
  title_fr    text not null default '',
  desc_ar     text not null default '',
  desc_fr     text not null default '',
  url         text not null,
  color       text not null default 'navy',
  sort        int  not null default 100,
  published   boolean not null default true,
  created_at  timestamptz not null default now()
);

create table if not exists public.site_news (
  id           uuid primary key default gen_random_uuid(),
  title_ar     text not null,
  title_fr     text not null default '',
  body_ar      text not null default '',
  body_fr      text not null default '',
  link         text not null default '',
  published    boolean not null default true,
  published_at timestamptz not null default now(),
  created_at   timestamptz not null default now()
);
alter table public.site_news add column if not exists branch_id uuid references public.branches(id) on delete set null;  -- فارغ = المدرسة كلّها
alter table public.site_news add column if not exists author_id uuid references public.staff(id) on delete set null;

create table if not exists public.site_requests (
  id           uuid primary key default gen_random_uuid(),
  kind         text not null check (kind in ('register','contact')),
  parent_name  text not null,
  phone        text not null,
  child_name   text not null default '',
  level        text not null default '',
  message      text not null default '',
  lang         text not null default 'ar',
  status       text not null default 'new' check (status in ('new','done')),
  created_at   timestamptz not null default now()
);
alter table public.site_requests add column if not exists branch_id uuid references public.branches(id) on delete set null;

create table if not exists public.site_settings (
  key    text primary key,
  value  text not null default ''
);

insert into public.site_apps (grade, title_ar, title_fr, desc_ar, desc_fr, url, color, sort)
select '6', 'مساري إلى الإعداديّة', 'Mon parcours vers le collège',
       'كلّ دروس السنة السادسة واختباراتها، خطوة بخطوة، استعدادًا لمسابقة دخول الإعداديّة.',
       'Toutes les leçons et les tests de la 6e année, pas à pas, pour préparer le concours d''entrée au collège.',
       'grade6/index.html', 'navy', 10
where not exists (select 1 from public.site_apps);

-- الأمان: RLS بلا سياسات = لا وصول مباشر لأيّ دور
alter table public.branches         enable row level security;
alter table public.grades           enable row level security;
alter table public.app_subjects     enable row level security;
alter table public.classes          enable row level security;
alter table public.students         enable row level security;
alter table public.student_sessions enable row level security;
alter table public.test_results     enable row level security;
alter table public.lesson_progress  enable row level security;
alter table public.student_meta     enable row level security;
alter table public.staff            enable row level security;
alter table public.staff_sessions   enable row level security;
alter table public.teacher_classes  enable row level security;
alter table public.site_apps        enable row level security;
alter table public.site_news        enable row level security;
alter table public.site_requests    enable row level security;
alter table public.site_settings    enable row level security;

-- ---------- إزالة دوالّ الإصدار الأوّل ----------
drop function if exists public._is_admin();
drop function if exists public._is_staff();
drop function if exists public._can_see_class(uuid);
drop function if exists public.staff_me();
drop function if exists public.staff_overview();
drop function if exists public.staff_class_data(uuid);
drop function if exists public.staff_add_students(uuid, text[]);
drop function if exists public.staff_add_students_rows(uuid, jsonb);
drop function if exists public.staff_reset_pin(uuid);
drop function if exists public.staff_update_student(uuid, text, boolean);
drop function if exists public.admin_delete_student(uuid);
drop function if exists public.admin_save_class(uuid, text, text);
drop function if exists public.admin_delete_class(uuid);
drop function if exists public.admin_list_staff();
drop function if exists public.admin_save_staff(text, text, text, uuid[]);
drop function if exists public.admin_remove_staff(uuid);
drop function if exists public.site_admin_data();
drop function if exists public.site_save_app(uuid, text, text, text, text, text, text, text, int, boolean);
drop function if exists public.site_delete_app(uuid);
drop function if exists public.site_save_news(uuid, text, text, text, text, text, boolean, date);
drop function if exists public.site_delete_news(uuid);
drop function if exists public.site_set_request(uuid, text);
drop function if exists public.site_save_settings(jsonb);
drop function if exists public.site_submit_request(text, text, text, text, text, text, text);

-- =====================================================================
--  دوالّ مساعدة
-- =====================================================================
create or replace function public._new_pin() returns text
language sql volatile set search_path = public, extensions as $$
  select lpad(((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint % 1000000))::text, 6, '0');
$$;

-- كلمة مرور من 8 رموز سهلة القراءة (بلا 0 و o و 1 و l و i)
create or replace function public._new_password() returns text
language plpgsql volatile set search_path = public, extensions as $$
declare a text := 'abcdefghjkmnpqrstuvwxyz23456789'; b bytea := gen_random_bytes(8); r text := ''; i int;
begin
  for i in 0..7 loop r := r || substr(a, (get_byte(b, i) % length(a)) + 1, 1); end loop;
  return r;
end $$;

create or replace function public._site_url_ok(p text) returns boolean
language sql immutable as $$
  select p ~* '^https://[^\s]+$' or (p ~ '^[^:\s/][^:\s]*$' and p !~ '^//');
$$;

-- هويّة المتّصل من الطاقم: رمز جلسة (مدير فرع/معلّم) أو حساب Supabase (المشرف العامّ)
create or replace function public._me(p_tok uuid) returns public.staff
language plpgsql security definer set search_path = public as $$
declare r staff%rowtype;
begin
  if p_tok is not null then
    select st.* into r from staff_sessions s join staff st on st.id = s.staff_id
     where s.token = p_tok and st.active and s.last_used > now() - interval '30 days';
    if not found then raise exception 'SESSION_INVALID' using errcode = 'P0001'; end if;
    update staff_sessions set last_used = now() where token = p_tok and last_used < now() - interval '5 minutes';
    update staff set last_seen = now() where id = r.id and (last_seen is null or last_seen < now() - interval '5 minutes');
    return r;
  end if;
  if auth.uid() is not null then
    select * into r from staff where auth_user = auth.uid() and active;
    if found then
      update staff set last_seen = now() where id = r.id and (last_seen is null or last_seen < now() - interval '5 minutes');
      return r;
    end if;
  end if;
  raise exception 'NOT_STAFF' using errcode = 'P0001';
end $$;

create or replace function public._class_branch(p_class uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select g.branch_id from classes c join grades g on g.id = c.grade_id where c.id = p_class;
$$;

create or replace function public._can_manage_class(me public.staff, p_class uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select me.role = 'super' or (me.role = 'branch_admin' and me.branch_id is not null and me.branch_id = public._class_branch(p_class));
$$;

create or replace function public._can_see_class(me public.staff, p_class uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public._can_manage_class(me, p_class)
      or (me.role = 'teacher' and exists (select 1 from teacher_classes t where t.staff_id = me.id and t.class_id = p_class));
$$;

-- الموادّ المسموح بها في قسم: null = كلّ الموادّ
create or replace function public._class_subjects(me public.staff, p_class uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select case when public._can_manage_class(me, p_class) then null
              when me.role <> 'teacher' then '{}'::text[]
              when not exists (select 1 from teacher_classes t where t.staff_id = me.id and t.class_id = p_class) then '{}'::text[]
              else (select case when '*' = any(t.subjects) then null else t.subjects end
                      from teacher_classes t where t.staff_id = me.id and t.class_id = p_class) end;
$$;

create or replace function public._test_ok(p_subj text[], p_test text) returns boolean
language sql immutable as $$
  select p_subj is null or split_part(p_test, '-', 2) = any(p_subj);
$$;

create or replace function public._lesson_ok(p_subj text[], p_app text, p_k text) returns boolean
language sql stable security definer set search_path = public as $$
  select p_subj is null or exists (select 1 from app_subjects a, unnest(a.prefixes) pf
                                    where a.app = p_app and a.subject = any(p_subj) and p_k like pf || '%');
$$;

create or replace function public._class_app(p_class uuid) returns text
language sql stable security definer set search_path = public as $$
  select g.app from classes c join grades g on g.id = c.grade_id where c.id = p_class;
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
--  دوالّ التلميذ (لم تتغيّر)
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
--  دخول الطاقم
-- =====================================================================
create or replace function public._me_json(me public.staff) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', me.id, 'name', me.full_name, 'role', me.role, 'email', me.email, 'username', me.username,
    'branch', me.branch_id, 'branch_name', (select name_ar from branches where id = me.branch_id),
    'kind', case when me.username is not null and me.auth_user is null then 'token' else 'email' end);
$$;

create or replace function public.staff_login(p_username text, p_password text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare st staff%rowtype; tok uuid;
begin
  select * into st from staff where username = lower(trim(p_username));
  if not found or not st.active or st.pass_hash is null then
    perform pg_sleep(0.4);
    return jsonb_build_object('error', 'LOGIN_FAILED');
  end if;
  if st.locked_until is not null and st.locked_until > now() then
    return jsonb_build_object('error', 'LOCKED');
  end if;
  if st.pass_hash <> crypt(p_password, st.pass_hash) then
    update staff set
      locked_until = case when failed + 1 >= 5 then now() + interval '15 minutes' else null end,
      failed       = case when failed + 1 >= 5 then 0 else failed + 1 end
     where id = st.id;
    perform pg_sleep(0.4);
    return jsonb_build_object('error', 'LOGIN_FAILED');
  end if;
  update staff set failed = 0, locked_until = null, last_seen = now() where id = st.id;
  delete from staff_sessions where staff_id = st.id and last_used < now() - interval '30 days';
  insert into staff_sessions(staff_id) values (st.id) returning token into tok;
  return jsonb_build_object('token', tok, 'me', public._me_json(st));
end $$;

create or replace function public.staff_logout(p_tok uuid default null) returns void
language sql security definer set search_path = public as $$
  delete from staff_sessions where token = p_tok;
$$;

create or replace function public.staff_me(p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  return public._me_json(public._me(p_tok));
end $$;

create or replace function public.staff_change_password(p_old text, p_new text, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare me staff;
begin
  me := public._me(p_tok);
  if me.pass_hash is null then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if me.pass_hash <> crypt(coalesce(p_old,''), me.pass_hash) then raise exception 'WRONG_PASSWORD' using errcode = 'P0001'; end if;
  if length(coalesce(p_new,'')) < 8 or length(p_new) > 72 then raise exception 'WEAK_PASSWORD' using errcode = 'P0001'; end if;
  update staff set pass_hash = crypt(p_new, gen_salt('bf', 8)) where id = me.id;
  delete from staff_sessions where staff_id = me.id and token <> p_tok;   -- خروج من الأجهزة الأخرى
end $$;

-- =====================================================================
--  هيكل المدرسة: الفروع ← المستويات ← الأقسام
-- =====================================================================
create or replace function public.school_structure(p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me staff; cls uuid[];
begin
  me := public._me(p_tok);
  select coalesce(array_agg(c.id), '{}') into cls from classes c where public._can_see_class(me, c.id);
  return jsonb_build_object(
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name_ar', b.name_ar, 'name_fr', b.name_fr, 'code', b.code, 'sort', b.sort) order by b.sort, b.name_ar)
                 from branches b where me.role = 'super' or b.id = me.branch_id
                    or exists (select 1 from classes c join grades g on g.id = c.grade_id where g.branch_id = b.id and c.id = any(cls))), '[]'),
    'grades',   coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'branch', g.branch_id, 'name', g.name, 'app', g.app, 'sort', g.sort) order by g.sort, g.name)
                 from grades g where me.role = 'super' or (me.role = 'branch_admin' and g.branch_id = me.branch_id)
                    or exists (select 1 from classes c where c.grade_id = g.id and c.id = any(cls))), '[]'),
    'classes',  coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'grade', c.grade_id, 'name', c.name, 'code', c.code,
                   'students', (select count(*) from students s where s.class_id = c.id),
                   'subjects', public._class_subjects(me, c.id),
                   'teachers', case when me.role = 'teacher' then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('id', st.id, 'name', st.full_name, 'subjects', t.subjects) order by st.full_name)
                                 from teacher_classes t join staff st on st.id = t.staff_id where t.class_id = c.id), '[]') end) order by c.code)
                 from classes c where c.id = any(cls)), '[]'),
    'subjects', coalesce((select jsonb_agg(jsonb_build_object('app', a.app, 'subject', a.subject, 'name', a.name, 'icon', a.icon) order by a.app, a.sort) from app_subjects a), '[]'),
    'me', public._me_json(me)
  );
end $$;

create or replace function public.super_save_branch(p_id uuid, p_name_ar text, p_name_fr text, p_code text, p_sort int default 100, p_tok uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare me staff; rid uuid; cd text := lower(trim(coalesce(p_code,'')));
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_name_ar,''))) = 0 then raise exception 'NAME_REQUIRED' using errcode = 'P0001'; end if;
  if p_id is null then
    if cd !~ '^[a-z]{2,6}$' then raise exception 'BAD_CODE' using errcode = 'P0001'; end if;
    insert into branches(name_ar, name_fr, code, sort) values (trim(p_name_ar), trim(coalesce(p_name_fr,'')), cd, coalesce(p_sort,100)) returning id into rid;
  else
    update branches set name_ar = trim(p_name_ar), name_fr = trim(coalesce(p_name_fr,'')), sort = coalesce(p_sort, sort) where id = p_id returning id into rid;
  end if;
  return rid;
end $$;

create or replace function public.super_delete_branch(p_id uuid, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if exists (select 1 from grades where branch_id = p_id) or exists (select 1 from staff where branch_id = p_id) then
    raise exception 'NOT_EMPTY' using errcode = 'P0001'; end if;
  delete from branches where id = p_id;
end $$;

create or replace function public.super_save_grade(p_id uuid, p_branch uuid, p_name text, p_app text default null, p_sort int default 100, p_tok uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare me staff; rid uuid; ap text := nullif(lower(trim(coalesce(p_app,''))), '');
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_name,''))) = 0 then raise exception 'NAME_REQUIRED' using errcode = 'P0001'; end if;
  if ap is not null and ap !~ '^[a-z0-9_-]{1,30}$' then raise exception 'BAD_CODE' using errcode = 'P0001'; end if;
  if not exists (select 1 from branches where id = p_branch) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_id is null then
    insert into grades(branch_id, name, app, sort) values (p_branch, trim(p_name), ap, coalesce(p_sort,100)) returning id into rid;
  else
    update grades set name = trim(p_name), app = ap, sort = coalesce(p_sort, sort) where id = p_id returning id into rid;
  end if;
  return rid;
end $$;

create or replace function public.super_delete_grade(p_id uuid, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if exists (select 1 from classes where grade_id = p_id) then raise exception 'NOT_EMPTY' using errcode = 'P0001'; end if;
  delete from grades where id = p_id;
end $$;

-- إنشاء قسم أو تعديله (ونقله إلى مستوى آخر). رمز القسم لا يتغيّر بعد الإنشاء.
create or replace function public.super_save_class(p_id uuid, p_grade uuid, p_name text, p_code text default null, p_tok uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare me staff; rid uuid; cd text := lower(regexp_replace(trim(coalesce(p_code,'')), '[^a-zA-Z0-9]', '', 'g'));
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_name,''))) = 0 then raise exception 'NAME_REQUIRED' using errcode = 'P0001'; end if;
  if not exists (select 1 from grades where id = p_grade) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_id is null then
    if cd = '' or length(cd) > 12 then raise exception 'BAD_CODE' using errcode = 'P0001'; end if;
    if exists (select 1 from classes where code = cd) then raise exception 'CODE_TAKEN' using errcode = 'P0001'; end if;
    insert into classes(name, code, grade_id) values (trim(p_name), cd, p_grade) returning id into rid;
  else
    update classes set name = trim(p_name), grade_id = p_grade where id = p_id returning id into rid;
  end if;
  return rid;
end $$;

create or replace function public.super_delete_class(p_id uuid, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if exists (select 1 from students where class_id = p_id) then raise exception 'CLASS_NOT_EMPTY' using errcode = 'P0001'; end if;
  delete from classes where id = p_id;
end $$;

-- =====================================================================
--  إدارة الطاقم: المشرف العامّ للجميع، ومدير الفرع لمعلّمي فرعه فقط
-- =====================================================================
-- هل يدير «me» حساب العضو «t»؟
create or replace function public._can_manage_staff(me public.staff, t public.staff) returns boolean
language sql stable security definer set search_path = public as $$
  select t.id is not null and t.role <> 'super' and t.id <> me.id and (
         me.role = 'super'
      or (me.role = 'branch_admin' and me.branch_id is not null and t.role = 'teacher' and t.branch_id = me.branch_id));
$$;

create or replace function public.super_list_staff(p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if me.role not in ('super','branch_admin') then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.full_name, 'role', s.role, 'email', s.email, 'username', s.username,
           'branch', s.branch_id, 'active', s.active, 'last_seen', s.last_seen, 'has_password', s.pass_hash is not null,
           'classes', coalesce((select jsonb_agg(jsonb_build_object('class', t.class_id, 'subjects', t.subjects)) from teacher_classes t where t.staff_id = s.id), '[]'))
           order by case s.role when 'super' then 0 when 'branch_admin' then 1 else 2 end, s.full_name)
           from staff s where me.role = 'super' or public._can_manage_staff(me, s)), '[]');
end $$;

create or replace function public._new_staff_username(p_role text, p_branch uuid) returns text
language plpgsql security definer set search_path = public as $$
declare pre text; n int := 0; un text;
begin
  pre := case when p_role = 'branch_admin' then 'adm' else 't' end || '-' || coalesce((select code from branches where id = p_branch), 'all') || '-';
  loop
    n := n + 1; un := pre || lpad(n::text, 2, '0');
    exit when not exists (select 1 from staff where username = un);
  end loop;
  return un;
end $$;

-- يُنشئ حسابًا ويعيد اسم المستخدم وكلمة المرور مرّة واحدة
create or replace function public.super_create_staff(p_name text, p_role text, p_branch uuid, p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare me staff; un text; pw text; rid uuid;
begin
  me := public._me(p_tok);
  if me.role not in ('super','branch_admin') then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if p_role not in ('branch_admin','teacher') then raise exception 'BAD_ROLE' using errcode = 'P0001'; end if;
  if me.role = 'branch_admin' then                     -- مدير الفرع: معلّمون في فرعه فقط
    if p_role <> 'teacher' or me.branch_id is null then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
    p_branch := me.branch_id;
  end if;
  if length(trim(coalesce(p_name,''))) < 2 then raise exception 'NAME_REQUIRED' using errcode = 'P0001'; end if;
  if p_branch is null or not exists (select 1 from branches where id = p_branch) then raise exception 'BRANCH_REQUIRED' using errcode = 'P0001'; end if;
  un := public._new_staff_username(p_role, p_branch);
  pw := public._new_password();
  insert into staff(username, pass_hash, full_name, role, branch_id)
  values (un, crypt(pw, gen_salt('bf', 8)), left(trim(p_name), 120), p_role, p_branch) returning id into rid;
  return jsonb_build_object('id', rid, 'name', trim(p_name), 'username', un, 'password', pw);
end $$;

create or replace function public.super_update_staff(p_id uuid, p_name text, p_branch uuid, p_active boolean, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff; t staff;
begin
  me := public._me(p_tok);
  if me.role not in ('super','branch_admin') then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  select * into t from staff where id = p_id;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if me.role = 'branch_admin' then                     -- مدير الفرع: معلّمو فرعه، ولا ينقلهم إلى فرع آخر
    if not public._can_manage_staff(me, t) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
    p_branch := me.branch_id;
  end if;
  if t.role = 'super' and (p_active = false or t.id = me.id and p_active = false) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if t.role <> 'super' and p_branch is not null and not exists (select 1 from branches where id = p_branch) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  update staff set full_name = coalesce(nullif(left(trim(p_name),120), ''), full_name),
                   branch_id = case when role = 'super' then null else coalesce(p_branch, branch_id) end,
                   active = coalesce(p_active, active)
   where id = p_id;
  if p_active = false then delete from staff_sessions where staff_id = p_id; end if;
end $$;

create or replace function public.super_reset_staff_password(p_id uuid, p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare me staff; t staff; pw text; un text;
begin
  me := public._me(p_tok);
  select * into t from staff where id = p_id;
  if not found or not public._can_manage_staff(me, t) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  un := coalesce(t.username, public._new_staff_username(t.role, t.branch_id));
  pw := public._new_password();
  update staff set username = un, pass_hash = crypt(pw, gen_salt('bf', 8)), failed = 0, locked_until = null where id = p_id;
  delete from staff_sessions where staff_id = p_id;
  return jsonb_build_object('id', t.id, 'name', t.full_name, 'username', un, 'password', pw);
end $$;

create or replace function public.super_delete_staff(p_id uuid, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff; t staff;
begin
  me := public._me(p_tok);
  select * into t from staff where id = p_id;
  if not found or not public._can_manage_staff(me, t) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  update site_news set author_id = null where author_id = p_id;
  delete from staff where id = p_id;
end $$;

-- إسناد المعلّم: p_rows = [{"class": "<uuid>", "subjects": ["ma","sc"]}, …]  ("*" = كلّ الموادّ)
create or replace function public.super_set_teacher_classes(p_staff uuid, p_rows jsonb, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff; t staff; r jsonb; cid uuid; subj text[]; ap text;
begin
  me := public._me(p_tok);
  select * into t from staff where id = p_staff;
  if not found or t.role <> 'teacher' then raise exception 'NOT_TEACHER' using errcode = 'P0001'; end if;
  if not public._can_manage_staff(me, t) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if jsonb_typeof(p_rows) <> 'array' then raise exception 'BAD_INPUT' using errcode = 'P0001'; end if;
  -- يُستبدل إسناد الأقسام التي يديرها المتّصل فقط (مدير الفرع لا يمسّ أقسام فرع آخر)
  delete from teacher_classes tc where tc.staff_id = p_staff and public._can_manage_class(me, tc.class_id);
  for r in select * from jsonb_array_elements(p_rows) loop
    cid := (r->>'class')::uuid;
    continue when not exists (select 1 from classes where id = cid) or not public._can_manage_class(me, cid);
    select coalesce(array_agg(distinct x), '{}') into subj from jsonb_array_elements_text(coalesce(r->'subjects','[]')) x;
    ap := public._class_app(cid);
    if '*' = any(subj) then subj := '{*}';
    else select coalesce(array_agg(s), '{}') into subj from unnest(subj) s where exists (select 1 from app_subjects a where a.app = ap and a.subject = s);
    end if;
    continue when cardinality(subj) = 0;
    insert into teacher_classes(staff_id, class_id, subjects) values (p_staff, cid, subj)
      on conflict (staff_id, class_id) do update set subjects = excluded.subjects;
  end loop;
end $$;

-- =====================================================================
--  متابعة التلاميذ
-- =====================================================================
-- الأقسام التي يراها المتّصل، مع أرقام سريعة (للمعلّم: في موادّه فقط)
create or replace function public.staff_overview(p_app text default null, p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  return coalesce((select jsonb_agg(row_to_json(t) order by t.branch_sort, t.grade_sort, t.code) from (
    select c.id, c.name, c.code, g.id as grade, g.name as grade_name, g.sort as grade_sort, b.id as branch, b.name_ar as branch_name, b.sort as branch_sort,
      public._class_subjects(me, c.id) as subjects,
      public._can_manage_class(me, c.id) as can_manage,
      (select count(*) from students s where s.class_id = c.id and s.active) as students,
      (select count(*) from students s where s.class_id = c.id and s.active and s.last_seen > now() - interval '7 days') as active7,
      (select count(*) from test_results r join students s on s.id = r.student_id where s.class_id = c.id and public._test_ok(public._class_subjects(me, c.id), r.test_id)) as tests_taken,
      (select avg(r.best) from test_results r join students s on s.id = r.student_id where s.class_id = c.id and public._test_ok(public._class_subjects(me, c.id), r.test_id)) as avg_best,
      (select count(*) from lesson_progress l join students s on s.id = l.student_id where s.class_id = c.id and l.p >= 0.9 and public._lesson_ok(public._class_subjects(me, c.id), g.app, l.k)) as lessons_done,
      (select coalesce(jsonb_agg(jsonb_build_object('id', st.id, 'name', st.full_name, 'subjects', tc.subjects)), '[]') from teacher_classes tc join staff st on st.id = tc.staff_id where tc.class_id = c.id) as teachers
    from classes c join grades g on g.id = c.grade_id join branches b on b.id = g.branch_id
    where public._can_see_class(me, c.id) and (p_app is null or g.app = p_app)) t), '[]'::jsonb);
end $$;

-- بيانات قسم كاملة؛ للمعلّم تُرسل نتائج موادّه فقط
create or replace function public.staff_class_data(p_class uuid, p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me staff; subj text[]; ap text;
begin
  me := public._me(p_tok);
  if not public._can_see_class(me, p_class) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  subj := public._class_subjects(me, p_class);
  ap := public._class_app(p_class);
  return jsonb_build_object(
    'class',    (select jsonb_build_object('id', c.id, 'name', c.name, 'code', c.code, 'grade_name', g.name, 'branch_name', b.name_ar)
                   from classes c join grades g on g.id = c.grade_id join branches b on b.id = g.branch_id where c.id = p_class),
    'subjects', to_jsonb(subj),
    'can_manage', public._can_manage_class(me, p_class),
    'can_delete', me.role = 'super',
    'students', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', full_name, 'username', username, 'no', student_no, 'active', active, 'last_seen', last_seen, 'created_at', created_at) order by full_name) from students where class_id = p_class), '[]'),
    'tests',    coalesce((select jsonb_agg(jsonb_build_array(r.student_id, r.test_id, r.best, r.last, r.n, r.d)) from test_results r join students s on s.id = r.student_id where s.class_id = p_class and public._test_ok(subj, r.test_id)), '[]'),
    'lessons',  coalesce((select jsonb_agg(jsonb_build_array(l.student_id, l.k, l.p, l.m)) from lesson_progress l join students s on s.id = l.student_id where s.class_id = p_class and public._lesson_ok(subj, ap, l.k)), '[]'),
    'days',     coalesce((select jsonb_object_agg(m.student_id, m.days) from student_meta m join students s on s.id = m.student_id where s.class_id = p_class), '{}')
  );
end $$;

-- تسجيل تلاميذ من جدول (رقم التلميذ + الاسم): المشرف العامّ ومدير الفرع فقط
create or replace function public.staff_add_students_rows(p_class uuid, p_rows jsonb, p_tok uuid default null)
returns table(student_id uuid, full_name text, username text, pin text, student_no text, skipped boolean)
language plpgsql security definer set search_path = public, extensions as $$
declare me staff; c classes%rowtype; r jsonb; nm text; sno text; num int; un text; pn text; sid uuid;
begin
  me := public._me(p_tok);
  if not public._can_manage_class(me, p_class) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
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
      exit when not exists (select 1 from students s where s.username = un);
    end loop;
    pn := public._new_pin();
    insert into students(class_id, full_name, username, pin_hash, student_no) values (p_class, nm, un, crypt(pn, gen_salt('bf', 8)), sno) returning id into sid;
    student_id := sid; full_name := nm; username := un; pin := pn; student_no := sno; skipped := false; return next;
  end loop;
end $$;

create or replace function public.staff_reset_pin(p_student uuid, p_tok uuid default null) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare me staff; cid uuid; pn text;
begin
  me := public._me(p_tok);
  select class_id into cid from students where id = p_student;
  if cid is null or not public._can_manage_class(me, cid) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  pn := public._new_pin();
  update students set pin_hash = crypt(pn, gen_salt('bf', 8)), failed = 0, locked_until = null where id = p_student;
  delete from student_sessions where student_id = p_student;
  return pn;
end $$;

create or replace function public.staff_update_student(p_student uuid, p_name text, p_active boolean, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff; cid uuid;
begin
  me := public._me(p_tok);
  select class_id into cid from students where id = p_student;
  if cid is null or not public._can_manage_class(me, cid) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  update students set full_name = coalesce(nullif(left(trim(p_name),120), ''), full_name), active = coalesce(p_active, active) where id = p_student;
  if p_active = false then delete from student_sessions where student_id = p_student; end if;
end $$;

create or replace function public.super_delete_student(p_student uuid, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  delete from students where id = p_student;
end $$;

-- حذف كلّ تلاميذ قسم دفعة واحدة: المشرف العامّ فقط، ويُشترط كتابة اسم القسم كما هو للتأكيد.
-- يُمحى معهم كلّ ما يرتبط بهم (النتائج، التقدّم، الجلسات، الأعمال) عبر on delete cascade. يُرجع عدد المحذوفين.
create or replace function public.super_delete_class_students(p_class uuid, p_confirm text, p_tok uuid default null) returns integer
language plpgsql security definer set search_path = public as $$
declare me staff; cname text; n integer;
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  select name into cname from classes where id = p_class;
  if cname is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if trim(coalesce(p_confirm, '')) <> trim(cname) then raise exception 'BAD_CONFIRM' using errcode = 'P0001'; end if;
  delete from students where class_id = p_class;
  get diagnostics n = row_count;
  return n;
end $$;

-- =====================================================================
--  الموقع
-- =====================================================================
create or replace function public.site_public() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'apps', coalesce((select jsonb_agg(to_jsonb(a) - 'created_at' order by a.sort, a.created_at)
                      from site_apps a where a.published), '[]'::jsonb),
    'news', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'title_ar', n.title_ar, 'title_fr', n.title_fr, 'body_ar', n.body_ar, 'body_fr', n.body_fr,
                        'link', n.link, 'published_at', n.published_at, 'branch_ar', b.name_ar, 'branch_fr', b.name_fr) order by n.published_at desc)
                      from (select * from site_news where published order by published_at desc limit 12) n left join branches b on b.id = n.branch_id), '[]'::jsonb),
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name_ar', name_ar, 'name_fr', name_fr) order by sort, name_ar) from branches), '[]'::jsonb),
    'settings', coalesce((select jsonb_object_agg(key, value) from site_settings where value <> ''), '{}'::jsonb)
  );
$$;

create or replace function public.site_submit_request(
  p_kind text, p_parent text, p_phone text, p_child text, p_level text, p_message text, p_lang text, p_branch uuid default null)
returns text
language plpgsql security definer set search_path = public as $$
declare ph text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g');
begin
  if p_kind not in ('register','contact') then raise exception 'BAD_KIND' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_parent,''))) < 2 or length(p_parent) > 120 then raise exception 'BAD_NAME' using errcode = 'P0001'; end if;
  if length(ph) < 8 or length(ph) > 16 then raise exception 'BAD_PHONE' using errcode = 'P0001'; end if;
  if length(coalesce(p_child,'')) > 120 or length(coalesce(p_level,'')) > 60 or length(coalesce(p_message,'')) > 2000 then
    raise exception 'TOO_LONG' using errcode = 'P0001'; end if;
  if (select count(*) from site_requests where phone = ph and created_at > now() - interval '1 day') >= 5
     or (select count(*) from site_requests where created_at > now() - interval '1 day') >= 300 then
    raise exception 'RATE_LIMIT' using errcode = 'P0001'; end if;
  insert into site_requests(kind, parent_name, phone, child_name, level, message, lang, branch_id)
  values (p_kind, trim(p_parent), ph, trim(coalesce(p_child,'')), trim(coalesce(p_level,'')), trim(coalesce(p_message,'')),
          case when p_lang = 'fr' then 'fr' else 'ar' end,
          (select id from branches where id = p_branch));
  return 'ok';
end $$;

-- لوحة الموقع: المشرف العامّ يرى كلّ شيء؛ مدير الفرع يرى أخبار فرعه وطلباته فقط
create or replace function public.site_admin_data(p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me staff; sup boolean;
begin
  me := public._me(p_tok);
  if me.role not in ('super','branch_admin') then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  sup := me.role = 'super';
  return jsonb_build_object(
    'apps', case when sup then coalesce((select jsonb_agg(to_jsonb(a) order by a.sort, a.created_at) from site_apps a), '[]'::jsonb) else '[]'::jsonb end,
    'news', coalesce((select jsonb_agg(to_jsonb(n) || jsonb_build_object('author', (select full_name from staff where id = n.author_id)) order by n.published_at desc)
                      from site_news n where sup or n.branch_id = me.branch_id), '[]'::jsonb),
    'requests', coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at desc)
                          from (select * from site_requests where sup or branch_id = me.branch_id order by created_at desc limit 500) r), '[]'::jsonb),
    'settings', case when sup then coalesce((select jsonb_object_agg(key, value) from site_settings), '{}'::jsonb) else '{}'::jsonb end,
    'branches', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name_ar', name_ar) order by sort, name_ar) from branches), '[]'::jsonb)
  );
end $$;

create or replace function public.site_save_app(
  p_id uuid, p_grade text, p_title_ar text, p_title_fr text, p_desc_ar text, p_desc_fr text,
  p_url text, p_color text, p_sort int, p_published boolean, p_tok uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare me staff; rid uuid;
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_title_ar,''))) = 0 then raise exception 'TITLE_REQUIRED' using errcode = 'P0001'; end if;
  if not public._site_url_ok(trim(coalesce(p_url,''))) then raise exception 'BAD_URL' using errcode = 'P0001'; end if;
  if p_color not in ('navy','sky','leaf','sun') then p_color := 'navy'; end if;
  if p_id is null then
    insert into site_apps(grade, title_ar, title_fr, desc_ar, desc_fr, url, color, sort, published)
    values (trim(coalesce(p_grade,'')), trim(p_title_ar), trim(coalesce(p_title_fr,'')), trim(coalesce(p_desc_ar,'')),
            trim(coalesce(p_desc_fr,'')), trim(p_url), p_color, coalesce(p_sort,100), coalesce(p_published,true))
    returning id into rid;
  else
    update site_apps set grade = trim(coalesce(p_grade,'')), title_ar = trim(p_title_ar), title_fr = trim(coalesce(p_title_fr,'')),
      desc_ar = trim(coalesce(p_desc_ar,'')), desc_fr = trim(coalesce(p_desc_fr,'')), url = trim(p_url), color = p_color,
      sort = coalesce(p_sort,100), published = coalesce(p_published,true)
    where id = p_id returning id into rid;
  end if;
  return rid;
end $$;

create or replace function public.site_delete_app(p_id uuid, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  delete from site_apps where id = p_id;
end $$;

-- p_branch: فرع الخبر (فارغ = المدرسة كلّها، للمشرف العامّ فقط). مدير الفرع يُنشر خبره دائمًا باسم فرعه.
create or replace function public.site_save_news(
  p_id uuid, p_title_ar text, p_title_fr text, p_body_ar text, p_body_fr text, p_link text,
  p_published boolean, p_date date, p_branch uuid default null, p_tok uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare me staff; rid uuid; br uuid;
begin
  me := public._me(p_tok);
  if me.role not in ('super','branch_admin') then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  br := case when me.role = 'super' then (select id from branches where id = p_branch) else me.branch_id end;
  if p_id is not null and me.role <> 'super' and not exists (select 1 from site_news where id = p_id and branch_id = me.branch_id) then
    raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_title_ar,''))) = 0 then raise exception 'TITLE_REQUIRED' using errcode = 'P0001'; end if;
  if trim(coalesce(p_link,'')) <> '' and not public._site_url_ok(trim(p_link)) then raise exception 'BAD_URL' using errcode = 'P0001'; end if;
  if p_id is null then
    insert into site_news(title_ar, title_fr, body_ar, body_fr, link, published, published_at, branch_id, author_id)
    values (trim(p_title_ar), trim(coalesce(p_title_fr,'')), trim(coalesce(p_body_ar,'')), trim(coalesce(p_body_fr,'')),
            trim(coalesce(p_link,'')), coalesce(p_published,true), coalesce(p_date::timestamptz, now()), br, me.id)
    returning id into rid;
  else
    update site_news set title_ar = trim(p_title_ar), title_fr = trim(coalesce(p_title_fr,'')), body_ar = trim(coalesce(p_body_ar,'')),
      body_fr = trim(coalesce(p_body_fr,'')), link = trim(coalesce(p_link,'')), published = coalesce(p_published,true),
      published_at = coalesce(p_date::timestamptz, published_at), branch_id = br
    where id = p_id returning id into rid;
  end if;
  return rid;
end $$;

create or replace function public.site_delete_news(p_id uuid, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if not (me.role = 'super' or (me.role = 'branch_admin' and exists (select 1 from site_news where id = p_id and branch_id = me.branch_id))) then
    raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  delete from site_news where id = p_id;
end $$;

create or replace function public.site_set_request(p_id uuid, p_status text, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if not (me.role = 'super' or (me.role = 'branch_admin' and exists (select 1 from site_requests where id = p_id and branch_id = me.branch_id))) then
    raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if p_status = 'delete' then delete from site_requests where id = p_id;
  elsif p_status in ('new','done') then update site_requests set status = p_status where id = p_id;
  end if;
end $$;

create or replace function public.site_save_settings(p jsonb, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff; k text; v text;
begin
  me := public._me(p_tok);
  if me.role <> 'super' then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  for k, v in select key, value from jsonb_each_text(p) loop
    if k !~ '^[a-z_]{2,40}$' or length(v) > 4000 then continue; end if;
    if k in ('map_url','map_second_url') and v <> '' and not public._site_url_ok(v) then raise exception 'BAD_URL' using errcode = 'P0001'; end if;
    insert into site_settings(key, value) values (k, v) on conflict (key) do update set value = excluded.value;
  end loop;
end $$;

-- أوّل مشرف عامّ: من SQL Editor فقط (غير متاح للموقع)
create or replace function public.make_first_admin(p_email text, p_name text default '') returns text
language plpgsql security definer set search_path = public as $$
declare uid uuid;
begin
  if exists (select 1 from staff where role = 'super') then return 'يوجد مشرف عامّ بالفعل.'; end if;
  select id into uid from auth.users where lower(email) = lower(trim(p_email));
  if uid is null then return 'لم يُعثر على هذا البريد في Authentication ← Users. أنشئ المستخدم أوّلًا.'; end if;
  insert into staff(auth_user, email, full_name, role) values (uid, lower(trim(p_email)), coalesce(p_name,''), 'super');
  return 'تمّ: هذا الحساب مشرف عامّ الآن.';
end $$;

-- =====================================================================
--  الصلاحيات: الدوالّ العامّة وحدها متاحة؛ كلّ دالّة تتحقّق بنفسها من هويّة المتّصل
-- =====================================================================
revoke all on all functions in schema public from public, anon, authenticated;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname in (
              'student_login','student_sync','student_logout',
              'staff_login','staff_logout','staff_me','staff_change_password',
              'school_structure','super_save_branch','super_delete_branch','super_save_grade','super_delete_grade',
              'super_save_class','super_delete_class','super_list_staff','super_create_staff','super_update_staff',
              'super_reset_staff_password','super_delete_staff','super_set_teacher_classes',
              'staff_overview','staff_class_data','staff_add_students_rows','staff_reset_pin','staff_update_student','super_delete_student','super_delete_class_students',
              'site_public','site_submit_request','site_admin_data','site_save_app','site_delete_app','site_save_news',
              'site_delete_news','site_set_request','site_save_settings',
              'student_submit_work','student_my_works','staff_works','staff_works_pending','staff_work_get','staff_mark_work',
              'staff_send_note','staff_notes','staff_remove_note','student_notes','student_notes_seen','student_note_opened')
  loop
    execute format('grant execute on function %s to anon, authenticated', f.sig);
  end loop;
end $$;

-- =====================================================================
--  مشروع جديد فقط: أنشئ حسابك في Authentication ← Users ← Add user، ثمّ شغّل:
--    select public.make_first_admin('your-email@example.com', 'الاسم');
--  ثمّ شغّل works-setup.sql (أعمال التلاميذ وتصحيحها)، ثمّ notes-setup.sql (رسائل المعلّمين).
-- =====================================================================
