-- ============================================================
-- ExamPortal — Supabase Schema
-- Run this entire file in Supabase SQL Editor
-- ============================================================

create extension if not exists "uuid-ossp";

-- ────────────────────────────────────────────────────────────
-- PROFILES
-- ────────────────────────────────────────────────────────────
create table profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  role        text not null default 'student' check (role in ('admin','student')),
  full_name   text,
  email       text,
  created_at  timestamptz default now()
);

create or replace function handle_new_user()
returns trigger language plpgsql security definer as $$
begin
  insert into profiles (id, email, full_name, role)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'full_name', ''),
    coalesce(new.raw_user_meta_data->>'role', 'student')
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure handle_new_user();

-- ────────────────────────────────────────────────────────────
-- SUBJECTS
-- ────────────────────────────────────────────────────────────
create table subjects (
  id          uuid primary key default uuid_generate_v4(),
  name        text not null,
  description text,
  icon        text default '📚',
  color       text default '#3b6fd4',
  created_at  timestamptz default now()
);

-- ────────────────────────────────────────────────────────────
-- QUIZZES
-- ────────────────────────────────────────────────────────────
create table quizzes (
  id              uuid primary key default uuid_generate_v4(),
  subject_id      uuid references subjects(id) on delete cascade,
  title           text not null,
  subtitle        text,
  icon            text default '📝',
  difficulty      text default 'medium' check (difficulty in ('easy','medium','hard')),
  timer_minutes   int default 30,
  pass_mark       int default 60,
  created_at      timestamptz default now()
);

-- ────────────────────────────────────────────────────────────
-- QUESTIONS
-- ────────────────────────────────────────────────────────────
create table questions (
  id          uuid primary key default uuid_generate_v4(),
  quiz_id     uuid references quizzes(id) on delete cascade,
  sort_order  int default 0,
  type        text not null default 'single' check (type in ('single','multiple')),
  text        text not null,
  options     jsonb not null default '[]',
  answer      jsonb not null,
  explanation text,
  hint        text,
  created_at  timestamptz default now()
);

-- ────────────────────────────────────────────────────────────
-- EXAM ASSIGNMENTS
-- ────────────────────────────────────────────────────────────
create table exam_assignments (
  id          uuid primary key default uuid_generate_v4(),
  quiz_id     uuid references quizzes(id) on delete cascade,
  student_id  uuid references profiles(id) on delete cascade,
  assigned_by uuid references profiles(id),
  assigned_at timestamptz default now(),
  unique (quiz_id, student_id)
);

-- ────────────────────────────────────────────────────────────
-- EXAM ATTEMPTS
-- ────────────────────────────────────────────────────────────
create table exam_attempts (
  id            uuid primary key default uuid_generate_v4(),
  quiz_id       uuid references quizzes(id) on delete cascade,
  student_id    uuid references profiles(id) on delete cascade,
  status        text default 'in_progress' check (status in ('in_progress','submitted','timed_out')),
  score         numeric(5,2),
  total_q       int,
  correct_q     int,
  started_at    timestamptz default now(),
  submitted_at  timestamptz
);

-- ────────────────────────────────────────────────────────────
-- ATTEMPT ANSWERS
-- ────────────────────────────────────────────────────────────
create table attempt_answers (
  id            uuid primary key default uuid_generate_v4(),
  attempt_id    uuid references exam_attempts(id) on delete cascade,
  question_id   uuid references questions(id) on delete cascade,
  selected      jsonb,
  is_correct    boolean,
  answered_at   timestamptz default now()
);

-- ────────────────────────────────────────────────────────────
-- ROW LEVEL SECURITY
-- ────────────────────────────────────────────────────────────
alter table profiles          enable row level security;
alter table subjects          enable row level security;
alter table quizzes           enable row level security;
alter table questions         enable row level security;
alter table exam_assignments  enable row level security;
alter table exam_attempts     enable row level security;
alter table attempt_answers   enable row level security;

create or replace function is_admin()
returns boolean language sql security definer as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin');
$$;

-- Profiles
create policy "Own profile read"        on profiles for select using (id = auth.uid() or is_admin());
create policy "Own profile update"      on profiles for update using (id = auth.uid());

-- Subjects
create policy "Auth read subjects"      on subjects for select using (auth.role() = 'authenticated');
create policy "Admin write subjects"    on subjects for all    using (is_admin());

-- Quizzes
create policy "Auth read quizzes"       on quizzes  for select using (auth.role() = 'authenticated');
create policy "Admin write quizzes"     on quizzes  for all    using (is_admin());

-- Questions: students can only read questions from quizzes assigned to them
create policy "Student read questions"  on questions for select using (
  is_admin() or exists (
    select 1 from exam_assignments ea where ea.student_id = auth.uid() and ea.quiz_id = questions.quiz_id
  )
);
create policy "Admin write questions"   on questions for all using (is_admin());

-- Assignments
create policy "Student own assignments" on exam_assignments for select using (student_id = auth.uid());
create policy "Admin manage assigns"    on exam_assignments for all    using (is_admin());

-- Attempts
create policy "Student own attempts"    on exam_attempts for all    using (student_id = auth.uid());
create policy "Admin read attempts"     on exam_attempts for select using (is_admin());

-- Answers
create policy "Student own answers"     on attempt_answers for all using (
  exists (select 1 from exam_attempts where id = attempt_answers.attempt_id and student_id = auth.uid())
);
create policy "Admin read answers"      on attempt_answers for select using (is_admin());

-- ────────────────────────────────────────────────────────────
-- ADMIN RESULTS VIEW
-- ────────────────────────────────────────────────────────────
create view admin_results_view as
select
  ea.id            as attempt_id,
  p.full_name      as student_name,
  p.email          as student_email,
  q.title          as quiz_title,
  s.name           as subject_name,
  ea.score,
  ea.correct_q,
  ea.total_q,
  ea.status,
  ea.started_at,
  ea.submitted_at
from exam_attempts ea
join profiles p on p.id = ea.student_id
join quizzes  q on q.id = ea.quiz_id
join subjects s on s.id = q.subject_id;
