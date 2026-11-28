-- =====================================================================
--  موقع مجمع مدارس الحاج امحمد شالانج · Groupe Scolaire El Hadj M'hamed Challenge
--  جداول الموقع ولوحة الإدارة (يُشغَّل مرّة واحدة في Supabase ← SQL Editor)
--
--  شغِّل أوّلًا ملفّ supabase-setup.sql (حسابات التلاميذ والطاقم)، ثمّ هذا الملفّ.
--  المدير هو نفسه مدير منصّة السنة السادسة (جدول staff، الدور admin).
--  لا يصل أحد إلى الجداول مباشرة؛ كلّ شيء يمرّ عبر دوالّ آمنة.
-- =====================================================================

-- ---------- الجداول ----------
create table if not exists public.site_apps (
  id          uuid primary key default gen_random_uuid(),
  grade       text not null default '',          -- مثال: 6 أو "الخامسة" (يظهر كبيرًا على البطاقة)
  title_ar    text not null,
  title_fr    text not null default '',
  desc_ar     text not null default '',
  desc_fr     text not null default '',
  url         text not null,                     -- مسار داخليّ (grade6/index.html) أو رابط https
  color       text not null default 'navy',      -- navy | sky | leaf | sun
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

create table if not exists public.site_settings (
  key    text primary key,
  value  text not null default ''
);

alter table public.site_apps     enable row level security;
alter table public.site_news     enable row level security;
alter table public.site_requests enable row level security;
alter table public.site_settings enable row level security;

-- منصّة السنة السادسة موجودة من البداية
insert into public.site_apps (grade, title_ar, title_fr, desc_ar, desc_fr, url, color, sort)
select '6', 'مساري إلى الإعداديّة', 'Mon parcours vers le collège',
       'كلّ دروس السنة السادسة واختباراتها، خطوة بخطوة، استعدادًا لمسابقة دخول الإعداديّة.',
       'Toutes les leçons et les tests de la 6e année, pas à pas, pour préparer le concours d''entrée au collège.',
       'grade6/index.html', 'navy', 10
where not exists (select 1 from public.site_apps);

-- ---------- دوالّ مساعدة ----------
create or replace function public._site_url_ok(p text) returns boolean
language sql immutable as $$
  -- مسموح: رابط https أو مسار داخليّ بسيط (بلا javascript: ولا //)
  select p ~* '^https://[^\s]+$' or (p ~ '^[^:\s/][^:\s]*$' and p !~ '^//');
$$;

-- ---------- للزوّار (بلا تسجيل دخول) ----------
create or replace function public.site_public() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'apps', coalesce((select jsonb_agg(to_jsonb(a) - 'created_at' order by a.sort, a.created_at)
                      from site_apps a where a.published), '[]'::jsonb),
    'news', coalesce((select jsonb_agg(to_jsonb(n) - 'created_at' order by n.published_at desc)
                      from (select * from site_news where published order by published_at desc limit 12) n), '[]'::jsonb),
    'settings', coalesce((select jsonb_object_agg(key, value) from site_settings where value <> ''), '{}'::jsonb)
  );
$$;

create or replace function public.site_submit_request(
  p_kind text, p_parent text, p_phone text, p_child text, p_level text, p_message text, p_lang text)
returns text
language plpgsql security definer set search_path = public as $$
declare ph text := regexp_replace(coalesce(p_phone,''), '[^0-9+]', '', 'g');
begin
  if p_kind not in ('register','contact') then raise exception 'BAD_KIND' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_parent,''))) < 2 or length(p_parent) > 120 then raise exception 'BAD_NAME' using errcode = 'P0001'; end if;
  if length(ph) < 8 or length(ph) > 16 then raise exception 'BAD_PHONE' using errcode = 'P0001'; end if;
  if length(coalesce(p_child,'')) > 120 or length(coalesce(p_level,'')) > 60 or length(coalesce(p_message,'')) > 2000 then
    raise exception 'TOO_LONG' using errcode = 'P0001'; end if;
  -- حماية بسيطة من الإغراق: 5 طلبات لكلّ رقم في اليوم، و300 في اليوم إجمالًا
  if (select count(*) from site_requests where phone = ph and created_at > now() - interval '1 day') >= 5
     or (select count(*) from site_requests where created_at > now() - interval '1 day') >= 300 then
    raise exception 'RATE_LIMIT' using errcode = 'P0001'; end if;
  insert into site_requests(kind, parent_name, phone, child_name, level, message, lang)
  values (p_kind, trim(p_parent), ph, trim(coalesce(p_child,'')), trim(coalesce(p_level,'')), trim(coalesce(p_message,'')),
          case when p_lang = 'fr' then 'fr' else 'ar' end);
  return 'ok';
end $$;

