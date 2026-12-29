-- Mes voyages : communauté. À coller une fois dans l'éditeur SQL de Supabase. Peut être relancé sans rien perdre.
-- Principe : personne n'accède aux tables. Tout passe par les fonctions ci-dessous, qui vérifient qui demande quoi.

create table if not exists public.profils(
  id uuid primary key references auth.users(id) on delete cascade,
  pseudo text not null check (pseudo ~ '^[A-Za-z0-9_.]{3,20}$'),
  bio text not null default '' check (char_length(bio) <= 200),
  cree timestamptz not null default now());
alter table public.profils add column if not exists avatar text check (avatar is null or (char_length(avatar) <= 20000 and avatar ~ '^data:image/jpeg;base64,[A-Za-z0-9+/]+=*$'));
create unique index if not exists profils_pseudo on public.profils (lower(pseudo) text_pattern_ops);
create table if not exists public.suivis(
  suiveur uuid not null references public.profils(id) on delete cascade,
  suivi uuid not null references public.profils(id) on delete cascade,
  accepte boolean not null default false, cree timestamptz not null default now(),
  primary key (suiveur, suivi), check (suiveur <> suivi));
create index if not exists suivis_suivi on public.suivis(suivi);
create table if not exists public.blocages(
  bloqueur uuid not null references public.profils(id) on delete cascade,
  bloque uuid not null references public.profils(id) on delete cascade, primary key (bloqueur, bloque));
create table if not exists public.voyages(
  id uuid primary key default gen_random_uuid(), auteur uuid not null references public.profils(id) on delete cascade,
  cle text not null check (char_length(cle) <= 60), dest text not null check (char_length(dest) between 1 and 80), pays text not null default '' check (char_length(pays) <= 60),
  lat double precision, lon double precision, dep date, ret date, cree timestamptz not null default now(), unique (auteur, cle));
create table if not exists public.photos(
  id uuid primary key default gen_random_uuid(), auteur uuid not null references public.profils(id) on delete cascade,
  voyage uuid not null references public.voyages(id) on delete cascade, chemin text not null unique,
  lieu text not null default '' check (char_length(lieu) <= 100), pris timestamptz not null, cree timestamptz not null default now());
-- Une publication est une ligne sans voyage : un texte, une photo, ou les deux
alter table public.photos alter column voyage drop not null;
alter table public.photos alter column chemin drop not null;
alter table public.photos add column if not exists texte text not null default '' check (char_length(texte) <= 1000);
-- second fichier : la vidéo dont chemin est l'image, ou l'instant inversé
alter table public.photos add column if not exists second text check (char_length(second) <= 200);
create table if not exists public.mentions(
  photo uuid not null references public.photos(id) on delete cascade, profil uuid not null references public.profils(id) on delete cascade, cree timestamptz not null default now(), primary key (photo, profil));
create index if not exists mentions_profil on public.mentions(profil);
create index if not exists photos_auteur on public.photos(auteur, cree desc);
create index if not exists photos_voyage on public.photos(voyage);
create table if not exists public.jaime(
  photo uuid not null references public.photos(id) on delete cascade, auteur uuid not null references public.profils(id) on delete cascade,
  cree timestamptz not null default now(), primary key (photo, auteur));
alter table public.jaime add column if not exists val smallint not null default 1 check (val in (1, -1));
create table if not exists public.commentaires(
  id uuid primary key default gen_random_uuid(), photo uuid not null references public.photos(id) on delete cascade,
  auteur uuid not null references public.profils(id) on delete cascade, texte text not null check (char_length(texte) between 1 and 500), cree timestamptz not null default now());
create index if not exists commentaires_photo on public.commentaires(photo, cree);
create table if not exists public.vues(
  voyage uuid not null references public.voyages(id) on delete cascade, lecteur uuid not null references public.profils(id) on delete cascade,
  cree timestamptz not null default now(), primary key (voyage, lecteur));
create table if not exists public.signalements(
  id bigint generated always as identity primary key, auteur uuid references public.profils(id) on delete set null,
  genre text not null check (genre in ('photo','commentaire','profil')), cible uuid not null, motif text not null default '' check (char_length(motif) <= 300), cree timestamptz not null default now());

-- Rappels de l'instant du jour : le téléphone fournit des autorisations signées à l'avance, une par jour
create table if not exists public.rappels(
  endpoint text primary key check (char_length(endpoint) <= 1000 and endpoint ~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9-]+\.notify\.windows\.com)/[A-Za-z0-9_/.:?=&%~+-]+$'),
  profil uuid not null references public.profils(id) on delete cascade, cle text not null check (cle ~ '^[A-Za-z0-9_-]{80,100}$'),
  envois jsonb not null default '[]', prochain timestamptz, teste timestamptz, statut int, cree timestamptz not null default now());
