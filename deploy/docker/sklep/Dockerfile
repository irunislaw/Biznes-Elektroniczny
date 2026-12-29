# Shop image for the cluster (docs/adr/0004-obraz-sklepu.md). Build from the repository root:
#   docker build --platform linux/amd64 -f deploy/docker/sklep/Dockerfile -t <tag> .

# Stage 1: install and configure the shop on a temporary database.
FROM prestashop/prestashop:8.2.8-8.1-apache@sha256:9d179854aa20573de44c03f22a0dad580d898e9b86e1dd5f05ac2eae2c6bb66b AS build
RUN apt-get update \
    && apt-get install -y --no-install-recommends mariadb-server \
    && rm -rf /var/lib/apt/lists/*
COPY deploy/config /opt/prestashop-config
COPY deploy/dane /opt/dane
COPY shop /opt/shop
COPY deploy/docker/sklep/build.sh deploy/docker/sklep/configure.sh /opt/
RUN bash /opt/build.sh

# Stage 2: PHP and Apache without compilers. The same PHP version as in stage 1, so the compiled
# extensions can be copied.
FROM php:8.1.34-apache-bookworm@sha256:a935f4a5717427519337269d5d1c89968cc27ab84d1c8d5d7b5363672d800cd5 AS runtime
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        libfreetype6 libicu72 libjpeg62-turbo libpng16-16 libwebp7 libzip4 \
        mariadb-client \
    && apt-get purge -y --auto-remove $PHPIZE_DEPS \
    && rm -rf /var/lib/apt/lists/* \
    && a2enmod rewrite headers
COPY --from=build /usr/local/lib/php/extensions /usr/local/lib/php/extensions
COPY --from=build /usr/local/etc/php /usr/local/etc/php

# Final image. Copying into an empty image leaves out the files deleted in stage 2 (compilers),
# but also the settings of the PHP image, so they are repeated here.
FROM scratch
LABEL org.opencontainers.image.source=https://github.com/irunislaw/Biznes-Elektroniczny
COPY --from=runtime / /
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    PHP_INI_DIR=/usr/local/etc/php \
    APACHE_CONFDIR=/etc/apache2 \
    APACHE_ENVVARS=/etc/apache2/envvars
WORKDIR /var/www/html
EXPOSE 80
STOPSIGNAL SIGWINCH
ENTRYPOINT ["docker-php-entrypoint"]
COPY --from=build --chown=www-data:www-data /var/www/html /var/www/html
COPY deploy/apache/forwarded-https.conf /etc/apache2/conf-enabled/forwarded-https.conf
COPY deploy/docker/sklep/mpm-prefork.conf /etc/apache2/mods-available/mpm_prefork.conf
COPY deploy/config /opt/prestashop-config
COPY deploy/dane /opt/dane
COPY deploy/docker/sklep/start.sh deploy/docker/sklep/parameters.php deploy/docker/sklep/init.php \
    deploy/docker/sklep/configure.sh /opt/start/
COPY --from=build /opt/config-version /opt/start/config-version
COPY --chown=www-data:www-data deploy/docker/sklep/zdrowie.php /var/www/html/zdrowie.php
CMD ["bash", "/opt/start/start.sh"]
