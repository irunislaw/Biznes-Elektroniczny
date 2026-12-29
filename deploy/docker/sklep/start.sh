#!/bin/bash
# Container start: parameters.php, data and domain with .htaccess (init.php), Apache.
# The dump is loaded only into an empty database. The installer never runs. An error stops the container.
set -euo pipefail

cd /var/www/html
php /opt/start/init.php
# The e-mail templates were generated during the build and contain its domain in image addresses
runuser -g www-data -u www-data -- find mails modules themes -path '*mails*' -name '*.html' \
    -exec sed -i "s|https://localhost/|https://$PS_DOMAIN/|g" {} +
exec apache2-foreground
