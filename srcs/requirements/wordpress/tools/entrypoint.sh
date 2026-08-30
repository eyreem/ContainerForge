#!/bin/bash
set -e

mkdir -p /run/php

until mysqladmin ping -h mariadb -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" --silent; do
    echo "Waiting for MariaDB..."
    sleep 3
done

if [ ! -f /var/www/html/wp-config.php ]; then

    # Download WordPress core files into /var/www/html.
    wp core download --allow-root \
        --path='/var/www/html'

    # Create wp-config.php with MariaDB connection information.
    wp config create --allow-root \
        --dbname="$MYSQL_DATABASE" \
        --dbuser="$MYSQL_USER" \
        --dbpass="$MYSQL_PASSWORD" \
        --dbhost="mariadb:3306" \
        --path='/var/www/html'

    # Initialize WordPress and create the administrator account.
    wp core install --allow-root \
        --url="$DOMAIN_NAME" \
        --title="$SITE_TITLE" \
        --admin_user="$ADMIN_USER" \
        --admin_password="$ADMIN_PASSWORD" \
        --admin_email="$ADMIN_EMAIL" \
        --path='/var/www/html'

    # Create the second WordPress user.
    wp user create "$WP_USER" "$WP_USER_EMAIL" --allow-root \
        --role=author \
        --user_pass="$WP_USER_PASSWORD" \
        --path='/var/www/html'
    # 1. Configurer Redis Host f wp-config.php
    wp config set WP_REDIS_HOST redis --allow-root --path='/var/www/html'
    wp config set WP_REDIS_PORT 6379 --raw --allow-root --path='/var/www/html'

    # 2. Installi o activi l-plugin dial redis cache
    wp plugin install redis-cache --activate --allow-root --path='/var/www/html'

    # 3. Ch3el l-object cache
    wp redis enable --allow-root --path='/var/www/html'
fi
CUSTOM_UID=1500

if [ "$(id -u www-data)" != "$CUSTOM_UID" ]; then
    usermod -u "$CUSTOM_UID" www-data
fi

chown -R www-data:www-data /var/www/html

exec php-fpm8.2 -F