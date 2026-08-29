FROM debian:bookworm

RUN apt-get install redis-server

COPY conf/redis.conf /etc/redis/redis.conf

EXPOSE 6379 

ENTRYPOINT [ "redis-server", "/etc/redis/redis.conf" ]