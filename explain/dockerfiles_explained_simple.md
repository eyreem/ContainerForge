# The 3 Dockerfiles, Explained Line by Line (Simple English)

This project builds three containers: **MariaDB** (database), **NGINX** (web
server), and **WordPress** (PHP app). Each one has its own `Dockerfile` under
`srcs/requirements/<service>/Dockerfile`. This document walks through every
line of all three, in plain language.

---

## First, a mini Docker vocabulary

A `Dockerfile` is a recipe. Docker reads it top to bottom and builds an image
step by step. A few instructions show up in all three files:

| Instruction | What it means, in plain words |
|---|---|
| `FROM` | "Start from this base image." Every container here starts from plain Debian Linux. |
| `RUN` | "Execute this shell command while building the image" (installing software, creating folders, etc). Its result gets baked into the image. |
| `COPY` | "Take a file from my computer (the build context) and place it inside the image." |
| `WORKDIR` | "From now on, treat this folder as the current directory" for the rest of the file. |
| `EXPOSE` | Documentation only — "this container is meant to listen on this port." It does **not** actually open the port to the outside world; that's done in `docker-compose.yml`. |
| `ENTRYPOINT` | "This is the command that always runs when the container starts." It's the container's main job. |
| `CMD` | Similar to `ENTRYPOINT`, but easier to override when starting the container. |

---

## 1. MariaDB — [srcs/requirements/mariadb/Dockerfile](srcs/requirements/mariadb/Dockerfile)

```dockerfile
FROM debian:bookworm

RUN apt-get update && apt-get install -y --no-install-recommends mariadb-server && \
    rm -rf /var/lib/apt/lists/* && \
    rm -rf /var/lib/mysql/*

COPY conf/50-server.cnf /etc/mysql/mariadb.conf.d/50-server.cnf
COPY tools/entrypoint.sh /entrypoint.sh

RUN chmod +x /entrypoint.sh

EXPOSE 3306

ENTRYPOINT ["/entrypoint.sh"]
```

**What this container is:** just a database server, nothing else.

- **`FROM debian:bookworm`**
  Start from a clean, minimal Debian Linux 12 ("bookworm") image. This is the
  floor everything else is built on.

