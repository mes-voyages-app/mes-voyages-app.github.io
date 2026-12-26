# Follow Me

Application de voyage à installer sur téléphone. Aucune donnée personnelle dans ces fichiers : voyages, photos et journal restent sur le téléphone.

## Mise en ligne sur GitHub Pages
1. Déposer tous ces fichiers ensemble à la racine du dépôt.
2. Ouvrir https://mes-voyages-app.github.io dans Chrome.
3. Menu de Chrome, puis « Installer l'application ».

## Mise à jour
Remplacer les fichiers modifiés et augmenter ensemble VER dans `index.html` et le numéro de version (`voyages-18`) au début de `sw.js`. Les voyages enregistrés sont conservés.

## Services utilisés
Mediabunny (vidéo MP4, licence MPL-2.0), Wikipédia (anecdotes), Open-Meteo (positions et météo), Photon et OpenStreetMap (îles et régions, données ODbL), ExchangeRate-API (taux de change). Textures de la Terre : NASA.

## Communauté
Comptes et partages sur Supabase. `base/communaute.sql` se colle une fois dans l’éditeur SQL du projet. La clé présente dans `index.html` est la clé publique ; ne jamais y mettre la clé secrète.

## Réservations
`resa.js` lit les cartes d’embarquement et les confirmations, sur le téléphone. Outils : zxing-wasm (MIT), pdf.js (Apache 2.0), aéroports airportsdata (MIT). `zxing.js` se reconstruit avec esbuild depuis `outils/zxing-entree.js`.

## Notification de l'instant
Le téléphone signe à l'avance 31 autorisations d'envoi ; la base (pg_cron et http) appelle le service de notification à l'heure dite. Aucune clé secrète à installer.