alter table public.rappels add column if not exists acces jsonb not null default '[]';
alter table public.rappels add column if not exists actus boolean not null default false;
create table if not exists public.messages_push(
  id bigint generated always as identity primary key, endpoint text not null references public.rappels(endpoint) on delete cascade,
  genre text not null, pseudo text not null default '', texte text not null default '', envoye boolean not null default false, cree timestamptz not null default now());
create index if not exists messages_push_endpoint on public.messages_push(endpoint, cree);
create index if not exists rappels_profil on public.rappels(profil);
create index if not exists rappels_prochain on public.rappels(prochain);

do $$ declare t text; begin
  foreach t in array array['mentions','rappels','messages_push','profils','suivis','blocages','voyages','photos','jaime','commentaires','vues','signalements'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop; end $$;

-- Outils internes
create or replace function public.moi() returns uuid language plpgsql stable security definer set search_path = '' as $$
declare u uuid := auth.uid(); begin
  if u is null or not exists (select 1 from public.profils where id = u) then raise exception 'connexion requise' using errcode = '42501'; end if; return u; end $$;
create or replace function public.bloques_entre(a uuid, b uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.blocages where (bloqueur = a and bloque = b) or (bloqueur = b and bloque = a)) $$;
create or replace function public.peut_voir(p_auteur uuid) returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and (p_auteur = auth.uid() or (exists (select 1 from public.suivis where suiveur = auth.uid() and suivi = p_auteur and accepte) and not public.bloques_entre(auth.uid(), p_auteur))) $$;
create or replace function public.peut_voir_dossier(p_dossier text) returns boolean language plpgsql stable security definer set search_path = '' as $$
begin return public.peut_voir(p_dossier::uuid); exception when invalid_text_representation then return false; end $$;
create or replace function public.carte(p_id uuid) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'pseudo', p.pseudo, 'bio', p.bio,
    'abonnes', (select count(*) from public.suivis where suivi = p.id and accepte),
    'abonnements', (select count(*) from public.suivis where suiveur = p.id and accepte),
    'photos', (select count(*) from public.photos where auteur = p.id and voyage is not null),
    'lien', coalesce((select case when accepte then 'ok' else 'attente' end from public.suivis where suiveur = auth.uid() and suivi = p.id), ''),
    'me_suit', exists (select 1 from public.suivis where suiveur = p.id and suivi = auth.uid() and accepte))
  from public.profils p where p.id = p_id $$;
create or replace function public.fiche_photo(p public.photos) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'auteur', p.auteur, 'pseudo', (select pseudo from public.profils where id = p.auteur), 'chemin', p.chemin, 'lieu', p.lieu, 'pris', p.pris, 'cree', p.cree,
    'voyage', p.voyage, 'dest', (select dest from public.voyages where id = p.voyage),
    'texte', p.texte, 'libre', p.voyage is null, 'jaime', (select count(*) from public.jaime where photo = p.id and val = 1), 'pas', (select count(*) from public.jaime where photo = p.id and val = -1),
    'moi', exists (select 1 from public.jaime where photo = p.id and auteur = auth.uid() and val = 1), 'moipas', exists (select 1 from public.jaime where photo = p.id and auteur = auth.uid() and val = -1),
    'com', (select count(*) from public.commentaires where photo = p.id), 'second', p.second,
    'qui', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'pseudo', q.pseudo) order by n.cree, q.pseudo), '[]') from public.mentions n join public.profils q on q.id = n.profil where n.photo = p.id and not public.bloques_entre(auth.uid(), q.id))) $$;

-- Profil
create or replace function public.mon_profil() returns jsonb language sql stable security definer set search_path = '' as $$
  select public.carte(auth.uid()) || jsonb_build_object('attente', (select count(*) from public.suivis where suivi = auth.uid() and not accepte)) $$;
create or replace function public.creer_profil(p_pseudo text) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'connexion requise' using errcode = '42501'; end if;
  if p_pseudo !~ '^[A-Za-z0-9_.]{3,20}$' then raise exception 'pseudo invalide'; end if;
  begin
    insert into public.profils(id, pseudo) values (auth.uid(), p_pseudo) on conflict (id) do update set pseudo = excluded.pseudo;
  exception when unique_violation then raise exception 'pseudo pris'; end;
  return public.mon_profil(); end $$;
create or replace function public.modifier_bio(p_bio text) returns void language sql security definer set search_path = '' as $$
  update public.profils set bio = left(trim(p_bio), 200) where id = public.moi() $$;
create or replace function public.mettre_avatar(p_img text) returns void language sql security definer set search_path = '' as $$
  update public.profils set avatar = nullif(p_img, '') where id = public.moi() $$;
