#!/bin/bash
# Baixa os recursos visuais (icones, graficos, fonte) e gera o CSS do painel em $SHOT_ASSETS (padrao /tmp/shot)
set -e
A="$(cd "$(dirname "$0")" && pwd)"; S="${SHOT_ASSETS:-/tmp/shot/}"; mkdir -p "$S"
cp "$A/package.json" "$A/tailwind.config.js" "$S/"; cd "$S"
[ -f node_modules/chart.js/dist/chart.umd.js ] && [ -d node_modules/@fontsource/inter ] && [ -d node_modules/tailwindcss ] || npm install --no-audit --no-fund --silent
cp node_modules/chart.js/dist/chart.umd.js "$S/"
printf '@tailwind base;@tailwind components;@tailwind utilities;' > i.css
REPO="$(cd "$A/../../.." && pwd)" npx tailwindcss -c tailwind.config.js -i i.css -o tw.css --minify 2>/dev/null
echo "Recursos prontos em $S"
