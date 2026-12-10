-- =====================================================================
--  إضافة: حذف كلّ تلاميذ قسم دفعة واحدة (زرّ «حذف كلّ تلاميذ القسم» في صفحة القسم)
--  شغّل هذا الملفّ مرّة واحدة في Supabase ← SQL Editor ← New query ← Run.
--  لا يغيّر أيّ بيانات؛ يضيف دالّة واحدة فقط. (مضمَّن أيضًا في school-setup.sql للمشاريع الجديدة.)
-- =====================================================================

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

revoke all on function public.super_delete_class_students(uuid, text, uuid) from public;
grant execute on function public.super_delete_class_students(uuid, text, uuid) to anon, authenticated;
