-- =====================================================================
--  رسائل المعلّمين إلى التلاميذ (رسائل باتّجاه واحد، بلا ردود)
--  يُشغَّل في Supabase ← SQL Editor، بعد school-setup.sql و works-setup.sql.
--  يمكن تشغيله أكثر من مرّة دون ضرر.
--
--  • المعلّم وحده يرسل رسالة قصيرة إلى قسم من أقسامه كلّه أو إلى تلميذ واحد منه،
--    ويمكن أن يرفق بها درسًا واحدًا من موادّه. يرى من قرأها ومن فتح الدرس.
--  • التلميذ يراها في التطبيق (جرس وعدد غير المقروء، وشريط لأحدث رسالة).
--  • الرقابة: المشرف العامّ يرى كلّ الرسائل، ومدير الفرع يرى رسائل فرعه،
--    ويستطيعان إخفاء رسالة. المعلّم يستطيع إخفاء رسائله.
-- =====================================================================

create table if not exists public.teacher_notes (
  id           uuid primary key default gen_random_uuid(),
  author_id    uuid references public.staff(id) on delete set null,
  author_name  text not null default '',
  class_id     uuid not null references public.classes(id) on delete cascade,
  student_id   uuid references public.students(id) on delete cascade,   -- فارغ = القسم كلّه
  body         text not null check (length(body) between 1 and 1000),
  lesson_k     text,                                                    -- مفتاح الدرس المرفق (مثال: math6-lesson17)
  lesson_t     text not null default '',                                -- عنوانه وقت الإرسال
  created_at   timestamptz not null default now(),
  removed_at   timestamptz,
  removed_by   uuid references public.staff(id) on delete set null
);
create index if not exists teacher_notes_class_idx   on public.teacher_notes(class_id, created_at desc);
create index if not exists teacher_notes_student_idx on public.teacher_notes(student_id) where student_id is not null;
create index if not exists teacher_notes_author_idx  on public.teacher_notes(author_id, created_at desc);

create table if not exists public.note_reads (
  note_id     uuid not null references public.teacher_notes(id) on delete cascade,
  student_id  uuid not null references public.students(id) on delete cascade,
  read_at     timestamptz not null default now(),
  opened_at   timestamptz,                                              -- فتح الدرس المرفق
  primary key (note_id, student_id)
);

alter table public.teacher_notes enable row level security;
alter table public.note_reads    enable row level security;

-- من يرى رسالة في لوحة الطاقم: كاتبها، ومن يدير قسمها (المشرف العامّ ومدير الفرع)
create or replace function public._can_see_note(me public.staff, n public.teacher_notes) returns boolean
language sql stable security definer set search_path = public as $$
  select n.author_id = me.id or public._can_manage_class(me, n.class_id);
$$;

-- ---------- الطاقم ----------
-- إرسال رسالة. p_student فارغ = القسم كلّه. p_lesson: مفتاح درس من موادّ المرسِل (اختياريّ).
create or replace function public.staff_send_note(p_class uuid, p_student uuid, p_body text, p_lesson text default null, p_lesson_title text default null, p_tok uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare me staff; b text := btrim(coalesce(p_body,'')); lk text := nullif(btrim(coalesce(p_lesson,'')), ''); rid uuid;
begin
  me := public._me(p_tok);
  if me.role <> 'teacher' or not public._can_see_class(me, p_class) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;   -- الإدارة تراقب ولا ترسل
  if length(b) = 0 then raise exception 'BODY_REQUIRED' using errcode = 'P0001'; end if;
  if length(b) > 1000 then raise exception 'TOO_LONG' using errcode = 'P0001'; end if;
  if p_student is not null and not exists (select 1 from students where id = p_student and class_id = p_class) then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if lk is not null and (length(lk) > 80 or not public._lesson_ok(public._class_subjects(me, p_class), public._class_app(p_class), lk)) then
    raise exception 'BAD_LESSON' using errcode = 'P0001'; end if;
  if (select count(*) from teacher_notes where author_id = me.id and created_at > now() - interval '1 day') >= 60 then
    raise exception 'NOTE_LIMIT' using errcode = 'P0001'; end if;
  insert into teacher_notes(author_id, author_name, class_id, student_id, body, lesson_k, lesson_t)
  values (me.id, coalesce(nullif(me.full_name,''), me.username, ''), p_class, p_student, b, lk, case when lk is null then '' else left(btrim(coalesce(p_lesson_title,'')), 200) end)
  returning id into rid;
  return rid;
end $$;

-- قائمة الرسائل: المعلّم يرى رسائله، والمدير يرى رسائل أقسامه. p_class اختياريّ.
create or replace function public.staff_notes(p_class uuid default null, p_tok uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me staff;
begin
  me := public._me(p_tok);
  if p_class is not null and not public._can_see_class(me, p_class) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  return coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (
    select jsonb_build_object(
      'id', n.id, 'class', n.class_id, 'class_name', c.name, 'student', n.student_id, 'student_name', s.full_name,
      'author', n.author_id, 'author_name', n.author_name, 'mine', n.author_id = me.id,
      'body', n.body, 'lesson_k', n.lesson_k, 'lesson_t', n.lesson_t, 'created_at', n.created_at, 'removed', n.removed_at is not null,
      'to', case when n.student_id is null then (select count(*) from students st where st.class_id = n.class_id and st.active) else 1 end,
      'reads', coalesce((select jsonb_agg(jsonb_build_array(r.student_id, r.read_at, r.opened_at)) from note_reads r where r.note_id = n.id), '[]')
    ) x
    from teacher_notes n join classes c on c.id = n.class_id left join students s on s.id = n.student_id
    where public._can_see_note(me, n) and (p_class is null or n.class_id = p_class)
    order by n.created_at desc limit 300) q), '[]'::jsonb);
