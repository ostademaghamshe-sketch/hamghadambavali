-- =====================================================================
--  هم قدم با ولی — ساختار پایگاه داده Supabase
--  روش استفاده: Supabase Dashboard → SQL Editor → New query
--  محتوای این فایل را کامل بچسبانید و یک بار Run بزنید.
--  اجرای دوباره‌ی این فایل به داده‌های موجود دست نمی‌زند
--  (به‌جز اینکه حساب مدیر را اگر حذف شده باشد دوباره می‌سازد).
-- =====================================================================

-- ---------- 1) جدول‌ها ----------

create table if not exists public.users (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text not null unique,
  pass_hash text not null,
  role text not null default 'user' check (role in ('user', 'admin')),
  voted boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists public.questions (
  id uuid primary key default gen_random_uuid(),
  ord bigserial not null,
  text text not null,
  created_at timestamptz not null default now()
);

create table if not exists public.options (
  id uuid primary key default gen_random_uuid(),
  question_id uuid not null references public.questions(id) on delete cascade,
  seq int not null,
  text text not null,
  votes int not null default 0 check (votes >= 0)
);
create index if not exists options_question_idx on public.options (question_id, seq);

alter table public.questions add column if not exists section text not null default 'survey' check (section in ('survey', 'exam'));
alter table public.questions add column if not exists correct_option_id uuid references public.options(id) on delete set null;
alter table public.questions add column if not exists qtype text not null default 'mcq' check (qtype in ('mcq', 'essay'));
alter table public.questions add column if not exists qsettings jsonb not null default '{}'::jsonb;

-- نوع سوال درصدی برای نظرسنجی
alter table public.questions drop constraint if exists questions_qtype_check;
alter table public.questions add constraint questions_qtype_check check (qtype in ('mcq', 'essay', 'percent'));

-- نظرسنجی‌ها و آزمون‌های جداگانه (چند نظرسنجی / چند آزمون)
create table if not exists public.assessments (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('survey', 'exam')),
  title text not null,
  locked boolean not null default false,
  ord bigserial not null,
  created_at timestamptz not null default now()
);

alter table public.questions add column if not exists assessment_id uuid references public.assessments(id) on delete cascade;

-- گروه‌بندی سوال‌ها
alter table public.questions add column if not exists group_id uuid;
create table if not exists public.question_groups (
  id uuid primary key default gen_random_uuid(),
  assessment_id uuid not null references public.assessments(id) on delete cascade,
  title text not null,
  visible boolean not null default true,
  ord bigserial not null,
  created_at timestamptz not null default now()
);
alter table public.questions drop constraint if exists questions_group_id_fkey;
alter table public.questions add constraint questions_group_id_fkey foreign key (group_id) references public.question_groups(id) on delete set null;

-- انتقال سوال‌های قبلی به نظرسنجی/آزمون پیش‌فرض
do $$
declare
  v_id uuid;
begin
  if exists (select 1 from public.questions where assessment_id is null and section = 'survey') then
    select id into v_id from public.assessments where kind = 'survey' order by ord limit 1;
    if v_id is null then
      insert into public.assessments (kind, title) values ('survey', 'نظرسنجی') returning id into v_id;
    end if;
    update public.questions set assessment_id = v_id where assessment_id is null and section = 'survey';
  end if;
  if exists (select 1 from public.questions where assessment_id is null and section = 'exam') then
    select id into v_id from public.assessments where kind = 'exam' order by ord limit 1;
    if v_id is null then
      insert into public.assessments (kind, title) values ('exam', 'آزمون') returning id into v_id;
    end if;
    update public.questions set assessment_id = v_id where assessment_id is null and section = 'exam';
  end if;
end $$;

create table if not exists public.stats (
  id int primary key check (id = 1),
  participants int not null default 0
);
insert into public.stats (id, participants) values (1, 0) on conflict (id) do nothing;

-- تنظیمات نظرسنجی (فقط مدیر تغییر می‌دهد)
create table if not exists public.survey_settings (
  id int primary key check (id = 1),
  optional_answers boolean not null default false,
  multi_answers boolean not null default false,
  multi_all boolean not null default true,
  multi_ids jsonb not null default '[]'::jsonb,
  manual_answers boolean not null default false,
  manual_all boolean not null default true,
  manual_ids jsonb not null default '[]'::jsonb
);
insert into public.survey_settings (id) values (1) on conflict (id) do nothing;

alter table public.survey_settings add column if not exists manual_answers boolean not null default false;
alter table public.survey_settings add column if not exists manual_all boolean not null default true;
alter table public.survey_settings add column if not exists manual_ids jsonb not null default '[]'::jsonb;

-- تنظیمات آزمون (فقط مدیر تغییر می‌دهد)
create table if not exists public.exam_settings (
  id int primary key check (id = 1),
  optional_answers boolean not null default false
);
insert into public.exam_settings (id) values (1) on conflict (id) do nothing;

-- نمره‌های سوال‌های تشریحی (فقط مدیر ثبت می‌کند)
create table if not exists public.essay_grades (
  user_id uuid not null references public.users(id) on delete cascade,
  question_id uuid not null references public.questions(id) on delete cascade,
  score numeric(5,2) not null check (score >= 0 and score <= 100),
  updated_at timestamptz not null default now(),
  primary key (user_id, question_id)
);

-- پاسخ‌های هر کاربر (برای جایگزینی پاسخ قبلی هنگام ثبت دوباره)
create table if not exists public.votes (
  user_id uuid not null references public.users(id) on delete cascade,
  question_id uuid not null references public.questions(id) on delete cascade,
  option_id uuid not null references public.options(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, question_id, option_id)
);
create index if not exists votes_user_idx on public.votes (user_id);
create index if not exists votes_question_idx on public.votes (question_id);

-- پاسخ‌های متنی (دستی) کاربران
create table if not exists public.text_answers (
  user_id uuid not null references public.users(id) on delete cascade,
  question_id uuid not null references public.questions(id) on delete cascade,
  text text not null default '',
  created_at timestamptz not null default now(),
  primary key (user_id, question_id)
);
create index if not exists text_answers_user_idx on public.text_answers (user_id);

-- کدهای تأیید پیامکی (ثبت‌نام و بازیابی رمز). کد به صورت هش نگه‌داری می‌شود.
create table if not exists public.otp_codes (
  id bigserial primary key,
  phone text not null,
  purpose text not null check (purpose in ('register', 'reset')),
  code_hash text not null,
  attempts int not null default 0,
  used boolean not null default false,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '5 minutes'
);
create index if not exists otp_codes_phone_idx on public.otp_codes (phone, purpose, created_at desc);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users(id) on delete cascade,
  sender text not null check (sender in ('user', 'admin')),
  text text not null,
  ord bigserial not null,
  at timestamptz not null default now()
);
create index if not exists messages_user_idx on public.messages (user_id, ord);

create table if not exists public.sessions (
  token text primary key,
  user_id uuid not null references public.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists sessions_user_idx on public.sessions (user_id);

-- ---------- 2) امنیت جدول‌ها ----------
-- دسترسی مستقیم به جدول‌ها بسته است. برنامه فقط از راه توابع زیر کار می‌کند.

alter table public.users enable row level security;
alter table public.questions enable row level security;
alter table public.options enable row level security;
alter table public.stats enable row level security;
alter table public.messages enable row level security;
alter table public.sessions enable row level security;
alter table public.survey_settings enable row level security;
alter table public.votes enable row level security;
alter table public.otp_codes enable row level security;
alter table public.text_answers enable row level security;
alter table public.exam_settings enable row level security;
alter table public.essay_grades enable row level security;
alter table public.assessments enable row level security;
alter table public.question_groups enable row level security;

revoke all on table public.users, public.questions, public.options, public.stats, public.messages, public.sessions, public.survey_settings, public.votes, public.otp_codes, public.text_answers, public.exam_settings, public.essay_grades, public.assessments, public.question_groups from anon, authenticated;
revoke all on sequence public.questions_ord_seq, public.messages_ord_seq, public.otp_codes_id_seq, public.assessments_ord_seq, public.question_groups_ord_seq from anon, authenticated;

-- ---------- 3) توابع کمکی داخلی ----------

-- هش رمز عبور: SHA-256 با نمک تصادفی و ۱۰۰۰ بار تکرار
create or replace function public._hash_pass(p_pass text, p_salt text)
returns text
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  h bytea;
  i int;
begin
  h := sha256(convert_to(p_salt || ':' || p_pass, 'UTF8'));
  for i in 1..1000 loop
    h := sha256(h || convert_to(p_salt, 'UTF8'));
  end loop;
  return 'sha256$1000$' || p_salt || '$' || encode(h, 'hex');
end $$;

create or replace function public._new_salt()
returns text
language sql
volatile
set search_path = public, pg_temp
as $$
  select replace(gen_random_uuid()::text, '-', '')
$$;

create or replace function public._check_pass(p_pass text, p_hash text)
returns boolean
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  parts text[];
begin
  parts := string_to_array(coalesce(p_hash, ''), '$');
  if array_length(parts, 1) < 4 or parts[1] <> 'sha256' then
    return false;
  end if;
  return public._hash_pass(p_pass, parts[3]) = p_hash;
end $$;

create or replace function public._new_token()
returns text
language sql
volatile
set search_path = public, pg_temp
as $$
  select replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
$$;

