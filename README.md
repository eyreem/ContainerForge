*This project has been created as part of the 42 curriculum.*

# Inception

Inception is a system administration project that builds a small
self-hosted web infrastructure entirely with Docker. Every service runs
in its own container, built from a plain `debian:bookworm` base image (no
ready-made service images from Docker Hub), and the whole stack is
orchestrated with Docker Compose and driven by a `Makefile`.

The end result is a WordPress website reachable at `https://memahamo.42.fr`.

## Services

All containers run on a single Docker bridge network (`inception_net`)
and talk to each other by service name.

**Core stack**

| Container   | Role                                                         |
|-------------|---------------------------------------------------------------|
| `nginx`     | Single public entrypoint. Serves HTTPS on port 443 (TLS 1.2/1.3, self-signed certificate) and forwards PHP requests to WordPress. |
| `wordpress` | Runs WordPress on PHP-FPM (no bundled web server). Installed and configured automatically on first boot via WP-CLI. |
| `mariadb`   | The WordPress database. Initialized automatically on first boot. |

**Bonus services**

| Container | Role                                                              |
|-----------|--------------------------------------------------------------------|
| `redis`   | In-memory object cache used by WordPress (via the Redis Object Cache plugin). |
| `adminer` | Web-based database admin UI, published on port 8080.              |
| `ftp`     | vsftpd server giving FTP access to the WordPress files (port 21, passive range 30000-30009). |
| `static`  | A small standalone static HTML site, reverse-proxied by `nginx` under `/static/`. |
| `netdata` | Real-time system and container monitoring dashboard, published on port 19999. |

## How it's built

Each service lives under `srcs/requirements/<service>/` (bonus services
under `srcs/requirements/bonus/<service>/`) and follows the same layout:

- `Dockerfile` — builds the image from `debian:bookworm`.
- `conf/` — the service's configuration file(s) (nginx vhost, vsftpd
  config, redis config, ...), copied into the image.
- `tools/entrypoint.sh` — the container's startup script: it waits for
  any dependency to be ready, performs first-run setup if needed
  (database creation, WordPress install, user creation), then `exec`s the
  actual long-running process (`mysqld`, `php-fpm`, `nginx`, ...).

`srcs/docker-compose.yml` defines all eight services, the shared network
and the two named volumes.

## Data persistence

Two named volumes keep data across restarts:

- `wp_data` → `/var/www/html` (WordPress files), shared by `nginx`,
  `wordpress` and `ftp`.
- `db_data` → `/var/lib/mysql` (the database), used by `mariadb`.

Both use the `local` driver with `driver_opts` binding them to a fixed
host path, so the data physically lives under `/home/memahamo/data` on the
host (`/home/memahamo/data/wordpress` and `/home/memahamo/data/mariadb`).

## Configuration

`srcs/.env` holds the stack's configuration: the domain name, database
name/user, WordPress site title, and the WordPress/FTP usernames,
emails and passwords. It is loaded into the containers via `env_file` in
`docker-compose.yml`.

## Usage

Requirements: a Linux host with Docker and Docker Compose, and
`memahamo.42.fr` resolving to the host (e.g. an entry in `/etc/hosts`).

```sh
make        # create the host data directories, build the images, start the stack
make clean  # stop and remove the containers, images and volumes
make fclean # clean + delete the data under /home/memahamo/data
make re     # fclean + all (full rebuild from a clean state)
```

Once running:

- `https://memahamo.42.fr` — the WordPress site
- `https://memahamo.42.fr/wp-admin` — the WordPress admin panel
- `https://memahamo.42.fr/static/` — the static site (bonus)
- `http://<host>:8080` — Adminer (bonus)
- `ftp://<host>:21` — FTP access to the WordPress files (bonus)
- `http://<host>:19999` — Netdata dashboard (bonus)

The TLS certificate is self-signed, so the browser will warn about it on
first visit — this is expected.
