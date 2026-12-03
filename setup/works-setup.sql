-- =====================================================================
--  أعمال التلاميذ وتصحيحها (تسجيلات صوتيّة، كتابة، رسم، نتائج اختبارات)
--  يُشغَّل مرّة واحدة في Supabase ← SQL Editor، بعد school-setup.sql.
--  يمكن تشغيله أكثر من مرّة دون ضرر.
--
--  • التلميذ يرسل عمله من الدرس (بحسابه: اسم المستخدم + الرمز السرّيّ).
--  • المعلّم يراه في لوحة المدرسة ← «أعمال التلاميذ» إن كان القسم والمادّة مسندَين إليه،
--    ومدير الفرع يرى أعمال فرعه، والمشرف العامّ يرى الكلّ. كلّهم يستطيعون التصحيح.
--  • التلميذ يرى في الدرس نجوم معلّمه وملاحظته، أو طلبه إعادة العمل.
-- =====================================================================

-- ---------- السنة الثانية ابتدائيّة (منصّة grade2) ----------
insert into public.app_subjects(app, subject, name, icon, prefixes, sort) values
  ('grade2','ar','اللغة العربيّة','📖','{g2-ar}',1),
  ('grade2','fr','اللغة الفرنسيّة','🔤','{g2-fr}',2),
  ('grade2','ma','الرياضيّات','➗','{g2-ma}',3),
  ('grade2','im','التربية الإسلاميّة','🕌','{g2-im}',4)
on conflict (app, subject) do update set name = excluded.name, icon = excluded.icon, prefixes = excluded.prefixes, sort = excluded.sort;

insert into public.grades(branch_id, name, app, sort)
select b.id, 'السنة الثانية ابتدائيّة', 'grade2', 20 from public.branches b
where b.code in ('ksr','tey') and not exists (select 1 from public.grades g where g.branch_id = b.id and g.app = 'grade2');

-- ---------- الجدول ----------
create table if not exists public.student_works (
  id           uuid primary key default gen_random_uuid(),
  student_id   uuid not null references public.students(id) on delete cascade,
  lesson       text not null,                    -- مثال: g2-fr-01
  item         text not null,                    -- مثال: song، write، draw، quiz
  subject      text not null default '',         -- يُستخرج من رمز الدرس: g2-fr-01 ← fr
  kind         text not null check (kind in ('audio','image','image_audio','quiz','text')),
  title        text not null default '',
  media        text,                             -- تسجيل صوتيّ (data URL)
  media2       text,                             -- صورة (data URL)
  answer       jsonb not null default '{}'::jsonb,
  auto_score   real,
  status       text not null default 'submitted' check (status in ('submitted','marked','redo','auto')),
  stars        int check (stars between 0 and 3),
  comment      text not null default '',
  marked_by    uuid references public.staff(id) on delete set null,
  marked_at    timestamptz,
  attempts     int not null default 1,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (student_id, lesson, item)
);
create index if not exists student_works_status_idx on public.student_works(status, updated_at desc);
create index if not exists student_works_student_idx on public.student_works(student_id);
alter table public.student_works enable row level security;

-- هل يستطيع هذا العضو رؤية عمل هذا التلميذ في هذه المادّة وتصحيحه؟
create or replace function public._can_mark(me public.staff, p_student uuid, p_subject text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from students s where s.id = p_student and public._can_see_class(me, s.class_id)
                 and (public._class_subjects(me, s.class_id) is null or p_subject = any(public._class_subjects(me, s.class_id))));
$$;

