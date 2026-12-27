#!/bin/bash
# Container start: parameters.php, domain with .htaccess, Apache.
# It never loads the dump and never runs the installer. An error stops the container.
set -euo pipefail

cd /var/www/html
php /opt/start/parameters.php
runuser -g www-data -u www-data -- php /opt/dane/dopasuj.php domena
exec apache2-foreground
