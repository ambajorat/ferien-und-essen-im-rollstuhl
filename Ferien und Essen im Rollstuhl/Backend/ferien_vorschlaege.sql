-- Unterkunfts-Vorschläge aus der App freischalten.
-- Ausführen im FERIEN-Supabase-Projekt (SQL-Editor).
--
-- Die Tabelle public.vorschlaege existiert bereits und wird vom Wochen-Agenten
-- verarbeitet (status='neu' → URL scrapen, mit Claude bewerten, importieren,
-- im Digest melden). Es fehlt nur die Erlaubnis, dass die App (anon) einreichen
-- darf – bisher konnte anon nur lesen, nicht schreiben (RLS-Fehler 42501).

drop policy if exists "vorschlaege_insert_anon" on public.vorschlaege;

create policy "vorschlaege_insert_anon" on public.vorschlaege
  for insert to anon
  with check (status = 'neu');    -- nur als neuer, unbearbeiteter Vorschlag

-- Danach: „Unterkunft vorschlagen“ in der App schreibt {url, kommentar, name,
-- status:'neu'} in diese Tabelle; der Sonntagslauf erledigt den Rest automatisch.
