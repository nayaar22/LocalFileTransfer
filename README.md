# PhoneToPC
- `Sources/` + `project.yml` : app iPhone (SwiftUI), le projet Xcode est généré par XcodeGen.
- `.github/workflows/build.yml` : compile l'IPA non signé sur GitHub.
- `windows/` : récepteur HTTPS pour Windows (`start_receiver.bat`).

## v3.2 — Téléchargeur + commandes de la caméra virtuelle

**Téléchargeur** (bouton ⬇ dans l'onglet Navigateur) : détecte les médias de la page (fichiers directs, flux HLS y compris chiffrés AES-128, vidéos blob, lecteurs MSE en « capture avancée »), les télécharge, convertit le TS en MP4 sur l'iPhone (mux.js) et peut les ajouter à Photos. Dossier : Fichiers > PhoneToPC > Téléchargements.
Refusés volontairement : DRM (Widevine/FairPlay/SAMPLE-AES), directs, flux de caméras.

**Caméra virtuelle** (bouton orange) : ⏮ relancer, ⏯, barre de progression, boucle, Ajuster/Remplir, zoom, décalage X/Y, aperçu déplaçable. Le bandeau reste toujours affiché.
