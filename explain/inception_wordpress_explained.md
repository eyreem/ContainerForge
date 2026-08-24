# Inception — WordPress / php-fpm Container: Complete Explanation

This document explains, from the ground up:

1. what WordPress actually **is** as a website,
2. what CGI, FastCGI and **php-fpm** are and why they exist,
3. what it means to turn WordPress into a **container**,
4. every word of the `Dockerfile`, the `entrypoint.sh` and `www.conf`,
5. **when** each part runs (build time vs. run time vs. first boot vs. every boot),
6. how this container relates to NGINX and MariaDB.

---

## Table of Contents

1. [What is a WordPress website](#1-what-is-a-wordpress-website)
2. [The two halves of WordPress: files and database](#2-the-two-halves-of-wordpress-files-and-database)
3. [CGI → FastCGI → php-fpm](#3-cgi--fastcgi--php-fpm)
4. [What Inception requires and what goes inside this container](#4-what-inception-requires-and-what-goes-inside-this-container)
5. [Dockerfile explained word by word](#5-dockerfile-explained-word-by-word)
6. [entrypoint.sh explained word by word, and when it runs](#6-entrypointsh-explained-word-by-word)
7. [www.conf explained word by word](#7-wwwconf-explained-word-by-word)
8. [Full timeline: first boot vs. every later boot](#8-full-timeline)
9. [Relationships with NGINX and MariaDB](#9-relationships-with-nginx-and-mariadb)
10. [Pitfalls and defense questions](#10-pitfalls-and-defense-questions)

---

## 1. What is a WordPress website

**WordPress is a CMS (Content Management System) written in PHP that stores its content in a
MySQL/MariaDB database.** It powers roughly 40% of the web.

The critical thing to understand for this project: **a WordPress page does not exist as a file
on disk.** There is no `about-us.html` anywhere. Instead:

- Every request enters through **one single PHP file: `index.php`** (the *front controller*).
- `index.php` boots the WordPress core, which reads the requested URL, runs a **database
  query** to find the matching post/page, loads a **theme** (a set of PHP templates), and
  **assembles HTML in memory**.
- That HTML string is handed back to the web server, which sends it to the browser.

So WordPress is a **program that generates HTML on every request**, not a folder of documents.
This is exactly why:

- NGINX alone is not enough — something must **execute PHP** → php-fpm.
- The site is useless without a database → MariaDB.
- The three-container architecture of Inception is not arbitrary; it mirrors the three real
  responsibilities: **serve/encrypt (NGINX)**, **execute (php-fpm)**, **store (MariaDB)**.

### What you get in a WordPress installation

```
/var/www/html/
├── index.php            ← the front controller; every dynamic request lands here
├── wp-config.php        ← NOT shipped; YOU create it. DB credentials + salts + settings
├── wp-load.php          ← bootstraps the whole core
├── wp-settings.php      ← loads core, plugins, theme, fires the hook system
├── wp-login.php         ← login form
├── xmlrpc.php           ← legacy remote API (often disabled for security)
├── wp-admin/            ← the entire admin dashboard (PHP application)
├── wp-includes/         ← the core library: classes, functions, the famous hook system
└── wp-content/          ← THE ONLY DIRECTORY YOU ARE MEANT TO MODIFY
    ├── themes/          ← presentation templates (twentytwentyfour, etc.)
    ├── plugins/         ← added functionality
    └── uploads/         ← media you upload from the dashboard (needs write permission!)
```

`wp-config.php` deserves special attention: it is the **only file that is not part of the
official tarball**. WordPress ships `wp-config-sample.php`; you must produce the real one.
Normally you do it through the graphical "famous five-minute install" in a browser. **In
Inception that is not acceptable** — the subject requires the installation to be automatic and
reproducible, so we generate it from the command line with **WP-CLI** inside the entrypoint.

---

## 2. The two halves of WordPress: files and database

| Half | Contains | Lives in Inception in |
|---|---|---|
| **The files** | core PHP, themes, plugins, uploaded media, `wp-config.php` | the `wordpress-data` volume mounted at `/var/www/html`, **shared with NGINX** |
| **The database** | posts, pages, comments, users + hashed passwords, all settings (`wp_options`), site URL | the MariaDB container, in the `mariadb-data` volume |

Both must be **persistent**. If the files were only in the container's writable layer, every
`docker compose down` would delete uploaded images and installed plugins. If the database were
not on a volume, every restart would give you an empty site. That is precisely why the subject
mandates two volumes.

An important consequence: **the container is disposable, the volumes are not.** Your entrypoint
must therefore be **idempotent** — safe to run again on an already-installed site. That is what
the `if [ ! -f wp-config.php ]` test does.

---

## 3. CGI → FastCGI → php-fpm

This is the concept the evaluator most often asks about, so here is the full story.

### The problem

A web server like NGINX knows how to do two things: read a file from disk and send bytes over a
socket. It has **no idea how to run a PHP program**. Something else must execute the code and
hand back the output. The interface between "web server" and "program that generates a page"
has evolved through three generations.

### Generation 1 — CGI (Common Gateway Interface, 1993)

The server, for **every single request**, does:

1. `fork()` + `exec()` a brand-new process (e.g. `/usr/bin/php`),
2. pass the request data through **environment variables** (`REQUEST_METHOD`, `QUERY_STRING`,
   `SCRIPT_FILENAME`, …) and the request body on **stdin**,
3. read the generated page from the process's **stdout**,
4. the process **exits**.

It works, it is beautifully simple, and it is **catastrophically slow**: a new process, a new
PHP interpreter, a new parse of all the WordPress source, a new database connection — for every
image, every click. Under load the machine dies.

### Generation 2 — FastCGI (1996)

Same *idea*, same environment variables, but:

- The interpreter processes are **started once and stay alive** (persistent workers).
- Instead of env vars + stdin/stdout, the server talks to them over a **socket** (TCP or Unix
  domain) using a **binary protocol**: the request is chopped into typed **records**
  (`BEGIN_REQUEST`, `PARAMS`, `STDIN`, `STDOUT`, `END_REQUEST`), each with a request ID so a
  single connection can multiplex several requests.
- The CGI environment variables are still there — they simply travel as `PARAMS` key/value
  records instead of as real env vars.

This is why in `nginx.conf` you write `include fastcgi_params;` and
`fastcgi_param SCRIPT_FILENAME ...`: you are filling in the exact same variables CGI invented in
1993, just delivered over a socket.

**FastCGI is a protocol, not a program.** NGINX speaks it as a *client*.

### Generation 3 — php-fpm (FastCGI Process Manager)

php-fpm is the **server side** of that protocol for PHP, and the modern standard. It is a
**process manager**:

- A **master process** starts, reads `php-fpm.conf` + the pool files in `pool.d/`, binds the
  listening socket (port 9000 here), and never handles a request itself.
- It forks **worker (child) processes**. Each worker has PHP fully loaded in memory.
- A worker accepts one request at a time: it receives the FastCGI records, sets up `$_SERVER`,
  `$_GET`, `$_POST` from them, executes the script named by `SCRIPT_FILENAME`, streams the
  output back as `STDOUT` records, then **resets and waits for the next request** — no process
  creation, no re-initialisation.
- The master **dynamically scales** the number of workers up and down according to load
  (`pm = dynamic`, see §7), restarts crashed workers, handles graceful reloads on `SIGUSR2`,
  and can log slow requests.

So the division of labour in Inception is exact:

```
NGINX          = FastCGI client  (speaks the protocol, does not execute PHP)
php-fpm master = FastCGI server + process manager (does not execute PHP either)
php-fpm worker = the thing that actually runs WordPress code
```

**Why not Apache with mod_php?** Because mod_php embeds the interpreter inside every web-server
process — you cannot separate the web server from the executor, so you could not put them in two
containers. Also the subject forbids Apache/nginx duplication and demands one service per
container. php-fpm over TCP is what makes the split possible.

**Why TCP `9000` and not a Unix socket?** A Unix domain socket is a *file*; two containers do not
share a filesystem unless you deliberately share a volume for it. A TCP socket travels over the
Docker network and is the natural choice for container-to-container communication.

---

## 4. What Inception requires and what goes inside this container

The subject for this container says, in effect: *a container with WordPress + php-fpm only,
without NGINX*. So:

**What must be inside:**
- The PHP 8.x runtime and the `php-fpm` process manager.
- The PHP **extensions** WordPress needs (mysqli, gd, mbstring, curl, xml, zip, intl, soap).
- The WordPress source tree.
- A tool to install/configure WordPress non-interactively → **WP-CLI**.
- A `mysql` client only to *wait for* / check the database.

**What must NOT be inside:**
- No NGINX, no Apache. This container never speaks HTTP.
- No database server. MariaDB is a separate container.
- No hard-coded passwords. They come from **Docker secrets** (`/run/secrets/...`) and the
  `.env` file. The subject explicitly forbids credentials in the Dockerfile, and forbids the
  admin username from containing `admin`/`administrator`.
- No infinite-loop hacks to keep the container alive. `php-fpm -F` is the legitimate
  foreground process.

---

## 5. Dockerfile explained word by word

```dockerfile
FROM debian:bookworm
```

- **`FROM`** — sets the base image; the starting root filesystem and metadata. Must be the first
  real instruction.
- **`debian`** — official image, expanded to `docker.io/library/debian`.
- **`bookworm`** — Debian 12, the *penultimate* stable release, as the subject demands. Pinning a
  codename instead of `latest` makes the build reproducible. It must be the same base as your
  other containers for consistency (and so `www-data` has the same UID/GID 33 as in the NGINX
  container — important for the shared volume's permissions).

---

```dockerfile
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
```

- **`RUN`** — execute at **build time** in a temporary container; commit the filesystem diff as a
  layer. Shell form, so it is wrapped in `/bin/sh -c "..."`.
- **`apt-get update`** — fetch package indexes into `/var/lib/apt/lists/`. The base image ships
  none, so without it nothing can be installed.
- **`&&`** — run only on success, and keep everything in **one layer** (avoids the classic
  stale-cache bug where a cached `update` layer is paired with a fresh `install`).
- **`-y`** — auto-confirm; without it the build blocks forever on a prompt.
- **`--no-install-recommends`** — install hard `Depends` only, skip `Recommends`. Smaller image,
  smaller attack surface.

**Each package and why it is there:**

| Package | Role |
|---|---|
| **`ca-certificates`** | The root CA bundle in `/etc/ssl/certs`. Without it, `wget https://...` for WP-CLI and wordpress.org fails with *"certificate verification failed"*. It is also what lets WordPress itself make outgoing HTTPS calls (plugin/theme updates) at runtime. |
| **`wget`** | Non-interactive HTTP(S) downloader, used twice below to fetch WP-CLI and the WordPress tarball. (`curl` would do the same job.) |
| **`mariadb-client`** | Provides `mysql`, **`mysqladmin`**, `mysqldump`. We need `mysqladmin ping` in the entrypoint to wait for the database. It is a *client*, **not** a server — no database runs in this container. |
| **`php8.2-fpm`** | The core: the PHP 8.2 interpreter plus the FastCGI Process Manager binary `/usr/sbin/php-fpm8.2`, the config tree `/etc/php/8.2/fpm/` (`php.ini`, `php-fpm.conf`, `pool.d/www.conf`), and the systemd unit we will not use. |
| **`php8.2-mysqli`** | **Mandatory.** The "MySQL Improved" extension. This is the only way WordPress can talk to MariaDB. Without it: *"Your PHP installation appears to be missing the MySQL extension"* and a white screen. |
| **`php8.2-curl`** | libcurl bindings. WordPress's HTTP API uses it for update checks, REST calls, plugin installs from wordpress.org, and most plugins depend on it. |
| **`php8.2-gd`** | The GD graphics library. WordPress uses it to **resize uploaded images into thumbnails** and to crop. Without it, media uploads work but no thumbnails are generated. |
| **`php8.2-mbstring`** | Multibyte string functions (`mb_strlen`, `mb_substr`, …). Required for correct **UTF-8** handling — non-Latin titles, emojis, accents. WordPress warns loudly without it. |
| **`php8.2-xml`** | DOM/SimpleXML/XMLReader. Needed for RSS feeds, the WXR import/export format, oEmbed, sitemaps. |
| **`php8.2-soap`** | SOAP protocol client/server. Not required by core; some payment/shipping plugins need it. Harmless extra. |
| **`php8.2-intl`** | ICU internationalisation: locale-aware collation, date/number formatting, transliteration for slugs. |
| **`php8.2-zip`** | ZIP archive support. **Required to install or update plugins and themes from the dashboard**, since they are distributed as `.zip`. Also used by some backup plugins. |

- **`rm -rf /var/lib/apt/lists/*`** — delete the package indexes **in the same layer**, so the
  bytes are never committed. Deleting them in a later `RUN` would not shrink the image at all
  (layers are additive; you would only add a whiteout marker).

> **Verification point:** WP-CLI is a PHP script executed from the shell, so it needs a **PHP CLI
> binary** (`/usr/bin/php`). On Debian, `php8.2-fpm` does not always pull in `php8.2-cli`,
> especially with `--no-install-recommends`. Run `docker exec -it wordpress php -v`; if you get
> *"php: command not found"*, add `php8.2-cli` to this list. It costs nothing and removes a
> fragile assumption.

---

```dockerfile
RUN wget -q https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar \
    && chmod +x wp-cli.phar \
    && mv wp-cli.phar /usr/local/bin/wp
```

**Why WP-CLI exists in this project:** WordPress's normal installation is a *web wizard*: you
open the site in a browser and fill a form. That is interactive and manual — impossible in an
automated `docker compose up`. **WP-CLI** is the official command-line interface to WordPress; it
lets the entrypoint create `wp-config.php`, install the database schema and create users with
zero human interaction.

- **`wget`** — download the file.
- **`-q`** — quiet: suppress the progress bar. Keeps build logs clean (and avoids megabytes of
  carriage-return noise).
- **the URL** — the official pre-built release hosted on the `wp-cli/builds` GitHub Pages branch.
  It is fetched over HTTPS, which is why `ca-certificates` had to be installed first.
- **`.phar`** — a **PHP Archive**: an entire PHP application (hundreds of files) packed into one
  executable file, conceptually like a Java `.jar`. It starts with a shebang line so the shell
  can run it directly.
- **`chmod +x`** — set the executable bit; without it the shell refuses with *Permission denied*.
- **`mv ... /usr/local/bin/wp`** — move it into a directory that is on the default `PATH`, and
  rename it to `wp`. That is why the entrypoint can simply call `wp config create`.
  `/usr/local/bin` is the FHS-correct place for locally installed binaries (not managed by the
  package manager).

---

```dockerfile
WORKDIR /var/www/html
```

- **`WORKDIR`** — sets the current directory for all following `RUN`, `CMD`, `ENTRYPOINT`, `COPY`
  and `ADD` instructions, **and** the working directory of the container at runtime.
- It **creates the directory if it does not exist** (with `root:root`), which is why no explicit
  `mkdir` is needed.
- **`/var/www/html`** — the FHS-conventional web root on Debian. It must be **exactly** the same
  path as `root /var/www/html;` in `nginx.conf`, because NGINX sends
  `SCRIPT_FILENAME=/var/www/html/index.php` and php-fpm opens that literal path **in its own
  filesystem**. A mismatch produces *"Primary script unknown"* and a 404/502.
- Prefer `WORKDIR` over `RUN cd /path`: each `RUN` is a separate shell, so a `cd` in one `RUN`
  is forgotten by the next.

---

```dockerfile
RUN wget -q https://wordpress.org/latest.tar.gz \
    && tar -xzf latest.tar.gz --strip-components=1 \
    && rm latest.tar.gz
```

- Downloads the official WordPress release archive **into `/var/www/html`** (because of
  `WORKDIR`).
- **`tar`** — the archive tool. Flags:
  - **`-x`** extract,
  - **`-z`** filter through gzip (the `.gz` part),
  - **`-f latest.tar.gz`** read from this file (must come last, immediately before the filename).
- **`--strip-components=1`** — **the key flag.** The tarball contains everything inside a top
  folder named `wordpress/`, so a naive extraction would give you
  `/var/www/html/wordpress/index.php`. `--strip-components=1` removes the first path component,
  so files land directly at `/var/www/html/index.php`. Without it, NGINX's document root points
  one level too high and you get a directory listing or a 403/404.
- **`rm latest.tar.gz`** — delete the ~25 MB archive **in the same layer** so it is never
  committed into the image.

> **Important volume caveat.** The files are placed here at **build time**, but at **run time**
> Docker mounts the `wordpress-data` volume over `/var/www/html`. For a plain **named volume**
> that is empty on first use, Docker performs a **copy-up**: it copies the image's directory
> content into the volume, so the files survive. For **bind mounts**, copy-up never happens and
> the directory appears **empty**. Inception's usual `driver_opts: type=none, o=bind,
> device=/home/<login>/data/wordpress` sits in between and behaves inconsistently across Docker
> versions. **Verify with `docker exec wordpress ls /var/www/html`.** If it is empty, move the
> download into the entrypoint (guarded by `if [ ! -f index.php ]`) — that is why many
> implementations do the download at runtime instead.

---

```dockerfile
COPY conf/www.conf /etc/php/8.2/fpm/pool.d/www.conf
```

- **`COPY`** — copy from the **build context** (the tar the CLI sent to the daemon) into the
  image as a new layer. Preferred over `ADD`, which additionally auto-extracts archives and
  fetches URLs — implicit behaviour you do not want.
- **`conf/www.conf`** — path **relative to the build context root**
  (`srcs/requirements/wordpress/`), not to your shell and not to `/`. You cannot `COPY ../..`.
- **`/etc/php/8.2/fpm/pool.d/www.conf`** — overwrites Debian's default **pool** definition.
  `php-fpm.conf` `include`s everything in `pool.d/`, so this file *is* the pool configuration.
  Its content is explained in §7.
- Cache note: it is placed **after** the expensive `apt-get` and downloads, so editing it
  triggers only a fast partial rebuild. Ordering from least-changing to most-changing is the
  core Docker caching discipline.

---

```dockerfile
COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
```

- Copies the startup script to the image root and makes it **executable**. Without the `+x` bit
  the container fails instantly with `exec /entrypoint.sh: permission denied`.
- `COPY` preserves the source file's mode, so if the file is already `755` on your machine the
  `chmod` is redundant — but keeping it makes the build independent of your local umask and of
  Git (Git only tracks the executable bit, and Windows/WSL setups often lose it). Keep it.
- Two separate instructions here means two layers; you could merge them with
  `COPY --chmod=755 tools/entrypoint.sh /entrypoint.sh` on modern BuildKit. Not required.

---

```dockerfile
EXPOSE 9000
```

- **Pure metadata.** It records `9000/tcp` in the image config. It **opens nothing** and creates
  no firewall rule.
- **9000** is the conventional php-fpm FastCGI port and must match `listen = 9000` in `www.conf`
  and `fastcgi_pass wordpress:9000;` in `nginx.conf`.
- Critically, in `docker-compose.yml` this service must have **no `ports:` mapping**. Port 9000
  must stay reachable **only from inside the Docker network**. The subject allows exactly one
  entry point (NGINX:443); publishing 9000 to the host would expose an unauthenticated PHP
  executor to the outside world — an instant fail, and a genuine remote-code-execution risk.

---

```dockerfile
ENTRYPOINT ["/entrypoint.sh"]
```

- **`ENTRYPOINT`** — the executable that always runs when the container starts. Unlike `CMD`, it
  is **not replaced** by arguments given to `docker run`; those arguments are **appended** to it
  instead. `CMD` provides *default arguments*; `ENTRYPOINT` provides *the program*.
- **Exec form** (JSON array, double quotes required): the script is `execve()`d directly, so it
  becomes **PID 1** and receives signals directly. In shell form, `/bin/sh -c` would be PID 1,
  would not forward `SIGTERM`, and `docker stop` would hang 10 seconds and then `SIGKILL`.
- Here `ENTRYPOINT` is the right choice over `CMD` because the container has **initialisation
  work to do before the real service starts** (read secrets, wait for the DB, install WordPress).
  The script does that work and then hands over with `exec`.

---

## 6. entrypoint.sh explained word by word

### When does it run?

**At run time, not build time.** More precisely:

- It runs **every time the container starts** — on `docker compose up`, on
  `docker restart`, and again after every crash if `restart: always` is set.
- It runs **as PID 1** inside the container, as `root` (php-fpm's master needs root to
  `setuid()` its workers and to bind the socket).
- It runs **after** the volume has been mounted, after the network namespace exists, after
  `/etc/resolv.conf` points at Docker's DNS at `127.0.0.11`, and after the environment variables
  from `env_file` / `environment` have been injected.
- It does **not** run during `docker build`. Nothing in it exists in any image layer's result.

That is the whole point: DB credentials and the DB's availability are **runtime** facts. Baking
`wp-config.php` into the image would hard-code passwords into a layer — forbidden.

---

```bash
#!/bin/bash
```

- The **shebang**. When the kernel `execve()`s this file, it reads the first two bytes `#!` and
  runs `/bin/bash` with the script as argument instead.
- `bash` and not `sh`: the script uses no bashisms here, but bash is what Debian ships and it
  gives you `[[ ]]`, arrays and better error messages if you extend it. `bash` is present because
  it is in the Debian base image.

```bash
set -e
```

- **`set -e`** (`errexit`): abort the script immediately if **any** command exits non-zero.
- Why it matters: without it, if `wp core install` fails, the script would keep going and
  `exec php-fpm` anyway — you would get a container that looks healthy but serves a broken site.
  With `set -e`, the container **exits loudly**, `docker logs` shows the real error, and
  `restart: always` retries. **Fail fast and visibly.**
- Useful hardening you could add: `set -euo pipefail` — `-u` errors on undefined variables (would
  catch a typo'd `$MYSQL_USER`), `pipefail` makes a pipeline fail if any stage fails.
- Note: `set -e` deliberately does **not** trigger on commands inside an `if` condition or
  before `&&`/`||`, which is why the `until` loop below still works.

---

```bash
MYSQL_PASSWORD=$(cat /run/secrets/db_password)
ADMIN_PASSWORD=$(cat /run/secrets/credentials)
WP_USER_PASSWORD=$(cat /run/secrets/wp_user_password)
```

- **`$( ... )`** — *command substitution*: run the command, capture its stdout, and assign it to
  the variable. (Preferred over backticks: nestable and clearer.)
- **`/run/secrets/<name>`** — where the Docker Engine mounts **secrets** declared in
  `docker-compose.yml`:
  ```yaml
  secrets:
    db_password:
      file: ../secrets/db_password.txt
  ```
  The file is exposed inside the container as a **read-only in-memory `tmpfs` mount**, mode
  `0444`, owned by root. Because it is tmpfs, it **never touches disk inside the container** and
  is not part of any image layer.
- **Why secrets and not environment variables?** The subject requires it, and for good reasons:
  env vars are visible in `docker inspect`, in `/proc/<pid>/environ`, are inherited by every
  child process, and often end up in logs and crash dumps. Secrets are files with restricted
  permissions that you read once. The `.env` file is for **non-sensitive** config (domain name,
  db name, site title, usernames); the secrets directory is for passwords. The subject also
  forbids committing `.env` and the secrets to Git.
- **Gotcha:** if your secret files were created with `echo "pass" > file`, they end with a
  **newline**, and `$(cat ...)` strips **trailing newlines** — so this works. But if the file
  contains a trailing space or a `\r` (Windows line ending), the password will be wrong in a way
  that is maddening to debug. Create them with `printf` or `echo -n`.

---

```bash
mkdir -p /run/php
```

- **Why this exists:** Debian's php-fpm writes its PID file to `/run/php/php8.2-fpm.pid` (and
  would put a Unix socket there in the default config). `/run` is a **tmpfs, empty at every
  container start**, and the `/run/php` subdirectory created by the package at install time does
  not survive. If the directory is missing, php-fpm exits at startup with
  *"Unable to create the PID file ... No such file or directory"* and the container dies.
- **`-p`** — create parent directories as needed **and do not fail if it already exists**. That
  makes the line idempotent, which matters because this script runs on every restart.

---

```bash
until mysqladmin ping -h mariadb -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" --silent; do
    echo "Waiting for MariaDB..."
    sleep 3
done
```

**This is the readiness wait, and it is one of the most important parts of the whole project.**

- **Why it is needed:** `depends_on:` in Compose only guarantees that the MariaDB **container has
  been started**, not that **mysqld is accepting connections**. On a first run MariaDB has to
  initialise its data directory, create the system tables and the project database — that takes
  several seconds. Without this loop, `wp config create` / `wp core install` would run against a
  dead socket, fail, and (thanks to `set -e`) kill the container. The classic *"Error
  establishing a database connection"*.
- **`until CMD; do ... done`** — a shell loop that repeats the body **while the command keeps
  failing** and stops the first time it succeeds (exit code 0). It is the inverse of `while`.
- **`mysqladmin ping`** — the administration client of MariaDB; the `ping` sub-command opens a
  real connection, authenticates, and asks the server "are you alive?". Exit code 0 = ready.
  It is a genuine end-to-end check, much better than `sleep 30`.
- **`-h mariadb`** — the host. It is the **service/container name** from `docker-compose.yml`,
  resolved by **Docker's embedded DNS server at `127.0.0.11`** (injected into
  `/etc/resolv.conf`) to the MariaDB container's private IP. This automatic name resolution only
  works on **user-defined bridge networks** — which is exactly why the subject requires a
  `networks:` section and forbids `network: host` and `--link`.
- **`-u "$MYSQL_USER"`** — the database user, from the `.env` via `environment:`/`env_file:`.
  The quotes protect against empty or space-containing values.
- **`-p"$MYSQL_PASSWORD"`** — the password. **Note there is no space after `-p`** — that is a
  MySQL/MariaDB CLI quirk: `-p value` would be parsed as "prompt for the password, and treat
  `value` as the database name". This is a real, common bug.
- **`--silent`** — suppress the client's own output/errors; we only care about the exit code and
  we print our own message.
- **`sleep 3`** — wait between attempts so we do not spin the CPU and spam the log.
- **Note the loop has no timeout** — if MariaDB never comes up, this container waits forever
  (visible in `docker logs` as an endless "Waiting for MariaDB..."). That is acceptable and
  debuggable, but a production version would add a max-retry counter.

---

```bash
if [ ! -f /var/www/html/wp-config.php ]; then
```

**The idempotence guard — the reason this script is safe to run every boot.**

- **`[ ... ]`** — the `test` builtin. **`-f`** = "exists and is a regular file". **`!`** = logical
  NOT. So: *"if wp-config.php does NOT exist"*.
- `wp-config.php` is the perfect sentinel because it is the **only file WordPress does not ship**
  — its presence means "this installation has already been configured", and it lives **on the
  persistent volume**, so it survives container recreation.
- Without this guard, every restart would try to reinstall WordPress, `wp core install` would
  fail (tables already exist), and `set -e` would kill the container into a **crash loop**.

---

```bash
    wp config create --allow-root \
        --dbname="$MYSQL_DATABASE" \
        --dbuser="$MYSQL_USER" \
        --dbpass="$MYSQL_PASSWORD" \
        --dbhost="mariadb:3306" \
        --path='/var/www/html'
```

**Generates `wp-config.php`** — the file that tells WordPress how to reach its database.

- **`wp`** — the WP-CLI binary installed at `/usr/local/bin/wp`.
- **`config create`** — takes `wp-config-sample.php`, fills in the credentials, and **fetches
  fresh cryptographic salt keys** from the wordpress.org API (`AUTH_KEY`, `SECURE_AUTH_KEY`,
  `NONCE_KEY`, …). Those salts are what make session cookies and nonces unforgeable — a reason
  the container needs working outbound DNS/HTTPS, i.e. `ca-certificates` and `php-curl`.
- **`--allow-root`** — WP-CLI **refuses to run as root by default**, because in normal hosting
  that would create root-owned files a web server cannot manage, and running a plugin-executing
  tool as root is dangerous. In a container we *are* root and there is no other user to switch
  to, so we explicitly override the guard. **Every `wp` call needs it.**
- **`--dbname`** — the schema name; must match `MYSQL_DATABASE` used when initialising MariaDB.
- **`--dbuser` / `--dbpass`** — the non-root database user. The subject forbids using the MariaDB
  **root** account for WordPress; you create a dedicated user with rights only on this database.
- **`--dbhost="mariadb:3306"`** — hostname:port of the database container. Again resolved by
  Docker DNS. **3306** is MySQL/MariaDB's standard port, and like 9000 it must **not** be
  published to the host.
- **`--path='/var/www/html'`** — tells WP-CLI where the WordPress installation lives. Without it,
  WP-CLI searches upward from the current directory and may error with *"This does not seem to be
  a WordPress installation"*. Being explicit makes the script independent of the working
  directory.
- The values come from environment variables injected by Compose from `.env` — nothing is
  hard-coded, which is exactly what the subject demands.

---

```bash
    wp core install --allow-root \
        --url="$DOMAIN_NAME" \
        --title="$SITE_TITLE" \
        --admin_user="$ADMIN_USER" \
        --admin_password="$ADMIN_PASSWORD" \
        --admin_email="$ADMIN_EMAIL" \
        --path='/var/www/html'
```

**This is the "famous five-minute install", executed head-lessly.** It connects to MariaDB and
**creates all the WordPress tables** (`wp_posts`, `wp_users`, `wp_options`, `wp_postmeta`,
`wp_terms`, …), inserts the default content ("Hello world!" post, sample page), sets the default
theme, and creates the administrator account.

- **`--url="$DOMAIN_NAME"`** — stored in the database as the `siteurl` and `home` options.
  **Every internal link, CSS/JS URL and redirect WordPress generates is built from it.** If it is
  wrong you get redirect loops, or a site that loads with no styles.
  **Set it to the full `https://mery.42.fr`** — a bare `mery.42.fr` makes WordPress build
  `http://` URLs, and since NGINX listens only on 443, the browser then fails or loops.
- **`--title`** — the site name shown in the header and the `<title>` tag.
- **`--admin_user`** — the administrator login. **The subject forbids any name containing
  `admin` / `administrator` / `Administrator`** (e.g. `admin`, `Admin123`, `wpadmin` all fail).
  Use something like `mzahir`.
- **`--admin_password`** — read from the `credentials` secret above; never written in the
  Dockerfile or in Git.
- **`--admin_email`** — the recovery/notification address; WordPress requires a valid-looking
  one.
- **Result:** after this command the site is live and you can log in at
  `https://mery.42.fr/wp-admin`.

---

```bash
    wp user create "$WP_USER" "$WP_USER_EMAIL" --allow-root \
        --role=author \
        --user_pass="$WP_USER_PASSWORD" \
        --path='/var/www/html'
```

**Creates the second, non-administrator user the subject requires** (it asks for two users, one
of which must not be an administrator).

- **Positional arguments:** WP-CLI's `user create` takes `<user-login> <user-email>` as
  positional parameters, then flags.
- **`--role=author`** — the WordPress role system. Roles in decreasing power:
  `administrator` (everything, including installing plugins) → `editor` (manage everyone's
  content) → **`author` (write and publish their own posts only)** → `contributor` (write but
  cannot publish) → `subscriber` (read/comment only). `author` is a good demonstration of the
  principle of least privilege and clearly satisfies "not an administrator".
- **`--user_pass`** — from the third secret file.

Note that all three `wp` commands sit **inside the `if` block**, so they run **exactly once, on
the very first boot with an empty volume**.

---

```bash
chown -R www-data:www-data /var/www/html
```

- **Runs on every boot, outside the `if`** — deliberately, because it must also fix ownership
  after any manual change, and it is cheap and idempotent.
- **`chown`** — change file owner and group. **`-R`** — recursive, over the whole tree.
- **`www-data:www-data`** — the Debian web-server account (UID/GID 33). This is **the same user
  php-fpm workers run as** (`user = www-data` in `www.conf`) **and the same user NGINX's workers
  run as** (`user www-data;` in `nginx.conf`) — which is why both images being Debian matters:
  the UID is 33 on both sides of the shared volume, so permissions line up.
- **Why it is necessary:** the WordPress tree was extracted at **build time as root**, and
  everything WP-CLI just created is root-owned too. php-fpm workers run as `www-data` and would
  then be unable to write. Concretely, without this line: **media uploads fail**, installing
  plugins/themes from the dashboard fails ("could not create directory"), and auto-updates fail.
  NGINX would also potentially return **403 Forbidden** on static assets it cannot read.
- Related: `wp-config.php` contains database credentials, so in a hardened setup you would
  additionally `chmod 640` it. Not required by the subject.

---

```bash
exec php-fpm8.2 -F
```

**The handover. This is the single most important line for container correctness.**

- **`exec`** — a shell builtin that **replaces the current process image** instead of forking a
  child. The `bash` running this script *becomes* php-fpm; no new PID is created.
- **Why `exec` is essential:** the script is **PID 1**. Without `exec`, bash would stay PID 1 and
  php-fpm would be its child. Bash does not forward signals to children, so `docker stop`'s
  `SIGTERM` would be swallowed, Docker would wait its 10-second grace period and then `SIGKILL`
  everything — no graceful shutdown, workers killed mid-request. With `exec`, **php-fpm's master
  is PID 1**, receives `SIGTERM` directly, finishes in-flight requests and exits cleanly.
- **`php-fpm8.2`** — the versioned binary Debian installs at `/usr/sbin/php-fpm8.2`. On startup it
  reads `/etc/php/8.2/fpm/php-fpm.conf`, which `include`s `pool.d/*.conf` → our `www.conf`.
- **`-F`** — **`--nodaemonize`: run in the foreground**, do not fork into the background and
  detach.
  **This is php-fpm's exact equivalent of NGINX's `daemon off;`.** A container lives exactly as
  long as its PID 1. If php-fpm daemonized, the parent would exit 0 immediately and Docker would
  mark the container `Exited (0)` a fraction of a second after starting it. (`-D` is the opposite
  flag: force daemonize. Never use it in a container.)
  This is also the *legitimate* way to keep the container alive — the subject explicitly forbids
  hacks like `tail -f /dev/null`, `sleep infinity`, or `while true`.
- Nothing after this line ever executes. That is intended.

---

## 7. www.conf explained word by word

php-fpm's configuration is split into the **global** config (`php-fpm.conf`: error log, pid file,
master settings) and one or more **pools**, each defined in `pool.d/`. A pool is an independent
group of workers with its own listening socket, its own user, and its own resource limits — you
could run one pool per site, each isolated under a different Unix user.

```ini
[www]
```

- The **pool name**, in INI section syntax. Everything under it until the next `[section]`
  belongs to this pool. The name is arbitrary (`www` is Debian's default) and appears in log
  lines and in the process title, e.g. `php-fpm: pool www`.

```ini
user = www-data
group = www-data
```

- The **Unix user and group the worker processes run as**. Mandatory when the master runs as
  root (it does, since we start as root).
- Mechanism: the **master starts as root**, reads the config, binds the socket, then
  `setgid()`/`setuid()`s each **child** to `www-data`. Classic **privilege separation**: the
  processes that execute untrusted PHP have no root powers, so a WordPress or plugin
  vulnerability cannot immediately own the container.
- Consequence: `www-data` must be able to **read** the whole WordPress tree and **write** to
  `wp-content/uploads`. That is exactly what the `chown -R` in the entrypoint guarantees.

```ini
listen = 9000
```

- The socket php-fpm listens on for **FastCGI** connections. A bare port number means
  **`0.0.0.0:9000`**, i.e. all interfaces inside the container's network namespace.
- **This must not be `127.0.0.1:9000`.** A container's loopback is private to its own network
  namespace, so NGINX in another container could never reach it — the classic **502 Bad Gateway**
  in this project. Binding all interfaces is safe here precisely because the container publishes
  no port to the host and lives on a private bridge network.
- The alternative syntax `listen = /run/php/php8.2-fpm.sock` (a Unix socket) is faster but is a
  filesystem object — unusable across containers unless you share a volume for it. TCP is the
  right choice for Inception.
- Must match `fastcgi_pass wordpress:9000;` in nginx.conf and `EXPOSE 9000`.

```ini
listen.owner = www-data
listen.group = www-data
```

- Owner and group **of the listening socket file**. These are only meaningful for **Unix domain
  sockets**, where the socket is a file whose permissions decide who may connect.
- With a TCP `listen = 9000` they are effectively **inert** — harmless leftovers from the Debian
  default. They are worth keeping for correctness if you ever switch to a Unix socket, but you
  should be able to explain at defense that they do nothing in the current configuration.
  (`listen.allowed_clients` would be the TCP-side equivalent for restricting who may connect.)

```ini
pm = dynamic
```

- **`pm`** = *process manager*: the strategy for how many worker children exist. Three modes:
  - **`static`** — a fixed number (`pm.max_children`) forked at startup, always resident.
    Fastest and most predictable, uses the most RAM. Good for dedicated high-traffic servers.
  - **`dynamic`** — start with `pm.start_servers` and scale between a minimum and a maximum
    according to demand, keeping a buffer of idle workers ready. **The balanced default.**
  - **`ondemand`** — zero workers at rest; fork one per request, kill it after
    `pm.process_idle_timeout`. Lowest memory, higher latency on the first hit.
- `dynamic` is the sensible pick for Inception: idle most of the time during evaluation, but able
  to absorb the burst of parallel requests a single page load produces.

```ini
pm.max_children = 5
```

- The **hard ceiling** on simultaneous worker processes, i.e. the **maximum number of PHP
  requests executed at the same time**. Request number 6 waits in the socket's listen backlog.
- This is the single most important tuning knob: each worker holds a full PHP interpreter, so
  RAM usage ≈ `max_children × per-worker RSS` (typically 30–80 MB for WordPress). Setting it too
  high is how servers get OOM-killed; too low and you see the log line
  *"server reached pm.max_children setting, consider raising it"* plus slow page loads.
- 5 is perfectly adequate for a project evaluated by one or two people. Remember NGINX serves
  static files itself, so only genuine PHP hits consume a worker.

```ini
pm.start_servers = 2
```

- How many workers the master forks **immediately at startup**, so the first visitor does not pay
  the fork cost. Must lie between `min_spare_servers` and `max_spare_servers`; php-fpm warns and
  corrects it otherwise.

```ini
pm.min_spare_servers = 1
```

- The **minimum number of idle (waiting) workers**. If the count of idle workers drops below
  this — meaning traffic is picking up — the master **forks new children in advance**, so
  requests never have to wait for a fork.

```ini
pm.max_spare_servers = 3
```

- The **maximum number of idle workers**. If more than this sit doing nothing after a traffic
  spike, the master **kills the excess** to reclaim memory.
- Together these three implement a simple hysteresis: keep between 1 and 3 workers warm, never
  exceed 5 in total.

Settings you may be asked about that are **not** in this file and therefore keep their defaults:
`pm.max_requests` (recycle a worker after N requests, a cheap defence against memory leaks in
plugins), `request_terminate_timeout`, `slowlog`, `clear_env` (php-fpm clears the environment for
children by default — worth knowing if you ever try to read `$_ENV` in PHP), and
`php_admin_value[...]` overrides such as `upload_max_filesize`.

---

## 8. Full timeline

### Build time (`docker compose build`)

```
FROM debian:bookworm        → base rootfs layer pulled from the registry
RUN apt-get ...             → PHP 8.2 + FPM + extensions + wget + mariadb-client   [layer]
RUN wget wp-cli.phar ...    → /usr/local/bin/wp                                    [layer]
WORKDIR /var/www/html       → metadata + directory creation
RUN wget wordpress ...      → WordPress source extracted into the web root         [layer]
COPY conf/www.conf ...      → pool configuration                                   [layer]
COPY tools/entrypoint.sh    → startup script                                       [layer]
RUN chmod +x                → executable bit                                       [layer]
EXPOSE 9000 / ENTRYPOINT    → metadata only, no filesystem change
```

Result: an immutable image. **No password, no database, no `wp-config.php` inside it.**

### First `docker compose up` (empty volumes)

1. Docker creates the network, the volumes, then the container; mounts `wordpress-data` at
   `/var/www/html`, mounts the three secrets as tmpfs under `/run/secrets`, injects the `.env`
   variables, and `execve()`s `/entrypoint.sh` as **PID 1**.
2. The script reads the three secret files.
3. `mkdir -p /run/php` so php-fpm can write its PID file.
4. The `until mysqladmin ping` loop prints *"Waiting for MariaDB..."* for a few iterations while
   MariaDB initialises its data directory. Then it succeeds.
5. `wp-config.php` does not exist → the install block runs:
   `wp config create` writes the config with fresh salts; `wp core install` **creates all the
   WordPress tables in MariaDB** and the admin account; `wp user create` adds the author.
6. `chown -R www-data:www-data /var/www/html`.
7. `exec php-fpm8.2 -F` → the master becomes PID 1, binds `0.0.0.0:9000`, forks 2 workers as
   `www-data`, and blocks in the event loop.
8. NGINX (which may have been retrying) now successfully connects to `wordpress:9000`.
   The site is live.

### Every subsequent start (`docker compose down && up`, restart, crash-restart)

Steps 1–4 and 6–7 repeat. **Step 5 is skipped** because `wp-config.php` is still on the volume.
Startup takes a couple of seconds and **no data is touched** — your posts, users, uploaded media
and installed plugins are all still there, in the volume and in MariaDB. That is what
"persistent" means and it is exactly what the evaluator will test by running
`docker compose down` and bringing everything back up.

---

## 9. Relationships with NGINX and MariaDB

```
   browser ──https:443──► [ NGINX ] ──fastcgi:9000──► [ WordPress / php-fpm ] ──mysql:3306──► [ MariaDB ]
                              │                              │                                     │
                              └──── volume wordpress-data ───┘                                     │
                                    mounted at /var/www/html                            volume mariadb-data
                                    in BOTH containers                                  /var/lib/mysql
```

**With NGINX — two distinct links:**

1. **The shared volume.** Both mount `wordpress-data` at **`/var/www/html`**. NGINX reads
   static assets (CSS, JS, images) straight from it and never involves PHP for them. php-fpm
   opens PHP files from the very same path. **The path must be identical on both sides**, because
   NGINX sends the absolute string `SCRIPT_FILENAME=/var/www/html/index.php` and php-fpm opens
   that literal path in its own filesystem. A mismatch → *"Primary script unknown"* → 404/502.
   The shared `www-data` UID 33 (both images are Debian) is what makes the permissions work.
2. **The FastCGI socket.** NGINX is the **client**, php-fpm is the **server**. NGINX resolves
   `wordpress` through Docker's embedded DNS and connects to port 9000. This container **never
   speaks HTTP and never handles TLS** — it does not know the site is served over HTTPS except
   through the `HTTPS` FastCGI parameter NGINX passes.
   Startup ordering matters: NGINX resolves a literal upstream name **once at config load**, so
   if this container is not up yet NGINX can die with *"host not found in upstream"*. Use
   `depends_on` plus `restart: always`.

**With MariaDB:**

- WordPress connects as a **client** to `mariadb:3306` using the credentials written into
  `wp-config.php`. Every page view runs several `SELECT`s; every published post is an `INSERT`.
- The **only** shared state is the database itself; there is no shared volume between them.
  MariaDB's data lives in its own `mariadb-data` volume at `/var/lib/mysql`.
- Neither 3306 nor 9000 is published to the host. **NGINX:443 is the only door.**
- The `MYSQL_USER`, `MYSQL_DATABASE` values in this container's `.env` must exactly match what
  the MariaDB container's own init script created, and the `db_password` secret must be the same
  file for both.

---

## 10. Pitfalls and defense questions

**Pitfalls**

| Symptom | Cause |
|---|---|
| Container `Exited (0)` immediately | Missing `-F` on php-fpm — it daemonized and PID 1 returned. |
| Container exits, log: *unable to create PID file* | `mkdir -p /run/php` missing (or removed from the script). |
| *Error establishing a database connection* | The `until mysqladmin ping` wait is missing/broken, or `MYSQL_USER`/password mismatch with the MariaDB container, or `-p` written with a space. |
| **502 Bad Gateway** from NGINX | php-fpm not listening, or `listen = 127.0.0.1:9000` instead of `9000`. |
| **404** / *Primary script unknown* in php-fpm logs | `SCRIPT_FILENAME` points to a path that does not exist **inside this container** → volume not shared, mounted at a different path, or `--strip-components=1` forgotten so files sit in `/var/www/html/wordpress/`. |
| `/var/www/html` empty at runtime | The volume mounted over the build-time download without copy-up. Move the download into the entrypoint behind an `if [ ! -f index.php ]` guard. |
| Cannot upload media / install plugins | `chown -R www-data:www-data` missing; the tree is root-owned. |
| Site loads with no CSS, or redirect loop | `--url` given as `mery.42.fr` instead of `https://mery.42.fr`. |
| **403 Forbidden** on static files | `www-data` cannot read the volume (UID mismatch between the two images). |
| Container crash-loops after a restart | The `if [ ! -f wp-config.php ]` guard removed → `wp core install` fails on existing tables → `set -e` exits. |
| `php: command not found` when `wp` runs | `php8.2-cli` not installed; add it. |
| *"Missing the MySQL extension"* | `php8.2-mysqli` not installed. |

**Likely defense questions**

- *What is FastCGI and why not plain CGI?* → CGI forks a new interpreter per request; FastCGI
  keeps persistent workers and speaks a binary protocol over a socket, reusing the same CGI
  environment variables.
- *What does php-fpm add on top of FastCGI?* → Process management: a master that forks, scales,
  monitors and recycles workers, plus per-pool users and limits.
- *Why `-F` / `daemon off;`?* → A container's lifetime is its PID 1. The legitimate way to keep it
  alive is to keep the real service in the foreground, not `tail -f /dev/null` (forbidden).
- *Why `exec` before php-fpm?* → So php-fpm becomes PID 1 and receives `SIGTERM` from
  `docker stop` for a graceful shutdown, instead of being SIGKILLed after the grace period.
- *Why `ENTRYPOINT` rather than `CMD`?* → The container needs initialisation before the service
  starts; `ENTRYPOINT` is the program, `CMD` would only be default arguments and is easier to
  override accidentally.
- *Why secrets instead of environment variables?* → Env vars leak through `docker inspect`,
  `/proc/<pid>/environ`, child processes and logs; secrets are tmpfs files, never in an image
  layer.
- *Why the `if [ ! -f wp-config.php ]` test?* → The volume is persistent, the container is not;
  the script must be idempotent across restarts.
- *Why `--allow-root`?* → WP-CLI refuses to run as root by design; in a container root is the only
  user available at that point, so the guard is explicitly overridden.
- *Why does WordPress need both a volume and a database?* → Files (core, themes, plugins,
  uploads) and content/settings (posts, users, options) are two separate kinds of state and both
  must survive `docker compose down`.
- *Why is port 9000 not published?* → It is an unauthenticated code-execution endpoint; only
  NGINX on the private network may reach it, and the subject allows exactly one entry point.
