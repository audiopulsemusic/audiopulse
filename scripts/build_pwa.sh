#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

flutter build web --release "$@"

echo "✅ Bundle PWA prêt dans : $ROOT_DIR/build/web (avec Edge Functions dans $ROOT_DIR/functions)"
echo "Recette locale : npx wrangler pages dev build/web --port 8788"
echo "Déploiement    : npx wrangler pages deploy build/web --project-name=audiopulse"