- **`RUN apt-get update && apt-get install -y --no-install-recommends mariadb-server && \`**
  Three things chained with `&&` (meaning "run the next one only if this one
  succeeded"):
  1. `apt-get update` — refresh Debian's list of available software packages.
  2. `apt-get install -y --no-install-recommends mariadb-server` — install the
     MariaDB database server. `-y` auto-answers "yes" to install prompts.
     `--no-install-recommends` skips optional extra packages, keeping the
     image smaller.
  3. (continues on the next lines below, joined by the `\` line-break)

- **`rm -rf /var/lib/apt/lists/*`**
  Delete the package-list files `apt-get update` downloaded. They did their
  job; keeping them around just wastes space in the final image.

- **`rm -rf /var/lib/mysql/*`**
  When MariaDB is installed, Debian automatically creates a starter database
  in `/var/lib/mysql`. This line wipes it clean. Why? Because in this
  project, `/var/lib/mysql` will later be a Docker **volume** (persistent
  storage from the host machine), and the container's own `entrypoint.sh`
  script — not the package installer — is responsible for setting it up the
  first time the container runs. Leaving the installer's version there could
  quietly confuse that first-run setup.

- **`COPY conf/50-server.cnf /etc/mysql/mariadb.conf.d/50-server.cnf`**
  Copy a custom configuration file into the image, replacing MariaDB's
  default settings file. This is where things like "accept connections from
  other containers, not just from inside this one" get configured.

- **`COPY tools/entrypoint.sh /entrypoint.sh`**
  Copy the custom startup script into the image, placing it at the root
  (`/entrypoint.sh`).

- **`RUN chmod +x /entrypoint.sh`**
  Mark that script as executable — without this, Docker wouldn't be allowed
  to run it.

- **`EXPOSE 3306`**
  Documentation: "this container listens on port 3306," MariaDB's standard
  port.

- **`ENTRYPOINT ["/entrypoint.sh"]`**
  When the container starts, always run this script. It's written as a JSON
  array (`["/entrypoint.sh"]`) rather than plain text, which is Docker's
  recommended, more predictable way of writing it.

---

## 2. NGINX — [srcs/requirements/nginx/Dockerfile](srcs/requirements/nginx/Dockerfile)

```dockerfile
FROM debian:bookworm

RUN apt-get update && apt-get install -y --no-install-recommends \
    nginx openssl && \
    rm -rf /var/lib/apt/lists/*

RUN mkdir -p /etc/nginx/ssl && \
    openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout /etc/nginx/ssl/inception.key \
    -out /etc/nginx/ssl/inception.crt \
    -subj "/C=MA/ST=Casablanca/L=Casablanca/O=42/OU=42/CN=mery.42.fr"

COPY conf/nginx.conf /etc/nginx/nginx.conf

EXPOSE 443

CMD ["nginx", "-g", "daemon off;"]
```

**What this container is:** the web server. It's the only container exposed
to the outside world, and it speaks HTTPS.

- **`FROM debian:bookworm`**
  Same Debian base as the other containers.

- **`RUN apt-get update && apt-get install -y --no-install-recommends \`**
  Refresh the package list, then install:
  - **`nginx`** — the actual web server software.
  - **`openssl`** — a toolkit for creating and managing encryption
    certificates (needed for HTTPS).

- **`rm -rf /var/lib/apt/lists/*`**
  Same cleanup as in the MariaDB file — delete the downloaded package lists
  to keep the image smaller.

- **`RUN mkdir -p /etc/nginx/ssl && \`**
  Create a folder to hold the HTTPS certificate files. (`-p` means "don't
  error if it already exists, and create parent folders if needed.")

- **`openssl req -x509 -nodes -days 365 -newkey rsa:2048 \`**
  Generate a brand-new, self-signed HTTPS certificate, right there during the
  build. Breaking down the flags:
  - **`req -x509`** — instead of creating a certificate *request* (which
    would need to be sent to an official Certificate Authority), create a
    finished, **self-signed** certificate directly. That's fine for this
    project since it isn't a public production site.
  - **`-nodes`** — "no DES," meaning don't encrypt the private key with a
    passphrase. This lets NGINX read the key automatically when it starts,
    without a human typing a password.
  - **`-days 365`** — the certificate stays valid for one year.
  - **`-newkey rsa:2048`** — while generating the certificate, also generate
    a new 2048-bit RSA private key to go with it.

- **`-keyout /etc/nginx/ssl/inception.key`**
  Save the new private key to this file. This is the secret half — it must
  stay on the server.

- **`-out /etc/nginx/ssl/inception.crt`**
  Save the certificate itself to this file. This is the public half, handed
  to anyone who connects.

- **`-subj "/C=MA/ST=Casablanca/L=Casablanca/O=42/OU=42/CN=mery.42.fr"`**
  Normally `openssl req` asks you interactive questions (country, state,
  city, etc.). `-subj` supplies all the answers up front so the build doesn't
  hang waiting for input:
  - `C=MA` — Country: Morocco.
  - `ST=Casablanca` — State/region.
  - `L=Casablanca` — Locality/city.
  - `O=42` / `OU=42` — Organization / organizational unit: 42 (the school).
  - `CN=mery.42.fr` — **Common Name**: the domain name this certificate is
    valid for. Browsers check that the URL you visit matches this name.

- **`COPY conf/nginx.conf /etc/nginx/nginx.conf`**
  Replace NGINX's default configuration with a custom one — this is where
  the domain name, the SSL certificate paths, and the rule "send `.php`
  requests over to the WordPress container" all live.

- **`EXPOSE 443`**
  Documentation: this container listens on port 443, the standard HTTPS
  port.

- **`CMD ["nginx", "-g", "daemon off;"]`**
  The command that runs when the container starts: launch `nginx`, with the
  option `-g "daemon off;"`, which tells it to run in the **foreground**
  instead of its normal habit of forking into a background process. Docker
  containers stay alive only as long as their main process is running in the
  foreground, so this keeps the container from exiting immediately after
  starting.
  Note this uses `CMD`, not `ENTRYPOINT` — functionally similar here, but
  `CMD` can be overridden more easily if someone runs the container with a
  different command.

---

## 3. WordPress — [srcs/requirements/wordpress/Dockerfile](srcs/requirements/wordpress/Dockerfile)

```dockerfile
FROM debian:bookworm

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    wget \
    mariadb-client \
    php8.2-fpm \
    php8.2-mysqli \
    php8.2-curl \
    php8.2-gd \
    php8.2-mbstring \
    php8.2-xml \
    php8.2-soap \
    php8.2-intl \
    php8.2-zip \
    && rm -rf /var/lib/apt/lists/*

RUN wget -q https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar \
    && chmod +x wp-cli.phar \
    && mv wp-cli.phar /usr/local/bin/wp

WORKDIR /var/www/html

RUN wget -q https://wordpress.org/latest.tar.gz \
    && tar -xzf latest.tar.gz --strip-components=1 \
    && rm latest.tar.gz

COPY conf/www.conf /etc/php/8.2/fpm/pool.d/www.conf

COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 9000

ENTRYPOINT ["/entrypoint.sh"]
```

**What this container is:** it doesn't run a web server itself. It runs
**PHP-FPM**, a process that executes WordPress's PHP code whenever NGINX
forwards it a request.

- **`FROM debian:bookworm`**
  Same Debian base as the other two containers.

- **`RUN apt-get update && apt-get install -y --no-install-recommends \`**
  Refresh package lists, then install a whole list of packages (explained
  one by one below), then...

- **`&& rm -rf /var/lib/apt/lists/*`**
  ...clean up the downloaded package lists, same as before.

  The installed packages are:
  - **`ca-certificates`** — a bundle of trusted root certificates, so tools
    like `wget` can verify that HTTPS websites (like wordpress.org) are
    genuine when downloading from them.
  - **`wget`** — a command-line tool for downloading files from the internet.
  - **`mariadb-client`** — the command-line client for talking to a MariaDB
    server. Used by the entrypoint script to connect to the database
    container and set things up.
  - **`php8.2-fpm`** — **PHP FastCGI Process Manager**. This is the actual
    engine that runs WordPress's PHP code. It's the star of this container.
  - **`php8.2-mysqli`** — a PHP extension that lets PHP code talk to
    MySQL/MariaDB databases. Required for WordPress to store/read posts,
    users, settings, etc.
  - **`php8.2-curl`** — a PHP extension for making outgoing HTTP requests.
    WordPress uses this for things like checking for plugin updates.
  - **`php8.2-gd`** — a PHP extension for creating/editing images, used for
    generating thumbnail sizes of uploaded pictures.
  - **`php8.2-mbstring`** — handles "multi-byte" text correctly (accented
    letters, non-Latin alphabets, emoji) instead of corrupting them.
  - **`php8.2-xml`** — lets PHP read and write XML, used for things like RSS
    feeds and importing/exporting site content.
  - **`php8.2-soap`** — support for the SOAP protocol, used by some
    WordPress remote-connection features (e.g. some XML-RPC/related tools).
  - **`php8.2-intl`** — internationalization support: correct date formats,
    number formats, and language handling for different locales.
  - **`php8.2-zip`** — lets PHP open and create `.zip` files, which is how
    WordPress installs plugins and themes uploaded as zip archives.

- **`RUN wget -q https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar \`**
  Silently (`-q` = quiet) download **WP-CLI**, the official command-line tool
  for managing WordPress. It lets the entrypoint script install and
  configure WordPress (create the site, set the admin account, activate
  plugins) via commands instead of needing someone to click through the
  WordPress web install wizard in a browser.

- **`&& chmod +x wp-cli.phar`**
  Make the downloaded file executable.

- **`&& mv wp-cli.phar /usr/local/bin/wp`**
  Move and rename it into `/usr/local/bin/wp`, a folder that's already on
  the system `PATH`. After this, typing `wp` anywhere in the container runs
  WP-CLI.

- **`WORKDIR /var/www/html`**
  From this point on, treat `/var/www/html` as the current folder for any
  following instructions. This is the standard folder NGINX/PHP-FPM serve
  website files from.

- **`RUN wget -q https://wordpress.org/latest.tar.gz \`**
  Download the latest official WordPress release as a compressed archive.

- **`&& tar -xzf latest.tar.gz --strip-components=1 \`**
  Extract it. `-x` extract, `-z` the archive is gzip-compressed, `-f`
  the following argument is the filename. `--strip-components=1` drops the
  first folder level inside the archive — WordPress's tarball normally
  extracts into a `wordpress/` subfolder, and this flag makes the files land
  directly in `/var/www/html` instead of `/var/www/html/wordpress/`.

- **`&& rm latest.tar.gz`**
  Delete the downloaded archive — it's already unpacked, no longer needed,
  and would just take up space.

- **`COPY conf/www.conf /etc/php/8.2/fpm/pool.d/www.conf`**
  Replace PHP-FPM's default pool configuration with a custom one. This
  controls things like which network address/port PHP-FPM listens on (so
  NGINX can reach it) and which system user runs the PHP processes.

- **`COPY tools/entrypoint.sh /entrypoint.sh`**
  Copy in the custom startup script, same pattern as the other two
  containers.

- **`RUN chmod +x /entrypoint.sh`**
  Make it executable.

- **`EXPOSE 9000`**
  Documentation: this container listens on port 9000 — the standard port for
  the FastCGI protocol that PHP-FPM speaks, and that NGINX forwards `.php`
  requests to.

- **`ENTRYPOINT ["/entrypoint.sh"]`**
  Run this script as the container's main process on startup.

---

## The pattern across all three

Once you see one, you see the shape of all three:

1. Start from the same plain Debian base (`FROM debian:bookworm`) — no
   pre-made "official" images, since the project requires building each
   service from a minimal base yourself.
2. `RUN apt-get update && apt-get install ... && rm -rf /var/lib/apt/lists/*`
   — install only what's needed, then clean up in the *same* `RUN` step
   (doing it in a separate step wouldn't actually shrink the image, since
   Docker layers are additive).
3. `COPY` in one or more custom config files, overriding Debian's defaults
   with settings written for this project.
4. `COPY` in `entrypoint.sh` and `chmod +x` it — this script does the actual
   runtime setup work (creating databases, users, WordPress config) each
   time the container starts, since that can't happen at build time.
5. `EXPOSE` the service's port, for documentation.
6. `ENTRYPOINT`/`CMD` — the one long-running process that keeps the
   container alive.

The `entrypoint.sh` scripts themselves aren't part of this document — they
run at container *start* time, not build time, so they're a separate story
from the `Dockerfile`s.
