-- =========================================================
-- HEALTHSTAT INDONESIA - DATABASE SUPABASE
-- Jalankan seluruh script ini di Supabase > SQL Editor > New query
-- =========================================================

create extension if not exists pgcrypto;

-- 1. Wilayah
create table if not exists public.provinces (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  created_at timestamptz not null default now()
);

create table if not exists public.regencies (
  id uuid primary key default gen_random_uuid(),
  province_id uuid not null references public.provinces(id) on delete cascade,
  name text not null,
  created_at timestamptz not null default now(),
  unique (province_id, name)
);

-- 2. Sumber dan indikator
create table if not exists public.data_sources (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  url text,
  publication_year integer,
  notes text,
  created_at timestamptz not null default now()
);

create table if not exists public.health_indicators (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  category text not null check (category in ('penyakit','fasilitas','gizi','imunisasi')),
  unit text not null,
  definition text,
  created_at timestamptz not null default now(),
  unique (name, category, unit)
);

-- 3. Profil pengguna. Role default selalu user; admin harus ditetapkan manual.
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  role text not null default 'user' check (role in ('user','admin')),
  created_at timestamptz not null default now()
);

-- 4. Catatan statistik.
-- Kolom dibuat kompatibel dengan formulir HTML HEALTHSTAT saat ini.
create table if not exists public.health_statistics (
  id uuid primary key default gen_random_uuid(),
  province_name text not null,
  category text not null check (category in ('penyakit','fasilitas','gizi','imunisasi')),
  indicator_name text not null,
  value numeric not null,
  unit text not null,
  year integer not null check (year between 1900 and 2100),
  source_name text not null,
  source_url text,
  province_id uuid references public.provinces(id) on delete set null,
  regency_id uuid references public.regencies(id) on delete set null,
  indicator_id uuid references public.health_indicators(id) on delete set null,
  source_id uuid references public.data_sources(id) on delete set null,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (source_url is null or source_url ~* '^https?://')
);

create index if not exists idx_health_statistics_year on public.health_statistics(year);
create index if not exists idx_health_statistics_province on public.health_statistics(province_name);
create index if not exists idx_health_statistics_category on public.health_statistics(category);
create index if not exists idx_health_statistics_indicator on public.health_statistics(indicator_name);

-- 5. Riwayat pembaruan data
create table if not exists public.data_updates (
  id uuid primary key default gen_random_uuid(),
  statistics_id uuid references public.health_statistics(id) on delete set null,
  action text not null,
  description text,
  changed_by uuid references auth.users(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);

-- 6. View yang dipakai oleh website HEALTHSTAT
create or replace view public.health_statistics_view
with (security_invoker = true) as
select
  id, province_name, category, indicator_name, value, unit, year,
  source_name, source_url, created_at
from public.health_statistics;

-- 7. Fungsi updated_at
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists trg_health_statistics_updated_at on public.health_statistics;
create trigger trg_health_statistics_updated_at
before update on public.health_statistics
for each row execute function public.set_updated_at();

-- 8. Aktifkan Row Level Security
alter table public.profiles enable row level security;
alter table public.provinces enable row level security;
alter table public.regencies enable row level security;
alter table public.data_sources enable row level security;
alter table public.health_indicators enable row level security;
alter table public.health_statistics enable row level security;
alter table public.data_updates enable row level security;

-- 9. Kebijakan baca publik (data statistik dapat dilihat pengunjung)
drop policy if exists "public read provinces" on public.provinces;
create policy "public read provinces" on public.provinces
for select to anon, authenticated using (true);

drop policy if exists "public read regencies" on public.regencies;
create policy "public read regencies" on public.regencies
for select to anon, authenticated using (true);

drop policy if exists "public read sources" on public.data_sources;
create policy "public read sources" on public.data_sources
for select to anon, authenticated using (true);

drop policy if exists "public read indicators" on public.health_indicators;
create policy "public read indicators" on public.health_indicators
for select to anon, authenticated using (true);

drop policy if exists "public read statistics" on public.health_statistics;
create policy "public read statistics" on public.health_statistics
for select to anon, authenticated using (true);

-- 10. Profil hanya dapat dibaca pemilik profil; admin dapat membaca profil untuk pemeriksaan role
drop policy if exists "read own profile or admin" on public.profiles;
create policy "read own profile or admin" on public.profiles
for select to authenticated
using (
  id = auth.uid()
  or exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin')
);

-- User tidak boleh menaikkan role sendiri. Insert profil hanya dengan role user.
drop policy if exists "insert own user profile" on public.profiles;
create policy "insert own user profile" on public.profiles
for insert to authenticated
with check (id = auth.uid() and role = 'user');

drop policy if exists "admin update profiles" on public.profiles;
create policy "admin update profiles" on public.profiles
for update to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

-- 11. Hanya admin yang boleh menambah, mengubah, dan menghapus statistik
drop policy if exists "admin insert statistics" on public.health_statistics;
create policy "admin insert statistics" on public.health_statistics
for insert to authenticated
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

drop policy if exists "admin update statistics" on public.health_statistics;
create policy "admin update statistics" on public.health_statistics
for update to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

drop policy if exists "admin delete statistics" on public.health_statistics;
create policy "admin delete statistics" on public.health_statistics
for delete to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

-- Admin boleh menambah/mengelola metadata sumber, indikator, wilayah dan riwayat.
drop policy if exists "admin manage provinces" on public.provinces;
create policy "admin manage provinces" on public.provinces
for all to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

drop policy if exists "admin manage regencies" on public.regencies;
create policy "admin manage regencies" on public.regencies
for all to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

drop policy if exists "admin manage sources" on public.data_sources;
create policy "admin manage sources" on public.data_sources
for all to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

drop policy if exists "admin manage indicators" on public.health_indicators;
create policy "admin manage indicators" on public.health_indicators
for all to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

drop policy if exists "admin manage updates" on public.data_updates;
create policy "admin manage updates" on public.data_updates
for all to authenticated
using (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'))
with check (exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin'));

-- 12. Hak akses view untuk browser
grant select on public.health_statistics_view to anon, authenticated;
grant select on public.provinces, public.regencies, public.data_sources, public.health_indicators to anon, authenticated;
grant select, insert, update, delete on public.health_statistics to authenticated;

-- =========================================================
-- SETELAH SCRIPT BERHASIL:
-- 1) Buat akun admin di Authentication > Users > Add user.
-- 2) Salin UUID user tersebut.
-- 3) Jalankan SQL berikut dengan mengganti UUID:
-- insert into public.profiles (id, full_name, role)
-- values ('UUID-AKUN-ADMIN', 'Admin HEALTHSTAT', 'admin')
-- on conflict (id) do update set role = 'admin';
--
-- Jangan memberi role admin kepada pengunjung umum.
-- Isi data hanya dari sumber resmi yang sudah diperiksa.
-- =========================================================
