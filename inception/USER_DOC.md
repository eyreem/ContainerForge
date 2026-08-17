*This project has been created as part of the 42 curriculum by mery.*

# User documentation

## What services are provided

The stack is a self-hosted WordPress website, made of three containers:

| Container  | Role                                              |
|------------|----------------------------------------------------|
| `nginx`    | Serves the website over HTTPS (port 443, TLS only) |
| `wordpress`| Runs WordPress and PHP-FPM (not reachable directly) |
| `mariadb`  | Stores the WordPress database (not reachable directly) |

NGINX is the only container exposed to the network; everything else is
only reachable from inside the Docker network.

## Starting and stopping the project

From the repository root:

```sh
make        # build (if needed) and start all containers
make down   # stop and remove the containers, keep the data
make clean  # stop, remove containers, images and volumes
make fclean # clean + wipe the data stored on the host
make re     # fclean + all
```

Containers are configured with `restart: always`, so they automatically
come back up if one of them crashes or the host reboots (as long as
Docker itself is running).

## Accessing the website and the administration panel

- Website: `https://mery.42.fr`
- Admin panel (wp-admin): `https://mery.42.fr/wp-admin`

The TLS certificate is self-signed, so the browser will show a security
warning the first time — this is expected for a local/school project;
accept the exception to continue.

## Locating and managing credentials

Non-confidential settings (domain name, WordPress usernames/emails,
database name) are in `srcs/.env`.

Passwords are never stored in `.env`. They live as plain-text files under
`secrets/` at the repository root, one password per file:

- `secrets/db_root_password.txt` — MariaDB `root` password
- `secrets/db_password.txt` — WordPress database user password
- `secrets/credentials.txt` — WordPress administrator password
- `secrets/wp_user_password.txt` — WordPress second (non-admin) user password

The corresponding usernames are set in `srcs/.env` (`ADMIN_USER` for the
administrator, `WP_USER` for the second account). These files are
excluded from Git (see `.gitignore`) and must be created locally — see
[DEV_DOC.md](DEV_DOC.md) for how.

## Checking that the services are running correctly

```sh
docker compose -f srcs/docker-compose.yml ps
```

All three containers should show as `Up`. You can also check each
service's logs individually, e.g.:

```sh
docker compose -f srcs/docker-compose.yml logs wordpress
```

Finally, confirm the site is actually serving pages:

```sh
curl -k https://mery.42.fr
```
