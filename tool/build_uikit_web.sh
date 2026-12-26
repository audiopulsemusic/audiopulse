#!/usr/bin/env bash
set -euo pipefail

# Compile uniquement le UI Kit en version Web statique (exclu des builds prod mobile/desktop).
OUT_DIR="build/uikit_web"

flutter build web \
  -t lib/main_uikit.dart \
  -o "$OUT_DIR" \
  --release

# Copie uniquement dans le bundle Web du UI Kit les variantes d'icônes OS (hors build prod).
mkdir -p "$OUT_DIR/icon_variants"
cp -R assets/icon_variants/*.png "$OUT_DIR/icon_variants/"

# Empêche l'indexation si hébergé derrière un domaine privé (ex. Cloudflare Access).
cat > "$OUT_DIR/robots.txt" <<'EOF'
User-agent: *
Disallow: /
EOF

echo "UI Kit Web généré dans $OUT_DIR"
echo "Aperçu local : python3 -m http.server 8089 --directory $OUT_DIR"
echo "Déploiement privé recommandé : Cloudflare Pages + Cloudflare Access (Zero Trust sur votre e-mail uniquement)."
