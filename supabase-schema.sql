-- CHECK · 친구 그룹 동기화 스키마
-- Supabase 프로젝트 → SQL Editor 에 이 파일 전체를 붙여넣고 한 번 실행하세요.
-- 앱은 supabase-js 없이 REST(/rest/v1) + anon key 로만 접근합니다.

create extension if not exists pgcrypto;

-- 1) 그룹: 6자리 초대 코드
create table if not exists public.groups (
  id         uuid primary key default gen_random_uuid(),
  code       text not null unique check (code ~ '^[A-Z0-9]{6}$'),
  name       text not null default '',
  created_at timestamptz not null default now()
);

-- 2) 그룹 멤버: 기기에서 만든 member_key 로 식별 (로그인 없음)
create table if not exists public.group_members (
  id         uuid primary key default gen_random_uuid(),
  group_id   uuid not null references public.groups(id) on delete cascade,
  member_key text not null,
  nickname   text not null default '멤버',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (group_id, member_key)
);

-- 3) 일별 진행 기록: 멤버 × 날짜 1행
create table if not exists public.daily_progress (
  id         bigserial primary key,
  group_id   uuid not null references public.groups(id) on delete cascade,
  member_key text not null,
  day        date not null,
  pct        int  not null default 0 check (pct between 0 and 100),
  done       int  not null default 0,
  total      int  not null default 0,
  rest       boolean not null default false,
  items      jsonb not null default '[]'::jsonb,  -- [{ "n": "5km 러닝", "d": 1 }, ...]
  updated_at timestamptz not null default now(),
  unique (group_id, member_key, day)
);

create index if not exists idx_daily_progress_group_day on public.daily_progress (group_id, day);
create index if not exists idx_group_members_group on public.group_members (group_id);

-- updated_at 자동 갱신
create or replace function public.touch_updated_at() returns trigger as $$
begin
  new.updated_at = now();
  return new;
end;
$$ language plpgsql;

drop trigger if exists trg_group_members_touch on public.group_members;
create trigger trg_group_members_touch before update on public.group_members
  for each row execute function public.touch_updated_at();

drop trigger if exists trg_daily_progress_touch on public.daily_progress;
create trigger trg_daily_progress_touch before update on public.daily_progress
  for each row execute function public.touch_updated_at();

-- RLS: 로그인 없는 익명(anon) 공유 코드 모델
-- 앱은 anon key 하나로 접근하므로, 테이블별로 anon 의 select/insert/update 를 허용합니다.
-- 초대 코드(6자리)를 아는 사람만 앱 UI에서 참여할 흐름을 전제로 한 개인용 설정입니다.
-- 더 잠그고 싶다면 Supabase Auth + Auth 정책으로 바꾸면 됩니다.
alter table public.groups         enable row level security;
alter table public.group_members  enable row level security;
alter table public.daily_progress enable row level security;

drop policy if exists "groups_anon_select" on public.groups;
drop policy if exists "groups_anon_insert" on public.groups;
drop policy if exists "group_members_anon_select" on public.group_members;
drop policy if exists "group_members_anon_insert" on public.group_members;
drop policy if exists "group_members_anon_update" on public.group_members;
drop policy if exists "daily_progress_anon_select" on public.daily_progress;
drop policy if exists "daily_progress_anon_insert" on public.daily_progress;
drop policy if exists "daily_progress_anon_update" on public.daily_progress;

create policy "groups_anon_select" on public.groups
  for select to anon using (true);
create policy "groups_anon_insert" on public.groups
  for insert to anon with check (true);

create policy "group_members_anon_select" on public.group_members
  for select to anon using (true);
create policy "group_members_anon_insert" on public.group_members
  for insert to anon with check (true);
create policy "group_members_anon_update" on public.group_members
  for update to anon using (true) with check (true);

create policy "daily_progress_anon_select" on public.daily_progress
  for select to anon using (true);
create policy "daily_progress_anon_insert" on public.daily_progress
  for insert to anon with check (true);
create policy "daily_progress_anon_update" on public.daily_progress
  for update to anon using (true) with check (true);

-- 앱의 upsert(POST + Prefer: resolution=merge-duplicates)는 insert + on conflict update 이므로
-- insert/update 정책 + unique 제약으로 동작합니다.

-- 테이블 권한(GRANT): RLS 정책만으로는 부족하고 anon 롤에 테이블·시퀀스 권한을 직접 부여해야 합니다.
grant usage on schema public to anon;
grant select, insert, update on public.groups to anon;
grant select, insert, update on public.group_members to anon;
grant select, insert, update on public.daily_progress to anon;
grant usage, select on sequence public.daily_progress_id_seq to anon;

notify pgrst, 'reload schema';
