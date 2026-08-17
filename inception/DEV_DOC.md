*This project has been created as part of the 42 curriculum by mery.*

# Developer documentation

## Setting up the environment from scratch

### Prerequisites

- A Linux host or VM with Docker and Docker Compose (v2) installed.
- `mery.42.fr` resolving to the host, e.g. by adding to `/etc/hosts`:
  ```
  127.0.0.1  mery.42.fr
  ```

### Configuration files

`srcs/.env` holds the non-confidential configuration and already exists
in this repository (domain name, database name, usernames, emails). Edit
it if you need different values.

### Secrets

Passwords are **not** read from `.env`; each one is a Docker secret, read
from a file under `secrets/` at the repository root. Before the first
run, create the four files it expects (`docker-compose.yml` references
them under `srcs/../secrets/`, i.e. `secrets/` at the repo root):

```sh
mkdir -p secrets
echo -n 'your-mariadb-root-password'   > secrets/db_root_password.txt
echo -n 'your-wordpress-db-password'   > secrets/db_password.txt
echo -n 'your-wp-admin-password'       > secrets/credentials.txt
echo -n 'your-wp-second-user-password' > secrets/wp_user_password.txt
chmod 600 secrets/*.txt
```

These files (and `srcs/.env`) are listed in `.gitignore` and must never
be committed.

Note: the WordPress administrator username is set by `ADMIN_USER` in
`srcs/.env` and must not contain `admin`/`Admin`/`administrator`/
`Administrator` in any form — this is enforced by the subject, not by
the code, so keep that in mind if you change it.

## Building and launching the project

Everything is driven by the root `Makefile`, which wraps
`docker compose -f srcs/docker-compose.yml`:

```sh
make        # create host data directories, build images, start containers
make down   # stop containers (data and images are kept)
make clean  # down + remove images and named volumes
make fclean # clean + delete the data under /home/mery/data
make re     # fclean + all (full rebuild from a clean state)
```

`make` builds every image locally from `srcs/requirements/*/Dockerfile`
(nothing is pulled from Docker Hub except the `debian:bookworm` base) and
starts the three containers on the `inception_net` bridge network defined
in `srcs/docker-compose.yml`.

## Managing containers and volumes

```sh
docker compose -f srcs/docker-compose.yml ps            # container status
docker compose -f srcs/docker-compose.yml logs -f <svc>  # follow logs
docker compose -f srcs/docker-compose.yml exec <svc> sh  # shell into a container
docker volume ls                                          # list volumes
docker volume inspect srcs_wp_data                         # inspect a volume
```

## Where project data lives and how it persists

Two named volumes are declared in `srcs/docker-compose.yml`:

- `wp_data` → mounted at `/var/www/html` in both `nginx` and `wordpress`
  (the WordPress files: core, themes, plugins, uploads).
- `db_data` → mounted at `/var/lib/mysql` in `mariadb` (the database).

Both are declared with the `local` driver and `driver_opts` pointing at a
fixed host path, so Docker manages them as named volumes while their
actual data is stored under `/home/mery/data` on the host
(`/home/mery/data/wordpress` and `/home/mery/data/mariadb`), as required
by the subject. Removing the containers (`make down`) does not touch this
data; only `make fclean` deletes it.

The container entrypoint scripts (`srcs/requirements/*/tools/entrypoint.sh`)
detect first-run vs. an already-initialized volume: MariaDB only runs
`mysql_install_db` and the initial `CREATE DATABASE/USER` if
`/var/lib/mysql/mysql` doesn't exist yet, and WordPress only runs
`wp core install` if `wp-config.php` doesn't exist yet. On subsequent
restarts, both containers just start their long-running process directly
against the existing data.
