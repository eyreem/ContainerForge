#!/bin/bash
set -e

mkdir -p /run/php

until mysqladmin ping -h mariadb -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" --silent; do
    echo "Waiting for MariaDB..."
    sleep 3
done

if [ ! -f /var/www/html/wp-config.php ]; then

    cp -a /usr/src/wordpress/. /var/www/html/

    wp config create --allow-root \
        --dbname="$MYSQL_DATABASE" \
        --dbuser="$MYSQL_USER" \
        --dbpass="$MYSQL_PASSWORD" \
        --dbhost="mariadb:3306" \
        --path='/var/www/html'

    wp core install --allow-root \
        --url="$DOMAIN_NAME" \
        --title="$SITE_TITLE" \
        --admin_user="$ADMIN_USER" \
        --admin_password="$ADMIN_PASSWORD" \
        --admin_email="$ADMIN_EMAIL" \
        --path='/var/www/html'

    wp user create "$WP_USER" "$WP_USER_EMAIL" \
        --allow-root \
        --role=author \
        --user_pass="$WP_USER_PASSWORD" \
        --path='/var/www/html'

    mkdir -p /var/www/html/wp-content/plugins
    cp -a /usr/src/redis-cache/redis-cache \
        /var/www/html/wp-content/plugins/

    wp config set WP_REDIS_HOST redis \
        --allow-root \
        --path='/var/www/html'

    wp config set WP_REDIS_PORT 6379 \
        --raw \
        --allow-root \
        --path='/var/www/html'

    wp plugin activate redis-cache \
        --allow-root \
        --path='/var/www/html'

    wp redis enable \
        --allow-root \
        --path='/var/www/html'
fi

CUSTOM_UID=1500

if [ "$(id -u www-data)" != "$CUSTOM_UID" ]; then
    usermod -u "$CUSTOM_UID" www-data
fi

chown -R www-data:www-data /var/www/html

exec php-fpm8.2 -F