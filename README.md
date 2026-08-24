*This project has been created as part of the 42 curriculum by mery.*

## Description

Inception is a system administration project. It builds a small self-hosted
web infrastructure entirely with Docker: a WordPress site served over HTTPS,
running on top of NGINX, PHP-FPM and MariaDB, with every image built from
scratch (no ready-made images from Docker Hub) and orchestrated with Docker
Compose.

The final result is a WordPress website reachable at `https://mery.42.fr`,
composed of three containers that each run one service:

- **nginx** — the only entrypoint of the infrastructure, terminates TLS
  (TLSv1.2/TLSv1.3 only) on port 443 and forwards PHP requests to WordPress.
- **wordpress** — WordPress + PHP-FPM, no web server of its own.
- **mariadb** — the WordPress database.

## Instructions

Requirements: a Linux host (or VM) with Docker and Docker Compose installed,
and `mery.42.fr` resolving to the host (e.g. an entry in `/etc/hosts`).

```sh
git clone <this repository>
cd inception
make            # builds the images and starts the stack
```

Then open `https://mery.42.fr` in a browser (the certificate is
self-signed, so the browser will warn about it — this is expected).

See [DEV_DOC.md](DEV_DOC.md) for full setup-from-scratch details (secrets,
environment file, Makefile targets) and [USER_DOC.md](USER_DOC.md) for how
to use the running site.

## Resources

- [Docker documentation](https://docs.docker.com/)
- [Docker Compose file reference](https://docs.docker.com/compose/compose-file/)
- [NGINX documentation](https://nginx.org/en/docs/)
- [WP-CLI documentation](https://wp-cli.org/)
- [MariaDB documentation](https://mariadb.com/kb/en/documentation/)
- [42's Inception subject](en.subject.pdf)

**AI usage:** AI (Claude) was used to audit and rewrite the existing
Docker setup against the project subject: reviewing every Dockerfile,
compose file, entrypoint script and config for correctness, security and
compliance (base image versions, TLS config, Docker secrets, named volumes,
WordPress user rules), removing dead/forbidden artifacts (a pulled
`mariadb:latest` image, a `chmod 777` permission workaround), and writing
this documentation. Every change was reviewed and tested by rebuilding and
running the full stack before being kept.

## Project description

### Why Docker

Docker lets each service (web server, application, database) run in its
own isolated, reproducible environment, built from a single declarative
recipe (the `Dockerfile`) instead of a manually configured machine. This
project builds each image itself from a Debian base — nothing is pulled
pre-built — so the whole infrastructure can be recreated identically from
source with `make`.

### Sources in this project

- `srcs/docker-compose.yml` — defines the three services, their network,
  their volumes and their secrets.
- `srcs/requirements/<service>/Dockerfile` — one per service, builds the
  image from `debian:bookworm`.
- `srcs/requirements/<service>/conf/` — service configuration (NGINX
  virtual host, PHP-FPM pool, MariaDB server settings).
- `srcs/requirements/<service>/tools/entrypoint.sh` — the container's PID 1
  process: waits for dependencies, performs first-run setup (database/user
  creation, WordPress install), then `exec`s the real long-running process
  (`mysqld`, `php-fpm`, `nginx`) so it directly receives signals.

### Design choices and comparisons

**Virtual Machines vs Docker** — A VM virtualizes an entire operating
system (kernel included), which is heavy and slow to start. A Docker
container shares the host kernel and only isolates the process, its
filesystem and its network — much lighter, and it starts in seconds. The
subject asks for the whole project to be done *inside* a VM specifically
so that Docker itself (which needs a Linux kernel) can be evaluated
without touching the grader's own machine; Docker is the tool used
*inside* that VM to isolate each service.

**Secrets vs Environment variables** — Environment variables (`.env`,
`env_file`) are convenient for configuration, but they are visible in
`docker inspect` and in the process environment of anything running in
the container. Docker secrets are mounted as files under
`/run/secrets/<name>` only inside the containers that declare them, and
are never persisted in the image layers or the compose configuration
output. In this project, non-confidential configuration (domain name,
database name, usernames, emails) lives in `srcs/.env`; every password
(MariaDB root password, WordPress database password, WordPress admin
password, WordPress second user password) is a Docker secret sourced
from a local `secrets/*.txt` file that is never committed to Git.

**Docker network vs Host network** — Using the host network would put
containers directly on the host's network stack, with no isolation and a
risk of port collisions; it is explicitly forbidden by the subject. This
project defines a dedicated bridge network (`inception_net`) in
`docker-compose.yml`. Containers reach each other by service name
(`wordpress:9000`, `mariadb:3306`) over this private network, and only
NGINX's port 443 is published to the host — the only entrypoint into the
infrastructure.

**Docker volumes vs Bind mounts** — A bind mount ties a container path
directly to an arbitrary host path with no lifecycle management from
Docker. A named volume is managed by Docker and can be inspected, backed
up and moved independently of any single container. The subject requires
named volumes (bind mounts are explicitly forbidden) while also requiring
the data to physically live under `/home/mery/data` on the host: this
project uses named volumes (`wp_data`, `db_data`) configured with the
`local` driver's `o: bind` option, which gives a Docker-managed volume
that is backed by that specific host directory — satisfying both
constraints at once.
