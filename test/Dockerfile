FROM debian:bookworm

RUN apt-get update && apt-get install -y mariadb-server

CMD [ "cat", "/etc/mysql/mariadb.conf.d/50-server.cnf" ] 