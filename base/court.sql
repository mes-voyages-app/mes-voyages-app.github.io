create extension if not exists http with schema extensions;
do $$ declare r extensions.http_response; begin
  r := extensions.http_get('https://mes-voyages-app.github.io/base/communaute.sql');
  if r.status <> 200 then raise exception 'Fichier introuvable'; end if;
  execute r.content;
end $$;
select 'Communaute prete' as resultat;