create or replace function public.avatars(p_ids uuid[]) returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(q.id, q.avatar), '{}') from (select id, avatar from public.profils
    where public.moi() is not null and id = any(p_ids[1:60]) and avatar is not null and not public.bloques_entre(auth.uid(), id)) q $$;
create or replace function public.chercher(p_txt text) returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(public.carte(q.id) order by lower(q.pseudo)), '[]') from (select id, pseudo from public.profils
    where public.moi() is not null and char_length(regexp_replace(p_txt, '[^A-Za-z0-9_.]', '', 'g')) >= 2
      and starts_with(lower(pseudo), lower(regexp_replace(p_txt, '[^A-Za-z0-9_.]', '', 'g')))
      and id <> auth.uid() and not public.bloques_entre(auth.uid(), id) order by lower(pseudo) limit 20) q $$;
create or replace function public.voir_profil(p_pseudo text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare u uuid; m uuid := public.moi(); begin
  select id into u from public.profils where lower(pseudo) = lower(p_pseudo);
  if u is null or public.bloques_entre(m, u) then return null; end if;
  return public.carte(u) || jsonb_build_object('voyages', case when public.peut_voir(u) then (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'dest', v.dest, 'pays', v.pays, 'dep', v.dep, 'ret', v.ret,
    'photos', (select count(*) from public.photos where voyage = v.id)) order by v.dep desc), '[]') from public.voyages v where v.auteur = u) else null end); end $$;

-- Abonnements
create or replace function public.version_base() returns int language sql immutable set search_path = '' as $$ select 24 $$;
create or replace function public.prevenir(p_id uuid, p_genre text, p_texte text) returns void language plpgsql security definer set search_path = '' as $$
declare m uuid := auth.uid(); n text := (select pseudo from public.profils where id = auth.uid()); begin
  insert into public.messages_push(endpoint, genre, pseudo, texte) select q.endpoint, p_genre, n, p_texte from public.rappels q
    where q.profil = p_id and q.actus and not exists (select 1 from public.messages_push x where x.endpoint = q.endpoint and x.genre = p_genre and x.pseudo = n)
      and (select count(*) from public.messages_push where endpoint = q.endpoint) < 20;
exception when others then null; end $$;
-- Un lien accepté vaut dans les deux sens
create or replace function public.lier(p_a uuid, p_b uuid) returns void language sql security definer set search_path = '' as $$
  insert into public.suivis(suiveur, suivi, accepte) values (p_a, p_b, true), (p_b, p_a, true) on conflict (suiveur, suivi) do update set accepte = true $$;
create or replace function public.delier(p_a uuid, p_b uuid) returns void language sql security definer set search_path = '' as $$
  delete from public.suivis where (suiveur = p_a and suivi = p_b) or (suiveur = p_b and suivi = p_a) $$;
create or replace function public.suivre(p_id uuid) returns text language plpgsql security definer set search_path = '' as $$
declare m uuid := public.moi(); begin
  if m = p_id or public.bloques_entre(m, p_id) or not exists (select 1 from public.profils where id = p_id) then raise exception 'impossible'; end if;
  if (select count(*) from public.suivis where suiveur = m and cree > now() - interval '1 day') >= 60 then raise exception 'trop de demandes'; end if;
  -- déjà suivi par cette personne, ou demande reçue d'elle : le lien devient mutuel tout de suite
  if exists (select 1 from public.suivis where suiveur = p_id and suivi = m) then
    if not exists (select 1 from public.suivis where suiveur = m and suivi = p_id and accepte) then perform public.lier(m, p_id); perform public.prevenir(p_id, 'accepte', 'vous suit aussi : vous voyez vos publications tous les deux.'); end if;
    return 'ok'; end if;
  insert into public.suivis(suiveur, suivi) values (m, p_id) on conflict do nothing;
  if found then perform public.prevenir(p_id, 'demande', 'souhaite que vous vous suiviez.'); end if;
  return (select case when accepte then 'ok' else 'attente' end from public.suivis where suiveur = m and suivi = p_id); end $$;
create or replace function public.ne_plus_suivre(p_id uuid) returns void language sql security definer set search_path = '' as $$
  select public.delier(public.moi(), p_id) $$;
create or replace function public.accepter(p_id uuid) returns void language plpgsql security definer set search_path = '' as $$
begin update public.suivis set accepte = true where suiveur = p_id and suivi = public.moi() and not accepte;
  if found then perform public.lier(p_id, public.moi()); perform public.prevenir(p_id, 'accepte', 'a accepté : vous vous suivez maintenant tous les deux.'); end if; end $$;
create or replace function public.retirer_abonne(p_id uuid) returns void language sql security definer set search_path = '' as $$
  select public.delier(public.moi(), p_id) $$;
