# 1. Base Image: Debian Bookworm (v12) li standard f ga3 les services d Inception
FROM debian:bookworm

# 2. Repertoire de travail: kay-kriyi /var/www/html automatiquement ila makanch o kay-dkhol lih
WORKDIR /var/www/html

# 3. Installation d les dépendances o telechargement d Adminer f layer wa7ed (Optimization d cache o size):
#    - apt-get update: Bach y-chargi l-list d les packages jdad
#    - --no-install-recommends: Bach may-telechargich packages zaydine li mam7tajinch
#    - php8.2-cli: Bach n-lanci l-serveur web intégré dial PHP (php -S)
#    - php8.2-mysqli: L-driver li kikhlli PHP / Adminer y-connecta m3a MariaDB
#    - wget & ca-certificates: Bach n-telechargiw adminer script b HTTPS bla machakil d SSL
#    - rm -rf /var/lib/apt/lists/*: Bach n-mes7o l-cache dial apt o nsghro l-image
RUN apt-get update && apt-get install -y --no-install-recommends \
    php8.2-cli \
    php8.2-mysqli \
    wget \
    ca-certificates \
    && wget -q https://www.adminer.org/latest.php -O index.php \
    && rm -rf /var/lib/apt/lists/*

# 4. Port Documentation: Kay-3lem Docker bli had l-container kikhdem f port 8080
EXPOSE 8080

# 5. Entrypoint/Command: Kay-lanci l-built-in development server dial PHP
#    - "-S", "0.0.0.0:8080": Kay-khelli l-serveur y-accepti l-connexions mn ga3 les IPs f l-port 8080
#    - "-t", "/var/www/html": Kay-7ded root folder dial les fichiers web
CMD ["php", "-S", "0.0.0.0:8080", "-t", "/var/www/html"]