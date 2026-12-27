#!/bin/bash
# Container start: parameters.php, domain with .htaccess, Apache.
# It never loads the dump and never runs the installer. An error stops the container.
set -euo pipefail

cd /var/www/html
php /opt/start/parameters.php
runuser -g www-data -u www-data -- php /opt/dane/dopasuj.php domena
# The e-mail templates were generated during the build and contain its domain in image addresses
runuser -g www-data -u www-data -- find mails modules themes -path '*mails*' -name '*.html' \
    -exec sed -i "s|https://localhost/|https://$PS_DOMAIN/|g" {} +
exec apache2-foreground
