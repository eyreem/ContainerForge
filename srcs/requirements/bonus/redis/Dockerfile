FROM debian:bookworm

RUN apt-get update && apt-get install -y --no-install-recommends \
    redis-server \
    && rm -rf /var/lib/apt/lists/*

COPY conf/redis.conf /etc/redis/redis.conf

EXPOSE 6379

# --daemonize no: darori bach yb9a f foreground o container yb9a alive
CMD ["redis-server", "/etc/redis/redis.conf", "--daemonize", "no"]