-- نرمال‌سازی نام: حذف فاصله‌های اضافه، یکسان‌سازی ی و ک فارسی
create or replace function public._norm_name(p_name text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select regexp_replace(btrim(translate(coalesce(p_name, ''), 'يكة', 'یکه')), '\s+', ' ', 'g')
$$;

create or replace function public._valid_name(p_name text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $$
  select coalesce(p_name, '') ~ '^[ء-غف-يپچژکگی‌]+(\s+[ء-غف-يپچژکگی‌]+)+$'
$$;

-- نرمال‌سازی شماره تلفن: ارقام فارسی → انگلیسی، حذف فاصله و خط تیره، تبدیل +98
create or replace function public._norm_phone(p_phone text)
returns text
language plpgsql
immutable
set search_path = public, pg_temp
as $$
declare
  s text;
begin
  s := translate(coalesce(p_phone, ''), '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789');
  s := regexp_replace(s, '[\s\-()]', '', 'g');
  if left(s, 3) = '+98' then
    s := '0' || substr(s, 4);
  elsif left(s, 4) = '0098' then
    s := '0' || substr(s, 5);
  elsif left(s, 2) = '98' and length(s) = 12 then
    s := '0' || substr(s, 3);
  end if;
  return s;
end $$;

create or replace function public._user_json(u public.users)
returns jsonb
language sql
immutable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'id', u.id::text,
    'name', u.name,
    'phone', u.phone,
    'role', u.role,
    'voted', u.voted,
    'createdAt', (extract(epoch from u.created_at) * 1000)::bigint
  )
$$;

create or replace function public._auth(p_token text)
returns public.users
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select u.*
  from public.sessions s
  join public.users u on u.id = s.user_id
  where s.token = p_token and length(coalesce(p_token, '')) >= 16
$$;

create or replace function public._require_login(p_token text)
returns public.users
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
begin
  v_user := public._auth(p_token);
  if v_user.id is null then
    raise exception 'not_logged_in';
  end if;
  return v_user;
end $$;

create or replace function public._require_admin(p_token text)
returns public.users
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
begin
  v_user := public._auth(p_token);
  if v_user.id is null then
    raise exception 'not_logged_in';
  end if;
  if v_user.role <> 'admin' then
    raise exception 'not_admin';
  end if;
  return v_user;
end $$;

-- بررسی کد تأیید پیامکی: آخرین کد استفاده‌نشده‌ی همان شماره و هدف را می‌سنجد.
-- برمی‌گرداند: {"ok": true} یا {"ok": false, "error": "otp_invalid|otp_expired|otp_too_many_tries", "left": تعداد تلاش باقی‌مانده}
-- کد درست را مصرف‌شده می‌کند. (خطا برنمی‌گرداند تا شمارش تلاش‌های اشتباه پاک نشود.)
create or replace function public._check_otp(p_phone text, p_purpose text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_row public.otp_codes;
  v_code text;
begin
  v_code := btrim(translate(coalesce(p_code, ''), '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789'));

  select * into v_row
  from public.otp_codes
  where phone = p_phone and purpose = p_purpose and not used
  order by created_at desc
  limit 1
  for update;

  if v_row.id is null then
    return jsonb_build_object('ok', false, 'error', 'otp_invalid', 'left', 0);
  end if;
  if v_row.expires_at < now() then
    update public.otp_codes set used = true where id = v_row.id;
    return jsonb_build_object('ok', false, 'error', 'otp_expired', 'left', 0);
  end if;
  if v_row.attempts >= 5 then
    update public.otp_codes set used = true where id = v_row.id;
    return jsonb_build_object('ok', false, 'error', 'otp_too_many_tries', 'left', 0);
  end if;
  if v_code !~ '^[0-9]{5}$' or not public._check_pass(v_code, v_row.code_hash) then
    update public.otp_codes set attempts = attempts + 1 where id = v_row.id;
    if v_row.attempts + 1 >= 5 then
      update public.otp_codes set used = true where id = v_row.id;
      return jsonb_build_object('ok', false, 'error', 'otp_too_many_tries', 'left', 0);
    end if;
    return jsonb_build_object('ok', false, 'error', 'otp_invalid', 'left', 4 - v_row.attempts);
  end if;

  update public.otp_codes set used = true where id = v_row.id;
  return jsonb_build_object('ok', true);
end $$;

-- ---------- 4) توابع اصلی برنامه (RPC) ----------

-- خواندن همه داده‌های لازم برای صفحه‌ها
create or replace function public.app_state(p_token text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
  v_questions jsonb;
  v_users jsonb;
  v_chats jsonb;
  v_msgs jsonb;
  v_participants int;
  v_settings jsonb;
  v_exam_settings jsonb;
  v_my_votes jsonb;
  v_self jsonb;
  v_user_votes jsonb;
  v_assessments jsonb;
  v_groups jsonb;
  v_my_done jsonb;
begin
  if p_token is not null and length(p_token) >= 16 then
    select u.* into v_user
    from public.sessions s join public.users u on u.id = s.user_id
    where s.token = p_token;
  end if;

  select coalesce(jsonb_agg(
      jsonb_build_object(
        'id', q.id::text,
        'text', q.text,
        'section', q.section,
        'assessmentId', q.assessment_id::text,
        'groupId', q.group_id::text,
        'qtype', q.qtype,
        'qsettings', coalesce(q.qsettings, '{}'::jsonb),
        'correctOptionId', q.correct_option_id::text,
        'options', coalesce((
          select jsonb_agg(jsonb_build_object('id', o.id::text, 'text', o.text, 'votes', (select count(*)::int from public.votes v where v.option_id = o.id)) order by o.seq)
          from public.options o where o.question_id = q.id
        ), '[]'::jsonb)
      ) order by q.ord
    ), '[]'::jsonb)
  into v_questions
  from public.questions q;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', a.id::text,
      'kind', a.kind,
      'title', a.title,
      'locked', a.locked,
      'doneCount', (select count(distinct d.uid) from (
        select v.user_id as uid from public.votes v join public.questions q on q.id = v.question_id where q.assessment_id = a.id
        union
        select ta.user_id as uid from public.text_answers ta join public.questions q on q.id = ta.question_id where q.assessment_id = a.id
      ) d)
    ) order by a.ord), '[]'::jsonb)
  into v_assessments
  from public.assessments a;

  select participants into v_participants from public.stats where id = 1;
  v_participants := coalesce(v_participants, 0);

  select coalesce(jsonb_build_object(
      'optional', s.optional_answers,
      'multi', s.multi_answers,
      'multiAll', s.multi_all,
      'multiIds', coalesce(s.multi_ids, '[]'::jsonb),
      'manual', s.manual_answers,
      'manualAll', s.manual_all,
      'manualIds', coalesce(s.manual_ids, '[]'::jsonb)
    ), '{"optional": false, "multi": false, "multiAll": true, "multiIds": [], "manual": false, "manualAll": true, "manualIds": []}'::jsonb)
  into v_settings
  from public.survey_settings s where s.id = 1;
  v_settings := coalesce(v_settings, '{"optional": false, "multi": false, "multiAll": true, "multiIds": [], "manual": false, "manualAll": true, "manualIds": []}'::jsonb);

  select jsonb_build_object('optional', s.optional_answers)
  into v_exam_settings
  from public.exam_settings s where s.id = 1;
  v_exam_settings := coalesce(v_exam_settings, '{"optional": false}'::jsonb);

  if v_user.id is null then
    return jsonb_build_object('questions', v_questions, 'participants', v_participants);
  end if;

  v_self := public._user_json(v_user);

  if v_user.role = 'admin' then
    select coalesce(jsonb_agg(public._user_json(u) order by u.created_at, u.id), '[]'::jsonb)
    into v_users
    from public.users u;

    select coalesce(jsonb_agg(jsonb_build_object('userId', m.user_id::text, 'messages', m.msgs)), '[]'::jsonb)
    into v_chats
    from (
      select msg.user_id,
             jsonb_agg(jsonb_build_object(
               'id', msg.id::text,
               'from', msg.sender,
               'text', msg.text,
               'at', (extract(epoch from msg.at) * 1000)::bigint
             ) order by msg.ord) as msgs
      from public.messages msg
      group by msg.user_id
    ) m;

    select coalesce(jsonb_agg(jsonb_build_object('userId', u.id::text, 'answers', ans.answers) order by u.created_at, u.id), '[]'::jsonb)
    into v_user_votes
    from public.users u
    cross join lateral (
      select coalesce((
        select jsonb_agg(x.obj order by x.created_at)
        from (
          select v.created_at as created_at,
                 jsonb_build_object('q', v.question_id::text, 'o', v.option_id::text, 't', ta.text, 'g', g.score) as obj
          from public.votes v
          left join public.text_answers ta on ta.user_id = v.user_id and ta.question_id = v.question_id
          left join public.essay_grades g on g.user_id = v.user_id and g.question_id = v.question_id
          where v.user_id = u.id
          union all
          select ta.created_at as created_at,
                 jsonb_build_object('q', ta.question_id::text, 'o', null, 't', ta.text, 'g', g.score) as obj
          from public.text_answers ta
          left join public.essay_grades g on g.user_id = ta.user_id and g.question_id = ta.question_id
          where ta.user_id = u.id
            and not exists (select 1 from public.votes v where v.user_id = ta.user_id and v.question_id = ta.question_id)
        ) x
      ), '[]'::jsonb) as answers
    ) ans
    where u.role <> 'admin' and ans.answers <> '[]'::jsonb;
    v_user_votes := coalesce(v_user_votes, '[]'::jsonb);

    select coalesce(jsonb_agg(jsonb_build_object('id', g.id::text, 'assessmentId', g.assessment_id::text, 'title', g.title, 'visible', g.visible) order by g.ord), '[]'::jsonb)
    into v_groups
    from public.question_groups g;

    return jsonb_build_object(
      'questions', v_questions,
      'participants', v_participants,
      'assessments', v_assessments,
      'groups', coalesce(v_groups, '[]'::jsonb),
      'users', v_users,
      'chats', v_chats,
      'settings', v_settings,
      'examSettings', v_exam_settings,
      'userVotes', v_user_votes,
      'user', v_self
    );
  end if;

  select coalesce(jsonb_agg(distinct q.assessment_id::text), '[]'::jsonb)
  into v_my_done
  from public.questions q
  where q.assessment_id is not null and (
    exists (select 1 from public.votes v where v.user_id = v_user.id and v.question_id = q.id)
    or exists (select 1 from public.text_answers ta where ta.user_id = v_user.id and ta.question_id = q.id and btrim(ta.text) <> '')
  );

  select coalesce(jsonb_agg(jsonb_build_object('id', g.id::text, 'assessmentId', g.assessment_id::text, 'title', g.title, 'visible', g.visible) order by g.ord), '[]'::jsonb)
  into v_groups
  from public.question_groups g
  where g.visible;

  select coalesce(jsonb_agg(x.obj order by x.created_at), '[]'::jsonb)
  into v_my_votes
  from (
    select v.created_at as created_at,
           jsonb_build_object('q', v.question_id::text, 'o', v.option_id::text, 't', ta.text, 'g', g.score) as obj
    from public.votes v
    left join public.text_answers ta on ta.user_id = v.user_id and ta.question_id = v.question_id
    left join public.essay_grades g on g.user_id = v.user_id and g.question_id = v.question_id
    where v.user_id = v_user.id
    union all
    select ta.created_at as created_at,
           jsonb_build_object('q', ta.question_id::text, 'o', null, 't', ta.text, 'g', g.score) as obj
    from public.text_answers ta
    left join public.essay_grades g on g.user_id = ta.user_id and g.question_id = ta.question_id
    where ta.user_id = v_user.id
      and not exists (select 1 from public.votes v where v.user_id = ta.user_id and v.question_id = ta.question_id)
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', msg.id::text,
      'from', msg.sender,
      'text', msg.text,
      'at', (extract(epoch from msg.at) * 1000)::bigint
    ) order by msg.ord), '[]'::jsonb)
  into v_msgs
  from public.messages msg
  where msg.user_id = v_user.id;

  return jsonb_build_object(
    'questions', v_questions,
    'participants', v_participants,
    'assessments', v_assessments,
    'groups', coalesce(v_groups, '[]'::jsonb),
    'myDone', coalesce(v_my_done, '[]'::jsonb),
    'settings', v_settings,
    'examSettings', v_exam_settings,
    'myVotes', v_my_votes,
    'users', jsonb_build_array(v_self),
    'chats', case when jsonb_array_length(v_msgs) > 0
                  then jsonb_build_array(jsonb_build_object('userId', v_user.id::text, 'messages', v_msgs))
                  else '[]'::jsonb end,
    'user', v_self
  );
