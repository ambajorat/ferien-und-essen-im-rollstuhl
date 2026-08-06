-- Meldungen auch für Foto-Belege ermöglichen (App-Store-UGC-Pflicht).
-- Im RESTAURANTS-Projekt ausführen (dort gibt es die belege-Tabelle).

-- bewertung_id darf jetzt leer sein (Meldung kann sich auf einen Beleg beziehen).
alter table public.meldungen alter column bewertung_id drop not null;

-- Neue optionale Referenz auf einen Beleg.
alter table public.meldungen add column if not exists beleg_id bigint;

-- Sicherstellen, dass genau eine Referenz gesetzt ist.
alter table public.meldungen drop constraint if exists meldung_genau_eine_referenz;
alter table public.meldungen add constraint meldung_genau_eine_referenz
  check ((bewertung_id is not null) <> (beleg_id is not null));

-- Moderations-View: offene Meldungen mit Bezug (Bewertung ODER Beleg).
create or replace view public.offene_meldungen as
select m.id as meldung_id, m.created_at as gemeldet_am, m.grund,
       m.bewertung_id, m.beleg_id
from public.meldungen m
order by m.created_at desc;
