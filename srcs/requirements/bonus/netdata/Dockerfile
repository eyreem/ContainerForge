FROM debian:bookworm

RUN apt-get update && apt-get install -y --no-install-recommends \
    netdata \
    && rm -rf /var/lib/apt/lists/*

RUN sed -i 's/bind socket to IP = 127.0.0.1/bind socket to IP = 0.0.0.0/' \
    /etc/netdata/netdata.conf

EXPOSE 19999

CMD ["netdata", "-D"]