create or replace function public.bloquer(p_id uuid) returns void language plpgsql security definer set search_path = '' as $$
declare m uuid := public.moi(); begin
  insert into public.blocages values (m, p_id) on conflict do nothing;
  delete from public.suivis where (suiveur = m and suivi = p_id) or (suiveur = p_id and suivi = m); end $$;
create or replace function public.debloquer(p_id uuid) returns void language sql security definer set search_path = '' as $$
  delete from public.blocages where bloqueur = public.moi() and bloque = p_id $$;
create or replace function public.mes_listes() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'abonnes', (select coalesce(jsonb_agg(public.carte(suiveur) order by cree desc), '[]') from public.suivis where suivi = public.moi() and accepte),
    'attente', (select coalesce(jsonb_agg(public.carte(suiveur) order by cree desc), '[]') from public.suivis where suivi = public.moi() and not accepte),
    'abonnements', (select coalesce(jsonb_agg(public.carte(suivi) order by accepte, cree desc), '[]') from public.suivis where suiveur = public.moi()),
    'bloques', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'pseudo', p.pseudo)), '[]') from public.blocages b join public.profils p on p.id = b.bloque where b.bloqueur = public.moi())) $$;

-- Voyages et photos
create or replace function public.publier_voyage(p_cle text, p_dest text, p_pays text, p_lat double precision, p_lon double precision, p_dep date, p_ret date) returns uuid language plpgsql security definer set search_path = '' as $$
declare r uuid; m uuid := public.moi(); begin
  if (select count(*) from public.voyages where auteur = m) >= 200 then raise exception 'trop de voyages'; end if;
  insert into public.voyages(auteur, cle, dest, pays, lat, lon, dep, ret) values (m, p_cle, left(p_dest, 80), left(coalesce(p_pays, ''), 60), round(p_lat::numeric, 1), round(p_lon::numeric, 1), p_dep, p_ret)
  on conflict (auteur, cle) do update set dest = excluded.dest, pays = excluded.pays, lat = excluded.lat, lon = excluded.lon, dep = excluded.dep, ret = excluded.ret returning id into r; return r; end $$;
create or replace function public.second_ok(p_id uuid, p_second text) returns boolean language sql immutable set search_path = '' as $$
  select p_second is null or p_second ~ ('^' || p_id::text || '/[A-Za-z0-9-]{8,60}\.(jpg|mp4|webm)$') $$;
drop function if exists public.ajouter_photo(uuid, text, text, timestamptz);
create or replace function public.ajouter_photo(p_voyage uuid, p_chemin text, p_lieu text, p_pris timestamptz, p_second text default null) returns uuid language plpgsql security definer set search_path = '' as $$
declare r uuid; m uuid := public.moi(); begin
  if not exists (select 1 from public.voyages where id = p_voyage and auteur = m) or p_chemin !~ ('^' || m::text || '/[A-Za-z0-9-]{8,60}\.jpg$') then raise exception 'impossible'; end if;
  if not public.second_ok(m, p_second) then raise exception 'impossible'; end if;
  if (select count(*) from public.photos where auteur = m and voyage is not null) >= 300 then raise exception 'limite de photos'; end if;
  insert into public.photos(auteur, voyage, chemin, lieu, pris, second) values (m, p_voyage, p_chemin, left(coalesce(p_lieu, ''), 100), p_pris, p_second) returning id into r; return r; end $$;
drop function if exists public.publier(text, text, text);
create or replace function public.publier(p_texte text, p_chemin text, p_lieu text, p_second text default null) returns uuid language plpgsql security definer set search_path = '' as $$
declare r uuid; m uuid := public.moi(); t text := left(trim(coalesce(p_texte, '')), 1000); begin
  if (t = '' and p_chemin is null) or (p_chemin is not null and p_chemin !~ ('^' || m::text || '/[A-Za-z0-9-]{8,60}\.jpg$')) then raise exception 'impossible'; end if;
  if not public.second_ok(m, p_second) or (p_second is not null and p_chemin is null) then raise exception 'impossible'; end if;
  if p_second !~ 'jpg$' and ((select count(*) from public.photos where auteur = m and second !~ 'jpg$' and cree > now() - interval '1 day') >= 5 or (select count(*) from public.photos where auteur = m and second !~ 'jpg$') >= 20) then raise exception 'trop de vidéos'; end if;
  if (select count(*) from public.photos where auteur = m and voyage is null and cree > now() - interval '1 day') >= 30 then raise exception 'trop de publications'; end if;
  if (select count(*) from public.photos where auteur = m and voyage is null) >= 1000 then raise exception 'trop de publications'; end if;
  insert into public.photos(auteur, chemin, lieu, pris, texte, second) values (m, p_chemin, left(trim(coalesce(p_lieu, '')), 100), now(), t, p_second) returning id into r;
  insert into public.messages_push(endpoint, genre, pseudo, texte)
    select q.endpoint, 'actu', (select pseudo from public.profils where id = m), case when t = '' then case when p_second !~ 'jpg$' then 'a publié une vidéo.' else 'a publié une photo.' end when char_length(t) > 120 then left(t, 117) || '…' else t end
    from public.rappels q join public.suivis s on s.suiveur = q.profil and s.suivi = m and s.accepte
    where q.actus and not public.bloques_entre(m, q.profil) and (select count(*) from public.messages_push where endpoint = q.endpoint) < 20;
  return r; end $$;