end $$;

-- إخفاء رسالة عن التلاميذ (تبقى ظاهرة للإدارة بعلامة «مخفيّة»)
create or replace function public.staff_remove_note(p_id uuid, p_tok uuid default null) returns void
language plpgsql security definer set search_path = public as $$
declare me staff; n teacher_notes;
begin
  me := public._me(p_tok);
  select * into n from teacher_notes where id = p_id;
  if not found or not public._can_see_note(me, n) then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  update teacher_notes set removed_at = now(), removed_by = me.id where id = p_id and removed_at is null;
end $$;

-- ---------- التلميذ ----------
-- رسائلي: رسائل قسمي الحاليّ ورسائلي الخاصّة، من آخر سنة، الأحدث أوّلًا
create or replace function public.student_notes(p_token uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare sid uuid; cid uuid;
begin
  sid := public._student_from_token(p_token);
  select class_id into cid from students where id = sid;
  return coalesce((select jsonb_agg(x order by x->>'at' desc) from (
    select jsonb_build_object('id', n.id, 'from', n.author_name, 'body', n.body, 'lesson', n.lesson_k, 'lesson_t', n.lesson_t,
                              'me', n.student_id is not null, 'at', n.created_at, 'read', r.read_at is not null) x
      from teacher_notes n left join note_reads r on r.note_id = n.id and r.student_id = sid
     where n.removed_at is null and n.created_at > now() - interval '365 days'
       and ((n.student_id is null and n.class_id = cid) or n.student_id = sid)
     order by n.created_at desc limit 60) q), '[]'::jsonb);
end $$;

-- تعليم رسائل بأنّها مقروءة
create or replace function public.student_notes_seen(p_token uuid, p_ids uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare sid uuid; cid uuid;
begin
  sid := public._student_from_token(p_token);
  select class_id into cid from students where id = sid;
  insert into note_reads(note_id, student_id)
  select n.id, sid from teacher_notes n
   where n.id = any(coalesce(p_ids, '{}')) and n.removed_at is null
     and ((n.student_id is null and n.class_id = cid) or n.student_id = sid)
  on conflict (note_id, student_id) do nothing;
end $$;

-- فتح الدرس المرفق برسالة
create or replace function public.student_note_opened(p_token uuid, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare sid uuid; cid uuid;
begin
  sid := public._student_from_token(p_token);
  select class_id into cid from students where id = sid;
  if not exists (select 1 from teacher_notes n where n.id = p_id and n.removed_at is null
                  and ((n.student_id is null and n.class_id = cid) or n.student_id = sid)) then return; end if;
  insert into note_reads(note_id, student_id, opened_at) values (p_id, sid, now())
  on conflict (note_id, student_id) do update set opened_at = coalesce(note_reads.opened_at, excluded.opened_at);
end $$;

-- ---------- الصلاحيات ----------
revoke all on function public._can_see_note(public.staff, public.teacher_notes) from public, anon, authenticated;
revoke all on function public.staff_send_note(uuid, uuid, text, text, text, uuid) from public;
revoke all on function public.staff_notes(uuid, uuid) from public;
revoke all on function public.staff_remove_note(uuid, uuid) from public;
revoke all on function public.student_notes(uuid) from public;
revoke all on function public.student_notes_seen(uuid, uuid[]) from public;
revoke all on function public.student_note_opened(uuid, uuid) from public;
grant execute on function public.staff_send_note(uuid, uuid, text, text, text, uuid) to anon, authenticated;
grant execute on function public.staff_notes(uuid, uuid) to anon, authenticated;
grant execute on function public.staff_remove_note(uuid, uuid) to anon, authenticated;
grant execute on function public.student_notes(uuid) to anon, authenticated;
grant execute on function public.student_notes_seen(uuid, uuid[]) to anon, authenticated;
grant execute on function public.student_note_opened(uuid, uuid) to anon, authenticated;
