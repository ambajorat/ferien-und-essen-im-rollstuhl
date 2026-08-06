-- Moderations-Views fürs Supabase-Dashboard.
-- Zum Prüfen einfach im SQL-Editor:  select * from <view>;
-- (Die Views sind nur fürs Dashboard gedacht – kein anon-Zugriff nötig,
--  im SQL-Editor läufst du als Superuser und siehst alles.)

-- ===========================================================================
-- RESTAURANTS-PROJEKT   (Tabellen: belege, vorschlaege, bewertungen, meldungen)
-- Voraussetzung: belege.sql wurde vorher ausgeführt.
-- ===========================================================================

-- Offene Foto-/Detail-Belege (noch nicht freigegeben), mit Foto-Anzahl + Links.
create or replace view public.offene_belege as
select id, created_at, restaurant_key, kategorie,
       "text" as beschreibung, einreicher,
       coalesce(array_length(foto_urls, 1), 0) as anzahl_fotos,
       foto_urls
from public.belege
where freigegeben = false
order by created_at desc;

-- Neue Restaurant-Vorschläge (neueste zuerst).
create or replace view public.offene_vorschlaege as
select id, created_at, name, stadt, adresse, wc, zugang,
       notiz, einreicher, lat, lon
from public.vorschlaege
order by created_at desc;

-- Gemeldete Restaurant-Bewertungen (Meldung + zugehörige Bewertung).
-- Restaurant-Bewertungen haben keine freigegeben-Spalte (sofort sichtbar).
create or replace view public.gemeldete_bewertungen as
select m.id           as meldung_id,
       m.created_at   as gemeldet_am,
       m.grund,
       b.id           as bewertung_id,
       b.restaurant_key,
       b.name,
       b.sterne,
       b.kommentar
from public.meldungen m
join public.bewertungen b on b.id = m.bewertung_id
order by m.created_at desc;


-- ===========================================================================
-- FERIEN-PROJEKT   (Tabellen: bewertungen, meldungen)
-- Nur den folgenden Block im FERIEN-Projekt ausführen.
-- ===========================================================================

-- Offene (noch nicht freigegebene) Unterkunfts-Bewertungen.
create or replace view public.offene_bewertungen as
select id, created_at, unterkunft_key, stadt, name, sterne, kommentar
from public.bewertungen
where freigegeben = false
order by created_at desc;

-- Gemeldete Unterkunfts-Bewertungen.
create or replace view public.gemeldete_bewertungen as
select m.id           as meldung_id,
       m.created_at   as gemeldet_am,
       m.grund,
       b.id           as bewertung_id,
       b.unterkunft_key,
       b.name,
       b.sterne,
       b.kommentar,
       b.freigegeben
from public.meldungen m
join public.bewertungen b on b.id = m.bewertung_id
order by m.created_at desc;


-- ===========================================================================
-- Moderations-Aktionen (Beispiele – ID aus der jeweiligen View einsetzen)
-- ===========================================================================
-- Beleg freigeben:            update public.belege       set freigegeben = true where id = 42;
-- Beleg ablehnen/löschen:     delete from public.belege        where id = 42;
-- Bewertung freigeben:        update public.bewertungen  set freigegeben = true where id = 42;
-- Bewertung entfernen:        delete from public.bewertungen   where id = 42;
-- Vorschlag erledigt/löschen: delete from public.vorschlaege   where id = 42;
-- Meldung abhaken/löschen:    delete from public.meldungen     where id = 42;
