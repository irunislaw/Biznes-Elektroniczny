#!/bin/bash
# Runs only while the image is built: installs the shop on a temporary MariaDB, loads the data dump
# and applies deploy/config/, in the same order as make init (deploy/scripts/init.sh).
# Only /var/www/html goes to the final image. The database and its passwords are left behind.
set -euo pipefail

cd /var/www/html
ADMIN_DIR=admin-panel
DB_PASSWORD=$(openssl rand -hex 16)
ADMIN_PASSWORD=$(openssl rand -hex 16)

echo "== Temporary database"
install -d -o mysql -g mysql /run/mysqld
mariadbd --user=mysql --bind-address=127.0.0.1 &
db_pid=$!
for _ in $(seq 60); do
    mariadb-admin ping --silent 2>/dev/null && break
    sleep 1
done
mariadb -e "CREATE DATABASE prestashop; GRANT ALL ON prestashop.* TO prestashop@127.0.0.1 IDENTIFIED BY '$DB_PASSWORD'"

echo "== Installer"
mv admin "$ADMIN_DIR"
runuser -g www-data -u www-data -- php -d memory_limit=-1 install/index_cli.php \
    --domain=localhost --db_server=127.0.0.1:3306 --db_name=prestashop --db_user=prestashop \
    --db_password="$DB_PASSWORD" --prefix=ps_ --firstname=Admin --lastname=Sklepu \
    --password="$ADMIN_PASSWORD" --email=admin@example.com --language=pl --country=pl \
    --all_languages=0 --newsletter=0 --send_email=0 --ssl=1
# The installer can fail and still exit with 0
test -f app/config/parameters.php
rm -rf install

echo "== Modules, theme and data dump"
cp -r /opt/shop/modules/. modules/
cp -r /opt/shop/themes/. themes/
bash /opt/prestashop-config/modul-ga4.sh
gunzip -c /opt/dane/sklep.sql.gz | mariadb prestashop
PS_DOMAIN=localhost PS_ENABLE_SSL=1 php /opt/dane/dopasuj.php domena

echo "== Configuration"
bash /opt/configure.sh
php /opt/prestashop-config/analityka.php
# init.php runs the configuration on an existing database only when this version changes
find /opt/prestashop-config /opt/shop/modules /opt/configure.sh -type f -print0 | sort -z \
    | xargs -0 sha256sum | sha256sum | cut -d' ' -f1 > /opt/config-version

echo "== Polish e-mail templates"
php bin/console prestashop:mail:generate modern pl-PL "$PWD/mails" "$PWD/modules" --overwrite=1
mkdir -p themes/classic/mails
php bin/console prestashop:mail:generate modern pl-PL "$PWD/themes/classic/mails" "$PWD/themes/classic/modules" --overwrite=1

mariadb-admin shutdown
wait "$db_pid"

echo "== Cleanup"
# start.sh creates parameters.php and .htaccess on every start
rm -f app/config/parameters.php .htaccess
rm -rf var/cache/* var/logs/* var/sessions/*
# Demo product photos, demo brand logos and panel thumbnails. Real photos come from a volume.
find img/p -mindepth 1 -maxdepth 1 -name '[0-9]' -exec rm -rf {} +
find img/m -maxdepth 1 -type f -name '[0-9]*' -delete
find img/tmp -name '*.jpg' -delete
