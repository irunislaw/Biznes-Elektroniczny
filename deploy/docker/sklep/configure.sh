#!/bin/bash
# Shop configuration from deploy/config/, in the same order as make init (deploy/scripts/init.sh).
# Used while the image is built (build.sh) and on the cluster (init.php).
# Both run analityka.php separately, because on the cluster its error must not stop the shop.
set -euo pipefail

for script in theme images locale taxes payments carriers mail cookies omnibus zdarzenia cms uklad slides; do
    php "/opt/prestashop-config/$script.php"
done
