*This project has been created as part of the 42 curriculum.*

# Developer documentation

## Prerequisites

- A Linux host (or VM) with Docker and Docker Compose (v2) installed.
- `memahamo.42.fr` resolving to the host, e.g. by adding to `/etc/hosts`:
  ```
  127.0.0.1  memahamo.42.fr
  ```

## Configuration

Everything the stack needs is in `srcs/.env`, loaded into the containers
via `env_file` in `docker-compose.yml`. It already exists in this
repository; edit it if you need different values:

- `DOMAIN_NAME` — the site's domain (used by nginx's certificate and by
  WordPress).
- `MYSQL_DATABASE`, `MYSQL_USER`, `MYSQL_PASSWORD`, `MYSQL_ROOT_PASSWORD`
  — MariaDB database, application user and root credentials.
- `SITE_TITLE` — the WordPress site title.
- `ADMIN_USER`, `ADMIN_PASSWORD`, `ADMIN_EMAIL` — the WordPress
  administrator account created on first install.
- `WP_USER`, `WP_USER_PASSWORD`, `WP_USER_EMAIL` — a second, non-admin
  WordPress user created on first install.
- `FTP_PASSWORD` — password for the `ftpuser` account in the `ftp`
  container.

There is no separate secrets mechanism: all values, including passwords,
live in this one file, which is committed to the repository as-is.

## How the first run works

The `mariadb` and `wordpress` containers detect whether they are
starting for the first time and only run their setup once:

- `mariadb` (`srcs/requirements/mariadb/tools/entrypoint.sh`) runs
  `mysql_install_db` and creates the database/user only if
  `/var/lib/mysql/mysql` doesn't exist yet.
- `wordpress` (`srcs/requirements/wordpress/tools/entrypoint.sh`) waits
  for MariaDB to answer, then, only if `wp-config.php` doesn't exist yet,
  installs WordPress core via WP-CLI, creates the admin and second user,
  and installs/activates the Redis object-cache plugin pointed at the
  `redis` container.

On every restart after that, both containers skip straight to starting
their long-running process (`mysqld`, `php-fpm`) against the existing
data.

## Building and running

Everything is driven by the root `Makefile`, which wraps
`docker compose -f srcs/docker-compose.yml`:

```sh
make        # create the host data directories, build every image, start the stack
make clean  # stop the containers and remove containers, images and volumes
make fclean # clean + delete the data under /home/memahamo/data
make re     # fclean + all (full rebuild from a clean state)
```

`make` builds all eight images locally from
`srcs/requirements/**/Dockerfile` (the only base pulled from Docker Hub
is `debian:bookworm`) and starts them on the `inception_net` bridge
network.

## Managing containers and volumes

```sh
docker compose -f srcs/docker-compose.yml ps            # container status
docker compose -f srcs/docker-compose.yml logs -f <svc> # follow logs
docker compose -f srcs/docker-compose.yml exec <svc> sh # shell into a container
docker volume ls                                        # list volumes
docker volume inspect srcs_wp_data                       # inspect a volume
```

## Where project data lives and how it persists

Two named volumes are declared in `srcs/docker-compose.yml`:

- `wp_data` → mounted at `/var/www/html` in `nginx`, `wordpress` and
  `ftp` (the WordPress files: core, themes, plugins, uploads).
- `db_data` → mounted at `/var/lib/mysql` in `mariadb` (the database).

Both use the `local` driver with `driver_opts` pointing at a fixed host
path, so the data physically lives under `/home/memahamo/data`
(`/home/memahamo/data/wordpress` and `/home/memahamo/data/mariadb`).
`make clean` removes the containers/images/volumes but leaves this data
alone; only `make fclean` deletes it.

## Project layout

Each service lives under `srcs/requirements/<service>/` (bonus services
under `srcs/requirements/bonus/<service>/`) with the same layout:

- `Dockerfile` — builds the image from `debian:bookworm`.
- `conf/` — the service's configuration file(s), copied into the image
  at build time (nginx vhost, vsftpd config, redis config, ...).
- `tools/entrypoint.sh` — the container's PID 1 process: waits for any
  dependency, does first-run setup if needed, then `exec`s the real
  long-running process so it receives signals directly.

## Services in the stack

| Container   | Depends on         | Notes                                            |
|-------------|---------------------|---------------------------------------------------|
| `mariadb`   | —                    | Database for WordPress.                           |
| `redis`     | —                    | Object cache for WordPress.                       |
| `wordpress` | `mariadb`, `redis`   | WordPress + PHP-FPM, listens on port 9000.        |
| `static`    | —                    | Standalone static site, listens on port 90.       |
| `nginx`     | `wordpress`, `static`| Only container publishing a port to the host (443).|
| `adminer`   | `mariadb`            | Publishes port 8080 directly.                     |
| `ftp`       | `wordpress`          | Publishes port 21 and 30000-30009 directly.       |
| `netdata`   | —                    | Publishes port 19999 directly, monitors the host.  |