-- Nommer des amis sur une photo : seulement des personnes liées à l'auteur, qui peuvent se retirer
create or replace function public.nommer(p_photo uuid, p_qui uuid[]) returns void language plpgsql security definer set search_path = '' as $$
declare m uuid := public.moi(); q uuid; begin
  if not exists (select 1 from public.photos where id = p_photo and auteur = m) or coalesce(array_length(p_qui, 1), 0) > 20 then raise exception 'impossible'; end if;
  delete from public.mentions where photo = p_photo and not (profil = any(coalesce(p_qui, '{}')));
  for q in select distinct x from unnest(p_qui) x loop
    if exists (select 1 from public.suivis where suiveur = q and suivi = m and accepte) and not public.bloques_entre(m, q) then
      insert into public.mentions(photo, profil) values (p_photo, q) on conflict do nothing;
      if found then perform public.prevenir(q, 'nom', 'vous a nommé sur une photo.'); end if;
    end if; end loop; end $$;
create or replace function public.me_retirer(p_photo uuid) returns void language sql security definer set search_path = '' as $$
  delete from public.mentions where photo = p_photo and profil = public.moi() $$;
create or replace function public.supprimer_photo(p_id uuid) returns text language sql security definer set search_path = '' as $$
  delete from public.photos where id = p_id and auteur = public.moi() returning chemin $$;
create or replace function public.retirer_voyage(p_cle text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare r jsonb; m uuid := public.moi(); begin
  select coalesce(jsonb_agg(c), '[]') into r from public.photos p join public.voyages v on v.id = p.voyage cross join lateral unnest(array[p.chemin, p.second]) c where c is not null and v.auteur = m and v.cle = p_cle;
  delete from public.voyages where auteur = m and cle = p_cle; return r; end $$;
create or replace function public.fil(p_avant timestamptz default null) returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(public.fiche_photo(q) order by q.cree desc), '[]') from (select p.* from public.photos p
    where public.moi() is not null and public.peut_voir(p.auteur) and (p_avant is null or p.cree < p_avant) order by p.cree desc limit 20) q $$;
create or replace function public.voir_voyage(p_id uuid) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v public.voyages; m uuid := public.moi(); begin
  select * into v from public.voyages where id = p_id;
  if v.id is null or not public.peut_voir(v.auteur) then return null; end if;
  if v.auteur <> m then insert into public.vues(voyage, lecteur) values (p_id, m) on conflict do nothing; end if;
  return jsonb_build_object('id', v.id, 'dest', v.dest, 'pays', v.pays, 'dep', v.dep, 'ret', v.ret, 'pseudo', (select pseudo from public.profils where id = v.auteur), 'mien', v.auteur = m,
    'vues', (select count(*) from public.vues where voyage = p_id),
    'lecteurs', case when v.auteur = m then (select coalesce(jsonb_agg(p.pseudo order by x.cree desc), '[]') from public.vues x join public.profils p on p.id = x.lecteur where x.voyage = p_id) end,
    'photos', (select coalesce(jsonb_agg(public.fiche_photo(p) order by p.pris), '[]') from public.photos p where p.voyage = p_id)); end $$;
create or replace function public.mes_partages() returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'cle', v.cle, 'dest', v.dest, 'photos', (select count(*) from public.photos where voyage = v.id), 'vues', (select count(*) from public.vues where voyage = v.id)) order by v.dep desc), '[]')
  from public.voyages v where v.auteur = public.moi() $$;
create or replace function public.voyages_suivis() returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'dest', v.dest, 'pays', v.pays, 'lat', v.lat, 'lon', v.lon, 'pseudo', p.pseudo) order by v.dep desc), '[]')
  from (select * from public.voyages x where public.moi() is not null and x.auteur <> auth.uid() and public.peut_voir(x.auteur) and x.lat is not null order by dep desc limit 100) v join public.profils p on p.id = v.auteur $$;