-- ---------- التلميذ ----------
create or replace function public.student_submit_work(
  p_token uuid, p_lesson text, p_item text, p_kind text, p_title text default '',
  p_media text default null, p_media2 text default null, p_answer jsonb default '{}'::jsonb, p_auto real default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare sid uuid; subj text; st text; rid uuid;
begin
  sid := public._student_from_token(p_token);
  if coalesce(p_lesson,'') !~ '^[a-z0-9]{1,10}-[a-z]{2}-[a-z0-9]{1,12}$' or coalesce(p_item,'') !~ '^[a-z0-9_-]{1,30}$'
     or p_kind not in ('audio','image','image_audio','quiz','text') then raise exception 'BAD_INPUT' using errcode = 'P0001'; end if;
  if p_media is not null and (p_media !~ '^data:audio/[a-z0-9.+;=-]+;base64,' or length(p_media) > 1500000) then raise exception 'TOO_BIG' using errcode = 'P0001'; end if;
  if p_media2 is not null and (p_media2 !~ '^data:image/(png|jpeg|webp);base64,' or length(p_media2) > 900000) then raise exception 'TOO_BIG' using errcode = 'P0001'; end if;
  if length(coalesce(p_answer::text,'')) > 20000 then raise exception 'TOO_BIG' using errcode = 'P0001'; end if;
  if (select count(*) from student_works where student_id = sid and updated_at > now() - interval '1 day') >= 200 then
    raise exception 'RATE_LIMIT' using errcode = 'P0001'; end if;
  subj := split_part(p_lesson, '-', 2);
  st := case when p_kind = 'quiz' then 'auto' else 'submitted' end;
  insert into student_works(student_id, lesson, item, subject, kind, title, media, media2, answer, auto_score, status)
  values (sid, p_lesson, p_item, subj, p_kind, left(coalesce(p_title,''),120), p_media, p_media2, coalesce(p_answer,'{}'::jsonb),
          case when p_auto is null then null else least(1, greatest(0, p_auto)) end, st)
  on conflict (student_id, lesson, item) do update set
    kind = excluded.kind, title = excluded.title, media = excluded.media, media2 = excluded.media2, answer = excluded.answer,
    auto_score = excluded.auto_score, status = excluded.status, subject = excluded.subject,
    stars = case when excluded.status = 'auto' then student_works.stars else null end,
    comment = case when excluded.status = 'auto' then student_works.comment else '' end,
    marked_by = null, marked_at = null, attempts = student_works.attempts + 1, updated_at = now()
  returning id into rid;
  return jsonb_build_object('id', rid, 'status', st);
end $$;

-- أعمالي في درس: الحالة ونجوم المعلّم وملاحظته (دون الملفّات)
create or replace function public.student_my_works(p_token uuid, p_lesson text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare sid uuid;
begin
  sid := public._student_from_token(p_token);
  return coalesce((select jsonb_object_agg(item, jsonb_build_object('status', status, 'stars', stars, 'comment', comment,
            'auto', auto_score, 'answer', case when kind = 'quiz' then answer else null end, 'attempts', attempts, 'sent', updated_at, 'marked', marked_at))
          from student_works where student_id = sid and lesson = p_lesson), '{}'::jsonb);
end $$;

-- ---------- الطاقم ----------
-- القائمة (دون الملفّات): p_status = submitted | redo | marked | auto | all
create or replace function public.staff_works(p_status text default 'submitted', p_class uuid default null, p_lesson text default null, p_tok uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  return coalesce((select jsonb_agg(row_to_json(t) order by t.updated_at desc) from (
    select w.id, w.lesson, w.item, w.subject, w.kind, w.title, w.status, w.stars, w.comment, w.auto_score, w.answer, w.attempts,
           w.created_at, w.updated_at, w.marked_at, (select full_name from staff where id = w.marked_by) as marked_by_name,
           s.id as student_id, s.full_name as student_name, s.username, c.id as class_id, c.name as class_name,
           (select b.name_ar from grades g join branches b on b.id = g.branch_id where g.id = c.grade_id) as branch_name
      from student_works w join students s on s.id = w.student_id join classes c on c.id = s.class_id
     where (p_status is null or p_status = 'all' or w.status = p_status)
       and (p_class is null or c.id = p_class)
       and (p_lesson is null or w.lesson = p_lesson)
       and public._can_mark(me, s.id, w.subject)
     order by w.updated_at desc limit 300) t), '[]'::jsonb);
end $$;

-- عدد الأعمال التي تنتظر التصحيح (للشارة في اللوحة)
create or replace function public.staff_works_pending(p_tok uuid default null) returns int
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  return (select count(*) from student_works w where w.status = 'submitted' and public._can_mark(me, w.student_id, w.subject));
end $$;

-- عمل واحد كاملًا مع ملفّاته
create or replace function public.staff_work_get(p_id uuid, p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me staff; w student_works%rowtype;
begin
  me := public._me(p_tok);
  select * into w from student_works where id = p_id;
  if not found or not public._can_mark(me, w.student_id, w.subject) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  return jsonb_build_object('id', w.id, 'media', w.media, 'media2', w.media2, 'answer', w.answer);
end $$;

-- التصحيح: p_status = marked (مع النجوم والملاحظة) أو redo (طلب إعادة)
create or replace function public.staff_mark_work(p_id uuid, p_stars int, p_comment text, p_status text default 'marked', p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff; w student_works%rowtype;
begin
  me := public._me(p_tok);
  select * into w from student_works where id = p_id;
  if not found or not public._can_mark(me, w.student_id, w.subject) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if p_status not in ('marked','redo') then raise exception 'BAD_INPUT' using errcode = 'P0001'; end if;
  if p_status = 'marked' and (p_stars is null or p_stars not between 0 and 3) then raise exception 'BAD_INPUT' using errcode = 'P0001'; end if;
  update student_works set status = p_status, stars = case when p_status = 'marked' then p_stars else null end,
         comment = left(coalesce(p_comment,''), 500), marked_by = me.id, marked_at = now()
   where id = p_id;
end $$;

revoke all on function public._can_mark(public.staff, uuid, text) from public, anon, authenticated;
grant execute on function public.student_submit_work(uuid, text, text, text, text, text, text, jsonb, real) to anon, authenticated;
grant execute on function public.student_my_works(uuid, text) to anon, authenticated;
grant execute on function public.staff_works(text, uuid, text, uuid) to anon, authenticated;
grant execute on function public.staff_works_pending(uuid) to anon, authenticated;
grant execute on function public.staff_work_get(uuid, uuid) to anon, authenticated;
grant execute on function public.staff_mark_work(uuid, int, text, text, uuid) to anon, authenticated;
