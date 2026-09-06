FROM debian:bookworm

WORKDIR /var/www/html

RUN apt-get update && apt-get install -y php8.2-cli \
    php8.2-mysqli \
    wget \
    ca-certificates \
    && wget -q https://www.adminer.org/latest.php -O index.php 

CMD ["php", "-S", "0.0.0.0:8080", "-t", "/var/www/html"]