-- J'aime et commentaires
create or replace function public.reagir(p_photo uuid, p_val int) returns jsonb language plpgsql security definer set search_path = '' as $$
declare m uuid := public.moi(); begin
  if p_val not in (1, -1) or not exists (select 1 from public.photos where id = p_photo and public.peut_voir(auteur)) then raise exception 'impossible'; end if;
  delete from public.jaime where photo = p_photo and auteur = m and val = p_val;
  if not found then insert into public.jaime(photo, auteur, val) values (p_photo, m, p_val) on conflict (photo, auteur) do update set val = excluded.val, cree = now(); end if;
  return (select jsonb_build_object('n', count(*) filter (where val = 1), 'pas', count(*) filter (where val = -1),
    'moi', coalesce(bool_or(auteur = m and val = 1), false), 'moipas', coalesce(bool_or(auteur = m and val = -1), false)) from public.jaime where photo = p_photo); end $$;
create or replace function public.aimer(p_photo uuid) returns jsonb language sql security definer set search_path = '' as $$
  select public.reagir(p_photo, 1) $$;
create or replace function public.commentaires_de(p_photo uuid) returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'auteur', c.auteur, 'pseudo', p.pseudo, 'texte', c.texte, 'cree', c.cree, 'efface', c.auteur = auth.uid() or f.auteur = auth.uid(), 'mien', c.auteur = auth.uid()) order by c.cree), '[]')
  from public.commentaires c join public.profils p on p.id = c.auteur join public.photos f on f.id = c.photo
  where c.photo = p_photo and public.moi() is not null and public.peut_voir(f.auteur) and not public.bloques_entre(auth.uid(), c.auteur) $$;
