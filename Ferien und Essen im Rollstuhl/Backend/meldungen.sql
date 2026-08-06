-- In BEIDEN Supabase-Projekten ausführen (SQL Editor).
-- App-Store-Guideline 1.2: Nutzer müssen Inhalte melden können.
create table if not exists meldungen (
  id bigint generated always as identity primary key,
  bewertung_id bigint not null,
  grund text,
  created_at timestamptz default now()
);
alter table meldungen enable row level security;
create policy "anon darf melden" on meldungen
  for insert to anon with check (true);
-- Lesen nur für dich im Dashboard (kein select-Policy für anon).
