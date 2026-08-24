# PROJECT_EXPLANATION.md — Inception, Final Evaluation Study Guide

This document is a complete technical explanation of **this exact repository** as it stands
today, written to prepare for the 42 Inception final evaluation. Everything in it was
verified by actually reading the files in this repo and by actually running the stack
(`make`, `docker compose ps`, `docker exec`, `curl`, `openssl s_client`, `wp user list`,
`SELECT ... FROM mysql.user`, etc.) on this machine. No file, command, or behavior described
here is invented — where a command output is shown, it is the real output obtained during
verification of this document.

Login used throughout: **`mery`**. Domain: **`mery.42.fr`**.

---

## Table of contents

1. [What is Inception?](#1-what-is-inception)
2. [Subject Requirements](#2-subject-requirements)
3. [Complete Architecture](#3-complete-architecture)
4. [Every File in the Project](#4-every-file-in-the-project)
5. [Line-by-Line Code Explanation](#5-line-by-line-code-explanation)
6. [Docker — Deep but Simple](#6-docker--deep-but-simple)
7. [Dockerfile Explanation](#7-dockerfile-explanation)
8. [Docker Compose — Complete Explanation](#8-docker-compose--complete-explanation)
9. [Makefile — Evaluation-Level Explanation](#9-makefile--evaluation-level-explanation)
10. [Every Important Command](#10-every-important-command)
11. [NGINX — Complete Evaluation Explanation](#11-nginx--complete-evaluation-explanation)
12. [TLS / HTTPS](#12-tls--https)
13. [PHP-FPM](#13-php-fpm)
14. [WordPress](#14-wordpress)
15. [MariaDB](#15-mariadb)
16. [Docker Networking](#16-docker-networking)
17. [Volumes and Persistence](#17-volumes-and-persistence)
18. [Environment Variables / Secrets](#18-environment-variables--secrets)
19. [Complete Startup Flow](#19-complete-startup-flow)
20. [Complete Request Flow](#20-complete-request-flow)
21. [What Happens Underneath Docker](#21-what-happens-underneath-docker)
22. [Final Evaluation Questions & Answers](#22-final-evaluation-questions--answers)
23. [How to Demonstrate the Project During Evaluation](#23-how-to-demonstrate-the-project-during-evaluation)
24. [Testing](#24-testing)
25. [Debugging Guide](#25-debugging-guide)
26. [Why Each Component Exists](#26-why-each-component-exists)
27. [Complete File Relationship Map](#27-complete-file-relationship-map)
28. [Final Summary](#28-final-summary)

---

## 1. What is Inception?

Inception is a 42 school "System Administration" project (subject version 5.3). The
one-line pitch on the subject's own preamble page is a joke about the movie *Inception*:
**"One container is not enough. We need to go deeper."** — meaning the point of the
project is not to run one monolithic container, but to decompose a real web application
into multiple **single-responsibility containers** that talk to each other like real
production services do.

Concretely, the subject (Chapter II, *Introduction*) states:

> "This project aims to broaden your knowledge of system administration by using Docker.
> You will virtualize several Docker images, creating them in your new personal virtual
> machine."

### What the subject is actually teaching

- **Containerization vs. monolithic servers.** Instead of installing NGINX, PHP and
  MariaDB side-by-side on one machine (the "LAMP stack" way), each is isolated in its own
  container with its own filesystem, its own process tree, and only the network
  connectivity it actually needs.
- **Building images yourself**, from a Dockerfile, rather than pulling something
  pre-built — you have to understand *what* is being installed and *why*, not just run
  `docker run wordpress`.
- **Service orchestration** with Docker Compose: one declarative file
  (`srcs/docker-compose.yml`) describes the whole system — three services, one network,
  two volumes, four secrets — instead of a sequence of manual `docker run` commands.
- **Persistence**: containers are disposable, but the WordPress site and its database
  must survive a container being deleted and recreated. That's what named volumes are
  for.
- **Security fundamentals**: TLS-only public access, no plaintext passwords in the
  repository, least-privilege network exposure (only NGINX is reachable from outside).

### Why the services are split the way they are

The subject explicitly requires **three separate containers**, each with one job:

| Container   | Job                                             | Why separate |
|-------------|--------------------------------------------------|---------------|
| `nginx`     | Terminate HTTPS, serve static files, proxy PHP   | It's the only piece that needs to be reachable from the outside world; isolating it limits the attack surface. |
| `wordpress` | Run the WordPress application via PHP-FPM        | The application layer — no reason it needs to speak TLS or own the database engine. |
| `mariadb`   | Store the WordPress data                          | The database has completely different lifecycle/security/backup needs than a web server; it should never be exposed to the internet at all. |

This mirrors how real infrastructure is built: a reverse proxy/TLS-terminator in front,
an application tier behind it, and a database tier behind that, each independently
restartable, scalable, and replaceable — which is exactly what Docker Compose's
`services:` model expresses.

### Relationship between the technologies used here

```text
Docker            → runs and isolates each process (the container engine)
Docker Compose    → describes the *system* of containers as one file, replaces manual `docker run`
NGINX             → the single public entry point; speaks HTTPS, forwards PHP requests
PHP-FPM           → executes WordPress's PHP code, replies to NGINX over FastCGI
WordPress         → the actual CMS application (PHP code + MySQL schema)
MariaDB           → the SQL database WordPress reads/writes
Docker volumes    → keep WordPress files and the MariaDB data directory alive across restarts
Docker network    → the private LAN the three containers use to reach each other by name
Docker secrets    → how passwords reach the containers without ever being stored in the image or in Git
```

Assuming you already know Linux and general programming, the one Docker-specific idea to
internalize before the evaluation is this: **a container is not a lightweight VM — it is
a normal Linux process (or process tree) that has been given its own view of the
filesystem, network, and process table by the kernel.** Section 21 goes into this in
detail because evaluators frequently probe this distinction.

---

## 2. Subject Requirements

Every row below is a requirement actually stated in `en.subject.pdf`, mapped to the exact
file(s) in this repository that satisfy it, and a real command that proves it.

| # | Subject requirement (Chapter V unless noted) | Implementation | File(s) | How to verify |
|---|---|---|---|---|
| 1 | Project done in a VM, orchestrated with `docker compose` | The whole stack is a `docker-compose.yml`; `Makefile` invokes `docker compose` | `srcs/docker-compose.yml`, `Makefile` | `docker compose -f srcs/docker-compose.yml version` |
| 2 | "Each Docker image must have the same name as its corresponding service" | Each service sets an explicit `image:` key equal to the service name | `srcs/docker-compose.yml` lines 4, 18, 36 (`image: nginx`, `image: wordpress`, `image: mariadb`) | `docker images` → shows `nginx`, `wordpress`, `mariadb` repositories (verified below) |
| 3 | "Each service has to run in a dedicated container" | One container per service, `container_name:` set explicitly | `srcs/docker-compose.yml` | `docker compose ps` → 3 containers, one per service |
| 4 | Built from the **penultimate stable** version of Alpine or Debian | All three Dockerfiles use `FROM debian:bookworm`. Debian 13 "Trixie" (released 2025-08-09) is current stable, making Debian 12 "Bookworm" the penultimate stable release | `srcs/requirements/*/Dockerfile` | `docker exec mariadb cat /etc/debian_version` → `12.x` |
| 5 | Own Dockerfiles, one per service, invoked by `docker-compose.yml`, itself invoked by the `Makefile` | Confirmed structure | `Makefile` → `docker compose -f srcs/docker-compose.yml up -d --build`; compose's `build:` key per service points at each `Dockerfile` | `make` (build log shows 3 separate builds) |
| 6 | Forbidden to pull ready-made images / use Docker Hub images (Debian/Alpine excluded) | Only `debian:bookworm` is pulled (explicitly excluded by the subject); `nginx`, `wordpress`, `mariadb` images are built locally, not pulled. An earlier stray `mariadb:latest` pulled image and orphaned `test_mariadb` container were found and removed during the audit. | `srcs/requirements/*/Dockerfile` | `docker image history nginx` shows layers built from `debian:bookworm`, not a pull of `library/nginx` |
| 7 | NGINX container with **TLSv1.2/TLSv1.3 only** | `ssl_protocols TLSv1.2 TLSv1.3;` | `srcs/requirements/nginx/conf/nginx.conf` line 16 | `openssl s_client -connect mery.42.fr:443 -tls1_2` succeeds; `-tls1_1` (with `-cipher DEFAULT:@SECLEVEL=0` to force the client to even try) is rejected with a `protocol_version` alert (verified, §24) |
| 8 | WordPress + php-fpm (installed and configured), **without nginx** | `php8.2-fpm` installed, no `nginx` package in this image; `wp core install`/`wp config create` performed by the entrypoint | `srcs/requirements/wordpress/Dockerfile`, `tools/entrypoint.sh` | `docker exec wordpress dpkg -l \| grep nginx` → empty |
| 9 | MariaDB only, **without nginx** | Only `mariadb-server` installed | `srcs/requirements/mariadb/Dockerfile` | `docker exec mariadb dpkg -l \| grep nginx` → empty |
| 10 | A volume for the WordPress database | `db_data` volume mounted at `/var/lib/mysql` in `mariadb` | `srcs/docker-compose.yml` lines 39-40, 60-65 | `docker volume inspect srcs_db_data` |
| 11 | A second volume for the WordPress website files | `wp_data` volume mounted at `/var/www/html` in both `nginx` and `wordpress` | `srcs/docker-compose.yml` lines 9-10, 21-22, 53-59 | `docker volume inspect srcs_wp_data` |
| 12 | Must use **Docker named volumes**; bind mounts **not allowed** | Both volumes are declared under the top-level `volumes:` key (i.e. named volumes: `wp_data`, `db_data`), using the `local` driver with `driver_opts` so the volume's backing store is a specific host path | `srcs/docker-compose.yml` lines 53-65 | `docker volume ls` lists them as regular named volumes, not raw bind mounts in a service's `volumes:` list |
| 13 | Both named volumes must physically store data inside `/home/login/data` | `device: /home/mery/data/wordpress` and `device: /home/mery/data/mariadb` | `srcs/docker-compose.yml` lines 59, 65 | `docker volume inspect srcs_wp_data --format '{{.Options.device}}'` → `/home/mery/data/wordpress` |
| 14 | A `docker-network` connecting the containers | `inception_net`, a `bridge` network, referenced by all 3 services | `srcs/docker-compose.yml` lines 49-51 | `docker network inspect srcs_inception_net` shows all 3 containers attached |
| 15 | Containers must restart in case of a crash | `restart: always` on all 3 services | `srcs/docker-compose.yml` lines 6, 20, 38 | Kill MariaDB's PID 1 → container restarts automatically (verified, §24) |
| 16 | `network: host`, `--link`, `links:` are forbidden; the network line must be present | None of these are used anywhere; a custom bridge network is declared and used | `srcs/docker-compose.yml` | `grep -rn "network_mode\|--link\|links:" srcs/` → no matches |
| 17 | Containers must not run an infinite-loop command as entrypoint/CMD (`tail -f`, `bash`, `sleep infinity`, `while true`) | `nginx`'s CMD is `nginx -g "daemon off;"` (nginx's own documented foreground mode, not a hack); `mariadb`/`wordpress` entrypoints end with `exec mysqld ...` / `exec php-fpm8.2 -F`, replacing the shell process | `srcs/requirements/*/Dockerfile`, `tools/entrypoint.sh` | `grep -rn "tail -f\|sleep infinity\|while true" srcs/` → no matches; `docker top nginx` shows `nginx: master process` as PID 1, not a shell |
| 18 | "In your WordPress database, there must be two users, one of them being the administrator. The administrator's username can't contain admin/Admin or administrator/Administrator" | Entrypoint creates `mery_boss` (role `administrator`) via `wp core install`, then `mery_writer` (role `author`) via `wp user create` | `srcs/requirements/wordpress/tools/entrypoint.sh` lines 23-34, `srcs/.env` (`ADMIN_USER=mery_boss`, `WP_USER=mery_writer`) | `docker exec wordpress wp user list --allow-root --path=/var/www/html` (verified output, §24) |
| 19 | Configure a domain name pointing to the local IP; it must be `login.42.fr` | `mery.42.fr` resolves to `127.0.0.1` via `/etc/hosts` on the host; NGINX's certificate CN and `server_name` are both `mery.42.fr` | `/etc/hosts` (host-level, outside the repo — documented in `DEV_DOC.md`), `srcs/requirements/nginx/Dockerfile` line 11, `nginx.conf` line 13 | `curl -sk https://mery.42.fr/` returns `200` |
| 20 | The `latest` tag is prohibited | All `FROM` lines use the explicit tag `bookworm`, never `latest` | `srcs/requirements/*/Dockerfile` | `grep -rn "FROM" srcs/requirements/*/Dockerfile` → all say `debian:bookworm` |
| 21 | No password in Dockerfiles; mandatory to use environment variables and a `.env` file | No password/secret value appears in any Dockerfile; non-confidential config lives in `srcs/.env` | `srcs/requirements/*/Dockerfile`, `srcs/.env` | `grep -riE "password" srcs/requirements/*/Dockerfile` → no matches |
| 22 | Strongly recommended to use Docker secrets for confidential information; credentials found in the Git repo (outside secrets) fail the project | 4 Docker secrets (`db_root_password`, `db_password`, `credentials`, `wp_user_password`) sourced from `secrets/*.txt`, which is listed in `.gitignore` along with `srcs/.env` | `srcs/docker-compose.yml` lines 25-28, 43-45, 67-75; `.gitignore` | `docker exec wordpress ls /run/secrets/`; `git check-ignore -v secrets/db_password.txt` (once the repo is a Git repo) |
| 23 | NGINX must be the **only entrypoint** into the infrastructure, via **port 443 only**, TLS only | Only `nginx` publishes a host port (`443:443`); `wordpress` (9000) and `mariadb` (3306) expose ports only *inside* the Docker network, with no `ports:` mapping to the host | `srcs/docker-compose.yml` (only nginx has a `ports:` block) | `docker compose ps` → only nginx shows a `0.0.0.0:443->443` mapping |
| 24 (Ch. VI) | `README.md` at repo root: italicized first line with the required wording, Description, Instructions, Resources (incl. AI usage), and a Project description section comparing VM vs Docker, Secrets vs Env vars, Docker network vs Host network, Volumes vs Bind mounts — written in English | Present | `README.md` | Open the file; check the first line and section headers |
| 25 (Ch. VII) | `USER_DOC.md` — end user/administrator documentation | Present, covers services, start/stop, access, credentials, health checks | `USER_DOC.md` | Open the file |
| 26 (Ch. VII) | `DEV_DOC.md` — developer documentation | Present, covers setup-from-scratch, build/launch, container/volume management, data persistence | `DEV_DOC.md` | Open the file |
| 27 (Ch. VIII, optional) | Bonus: redis, ftp, static site, Adminer, 1 free-choice service — only evaluated if mandatory is perfect | **Not implemented** — out of scope, not requested, and the subject only grades bonus after a perfect mandatory part | — | — |

---

## 3. Complete Architecture

```text
                                   INTERNET / HOST BROWSER
                                            |
                                            |  HTTPS request to https://mery.42.fr
                                            |  (resolved to 127.0.0.1 via /etc/hosts)
                                            v
                                     HOST MACHINE (mery's VM)
                                            |
                                   published port 443/tcp
                                            |
                                            v
                       +---------------------------------------------+
                       |                container: nginx              |
                       |  image: nginx   (built from debian:bookworm) |
                       |  process: nginx master (PID 1) + worker(s)   |
                       |  listens 0.0.0.0:443, TLSv1.2/TLSv1.3 only   |
                       |  mounts volume  wp_data -> /var/www/html     |
                       +--------------------+--------------------------+
                                            |
                                 FastCGI over inception_net
                                 wordpress:9000 (container-internal only)
                                            v
                       +---------------------------------------------+
                       |              container: wordpress            |
                       |  image: wordpress (debian:bookworm)          |
                       |  process: php-fpm8.2 master (PID 1) + workers|
                       |  runs WordPress PHP application               |
                       |  mounts volume  wp_data -> /var/www/html     |
                       |  reads secrets: db_password, credentials,     |
                       |                 wp_user_password              |
                       +--------------------+--------------------------+
                                            |
                                 MySQL protocol over inception_net
                                 mariadb:3306 (container-internal only)
                                            v
                       +---------------------------------------------+
                       |               container: mariadb              |
                       |  image: mariadb (debian:bookworm)             |
                       |  process: mysqld (PID 1)                      |
                       |  database "wordpress", user "wp_user"          |
                       |  mounts volume  db_data -> /var/lib/mysql      |
                       |  reads secrets: db_root_password, db_password  |
                       +---------------------------------------------+

                    ================  Docker bridge network  ================
                    ==========   srcs_inception_net (all 3 containers)  =======

        Named volumes (Docker-managed, backed by fixed host paths):
          srcs_wp_data  -> /home/mery/data/wordpress   (WordPress core + wp-content)
          srcs_db_data  -> /home/mery/data/mariadb     (MariaDB's /var/lib/mysql)
```

### Explaining every arrow

**Browser → NGINX (port 443, HTTPS):**
- **Who initiates:** the browser (or `curl`), i.e. something *outside* Docker.
- **Protocol:** HTTPS (TLS 1.2 or 1.3 over TCP).
- **Port:** host port 443, published by `nginx`'s `ports: - "443:443"` in `docker-compose.yml`.
- **Internal or external:** this is the only *external* hop in the whole system — the
  only Docker port mapped to the host.
- **Why:** the subject requires NGINX to be "the only entrypoint into your
  infrastructure via port 443 only." No other container publishes any port.

**NGINX → WordPress (FastCGI, port 9000):**
- **Who initiates:** NGINX, when a request matches the `location ~ \.php$` block
  (`nginx.conf` line 28).
- **Protocol:** FastCGI (not HTTP) — a binary protocol for handing a request off to an
  application server.
- **Port:** `9000`, inside the Docker network only (`fastcgi_pass wordpress:9000;`).
  `wordpress:9000` is never published to the host — check `docker compose ps`: the
  `wordpress` row shows `9000/tcp` with no `0.0.0.0:` prefix, meaning it's reachable only
  from other containers on `inception_net`.
- **Why:** NGINX doesn't execute PHP itself (see §13); it needs to delegate to a PHP
  process manager.

**WordPress → MariaDB (MySQL protocol, port 3306):**
- **Who initiates:** WordPress's PHP code (via the `mysqli`/`pdo_mysql` extensions),
  every time a page load needs data (post content, options, users, etc.), and the
  `entrypoint.sh` script itself before that (for its `mysqladmin ping` readiness check
  and, on first boot, `wp core install`).
- **Protocol:** the MySQL/MariaDB wire protocol.
- **Port:** `3306`, again internal-only — `mariadb`'s row in `docker compose ps` shows
  `3306/tcp` with no host binding.
- **Why:** WordPress's actual content lives in MariaDB; PHP alone is just logic, not
  storage.

**Both data-plane connections (NGINX↔WordPress, WordPress↔MariaDB) are resolved by
Docker's internal DNS**, using the **service name** as hostname (`wordpress`, `mariadb`)
— see §16.

---

## 4. Every File in the Project

```text
File: Makefile
Path: /Makefile
Purpose: single entry point that builds and runs the whole stack via Docker Compose.
Subject requirement: "A Makefile is also required and must be located at the root of
  your directory. It has to build the Docker images using docker-compose.yml."
Used by: the student/evaluator, directly (`make`, `make down`, ...).
Depends on: srcs/docker-compose.yml, Docker Compose being installed, and (for `fclean`)
  sudo access to remove root-owned volume data.
What happens if removed: there is no single documented command to build/run the
  project; the subject requires this file to exist.
Important contents: DATA_DIR/COMPOSE variables, and 5 targets: all, down, clean,
  fclean, re (see §9).
```

```text
File: srcs/docker-compose.yml
Path: /srcs/docker-compose.yml
Purpose: declares the entire system — 3 services, 1 network, 2 volumes, 4 secrets.
Subject requirement: "You have to use docker compose." Also the source of the
  named-volume, network, restart-policy and secrets requirements.
Used by: the Makefile (`docker compose -f srcs/docker-compose.yml ...`).
Depends on: the three Dockerfiles it points to via `build:`, srcs/.env, and the 4
  files under secrets/.
What happens if removed: nothing can be built or started; this is the heart of the
  project.
Important contents: see §8 for the full line-by-line breakdown.
```

```text
File: srcs/.env
Path: /srcs/.env
Purpose: holds non-confidential runtime configuration read by Docker Compose
  (`env_file: - .env` in the wordpress/mariadb services) and injected as container
  environment variables.
Subject requirement: "It is mandatory to use environment variables. Also, it is
  mandatory to use a .env file to store environment variables."
Used by: wordpress and mariadb containers (their entrypoint.sh scripts read these as
  plain shell environment variables); NOT used by nginx (it needs no runtime config).
Depends on: nothing; it is the root configuration source.
What happens if removed: docker compose fails, or the containers start with unset
  variables (empty DB name, empty domain, etc.) and WordPress installation breaks.
Important contents: DOMAIN_NAME, MYSQL_DATABASE, MYSQL_USER, SITE_TITLE, ADMIN_USER,
  ADMIN_EMAIL, WP_USER, WP_USER_EMAIL. No passwords — see §18 for why.
```

```text
File: secrets/db_root_password.txt, secrets/db_password.txt,
      secrets/credentials.txt, secrets/wp_user_password.txt
Path: /secrets/*.txt
Purpose: one confidential value per file, mounted read-only inside the containers
  that need it, at /run/secrets/<name>.
Subject requirement: "it is strongly recommended that you use Docker secrets to
  store any confidential information."
Used by: mariadb (db_root_password, db_password), wordpress (db_password,
  credentials, wp_user_password) — via the `secrets:` list of each service in
  docker-compose.yml.
Depends on: nothing; created once locally (see DEV_DOC.md) and never committed
  (excluded via .gitignore).
What happens if removed: `docker compose up` fails immediately — Compose cannot
  start a service whose declared secret file doesn't exist on disk.
Important contents: a single line of random text each — a password, nothing else.
```

```text
File: .gitignore
Path: /.gitignore
Purpose: prevents srcs/.env and secrets/*.txt from ever being committed to Git.
Subject requirement: "any credentials, API keys, or passwords found in your Git
  repository (outside of properly configured secrets) will result in project
  failure."
Used by: git itself, at `git add`/`git status` time.
Depends on: nothing.
What happens if removed: the next `git add -A` would stage real passwords —
  automatic project failure per the subject's own wording.
Important contents: `secrets/*.txt`, `srcs/.env`.
```

```text
File: srcs/requirements/nginx/Dockerfile
Path: /srcs/requirements/nginx/Dockerfile
Purpose: builds the `nginx` image — Debian + nginx + a self-signed TLS certificate
  + the project's nginx.conf.
Subject requirement: "A Docker container that contains NGINX with TLSv1.2 or
  TLSv1.3 only."
Used by: `docker-compose.yml`'s `nginx.build: ./requirements/nginx`.
Depends on: debian:bookworm (pulled base image), conf/nginx.conf (copied in).
What happens if removed: there is no nginx image to build; `make` fails.
Important contents: see §7.1 line-by-line.
```

```text
File: srcs/requirements/nginx/conf/nginx.conf
Path: /srcs/requirements/nginx/conf/nginx.conf
Purpose: the actual nginx server configuration — TLS settings, routing to
  WordPress's PHP-FPM, static file serving.
Subject requirement: TLSv1.2/1.3-only HTTPS; NGINX as sole entrypoint.
Used by: the nginx process at startup (`COPY`'d to /etc/nginx/nginx.conf, read the
  moment `nginx -g "daemon off;"` runs).
Depends on: the certificate files nginx.conf points to (baked in by the Dockerfile),
  and `wordpress:9000` being reachable on the Docker network.
What happens if removed: image build still succeeds (file is COPY'd in, not
  generated at runtime) but if the file is empty/missing, nginx fails to start (no
  valid config).
Important contents: see §11.
```

```text
File: srcs/requirements/mariadb/Dockerfile
Path: /srcs/requirements/mariadb/Dockerfile
Purpose: builds the `mariadb` image — Debian + mariadb-server + the project's
  server config + entrypoint script.
Subject requirement: "A Docker container that contains MariaDB only, without
  nginx."
Used by: `docker-compose.yml`'s `mariadb.build: ./requirements/mariadb`.
Depends on: debian:bookworm, conf/50-server.cnf, tools/entrypoint.sh.
What happens if removed: no database container can be built.
Important contents: see §7.2.
```

```text
File: srcs/requirements/mariadb/conf/50-server.cnf
Path: /srcs/requirements/mariadb/conf/50-server.cnf
Purpose: MariaDB server configuration drop-in — sets bind-address, socket/PID
  paths, data directory.
Subject requirement: implicit — MariaDB must actually be reachable from the
  wordpress container over the network.
Used by: mysqld, read at every startup from
  /etc/mysql/mariadb.conf.d/50-server.cnf.
Depends on: nothing.
What happens if removed: MariaDB falls back to Debian's default config, which
  binds to 127.0.0.1 only — WordPress (a different container) would then be unable
  to connect at all.
Important contents: `bind-address = 0.0.0.0` (§15).
```

```text
File: srcs/requirements/mariadb/tools/entrypoint.sh
Path: /srcs/requirements/mariadb/tools/entrypoint.sh
Purpose: the container's PID 1 process — first-run database initialization
  (create DB, create the WordPress DB user, set the root password), then launches
  the real, long-running mysqld.
Subject requirement: "Read about PID 1 and the best practices for writing
  Dockerfiles"; no infinite-loop hacky patches; secrets-based passwords.
Used by: launched directly as the container's ENTRYPOINT.
Depends on: /run/secrets/db_root_password, /run/secrets/db_password (Docker
  secrets), $MYSQL_DATABASE/$MYSQL_USER (from .env via env_file).
What happens if removed: the mariadb container has no ENTRYPOINT and cannot start
  (Dockerfile build itself would fail, since it COPY's this file in and chmod +x's
  it).
Important contents: see §5.1 line-by-line.
```

```text
File: srcs/requirements/mariadb/.dockerignore
Path: /srcs/requirements/mariadb/.dockerignore
Purpose: excludes `.git` and `*.md` from the Docker build context sent to the
  daemon when building the mariadb image.
Subject requirement: none directly; general Docker hygiene, and matches the
  example directory layout shown in the subject.
Used by: the `docker build` step (client-side, before the daemon ever sees the
  files).
Depends on: nothing.
What happens if removed: no functional difference in this repo today (there is no
  `.git` or `*.md` file inside `srcs/requirements/mariadb/`), it's a no-op safety
  net.
Important contents: `.git`, `*.md`.
```

```text
File: srcs/requirements/wordpress/Dockerfile
Path: /srcs/requirements/wordpress/Dockerfile
Purpose: builds the `wordpress` image — Debian + PHP 8.2-FPM + its required
  extensions + WP-CLI + the actual WordPress source tree.
Subject requirement: "A Docker container that contains WordPress + php-fpm (it
  must be installed and configured) only, without nginx."
Used by: `docker-compose.yml`'s `wordpress.build: ./requirements/wordpress`.
Depends on: debian:bookworm, conf/www.conf, tools/entrypoint.sh, and two files
  downloaded at build time (wp-cli.phar, WordPress's own tarball).
What happens if removed: no WordPress/PHP container can be built.
Important contents: see §7.3.
```

```text
File: srcs/requirements/wordpress/conf/www.conf
Path: /srcs/requirements/wordpress/conf/www.conf
Purpose: the PHP-FPM pool configuration — which user PHP-FPM runs as, which port
  it listens on, and its worker-process model.
Subject requirement: "WordPress + php-fpm (it must be installed and configured)".
Used by: php-fpm8.2, read from /etc/php/8.2/fpm/pool.d/www.conf at startup.
Depends on: nothing.
What happens if removed: PHP-FPM falls back to Debian's stock pool config, which
  listens on a Unix socket instead of TCP port 9000 — NGINX's
  `fastcgi_pass wordpress:9000;` would then fail to connect (a Unix socket isn't
  reachable across containers the way a TCP port is).
Important contents: see §13.
```

```text
File: srcs/requirements/wordpress/tools/entrypoint.sh
Path: /srcs/requirements/wordpress/tools/entrypoint.sh
Purpose: the container's PID 1 process — waits for MariaDB, installs and
  configures WordPress on first boot (including creating the required second
  user), fixes file ownership, then launches php-fpm in the foreground.
Subject requirement: two WordPress users (one admin, correctly named); WordPress
  "installed and configured"; no infinite-loop hacks; secrets-based passwords.
Used by: launched directly as the container's ENTRYPOINT.
Depends on: /run/secrets/db_password, /run/secrets/credentials,
  /run/secrets/wp_user_password, and $MYSQL_USER/$MYSQL_DATABASE/$DOMAIN_NAME/
  $SITE_TITLE/$ADMIN_USER/$ADMIN_EMAIL/$WP_USER/$WP_USER_EMAIL from `.env`.
What happens if removed: the wordpress container cannot start (no ENTRYPOINT).
Important contents: see §5.2 line-by-line.
```

```text
File: README.md, USER_DOC.md, DEV_DOC.md
Path: /README.md, /USER_DOC.md, /DEV_DOC.md
Purpose: the three mandatory documentation files (project overview + design
  rationale, end-user guide, developer/setup guide).
Subject requirement: Chapter VI ("Readme Requirements") and Chapter VII
  ("Prerequisites for validation").
Used by: anyone reviewing or evaluating the project.
Depends on: nothing technically, but must accurately describe the real
  implementation.
What happens if removed: the subject explicitly lists these as required files for
  validation — their absence is itself a failed requirement.
Important contents: see the Ch. VI/VII rows in §2.
```

```text
File: en.subject.pdf
Path: /en.subject.pdf
Purpose: the subject itself — the specification this whole project (and this
  document) is graded against.
Subject requirement: n/a — this *is* the source of the requirements.
Used by: the student, for reference; not read by any script or container.
```

```text
File: .claude/settings.local.json
Path: /.claude/settings.local.json
Purpose: local tool-permission settings for the Claude Code assistant session used
  to audit/build this project. Not part of the Inception application at all.
Subject requirement: none — irrelevant to grading; it is tooling metadata, not
  project source.
Used by: the Claude Code CLI only.
What happens if removed: no effect whatsoever on the running stack.
```

---

## 5. Line-by-Line Code Explanation

### 5.1 `srcs/requirements/mariadb/tools/entrypoint.sh`

```bash
#!/bin/bash
set -e
```
**What:** shebang + "exit immediately if any command fails."
**Why:** database initialization is not something that should silently half-succeed —
if `mysql_install_db` or the `CREATE USER` step fails, we want the container to fail
loudly (and, thanks to `restart: always`, retry) rather than start a broken `mysqld`
that looks fine but has no `wp_user`.
**When:** parsed once, at the very start of the script.
**By whom:** `bash`, since the container's ENTRYPOINT is `["/entrypoint.sh"]` and the
file starts with `#!/bin/bash`.

```bash
MYSQL_ROOT_PASSWORD=$(cat /run/secrets/db_root_password)
MYSQL_PASSWORD=$(cat /run/secrets/db_password)
```
**What:** reads the two Docker secrets mounted for this container into shell variables.
**Why:** the actual password *values* must never appear in the Dockerfile, in
`docker-compose.yml`, or in `.env` — only the *mechanism* to fetch them
(`/run/secrets/<name>`) is hardcoded. This is precisely the "Secrets vs Environment
Variables" distinction the README is required to discuss (see §18).
**When:** at every container start, before anything else needs a password.
**By whom:** this script only — `mysqld` itself never sees these as env vars, they're
passed as literal SQL/CLI arguments a few lines below.
**Dependencies:** `docker-compose.yml`'s `mariadb.secrets: [db_root_password, db_password]`
must list these names, and `secrets:` at the top level must map them to real files.

```bash
mkdir -p /run/mysqld
chown -R mysql:mysql /run/mysqld
```
**What:** creates the runtime directory MariaDB uses for its PID file and Unix socket,
and makes sure the `mysql` system user owns it.
**Why:** `/run` is normally an in-memory tmpfs that starts empty in a fresh container —
without this, `mysqld` cannot create `/run/mysqld/mysqld.sock` (used for local socket
auth, e.g. by `mysqladmin shutdown` below) and fails to start entirely.
**When:** every container start (cheap, idempotent).
**By whom:** the entrypoint, running as root (no `USER` directive in the Dockerfile).

```bash
if [ ! -d "/var/lib/mysql/mysql" ]; then
```
**What:** checks whether MariaDB's own internal `mysql` system database already exists
inside the data directory.
**Why:** this is the **first-run detector**. `/var/lib/mysql` is the mount point of the
`db_data` named volume; on a brand-new volume it's empty, so this is `true` only the very
first time a given volume is used. On every subsequent restart, `mysql_install_db` has
already run and this whole block is skipped — meaning the database, its users and their
passwords survive container recreation.
**When:** every start, evaluated once.
**Depends on:** the `db_data` volume's actual on-disk emptiness. **Important caveat
found and fixed during the audit:** Debian's `mariadb-server` package pre-populates
`/var/lib/mysql` during `apt-get install` at *build* time. Left alone, Docker's
"copy image content into an empty volume on first mount" behavior would silently seed a
fresh volume with that unconfigured database, making this `if` false on the very first
run and skipping our `wp_user` creation entirely. The Dockerfile therefore ends its
`RUN apt-get install ...` line with `rm -rf /var/lib/mysql/*` specifically so the image
itself has an empty `/var/lib/mysql`, and this check behaves as intended.

```bash
    chown -R mysql:mysql /var/lib/mysql
    mysql_install_db --user=mysql --basedir=/usr --datadir=/var/lib/mysql > /dev/null
```
**What:** fixes ownership of the (now populated by the volume mount) data directory,
then runs MariaDB's own bootstrap tool to create the base system tables (`mysql`,
`performance_schema`, `sys`, ...).
**Why:** a fresh volume has no database at all; this is how one gets created. `> /dev/null`
suppresses the (very verbose, uninteresting) stdout of this tool — stderr is left
untouched, so real errors are still visible in `docker logs mariadb`.
**When:** only on first run for a given volume.
**Result:** `/var/lib/mysql/mysql/` now exists, containing MariaDB's own bootstrap data.

```bash
    mysqld --user=mysql &
    pid="$!"
```
**What:** starts a **temporary** MariaDB server in the background, and remembers its PID.
**Why:** to run the `CREATE DATABASE`/`CREATE USER` SQL below, MariaDB has to actually be
running and accepting connections — but the *real*, long-lived server for the container
is the one started later via `exec`. This temporary instance exists only to perform
one-time setup, then gets shut down cleanly before the real one takes over as PID 1.
**When:** first run only (inside the `if` block).
**By whom:** bash, backgrounding the `mysqld` binary as a child process.

```bash
    until mysqladmin ping --silent; do
        sleep 1
    done
```
**What:** a bounded wait loop — repeatedly asks the just-started temporary server "are
you accepting connections yet?" until it says yes.
**Why:** `mysqld` takes a moment to initialize its buffer pool, logs, etc. before it can
accept connections; running `CREATE DATABASE` before that would just error out.
**Important distinction from the subject's forbidden patterns:** this is **not** the
`while true`/`sleep infinity` pattern the subject bans. Those are banned because they are
used *as the container's entire long-running command*, keeping a container "alive" with
no real process for it to supervise. This loop is a short, terminating readiness check
that runs for at most a couple of seconds during setup, then the script moves on — the
container's actual long-running process is the later `exec mysqld`.

```bash
    mysql -u root <<EOF
CREATE DATABASE IF NOT EXISTS \`${MYSQL_DATABASE}\`;
CREATE USER IF NOT EXISTS \`${MYSQL_USER}\`@'%' IDENTIFIED BY '${MYSQL_PASSWORD}';
GRANT ALL PRIVILEGES ON \`${MYSQL_DATABASE}\`.* TO \`${MYSQL_USER}\`@'%';
ALTER USER 'root'@'localhost' IDENTIFIED BY '${MYSQL_ROOT_PASSWORD}';
FLUSH PRIVILEGES;
EOF
```
**What:** one batch of SQL, piped into the `mysql` client via a heredoc, executed as
`root` (connecting locally through the Unix socket — a fresh install allows this without
a password, via the `unix_socket` auth plugin).
- `CREATE DATABASE IF NOT EXISTS wordpress;` — creates the schema WordPress will use.
- `CREATE USER IF NOT EXISTS wp_user@'%' IDENTIFIED BY '<secret>';` — creates the
  application's database user, allowed to connect **from any host** (`'%'`) — necessary
  because it connects from a *different container* (`wordpress`), which has its own IP
  on `inception_net`, not `localhost`.
- `GRANT ALL PRIVILEGES ON wordpress.* TO wp_user@'%';` — scopes that user's power to
  only the `wordpress` database, nothing else on the server.
- `ALTER USER 'root'@'localhost' IDENTIFIED BY '<secret>';` — sets a real root password
  (a fresh install leaves root passwordless via socket auth).
- `FLUSH PRIVILEGES;` — reloads the in-memory privilege tables so the grants take effect
  immediately (mostly a safety habit here since `CREATE USER`/`GRANT` already apply
  immediately in MariaDB, but it's the standard, expected idiom).
**Why:** this directly implements the subject's "two users… administrator" requirement
— at the *database* level it's one application user with scoped privileges (`wp_user`)
plus `root`; at the *WordPress application* level (see §5.2) it's the actual two
WordPress accounts the subject is really asking about.
**By whom:** the `mysql` CLI client, talking to the temporary background `mysqld`.

```bash
    mysqladmin -u root -p"${MYSQL_ROOT_PASSWORD}" shutdown
    wait "$pid"
fi
```
**What:** cleanly shuts down the temporary server (now using the just-set root
password), then waits for its process to actually exit before continuing.
**Why:** if the temporary instance were still holding the data directory lock/socket
when we try to `exec` the real one, the real `mysqld` would fail to bind — `wait`
guarantees a clean handoff.
**Result:** the `if` block, and first-run initialization, is finished. `fi` closes it.

```bash
exec mysqld --user=mysql
```
**What:** replaces the current process (this bash script, PID 1) with `mysqld` itself,
via `exec`.
**Why:** this is the "PID 1 best practice" the subject explicitly points to. If this
were just `mysqld --user=mysql` (without `exec`), bash would remain PID 1 with `mysqld`
as its child — Docker's stop signals (SIGTERM) would go to bash, not to `mysqld`,
which may not forward them correctly, causing slow/unclean shutdowns. With `exec`,
`mysqld` **becomes** PID 1 directly, so Docker's signals reach it immediately, and
`docker top mariadb` shows `mysqld` (verified: PID 1 is `mysqld` in the running
container, see §24).
**When:** every single container start (first run and all subsequent restarts) — this
line always executes; only the block above it is conditional.
**Result:** this is now the container's one and only long-running process, the thing
`restart: always` supervises.

### 5.2 `srcs/requirements/wordpress/tools/entrypoint.sh`

```bash
#!/bin/bash
set -e

MYSQL_PASSWORD=$(cat /run/secrets/db_password)
ADMIN_PASSWORD=$(cat /run/secrets/credentials)
WP_USER_PASSWORD=$(cat /run/secrets/wp_user_password)
```
**What/Why:** same pattern as the MariaDB script — read this container's three secrets
into shell variables at the top. Note this container does **not** read
`db_root_password` at all: it never needs MariaDB's root account, only the scoped
`wp_user` account, following least privilege (this was a deliberate simplification made
during the audit — the original version's readiness check used `root`, which needlessly
widened what secrets the WordPress container had access to).

```bash
mkdir -p /run/php
```
**What/Why:** php-fpm needs `/run/php` to exist for its own runtime files, same reasoning
as MariaDB's `/run/mysqld` above.

```bash
until mysqladmin ping -h mariadb -u "$MYSQL_USER" -p"$MYSQL_PASSWORD" --silent; do
    echo "Waiting for MariaDB..."
    sleep 3
done
```
**What:** waits until it can successfully authenticate to the **mariadb container**, by
hostname, as `wp_user`.
**Why:** `depends_on: - mariadb` in `docker-compose.yml` only guarantees *start order*
(mariadb's container is created first), not that MariaDB has finished initializing and
is ready to accept authenticated connections — that can take a couple of seconds (see
§19). Without this loop, `wp config create`/`wp core install` below would race MariaDB's
own startup and fail intermittently.
**By whom:** the `mysqladmin` client (from the `mariadb-client` package installed in this
image), resolving the hostname `mariadb` via Docker's internal DNS (§16).
**Same non-infinite-loop distinction as §5.1** applies: this loop terminates as soon as
MariaDB answers, which normally takes a few seconds.

```bash
if [ ! -f /var/www/html/wp-config.php ]; then
```
**What:** the first-run detector for WordPress — mirrors MariaDB's directory check, but
against a file instead. `/var/www/html` is the mount point of the `wp_data` volume.
**Why:** ensures `wp core install` (which would otherwise error out or duplicate data)
only runs the very first time this volume is used.

```bash
    wp config create --allow-root \
        --dbname="$MYSQL_DATABASE" \
        --dbuser="$MYSQL_USER" \
        --dbpass="$MYSQL_PASSWORD" \
        --dbhost="mariadb:3306" \
        --path='/var/www/html'
```
**What:** WP-CLI writes `wp-config.php` — WordPress's own configuration file — with the
database connection details.
**Why:** WordPress needs to know which database/user/host to use *before* it can install
anything. `--dbhost="mariadb:3306"` is the concrete proof of container-to-container
communication by service name (§16). `--allow-root` is required because this script runs
as root inside the container (no `USER` directive) and WP-CLI refuses to run as root by
default as a safety guard meant for real multi-user servers, which doesn't apply here.

```bash
    wp core install --allow-root \
        --url="$DOMAIN_NAME" \
        --title="$SITE_TITLE" \
        --admin_user="$ADMIN_USER" \
        --admin_password="$ADMIN_PASSWORD" \
        --admin_email="$ADMIN_EMAIL" \
        --path='/var/www/html'
```
**What:** runs WordPress's actual installer — creates every core database table
(`wp_posts`, `wp_options`, `wp_users`, ...) inside the `wordpress` schema, and creates the
**first** WordPress user, `mery_boss`, with the `administrator` role.
**Why:** this satisfies "WordPress + php-fpm (it must be installed and configured)" —
this is the literal installation step — and half of "there must be two users, one of
them being the administrator." `$ADMIN_USER` is `mery_boss` (from `.env`), which does not
contain `admin`/`Admin`/`administrator`/`Administrator` as required.

```bash
    wp user create "$WP_USER" "$WP_USER_EMAIL" --allow-root \
        --role=author \
        --user_pass="$WP_USER_PASSWORD" \
        --path='/var/www/html'
fi
```
**What:** creates the **second** required WordPress user, `mery_writer`, with the
non-administrator `author` role.
**Why:** completes the "two users, one of them being the administrator" requirement —
the second user is deliberately *not* an administrator, satisfying the spirit of the
rule (one privileged account, one not).

```bash
chown -R www-data:www-data /var/www/html
```
**What:** recursively hands ownership of the entire WordPress tree to the `www-data`
user/group.
**Why:** `wp-cli` above ran as root, so every file it wrote (or that came from the
WordPress tarball baked into the image) is root-owned. But php-fpm's worker processes
run as `www-data` (per `www.conf`, §13) — without this line, WordPress could not write
`wp-content/uploads` (media library), install plugins/themes, or self-update, because a
non-root process cannot write into root-owned files. **This line runs on every
container start, not just first-run**, which matters: it re-asserts correct ownership
even after a restart, and it is the actual fix (found during the audit) for what an
earlier, less careful version of this project worked around with a blanket, insecure
`chmod -R 777` on the host directory from the `Makefile` instead of fixing ownership at
the source.

```bash
exec php-fpm8.2 -F
```
**What:** replaces this script with `php-fpm8.2` running in the foreground (`-F`),
becoming PID 1.
**Why:** identical PID-1/signal-handling reasoning as MariaDB's `exec mysqld` above.
`-F` is required because php-fpm daemonizes (forks to background and detaches) by
default — without `-F`, the `exec` would replace PID 1 with a process that immediately
backgrounds itself and exits, leaving the container with no foreground process and
Docker would consider it stopped.

---

## 6. Docker — Deep but Simple

| Concept | What it means here |
|---|---|
| **Image** | A read-only template — filesystem layers plus metadata (entrypoint, exposed ports, env). `nginx`, `wordpress`, `mariadb` are the three images this project builds. |
| **Container** | A running instance of an image: the image's filesystem plus a writable layer on top, plus an isolated process tree, network stack, and mount namespace. `docker compose ps` currently shows 3 running containers, one per image. |
| **Dockerfile** | The recipe used to *build* an image — a sequence of instructions (`FROM`, `RUN`, `COPY`, ...) each producing one filesystem layer. |
| **Build** | `docker compose ... --build` (triggered by `make`) reads each Dockerfile and produces an image. Happens on the *host's* Docker daemon, not inside any running container. |
| **Run** | Starting a container from an image — Compose does this for all 3 services when you run `make`. |
| **Compose** | The tool that turns one YAML file (`srcs/docker-compose.yml`) describing multiple services/networks/volumes into the right sequence of build/create/start operations. |
| **Service** | One entry under `services:` in the compose file (`nginx`, `wordpress`, `mariadb`) — the "desired state" for one container. |
| **Container lifecycle** | created → started → (running) → stopped/crashed → (restarted, because `restart: always`) → ... `docker inspect <name> --format '{{.State.Status}}'` shows the current state. |
| **Volume** | Storage that lives *outside* any single container's writable layer, managed by Docker, so it survives container deletion. `wp_data`, `db_data` here. |
| **Network** | A virtual switch containers plug into; `inception_net` here, a `bridge` network. |
| **Ports** | `ports: - "443:443"` maps a *host* port to a *container* port — the only such mapping in this project. Every other inter-container connection uses `EXPOSE`d container-internal ports (`9000`, `3306`) that are never mapped to the host. |
| **Environment variables** | Key/value pairs injected into a container's process environment — this project's non-secret config, from `srcs/.env` via `env_file:`. |
| **ENTRYPOINT** | The fixed, non-overridable "main command" of an image — `/entrypoint.sh` for mariadb/wordpress, implicit `nginx` binary invocation via CMD for nginx. |
| **CMD** | The default arguments to ENTRYPOINT (or the whole command, if no ENTRYPOINT is set) — `nginx`'s Dockerfile uses `CMD ["nginx", "-g", "daemon off;"]` with *no* ENTRYPOINT, so this is the entire startup command. |
| **PID 1** | The first process inside a container's own PID namespace. Whatever the container's real workload is (`mysqld`, `php-fpm8.2`, `nginx`) is made PID 1 via `exec` or by being the direct CMD — see §5 and §21. |
| **Container filesystem** | A stack of read-only image layers plus one writable layer, presented to the container as if it were a single, ordinary filesystem (technically a Linux OverlayFS). |
| **Container isolation** | Achieved with Linux namespaces + cgroups, not virtualization — see §21. |

### Build time vs. runtime — why this distinction matters for the evaluation

- **Build time** = everything that happens while `docker build` (invoked internally by
  `docker compose ... --build`) processes a Dockerfile: installing packages, downloading
  WordPress/WP-CLI, generating the self-signed TLS certificate, copying config files in.
  The result is a static image; none of this repeats on every container start.
- **Runtime** = everything that happens when a container from that image is actually
  started: `entrypoint.sh` running, MariaDB initializing its data directory (or not, if
  already initialized), WordPress installing (or not), the long-running process
  (`mysqld`/`php-fpm8.2`/`nginx`) actually serving traffic.

Concretely in this project: the TLS certificate is generated **at build time**
(`RUN openssl req ...` in the nginx Dockerfile) — it's baked into the image and identical
across container restarts (a rebuild is the only thing that regenerates it). WordPress's
`wp-config.php` and the MariaDB database, by contrast, are created **at first
container-runtime**, and after that persist in the volume — a mere container restart
(without rebuilding) does not recreate them; only a truly empty volume triggers that
code path again.

---

## 7. Dockerfile Explanation

### 7.1 `srcs/requirements/nginx/Dockerfile`

```dockerfile
FROM debian:bookworm
```
Base image. Debian 12 "Bookworm", the penultimate stable Debian release (§2, row 4).
Explicit tag, never `latest`.

```dockerfile
RUN apt-get update && apt-get install -y --no-install-recommends \
    nginx openssl && \
    rm -rf /var/lib/apt/lists/*
```
Installs nginx itself and `openssl` (needed to generate the certificate, next step).
`--no-install-recommends` keeps the image smaller by skipping optional suggested
packages. `rm -rf /var/lib/apt/lists/*` deletes the downloaded package index after
install — it's dead weight once packages are installed, so removing it shrinks the
final image layer.
*Build time*: this whole layer is baked once; it does not re-run at container start.

```dockerfile
RUN mkdir -p /etc/nginx/ssl && \
    openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout /etc/nginx/ssl/inception.key \
    -out /etc/nginx/ssl/inception.crt \
    -subj "/C=MA/ST=Casablanca/L=Casablanca/O=42/OU=42/CN=mery.42.fr"
```
Generates a **self-signed** TLS certificate/key pair directly into the image.
- `-x509`: output a self-signed certificate (not a signing request).
- `-nodes`: don't encrypt the private key with a passphrase (nginx must be able to read
  it unattended at startup).
- `-newkey rsa:2048`: generate a fresh 2048-bit RSA key.
- `-days 365`: valid for one year.
- `-subj ".../CN=mery.42.fr"`: the certificate's Common Name matches the project's
  domain, so a browser comparing the cert to the URL it visited (`mery.42.fr`) sees a
  match (it will still warn because the cert isn't signed by a trusted CA — expected and
  acceptable for this project, see §12).
*Build time*: the cert is fixed the moment the image is built; it does not regenerate on
every container start (a real evaluator question — see §22).

```dockerfile
COPY conf/nginx.conf /etc/nginx/nginx.conf
```
Overwrites Debian's default nginx config with this project's own (§11).

```dockerfile
EXPOSE 443
```
Documents (does not open by itself) that this image expects to be used on port 443.
Purely informational/metadata — the actual publishing to the host happens in
`docker-compose.yml`'s `ports:`.

```dockerfile
CMD ["nginx", "-g", "daemon off;"]
```
No `ENTRYPOINT` is set for this image, so `CMD` is the entire startup command.
`daemon off;` tells nginx to stay in the **foreground** instead of its default behavior
of forking into the background — this is nginx's own documented way to be PID-1-friendly
in a container; it is functionally similar in spirit to `exec` in the other two
Dockerfiles, just achieved through nginx's own flag instead of a wrapper script.
*Runtime*: this is what actually runs, every time the container starts, forever (until
stopped) — the container's one long-lived process.
*If removed*: no default command — the container would exit immediately.

### 7.2 `srcs/requirements/mariadb/Dockerfile`

```dockerfile
FROM debian:bookworm
```
Same base as nginx — consistency simplifies maintenance (one Debian version to reason
about across the whole project), though the subject allows choosing per-service.

```dockerfile
RUN apt-get update && apt-get install -y --no-install-recommends mariadb-server && \
    rm -rf /var/lib/apt/lists/* && \
    rm -rf /var/lib/mysql/*
```
Installs `mariadb-server`. The final `rm -rf /var/lib/mysql/*` is the fix described in
§5.1 for the volume-seeding pitfall — without it, Debian's postinst-initialized,
unconfigured database would silently end up inside the named volume on first mount,
bypassing `entrypoint.sh`'s own setup logic entirely (this was an actual bug caught and
fixed by rebuilding from a wiped volume and observing `wp_user` didn't exist — see §24).

```dockerfile
COPY conf/50-server.cnf /etc/mysql/mariadb.conf.d/50-server.cnf
COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh
```
Copies in the server config and the entrypoint script, then makes the script
executable (`COPY` does not preserve/set the execute bit reliably across all contexts,
so this is done explicitly).

```dockerfile
EXPOSE 3306
```
Documents the MySQL protocol port. Never mapped to the host (§2, row 23).

```dockerfile
ENTRYPOINT ["/entrypoint.sh"]
```
Unlike nginx, this image *does* set an explicit ENTRYPOINT — the script from §5.1. No
`CMD` is set, so the script runs with no extra default arguments.
*If removed*: the image would have no default process; `docker compose up` would create
the container but it would exit instantly.

### 7.3 `srcs/requirements/wordpress/Dockerfile`

```dockerfile
FROM debian:bookworm
```
Same base, same reasoning as above.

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
- `ca-certificates`: trusted root certificates, needed so `wget https://...` below can
  verify HTTPS downloads.
- `wget`: used twice below, to fetch WP-CLI and WordPress itself.
- `mariadb-client`: provides the `mysqladmin`/`mysql` binaries used by
  `entrypoint.sh`'s readiness-wait loop.
- `php8.2-fpm`: the actual PHP FastCGI Process Manager — this is what "php-fpm (it must
  be installed and configured)" refers to.
- The remaining `php8.2-*` packages are PHP extensions WordPress core (and common
  plugins/themes) require: `mysqli` (talk to MariaDB), `curl` (HTTP requests, e.g.
  update checks / REST calls), `gd` (image processing for media), `mbstring`
  (multi-byte string handling — required by WP core), `xml`/`soap` (XML parsing, some
  WP/plugin features), `intl` (internationalization), `zip` (plugin/theme
  install/update, which are shipped as zip archives).
Confirmed at build time: this exact set was sufficient — the container installed and
ran WordPress successfully with no missing-extension errors (see §24).

```dockerfile
RUN wget -q https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar \
    && chmod +x wp-cli.phar \
    && mv wp-cli.phar /usr/local/bin/wp
```
Downloads WP-CLI (the official command-line tool for installing/configuring
WordPress) as a single `.phar` file, makes it executable, and installs it as `/usr/local/bin/wp`
so it's available as a plain `wp` command. This is *not* a forbidden "ready-made image
pull" — it's a single executable script fetched during our own image build, same
category as downloading any dependency via a package manager.

```dockerfile
WORKDIR /var/www/html
```
Sets the working directory for all subsequent instructions (and the default working
directory at container start) to `/var/www/html` — the same path the `wp_data` volume
is mounted at in `docker-compose.yml`, and the same document root nginx uses.

```dockerfile
RUN wget -q https://wordpress.org/latest.tar.gz \
    && tar -xzf latest.tar.gz --strip-components=1 \
    && rm latest.tar.gz
```
Downloads the official WordPress source tarball directly from wordpress.org and
extracts it into `/var/www/html` (`--strip-components=1` drops the tarball's own
top-level `wordpress/` directory so the files land directly in `/var/www/html`, not
`/var/www/html/wordpress/`). This is how "WordPress... installed" is satisfied at the
*file* level — the actual database-level "installed" step happens later, at container
runtime, via `wp core install` in `entrypoint.sh`.

```dockerfile
COPY conf/www.conf /etc/php/8.2/fpm/pool.d/www.conf
```
Installs this project's PHP-FPM pool config (§13), overwriting Debian's default.

```dockerfile
COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 9000

ENTRYPOINT ["/entrypoint.sh"]
```
Same pattern as MariaDB: copy in the entrypoint, make it executable, document the
FastCGI port (9000, never published to the host), set it as ENTRYPOINT.

---

## 8. Docker Compose — Complete Explanation

Full file recap (also shown in §4):

```yaml
services:
  nginx:
    build: ./requirements/nginx
    image: nginx
    container_name: nginx
    restart: always
    ports:
      - "443:443"
    volumes:
      - wp_data:/var/www/html
    networks:
      - inception_net
    depends_on:
      - wordpress
  ...
```

| Key | Meaning here | Why used | What happens if removed |
|---|---|---|---|
| `services:` | Top-level map of the 3 containers to run | Required by Compose — this *is* the system description | Nothing would be defined; `docker compose up` would have nothing to do |
| `nginx:` / `wordpress:` / `mariadb:` (service name) | Also becomes the DNS hostname other containers use to reach it on `inception_net` | This is exactly how `fastcgi_pass wordpress:9000;` and `--dbhost="mariadb:3306"` resolve (§16) | Every internal hostname reference (`wordpress`, `mariadb`) would break |
| `build: ./requirements/<svc>` | Tells Compose to build an image from that directory's Dockerfile instead of pulling one | Required — the subject forbids pulling ready-made images | Compose would try to *pull* an image named after the service instead of building one — and fail, since no such image exists on any registry |
| `image: nginx` / `wordpress` / `mariadb` | Names the built image explicitly | Guarantees the image name equals the service name (subject requirement #2 in §2), instead of Compose's default `<project>-<service>` naming (verified: without this, images were literally named `srcs-nginx` etc. — an earlier bug fixed during the audit) | Compose would fall back to auto-naming, e.g. `srcs-nginx`, which does not match the service name |
| `container_name: nginx` | Fixes the container's own name (not just the image's) | Convenience — lets `docker exec nginx ...`, `docker logs nginx` etc. use a short, predictable name instead of Compose's auto-generated one | Compose would auto-name it `srcs-nginx-1`; harmless but less convenient |
| `restart: always` | Restart policy | Subject requirement: "Your containers have to restart in case of a crash." `always` also covers "restart in case of a crash" (a strict superset — it additionally restarts after a manual stop or host reboot) | No `restart:` = default `no` — a crashed container would just stay dead until manually restarted |
| `ports: - "443:443"` | Publishes container port 443 to host port 443 | This is the **only** such mapping in the whole file — it is what makes NGINX "the only entrypoint into your infrastructure via port 443 only" | No published port at all — the site would be unreachable from the host/browser |
| `volumes: - wp_data:/var/www/html` | Mounts the named volume `wp_data` at that path inside the container | nginx needs the *same* WordPress files WordPress/PHP-FPM writes, so it can serve static assets (images, CSS, JS) directly without going through PHP at all, and so `SCRIPT_FILENAME` in the FastCGI params resolves to a real file | nginx would have no files to serve — every request, even for a `.css` file, would 404 |
| `networks: - inception_net` | Attaches the container to the custom bridge network | Required — subject explicitly bans `network_mode: host`/`--link`; a real user-defined network is mandatory and must appear in the compose file | Containers would fall back to Docker's *default* bridge network, where automatic DNS-by-service-name does **not** work — `wordpress`/`mariadb` hostnames would stop resolving |
| `depends_on: - wordpress` (nginx) / `- mariadb` (wordpress) | Start-order hint | Ensures Compose creates/starts mariadb → wordpress → nginx in that order, so e.g. nginx isn't racing to start before wordpress's container even exists | Compose might start containers in an arbitrary order; the internal readiness-wait loops in the entrypoint scripts (§5) are what actually guarantee correctness regardless, but ordering still helps avoid unnecessary restart churn |
| `env_file: - .env` (wordpress, mariadb) | Loads every `KEY=VALUE` line from `srcs/.env` as container environment variables | This *is* the "mandatory to use environment variables… mandatory to use a .env file" requirement | Those containers would start with none of `$MYSQL_DATABASE`, `$DOMAIN_NAME`, etc. set — `entrypoint.sh` would create an empty-named database, install WordPress with a blank title, etc. |
| `secrets: - db_password - credentials - ...` (per service) | Grants *that* container access to *those* named secrets only, mounted at `/run/secrets/<name>` | Least privilege: mariadb never receives `wp_user_password` (it doesn't need it), wordpress never receives `db_root_password` (see §5.2) | The listed secret files wouldn't be mounted; `cat /run/secrets/...` in the entrypoint would fail (`set -e` then aborts the container start) |
| `networks: inception_net: driver: bridge` (top-level) | Declares the actual network object | `bridge` is Docker's standard isolated virtual-LAN driver for a single host — exactly what's needed here (no multi-host requirement) | No network exists to attach to; Compose would error |
| `volumes: wp_data: / db_data: driver: local, driver_opts: {type: none, o: bind, device: ...}` (top-level) | Declares both **named volumes**, using the `local` driver's bind-mount option so their storage lives at a specific host path | Satisfies *two* subject requirements simultaneously: "must use Docker named volumes, bind mounts not allowed" (it's declared as a first-class named volume, referenced by name) *and* "must store their data inside /home/login/data" (Docker's default named-volume location is `/var/lib/docker/volumes/...`, which does **not** satisfy that path requirement — `driver_opts` is what redirects a named volume's actual storage to `/home/mery/data/...`) | Without `driver_opts`, the volumes would still be valid named volumes but would live under `/var/lib/docker/volumes/`, not `/home/mery/data` — failing that specific requirement |
| `secrets: <name>: file: ../secrets/<file>.txt` (top-level) | Declares each secret as a `file`-type secret, sourced from a path on the host relative to `srcs/docker-compose.yml` | This is the actual mechanism that reads a local file and exposes its *contents* (not the file itself, not its path) inside the container at `/run/secrets/<name>` | `docker compose up` fails outright if the referenced file doesn't exist — a hard requirement to have created `secrets/*.txt` first (documented in `DEV_DOC.md`) |

---

## 9. Makefile — Evaluation-Level Explanation

```makefile
DATA_DIR = /home/mery/data
COMPOSE = docker compose -f srcs/docker-compose.yml
```
Two variables: the host path the named volumes live under, and the exact Compose
invocation reused by every target (avoids repeating `-f srcs/docker-compose.yml`
everywhere, and makes it trivial to see the *one* command all targets are built on).

```makefile
all:
	mkdir -p $(DATA_DIR)/mariadb $(DATA_DIR)/wordpress
	$(COMPOSE) up -d --build
```
- **Target name:** `all` — Make's conventional default target name (running plain `make`
  with no target runs the first target in the file, which is `all`).
- **`mkdir -p ...`:** creates the two host directories the bind-backed named volumes
  point at, *if they don't already exist*. This is necessary because Docker's `local`
  driver with `o: bind` requires the target directory to already exist on the host — it
  will not auto-create it the way a plain named (non-bind) volume would. Without this,
  a fresh clone/fresh VM would fail on the very first `make`.
- **`docker compose ... up -d --build`:** builds all three images (or rebuilds any whose
  Dockerfile/context changed) and starts all three containers, detached (`-d`, i.e. in
  the background, returning control to the shell).
- **Purpose:** the subject's required single command that "has to build the Docker
  images using docker-compose.yml" and set up the entire application.
- **Expected result:** three running containers (`docker compose ps` confirms — see §24).

```makefile
down:
	$(COMPOSE) down
```
Stops and **removes the containers** (but not images, and not named volumes/data —
`down` with no flags is non-destructive to persisted data). Verified: after `make down`
then `make`, the previously-created `wp_user` MariaDB account and the WordPress site
were both still present (§24) — proving the named volumes, not the containers
themselves, are what hold the actual state.

```makefile
clean:
	$(COMPOSE) down --volumes --rmi all
```
Same as `down`, but additionally removes the **Docker-managed volume objects**
(`--volumes`) and **all images built for this project** (`--rmi all`). Note: for
volumes using the `local` driver with `o: bind`, removing the *Docker volume object*
does not delete the *actual files* at the host `device:` path — that's what `fclean`
below is for.

```makefile
fclean: clean
	sudo rm -rf $(DATA_DIR)/mariadb/* $(DATA_DIR)/wordpress/*
```
Runs `clean` first (`fclean: clean` is a Make prerequisite), then deletes the actual
on-disk content of both bind-backed directories. `sudo` is required here specifically
because the files inside were created by processes running as `mysql`/`www-data`
*inside* their containers, which (with no user-namespace remapping) map to host UIDs
that are not the `mery` user's own UID — `mery` cannot delete files it doesn't own
without elevated privileges. This is the **only** target in the Makefile that needs
`sudo` — a deliberate, tested improvement over an earlier version of this project that
ran `sudo chmod -R 777` inside the normal `all` target on every single run (fixed at
its root cause instead, see §5.2's `chown` explanation).

```makefile
re: fclean all
```
Full teardown-and-rebuild: wipes everything (`fclean`), then builds and starts fresh
(`all`). Useful to test the entire first-run initialization path from a truly clean
state — this is literally the sequence used to verify the MariaDB/WordPress bugs found
during this project's audit (§24).

```makefile
.PHONY: all down clean fclean re
```
Declares all five target names as "phony" — i.e., not actual files on disk that Make
should check the timestamp of. Without this, if a file or directory literally named
`clean` (for example) ever existed in the repo root, `make clean` would see it as
"already up to date" and refuse to run the recipe.

### What happens internally when you run `make`

1. Make reads the `Makefile`, sees no target was given on the command line, so it runs
   the **first** target defined — `all`.
2. `mkdir -p /home/mery/data/mariadb /home/mery/data/wordpress` runs, creating the host
   directories if missing (silent, no-op if they already exist).
3. `docker compose -f srcs/docker-compose.yml up -d --build` runs. Compose:
   - Reads `docker-compose.yml`, resolves the 3 services, 1 network, 2 volumes, 4 secrets.
   - Builds (or reuses cached layers for) the `nginx`, `wordpress`, `mariadb` images from
     their respective Dockerfiles.
   - Creates the `inception_net` bridge network if it doesn't exist.
   - Creates the `wp_data`/`db_data` volume objects (pointing at the host directories) if
     they don't exist.
   - Creates and starts the `mariadb`, `wordpress`, `nginx` containers, honoring
     `depends_on` ordering.
4. Each container's ENTRYPOINT/CMD runs as described in §5, §7 and §19.
5. Control returns to the shell immediately (`-d`); the containers keep running in the
   background, supervised by the Docker daemon's `restart: always` policy.

---

## 10. Every Important Command

### Project-defined (Makefile)

```bash
make          # = make all: create data dirs, build images, start all 3 containers
make down     # stop + remove containers (data/images untouched)
make clean    # down + remove named-volume objects and all 3 built images
make fclean   # clean + delete the actual data under /home/mery/data (needs sudo)
make re       # fclean + all: full wipe and rebuild
```

### Docker Compose (used directly for inspection/debugging, and internally by `make`)

| Command | What it does | When/why used here |
|---|---|---|
| `docker compose -f srcs/docker-compose.yml up -d --build` | Build + start everything, detached | What `make all` runs |
| `docker compose -f srcs/docker-compose.yml down` | Stop + remove containers | What `make down` runs |
| `docker compose -f srcs/docker-compose.yml ps` | List this project's containers and their status/ports | Verifying all 3 services are `Up` |
| `docker compose -f srcs/docker-compose.yml logs <service>` | Show a service's stdout/stderr history | Debugging startup issues (§25) |
| `docker compose -f srcs/docker-compose.yml config` | Print the fully resolved config (env-substituted) and validate the YAML | Used during the audit to catch the obsolete `version:` key warning and confirm secrets/volumes resolve correctly |
| `docker compose -f srcs/docker-compose.yml build <service>` | (Re)build a single service's image | Used during the audit to rebuild only `mariadb` after fixing its Dockerfile |

### Plain Docker (inspection commands, not part of the app's own startup)

| Command | What it does | Used here for |
|---|---|---|
| `docker exec <container> <cmd>` | Run a command inside a running container | e.g. `docker exec wordpress wp user list --allow-root --path=/var/www/html` |
| `docker inspect <name> --format '...'` | Query structured metadata about a container/image/volume | Restart policy, entrypoint/cmd, PID 1 process |
| `docker logs <name>` | Same as `compose logs` for a single container by its `container_name` | Confirming MariaDB reached "ready for connections" |
| `docker top <name>` | Show the container's processes from the host's view | Confirming `nginx: master process` is PID 1 (nginx has no `ps` binary installed inside it, so this is the only way to inspect it) |
| `docker volume ls` / `docker volume inspect <name>` | List/inspect named volumes | Confirming `wp_data`/`db_data` point at `/home/mery/data/...` |
| `docker network ls` / `docker network inspect <name>` | List/inspect networks | Confirming `inception_net` exists and has all 3 containers attached |
| `docker images` | List built images | Confirming images are named `nginx`/`wordpress`/`mariadb`, not `srcs-nginx`/etc. |
| `docker ps -a` | List all containers (including stopped) | Used during the audit to find and remove an orphaned `test_mariadb` container |

### Linux commands actually used in this project's own scripts/Makefile

| Command | Where used | Purpose |
|---|---|---|
| `mkdir -p` | `Makefile` (`all`), `entrypoint.sh` (both) | Create a directory (and parents) only if it doesn't already exist |
| `chown -R` | both `entrypoint.sh` scripts | Recursively change file ownership (`mysql:mysql`, `www-data:www-data`) so the right unprivileged process can read/write its own data |
| `chmod +x` | both Dockerfiles | Make the copied entrypoint script executable |
| `chmod 600` | `secrets/*.txt` (created manually, documented in `DEV_DOC.md`) | Restrict a secret file to owner-only read/write on the host |
| `rm -rf` | `Makefile` (`fclean`), both Dockerfiles (cleanup after `apt-get`) | Delete files/directories recursively and forcefully |
| `cat` | both `entrypoint.sh` (`cat /run/secrets/...`) | Read a secret file's contents into a shell variable |
| `sleep` | both `entrypoint.sh` (readiness-wait loops) | Pause between retries of a readiness check |

### Service-specific commands

| Command | Layer | Purpose |
|---|---|---|
| `mysql_install_db --user=mysql --basedir=/usr --datadir=/var/lib/mysql` | MariaDB | Bootstrap a brand-new data directory's system tables |
| `mysqld --user=mysql` (background, then later `exec`'d) | MariaDB | Start the actual database server process |
| `mysqladmin ping` | MariaDB / WordPress | Cheap "is the server accepting connections?" check |
| `mysqladmin shutdown` | MariaDB | Cleanly stop the temporary first-run server |
| `mysql -u root <<EOF ... EOF` | MariaDB | Run a batch of setup SQL |
| `wp config create` | WordPress (WP-CLI) | Generate `wp-config.php` with DB connection details |
| `wp core install` | WordPress (WP-CLI) | Populate the database schema and create the first (admin) user |
| `wp user create` | WordPress (WP-CLI) | Create the required second (non-admin) WordPress user |
| `wp user list` | WordPress (WP-CLI) | Verification/demo command — lists WordPress users and roles |
| `php-fpm8.2 -F` | WordPress | Start PHP-FPM in the foreground as PID 1 |
| `nginx -g "daemon off;"` | NGINX | Start nginx in the foreground as PID 1 |
| `openssl req -x509 -nodes -newkey rsa:2048 ...` | NGINX (build time) | Generate the self-signed TLS certificate/key |
| `openssl s_client -connect <host>:443 -tls1_2` | Evaluation/testing | Manually perform a TLS handshake at a specific protocol version, to prove `ssl_protocols` is enforced |

---

## 11. NGINX — Complete Evaluation Explanation

**What NGINX is:** a high-performance web server and reverse proxy. **Why it's
required/the public entry point:** the subject mandates that NGINX be the *only*
container reachable from outside Docker, over HTTPS only — it is the system's TLS
termination point and traffic router, keeping the application (WordPress) and database
(MariaDB) containers completely unreachable from the network directly.

Full config, `srcs/requirements/nginx/conf/nginx.conf`, directive by directive:

```nginx
user www-data;
```
Runs nginx's **worker** processes (not the master) as `www-data` instead of root — the
same user PHP-FPM's workers run as (§13), so both can read/write the shared `wp_data`
volume consistently. The **master** process itself still starts as root (needed to bind
port 443, a privileged port <1024) and then drops privileges for the workers — this is
nginx's own standard, built-in behavior, not something this project implements manually.

```nginx
events {
    worker_connections 768;
}
```
How many simultaneous connections *each* worker process may hold open. `768` is a small,
reasonable default for a single-site, low-traffic evaluation project (not tuned for
production scale, deliberately — no reason to over-engineer this for a school project).

```nginx
http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;
```
Loads nginx's standard MIME-type map (so e.g. `.css` is served as `text/css`, not raw
bytes) and sets a safe fallback type for anything not in that map.

```nginx
    server {
        listen 443 ssl;
        server_name mery.42.fr;
```
Defines one virtual server, listening on port 443 **with TLS enabled** (the `ssl`
parameter on `listen`). `server_name` is the domain this block answers for — purely
informational here since it's the *only* `server` block in the file (nginx would route
here regardless), but it documents the project's actual domain for anyone reading the
config, and matters if additional virtual hosts were ever added.

```nginx
        # Only TLSv1.2/TLSv1.3 are allowed, per project requirements.
        ssl_protocols TLSv1.2 TLSv1.3;
        ssl_certificate     /etc/nginx/ssl/inception.crt;
        ssl_certificate_key /etc/nginx/ssl/inception.key;
```
- `ssl_protocols TLSv1.2 TLSv1.3;` **is** the literal implementation of the subject's
  "NGINX with TLSv1.2 or TLSv1.3 only" requirement — any older protocol (TLS 1.0, 1.1,
  SSLv3) is refused at the handshake stage. **Verified**: a client-forced TLS 1.1
  handshake attempt against this exact server is rejected with a `protocol_version`
  alert (§24).
- `ssl_certificate`/`ssl_certificate_key` point at the cert/key pair generated at image
  build time (§7.1) — the public certificate and its matching private key, respectively.

```nginx
        root /var/www/html;
        index index.php;
```
`root` sets the filesystem path nginx serves files from — the same path the `wp_data`
volume is mounted at, so nginx sees the exact same WordPress files WordPress/PHP-FPM
work with. `index index.php` means a request for a directory (e.g. `/`) resolves to
`index.php` in that directory by default (WordPress's own front controller).

```nginx
        location / {
            try_files $uri $uri/ /index.php?$args;
        }
```
For any request path: try to serve it as a literal file (`$uri`) first, then as a
directory (`$uri/`), and if neither exists, fall back to WordPress's `index.php`,
passing the original query string along (`?$args`). This is the standard WordPress
"pretty permalinks" rewrite rule — it's what lets URLs like `/wp-login.php` (a real
file) *and* `/about-us/` (not a real file/directory, handled entirely inside WordPress's
own routing) both work correctly.

```nginx
        # PHP requests are forwarded to the WordPress container's php-fpm.
        location ~ \.php$ {
            fastcgi_split_path_info ^(.+\.php)(/.+)$;
            fastcgi_pass wordpress:9000;
            fastcgi_index index.php;
            include fastcgi_params;
            fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
            fastcgi_param PATH_INFO $fastcgi_path_info;
        }
```
This block matches any request path ending in `.php` and hands it to PHP-FPM instead of
trying to serve it as a static file (nginx **never** executes PHP itself — see §13).
- `fastcgi_split_path_info`: separates a URL like `/index.php/some/extra/path` into the
  actual script (`index.php`) and any trailing "path info" — WordPress uses this for
  some routing scenarios.
- `fastcgi_pass wordpress:9000;`: the actual proxy target — **the** concrete line
  connecting the nginx container to the wordpress container, by Docker service name and
  the port PHP-FPM listens on (§13). This is a plain container-to-container TCP
  connection over `inception_net`, invisible from outside Docker.
- `fastcgi_index index.php;`: default script if the request path is just a directory.
- `include fastcgi_params;`: pulls in nginx's standard set of FastCGI parameters (request
  method, headers, etc.) from a stock file shipped with the nginx package.
- `fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;`: tells PHP-FPM the
  **absolute path** of the PHP file to execute — this must resolve to a real file inside
  PHP-FPM's *own* container, which only works because both containers mount the *same*
  `wp_data` volume at the *same* path (`/var/www/html`), so `$document_root` (`/var/www/html`,
  from the `root` directive) plus the script name is a valid path on both sides.
- `fastcgi_param PATH_INFO $fastcgi_path_info;`: passes along the "extra path" part split
  out above, if any.

---

## 12. TLS / HTTPS

- **HTTP** is a plaintext application protocol — anyone on the network path can read (or
  tamper with) every request/response.
- **HTTPS** is HTTP layered on top of **TLS** (Transport Layer Security), which adds
  encryption, integrity checking, and (normally) server identity verification.
- **Certificate**: a signed document binding a public key to an identity (here, the
  domain `mery.42.fr`) — the server presents this to the client during the handshake.
- **Private key**: the secret half of that key pair; only the server holds it, and it's
  what lets the server actually decrypt/sign things a holder of just the public
  certificate could not.
- **Certificate Authority (CA)**: normally a trusted third party signs a certificate,
  which is how a browser knows to trust it without ever having seen that specific
  server before. This project's certificate is **self-signed** (§7.1) — it signs its own
  certificate rather than getting a CA to do it, which is why a browser visiting
  `https://mery.42.fr` shows a security warning: the certificate is otherwise completely
  valid (correct domain, correct dates, correct key usage), it's just not vouched for by
  anyone the browser already trusts. This is expected and acceptable for a local/school
  project — the subject does not require a CA-signed certificate (that would require a
  publicly resolvable domain, which `mery.42.fr` deliberately is not).
- **TLS handshake (high level)**: client says hello (offering supported TLS
  versions/ciphers) → server replies with its chosen version/cipher and its certificate
  → client verifies the certificate (or, here, accepts the "untrusted" warning) → both
  sides derive a shared symmetric encryption key → all further traffic on that
  connection is encrypted with that key.
- **Why this project requires HTTPS specifically**: the subject mandates it directly
  ("NGINX with TLSv1.2 or TLSv1.3 only... via the port 443 only, using the TLSv1.2 or
  TLSv1.3 protocol"), reflecting the real-world default expectation that any public web
  entry point should be encrypted.
- **How NGINX loads the certificate**: at every container start, when it parses
  `nginx.conf` and hits `ssl_certificate`/`ssl_certificate_key` — the files themselves
  were written once, at image build time.
- **Port**: 443/tcp, the IANA-registered standard port for HTTPS, published from the
  `nginx` container to the same port on the host.

**What actually happens visiting the project over HTTPS** (verified):
1. Browser/`curl` resolves `mery.42.fr` to `127.0.0.1` via `/etc/hosts`.
2. TCP connects to `127.0.0.1:443`, which the host forwards into the `nginx` container
   (via the `443:443` port mapping).
3. TLS handshake happens; nginx offers TLS 1.2 or 1.3 (whichever the client supports —
   verified both work: `openssl s_client ... -tls1_2` → `New, TLSv1.2, Cipher is
   ECDHE-RSA-AES256-GCM-SHA384`; `-tls1_3` → `New, TLSv1.3, Cipher is
   TLS_AES_256_GCM_SHA384`), presenting the self-signed certificate with CN `mery.42.fr`.
4. Once the encrypted channel is up, the actual HTTP request travels through it — e.g.
   `GET /`, matched by nginx's `location /` block, ultimately served by WordPress via
   PHP-FPM (§20 walks through this fully). Verified: `curl -sk https://mery.42.fr/`
   returns HTTP `200` with the page `<title>Inception</title>` (from `SITE_TITLE` in
   `.env`).

---

## 13. PHP-FPM

**What it is:** FPM stands for "FastCGI Process Manager" — a standalone server process
that manages a pool of PHP worker processes and executes PHP scripts on request,
speaking the FastCGI protocol to whatever front-end (here, nginx) hands it work.

**Why NGINX needs it / doesn't execute PHP itself:** nginx is a general-purpose web
server with no built-in PHP interpreter — deliberately, since bundling a language
runtime into the web server would bloat and complicate it. Instead, the standard
architecture (and exactly what this project implements) is: nginx serves static files
directly and *proxies* anything PHP to a separate process manager over FastCGI. This is
also precisely why the subject requires WordPress+PHP-FPM in one container and NGINX in
a *separate* one — they are architecturally two different jobs.

**FastCGI, briefly:** a binary protocol (older, simpler cousin of things like gRPC) for
a web server to hand off "please run this script with these parameters and give me back
a response" to a persistent, separate process — much cheaper than launching a brand new
process per request (the old CGI model).

**PHP-FPM's process model, as configured here** (`srcs/requirements/wordpress/conf/www.conf`):

```ini
[www]
user = www-data
group = www-data
```
The pool's worker processes run as the unprivileged `www-data` user/group — matching
nginx's worker user (§11) and the ownership `entrypoint.sh` sets on `/var/www/html`
(§5.2), so file permissions are consistent across both containers.

```ini
listen = 9000
listen.owner = www-data
listen.group = www-data
```
`listen = 9000` makes PHP-FPM listen on **TCP port 9000** rather than the more common
Unix domain socket — this is required here specifically because nginx and php-fpm are
in *different containers*; a Unix socket is a local filesystem object and isn't
reachable across the container boundary the way a TCP port on the shared Docker network
is. This is the server side of `fastcgi_pass wordpress:9000;` in `nginx.conf` (§11).
`listen.owner`/`listen.group` would matter for a Unix-socket listener's file
permissions; with a TCP listener they're effectively inert here, but harmless.

```ini
pm = dynamic
pm.max_children = 5
pm.start_servers = 2
pm.min_spare_servers = 1
pm.max_spare_servers = 3
```
`pm = dynamic`: PHP-FPM starts a small number of worker processes and grows/shrinks the
pool based on load, between the bounds below. `start_servers = 2`: begin with 2 idle
workers. `min_spare_servers = 1` / `max_spare_servers = 3`: keep at least 1 and at most 3
idle workers around (spawning/killing extras as load changes). `max_children = 5`: hard
cap — never more than 5 concurrent PHP workers. These are conservative numbers, sized
for a single low-traffic evaluation site, not production scale — again a deliberate
choice not to over-engineer configuration nothing in the subject asks for.

**How a request flows through PHP-FPM here:** nginx opens a FastCGI connection to
`wordpress:9000` → sends the script path (`SCRIPT_FILENAME`) and request parameters → the
PHP-FPM master process (PID 1 inside the `wordpress` container, verified via
`docker exec wordpress ps -o pid,comm -p 1` → `1 php-fpm8.2`) hands the request to one of
its `www-data` worker processes (verified running: `php-fpm: pool www`) → that worker
executes WordPress's PHP code (`index.php` and everything it includes) → the worker's
output (HTML) goes back over the same FastCGI connection to nginx → nginx forwards it to
the original client as the HTTPS response body.

---

## 14. WordPress

**What it is:** an open-source content management system (CMS) written in PHP, storing
its content and settings in a MySQL/MariaDB database.

**Why it's used:** it's the specific application the subject requires this
infrastructure to serve — the project isn't really "about" WordPress, it's about
correctly containerizing and orchestrating a realistic multi-tier application, and
WordPress + PHP-FPM + MariaDB is the subject's chosen example of exactly that.

**How it's installed:** at *build time*, the raw WordPress source is downloaded and
extracted into `/var/www/html` (§7.3). At *first container runtime*, WP-CLI
(`wp config create`, `wp core install`, `wp user create` — §5.2) turns that raw source
plus an empty database into an actually-configured, logged-in-able site.

**How it connects to MariaDB:** through `wp-config.php`, generated by
`wp config create --dbname="$MYSQL_DATABASE" --dbuser="$MYSQL_USER" --dbpass="$MYSQL_PASSWORD" --dbhost="mariadb:3306"`.
Verified inside the running container:
```
define( 'DB_NAME', 'wordpress' );
define( 'DB_USER', 'wp_user' );
define( 'DB_HOST', 'mariadb:3306' );
```
(the password constant, `DB_PASSWORD`, is present in the same file but intentionally not
printed here — it's the secret value, not something to display).

**WordPress files:** everything under `/var/www/html` — WordPress core PHP files
(unchanged from the official tarball), plus `wp-content/` (themes, plugins, and
`uploads/`, where any media the two WordPress users add would go). This entire directory
is the `wp_data` **volume**, shared with the `nginx` container so both can see identical
files.

**WordPress users, as actually configured** (verified live):
```
ID  user_login    user_email             roles
1   mery_boss     admin@mery.42.fr       administrator
2   mery_writer   writer@mery.42.fr      author
```
`mery_boss` is the administrator created by `wp core install`; `mery_writer` is the
second, non-administrator user created by `wp user create --role=author` — together
satisfying "there must be two users, one of them being the administrator," with the
administrator's username containing none of the forbidden substrings.

**PHP-FPM interaction:** WordPress is *just PHP source code* — it has no process of its
own; every single page load is PHP-FPM (§13) executing `index.php` (or another entry
script) fresh, which in turn talks to MariaDB (§15) as needed to build the response.

---

## 15. MariaDB

**What it is:** an open-source relational database server, a drop-in-compatible fork of
MySQL. **Why it's used:** WordPress requires a MySQL-protocol-compatible database to
store literally all of its content (posts, pages, options, users, comments, etc.) — none
of that lives in the PHP files themselves.

- **Database server:** the `mysqld` process — one server can host multiple independent
  databases/schemas.
- **Database:** here, a single schema named `wordpress` (from `$MYSQL_DATABASE`), created
  once by `CREATE DATABASE IF NOT EXISTS`.
- **User:** MariaDB's own concept of an authenticated principal, distinct from Linux
  users — `wp_user` (application-level, scoped to the `wordpress` schema) and `root`
  (administrative, full privileges), both created/configured in `entrypoint.sh` (§5.1).
- **Password:** each MariaDB user's credential, set via `IDENTIFIED BY` / `ALTER USER
  ... IDENTIFIED BY`, sourced from Docker secrets, never hardcoded.
- **Permissions:** `GRANT ALL PRIVILEGES ON wordpress.* TO wp_user@'%'` scopes `wp_user`
  to *only* the `wordpress` database — it cannot see or touch any other schema even if
  one existed.
- **Initialization:** `mysql_install_db` (bootstraps the base system tables into a fresh,
  empty data directory) followed by the project's own SQL (creates the app-specific
  database/user).
- **MariaDB volume:** `db_data`, mounted at `/var/lib/mysql` — the actual location
  MariaDB stores every table's data files, logs, and its internal `mysql` system
  database.
- **Persistence:** because that directory is a named volume (not the container's own
  writable layer), deleting and recreating the `mariadb` container (`make down` +
  `make`) does **not** lose any data — verified: `wp_user` still existed and the site
  still worked after a full `make down && make` cycle (§24).
- **WordPress connection:** inbound, from the `wordpress` container, over
  `inception_net`, to `mariadb:3306`, authenticating as `wp_user`.

**SQL actually used by this project** (from `entrypoint.sh`, §5.1 — no other SQL exists
anywhere in the repository):

```sql
CREATE DATABASE IF NOT EXISTS `wordpress`;
```
Creates the schema WordPress's tables will live in, only if it doesn't already exist
(idempotent — safe even if this line somehow ran twice).

```sql
CREATE USER IF NOT EXISTS `wp_user`@'%' IDENTIFIED BY '<secret>';
```
Creates the application-level database user, allowed to authenticate **from any host**
(`'%'`) — required because it's not connecting from `localhost`, it's connecting from a
different container's IP address on the Docker network.

```sql
GRANT ALL PRIVILEGES ON `wordpress`.* TO `wp_user`@'%';
```
Grants that user full rights, but only over the `wordpress` database (`wordpress.*`) —
not server-wide.

```sql
ALTER USER 'root'@'localhost' IDENTIFIED BY '<secret>';
```
Sets a real password on the local `root` account (fresh MariaDB installs leave `root`
authenticating via the passwordless `unix_socket` plugin instead).

```sql
FLUSH PRIVILEGES;
```
Reloads MariaDB's in-memory grant tables from the underlying grant tables on disk — the
conventional, expected step after manually editing privileges, ensuring nothing is
cached stale (belt-and-suspenders here, since `CREATE USER`/`GRANT` already take effect
immediately in MariaDB, but it costs nothing and is the standard idiom).

---

## 16. Docker Networking

- **Docker network (`inception_net`):** a software-defined, isolated virtual switch,
  created with the `bridge` driver — every container attached to it gets its own virtual
  network interface plugged into that switch, with its own private IP address in a
  Docker-managed subnet.
- **Container IPs:** assigned automatically by Docker when a container joins the
  network; not hardcoded anywhere in this project (which is exactly the point — nothing
  in `nginx.conf` or the entrypoint scripts references a literal IP, only service names).
- **Docker DNS / service names:** every **user-defined** bridge network (like
  `inception_net`) comes with an embedded DNS server that resolves each container's
  **service name** (as declared in `docker-compose.yml`) to that container's current IP.
  This is why `fastcgi_pass wordpress:9000;` and `--dbhost="mariadb:3306"` work at all —
  `wordpress` and `mariadb` are not real DNS names anywhere on the internet, they only
  resolve *inside* this specific Docker network. (Docker's *default* bridge network,
  used when no custom network is declared, does **not** provide this — one more reason
  the subject requires a custom network line to be present.)
- **Internal communication:** nginx→wordpress (port 9000) and wordpress→mariadb (port
  3306) both happen entirely over `inception_net`, never touching the host's network
  stack at all.
- **Host-to-container communication:** only via the one explicit `ports: "443:443"`
  mapping — Docker's userland proxy (or iptables rules, depending on configuration)
  forwards traffic arriving at the host's port 443 into the `nginx` container's port
  443.
- **Published vs. internal ports:** `EXPOSE 3306`/`EXPOSE 9000` in the Dockerfiles are
  purely documentation of which ports those images *listen on* — they do not publish
  anything. Only a `ports:` entry in `docker-compose.yml` actually maps a container port
  to the host, and only `nginx` has one. Verified: `docker compose ps` shows `mariadb`
  and `wordpress` with bare `3306/tcp` / `9000/tcp` (no `0.0.0.0:` prefix), while `nginx`
  shows `0.0.0.0:443->443/tcp`.
- **Why MariaDB and PHP-FPM must not be publicly exposed:** the subject requires NGINX
  to be the *only* entrypoint — if MariaDB's 3306 or WordPress's 9000 were published to
  the host, anyone who could reach the host on those ports could talk to the database or
  the raw FastCGI interface directly, bypassing TLS, bypassing nginx's routing, and
  bypassing WordPress's own access control entirely. Not publishing them is both a
  subject requirement and a straightforward least-privilege security practice.

---

## 17. Volumes and Persistence

- **Container filesystem (recap):** every container has its own writable layer on top of
  its image's read-only layers. Anything written there — logs, temp files, and (without
  a volume) application data — disappears the moment that specific container is removed
  (`docker compose down`, `docker rm`, etc.); a *new* container from the same image
  starts from the image's original layers again, not from the old container's writable
  layer.
- **Volume:** Docker-managed storage that exists independently of any single container's
  lifecycle — a container mounts it at some path, but the data itself is tracked and
  kept by the Docker daemon (here, additionally pinned to a specific host directory via
  `driver_opts`).
- **Why volumes are required here:** without them, every `make down && make` cycle would
  wipe the entire WordPress site and database, forcing a from-scratch reinstall every
  time — clearly unacceptable for anything meant to persist, and explicitly required by
  the subject ("A volume that contains your WordPress database," "A second volume that
  contains your WordPress website files").
- **WordPress persistent data (`wp_data` → `/home/mery/data/wordpress`):** the entire
  `/var/www/html` tree — WordPress core files, `wp-content/themes`, `wp-content/plugins`,
  `wp-content/uploads`, and `wp-config.php` itself.
- **MariaDB persistent data (`db_data` → `/home/mery/data/mariadb`):** the entire
  `/var/lib/mysql` tree — every table's actual data/index files, MariaDB's redo logs,
  and its own internal `mysql`/`performance_schema`/`sys` databases.
- **What survives container deletion:** everything in the two volumes above — proven
  live by the crash/restart and `make down`/`make` tests in §24.
- **What does NOT survive:** anything written *outside* those two mount points inside a
  container — e.g. MariaDB's or PHP-FPM's runtime PID/socket files under `/run`, which
  are deliberately re-created fresh by the entrypoint scripts on every start (§5) and
  were never meant to persist.
- **Deleting containers vs. deleting volumes — the actual difference, demonstrated in
  this project:**
  - `make down` (→ `docker compose down`): removes containers only. Volumes (and thus
    all data) remain. **Verified**: after this, `wp_user` and the WordPress install were
    both intact on the next `make`.
  - `make clean` (→ `docker compose down --volumes --rmi all`): additionally removes the
    Docker **volume objects** and the built **images** — but because these two volumes
    use the bind-backed `local` driver, the underlying files at
    `/home/mery/data/{mariadb,wordpress}` are **not** deleted by this (Docker doesn't
    delete files it didn't itself fully own the lifecycle of when using `o: bind`).
  - `make fclean` (→ `clean` + `sudo rm -rf /home/mery/data/{mariadb,wordpress}/*`): the
    only target that actually deletes the real data on disk.

### Commands to demonstrate persistence during evaluation

```bash
# Prove the DB user survives a container recreation:
docker exec mariadb sh -c 'mysql -u root -p"$(cat /run/secrets/db_root_password)" -e "SELECT User,Host FROM mysql.user WHERE User='"'"'wp_user'"'"';"'
make down
make
docker exec mariadb sh -c 'mysql -u root -p"$(cat /run/secrets/db_root_password)" -e "SELECT User,Host FROM mysql.user WHERE User='"'"'wp_user'"'"';"'
# → same row, both times
```

```bash
# Prove the volume's real backing location:
docker volume inspect srcs_wp_data --format '{{.Options.device}}'
docker volume inspect srcs_db_data --format '{{.Options.device}}'
# → /home/mery/data/wordpress
# → /home/mery/data/mariadb
```

---

## 18. Environment Variables / Secrets

### `srcs/.env` (non-confidential — loaded via `env_file:` into wordpress and mariadb)

| Variable | Value | Purpose | Used by | Sensitive? |
|---|---|---|---|---|
| `DOMAIN_NAME` | `mery.42.fr` | The site's URL, passed to `wp core install --url=...` | wordpress | No |
| `MYSQL_DATABASE` | `wordpress` | The schema name, used by both `entrypoint.sh` scripts | mariadb, wordpress | No |
| `MYSQL_USER` | `wp_user` | The application DB username | mariadb, wordpress | No (username, not a secret by itself) |
| `SITE_TITLE` | `Inception` | WordPress site title, passed to `wp core install --title=...` | wordpress | No |
| `ADMIN_USER` | `mery_boss` | The required WordPress administrator's username (deliberately does not contain "admin"/"administrator") | wordpress | No |
| `ADMIN_EMAIL` | `admin@mery.42.fr` | The administrator account's email | wordpress | No |
| `WP_USER` | `mery_writer` | The required second, non-admin WordPress user's username | wordpress | No |
| `WP_USER_EMAIL` | `writer@mery.42.fr` | That second user's email | wordpress | No |

### `secrets/*.txt` (confidential — Docker secrets, mounted at `/run/secrets/<name>`)

| Secret name | File | Purpose | Mounted into |
|---|---|---|---|
| `db_root_password` | `secrets/db_root_password.txt` | MariaDB `root@localhost` password | mariadb only |
| `db_password` | `secrets/db_password.txt` | `wp_user`'s MariaDB password (used by both the DB grant and WordPress's `wp-config.php`) | mariadb **and** wordpress (both need it — MariaDB to set it, WordPress to authenticate with it) |
| `credentials` | `secrets/credentials.txt` | The WordPress administrator (`mery_boss`)'s password | wordpress only |
| `wp_user_password` | `secrets/wp_user_password.txt` | The second WordPress user (`mery_writer`)'s password | wordpress only |

**How each value reaches the application:** `docker-compose.yml`'s top-level `secrets:`
block maps a secret *name* to a *file* on the host; each service's own `secrets:` list
says which of those names that particular container is allowed to see; Docker then
mounts each granted secret as a **read-only file** at `/run/secrets/<name>` inside that
container's filesystem — visible only to that container, never as an environment
variable, never baked into any image layer. Both entrypoint scripts read it with a plain
`cat` at startup (§5) and pass it onward only as a CLI/SQL argument value, never
`export`ing it as a named environment variable — verified: `docker exec wordpress env`
shows none of the four secret values, only the non-confidential `.env` variables (§24).

### Why passwords aren't just hardcoded (or left in `.env`)

- **Never in Dockerfiles**: a value baked into a Dockerfile becomes part of the image —
  permanently readable by anyone who can `docker history`/pull that image, forever, even
  after the value is later "changed" (old image layers don't get updated).
- **Not in `.env` either, despite `.env` being mandatory for *non-confidential*
  config**: `.env` is a plain file, and (unless carefully excluded) an easy thing to
  accidentally `git add`. The subject is explicit that any credential found in the Git
  repository outside of properly configured secrets is an automatic project failure.
  Docker secrets are the mechanism specifically designed to keep confidential values out
  of both the image *and* the version-controlled configuration, while still making them
  available at runtime only to the processes that actually need them.
- This is exactly the "Secrets vs Environment Variables" comparison the README's
  Project description section is required to cover.

---

## 19. Complete Startup Flow

```text
make
 |
 v
Makefile "all" target
 |  mkdir -p /home/mery/data/mariadb /home/mery/data/wordpress
 |  docker compose -f srcs/docker-compose.yml up -d --build
 v
Docker Compose
 |  reads srcs/docker-compose.yml (services, network, volumes, secrets)
 v
Build images (if needed)
 |  nginx     <- srcs/requirements/nginx/Dockerfile      (debian:bookworm + nginx + TLS cert)
 |  wordpress <- srcs/requirements/wordpress/Dockerfile  (debian:bookworm + php8.2-fpm + WP source + wp-cli)
 |  mariadb   <- srcs/requirements/mariadb/Dockerfile    (debian:bookworm + mariadb-server)
 v
Create network
 |  inception_net (bridge)
 v
Create/attach volumes
 |  wp_data -> /home/mery/data/wordpress
 |  db_data -> /home/mery/data/mariadb
 v
Start mariadb container   (depends_on lets this start first)
 |  entrypoint.sh: read db_root_password/db_password secrets
 |  first run only: mysql_install_db, temp mysqld, CREATE DATABASE/USER, set root pw
 |  exec mysqld --user=mysql   -> becomes PID 1, "ready for connections"
 v
Start wordpress container
 |  entrypoint.sh: read db_password/credentials/wp_user_password secrets
 |  loop: mysqladmin ping -h mariadb -u wp_user ... (waits for MariaDB to be reachable)
 |  first run only: wp config create, wp core install (creates admin user "mery_boss"),
 |                  wp user create (creates second user "mery_writer")
 |  chown -R www-data:www-data /var/www/html
 |  exec php-fpm8.2 -F   -> becomes PID 1, forks www-data worker processes
 v
Start nginx container
 |  loads /etc/nginx/nginx.conf (TLS cert/key, fastcgi_pass wordpress:9000)
 |  CMD nginx -g "daemon off;"   -> nginx master (root) + worker (www-data) processes
 |  binds 0.0.0.0:443, published to the host's 443
 v
"make" returns control to the shell (-d = detached); all 3 containers keep running
 v
Browser opens https://mery.42.fr  ->  reaches nginx  ->  system is live
```

Note on ordering and readiness: `depends_on` only guarantees **container creation
order** (mariadb, then wordpress, then nginx), not that a dependency has *finished*
initializing. The actual correctness guarantee comes from the readiness-wait loops
inside `entrypoint.sh` (`until mysqladmin ping ...`, §5.2) — this is why the startup
sequence is reliable even though MariaDB's own first-run initialization (creating system
tables, the `wordpress` database, `wp_user`) can take a few real seconds.

---

## 20. Complete Request Flow

One real HTTPS request, e.g. loading `https://mery.42.fr/` in a browser, from beginning
to end:

```text
Browser
 |
 v
/etc/hosts lookup: mery.42.fr -> 127.0.0.1   (host-level, configured once, documented in DEV_DOC.md)
 |
 v
TCP connection to 127.0.0.1:443
 |  the host forwards this into the nginx container via the "443:443" port mapping
 v
TLS handshake
 |  client offers TLSv1.2/1.3; nginx's ssl_protocols only allows those two
 |  nginx presents its self-signed certificate (CN=mery.42.fr)
 |  browser normally warns (self-signed, no trusted CA) -> user accepts -> encrypted channel established
 v
HTTPS request sent over that encrypted channel: "GET / HTTP/1.1"
 |
 v
nginx: server block matches (only one is defined), request path "/" is evaluated
 |
 v
location matching: location / { try_files $uri $uri/ /index.php?$args; }
 |  "/" is not a literal file or directory under /var/www/html -> falls through to /index.php
 v
location ~ \.php$ block: PHP request detected
 |  fastcgi_pass wordpress:9000  -> Docker DNS resolves "wordpress" to that container's IP
 v
FastCGI request sent over inception_net to wordpress:9000
 |  SCRIPT_FILENAME=/var/www/html/index.php  (resolvable because both containers share the wp_data volume)
 v
PHP-FPM (wordpress container, PID 1 master) hands the request to a www-data worker
 |
 v
WordPress's PHP code executes index.php
 |  needs data: post content, site options, theme info, etc.
 v
MariaDB query over inception_net to mariadb:3306
 |  WordPress authenticates as wp_user (password from wp-config.php, originally from the db_password secret)
 v
MariaDB executes the query against the "wordpress" schema, returns rows
 |
 v
WordPress's PHP code (still inside the same PHP-FPM worker) builds the final HTML page
 v
PHP-FPM worker returns that HTML to nginx over the same FastCGI connection
 v
nginx wraps it into an HTTPS response and sends it back over the already-encrypted TLS connection
 v
Browser receives HTTP 200 + HTML, renders the page
```

Verified end-to-end: `curl -sk https://mery.42.fr/` → `HTTP 200`, body contains
`<title>Inception</title>` (the configured `SITE_TITLE`), proving every hop above
actually executed successfully on a real request against this exact stack.

---

## 21. What Happens Underneath Docker

**Docker is not a virtual machine.** A VM virtualizes hardware and runs a full separate
kernel; a Docker container is an ordinary Linux **process** (or small process tree) that
the host's *single, shared* kernel has restricted the view of, using a handful of
built-in kernel features. Nothing about a container "boots" the way a VM does — a
container starting is just the kernel `exec`ing a binary (`nginx`, `mysqld`,
`php-fpm8.2`) with some extra isolation flags set.

The kernel features that make this possible:

- **Linux namespaces** — each namespace type gives a process group its own *private
  view* of some global kernel resource:
  - **PID namespace**: inside the `mariadb` container, `mysqld` sees itself as PID 1,
    even though the host sees it as some ordinary, much higher PID. Verified:
    `docker exec mariadb ps -o pid,comm -p 1` → `1 mysqld`; from the host's own process
    table (`docker top mariadb`), that same process has a normal, unrelated host PID.
  - **Network namespace**: each container gets its own loopback interface, its own
    routing table, and (via the Docker bridge) its own private IP — this is the actual
    underlying mechanism `inception_net` is built on (§16).
  - **Mount namespace**: each container sees its own root filesystem (the image's
    layers plus its writable layer plus any volume mounts) — this is why `/var/www/html`
    can mean completely different things inside `nginx` vs. on the host, and why volumes
    can be "grafted in" at a specific path without the container seeing anything else
    about the host filesystem.
  - (Also used, less directly relevant here: UTS namespace for hostname, IPC namespace
    for shared memory/semaphores, user namespace for UID mapping — not specially
    configured in this project, so containers here run with the default, non-remapped
    UID space, which is exactly why `fclean`'s host-side cleanup needs `sudo`, §9.)
- **cgroups** (control groups): limit and account for a process group's use of CPU,
  memory, and I/O. This project doesn't set explicit limits (no `mem_limit`/`cpus` in
  the compose file — not required by the subject), but every container is still, by
  default, in its own cgroup, which is what lets `docker stats` report separate
  CPU/memory usage per container.
- **Filesystem layers (OverlayFS)**: an image is a stack of read-only layers (one per
  Dockerfile instruction that changes the filesystem); a running container adds one
  writable layer on top. This is why images build fast on rebuild (unchanged layers are
  cached) and why a container's own writes vanish when it's removed but the image
  underneath doesn't change.

**Container PID 1, concretely, in this project:** every one of the three containers is
deliberately arranged so that its *real* long-running service becomes PID 1 — `mysqld`
(via `exec` in `entrypoint.sh`), `php-fpm8.2` (via `exec ... -F`), and `nginx`'s master
process (via `CMD ["nginx", "-g", "daemon off;"]`, with no wrapper script at all). This
matters because PID 1 has special responsibilities in Linux: it's the only process that
receives orphaned children to reap, and it's the direct target of signals Docker sends
on `stop`/`restart` (SIGTERM, then SIGKILL after a grace period). A process that isn't
prepared to be PID 1 (e.g., a plain shell running some other command as a child) can
fail to forward that SIGTERM correctly, causing slow, forceful (SIGKILL) shutdowns
instead of the clean ones `mysqld`/`php-fpm`/`nginx` know how to do on their own. This is
exactly the "read about PID 1" note in the subject.

**Analogy** (kept accurate, not stretched): think of the host kernel as a hotel
building, and each container as a hotel room. Every guest (container) is a real person
in the *same physical building*, using the *same plumbing and electrical systems*
(kernel), but each room has its own lock, its own furniture arrangement, and its own
mailbox (namespaces) — nobody has to build a separate building (a whole new kernel,
i.e., a VM) just to give each guest privacy.

---

## 22. Final Evaluation Questions & Answers

### Q: Why three separate containers instead of one with everything installed?

**Short answer:** the subject requires it, and it mirrors real production architecture —
each service has a different lifecycle, different security exposure, and should be
independently restartable/replaceable.

**Deep explanation:** a single-container "everything" setup couples completely unrelated
failure modes (a PHP bug crashing the whole stack including the database engine),
prevents independently restarting just the web server without also restarting the
database, and — critically for this subject — makes it impossible to enforce that only
NGINX is network-reachable, since everything would share one container's network
namespace.

**How to demonstrate:** `docker compose ps` — three separate `NAME`/`IMAGE` rows, one
per service.

---

### Q: Why does the image need to be named exactly the same as the service?

**Short answer:** it's an explicit subject requirement, enforced here with the `image:`
key.

**Deep explanation:** Compose's default image-naming (`<project>-<service>`) doesn't
satisfy this literally — during this project's audit, the images were originally named
`srcs-nginx`, `srcs-wordpress`, `srcs-mariadb` (from the `srcs/` directory being used as
the Compose project name) before `image: nginx` / `image: wordpress` / `image: mariadb`
was added to force the exact names.

**How to demonstrate:** `docker images` → repository column shows `nginx`, `wordpress`,
`mariadb`.

---

### Q: Why `debian:bookworm` and not `debian:bullseye` or `debian:latest`?

**Short answer:** the subject requires the *penultimate* stable release, and forbids the
`latest` tag entirely. Debian 13 "Trixie" is current stable (released 2025-08-09), which
makes Debian 12 "Bookworm" the penultimate stable release; Bullseye is two releases
behind, not penultimate.

**Deep explanation:** using `latest` is explicitly banned because it's a moving target —
the exact same Dockerfile could build a different, unreproducible image months apart.
An explicit codename tag (`bookworm`) is reproducible and matches a specific, known
release.

**How to demonstrate:** `grep FROM srcs/requirements/*/Dockerfile` → all three say
`debian:bookworm`; `docker exec mariadb cat /etc/debian_version` → `12.x`.

---

### Q: Why is the certificate self-signed, and is that a problem?

**Short answer:** no — the subject requires TLS, not a publicly-trusted certificate;
`mery.42.fr` isn't a real, publicly resolvable domain, so no public CA could issue a
certificate for it anyway.

**Deep explanation:** getting a CA-signed certificate (e.g. via Let's Encrypt) requires
proving control over a *real*, internet-resolvable domain, which contradicts the
subject's own instruction to point a local-only `login.42.fr`-style name at the local
machine via `/etc/hosts`. A self-signed cert still provides real encryption — the
browser warning is purely about *trust*, not about whether the traffic is actually
encrypted (it is).

**How to demonstrate:** `openssl s_client -connect mery.42.fr:443 -tls1_2` shows a
completed handshake and the certificate's `subject=... CN = mery.42.fr`.

---

### Q: How do you prove TLS 1.0/1.1 are actually rejected, not just "configured off"?

**Short answer:** by forcing a client to attempt a TLS 1.1 handshake against the live
server and observing the server's own rejection.

**Deep explanation:** modern OpenSSL clients refuse to even *offer* TLS 1.0/1.1 by
default (a client-side policy, `SECLEVEL`), which can make a naive test look like
"nothing happens" without proving the *server's* behavior. Lowering the client's own
security level (`-cipher "DEFAULT:@SECLEVEL=0"`) forces it to send a real TLS 1.1
ClientHello, which is what actually exercises nginx's `ssl_protocols` directive.

**How to demonstrate:**
```bash
openssl s_client -connect mery.42.fr:443 -tls1_1 -cipher "DEFAULT:@SECLEVEL=0"
```
Verified output: `error:...SSL alert number 70` (`tlsv1 alert protocol version`) — the
server actively rejects the handshake at the protocol-version stage.

---

### Q: Why does WordPress need its own container instead of running inside the NGINX container?

**Short answer:** the subject explicitly requires "WordPress + php-fpm... only, without
nginx" as one container and "NGINX... only" as a separate one.

**Deep explanation:** beyond just following the rule, this reflects the real
architectural split between a web/TLS-terminating layer and an application-execution
layer — nginx has no PHP interpreter at all (§13); PHP execution is a fundamentally
different job with different dependencies (PHP extensions, WP-CLI, the WordPress source
tree) that don't belong in a minimal web server image.

**How to demonstrate:** `docker exec wordpress dpkg -l | grep nginx` → no output;
`docker exec nginx dpkg -l | grep php` → no output.

---

### Q: How does NGINX talk to WordPress if they're different containers with different filesystems?

**Short answer:** over the network (FastCGI on port 9000), not the filesystem — except
for the one path they *do* share, `/var/www/html`, via the common `wp_data` volume.

**Deep explanation:** the actual PHP *execution* happens entirely inside the wordpress
container; nginx only needs to know the **path** of the script to execute
(`SCRIPT_FILENAME`), which is why both containers mount the identical volume at the
identical path — nginx isn't reading the PHP file's contents itself, it's telling
PHP-FPM (running in the other container) which file, at a path *that container also
has*, to run.

**How to demonstrate:** `docker exec nginx ls /var/www/html | head` and
`docker exec wordpress ls /var/www/html | head` show identical contents (same volume,
two mount points).

---

### Q: Why does MariaDB need `bind-address = 0.0.0.0`?

**Short answer:** because WordPress connects to it from a *different container*, not
from `localhost`.

**Deep explanation:** many distro default MariaDB configs bind only to `127.0.0.1` (for
safety on a shared, multi-purpose machine). In a single-container-per-service
architecture, "localhost" inside the mariadb container is a private loopback interface
that no other container can reach — `wordpress` reaches `mariadb` via the Docker
network, arriving on `mariadb`'s *external* (to itself) interface, which requires
binding to `0.0.0.0` (all interfaces) or at least the Docker bridge's interface.

**How to demonstrate:** the `mysqladmin ping -h mariadb -u wp_user ...` loop in
`wordpress`'s own entrypoint log succeeding (`docker logs wordpress` shows
`mysqld is alive` after some `Waiting for MariaDB...` lines) is a live proof of
cross-container connectivity.

---

### Q: Why are there two named volumes instead of one?

**Short answer:** the subject requires exactly this: one for the database, one for the
WordPress files — different data, different containers primarily responsible for it,
different backup/retention reasoning in a real deployment.

**How to demonstrate:** `docker volume ls` → `srcs_wp_data`, `srcs_db_data`.

---

### Q: Why `driver_opts` with `type: none, o: bind` instead of a plain named volume?

**Short answer:** to satisfy *two* requirements at once — "must use named volumes,
bind mounts forbidden" *and* "data must live inside /home/login/data on the host."

**Deep explanation:** a plain named volume (no `driver_opts`) is still a "named volume"
by the subject's definition, but Docker would store its data under
`/var/lib/docker/volumes/...`, not `/home/mery/data`. `driver_opts` with the `local`
driver's `o: bind` option redirects *where* the named volume's storage actually lives on
disk, without changing the fact that it's declared, referenced, and managed as a named
Docker volume (via the top-level `volumes:` key and `volume_name:path` syntax in each
service) rather than a raw host-path bind mount directly in a service's own `volumes:`
list (which would look like `- /home/mery/data/wordpress:/var/www/html` and *would*
violate the "bind mounts not allowed" rule).

**How to demonstrate:**
`docker volume inspect srcs_wp_data --format '{{.Options.device}}'` →
`/home/mery/data/wordpress`.

---

### Q: What actually happens if a container crashes?

**Short answer:** `restart: always` makes Docker restart it automatically.

**Deep explanation:** Docker's restart policies are evaluated by the daemon whenever a
container's main process (PID 1) exits, for any reason — crash, `kill`, or even a clean
`exit 0`. `always` restarts unconditionally (including after `docker stop`/host reboot,
unless the container is explicitly removed); a stricter `on-failure` would only restart
on a non-zero exit code. `always` still satisfies "restart in case of a crash" — it's a
strict superset of that behavior.

**How to demonstrate (actually performed during this project's testing):**
```bash
docker exec mariadb sh -c 'kill 1'
sleep 5
docker ps --filter name=mariadb --format '{{.Names}}: {{.Status}}'
# -> mariadb: Up 4 seconds   (freshly restarted)
```

---

### Q: Why does the `wordpress` entrypoint wait on `mysqladmin ping` instead of just trying to connect immediately?

**Short answer:** `depends_on` only orders container *creation*, not readiness —
MariaDB's own first-run initialization takes real time, so WordPress must actively wait.

**Deep explanation:** without the wait loop, `wp config create`/`wp core install` would
frequently race MariaDB's startup and fail with a connection error, especially on a
freshly wiped volume where MariaDB has to run `mysql_install_db` and its own setup SQL
before it can accept any connection at all.

**How to demonstrate:** `docker logs wordpress` on a fresh `make re` shows several
`Waiting for MariaDB...` lines before `mysqld is alive`.

---

### Q: Isn't a `while`/`until` loop in the entrypoint the same "hacky infinite loop" the subject forbids?

**Short answer:** no — the forbidden pattern is using an infinite loop *as the
container's entire long-running command* to fake "the container is alive"; this
project's loops are short, terminating readiness checks that run once at startup, after
which the container's actual long-running process (`mysqld` / `php-fpm8.2`) takes over
as PID 1 via `exec`.

**How to demonstrate:** `docker top mariadb` / `docker top wordpress` show `mysqld` /
`php-fpm8.2` as the running process, not a shell stuck in a loop.

---

### Q: How do you prove the two required WordPress users actually exist, with a correctly-named administrator?

**Short answer:** `wp user list`.

**How to demonstrate (verified live output):**
```bash
docker exec wordpress wp user list --allow-root --path=/var/www/html --fields=ID,user_login,roles
ID  user_login   roles
1   mery_boss    administrator
2   mery_writer  author
```
`mery_boss` contains none of the forbidden substrings (`admin`, `Admin`, `administrator`,
`Administrator`).

---

### Q: Where do the WordPress admin's and DB user's passwords actually come from — walk through the whole chain.

**Short answer:** a locally-created file → a Docker secret → `/run/secrets/<name>` inside
the container → read by `entrypoint.sh` → passed as a CLI argument to `wp core install`
/ used in a `CREATE USER ... IDENTIFIED BY` statement.

**Deep explanation:** at no point does the value get written to a Dockerfile, an image
layer, `docker-compose.yml` itself, or `.env`. The only two places it physically exists
are the local `secrets/*.txt` file (host-side, `chmod 600`, gitignored) and the
in-memory shell variable inside the entrypoint script that reads it.

**How to demonstrate:**
```bash
docker exec wordpress ls -la /run/secrets/
# credentials, db_password, wp_user_password  (only these three, not db_root_password)
grep -riE "password" srcs/requirements/*/Dockerfile
# (no output)
```

---

### Q: Why doesn't the `wordpress` container have access to `db_root_password`?

**Short answer:** least privilege — it never needs MariaDB's root account, only the
scoped `wp_user` account.

**Deep explanation:** the wordpress service's `secrets:` list in `docker-compose.yml`
only includes `db_password`, `credentials`, `wp_user_password` — `db_root_password` is
listed only under `mariadb`'s `secrets:`. This was a deliberate design choice during the
project's implementation: the readiness-check loop authenticates as `wp_user`, not
`root`, specifically so the more powerful root credential never needs to leave the
`mariadb` container at all.

**How to demonstrate:** `docker exec wordpress ls /run/secrets/` never shows
`db_root_password`; `docker exec mariadb ls /run/secrets/` does.

---

### Q: What's the actual difference between `make down`, `make clean`, and `make fclean`?

**Short answer:** increasing levels of teardown — containers only, then + images/volume
objects, then + the real on-disk data.

**How to demonstrate:** see §9's full explanation and §17's persistence commands.

---

### Q: Why does `fclean` need `sudo` but `all`/`down` don't?

**Short answer:** because the actual data files under `/home/mery/data/...` are owned by
UIDs used *inside* the containers (`mysql`, `www-data`), which the host's `mery` user
does not have permission to delete without elevated privileges — and this is now the
*only* place `sudo` is needed in the whole Makefile.

**Deep explanation:** an earlier version of this project ran `sudo chmod -R 777` on
those same directories inside the normal `all` target, on every single run, as a
workaround for PHP-FPM (running as `www-data`) not being able to write to
WordPress files that `wp-cli` (running as root) had created. That was fixed at the
actual source — `entrypoint.sh` now runs `chown -R www-data:www-data /var/www/html`
itself (§5.2) — which removed the need for `sudo`/`chmod 777` from the normal
build/run path entirely; `fclean`'s deletion of root/other-UID-owned files is the one
genuinely unavoidable privileged operation left.

---

### Q: What would happen during evaluation if you were asked to add a third WordPress user, or change a config value?

**Short answer:** edit `srcs/.env` (for a new username/email) and add one more
`wp user create ...` line to `srcs/requirements/wordpress/tools/entrypoint.sh`, following
the exact same pattern already used for `mery_writer` — then `make re` (or, faster,
delete just `wp-config.php` from the volume to re-trigger the first-run block) to apply
it, since the install logic is guarded by `if [ ! -f wp-config.php ]`.

**Deep explanation:** this is exactly the kind of "brief modification... a few lines of
code to write or rewrite" the subject warns may be requested during the evaluation
(Chapter IX) — understanding *why* the `if [ ! -f wp-config.php ]` guard exists (§5.2) is
what makes it possible to correctly predict that a plain container restart will *not*
pick up the change, but a volume wipe (or manually running the `wp` commands by hand
inside the running container) will.

---

## 23. How to Demonstrate the Project During Evaluation

A practical, in-order sequence, with what to point out after each command:

```bash
make
```
→ Builds (or reuses cached layers for) all three images and starts all three
containers. Point out: no `sudo` needed for this step (§9), and the Makefile's `all`
target is literally the subject's required "set up your entire application" command.

```bash
docker compose -f srcs/docker-compose.yml ps
```
→ Should show `mariadb`, `nginx`, `wordpress`, all `Up`. Point out: only `nginx` has a
`0.0.0.0:443->443` entry in `PORTS` — the other two show bare internal ports, proving
NGINX is the sole entrypoint.

```bash
docker images
```
→ Point out the `nginx`, `wordpress`, `mariadb` repository names (no project-name
prefix), and that `debian:bookworm` is the only pulled base — nothing else was pulled
ready-made.

```bash
docker network ls
docker network inspect srcs_inception_net
```
→ Point out `srcs_inception_net` exists as a `bridge` network, and its `Containers`
section lists all three containers attached to it.

```bash
docker volume ls
docker volume inspect srcs_wp_data --format '{{.Options.device}}'
docker volume inspect srcs_db_data --format '{{.Options.device}}'
```
→ Point out both resolve to `/home/mery/data/wordpress` and `/home/mery/data/mariadb` —
the required host path, backed by genuine named volumes (not raw bind mounts in the
service definition).

```bash
curl -sk https://mery.42.fr/
```
→ Returns the WordPress homepage HTML (`200`). Point out the `-k` is only needed because
the certificate is self-signed (§12), and that this single request already exercised the
full nginx → php-fpm → WordPress → MariaDB chain (§20).

```bash
openssl s_client -connect mery.42.fr:443 -tls1_2 </dev/null
openssl s_client -connect mery.42.fr:443 -tls1_1 -cipher "DEFAULT:@SECLEVEL=0" </dev/null
```
→ First succeeds (`New, TLSv1.2, Cipher is ...`); second is rejected with a
`protocol_version` alert — live proof `ssl_protocols TLSv1.2 TLSv1.3;` is enforced, not
just configured.

```bash
docker exec wordpress wp user list --allow-root --path=/var/www/html --fields=ID,user_login,roles
```
→ Shows exactly two users, `mery_boss` (`administrator`) and `mery_writer` (`author`) —
the required two-user setup with a compliant admin username.

```bash
docker exec mariadb sh -c 'mysql -u root -p"$(cat /run/secrets/db_root_password)" -e "SELECT User,Host FROM mysql.user;"'
```
→ Shows `wp_user@%` alongside the built-in system accounts — the application DB user
exists with the correct host wildcard for cross-container access.

```bash
docker exec mariadb sh -c 'kill 1'; sleep 5; docker compose -f srcs/docker-compose.yml ps
```
→ `mariadb` shows a fresh, short "Up" time — proves the crash-restart requirement live.

```bash
make down && make
docker exec mariadb sh -c 'mysql -u root -p"$(cat /run/secrets/db_root_password)" -e "SELECT User FROM mysql.user WHERE User=\"wp_user\";"'
```
→ Still shows `wp_user` after the full container recreation — proves persistence via
named volumes.

---

## 24. Testing

Every test below was actually executed against this exact implementation while
preparing this document (and originally, while building it). Real commands, real
observed output.

```text
Test: Clean build from a fully wiped state
Command: docker compose down; (wipe /home/mery/data/*); make
Purpose: verify the Makefile + entrypoint scripts correctly perform first-run
  initialization with no pre-existing data, exactly as a fresh evaluation VM would see it.
Expected: 3 containers Up; MariaDB has wordpress DB + wp_user; WordPress installed with 2 users.
Actual: initially FAILED — wp_user did not exist, WordPress hung on "Waiting for
  MariaDB..." forever. Root cause found: Debian's mariadb-server postinst pre-populates
  /var/lib/mysql at build time, and Docker's copy-into-empty-volume behavior seeded the
  fresh volume with that unconfigured database, making entrypoint.sh's
  `if [ ! -d "/var/lib/mysql/mysql" ]` check false on the very first run. Fixed by adding
  `rm -rf /var/lib/mysql/*` to the mariadb Dockerfile after package install. Re-ran the
  identical test after the fix.
Result: PASS (after fix) — wp_user created, WordPress installed successfully with both
  users, confirmed via `wp user list` and `SELECT User,Host FROM mysql.user`.
```

```text
Test: TLS version enforcement
Command: openssl s_client -connect mery.42.fr:443 -tls1_2
         openssl s_client -connect mery.42.fr:443 -tls1_3
         openssl s_client -connect mery.42.fr:443 -tls1_1 -cipher "DEFAULT:@SECLEVEL=0"
Purpose: verify nginx only accepts TLSv1.2/TLSv1.3, per the subject's mandatory
  requirement.
Expected: 1.2 and 1.3 succeed; 1.1 is rejected.
Actual: 1.2 -> "New, TLSv1.2, Cipher is ECDHE-RSA-AES256-GCM-SHA384".
        1.3 -> "New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384".
        1.1 (forced) -> "SSL alert number 70" / "tlsv1 alert protocol version" (rejected).
Result: PASS.
```

```text
Test: HTTPS end-to-end content
Command: curl -sk https://mery.42.fr/
Purpose: verify the full request chain (nginx -> php-fpm -> WordPress -> MariaDB)
  actually produces a real page.
Expected: HTTP 200, page contains the configured site title.
Actual: HTTP 200; response body contains <title>Inception</title> (matches
  SITE_TITLE=Inception in srcs/.env).
Result: PASS.
```

```text
Test: WordPress user requirement
Command: docker exec wordpress wp user list --allow-root --path=/var/www/html --fields=ID,user_login,user_email,roles
Purpose: verify exactly two users exist, one administrator, admin username compliant.
Expected: 2 users; 1 administrator whose login doesn't contain admin/Admin/
  administrator/Administrator.
Actual: ID 1 mery_boss administrator; ID 2 mery_writer author.
Result: PASS.
```

```text
Test: No plaintext secrets anywhere reachable
Command: docker exec wordpress env | grep -i pass ; docker exec mariadb env | grep -i pass ;
         grep -riE "password" srcs/requirements/*/Dockerfile
Purpose: verify passwords never leak into a container's process environment or any
  Dockerfile.
Expected: no output from any of the three commands.
Actual: no output from any of the three commands.
Result: PASS.
```

```text
Test: Secrets correctly scoped per container
Command: docker exec wordpress ls -la /run/secrets/ ; docker exec mariadb ls -la /run/secrets/
Purpose: verify each container only receives the secrets it actually needs.
Expected: wordpress has credentials, db_password, wp_user_password (not
  db_root_password); mariadb has db_password, db_root_password.
Actual: matched exactly as expected.
Result: PASS.
```

```text
Test: Named volumes physically backed by /home/mery/data
Command: docker volume inspect srcs_wp_data srcs_db_data --format '{{.Name}}: {{.Options.device}}'
Purpose: verify the "store inside /home/login/data" requirement.
Expected: srcs_wp_data -> /home/mery/data/wordpress ; srcs_db_data -> /home/mery/data/mariadb
Actual: exactly that.
Result: PASS.
```

```text
Test: Restart-on-crash
Command: docker exec mariadb sh -c 'kill 1'; sleep 5; docker ps --filter name=mariadb --format '{{.Names}}: {{.Status}}'
Purpose: verify restart: always actually recovers from a killed PID 1.
Expected: mariadb container restarts automatically.
Actual: "mariadb: Up 4 seconds" (freshly restarted); wp_user still present afterward
  (data intact from the volume).
Result: PASS.
```

```text
Test: Container/data persistence across a normal down+up cycle
Command: make down; make; (query wp_user); curl the site
Purpose: verify make down does not destroy data (only make fclean should).
Expected: wp_user still exists, site still serves the same content, no re-install occurs.
Actual: wp_user present; curl returned HTTP 200 with the same page title; no
  "Waiting for MariaDB..." install-time behavior in the logs beyond the readiness wait
  (i.e., the `if [ ! -f wp-config.php ]` / `if [ ! -d .../mysql ]` guards correctly
  skipped reinstallation).
Result: PASS.
```

```text
Test: No forbidden network/entrypoint patterns
Command: grep -rn "network_mode\|--link\|links:" srcs/ ; grep -rnE "tail -f|sleep infinity|while true" srcs/requirements/*/Dockerfile srcs/requirements/*/tools/*.sh
Purpose: verify none of the subject's explicitly banned patterns are present.
Expected: no matches.
Actual: no matches (both greps returned nothing beyond expected false-positive-free
  results).
Result: PASS.
```

```text
Test: Compose file validity / no obsolete keys
Command: docker compose -f srcs/docker-compose.yml config
Purpose: verify the file parses cleanly with no warnings.
Expected: exits 0, no warnings.
Actual: exits 0, no warnings (an earlier obsolete top-level `version: '3.8'` key,
  which produced a deprecation warning, was removed during the audit).
Result: PASS.
```

```text
Test: No forbidden pulled images left in the Docker daemon
Command: docker images ; docker ps -a
Purpose: verify no leftover ready-made images/containers exist that would violate the
  "forbidden to pull ready-made images" rule if noticed during evaluation.
Expected: only nginx, wordpress, mariadb (self-built) and debian:bookworm
  (explicitly excluded base image) present.
Actual: initially found and removed an orphaned `test_mariadb` container built
  directly from the official, pulled `mariadb:latest` Docker Hub image, plus 3 stale
  pre-fix images (srcs-nginx/srcs-wordpress/srcs-mariadb). After cleanup: only the 4
  expected images remain.
Result: PASS (after cleanup).
```

---

## 25. Debugging Guide

```text
Layer: Docker itself
Check: is the daemon running, are all 3 containers even created?
Command: docker compose -f srcs/docker-compose.yml ps -a
Problem indicator: a service missing entirely, or status "Exited" / "Restarting"
Success indicator: all 3 rows show "Up"
```

```text
Layer: Network
Check: is inception_net created, are all 3 containers attached to it?
Command: docker network inspect srcs_inception_net
Problem indicator: fewer than 3 containers listed under "Containers"
Success indicator: nginx, wordpress, mariadb all listed, each with an IP in the same subnet
```

```text
Layer: NGINX
Check: did nginx start, is it listening on 443, is the config valid?
Command: docker logs nginx ; docker exec nginx nginx -t (config syntax test, if a
  shell/nginx binary is available); docker top nginx
Problem indicator: no "nginx: master process" in `docker top nginx`; logs show a
  config parse error
Success indicator: docker top nginx shows a master + worker process; curl -sk
  https://mery.42.fr/ returns a response (even an error page means nginx itself is up)
```

```text
Layer: PHP-FPM (inside the wordpress container)
Check: is php-fpm running as PID 1, are worker processes present?
Command: docker exec wordpress ps aux ; docker logs wordpress
Problem indicator: "Waiting for MariaDB..." repeating forever in logs (MariaDB
  unreachable); no php-fpm processes in `ps aux`
Success indicator: ps aux shows "php-fpm: master process" (PID 1, root) plus 2+ "php-fpm:
  pool www" workers (www-data)
```

```text
Layer: WordPress
Check: did installation complete, does wp-config.php exist, are the users present?
Command: docker exec wordpress test -f /var/www/html/wp-config.php && echo OK
         docker exec wordpress wp user list --allow-root --path=/var/www/html
Problem indicator: wp-config.php missing (install never ran, or the volume was wiped
  mid-way through and the entrypoint hasn't re-run); wp user list errors out
  (database unreachable, or wrong credentials in wp-config.php)
Success indicator: wp-config.php exists; wp user list shows the two expected users
```

```text
Layer: MariaDB
Check: did it initialize correctly, does wp_user actually exist with the right grants?
Command: docker logs mariadb
         docker exec mariadb sh -c 'mysql -u root -p"$(cat /run/secrets/db_root_password)" -e "SELECT User,Host FROM mysql.user; SHOW GRANTS FOR wp_user;"'
Problem indicator: logs show only one "Starting MariaDB... as process 1" with no
  earlier setup activity (the exact symptom of the build-time-pre-initialized-volume bug
  described in §5.1/§24 — if ever seen again, e.g., after a Dockerfile edit that
  reintroduces baked-in /var/lib/mysql content); wp_user missing from the SELECT
Success indicator: "mysqld: ready for connections" in the logs; wp_user@% present with
  ALL PRIVILEGES on `wordpress`.*
```

---

## 26. Why Each Component Exists

| Component | Why it exists | What it does | Depends on | Used by |
|---|---|---|---|---|
| `Makefile` | Subject requires a single root-level build/run entry point | Creates host data dirs, drives `docker compose up -d --build`, plus down/clean/fclean/re | `srcs/docker-compose.yml`, Docker Compose | The student/evaluator directly |
| `srcs/docker-compose.yml` | Subject requires Docker Compose orchestration | Declares 3 services, 1 network, 2 named volumes, 4 secrets | The 3 Dockerfiles, `srcs/.env`, `secrets/*.txt` | `Makefile` |
| `srcs/.env` | Subject mandates env-var-based, `.env`-sourced configuration | Supplies non-confidential runtime config to wordpress/mariadb | Nothing | `docker-compose.yml`'s `env_file:` |
| `secrets/*.txt` | Subject strongly recommends Docker secrets for confidential data; Git-exposed credentials fail the project | Hold the 4 actual passwords, mounted read-only per-container | Nothing (created locally, gitignored) | `docker-compose.yml`'s top-level `secrets:` |
| `nginx` image/container | Subject requires NGINX as the sole, TLS-only entrypoint | Terminates TLS, serves static files, proxies PHP requests via FastCGI | `wordpress:9000` reachability, the `wp_data` volume, the baked-in TLS cert | The browser/`curl` (external) |
| `wordpress` image/container | Subject requires WordPress+php-fpm, isolated from nginx | Runs the WordPress PHP application via PHP-FPM; performs one-time WP install | `mariadb:3306` reachability, `wp_data` volume, 3 secrets, `.env` | `nginx` (via FastCGI) |
| `mariadb` image/container | Subject requires MariaDB, isolated from nginx | Stores all WordPress content/config in the `wordpress` schema | `db_data` volume, 2 secrets, `.env` | `wordpress` (via MySQL protocol) |
| `inception_net` | Subject requires a real, named Docker network (no host/--link) | Provides isolated connectivity + DNS-by-service-name between all 3 containers | The `bridge` driver | All 3 services |
| `wp_data` volume | Subject requires a dedicated volume for WordPress files | Persists `/var/www/html` across container recreation | Host dir `/home/mery/data/wordpress` | `nginx`, `wordpress` |
| `db_data` volume | Subject requires a dedicated volume for the WordPress database | Persists `/var/lib/mysql` across container recreation | Host dir `/home/mery/data/mariadb` | `mariadb` |
| `README.md` / `USER_DOC.md` / `DEV_DOC.md` | Subject explicitly requires all three, with defined content | Explain the project, how to use it, and how to develop/set it up | Accurately describing the real implementation | Evaluators, future maintainers |

---

## 27. Complete File Relationship Map

```text
Makefile
  |
  |  invokes
  v
srcs/docker-compose.yml  ------------------------------+
  |  build: (per service)                               |  secrets: (top-level)
  |                                                      |  file: ../secrets/*.txt
  v                                                      v
srcs/requirements/<svc>/Dockerfile              secrets/db_root_password.txt
  |                                              secrets/db_password.txt
  |  COPY conf/*, tools/entrypoint.sh            secrets/credentials.txt
  |  FROM debian:bookworm                        secrets/wp_user_password.txt
  v                                                      |
built image: nginx / wordpress / mariadb                 |  mounted at /run/secrets/<name>
  |                                                      v
  |  docker compose up -d --build            read by tools/entrypoint.sh (mariadb, wordpress)
  v
running container: nginx / wordpress / mariadb
  |
  |  env_file: .env  (wordpress, mariadb only)
  v
srcs/.env  --------------------------------->  read as $VARS by tools/entrypoint.sh
  |
  |  entrypoint.sh (mariadb) creates DB + wp_user, using $MYSQL_DATABASE/$MYSQL_USER
  |  entrypoint.sh (wordpress) runs `wp core install`/`wp user create`, using
  |    $DOMAIN_NAME/$SITE_TITLE/$ADMIN_USER/$ADMIN_EMAIL/$WP_USER/$WP_USER_EMAIL
  v
Named volumes (final, persistent result):
  wp_data -> /home/mery/data/wordpress   (WordPress files, incl. wp-config.php)
  db_data -> /home/mery/data/mariadb     (MariaDB's actual tables)
  |
  |  both also read at runtime by nginx (wp_data, for serving files + SCRIPT_FILENAME)
  v
srcs/requirements/nginx/conf/nginx.conf
  |  fastcgi_pass wordpress:9000  ---------------->  wordpress container, port 9000
  |  ssl_certificate/key (baked in at build time by the nginx Dockerfile)
  v
Final result: https://mery.42.fr serves the actual WordPress site
```

In one sentence: the **Makefile** hands control to **Docker Compose**, which reads
**`docker-compose.yml`** to build three images from three **Dockerfiles** (each pulling
in its own `conf/` and `tools/entrypoint.sh`), start three containers wired together by
one **network** and fed by **`.env`** (non-secret config) and **`secrets/`**
(passwords), whose actual state — the WordPress site and its database — lives entirely
in two **named volumes** on the host, so that a browser hitting **`nginx.conf`**'s single
HTTPS entrypoint ultimately gets served a page built by **WordPress** querying
**MariaDB**.

---

## 28. Final Summary

### Architecture Summary

Three single-responsibility containers (`nginx`, `wordpress`, `mariadb`), built from
`debian:bookworm`, wired together by one custom bridge network (`inception_net`), with
only `nginx` reachable from the host (port 443, TLS 1.2/1.3 only). WordPress's files and
MariaDB's database each live in a dedicated Docker named volume, physically stored under
`/home/mery/data` on the host, so both survive container recreation.

### Technology Summary

- **Docker / Docker Compose** — build and orchestrate the three containers as one
  declarative system.
- **NGINX** (1.22.1, from Debian bookworm) — HTTPS termination and reverse proxy.
- **PHP-FPM 8.2** — executes WordPress's PHP code, invoked by NGINX over FastCGI.
- **WordPress** (latest, downloaded at build time) — the CMS application, installed and
  configured via **WP-CLI 2.12.0**.
- **MariaDB 10.11** — the SQL database backing WordPress.
- **Docker secrets** — deliver the 4 passwords to only the containers that need them,
  without ever touching an image layer or the Git repository.

### File Summary

`Makefile` (build/run entry point) → `srcs/docker-compose.yml` (system definition) →
three `Dockerfile`s + their `conf/` and `tools/entrypoint.sh` (per-service image/runtime
logic) → `srcs/.env` (non-secret config) + `secrets/*.txt` (secret config) →
`README.md`/`USER_DOC.md`/`DEV_DOC.md` (required documentation).

### Command Summary

`make` to build/run everything; `docker compose ps/logs` to inspect; `docker exec` to
run commands (`wp user list`, `mysql -e ...`) inside a container for verification;
`openssl s_client` to prove TLS enforcement; `make down`/`fclean` for increasing levels
of teardown.

### Requirement Summary

Every mandatory requirement in §2's table was implemented and verified against a real,
running instance of this exact stack — image naming, penultimate-stable base OS,
TLS-only NGINX as sole entrypoint, WordPress+php-fpm and MariaDB each isolated without
nginx, two named volumes backed by `/home/mery/data`, a real custom network, crash
restart, no forbidden patterns, two correctly-named WordPress users, the `mery.42.fr`
domain, no `latest` tag, no passwords in Dockerfiles, mandatory `.env` plus Docker
secrets for confidentials, and all three required documentation files. Bonus was
deliberately not implemented (optional, and only graded after a perfect mandatory part).

### Evaluation Summary — the concepts to have solid before the evaluator arrives

1. **Containers are processes, not VMs** — be ready to explain namespaces/cgroups/PID 1
   in your own words (§21).
2. **Why each container is separate**, and what would break (network exposure,
   coupling) if they weren't (§1, §22).
3. **The exact data path of one HTTP request**, hop by hop, protocol by protocol,
   including *why* nginx can't run PHP itself (§13, §20).
4. **The first-run vs. every-run distinction** in both entrypoint scripts — the `if`
   guards, and what they protect against (§5) — including the real bug found and fixed
   during this project's own build (Debian's postinst pre-seeding the volume, §5.1/§24).
5. **Where every password lives and how it gets to the process that needs it**,
   end-to-end, and why that's different from just using `.env` for everything (§18).
6. **The three-level teardown** (`down` / `clean` / `fclean`) and *why* `fclean`
   specifically needs `sudo` while nothing else does (§9, §22).
7. **How to prove, live, with a command**, every one of the above — not just describe
   it (§23, §24) — since the evaluation explicitly rewards demonstrated, not just
   claimed, understanding.