create or replace function public.commenter(p_photo uuid, p_texte text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare m uuid := public.moi(); begin
  if not exists (select 1 from public.photos where id = p_photo and public.peut_voir(auteur)) or char_length(trim(p_texte)) = 0 then raise exception 'impossible'; end if;
  if (select count(*) from public.commentaires where auteur = m and cree > now() - interval '1 hour') >= 60 then raise exception 'trop de commentaires'; end if;
  insert into public.commentaires(photo, auteur, texte) values (p_photo, m, left(trim(p_texte), 500)); return public.commentaires_de(p_photo); end $$;
create or replace function public.supprimer_commentaire(p_id uuid) returns void language sql security definer set search_path = '' as $$
  delete from public.commentaires c using public.photos f where c.id = p_id and f.id = c.photo and (c.auteur = public.moi() or f.auteur = public.moi()) $$;
create or replace function public.signaler(p_genre text, p_cible uuid, p_motif text) returns void language plpgsql security definer set search_path = '' as $$
declare m uuid := public.moi(); begin
  if (select count(*) from public.signalements where auteur = m and cree > now() - interval '1 day') >= 20 then raise exception 'trop de signalements'; end if;
  insert into public.signalements(auteur, genre, cible, motif) values (m, p_genre, p_cible, left(coalesce(p_motif, ''), 300)); end $$;
create or replace function public.nouvelles(p_depuis timestamptz) returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('demandes', (select count(*) from public.suivis where suivi = public.moi() and not accepte),
    'jaime', (select count(*) from public.jaime j join public.photos f on f.id = j.photo where f.auteur = auth.uid() and j.auteur <> auth.uid() and j.val = 1 and j.cree > p_depuis),
    'commentaires', (select coalesce(jsonb_agg(x), '[]') from (select p.pseudo, c.texte, c.photo, c.cree from public.commentaires c join public.photos f on f.id = c.photo join public.profils p on p.id = c.auteur
      where f.auteur = auth.uid() and c.auteur <> auth.uid() and c.cree > p_depuis order by c.cree desc limit 20) x)) $$;
-- Notifications
create or replace function public.pousser(p_endpoint text, p_cle text, p_jeton text) returns int language plpgsql security definer set search_path = extensions, pg_temp as $$
declare st int; begin
  if to_regtype('extensions.http_request') is null then execute 'create extension if not exists http with schema extensions'; end if;
  execute 'select status from extensions.http((''POST'', $1, array[extensions.http_header(''Authorization'', $2), extensions.http_header(''TTL'', ''7200''), extensions.http_header(''Urgency'', ''high'')], ''application/octet-stream'', '''')::extensions.http_request)'
    into st using p_endpoint, 'vapid t=' || p_jeton || ', k=' || p_cle;
  return st; exception when others then return 0; end $$;
create or replace function public.rappels_actifs() returns boolean language plpgsql stable security definer set search_path = '' as $$
declare b boolean; begin execute 'select exists (select 1 from cron.job where jobname = ''follow-me-instant'')' into b; return b; exception when others then return false; end $$;
create or replace function public.programmer_rappels(p_endpoint text, p_cle text, p_envois jsonb) returns boolean language plpgsql security definer set search_path = '' as $$
declare m uuid := public.moi(); e jsonb; begin
  if jsonb_typeof(p_envois) <> 'array' or jsonb_array_length(p_envois) > 40 then raise exception 'impossible'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('t', (x->>'t')::bigint, 'j', x->>'j') order by (x->>'t')::bigint), '[]') into e from jsonb_array_elements(p_envois) x
    where x->>'j' ~ '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]{80,100}$' and char_length(x->>'j') <= 700 and to_timestamp((x->>'t')::bigint) between now() and now() + interval '45 days';
  insert into public.rappels(endpoint, profil, cle, envois, prochain) values (p_endpoint, m, p_cle, e, to_timestamp((e->0->>'t')::bigint))
    on conflict (endpoint) do update set profil = excluded.profil, cle = excluded.cle, envois = excluded.envois, prochain = excluded.prochain;
  delete from public.rappels where profil = m and endpoint not in (select endpoint from public.rappels where profil = m order by (endpoint = p_endpoint) desc, cree desc limit 4);
  return public.rappels_actifs(); end $$;
create or replace function public.programmer_acces(p_endpoint text, p_cle text, p_acces jsonb, p_actus boolean) returns boolean language plpgsql security definer set search_path = '' as $$
declare m uuid := public.moi(); e jsonb; begin
  if jsonb_typeof(p_acces) <> 'array' or jsonb_array_length(p_acces) > 70 then raise exception 'impossible'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('x', (x->>'x')::bigint, 'j', x->>'j') order by (x->>'x')::bigint), '[]') into e from jsonb_array_elements(p_acces) x
    where x->>'j' ~ '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]{80,100}$' and char_length(x->>'j') <= 700;
  delete from public.rappels where endpoint = p_endpoint and profil <> m;
  insert into public.rappels(endpoint, profil, cle, acces, actus) values (p_endpoint, m, p_cle, e, p_actus)
    on conflict (endpoint) do update set cle = excluded.cle, acces = excluded.acces, actus = excluded.actus;
  delete from public.rappels where profil = m and endpoint not in (select endpoint from public.rappels where profil = m order by (endpoint = p_endpoint) desc, cree desc limit 4);
  return public.rappels_actifs(); end $$;
-- Lu par le téléphone qui reçoit la notification : l'adresse d'envoi, secrète, sert de clé
create or replace function public.lire_push(p_endpoint text) returns jsonb language sql security definer set search_path = '' as $$
  with d as (delete from public.messages_push where endpoint = p_endpoint returning genre, pseudo, texte, cree)
  select coalesce(jsonb_agg(jsonb_build_object('genre', genre, 'pseudo', pseudo, 'texte', texte) order by cree), '[]') from (select * from d order by cree desc limit 5) q $$;
create or replace function public.arreter_rappels(p_endpoint text) returns void language sql security definer set search_path = '' as $$
  delete from public.rappels where endpoint = p_endpoint and profil = public.moi() $$;
create or replace function public.tester_rappel(p_endpoint text, p_jeton text) returns int language plpgsql security definer set search_path = '' as $$
declare r public.rappels; begin
  if p_jeton !~ '^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$' or char_length(p_jeton) > 900 then raise exception 'impossible'; end if;
  update public.rappels set teste = now() where endpoint = p_endpoint and profil = public.moi() and (teste is null or teste < now() - interval '5 seconds') returning * into r;
  if r.endpoint is null then raise exception 'trop de demandes'; end if;
  insert into public.messages_push(endpoint, genre, envoye) values (r.endpoint, 'test', true);
  return public.pousser(r.endpoint, r.cle, p_jeton); end $$;
create or replace function public.envoyer_rappels() returns int language plpgsql security definer set search_path = '' as $$
declare r public.rappels; e jsonb; st int; n int := 0; reste jsonb; j text; begin
  for r in select * from public.rappels where prochain <= now() order by prochain limit 40 for update skip locked loop
    select x into e from jsonb_array_elements(r.envois) x where to_timestamp((x->>'t')::bigint) between now() - interval '90 minutes' and now() order by (x->>'t')::bigint desc limit 1;
    if e is not null and not exists (select 1 from public.messages_push where endpoint = r.endpoint and genre = 'instant' and cree > now() - interval '1 hour') then
      insert into public.messages_push(endpoint, genre, envoye) values (r.endpoint, 'instant', true); end if;
    st := case when e is null then null else public.pousser(r.endpoint, r.cle, e->>'j') end;
    if st in (404, 410) then delete from public.rappels where endpoint = r.endpoint; continue; end if;
    if (st = 0 or st >= 500) and to_timestamp((e->>'t')::bigint) > now() - interval '15 minutes' then update public.rappels set statut = st, prochain = now() + interval '2 minutes' where endpoint = r.endpoint; continue; end if;
    select coalesce(jsonb_agg(x order by (x->>'t')::bigint), '[]') into reste from jsonb_array_elements(r.envois) x where to_timestamp((x->>'t')::bigint) > now();
    update public.rappels set envois = reste, prochain = to_timestamp((reste->0->>'t')::bigint), statut = coalesce(st, statut) where endpoint = r.endpoint;
    if st between 200 and 299 then n := n + 1; end if;
  end loop;
  -- nouvelles actualités des personnes suivies
  delete from public.messages_push where cree < now() - interval '2 days';
  for r in select * from public.rappels q where exists (select 1 from public.messages_push where endpoint = q.endpoint and not envoye) limit 60 for update skip locked loop
    j := null; select x->>'j' into j from jsonb_array_elements(r.acces) x where to_timestamp((x->>'x')::bigint) between now() + interval '10 minutes' and now() + interval '23 hours 50 minutes' order by (x->>'x')::bigint desc limit 1;
    st := case when j is null then null else public.pousser(r.endpoint, r.cle, j) end;
    if st in (404, 410) then delete from public.rappels where endpoint = r.endpoint; continue; end if;
    update public.messages_push set envoye = true where endpoint = r.endpoint and not envoye and (st is null or (st > 0 and st < 500) or cree < now() - interval '15 minutes');
    if st between 200 and 299 then n := n + 1; end if;
  end loop; return n; end $$;
create or replace function public.supprimer_compte() returns void language plpgsql security definer set search_path = '' as $$
begin if auth.uid() is null then raise exception 'connexion requise' using errcode = '42501'; end if; delete from auth.users where id = auth.uid(); end $$;

-- Seules les personnes connectées peuvent appeler ces fonctions
do $$ declare f record; begin
  for f in select p.oid::regprocedure as s, p.proname as n from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in
    ('moi','second_ok','nommer','me_retirer','prevenir','lier','delier','version_base','bloques_entre','peut_voir','peut_voir_dossier','carte','fiche_photo','mon_profil','creer_profil','modifier_bio','mettre_avatar','avatars','chercher','voir_profil','suivre','ne_plus_suivre','accepter','retirer_abonne','bloquer','debloquer','mes_listes','publier_voyage','ajouter_photo','supprimer_photo','retirer_voyage','fil','voir_voyage','mes_partages','voyages_suivis','publier','reagir','aimer','commentaires_de','commenter','supprimer_commentaire','signaler','nouvelles','supprimer_compte','pousser','rappels_actifs','programmer_rappels','programmer_acces','lire_push','arreter_rappels','tester_rappel','envoyer_rappels') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.s);
    if f.n not in ('moi','bloques_entre','peut_voir','carte','fiche_photo','pousser','rappels_actifs','envoyer_rappels','prevenir','lier','delier','second_ok') then execute format('grant execute on function %s to authenticated', f.s); end if;
    if f.n in ('lire_push', 'version_base') then execute format('grant execute on function %s to anon', f.s); end if;
  end loop; end $$;

-- Demandes en retour restées en attente : la personne vous suit déjà, le lien devient mutuel
update public.suivis d set accepte = true where not d.accepte and exists (select 1 from public.suivis x where x.suiveur = d.suivi and x.suivi = d.suiveur and x.accepte);

-- Envoi des rappels, chaque minute
do $$ begin create extension if not exists http with schema extensions; exception when others then raise notice 'http : %', sqlerrm; end $$;
do $$ begin create extension if not exists pg_cron; exception when others then raise notice 'pg_cron : %', sqlerrm; end $$;
do $$ begin
  perform cron.schedule('follow-me-instant', '* * * * *', 'select public.envoyer_rappels()');
  perform cron.schedule('follow-me-menage', '17 3 * * *', 'delete from cron.job_run_details where end_time < now() - interval ''2 days''');
exception when others then raise notice 'rappels : %', sqlerrm; end $$;

-- Fichiers photo : dossier privé, visible seulement par l'auteur et ses abonnés acceptés
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types) values ('photos', 'photos', false, 20971520, array['image/jpeg', 'video/mp4', 'video/webm'])
  on conflict (id) do update set public = false, file_size_limit = 20971520, allowed_mime_types = array['image/jpeg', 'video/mp4', 'video/webm'];
drop policy if exists "photos ajout" on storage.objects;
drop policy if exists "photos lecture" on storage.objects;
drop policy if exists "photos suppression" on storage.objects;
create policy "photos ajout" on storage.objects for insert to authenticated with check (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "photos lecture" on storage.objects for select to authenticated using (bucket_id = 'photos' and public.peut_voir_dossier((storage.foldername(name))[1]));
create policy "photos suppression" on storage.objects for delete to authenticated using (bucket_id = 'photos' and (storage.foldername(name))[1] = (select auth.uid())::text);

notify pgrst, 'reload schema';
select 'Communauté prête' as resultat;
