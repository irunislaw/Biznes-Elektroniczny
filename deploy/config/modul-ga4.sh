#!/bin/bash
# Pobiera oficjalny moduł ps_googleanalytics i zastępuje nim starszą wersję z instalatora PrestaShop.
# Działa w kontenerze jako root: w make init (deploy/scripts/init.sh) i przy budowaniu obrazu
# (deploy/docker/sklep/build.sh). Moduł włącza i ustawia potem analityka.php.
# Nowsza wersja: zmień WERSJA i SHA256 (suma pliku ps_googleanalytics.zip z wydania na GitHubie).
set -euo pipefail

WERSJA=6.1.0
SHA256=279d89683c1c4c541cca4b8ae459591b8f1af8f8b88106fc5689508022e3c655
MODULY=/var/www/html/modules

if grep -qF "this->version = '$WERSJA'" "$MODULY/ps_googleanalytics/ps_googleanalytics.php" 2>/dev/null; then
    echo "Modul ps_googleanalytics $WERSJA: juz jest"
    exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/modul.zip" \
    "https://github.com/PrestaShop/ps_googleanalytics/releases/download/v$WERSJA/ps_googleanalytics.zip"
echo "$SHA256  $tmp/modul.zip" | sha256sum --check --quiet
unzip -q "$tmp/modul.zip" -d "$tmp"

# Najpierw usuwamy starą wersję, żeby nie zostały po niej pliki
rm -rf "$MODULY/ps_googleanalytics"
mv "$tmp/ps_googleanalytics" "$MODULY/"
chown -R www-data:www-data "$MODULY/ps_googleanalytics"
echo "Modul ps_googleanalytics $WERSJA: OK"
