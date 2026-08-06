-- Restaurant-Bewertungen moderieren: erst nach Freigabe öffentlich sichtbar.
-- Im RESTAURANTS-Supabase-Projekt ausführen (SQL-Editor).
-- Muss laufen, BEVOR die neue App-Version live geht (sonst zeigt die App keine
-- Bewertungen mehr, weil sie auf freigegeben=true filtert).

-- 1) Spalte ergänzen (Standard: nicht freigegeben).
alter table public.bewertungen
  add column if not exists freigegeben boolean not null default false;

-- 2) Bestehende Bewertungen NICHT rückwirkend verstecken (grandfathering).
--    Zeile weglassen, wenn du auch Altbestände erneut prüfen willst.
update public.bewertungen set freigegeben = true where freigegeben = false;

-- 3) RLS: anon darf nur freigegebene lesen, aber weiterhin (unfreigegeben) einreichen.
alter table public.bewertungen enable row level security;

-- WICHTIG: Falls eine ältere, zu offene Select-Policy existiert (die ALLE Zeilen
-- lesbar macht), einmalig im Dashboard nachsehen und hier eintragen:
--   drop policy if exists "<name_der_alten_select_policy>" on public.bewertungen;

drop policy if exists "bewertungen_select_freigegeben" on public.bewertungen;
create policy "bewertungen_select_freigegeben" on public.bewertungen
  for select to anon using (freigegeben = true);

drop policy if exists "bewertungen_insert_anon" on public.bewertungen;
create policy "bewertungen_insert_anon" on public.bewertungen
  for insert to anon with check (freigegeben = false);

-- 4) Moderations-View: offene Restaurant-Bewertungen.
create or replace view public.offene_restaurant_bewertungen as
select id, created_at, restaurant_key, stadt, name, sterne, kommentar
from public.bewertungen
where freigegeben = false
order by created_at desc;

-- Freigeben:  update public.bewertungen set freigegeben = true where id = 42;
-- Löschen:    delete from public.bewertungen where id = 42;
