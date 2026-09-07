*This project has been created as part of the 42 curriculum.*

# User documentation

## What services are provided

The stack is a self-hosted WordPress website, made of eight containers:

| Container   | Role                                                          | Exposed on host    |
|-------------|-----------------------------------------------------------------|---------------------|
| `nginx`     | Serves the website over HTTPS (TLS only)                        | 443                 |
| `wordpress` | Runs WordPress and PHP-FPM                                      | not exposed         |
| `mariadb`   | Stores the WordPress database                                   | not exposed         |
| `redis`     | Object cache used by WordPress                                  | not exposed         |
| `static`    | A separate static HTML site, served under `/static/`            | not exposed directly|
| `adminer`   | Web UI to browse/manage the MariaDB database                    | 8080                |
| `ftp`       | FTP access to the WordPress files                                | 21, 30000-30009     |
| `netdata`   | Real-time monitoring dashboard for the host and containers       | 19999               |

`nginx` is the intended entrypoint for the website itself; `adminer`,
`ftp` and `netdata` are bonus services published directly on their own
ports for convenience.

## Starting and stopping the project

From the repository root:

```sh
make        # build (if needed) and start all containers
make clean  # stop and remove the containers, images and volumes (data is kept)
make fclean # clean + wipe the data stored on the host
make re     # fclean + all
```

Containers are configured with `restart: always`, so they automatically
come back up if one of them crashes or the host reboots (as long as
Docker itself is running).

## Accessing the services

- Website: `https://memahamo.42.fr`
- Admin panel (wp-admin): `https://memahamo.42.fr/wp-admin`
- Static site: `https://memahamo.42.fr/static/`
- Database admin (Adminer): `http://<host>:8080` — server `mariadb`,
  username/database from `srcs/.env` (`MYSQL_USER` / `MYSQL_DATABASE`)
- Monitoring dashboard (Netdata): `http://<host>:19999`
- FTP: connect to `<host>:21` with user `ftpuser`

The TLS certificate for the website is self-signed, so the browser will
show a security warning the first time — this is expected for a
local/school project; accept the exception to continue.

## Locating and managing credentials

All configuration, including every password, lives in `srcs/.env`:

- `ADMIN_USER` / `ADMIN_PASSWORD` — WordPress administrator account.
- `WP_USER` / `WP_USER_PASSWORD` — second, non-admin WordPress account.
- `MYSQL_USER` / `MYSQL_PASSWORD` — WordPress database user.
- `MYSQL_ROOT_PASSWORD` — MariaDB root password.
- `FTP_PASSWORD` — password for the FTP account (`ftpuser`).

## Checking that the services are running correctly

```sh
docker compose -f srcs/docker-compose.yml ps
```

All eight containers should show as `Up`. You can check each service's
logs individually, e.g.:

```sh
docker compose -f srcs/docker-compose.yml logs wordpress
```

Finally, confirm the site is actually serving pages:

```sh
curl -k https://memahamo.42.fr
```
