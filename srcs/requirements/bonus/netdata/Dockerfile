FROM debian:bookworm

RUN apt update -y && apt install -y wget curl bash

RUN wget -O /tmp/netdata.sh https://get.netdata.cloud/kickstart.sh && \
    sh /tmp/netdata.sh

EXPOSE 19999

CMD [ "/usr/sbin/netdata", "-D", "-s", "/host", "-p", "19999" ]
