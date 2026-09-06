FROM debian:bookworm

RUN apt-get update && apt-get install -y nginx 


COPY html/ /var/www/html/

RUN rm -f /etc/nginx/sites-enabled/default

COPY nginx.conf /etc/nginx/conf.d/default.conf

CMD ["nginx", "-g", "daemon off;"]