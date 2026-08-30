#!/bin/bash
set -e

mkdir -p /var/run/vsftpd/empty

CUSTOM_UID=1500
if ! id ftpuser >/dev/null 2>&1; then
    useradd --uid "$CUSTOM_UID" --home-dir /var/www/html --shell /bin/bash ftpuser
    echo "ftpuser:${FTP_PASSWORD}" | chpasswd
fi

exec vsftpd /etc/vsftpd.conf