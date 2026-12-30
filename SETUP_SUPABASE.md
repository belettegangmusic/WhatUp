
# WhatUp! V2 — installation

## Ce que cette version ajoute
- Temps réel Supabase Realtime pour les nouveaux messages (plus de polling 2 secondes).
- Photos dans les conversations via Supabase Storage.
- Partage de position via CoreLocation.
- Conversations de groupe.
- Profil modifiable : nom, pseudo, photo.
- Notifications locales lors d'un nouveau message.
- Enregistrement des tokens APNs prévu pour les notifications push.
- Liquid Glass conservé.
- iPhone + iPad (`TARGETED_DEVICE_FAMILY: "1,2"`).

## 1. Supabase
1. Ouvre le SQL Editor de ton projet Supabase.
2. Exécute **tout `supabase.sql`**.
3. Renseigne `Sources/SupabaseConfig.swift` avec l'URL du projet et la clé anon/publishable.
4. Le bucket `whatup-media` est créé par le SQL.

## 2. Notifications push
L'app contient l'entitlement APNs et l'enregistrement du token. Pour des notifications distantes même quand l'app est complètement fermée, il faut encore configurer une clé APNs Apple et un petit service serveur/Edge Function qui envoie les notifications aux tokens stockés dans `device_tokens`. Je n'ai pas mis de fausses clés Apple dans le projet.

## 3. Appels
Le bouton Appel est présent, mais un véritable appel audio/vidéo nécessite WebRTC + STUN/TURN + signalisation. Je n'ai pas simulé un faux appel qui ne transporterait aucun son.

## 4. GitHub / build
Le workflow `.github/workflows/build.yml` reste compatible avec GitHub Actions et génère l'IPA comme avant. Le projet est configuré pour iPhone et iPad.

## 5. Important
Si GitHub affiche une erreur de compilation, envoie-moi une capture de la ligne `error:` comme tu l'as fait précédemment : je corrigerai le fichier concerné.

## Mise à jour
Réexécute tout `supabase.sql` dans le SQL Editor : il remplace les anciennes règles d'accès sans effacer les données.
