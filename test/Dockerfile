FROM debian:bookworm

RUN apt-get update && apt-get install -y mariadb-server

RUN sed -i 's/bind-address\s*=\s*127\.0\.0\.1/bind-address = 0.0.0.0/' /etc/mysql/mariadb.conf.d/50-server.cnf

CMD [ "cat", "/etc/mysql/mariadb.conf.d/50-server.cnf" ] 