-- ---------- للمدير ----------
create or replace function public.site_admin_data() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  return jsonb_build_object(
    'apps', coalesce((select jsonb_agg(to_jsonb(a) order by a.sort, a.created_at) from site_apps a), '[]'::jsonb),
    'news', coalesce((select jsonb_agg(to_jsonb(n) order by n.published_at desc) from site_news n), '[]'::jsonb),
    'requests', coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at desc)
                          from (select * from site_requests order by created_at desc limit 500) r), '[]'::jsonb),
    'settings', coalesce((select jsonb_object_agg(key, value) from site_settings), '{}'::jsonb)
  );
end $$;

create or replace function public.site_save_app(
  p_id uuid, p_grade text, p_title_ar text, p_title_fr text, p_desc_ar text, p_desc_fr text,
  p_url text, p_color text, p_sort int, p_published boolean) returns uuid
language plpgsql security definer set search_path = public as $$
declare rid uuid;
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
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

create or replace function public.site_delete_app(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  delete from site_apps where id = p_id;
end $$;

create or replace function public.site_save_news(
  p_id uuid, p_title_ar text, p_title_fr text, p_body_ar text, p_body_fr text, p_link text,
  p_published boolean, p_date date) returns uuid
language plpgsql security definer set search_path = public as $$
declare rid uuid;
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_title_ar,''))) = 0 then raise exception 'TITLE_REQUIRED' using errcode = 'P0001'; end if;
  if trim(coalesce(p_link,'')) <> '' and not public._site_url_ok(trim(p_link)) then raise exception 'BAD_URL' using errcode = 'P0001'; end if;
  if p_id is null then
    insert into site_news(title_ar, title_fr, body_ar, body_fr, link, published, published_at)
    values (trim(p_title_ar), trim(coalesce(p_title_fr,'')), trim(coalesce(p_body_ar,'')), trim(coalesce(p_body_fr,'')),
            trim(coalesce(p_link,'')), coalesce(p_published,true), coalesce(p_date::timestamptz, now()))
    returning id into rid;
  else
    update site_news set title_ar = trim(p_title_ar), title_fr = trim(coalesce(p_title_fr,'')), body_ar = trim(coalesce(p_body_ar,'')),
      body_fr = trim(coalesce(p_body_fr,'')), link = trim(coalesce(p_link,'')), published = coalesce(p_published,true),
      published_at = coalesce(p_date::timestamptz, published_at)
    where id = p_id returning id into rid;
  end if;
  return rid;
end $$;

create or replace function public.site_delete_news(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  delete from site_news where id = p_id;
end $$;

create or replace function public.site_set_request(p_id uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  if p_status = 'delete' then delete from site_requests where id = p_id;
  elsif p_status in ('new','done') then update site_requests set status = p_status where id = p_id;
  end if;
end $$;

create or replace function public.site_save_settings(p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare k text; v text;
begin
  if not public._is_admin() then raise exception 'FORBIDDEN' using errcode = 'P0001'; end if;
  for k, v in select key, value from jsonb_each_text(p) loop
    if k !~ '^[a-z_]{2,40}$' or length(v) > 4000 then continue; end if;
    if k = 'map_url' and v <> '' and not public._site_url_ok(v) then raise exception 'BAD_URL' using errcode = 'P0001'; end if;
    insert into site_settings(key, value) values (k, v) on conflict (key) do update set value = excluded.value;
  end loop;
end $$;

-- ---------- الصلاحيات ----------
revoke all on function public._site_url_ok(text) from public, anon, authenticated;
revoke all on function public.site_public() from public;
revoke all on function public.site_submit_request(text, text, text, text, text, text, text) from public;
revoke all on function public.site_admin_data() from public;
revoke all on function public.site_save_app(uuid, text, text, text, text, text, text, text, int, boolean) from public;
revoke all on function public.site_delete_app(uuid) from public;
revoke all on function public.site_save_news(uuid, text, text, text, text, text, boolean, date) from public;
revoke all on function public.site_delete_news(uuid) from public;
revoke all on function public.site_set_request(uuid, text) from public;
revoke all on function public.site_save_settings(jsonb) from public;

grant execute on function public.site_public()                                                         to anon, authenticated;
grant execute on function public.site_submit_request(text, text, text, text, text, text, text)        to anon, authenticated;
grant execute on function public.site_admin_data()                                                     to authenticated;
grant execute on function public.site_save_app(uuid, text, text, text, text, text, text, text, int, boolean) to authenticated;
grant execute on function public.site_delete_app(uuid)                                                 to authenticated;
grant execute on function public.site_save_news(uuid, text, text, text, text, text, boolean, date)     to authenticated;
grant execute on function public.site_delete_news(uuid)                                                to authenticated;
grant execute on function public.site_set_request(uuid, text)                                          to authenticated;
grant execute on function public.site_save_settings(jsonb)                                             to authenticated;
-- =====================================================================
