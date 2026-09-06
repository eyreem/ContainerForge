FROM debian:bookworm

RUN apt-get update && apt-get install -y ca-certificates \
    php8.2-redis \
    wget \
    unzip \
    mariadb-client \
    php8.2-fpm \
    php8.2-mysqli \
    php8.2-curl \
    php8.2-gd \
    php8.2-mbstring \
    php8.2-xml \
    php8.2-soap \
    php8.2-intl \
    php8.2-zip 


RUN wget -q https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar \
    && chmod +x wp-cli.phar \
    && mv wp-cli.phar /usr/local/bin/wp

RUN mkdir -p /usr/src/wordpress \
    && wget -q https://wordpress.org/latest.tar.gz \
    && tar -xzf latest.tar.gz --strip-components=1 -C /usr/src/wordpress \
    && rm latest.tar.gz

RUN mkdir -p /usr/src/redis-cache \
    && wget -q https://downloads.wordpress.org/plugin/redis-cache.2.8.0.zip \
    -O /tmp/redis-cache.zip \
    && unzip -q /tmp/redis-cache.zip -d /usr/src/redis-cache \
    && rm /tmp/redis-cache.zip

RUN sed -i 's|^listen = .*|listen = 0.0.0.0:9000|' \
    /etc/php/8.2/fpm/pool.d/www.conf

COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

WORKDIR /var/www/html

ENTRYPOINT ["/entrypoint.sh"]