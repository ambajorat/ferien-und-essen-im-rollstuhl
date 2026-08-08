-- Stufe 0 der OSM-Rückspielung: Einwilligung erfassen + Push-Status vorbereiten.
-- Im RESTAURANTS-Projekt ausführen (Tabellen belege und vorschlaege).

-- Einwilligung des Nutzers (ODbL-Weitergabe an OpenStreetMap).
alter table public.belege      add column if not exists osm_freigabe boolean not null default false;
alter table public.vorschlaege add column if not exists osm_freigabe boolean not null default false;

-- Push-Status (wird vom späteren Moderations-/Web-Tool gefüllt).
-- osm_status: 'offen' | 'gepusht' | 'fehler' | 'uebersprungen'
alter table public.belege      add column if not exists osm_push boolean not null default false;
alter table public.belege      add column if not exists osm_status text;
alter table public.belege      add column if not exists osm_changeset bigint;
alter table public.belege      add column if not exists osm_version int;
alter table public.belege      add column if not exists osm_zeit timestamptz;

alter table public.vorschlaege add column if not exists osm_push boolean not null default false;
alter table public.vorschlaege add column if not exists osm_status text;
alter table public.vorschlaege add column if not exists osm_changeset bigint;
alter table public.vorschlaege add column if not exists osm_version int;
alter table public.vorschlaege add column if not exists osm_zeit timestamptz;

-- Moderations-View: freigegebene Einträge mit OSM-Einwilligung, noch nicht gepusht.
create or replace view public.osm_kandidaten_belege as
select id, created_at, restaurant_key, kategorie, text, osm_freigabe, osm_status
from public.belege
where osm_freigabe = true and freigegeben = true and osm_push = false
order by created_at desc;
