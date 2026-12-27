# Déploiement PWA AudioPulse (Cloudflare Pages + Edge Functions)

Zéro `package.json`, zéro `node_modules`, zéro serveur à administrer, 100 % gratuit (tier Cloudflare Pages).

Les Edge Functions se trouvent à la racine du projet dans `functions/` (convention officielle Cloudflare Pages, configurée via `wrangler.toml`).

## 1. Construire le bundle PWA

```sh
./scripts/build_pwa.sh --no-wasm-dry-run
```

## 2. Recetter en local

```sh
npx wrangler pages dev build/web --port 8788
```

## 3. Déployer en 1 commande (Cloudflare Pages)

```sh
npx wrangler pages deploy build/web --project-name=audiopulse
```

Ou via GitHub → Cloudflare Pages :
- **Build command** : `./scripts/build_pwa.sh --no-wasm-dry-run`
- **Build output directory** : `build/web`

## 4. Installer sur iPhone (sans PC)

1. Ouvrir `https://audiopulse.pages.dev` (ou ton domaine perso) dans **Safari iOS**.
2. Appuyer sur **Partager** → **« Sur l'écran d'accueil »**.
3. Lancer **Audio Pulse** depuis l'écran d'accueil : plein écran OLED, lecture écran verrouillé + CarPlay *Now Playing*, et mode hors-ligne complet (Mode Avion).