end $$;

-- ساخت کد تأیید پیامکی (فقط برای Edge Function با کلید service_role)
-- هدف: register برای ثبت‌نام، reset برای بازیابی رمز. کد ۵ رقمی را برمی‌گرداند.
create or replace function public.otp_request(p_phone text, p_purpose text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_phone text;
  v_purpose text;
  v_code text;
begin
  v_phone := public._norm_phone(p_phone);
  if v_phone !~ '^09[0-9]{9}$' then
    raise exception 'invalid_phone';
  end if;

  v_purpose := lower(btrim(coalesce(p_purpose, '')));
  if v_purpose not in ('register', 'reset') then
    raise exception 'invalid_purpose';
  end if;

  if v_purpose = 'register' and exists (select 1 from public.users where phone = v_phone) then
    raise exception 'phone_taken';
  end if;
  if v_purpose = 'reset' and not exists (select 1 from public.users where phone = v_phone) then
    raise exception 'phone_not_found';
  end if;

  -- فاصله‌ی حداقلی بین دو پیامک برای یک شماره
  if exists (select 1 from public.otp_codes where phone = v_phone and created_at > now() - interval '60 seconds') then
    raise exception 'otp_cooldown';
  end if;
  -- حداکثر ۵ پیامک در ۱۰ دقیقه برای یک شماره
  if (select count(*) from public.otp_codes where phone = v_phone and created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'otp_rate_limited';
  end if;

  -- کدهای قبلی همان هدف باطل می‌شوند و کدهای خیلی قدیمی پاک می‌شوند
  update public.otp_codes set used = true
  where phone = v_phone and purpose = v_purpose and not used;
  delete from public.otp_codes where created_at < now() - interval '1 day';

  v_code := (10000 + floor(random() * 90000)::int)::text;
  insert into public.otp_codes (phone, purpose, code_hash)
  values (v_phone, v_purpose, public._hash_pass(v_code, public._new_salt()));

  return jsonb_build_object('code', v_code, 'phone', v_phone);
end $$;

-- ثبت نام کاربر جدید با کد تأیید پیامکی
create or replace function public.register_user_otp(p_name text, p_phone text, p_pass text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_name text;
  v_phone text;
  v_user public.users;
  v_token text;
  v_otp jsonb;
begin
  v_name := public._norm_name(p_name);
  if v_name = '' then
    raise exception 'invalid_name';
  end if;
  if not public._valid_name(v_name) then
    raise exception 'invalid_name';
  end if;

  v_phone := public._norm_phone(p_phone);
  if v_phone !~ '^09[0-9]{9}$' then
    raise exception 'invalid_phone';
  end if;

  if p_pass is null or length(p_pass) < 6 then
    raise exception 'short_pass';
  end if;

  if exists (select 1 from public.users where phone = v_phone) then
    raise exception 'phone_taken';
  end if;

  v_otp := public._check_otp(v_phone, 'register', p_code);
  if not (v_otp->>'ok')::boolean then
    return jsonb_build_object('ok', false, 'error', v_otp->>'error', 'left', coalesce((v_otp->>'left')::int, 0));
  end if;

  insert into public.users (name, phone, pass_hash, role)
  values (v_name, v_phone, public._hash_pass(p_pass, public._new_salt()), 'user')
  returning * into v_user;

  delete from public.sessions where created_at < now() - interval '180 days';
  v_token := public._new_token();
  insert into public.sessions (token, user_id) values (v_token, v_user.id);

  return jsonb_build_object('ok', true, 'token', v_token, 'user', public._user_json(v_user));
exception
  when unique_violation then
    raise exception 'phone_taken';
end $$;

-- بازیابی رمز با کد تأیید پیامکی
create or replace function public.reset_password_otp(p_phone text, p_code text, p_pass text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_phone text;
  v_user public.users;
  v_otp jsonb;
begin
  v_phone := public._norm_phone(p_phone);
  if v_phone !~ '^09[0-9]{9}$' then
    raise exception 'invalid_phone';
  end if;

  if p_pass is null or length(p_pass) < 6 then
    raise exception 'short_pass';
  end if;

  select * into v_user from public.users where phone = v_phone;
  if v_user.id is null then
    raise exception 'phone_not_found';
  end if;

  v_otp := public._check_otp(v_phone, 'reset', p_code);
  if not (v_otp->>'ok')::boolean then
    return jsonb_build_object('ok', false, 'error', v_otp->>'error', 'left', coalesce((v_otp->>'left')::int, 0));
  end if;

  update public.users
  set pass_hash = public._hash_pass(p_pass, public._new_salt())
  where id = v_user.id;

  delete from public.sessions where user_id = v_user.id;

  return jsonb_build_object('ok', true);
end $$;

-- تابع قدیمی ثبت نام بدون کد دیگر استفاده نمی‌شود و حذف می‌شود
drop function if exists public.register_user(text, text, text);

-- ورود با شماره تلفن و رمز عبور
create or replace function public.login_user(p_phone text, p_pass text)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
  v_token text;
begin
  select u.* into v_user from public.users u where u.phone = public._norm_phone(p_phone);

  if v_user.id is null or not public._check_pass(coalesce(p_pass, ''), v_user.pass_hash) then
    raise exception 'bad_credentials';
  end if;

  delete from public.sessions where created_at < now() - interval '180 days';
  v_token := public._new_token();
  insert into public.sessions (token, user_id) values (v_token, v_user.id);

  return jsonb_build_object('token', v_token, 'user', public._user_json(v_user));
end $$;

-- خروج از حساب (حذف نشست)
create or replace function public.logout_user(p_token text)
returns boolean
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
begin
  delete from public.sessions where token = p_token;
  return true;
end $$;

-- ویرایش اطلاعات حساب خود کاربر
create or replace function public.update_account(p_token text, p_name text, p_phone text, p_pass text default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
  v_name text;
  v_phone text;
begin
  v_user := public._require_login(p_token);

  v_name := public._norm_name(p_name);
  if not public._valid_name(v_name) then
    raise exception 'invalid_name';
  end if;

  v_phone := public._norm_phone(p_phone);
  if v_phone !~ '^09[0-9]{9}$' then
    raise exception 'invalid_phone';
  end if;

  if exists (select 1 from public.users where phone = v_phone and id <> v_user.id) then
    raise exception 'phone_in_use';
  end if;

  if p_pass is not null and p_pass <> '' and length(p_pass) < 6 then
    raise exception 'short_pass';
  end if;

  update public.users set
    name = v_name,
    phone = v_phone,
    pass_hash = case when p_pass is not null and p_pass <> ''
                     then public._hash_pass(p_pass, public._new_salt())
                     else pass_hash end
  where id = v_user.id
  returning * into v_user;

  return public._user_json(v_user);
exception
  when unique_violation then
    raise exception 'phone_in_use';
end $$;

-- حذف حساب خود کاربر (رأی‌های ثبت‌شده در نظرسنجی می‌ماند)
create or replace function public.delete_account(p_token text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
begin
  v_user := public._require_login(p_token);
  if v_user.role = 'admin' then
    raise exception 'not_allowed';
  end if;
  delete from public.users where id = v_user.id;
  return true;
end $$;

-- افزودن سوال (فقط مدیر)
drop function if exists public.add_question(text, text, jsonb);
drop function if exists public.add_question(text, text, jsonb, text);
drop function if exists public.add_question(text, text, jsonb, text, text);
drop function if exists public.add_question(text, text, jsonb, text, text, integer);
drop function if exists public.add_question(text, text, jsonb, text, text, integer, text);
drop function if exists public.add_question(text, text, jsonb, text, text, integer, text, jsonb);

create or replace function public.add_question(p_token text, p_text text, p_options jsonb, p_section text default 'survey', p_correct text default null, p_correct_index int default null, p_qtype text default 'mcq', p_qsettings jsonb default null, p_assessment_id uuid default null)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_admin public.users;
  v_text text;
  v_section text;
  v_qtype text;
  v_qid uuid;
  v_aid uuid := p_assessment_id;
  v_opt text;
  v_seq int := 0;
  v_count int := 0;
  v_correct uuid;
  v_pmin numeric := 0;
  v_pmax numeric := 100;
  v_pstep numeric := 5;
  v_qsettings jsonb := '{}'::jsonb;
  v_marks jsonb := '[]'::jsonb;
  v_m jsonb;
  v_mv numeric;
  v_ml text;
  v_manual boolean := false;
begin
  v_admin := public._require_admin(p_token);

  v_text := btrim(coalesce(p_text, ''));
  if v_text = '' then
    raise exception 'empty_question';
  end if;

  v_section := lower(btrim(coalesce(p_section, 'survey')));
  if v_section not in ('survey', 'exam') then
    v_section := 'survey';
  end if;

  if v_aid is null then
    select id into v_aid from public.assessments where kind = v_section order by ord limit 1;
    if v_aid is null then
      insert into public.assessments (kind, title) values (v_section, case when v_section = 'exam' then 'آزمون' else 'نظرسنجی' end) returning id into v_aid;
    end if;
  else
    select case when a.kind = 'exam' then 'exam' else 'survey' end into v_section from public.assessments a where a.id = v_aid;
    if v_section is null then
      raise exception 'bad_request';
    end if;
  end if;

  v_qtype := lower(btrim(coalesce(p_qtype, 'mcq')));
  if v_section = 'exam' then
    if v_qtype not in ('mcq', 'essay') then
      v_qtype := 'mcq';
    end if;
  else
    if v_qtype not in ('mcq', 'percent') then
      v_qtype := 'mcq';
    end if;
  end if;

  if v_qtype = 'percent' then
    begin
      v_pmin := coalesce((p_qsettings->>'pmin')::numeric, 0);
      v_pmax := coalesce((p_qsettings->>'pmax')::numeric, 100);
      v_pstep := coalesce((p_qsettings->>'pstep')::numeric, 5);
    exception when others then
      raise exception 'bad_pct_settings';
    end;
    if v_pmin < 0 or v_pmax > 100 or v_pmin >= v_pmax then
      raise exception 'bad_pct_settings';
    end if;
    if v_pstep not in (50, 25, 20, 10, 5, 2.5) then
      raise exception 'bad_pct_settings';
    end if;
    if mod(v_pmin, v_pstep) <> 0 or mod(v_pmax, v_pstep) <> 0 or (v_pmax - v_pmin) < v_pstep then
      raise exception 'bad_pct_settings';
    end if;
    if p_qsettings ? 'marks' then
      if jsonb_typeof(p_qsettings->'marks') <> 'array' then
        raise exception 'bad_pct_settings';
      end if;
      for v_m in select value from jsonb_array_elements(p_qsettings->'marks') loop
        begin
          v_mv := (v_m->>'v')::numeric;
          v_ml := btrim(coalesce(v_m->>'label', ''));
        exception when others then
          continue;
        end;
        if v_mv is null or v_mv < v_pmin or v_mv > v_pmax or mod(v_mv - v_pmin, v_pstep) <> 0 then
          raise exception 'bad_pct_settings';
        end if;
        if length(v_ml) > 80 then v_ml := left(v_ml, 80); end if;
        v_marks := v_marks || jsonb_build_array(jsonb_build_object('v', v_mv, 'label', v_ml));
      end loop;
    end if;
    v_qsettings := jsonb_build_object('pmin', v_pmin, 'pmax', v_pmax, 'pstep', v_pstep, 'marks', v_marks);
  end if;

  if v_qtype = 'mcq' and v_section = 'survey' then
    select coalesce(manual_answers, false) into v_manual from public.survey_settings where id = 1;
  end if;

  if v_qtype = 'mcq' then
    if p_options is null or jsonb_typeof(p_options) <> 'array' then
      if v_section = 'survey' and v_manual then
        p_options := '[]'::jsonb;
      else
        raise exception 'need_two_options';
      end if;
    end if;
  end if;

  insert into public.questions (text, section, qtype, qsettings, assessment_id) values (v_text, v_section, v_qtype, v_qsettings, v_aid) returning id into v_qid;

  if v_qtype in ('essay', 'percent') then
    return v_qid::text;
  end if;

  for v_opt in select btrim(x) from jsonb_array_elements_text(coalesce(p_options, '[]'::jsonb)) as t(x) loop
    if v_opt <> '' then
      v_seq := v_seq + 1;
      insert into public.options (question_id, seq, text) values (v_qid, v_seq, v_opt);
      v_count := v_count + 1;
    end if;
  end loop;

  if v_count < 2 and not (v_section = 'survey' and v_manual) then
    raise exception 'need_two_options';
  end if;

  if p_correct_index is not null and p_correct_index >= 1 and p_correct_index <= v_count then
    select id into v_correct from public.options where question_id = v_qid order by seq offset (p_correct_index - 1) limit 1;
    if v_correct is not null then
      update public.questions set correct_option_id = v_correct where id = v_qid;
    end if;
  end if;

  if p_correct is not null and btrim(p_correct) <> '' then
    begin
      v_correct := p_correct::uuid;
    exception when others then
      v_correct := null;
    end;
    if v_correct is not null and exists (select 1 from public.options o where o.id = v_correct and o.question_id = v_qid) then
      update public.questions set correct_option_id = v_correct where id = v_qid;
    end if;
  end if;

  return v_qid::text;
end $$;

-- حذف یک سوال (فقط مدیر)
create or replace function public.delete_question(p_token text, p_id text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._require_admin(p_token);
  delete from public.questions where id = p_id::uuid;
  return true;
end $$;

-- جابه‌جایی ترتیب سوال‌ها (فقط مدیر)
create or replace function public.reorder_questions(p_token text, p_ids jsonb)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_i int := 0;
  v_id text;
begin
  perform public._require_admin(p_token);
  if p_ids is null or jsonb_typeof(p_ids) <> 'array' then
    raise exception 'bad_request';
  end if;
  for v_id in select jsonb_array_elements_text(p_ids) loop
    v_i := v_i + 1;
    update public.questions set ord = v_i where id = v_id::uuid;
  end loop;
  return true;
end $$;

-- تنظیم گزینه صحیح برای یک سوال آزمون (فقط مدیر)
create or replace function public.set_question_correct(p_token text, p_id text, p_option_id text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._require_admin(p_token);
  if p_option_id is null or btrim(p_option_id) = '' then
    update public.questions set correct_option_id = null where id = p_id::uuid;
  else
    if not exists (select 1 from public.options o where o.id = p_option_id::uuid and o.question_id = p_id::uuid) then
      raise exception 'bad_request';
    end if;
    update public.questions set correct_option_id = p_option_id::uuid where id = p_id::uuid;
  end if;
  return true;
end $$;

-- پاک کردن همه سوال‌ها و نتایج (فقط مدیر)
create or replace function public.clear_all(p_token text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._require_admin(p_token);
  delete from public.votes;
  delete from public.text_answers;
  delete from public.questions;
  update public.stats set participants = 0 where id = 1;
  update public.users set voted = false where voted;
  return true;
end $$;

-- منطق مشترک ثبت پاسخ برای یک کاربر (ثبت خود کاربر یا ویرایش مدیر)
-- پاسخ‌های قبلی کاربر حذف و پاسخ‌های جدید جایگزین می‌شوند.
-- در سوال‌های تک‌گزینه‌ای فقط یک گزینه و در سوال‌های چندگزینه‌ای چند گزینه پذیرفته می‌شود.
drop function if exists public._submit_votes_for(public.users, jsonb, jsonb, text);
create or replace function public._submit_votes_for(v_user public.users, p_answers jsonb, p_texts jsonb default null, p_section text default null, p_assessment_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_sec text;
  v_total int;
  v_answered int;
  v_set public.survey_settings;
  v_eset public.exam_settings;
  v_optional boolean;
  v_multi boolean;
  v_multi_all boolean;
  v_manual boolean;
  v_q_multi boolean;
  v_required int;
  v_answered_required int;
  v_qid uuid;
  v_oid uuid;
  v_qqtype text;
  v_pmin numeric;
  v_pmax numeric;
  v_pstep numeric;
  v_pct numeric;
  v_aid uuid;
  v_locked boolean;
  r record;
  x record;
begin
  v_sec := lower(btrim(coalesce(p_section, 'survey')));
  if v_sec = '' then v_sec := 'survey'; end if;
  if v_sec not in ('survey', 'exam') then
    raise exception 'bad_request';
  end if;

  if p_assessment_id is not null and btrim(p_assessment_id) <> '' then
    begin
      v_aid := p_assessment_id::uuid;
    exception when others then
      raise exception 'bad_request';
    end;
  else
    select id into v_aid from public.assessments where kind = v_sec order by ord limit 1;
  end if;
  if v_aid is null then
    raise exception 'no_questions';
  end if;
  select case when a.kind = 'exam' then 'exam' else 'survey' end, a.locked
    into v_sec, v_locked
    from public.assessments a where a.id = v_aid;
  if v_sec is null then
    raise exception 'stale_questions';
  end if;
  if coalesce(v_locked, false) then
    raise exception 'locked';
  end if;

  select count(*) into v_total from public.questions where assessment_id = v_aid;
  if v_total = 0 then
    raise exception 'no_questions';
  end if;

  if p_answers is null then p_answers := '[]'::jsonb; end if;
  if jsonb_typeof(p_answers) <> 'array' then
    raise exception 'bad_request';
  end if;
  if p_texts is null then p_texts := '[]'::jsonb; end if;
  if jsonb_typeof(p_texts) <> 'array' then
    raise exception 'bad_request';
  end if;

  if v_sec = 'survey' then
    select * into v_set from public.survey_settings where id = 1;
    v_optional := coalesce(v_set.optional_answers, false);
    v_multi := coalesce(v_set.multi_answers, false);
    v_multi_all := coalesce(v_set.multi_all, true);
    v_manual := coalesce(v_set.manual_answers, false);
  else
    select * into v_eset from public.exam_settings where id = 1;
    v_optional := coalesce(v_eset.optional_answers, false);
    v_multi := false;
    v_multi_all := false;
    v_manual := false;
  end if;

  -- بررسی درستی سوال‌ها و گزینه‌ها
  for r in select distinct e->>'q' as qid, e->>'o' as oid from jsonb_array_elements(p_answers) e loop
    begin
      v_qid := r.qid::uuid;
      v_oid := r.oid::uuid;
    exception when others then
      raise exception 'stale_questions';
    end;
    if not exists (
      select 1 from public.options o join public.questions q on q.id = o.question_id
      where o.id = v_oid and o.question_id = v_qid and q.assessment_id = v_aid and q.qtype = 'mcq'
    ) then
      raise exception 'stale_questions';
    end if;
  end loop;

  -- شمارش سوال‌های پاسخ‌داده‌شده در همان بخش
  select count(distinct q.id) into v_answered
  from public.questions q
  where q.assessment_id = v_aid and (
    ((q.qtype in ('essay', 'percent')) and exists (
      select 1 from jsonb_array_elements(p_texts) e
      where e->>'q' = q.id::text and btrim(coalesce(e->>'t', '')) <> ''
    ))
    or (q.qtype = 'mcq' and (
      exists (select 1 from jsonb_array_elements(p_answers) e where e->>'q' = q.id::text)
      or (v_sec = 'survey' and coalesce((q.qsettings->>'manual')::boolean, v_manual, false) and exists (
        select 1 from jsonb_array_elements(p_texts) e
        where e->>'q' = q.id::text and btrim(coalesce(e->>'t', '')) <> ''
      ))
    ))
  );

  if v_answered = 0 then
    raise exception 'need_one_answer';
  end if;

  -- سوال‌هایی که پاسخ دادن به آن‌ها اجباری است (تنظیم اختصاصی هر سوال، وگرنه تنظیم کلی)
  select count(*) into v_required
  from public.questions q
  where q.assessment_id = v_aid
    and not coalesce((q.qsettings->>'optional')::boolean, v_optional, false);

  select count(distinct q.id) into v_answered_required
  from public.questions q
  where q.assessment_id = v_aid
    and not coalesce((q.qsettings->>'optional')::boolean, v_optional, false)
    and (
      ((q.qtype in ('essay', 'percent')) and exists (
        select 1 from jsonb_array_elements(p_texts) e
        where e->>'q' = q.id::text and btrim(coalesce(e->>'t', '')) <> ''
      ))
      or (q.qtype = 'mcq' and (
        exists (select 1 from jsonb_array_elements(p_answers) e where e->>'q' = q.id::text)
        or (v_sec = 'survey' and coalesce((q.qsettings->>'manual')::boolean, v_manual, false) and exists (
          select 1 from jsonb_array_elements(p_texts) e
          where e->>'q' = q.id::text and btrim(coalesce(e->>'t', '')) <> ''
        ))
      ))
    );

  if v_answered_required < v_required then
    raise exception 'need_all_answers';
  end if;

  -- در سوال‌های تک‌گزینه‌ای فقط یک گزینه مجاز است (تنظیم چندگزینه‌ای اختصاصی هر سوال، وگرنه تنظیم کلی)
  for r in
    select e->>'q' as qid, count(distinct e->>'o') as n
    from jsonb_array_elements(p_answers) e
    group by e->>'q'
  loop
    if r.n > 1 then
      if v_sec <> 'survey' then
        raise exception 'single_choice_only';
      end if;
      select coalesce((q.qsettings->>'multi')::boolean, v_multi, false) into v_q_multi
      from public.questions q where q.id = r.qid::uuid;
      if not coalesce(v_q_multi, false) then
        raise exception 'single_choice_only';
      end if;
    end if;
  end loop;

  -- در نظرسنجی، اگر سوال چندگزینه‌ای نباشد، پاسخ دستی و انتخاب گزینه با هم مجاز نیست
  if v_sec = 'survey' then
    for r in
      select e->>'q' as qid
      from jsonb_array_elements(p_texts) e
      where btrim(coalesce(e->>'t', '')) <> ''
    loop
      begin
        v_qid := r.qid::uuid;
      exception when others then
        continue;
      end;
      if exists (
        select 1 from public.questions q
        where q.id = v_qid and q.assessment_id = v_aid and q.qtype = 'mcq'
          and coalesce((q.qsettings->>'manual')::boolean, v_manual, false)
          and not coalesce((q.qsettings->>'multi')::boolean, v_multi, false)
      ) and exists (
        select 1 from jsonb_array_elements(p_answers) e where e->>'q' = r.qid
      ) then
        raise exception 'manual_or_option';
      end if;
    end loop;
  end if;

  -- بررسی پاسخ‌های درصدی نظرسنجی: عددی، در محدوده و با گام تعیین‌شده
  if v_sec = 'survey' then
    for r in
      select e->>'q' as qid, btrim(coalesce(e->>'t', '')) as txt
      from jsonb_array_elements(p_texts) e
    loop
      begin
        v_qid := r.qid::uuid;
      exception when others then
        continue;
      end;
      select q.qtype,
             coalesce((q.qsettings->>'pmin')::numeric, 0),
             coalesce((q.qsettings->>'pmax')::numeric, 100),
             coalesce((q.qsettings->>'pstep')::numeric, 5)
        into v_qqtype, v_pmin, v_pmax, v_pstep
      from public.questions q
      where q.id = v_qid and q.assessment_id = v_aid;
      if not found or v_qqtype <> 'percent' then
        continue;
      end if;
      if r.txt = '' then
        continue;
      end if;
      if r.txt !~ '^[0-9]+(\.[0-9]+)?$' then
        raise exception 'bad_percent';
      end if;
      v_pct := r.txt::numeric;
      if v_pct < v_pmin or v_pct > v_pmax or mod(v_pct - v_pmin, v_pstep) <> 0 then
        raise exception 'bad_percent';
      end if;
    end loop;
  end if;

  -- حذف پاسخ‌های قبلی کاربر در همین بخش
  for x in
    select v.option_id from public.votes v join public.questions q on q.id = v.question_id
    where v.user_id = v_user.id and q.assessment_id = v_aid
  loop
    update public.options set votes = greatest(votes - 1, 0) where id = x.option_id;
  end loop;
  delete from public.votes v using public.questions q
    where v.user_id = v_user.id and v.question_id = q.id and q.assessment_id = v_aid;
  delete from public.text_answers ta using public.questions q
    where ta.user_id = v_user.id and ta.question_id = q.id and q.assessment_id = v_aid;
  delete from public.essay_grades g using public.questions q
    where g.user_id = v_user.id and g.question_id = q.id and q.assessment_id = v_aid;

  -- ثبت پاسخ‌های گزینه‌ای جدید
  for r in select distinct e->>'q' as qid, e->>'o' as oid from jsonb_array_elements(p_answers) e loop
    v_qid := r.qid::uuid;
    v_oid := r.oid::uuid;
    insert into public.votes (user_id, question_id, option_id)
    values (v_user.id, v_qid, v_oid)
    on conflict do nothing;
    update public.options o set votes = o.votes + 1
    where o.id = v_oid and o.question_id = v_qid;
  end loop;

  -- ثبت پاسخ‌های متنی (دستی نظرسنجی یا تشریحی آزمون)
  for r in select e->>'q' as qid, e->>'t' as txt from jsonb_array_elements(p_texts) e loop
    begin
      v_qid := r.qid::uuid;
    exception when others then
      continue;
    end;
    if r.txt is not null and btrim(r.txt) <> '' and exists (
      select 1 from public.questions q
      where q.id = v_qid and q.assessment_id = v_aid
        and ((v_sec = 'exam' and q.qtype = 'essay')
          or (v_sec = 'survey' and q.qtype = 'percent')
          or (v_sec = 'survey' and q.qtype = 'mcq' and coalesce((q.qsettings->>'manual')::boolean, v_manual, false)))
    ) then
      insert into public.text_answers (user_id, question_id, text)
      values (v_user.id, v_qid, btrim(r.txt))
      on conflict (user_id, question_id) do update set text = excluded.text;
    end if;
  end loop;

  -- در آزمون، هر سوال تشریحی که کاربر پاسخ نداده نمره ۰ می‌گیرد
  if v_sec = 'exam' then
    insert into public.essay_grades (user_id, question_id, score, updated_at)
    select v_user.id, q.id, 0, now()
    from public.questions q
    where q.assessment_id = v_aid and q.qtype = 'essay'
      and not exists (
        select 1 from public.text_answers ta
        where ta.user_id = v_user.id and ta.question_id = q.id and btrim(ta.text) <> ''
      )
    on conflict (user_id, question_id) do update set score = 0, updated_at = now();
  end if;

  if not v_user.voted then
    update public.stats set participants = participants + 1 where id = 1;
    update public.users set voted = true where id = v_user.id;
  end if;

  return true;
end $$;

-- ثبت یا جایگزینی پاسخ‌های کاربر (ورودی خود کاربر)
drop function if exists public.submit_votes(text, jsonb, jsonb, text);
create or replace function public.submit_votes(p_token text, p_answers jsonb, p_texts jsonb default null, p_section text default null, p_assessment_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  return public._submit_votes_for(public._require_login(p_token), p_answers, p_texts, p_section, p_assessment_id);
end $$;

-- ویرایش پاسخ‌های یک کاربر توسط مدیر
drop function if exists public.admin_submit_votes(text, text, jsonb, jsonb, text);
create or replace function public.admin_submit_votes(p_token text, p_user_id text, p_answers jsonb, p_texts jsonb default null, p_section text default null, p_assessment_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
begin
  perform public._require_admin(p_token);
  begin
    select u.* into v_user from public.users u where u.id = p_user_id::uuid and u.role <> 'admin';
  exception when others then
    raise exception 'user_not_found';
  end;
  if v_user.id is null then
    raise exception 'user_not_found';
  end if;
  return public._submit_votes_for(v_user, p_answers, p_texts, p_section, p_assessment_id);
end $$;

-- منطق مشترک حذف پاسخ‌های یک کاربر
-- p_section: 'survey' (پیش‌فرض)، 'exam' یا 'all'
drop function if exists public._delete_answers_for(public.users, text);
create or replace function public._delete_answers_for(v_user public.users, p_section text default null, p_assessment_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_sec text;
  v_aid uuid;
  x record;
begin
  v_sec := lower(btrim(coalesce(p_section, '')));
  if v_sec = '' then v_sec := 'survey'; end if;
  if v_sec not in ('survey', 'exam', 'all') then v_sec := 'survey'; end if;

  if p_assessment_id is not null and btrim(p_assessment_id) <> '' then
    begin
      v_aid := p_assessment_id::uuid;
    exception when others then
      raise exception 'bad_request';
    end;
    select case when a.kind = 'exam' then 'exam' else 'survey' end into v_sec from public.assessments a where a.id = v_aid;
    if v_sec is null then v_sec := 'survey'; end if;
    for x in
      select v.option_id
      from public.votes v
      join public.questions q on q.id = v.question_id
      where v.user_id = v_user.id and q.assessment_id = v_aid
    loop
      update public.options set votes = greatest(votes - 1, 0) where id = x.option_id;
    end loop;
    delete from public.votes v using public.questions q
      where v.user_id = v_user.id and v.question_id = q.id and q.assessment_id = v_aid;
    delete from public.text_answers ta using public.questions q
      where ta.user_id = v_user.id and ta.question_id = q.id and q.assessment_id = v_aid;
    delete from public.essay_grades g using public.questions q
      where g.user_id = v_user.id and g.question_id = q.id and q.assessment_id = v_aid;
  else
    if v_sec in ('exam', 'all') then
      for x in
        select v.option_id
        from public.votes v
        join public.questions q on q.id = v.question_id
        where v.user_id = v_user.id and q.section = 'exam'
      loop
        update public.options set votes = greatest(votes - 1, 0) where id = x.option_id;
      end loop;
      delete from public.votes v using public.questions q
        where v.user_id = v_user.id and v.question_id = q.id and q.section = 'exam';
      delete from public.text_answers ta using public.questions q
        where ta.user_id = v_user.id and ta.question_id = q.id and q.section = 'exam';
      delete from public.essay_grades g using public.questions q
        where g.user_id = v_user.id and g.question_id = q.id and q.section = 'exam';
    end if;

    if v_sec in ('survey', 'all') then
      for x in
        select v.option_id
        from public.votes v
        join public.questions q on q.id = v.question_id
        where v.user_id = v_user.id and q.section = 'survey'
      loop
        update public.options set votes = greatest(votes - 1, 0) where id = x.option_id;
      end loop;
      delete from public.votes v using public.questions q
        where v.user_id = v_user.id and v.question_id = q.id and q.section = 'survey';
      delete from public.text_answers ta using public.questions q
        where ta.user_id = v_user.id and ta.question_id = q.id and q.section = 'survey';
      delete from public.essay_grades g using public.questions q
        where g.user_id = v_user.id and g.question_id = q.id and q.section = 'survey';
    end if;
  end if;

  -- اگر هیچ پاسخ نظرسنجی باقی نماند، وضعیت شرکت را به‌روز کن
  if v_sec in ('survey', 'all') then
    if not exists (
      select 1 from public.votes v join public.questions q on q.id = v.question_id
      where v.user_id = v_user.id and q.section = 'survey'
    ) and not exists (
      select 1 from public.text_answers ta join public.questions q on q.id = ta.question_id
      where ta.user_id = v_user.id and q.section = 'survey'
    ) then
      if v_user.voted then
        update public.users set voted = false where id = v_user.id;
        update public.stats set participants = greatest(participants - 1, 0) where id = 1;
      end if;
    end if;
  end if;

  return true;
end $$;

-- حذف همه پاسخ‌های کاربر (نظرسنجی یا آزمون)
drop function if exists public.delete_my_answers(text, text);
create or replace function public.delete_my_answers(p_token text, p_section text default null, p_assessment_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  return public._delete_answers_for(public._require_login(p_token), p_section, p_assessment_id);
end $$;

-- حذف پاسخ‌های یک کاربر توسط مدیر
drop function if exists public.admin_delete_user_answers(text, text, text);
create or replace function public.admin_delete_user_answers(p_token text, p_user_id text, p_section text default null, p_assessment_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
begin
  perform public._require_admin(p_token);
  begin
    select u.* into v_user from public.users u where u.id = p_user_id::uuid and u.role <> 'admin';
  exception when others then
    raise exception 'user_not_found';
  end;
  if v_user.id is null then
    raise exception 'user_not_found';
  end if;
  return public._delete_answers_for(v_user, p_section, p_assessment_id);
end $$;

-- بازنشانی نتایج: حذف همه پاسخ‌های یک بخش توسط مدیر
drop function if exists public.clear_results(text, text);
create or replace function public.clear_results(p_token text, p_section text default null, p_assessment_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_sec text;
  v_aid uuid;
begin
  perform public._require_admin(p_token);

  if p_assessment_id is not null and btrim(p_assessment_id) <> '' then
    begin
      v_aid := p_assessment_id::uuid;
    exception when others then
      raise exception 'bad_request';
    end;
    delete from public.votes v using public.questions q
      where v.question_id = q.id and q.assessment_id = v_aid;
    delete from public.text_answers ta using public.questions q
      where ta.question_id = q.id and q.assessment_id = v_aid;
    delete from public.essay_grades g using public.questions q
      where g.question_id = q.id and q.assessment_id = v_aid;
    update public.options o set votes = 0 from public.questions q
      where o.question_id = q.id and q.assessment_id = v_aid;
  else
    v_sec := lower(btrim(coalesce(p_section, '')));
    if v_sec not in ('survey', 'exam', 'all') then
      raise exception 'bad_request';
    end if;

    if v_sec in ('survey', 'all') then
      delete from public.votes v using public.questions q
        where v.question_id = q.id and q.section = 'survey';
      delete from public.text_answers ta using public.questions q
        where ta.question_id = q.id and q.section = 'survey';
      delete from public.essay_grades g using public.questions q
        where g.question_id = q.id and q.section = 'survey';
      update public.options o set votes = 0 from public.questions q
        where o.question_id = q.id and q.section = 'survey';
    end if;

    if v_sec in ('exam', 'all') then
      delete from public.votes v using public.questions q
        where v.question_id = q.id and q.section = 'exam';
      delete from public.text_answers ta using public.questions q
        where ta.question_id = q.id and q.section = 'exam';
      delete from public.essay_grades g using public.questions q
        where g.question_id = q.id and q.section = 'exam';
      update public.options o set votes = 0 from public.questions q
        where o.question_id = q.id and q.section = 'exam';
    end if;
  end if;

  -- وضعیت شرکت در نظرسنجی را از روی پاسخ‌های باقی‌مانده دوباره حساب کن
  update public.users u set voted = (
    exists (select 1 from public.votes v join public.questions q on q.id = v.question_id where v.user_id = u.id and q.section = 'survey')
    or exists (select 1 from public.text_answers ta join public.questions q on q.id = ta.question_id where ta.user_id = u.id and q.section = 'survey')
  ) where u.role <> 'admin';
  update public.stats set participants = (select count(*) from public.users where role <> 'admin' and voted) where id = 1;

  return true;
end $$;

-- ---------- نظرسنجی‌ها و آزمون‌های جداگانه (فقط مدیر) ----------
create or replace function public.create_assessment(p_token text, p_kind text, p_title text)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_kind text;
  v_title text;
  v_id uuid;
begin
  perform public._require_admin(p_token);
  v_kind := lower(btrim(coalesce(p_kind, '')));
  if v_kind not in ('survey', 'exam') then
    raise exception 'bad_request';
  end if;
  v_title := btrim(coalesce(p_title, ''));
  if v_title = '' then
    raise exception 'empty_title';
  end if;
  if length(v_title) > 120 then v_title := left(v_title, 120); end if;
  insert into public.assessments (kind, title) values (v_kind, v_title) returning id into v_id;
  return v_id::text;
end $$;

create or replace function public.set_assessment_locked(p_token text, p_id text, p_locked boolean)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._require_admin(p_token);
  update public.assessments set locked = coalesce(p_locked, false) where id = p_id::uuid;
  if not found then raise exception 'not_found'; end if;
  return true;
end $$;

create or replace function public.delete_assessment(p_token text, p_id text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_kind text;
begin
  perform public._require_admin(p_token);
  delete from public.assessments where id = p_id::uuid returning kind into v_kind;
  if v_kind is null then raise exception 'not_found'; end if;
  -- ترتیب سوال‌های باقی‌مانده را دوباره حساب کن
  if v_kind = 'survey' then
    update public.users u set voted = (
      exists (select 1 from public.votes v join public.questions q on q.id = v.question_id where v.user_id = u.id and q.section = 'survey')
      or exists (select 1 from public.text_answers ta join public.questions q on q.id = ta.question_id where ta.user_id = u.id and q.section = 'survey')
    ) where u.role <> 'admin';
    update public.stats set participants = (select count(*) from public.users where role <> 'admin' and voted) where id = 1;
  end if;
  return true;
end $$;

-- ---------- گروه‌بندی سوال‌ها (فقط مدیر) ----------
create or replace function public.create_group(p_token text, p_assessment_id text, p_title text, p_question_ids jsonb)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_title text;
  v_aid uuid;
  v_id uuid;
begin
  perform public._require_admin(p_token);
  v_title := btrim(coalesce(p_title, ''));
  if v_title = '' then raise exception 'empty_title'; end if;
  if length(v_title) > 120 then v_title := left(v_title, 120); end if;
  begin
    v_aid := p_assessment_id::uuid;
  exception when others then
    raise exception 'bad_request';
  end;
  if not exists (select 1 from public.assessments a where a.id = v_aid) then
    raise exception 'not_found';
  end if;
  insert into public.question_groups (assessment_id, title) values (v_aid, v_title) returning id into v_id;
  if p_question_ids is not null and jsonb_typeof(p_question_ids) = 'array' then
    update public.questions q set group_id = v_id
    where q.assessment_id = v_aid
      and q.id in (select x::uuid from jsonb_array_elements_text(p_question_ids) as t(x) where x ~ '^[0-9a-fA-F-]{36}$');
  end if;
  return v_id::text;
end $$;

create or replace function public.update_group(p_token text, p_group_id text, p_visible boolean default null, p_title text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_title text;
begin
  perform public._require_admin(p_token);
  if p_title is not null then
    v_title := btrim(p_title);
    if v_title = '' then raise exception 'empty_title'; end if;
    if length(v_title) > 120 then v_title := left(v_title, 120); end if;
    update public.question_groups set title = v_title, visible = coalesce(p_visible, visible) where id = p_group_id::uuid;
  else
    update public.question_groups set visible = coalesce(p_visible, visible) where id = p_group_id::uuid;
  end if;
  if not found then raise exception 'not_found'; end if;
  return true;
end $$;

create or replace function public.delete_group(p_token text, p_group_id text, p_with_questions boolean default false)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_gid uuid;
begin
  perform public._require_admin(p_token);
  begin
    v_gid := p_group_id::uuid;
  exception when others then
    raise exception 'bad_request';
  end;
  if not exists (select 1 from public.question_groups where id = v_gid) then
    raise exception 'not_found';
  end if;
  if coalesce(p_with_questions, false) then
    delete from public.questions where group_id = v_gid;
  else
    update public.questions set group_id = null where group_id = v_gid;
  end if;
  delete from public.question_groups where id = v_gid;
  return true;
end $$;

-- جابه‌جایی سوال‌ها به داخل/خارج گروه (فقط مدیر)
create or replace function public.move_questions_to_group(p_token text, p_ids jsonb, p_group_id text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_gid uuid;
begin
  perform public._require_admin(p_token);
  if p_ids is null or jsonb_typeof(p_ids) <> 'array' then
    raise exception 'bad_request';
  end if;
  if p_group_id is null or btrim(p_group_id) = '' then
    v_gid := null;
  else
    begin
      v_gid := p_group_id::uuid;
    exception when others then
      raise exception 'bad_request';
    end;
    if not exists (select 1 from public.question_groups where id = v_gid) then
      raise exception 'not_found';
    end if;
  end if;
  update public.questions q set group_id = v_gid
  where q.id in (select x::uuid from jsonb_array_elements_text(p_ids) as t(x) where x ~ '^[0-9a-fA-F-]{36}$')
    and (v_gid is null or q.assessment_id = (select g.assessment_id from public.question_groups g where g.id = v_gid));
  return true;
end $$;

-- ذخیره تنظیمات کلی نظرسنجی (فقط مدیر)
-- p_clear: گزینه‌هایی که باید تنظیم اختصاصی آن‌ها از همه سوال‌ها پاک شود (برای اعمال روی همه)
drop function if exists public.save_survey_settings(text, boolean, boolean, boolean, jsonb, boolean, boolean, jsonb);
create or replace function public.save_survey_settings(
  p_token text,
  p_optional boolean,
  p_multi boolean,
  p_multi_all boolean,
  p_multi_ids jsonb,
  p_manual boolean default false,
  p_manual_all boolean default true,
  p_manual_ids jsonb default '[]'::jsonb,
  p_clear jsonb default '[]'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_clear jsonb;
  k text;
begin
  perform public._require_admin(p_token);

  if p_clear is null or jsonb_typeof(p_clear) <> 'array' then
    v_clear := '[]'::jsonb;
  else
    select coalesce(jsonb_agg(distinct x), '[]'::jsonb) into v_clear
    from jsonb_array_elements_text(p_clear) as t(x)
    where x in ('optional', 'multi', 'manual');
  end if;

  insert into public.survey_settings (id, optional_answers, multi_answers, multi_all, multi_ids, manual_answers, manual_all, manual_ids)
  values (1, coalesce(p_optional, false), coalesce(p_multi, false), true, '[]'::jsonb, coalesce(p_manual, false), true, '[]'::jsonb)
  on conflict (id) do update set
    optional_answers = excluded.optional_answers,
    multi_answers = excluded.multi_answers,
    multi_all = true,
    multi_ids = '[]'::jsonb,
    manual_answers = excluded.manual_answers,
    manual_all = true,
    manual_ids = '[]'::jsonb;

  -- گزینه‌هایی که برای «همه سوال‌ها» اعمال شده‌اند: تنظیم اختصاصی‌شان از سوال‌ها پاک می‌شود
  for k in select jsonb_array_elements_text(v_clear) loop
    update public.questions q
    set qsettings = coalesce(q.qsettings, '{}'::jsonb) - k
    where q.section = 'survey';
  end loop;

  -- اگر مقدار اختصاصی سوال با مقدار کلی برابر شد، دیگر لازم نیست ذخیره شود
  update public.questions q
  set qsettings = q.qsettings - t.k
  from unnest(array['optional', 'multi', 'manual']) as t(k)
  where q.section = 'survey' and (q.qsettings ? t.k)
    and (q.qsettings->>t.k)::boolean = case t.k
      when 'optional' then coalesce(p_optional, false)
      when 'multi' then coalesce(p_multi, false)
      else coalesce(p_manual, false)
    end;

  return true;
end $$;

-- ذخیره تنظیمات کلی آزمون (فقط مدیر)
drop function if exists public.save_exam_settings(text, boolean);
create or replace function public.save_exam_settings(p_token text, p_optional boolean, p_clear jsonb default '[]'::jsonb)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._require_admin(p_token);
  insert into public.exam_settings (id, optional_answers)
  values (1, coalesce(p_optional, false))
  on conflict (id) do update set optional_answers = excluded.optional_answers;

  if p_clear is not null and jsonb_typeof(p_clear) = 'array' and p_clear ? 'optional' then
    update public.questions q
    set qsettings = coalesce(q.qsettings, '{}'::jsonb) - 'optional'
    where q.section = 'exam';
  end if;

  update public.questions q
  set qsettings = q.qsettings - 'optional'
  where q.section = 'exam' and (q.qsettings ? 'optional')
    and (q.qsettings->>'optional')::boolean = coalesce(p_optional, false);

  return true;
end $$;

-- ذخیره تنظیمات اختصاصی یک سوال (فقط مدیر)
-- کلیدهای مجاز: نظرسنجی (optional, multi, manual) و آزمون (optional)
drop function if exists public.save_question_settings(text, text, jsonb);
create or replace function public.save_question_settings(p_token text, p_question_id text, p_settings jsonb)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_qid uuid;
  v_sec text;
  v_qtype text;
  v_out jsonb := '{}'::jsonb;
  k text;
begin
  perform public._require_admin(p_token);
  begin
    v_qid := p_question_id::uuid;
  exception when others then
    raise exception 'bad_request';
  end;
  select q.section, q.qtype into v_sec, v_qtype from public.questions q where q.id = v_qid;
  if v_sec is null then
    raise exception 'not_found';
  end if;

  if p_settings is not null and jsonb_typeof(p_settings) = 'object' then
    for k in select jsonb_object_keys(p_settings) loop
      if jsonb_typeof(p_settings -> k) = 'boolean' and (
        (v_sec = 'exam' and k = 'optional')
        or (v_sec = 'survey' and k in ('optional', 'multi', 'manual'))
      ) then
        v_out := v_out || jsonb_build_object(k, (p_settings ->> k)::boolean);
      end if;
    end loop;
  end if;

  if v_qtype = 'percent' then
    update public.questions set qsettings = coalesce(qsettings, '{}'::jsonb) || v_out where id = v_qid;
  else
    update public.questions set qsettings = v_out where id = v_qid;
  end if;
  return true;
end $$;

-- ثبت نمره پاسخ تشریحی (فقط مدیر، نمره ۰ تا ۱۰۰ با گام ۰.۵)
create or replace function public.grade_essay(p_token text, p_user_id text, p_question_id text, p_score numeric)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid;
  v_qid uuid;
begin
  perform public._require_admin(p_token);
  begin
    v_uid := p_user_id::uuid;
    v_qid := p_question_id::uuid;
  exception when others then
    raise exception 'bad_request';
  end;
  if not exists (select 1 from public.questions q where q.id = v_qid and q.section = 'exam' and q.qtype = 'essay') then
    raise exception 'not_essay';
  end if;
  if not exists (select 1 from public.text_answers ta where ta.user_id = v_uid and ta.question_id = v_qid and btrim(ta.text) <> '') then
    raise exception 'answer_not_found';
  end if;
  if p_score is null then
    delete from public.essay_grades where user_id = v_uid and question_id = v_qid;
    return true;
  end if;
  if p_score < 0 or p_score > 100 or (p_score * 2) <> trunc(p_score * 2) then
    raise exception 'bad_score';
  end if;
  insert into public.essay_grades (user_id, question_id, score, updated_at)
  values (v_uid, v_qid, p_score, now())
  on conflict (user_id, question_id) do update set score = excluded.score, updated_at = now();
  return true;
end $$;

-- ارسال پیام کاربر به پشتیبانی
create or replace function public.send_message(p_token text, p_text text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_user public.users;
  v_text text;
begin
  v_user := public._require_login(p_token);
  if v_user.role = 'admin' then
    raise exception 'not_allowed';
  end if;
  v_text := btrim(coalesce(p_text, ''));
  if v_text = '' then
    raise exception 'empty_text';
  end if;
  if length(v_text) > 1000 then
    raise exception 'too_long';
  end if;
  insert into public.messages (user_id, sender, text) values (v_user.id, 'user', v_text);
  return true;
end $$;

-- پاسخ مدیر در گفت‌وگو
create or replace function public.admin_reply(p_token text, p_user_id text, p_text text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_pid uuid;
  v_text text;
begin
  perform public._require_admin(p_token);
  v_text := btrim(coalesce(p_text, ''));
  if v_text = '' then
    raise exception 'empty_text';
  end if;
  if length(v_text) > 1000 then
    raise exception 'too_long';
  end if;
  begin
    v_pid := p_user_id::uuid;
  exception when others then
    raise exception 'user_not_found';
  end;
  if not exists (select 1 from public.users where id = v_pid and role <> 'admin') then
    raise exception 'user_not_found';
  end if;
  insert into public.messages (user_id, sender, text) values (v_pid, 'admin', v_text);
  return true;
end $$;

-- حذف چند پیام از گفت‌وگوی یک کاربر (فقط مدیر)
create or replace function public.admin_delete_messages(p_token text, p_user_id text, p_ids jsonb)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._require_admin(p_token);
  delete from public.messages
  where user_id = p_user_id::uuid
    and id in (select (x)::uuid from jsonb_array_elements_text(coalesce(p_ids, '[]'::jsonb)) as t(x));
  return true;
end $$;

-- حذف کامل گفت‌وگوی چند کاربر (فقط مدیر)
create or replace function public.admin_delete_conversations(p_token text, p_user_ids jsonb)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._require_admin(p_token);
  delete from public.messages
  where user_id in (select (x)::uuid from jsonb_array_elements_text(coalesce(p_user_ids, '[]'::jsonb)) as t(x));
  return true;
end $$;

-- حذف حساب یک کاربر (فقط مدیر)
create or replace function public.admin_delete_user(p_token text, p_user_id text)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  perform public._require_admin(p_token);
  delete from public.users where id = p_user_id::uuid and role <> 'admin';
  if not found then
    raise exception 'user_not_found';
  end if;
  return true;
end $$;

-- ---------- 5) دسترسی‌ها ----------
-- توابع داخلی برای همه بسته است؛ فقط توابع اصلی برنامه برای کلید anon باز است.

revoke all on function public._hash_pass(text, text) from public, anon, authenticated;
revoke all on function public._new_salt() from public, anon, authenticated;
revoke all on function public._check_pass(text, text) from public, anon, authenticated;
revoke all on function public._new_token() from public, anon, authenticated;
revoke all on function public._norm_name(text) from public, anon, authenticated;
revoke all on function public._valid_name(text) from public, anon, authenticated;
revoke all on function public._norm_phone(text) from public, anon, authenticated;
revoke all on function public._user_json(public.users) from public, anon, authenticated;
revoke all on function public._auth(text) from public, anon, authenticated;
revoke all on function public._require_login(text) from public, anon, authenticated;
revoke all on function public._require_admin(text) from public, anon, authenticated;
revoke all on function public._check_otp(text, text, text) from public, anon, authenticated;

revoke all on function public.app_state(text) from public, anon, authenticated;
revoke all on function public.otp_request(text, text) from public, anon, authenticated;
revoke all on function public.register_user_otp(text, text, text, text) from public, anon, authenticated;
revoke all on function public.reset_password_otp(text, text, text) from public, anon, authenticated;
revoke all on function public.login_user(text, text) from public, anon, authenticated;
revoke all on function public.logout_user(text) from public, anon, authenticated;
revoke all on function public.update_account(text, text, text, text) from public, anon, authenticated;
revoke all on function public.delete_account(text) from public, anon, authenticated;
revoke all on function public.add_question(text, text, jsonb, text, text, integer, text, jsonb, uuid) from public, anon, authenticated;
revoke all on function public.delete_question(text, text) from public, anon, authenticated;
revoke all on function public.set_question_correct(text, text, text) from public, anon, authenticated;
revoke all on function public.clear_all(text) from public, anon, authenticated;
revoke all on function public._submit_votes_for(public.users, jsonb, jsonb, text, text) from public, anon, authenticated;
revoke all on function public._delete_answers_for(public.users, text, text) from public, anon, authenticated;
revoke all on function public.submit_votes(text, jsonb, jsonb, text, text) from public, anon, authenticated;
revoke all on function public.admin_submit_votes(text, text, jsonb, jsonb, text, text) from public, anon, authenticated;
revoke all on function public.delete_my_answers(text, text, text) from public, anon, authenticated;
revoke all on function public.admin_delete_user_answers(text, text, text, text) from public, anon, authenticated;
revoke all on function public.clear_results(text, text, text) from public, anon, authenticated;
revoke all on function public.create_assessment(text, text, text) from public, anon, authenticated;
revoke all on function public.set_assessment_locked(text, text, boolean) from public, anon, authenticated;
revoke all on function public.delete_assessment(text, text) from public, anon, authenticated;
revoke all on function public.create_group(text, text, text, jsonb) from public, anon, authenticated;
revoke all on function public.update_group(text, text, boolean, text) from public, anon, authenticated;
revoke all on function public.delete_group(text, text, boolean) from public, anon, authenticated;
revoke all on function public.move_questions_to_group(text, jsonb, text) from public, anon, authenticated;
revoke all on function public.save_survey_settings(text, boolean, boolean, boolean, jsonb, boolean, boolean, jsonb, jsonb) from public, anon, authenticated;
revoke all on function public.save_exam_settings(text, boolean, jsonb) from public, anon, authenticated;
revoke all on function public.save_question_settings(text, text, jsonb) from public, anon, authenticated;
revoke all on function public.grade_essay(text, text, text, numeric) from public, anon, authenticated;
revoke all on function public.send_message(text, text) from public, anon, authenticated;
revoke all on function public.admin_reply(text, text, text) from public, anon, authenticated;
revoke all on function public.admin_delete_messages(text, text, jsonb) from public, anon, authenticated;
revoke all on function public.admin_delete_conversations(text, jsonb) from public, anon, authenticated;
revoke all on function public.admin_delete_user(text, text) from public, anon, authenticated;

grant execute on function public.app_state(text) to anon, authenticated;
grant execute on function public.otp_request(text, text) to service_role;
grant execute on function public.register_user_otp(text, text, text, text) to anon, authenticated;
grant execute on function public.reset_password_otp(text, text, text) to anon, authenticated;
grant execute on function public.login_user(text, text) to anon, authenticated;
grant execute on function public.logout_user(text) to anon, authenticated;
grant execute on function public.update_account(text, text, text, text) to anon, authenticated;
grant execute on function public.delete_account(text) to anon, authenticated;
grant execute on function public.add_question(text, text, jsonb, text, text, integer, text, jsonb, uuid) to anon, authenticated;
grant execute on function public.delete_question(text, text) to anon, authenticated;
grant execute on function public.set_question_correct(text, text, text) to anon, authenticated;
grant execute on function public.reorder_questions(text, jsonb) to anon, authenticated;
grant execute on function public.clear_all(text) to anon, authenticated;
grant execute on function public.submit_votes(text, jsonb, jsonb, text, text) to anon, authenticated;
grant execute on function public.admin_submit_votes(text, text, jsonb, jsonb, text, text) to anon, authenticated;
grant execute on function public.delete_my_answers(text, text, text) to anon, authenticated;
grant execute on function public.admin_delete_user_answers(text, text, text, text) to anon, authenticated;
grant execute on function public.clear_results(text, text, text) to anon, authenticated;
grant execute on function public.create_assessment(text, text, text) to anon, authenticated;
grant execute on function public.set_assessment_locked(text, text, boolean) to anon, authenticated;
grant execute on function public.delete_assessment(text, text) to anon, authenticated;
grant execute on function public.create_group(text, text, text, jsonb) to anon, authenticated;
grant execute on function public.update_group(text, text, boolean, text) to anon, authenticated;
grant execute on function public.delete_group(text, text, boolean) to anon, authenticated;
grant execute on function public.move_questions_to_group(text, jsonb, text) to anon, authenticated;
grant execute on function public.save_survey_settings(text, boolean, boolean, boolean, jsonb, boolean, boolean, jsonb, jsonb) to anon, authenticated;
grant execute on function public.save_exam_settings(text, boolean, jsonb) to anon, authenticated;
grant execute on function public.save_question_settings(text, text, jsonb) to anon, authenticated;
grant execute on function public.grade_essay(text, text, text, numeric) to anon, authenticated;
grant execute on function public.send_message(text, text) to anon, authenticated;
grant execute on function public.admin_reply(text, text, text) to anon, authenticated;
grant execute on function public.admin_delete_messages(text, text, jsonb) to anon, authenticated;
grant execute on function public.admin_delete_conversations(text, jsonb) to anon, authenticated;
grant execute on function public.admin_delete_user(text, text) to anon, authenticated;

-- ---------- 6) حساب مدیر ----------
-- ورود مدیر: شماره 09120000000 و رمز admin1234
-- اگر این حساب از قبل باشد، تغییر نمی‌کند (رمز جدید جایگزین نمی‌شود).

insert into public.users (id, name, phone, pass_hash, role)
values (
  '00000000-0000-4000-8000-000000000001',
  'مدیر سایت',
  '09120000000',
  public._hash_pass('admin1234', public._new_salt()),
  'admin'
)
on conflict (phone) do nothing;
