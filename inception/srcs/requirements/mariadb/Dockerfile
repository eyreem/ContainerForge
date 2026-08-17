FROM debian:bookworm

# The mariadb-server postinst auto-initializes /var/lib/mysql at build time;
# that must be wiped so Docker doesn't seed the (empty) volume with it,
# which would bypass entrypoint.sh's own first-run initialization.
RUN apt-get update && apt-get install -y --no-install-recommends mariadb-server && \
    rm -rf /var/lib/apt/lists/* && \
    rm -rf /var/lib/mysql/*

COPY conf/50-server.cnf /etc/mysql/mariadb.conf.d/50-server.cnf
COPY tools/entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh

EXPOSE 3306

ENTRYPOINT ["/entrypoint.sh"]