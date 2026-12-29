#!/bin/bash
# Shop configuration from deploy/config/, in the same order as make init (deploy/scripts/init.sh).
# Used while the image is built (build.sh) and on the cluster (init.php).
set -euo pipefail

for script in theme images locale taxes payments carriers mail cookies omnibus analityka cms uklad slides; do
    php "/opt/prestashop-config/$script.php"
done
