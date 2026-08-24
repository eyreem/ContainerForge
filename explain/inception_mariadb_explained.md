# Inception — MariaDB Container: Complete Explanation

This document covers:

1. what a database / RDBMS actually is, and what **MariaDB** is,
2. **SQL** — the language spoken to this container, and its sub-languages,
3. how WordPress uses it, and what lives inside `/var/lib/mysql`,
4. every single line of the `Dockerfile`, `50-server.cnf` and `entrypoint.sh`,
5. users, hosts, privileges, sockets vs TCP, and the security model,
6. relationships with the other containers, and defense questions.

---

## Table of Contents

1. [What is a database and what is MariaDB](#1-what-is-a-database-and-what-is-mariadb)
2. [SQL — the language this container speaks](#2-sql--the-language-this-container-speaks)
3. [What actually lives inside /var/lib/mysql](#3-what-actually-lives-inside-varlibmysql)
4. [Users, hosts and privileges](#4-users-hosts-and-privileges)
5. [Sockets vs TCP: two ways in](#5-sockets-vs-tcp-two-ways-in)
6. [Dockerfile explained line by line](#6-dockerfile-explained-line-by-line)
7. [50-server.cnf explained line by line](#7-50-servercnf-explained-line-by-line)
8. [entrypoint.sh explained line by line](#8-entrypointsh-explained-line-by-line)
9. [Full timeline: first boot vs every boot](#9-full-timeline)
10. [Relationships with the other containers](#10-relationships-with-the-other-containers)
11. [Pitfalls and defense questions](#11-pitfalls-and-defense-questions)

---

## 1. What is a database and what is MariaDB

### Database vs DBMS

- A **database** is an organised collection of data.
- A **DBMS** (Database Management System) is the *program* that stores it, protects it,
  and answers questions about it. `mysqld` is the DBMS; `/var/lib/mysql` is where the
  databases live.
- **RDBMS** = *Relational* DBMS. Data is stored in **tables** (rows × typed columns), tables
  reference each other through **keys**, and you query them with **SQL**. The relational model
  was defined by E. F. Codd in 1970 and is still the backbone of most of the web.

Core vocabulary you should be able to produce instantly at defense:

| Term | Meaning |
|---|---|
| **Database / schema** | A namespace containing tables. In MySQL/MariaDB the two words are synonyms. Here: `wordpress`. |
| **Table** | A grid with a fixed set of typed columns. Here: `wp_posts`, `wp_users`, `wp_options`… |
| **Row / record** | One entry — one post, one user. |
| **Column / field** | One attribute with a type (`INT`, `VARCHAR(255)`, `TEXT`, `DATETIME`). |
| **Primary key** | Column uniquely identifying a row (`wp_posts.ID`). |
| **Foreign key** | Column pointing at another table's primary key (`wp_postmeta.post_id` → `wp_posts.ID`). |
| **Index** | A B-tree side structure that makes lookups fast instead of scanning every row. |
| **Query** | A request written in SQL. |
| **Transaction** | A group of statements that either all apply or none do — **ACID**: Atomicity, Consistency, Isolation, Durability. |
| **Storage engine** | The plug-in module that physically stores rows. MariaDB's default is **InnoDB** (transactional, row-level locking, crash recovery). The old **MyISAM** has none of that. |

### What MariaDB is, and why it and not MySQL

MySQL was created in 1995 by **Michael "Monty" Widenius** and Swedish company MySQL AB (named
after his daughter *My*). Sun Microsystems bought it in 2008; **Oracle** bought Sun in 2010.
Fearing that Oracle — which sells a competing commercial database — would let the open-source
project wither or close it, Monty **forked** MySQL in 2009 and named the fork **MariaDB**, after
his other daughter, *Maria*. It is developed by the MariaDB Foundation under GPLv2 and is
guaranteed to stay free software.

Practical consequences:

- **It is a drop-in replacement.** Same wire protocol, same SQL dialect, same default port 3306,
  same client tools (`mysql`, `mysqladmin`, `mysqldump`), same file layout. WordPress does not
  know or care which one it is talking to — that is why `php8.2-mysqli` works unchanged.
- The commands are still called `mysql*` and the data dir is still `/var/lib/mysql`, which
  confuses people. That is backwards compatibility, not a mistake in your config.
- Most Linux distributions (Debian included) ship MariaDB as the default; `apt install
  mysql-server` on Debian pulls MariaDB.
- Differences that matter here: MariaDB 10.4+ authenticates `root@localhost` through the
  **`unix_socket`** plugin by default (see §8), and it uses `mysql_install_db` rather than
  `mysqld --initialize`.

**Why Inception uses it:** the subject asks for a container with "a MariaDB **only**" — no
NGINX, no PHP, one service. It is the **persistence layer**: the only place where your posts,
pages, comments, users and site settings actually exist.

---

## 2. SQL — the language this container speaks

**SQL (Structured Query Language)**, standardised by ANSI/ISO, is the language you use to talk
to a relational database. It is **declarative**: you describe *what* you want, not *how* to get
it; the server's **query optimiser** decides which indexes to use and in what order to join
tables. It is conventionally split into sub-languages:

| Sub-language | Purpose | Statements | Used in your entrypoint? |
|---|---|---|---|
| **DDL** — Data Definition | Define/alter structure | `CREATE`, `ALTER`, `DROP`, `TRUNCATE` | **Yes** — `CREATE DATABASE` |
| **DML** — Data Manipulation | Read and change rows | `SELECT`, `INSERT`, `UPDATE`, `DELETE` | Not directly — WordPress does this on every page view |
| **DCL** — Data Control | Permissions | `GRANT`, `REVOKE` | **Yes** — `GRANT ALL PRIVILEGES` |
| **DAL / account management** | Users | `CREATE USER`, `ALTER USER`, `DROP USER`, `SET PASSWORD` | **Yes** |
| **TCL** — Transaction Control | Transaction boundaries | `START TRANSACTION`, `COMMIT`, `ROLLBACK`, `SAVEPOINT` | Used internally by InnoDB/WordPress |
| **Admin/utility** | Server management | `FLUSH`, `SHOW`, `USE`, `SET` | **Yes** — `FLUSH PRIVILEGES` |

Syntax conventions that appear in your script and are worth naming precisely:

- **Statements end with `;`**.
- **Backticks `` ` ``** quote **identifiers** (database, table, column, user names). They are
  needed when a name contains a hyphen, a space, or collides with a reserved word — so quoting
  `` `${MYSQL_DATABASE}` `` is defensive good practice.
- **Single quotes `'`** quote **string literals** — passwords, hostnames, values. Do not mix the
  two up: `` `password` `` would mean *the column named password*.
- **Keywords are case-insensitive** (`select` = `SELECT`); uppercase is convention.
- `IF NOT EXISTS` turns a failure into a warning — the SQL-level equivalent of `mkdir -p`, and
  the reason the script can safely be re-run.

**How WordPress uses SQL:** PHP never writes raw SQL by hand in your code — it goes through the
`$wpdb` object (which wraps the `mysqli` extension). Loading one blog post fires a handful of
statements roughly like:

```sql
SELECT option_name, option_value FROM wp_options WHERE autoload = 'yes';
SELECT * FROM wp_posts WHERE post_name = 'hello-world' AND post_type = 'post' LIMIT 1;
SELECT * FROM wp_postmeta WHERE post_id = 1;
SELECT * FROM wp_users WHERE ID = 1;
```

Publishing a post is an `INSERT INTO wp_posts ...`. Changing the site title is an `UPDATE
wp_options SET option_value = ... WHERE option_name = 'blogname'`. **Every single page view of
your site is a series of network round-trips to this container.**

---

## 3. What actually lives inside /var/lib/mysql

This directory is the **data directory** (`datadir`), and it is what the `mariadb-data` volume
persists. After initialisation it contains:

```
/var/lib/mysql/
├── mysql/                  ← THE SYSTEM DATABASE: accounts, privileges, plugins, time zones
│   ├── user.frm/.MAD…      ← the grant tables (mysql.user, mysql.db, mysql.global_priv…)
│   └── …
├── performance_schema/     ← runtime instrumentation
├── sys/                    ← helper views over performance_schema
├── wordpress/              ← YOUR database, created by the entrypoint
│   └── wp_posts.ibd, wp_users.ibd, …   ← one InnoDB tablespace file per table
├── ibdata1                 ← InnoDB system tablespace (data dictionary, undo)
├── ib_logfile0 / aria_log… ← redo logs, used for crash recovery
├── multi-master.info, mysql_upgrade_info
└── <hostname>.err          ← error log (unless redirected to stderr)
```

Two things follow directly from this listing:

1. **`/var/lib/mysql/mysql` is the marker of "already initialised."** If that subdirectory
   exists, the system/grant tables exist, so the server is usable. That is exactly the test the
   entrypoint uses.
2. **This directory must be on a volume.** Without it, `docker compose down` destroys the
   container's writable layer and with it every post, user and setting. The subject requires a
   volume for precisely this reason.

---

## 4. Users, hosts and privileges

A MySQL/MariaDB account is **not just a username — it is a `'user'@'host'` pair**. `'wpuser'@'%'`
and `'wpuser'@'localhost'` are two *different accounts* that can have different passwords and
different rights. The `host` part is matched against where the connection **comes from**.

- **`'localhost'`** — connections through the **Unix socket** on the same machine (in MariaDB,
  `localhost` specifically means the socket, not 127.0.0.1).
- **`'%'`** — the SQL wildcard: **any host**. In a container world, the WordPress container
  connects from a different IP on the Docker bridge (e.g. `172.18.0.3`), and that IP is not fixed
  across restarts — so `'%'` is the practical choice. It is safe *here* only because port 3306 is
  never published to the host and the bridge network is private.
- **`root@'localhost'` only** — deliberately. Your script never creates `root@'%'`, so **the
  superuser cannot be reached over the network at all**, only from inside this container. This is
  the correct security posture and a good point to make at defense.

**Privileges** are checked at four levels: global (`*.*`), database (`db.*`), table, and column.
`GRANT ALL PRIVILEGES ON \`wordpress\`.* TO ...` gives the WordPress user everything
(`SELECT, INSERT, UPDATE, DELETE, CREATE, DROP, INDEX, ALTER…`) but **only inside the
`wordpress` database** — it cannot touch the `mysql` system database, cannot create other
databases, and cannot shut the server down. That is the **principle of least privilege**, and it
is why WordPress must not use the root account (which the subject also forbids).

---

## 5. Sockets vs TCP: two ways in

MariaDB listens on **two different transports at once**, and confusing them causes half the bugs
in this project:

| | Unix domain socket | TCP |
|---|---|---|
| Address | a **file**: `/run/mysqld/mysqld.sock` | `IP:3306` |
| Reachable from | only processes in the **same container** (same filesystem + namespace) | any host that can route to the container |
| Speed | faster (no network stack) | slightly slower |
| Used by | the entrypoint's own `mysql`, `mysqladmin` calls | the **WordPress container** |
| Auth host matched | `'localhost'` | the client's IP → matched by `'%'` |

So in your entrypoint, `mysql -u root` (no `-h`) goes through the **socket**, is treated as
`root@localhost`, and is authenticated by the `unix_socket` plugin. Meanwhile WordPress uses
`--dbhost=mariadb:3306` → **TCP** → matched as `wpuser@'%'` with a password. Both paths must work,
which is why the config defines both `socket =` and `bind-address = 0.0.0.0`.

---

## 6. Dockerfile explained line by line

```dockerfile
FROM debian:bookworm
```

- **`FROM`** — the base image: starting root filesystem and metadata; mandatory first
  instruction.
- **`debian`** — official image, expanded to `docker.io/library/debian`.
- **`bookworm`** — Debian 12, the *penultimate* stable release as the subject requires. Never
  `latest`: it is a moving target and breaks reproducibility. Using the same base as your other
  two containers keeps UIDs and behaviour consistent.

---

```dockerfile
RUN apt-get update && apt-get install -y --no-install-recommends mariadb-server && \
    rm -rf /var/lib/apt/lists/* && \
    rm -rf /var/lib/mysql/*
```

- **`RUN`** — executed at **build time** in a temporary container; the filesystem diff is
  committed as one layer. Shell form, so it is wrapped in `/bin/sh -c "..."`.
- **`apt-get update`** — download the package indexes into `/var/lib/apt/lists/`. The base image
  ships none, so installation would fail with "Unable to locate package".
- **`&&`** — run only on success, **and keep everything in a single layer**. Splitting `update`
  and `install` into two `RUN`s creates the classic stale-cache bug: a months-old cached index
  paired with a fresh install → 404s on withdrawn package versions.
- **`-y`** — auto-answer yes; without it the build hangs on a prompt forever.
- **`--no-install-recommends`** — install only hard `Depends`, skip `Recommends`. Smaller image,
  smaller attack surface.
- **`mariadb-server`** — the whole server: the daemon `/usr/sbin/mysqld`, the wrapper
  `mysqld_safe`, the init helper **`mysql_install_db`**, the config tree `/etc/mysql/` (including
  `mariadb.conf.d/`), the client tools (`mysql`, `mysqladmin` — pulled in via
  `mariadb-client`), the error-message files in `/usr/share/mysql`, and the **`mysql` system
  user and group** that the daemon will run as. Note it is the *server*, unlike the WordPress
  container which only got `mariadb-client`.
- **`rm -rf /var/lib/apt/lists/*`** — delete the package indexes **in the same layer**, so the
  bytes are never committed at all. Doing it in a later `RUN` would not shrink the image (layers
  are additive; you would only add a whiteout marker).
- **`rm -rf /var/lib/mysql/*`** — **the subtle and important one, and your comment is right.**
  Debian's `mariadb-server` **postinst script initialises the data directory during
  installation**, so the image already contains a set of system tables baked in at build time.
  Two reasons to wipe them:
  1. **Correctness of the volume.** When Docker mounts an *empty* named volume over a directory
     that has content in the image, it performs a **copy-up**: it seeds the volume with the
     image's files. The volume would then arrive already containing `/var/lib/mysql/mysql`, your
     entrypoint's `if [ ! -d ... ]` test would evaluate **false on the very first boot**, and
     the whole initialisation block — database creation, user creation, root password — would be
     **skipped**. You would end up with a server that has no `wordpress` database, no
     `wpuser`, and a passwordless root. This single `rm` is what keeps the entrypoint in
     control of initialisation.
  2. **Image hygiene.** Those build-time system tables carry a build-time UUID and server ID;
     shipping them in an image is exactly the kind of hidden state you do not want.

---

```dockerfile
COPY conf/50-server.cnf /etc/mysql/mariadb.conf.d/50-server.cnf
COPY tools/entrypoint.sh /entrypoint.sh
```

- **`COPY`** — copy from the **build context** (the tar the CLI streamed to the daemon) into the
  image as a new layer. Preferred over `ADD`, which additionally auto-extracts archives and
  fetches URLs — implicit magic you do not want.
- **`conf/50-server.cnf`** — a path **relative to the build context root**
  (`srcs/requirements/mariadb/`), not to your shell's cwd and not to `/`. You cannot `COPY ../..`;
  those bytes are simply not in the context.
- **`/etc/mysql/mariadb.conf.d/50-server.cnf`** — this **overwrites** Debian's own server config.
  How the config tree works: `/etc/mysql/my.cnf` → `mariadb.cnf` → `!includedir
  /etc/mysql/mariadb.conf.d/`, and files in that directory are read in **alphabetical order** —
  which is why they are numbered. **`50-`** puts it in the conventional middle slot; a later file
  (e.g. `60-…`) would override it, since **the last occurrence of a setting wins**.
- **`tools/entrypoint.sh` → `/entrypoint.sh`** — the startup script at the image root.
- Cache note: these `COPY`s come **after** the expensive `apt-get`, so editing the config or the
  script triggers only a fast partial rebuild. Ordering instructions from least-changing to
  most-changing is the core Docker caching discipline.

---

```dockerfile
RUN chmod +x /entrypoint.sh
```

- Sets the **executable bit**. Without it the container dies instantly with
  `exec /entrypoint.sh: permission denied`.
- `COPY` preserves the source file's mode, so this is redundant if the file is already `755`
  locally — but Git only tracks the executable bit imperfectly and Windows/WSL checkouts often
  lose it, so keeping the explicit `chmod` makes the build independent of your machine. On modern
  BuildKit you could merge both into `COPY --chmod=755 …`.

---

```dockerfile
EXPOSE 3306
```

- **Pure metadata.** It writes `3306/tcp` into the image config's `ExposedPorts`. It **opens
  nothing**, publishes nothing, and creates no iptables rule.
- **3306** is the IANA-registered MySQL/MariaDB port, and it must match `port = 3306` in the
  config and `--dbhost=mariadb:3306` in the WordPress entrypoint.
- Critically, this service must have **no `ports:` mapping in `docker-compose.yml`**. The
  database must be reachable **only from inside the Docker network**. Publishing 3306 to the host
  exposes your entire content and your password hashes to anything that can reach your machine —
  an instant fail, and the subject allows exactly one entry point (NGINX:443).

---

```dockerfile
ENTRYPOINT ["/entrypoint.sh"]
```

- **`ENTRYPOINT`** — the program that always runs at container start. Unlike `CMD`, arguments
  passed to `docker run` are **appended** to it rather than replacing it. `ENTRYPOINT` = the
  program; `CMD` = default arguments.
- **Exec form** (JSON array, double quotes mandatory — single quotes are invalid JSON and Docker
  silently falls back to shell form): the script is `execve()`d directly, so it becomes **PID 1**
  and receives signals directly. In shell form, `/bin/sh -c` would be PID 1, would not forward
  `SIGTERM`, and `docker stop` would wait 10 s then `SIGKILL` — which for a database means
  **an unclean shutdown and InnoDB crash recovery on the next boot**.
- `ENTRYPOINT` is the right choice here (rather than `CMD`) because the container has real
  initialisation work to do — read secrets, create the data directory, create the database and
  users — before the actual service starts.

---

## 7. 50-server.cnf explained line by line

MariaDB config files are **INI format**: `[group]` sections containing `key = value`. Each
program reads only the groups meant for it — `[mysqld]` (the server), `[client]` (all client
tools), `[mysql]` (the CLI only), `[mysqld_safe]` (the wrapper). Options here are the file
equivalents of command-line flags: `datadir = X` in the file == `--datadir=X` on the command
line, and **the command line wins over the file**.

```ini
[mysqld]
```

- The section read by the **server daemon** `mysqld`. Everything below applies to the server and
  is ignored by clients.

```ini
user = mysql
```

- The **Unix account the server drops to** after starting. The daemon starts as root (it must, to
  create the socket in `/run` and read config), then `setuid()`s to the unprivileged **`mysql`**
  system user created by the package.
- **Privilege separation**: a compromise of the SQL engine does not hand the attacker root.
- Consequence: **`mysql` must own `/var/lib/mysql` and `/run/mysqld`** — which is exactly what the
  two `chown -R mysql:mysql` calls in the entrypoint guarantee.
- Note the entrypoint *also* passes `--user=mysql` explicitly on the command line. That is belt
  and braces, not a mistake — it makes the script correct even if this file were missing.

```ini
pid-file = /run/mysqld/mysqld.pid
```

- The file where the server writes its **process ID**, so tools and init systems can find and
  signal it. `/run` is a **tmpfs, empty at every container start**, which is precisely why the
  entrypoint must `mkdir -p /run/mysqld` before starting the daemon — otherwise the server exits
  with *"Can't create PID file: No such file or directory"* and the container dies.

```ini
socket = /run/mysqld/mysqld.sock
```

- The path of the **Unix domain socket** — the local, file-based way in (see §5). All the
  `mysql` and `mysqladmin` calls inside the entrypoint use it implicitly, because when no `-h`
  is given the client defaults to the socket. It never leaves the container.

```ini
port = 3306
```

- The **TCP port** the server listens on. This is the one the **WordPress container** uses. Must
  match `EXPOSE 3306` and `--dbhost=mariadb:3306`.

```ini
basedir = /usr
```

- The **installation root** of MariaDB: where the server looks for its binaries (`/usr/sbin`),
  helper scripts (`/usr/bin`) and shared files (`/usr/share`). `/usr` is the Debian package
  layout. It is also passed again as `--basedir=/usr` to `mysql_install_db`.

```ini
datadir = /var/lib/mysql
```

- **The most important line in the file:** where the actual databases live (see §3). **This exact
  path must be the mount point of the `mariadb-data` volume** in `docker-compose.yml`. If it is
  not, everything still *works* — and then vanishes the moment the container is removed.

```ini
tmpdir = /tmp
```

- Where the server writes **temporary files**: on-disk temporary tables when a `GROUP BY`/`ORDER
  BY` result exceeds the in-memory limit, sort buffers, and staging files for `ALTER TABLE`. If
  it were unwritable or full, large queries would fail with "Can't create/write to file".

```ini
lc-messages-dir = /usr/share/mysql
```

- Where the server finds its **localised error-message files** (`errmsg.sys` per language). It
  pairs with `lc-messages = en_US` (the default). Wrong path → the server refuses to start with
  *"Can't find messagefile"*. Debian's packaging expects `/usr/share/mysql`.

```ini
# Listen on all interfaces so the WordPress container can connect over the network.
bind-address = 0.0.0.0
```

- **`#`** starts a comment; the whole line is ignored by the parser.
- **`bind-address`** — which network interface(s) the TCP listener binds to. **`0.0.0.0`** means
  **all IPv4 interfaces**.
- **Why this line is mandatory here:** Debian ships `bind-address = 127.0.0.1` by default. A
  container's loopback is **private to its own network namespace**, so a server bound to
  127.0.0.1 is reachable only from inside the same container — the WordPress container's
  connection to `mariadb:3306` would be refused. This is one of the most common causes of
  *"Error establishing a database connection"* in this project.
- **Is `0.0.0.0` dangerous?** Not here, and you should say why: the container publishes **no
  port** to the host, it sits on a **private user-defined bridge network**, and the **root
  account exists only as `root@localhost`**, so the only thing reachable over the network is a
  password-protected user scoped to a single database. In a real deployment on a public host you
  would bind to a specific internal interface and firewall the port.
- Related option you may be asked about: `skip-networking` disables TCP entirely — the opposite
  of what we need, and a guaranteed way to break the project.

---

## 8. entrypoint.sh explained line by line

### When does it run?

**At run time only**, never during `docker build`. It runs on **every container start** (`up`,
`restart`, and after each crash if `restart: always`), as **PID 1**, as **root**, after the
volume is mounted, after the network namespace and Docker DNS exist, and after the `.env`
variables and secrets have been injected.

---

```bash
#!/bin/bash
set -e
```

- **Shebang** — the kernel sees `#!`, runs `/bin/bash` with this file as its argument.
- **`set -e`** (`errexit`) — abort immediately if any command exits non-zero. For a database this
  is essential: if `mysql_install_db` or a `CREATE USER` fails, you must **not** go on to `exec
  mysqld` and end up with a server that runs but has no database or no password. Fail loudly,
  let `docker logs` show it, let `restart: always` retry.
- `set -e` deliberately does not fire inside an `if` condition or an `until` test, which is why
  the loop below still works. A stricter version would be `set -euo pipefail`.

---

```bash
MYSQL_ROOT_PASSWORD=$(cat /run/secrets/db_root_password)
MYSQL_PASSWORD=$(cat /run/secrets/db_password)
```

- **`$( ... )`** — command substitution: run the command, capture stdout, assign it.
- **`/run/secrets/<name>`** — where the Docker Engine mounts **secrets** declared in
  `docker-compose.yml`. They arrive as a **read-only in-memory tmpfs mount**, mode `0444`,
  owned by root — they never touch disk in the container and are in **no image layer**.
- **Why secrets rather than environment variables:** the subject requires it, and env vars leak
  through `docker inspect`, `/proc/<pid>/environ`, every child process, and crash dumps.
  Non-sensitive values (`MYSQL_DATABASE`, `MYSQL_USER`) come from `.env`; passwords come from
  here. Neither file may be committed to Git.
- **`db_password` must be the exact same file the WordPress container reads.** If the two differ,
  WordPress authenticates against a user whose password does not match → *"Error establishing a
  database connection"*.
- **Gotcha:** `$(cat …)` strips trailing newlines, so a file made with `echo` is fine — but a
  stray space or a Windows `\r` becomes part of the password and produces a wonderfully
  confusing bug. Create secrets with `printf` or `echo -n`.

---

```bash
mkdir -p /run/mysqld
chown -R mysql:mysql /run/mysqld
```

- **`mkdir -p`** — create the directory; `-p` creates parents as needed **and does not fail if it
  already exists**, so the line is idempotent across restarts.
- **Why it is needed:** `/run` is a **tmpfs recreated empty at every container start**, so the
  `/run/mysqld` directory the package created at install time is gone. The config points both
  `pid-file` and `socket` inside it. Missing directory → the server cannot create its PID file or
  its socket → it exits and the container dies within a second.
- **`chown -R mysql:mysql`** — the daemon drops privileges to the `mysql` user, and it is *that*
  user that must be able to write the socket and PID file there. Created by root, the directory
  would be root-owned and the post-`setuid` daemon would get *Permission denied*.

---

```bash
if [ ! -d "/var/lib/mysql/mysql" ]; then
```

**The idempotence guard — the reason this script is safe on every boot.**

- **`[ ... ]`** — the `test` builtin. **`-d`** = "exists and is a directory". **`!`** = NOT.
- **`/var/lib/mysql/mysql`** is the **system database** directory holding the grant tables (see
  §3). Its presence is the canonical proof that the data directory has already been initialised.
  It lives **on the persistent volume**, so it survives container recreation.
- Without this guard, every restart would re-run `mysql_install_db` on a populated datadir, fail,
  and `set -e` would turn the container into a **crash loop**.
- This is also exactly why the Dockerfile does `rm -rf /var/lib/mysql/*`: if the image shipped a
  pre-initialised datadir, Docker's copy-up would seed the volume with it, this test would be
  false on the very first boot, and the database, the user and the root password would never be
  created.

---

```bash
    chown -R mysql:mysql /var/lib/mysql
```

- Give the **data directory** to the `mysql` user before anything writes to it. The volume is
  created by Docker as `root:root` by default, and the daemon runs as `mysql` — without this,
  initialisation fails immediately with permission errors.
- It is inside the `if`, so it runs once. That is fine because after initialisation the daemon
  itself owns everything it creates.

```bash
    mysql_install_db --user=mysql --basedir=/usr --datadir=/var/lib/mysql > /dev/null
```

**This bootstraps an empty data directory.** It is MariaDB's initialisation tool (MySQL 5.7+ uses
`mysqld --initialize` instead; MariaDB kept the script).

What it actually does: creates the directory structure, creates the **`mysql` system database**
with its grant tables (`user`/`global_priv`, `db`, `tables_priv`, `procs_priv`), the
`performance_schema` and `sys` databases, the InnoDB system tablespace (`ibdata1`) and redo logs,
and the default `root@localhost` account.

- **`--user=mysql`** — create all those files owned by `mysql`, so the daemon can use them later.
- **`--basedir=/usr`** — where to find the binaries and the SQL bootstrap scripts.
- **`--datadir=/var/lib/mysql`** — where to write. Redundant with the config file, but explicit is
  better in a script.
- **`> /dev/null`** — redirect **stdout** to the null device. The tool prints a long friendly
  banner ("PLEASE REMEMBER TO SET A PASSWORD…", support links) that would pollute `docker logs`.
  Note **stderr is not redirected**, so genuine errors still appear — that is the right choice.

---

```bash
    mysqld --user=mysql &
    pid="$!"
```

**Start a temporary server just to run the setup SQL.**

- **`mysqld`** — the daemon itself. It runs in the **foreground by default** (unlike NGINX;
  `mysqld_safe` is the wrapper that daemonizes), so it must be backgrounded explicitly.
- **`&`** — run it as a **background job**, so the script continues to the next line instead of
  blocking forever.
- **`$!`** — a special shell variable: **the PID of the most recently backgrounded process**. It
  is saved so the script can `wait` for it later.
- **Why a temporary server at all?** SQL can only be executed by a running server. You need the
  server up to create the database and users, but you must **not** leave *this* instance as the
  final one — it was started by a subshell of the script, not by `exec`, so it would not be PID 1
  and would not receive `docker stop`'s signals correctly. Hence: start it, use it, shut it down
  cleanly, then re-exec it properly.
  (The alternative technique you may see elsewhere is `mysqld --bootstrap`, which reads SQL from
  stdin without opening any socket. Both are valid.)

```bash
    until mysqladmin ping --silent; do
        sleep 1
    done
```

- **`until CMD; do … done`** — loop **while the command keeps failing**, stop on the first
  success (exit 0). The inverse of `while`.
- **`mysqladmin ping`** — opens a real connection through the **Unix socket** (no `-h` given) and
  asks "are you alive?". A genuine readiness check, far better than a blind `sleep 10`.
- **Why it is needed:** backgrounding `mysqld` returns instantly, but the server needs a moment
  to initialise InnoDB, perform recovery and open its socket. Running the SQL too early would
  fail on a nonexistent socket, and `set -e` would kill the container.
- No `-u root -p` is needed at this point because root still has **no password** and the
  `unix_socket` plugin accepts the connection since the script runs as the OS root user.
- **`--silent`** — suppress the client's own error chatter; only the exit code matters.
- **`sleep 1`** — do not spin the CPU.

---

```bash
    mysql -u root <<EOF
CREATE DATABASE IF NOT EXISTS \`${MYSQL_DATABASE}\`;
CREATE USER IF NOT EXISTS \`${MYSQL_USER}\`@'%' IDENTIFIED BY '${MYSQL_PASSWORD}';
GRANT ALL PRIVILEGES ON \`${MYSQL_DATABASE}\`.* TO \`${MYSQL_USER}\`@'%';
ALTER USER 'root'@'localhost' IDENTIFIED BY '${MYSQL_ROOT_PASSWORD}';
FLUSH PRIVILEGES;
EOF
```

**The shell mechanics first:**

- **`mysql -u root`** — the CLI client, connecting as `root` over the **socket** (no `-h`), with
  no password because none is set yet and MariaDB's **`unix_socket` authentication plugin**
  accepts it: the plugin trusts the OS-level identity of the connecting process, and the script
  runs as OS root. This is why the ordering matters — the root password is set at the *end* of
  this block.
- **`<<EOF … EOF`** — a **here-document**: everything between the two markers is fed to the
  command's **stdin**. The `mysql` client reads SQL from stdin and executes it statement by
  statement. Cleaner than `mysql -e "…"` for multiple statements.
- **Security bonus of the heredoc:** the passwords travel through **stdin**, not through the
  command line, so they never appear in `ps aux` output or in the shell history of another
  process. Compare with `mysqladmin -p"$PASS"` two lines later, which *is* visible in `ps` — a
  small, known compromise.
- **Unquoted `EOF`** (as opposed to `<<'EOF'`) means the shell **expands variables inside** the
  heredoc — which is exactly why `${MYSQL_DATABASE}` and the rest get substituted. If you quoted
  it, MariaDB would receive the literal text `${MYSQL_DATABASE}` and fail.
- **`\``** — an **escaped backtick**. Because the shell expands the heredoc, an unescaped
  backtick would be interpreted as old-style **command substitution** and the shell would try to
  execute your database name as a command. The backslash makes it a literal backtick that reaches
  MariaDB as an **identifier quote**. This detail is a favourite defense question.
- **The closing `EOF` must be at column 0** with nothing after it, or bash never terminates the
  heredoc.

**Now the SQL, statement by statement:**

1. **`CREATE DATABASE IF NOT EXISTS \`wordpress\`;`**
   Creates an empty schema — a namespace and a directory under `datadir`. **It creates no
   tables**; `wp core install` in the WordPress container does that later over the network.
   `IF NOT EXISTS` downgrades "already there" from a fatal error to a warning, making the
   statement re-runnable.

2. **`CREATE USER IF NOT EXISTS \`wpuser\`@'%' IDENTIFIED BY 'password';`**
   Creates the account WordPress will use. **`@'%'`** = connections accepted **from any host**,
   which is required because the WordPress container connects from a Docker-assigned IP that is
   not stable. **`IDENTIFIED BY`** takes a **plaintext** password which the server immediately
   **hashes** before storing (`IDENTIFIED BY PASSWORD` would take a pre-computed hash). Only the
   hash ever lands on disk.

3. **`GRANT ALL PRIVILEGES ON \`wordpress\`.* TO \`wpuser\`@'%';`**
   **`ALL PRIVILEGES`** = the full set of DML/DDL rights (`SELECT, INSERT, UPDATE, DELETE,
   CREATE, DROP, ALTER, INDEX, …`) — WordPress needs `CREATE`/`ALTER` because it builds its own
   tables during installation and during plugin installs.
   **`` `wordpress`.* ``** = **database-level** scope: every table in that one database, and
   **nothing else**. The user cannot read the `mysql` grant tables, cannot create other
   databases, cannot `SHUTDOWN`. Least privilege in action, and the reason WordPress must not use
   root.

4. **`ALTER USER 'root'@'localhost' IDENTIFIED BY '${MYSQL_ROOT_PASSWORD}';`**
   Sets the **root password**, which `mysql_install_db` deliberately left empty. Note the scope:
   **only `root@'localhost'`** is touched, and no `root@'%'` is ever created — so the superuser
   remains **unreachable over the network**. In MariaDB 10.4+ this also switches root from pure
   `unix_socket` auth to accepting a password, which is what makes the `mysqladmin … shutdown`
   on the next line work with `-p`.
   Placing this **last** is deliberate: every preceding statement relied on passwordless socket
   access.

5. **`FLUSH PRIVILEGES;`**
   Tells the server to **reload the grant tables from disk into memory**. Strictly speaking it is
   redundant here — `CREATE USER`, `GRANT` and `ALTER USER` already update both disk and the
   in-memory cache. It is genuinely required only when you modify `mysql.user` with raw
   `INSERT`/`UPDATE` statements. It is harmless, conventional, and universally present in these
   scripts; know *why* it is there and that it is belt-and-braces.

---

```bash
    mysqladmin -u root -p"${MYSQL_ROOT_PASSWORD}" shutdown
    wait "$pid"
```

**Stop the temporary server cleanly.**

- **`mysqladmin … shutdown`** — sends the server a proper shutdown request over the socket. The
  server then **flushes the InnoDB buffer pool to disk, completes the redo log checkpoint,
  closes all tables and exits cleanly**. Killing it with `kill -9` instead would leave the
  tablespace inconsistent and force **InnoDB crash recovery** on the next boot — slow at best,
  corrupting at worst. For a database, clean shutdown is not a nicety.
- **`-u root -p"${…}"`** — now the password *is* required, because it was set two lines earlier.
  **Note there is no space after `-p`** — a MySQL/MariaDB CLI quirk: `-p value` means "prompt for
  the password and treat `value` as the database name". A classic bug.
- **`wait "$pid"`** — a shell builtin that **blocks until the background job with that PID
  terminates**. Without it the script would race ahead to `exec mysqld` while the first server
  was still writing to `/var/lib/mysql` — **two `mysqld` processes on one data directory**, which
  is exactly the scenario InnoDB's lock file exists to prevent, and which produces
  *"Unable to lock ./ibdata1, error: 11"* and a dead container.

---

```bash
fi
```

- Closes the `if`. Everything above ran **only on the very first boot with an empty volume**.

---

```bash
exec mysqld --user=mysql
```

**The handover — the single most important line for container correctness.**

- **`exec`** — a shell builtin that **replaces the current process image** rather than forking.
  The bash running this script **becomes** `mysqld`; no new PID is created.
- **Why it matters:** the script is **PID 1**, and a container lives exactly as long as its PID 1.
  Without `exec`, bash would remain PID 1 with mysqld as a child; bash does not forward signals,
  so `docker stop`'s `SIGTERM` would be swallowed, Docker would wait its 10-second grace period
  and then `SIGKILL` everything — **an unclean database shutdown on every single stop**. With
  `exec`, mysqld is PID 1, gets `SIGTERM` directly, and shuts down gracefully.
- **`mysqld`** runs in the **foreground by default**, so no `-F` / `daemon off;` equivalent is
  needed — unlike NGINX and php-fpm. If it daemonized, the container would exit instantly. This
  is also the *legitimate* way to keep the container alive; the subject forbids `tail -f
  /dev/null`, `sleep infinity` and `while true` hacks.
- **`--user=mysql`** — drop privileges to the unprivileged system user (redundant with the config
  file, but explicit and harmless).
- Nothing after this line ever executes. That is intended.
- The server reads `/etc/mysql/my.cnf` → `mariadb.conf.d/50-server.cnf`, opens the datadir on the
  volume, binds `0.0.0.0:3306` and the socket, and blocks accepting connections.

---

## 9. Full timeline

### Build time

```
FROM debian:bookworm         → base rootfs
RUN apt-get install mariadb-server
      … + rm -rf /var/lib/mysql/*   → server installed, datadir deliberately EMPTY   [1 layer]
COPY conf/50-server.cnf ...  → server configuration                                  [layer]
COPY tools/entrypoint.sh ... → startup script                                        [layer]
RUN chmod +x                 → executable bit                                        [layer]
EXPOSE 3306 / ENTRYPOINT     → metadata only
```

No password, no database, no data inside the image.

### First `docker compose up` (empty volume)

1. Docker mounts `mariadb-data` at `/var/lib/mysql`, mounts the two secrets as tmpfs, injects
   `.env`, and `execve()`s `/entrypoint.sh` as **PID 1**, as root.
2. Secrets read into shell variables.
3. `/run/mysqld` created and given to `mysql`.
4. `/var/lib/mysql/mysql` does not exist → the init block runs:
   `chown` the datadir → `mysql_install_db` builds the system tables → a **temporary `mysqld`** is
   started in the background → the `until mysqladmin ping` loop waits for its socket → the
   heredoc creates the `wordpress` database, the `wpuser@'%'` account with its grant, and sets the
   root password → `mysqladmin shutdown` stops it cleanly → `wait` blocks until it is really gone.
5. `exec mysqld --user=mysql` → the real server becomes **PID 1** and listens on `0.0.0.0:3306`.
6. Meanwhile the WordPress container's `until mysqladmin ping -h mariadb …` loop finally
   succeeds, and `wp core install` connects over TCP and **creates all the `wp_*` tables** inside
   the (currently empty) `wordpress` database.

### Every subsequent start

Steps 1–3 and 5 repeat; **step 4 is entirely skipped** because `/var/lib/mysql/mysql` is on the
volume. Startup takes a second or two, InnoDB re-opens the existing tablespaces, and **all your
posts, users and settings are still there**. That is exactly what the evaluator tests with
`docker compose down` followed by `up`.

---

## 10. Relationships with the other containers

```
   browser ──https:443──► [ NGINX ] ──fastcgi:9000──► [ WordPress / php-fpm ] ──mysql:3306──► [ MariaDB ]
                                                              │                                    │
                                                    volume wordpress-data              volume mariadb-data
                                                     /var/www/html                      /var/lib/mysql
```

- **With WordPress — the only link, and it is purely network.** No shared volume, no shared
  filesystem. WordPress connects as a TCP **client** to `mariadb:3306` using the credentials
  written into `wp-config.php` by `wp config create`. The hostname `mariadb` is the **Compose
  service name**, resolved by **Docker's embedded DNS at `127.0.0.11`** (injected into
  `/etc/resolv.conf`) to this container's private IP. That automatic resolution only works on a
  **user-defined bridge network**, which is why the subject requires a `networks:` section and
  forbids `network: host` and `--link`.
  Three values must agree on both sides or nothing works: **`MYSQL_DATABASE`**, **`MYSQL_USER`**,
  and the **`db_password` secret file**.
- **Startup ordering.** `depends_on:` only guarantees this container has been *started*, not that
  mysqld is *accepting connections* — and on a first run initialisation takes several seconds.
  That is precisely why the WordPress entrypoint contains its own `until mysqladmin ping -h
  mariadb` loop, and why `restart: always` matters.
- **With NGINX — no relationship at all.** NGINX has no database client, no credentials, and no
  route to 3306 in its config. The chain is strictly `nginx → wordpress → mariadb`. If someone
  asks "how does NGINX talk to MariaDB?", the correct answer is: it does not.
- **Exposure.** Neither 3306 nor 9000 is published to the host. **NGINX:443 is the only door into
  the infrastructure.**

---

## 11. Pitfalls and defense questions

**Pitfalls**

| Symptom | Cause |
|---|---|
| Container exits instantly, log: *Can't create PID file / socket* | `mkdir -p /run/mysqld` missing — `/run` is an empty tmpfs at every boot. |
| Container exits, permission errors on the datadir | `chown -R mysql:mysql /var/lib/mysql` missing; the volume is root-owned. |
| WordPress: *Error establishing a database connection* | `bind-address` still `127.0.0.1`; or `MYSQL_USER`/`MYSQL_DATABASE` mismatch; or the two containers reading different `db_password` files. |
| Database and user never created on first boot | `rm -rf /var/lib/mysql/*` missing from the Dockerfile → Docker copy-up seeded the volume → the `if [ ! -d ]` guard was false. |
| Crash loop after restart | The `if [ ! -d /var/lib/mysql/mysql ]` guard removed → `mysql_install_db` re-runs on a populated datadir → `set -e` exits. |
| *Unable to lock ./ibdata1, error: 11* | `wait "$pid"` missing → two mysqld processes on one datadir. |
| InnoDB crash recovery on every boot / slow startup | Not shutting down cleanly: `exec` missing before mysqld, so bash was PID 1 and swallowed `SIGTERM`. |
| Access denied for user 'root'@'localhost' | The `ALTER USER` ran but a later command used the old (empty) password — or `-p` written with a space. |
| WordPress can connect but `wp core install` fails on `CREATE TABLE` | The grant was too narrow — it needs `ALL PRIVILEGES` on that database, not just `SELECT/INSERT`. |
| Everything vanishes after `docker compose down` | No volume on `/var/lib/mysql`, or `datadir` in the config not matching the mount point. |

**Likely defense questions**

- *What is MariaDB and how does it differ from MySQL?* → A GPL fork of MySQL created in 2009 by
  its original author after Oracle's acquisition; a drop-in replacement with the same protocol,
  port, tools and SQL dialect.
- *What language do you use to talk to it?* → SQL, split into DDL (`CREATE`), DML (`SELECT`,
  `INSERT`), DCL (`GRANT`), TCL (`COMMIT`) — and be ready to point at which of your statements
  belongs to which family.
- *Why `'user'@'%'` and not `'user'@'localhost'`?* → An account is a user+host pair; the WordPress
  container connects from a different, non-fixed IP on the bridge, and `localhost` in MariaDB
  means the Unix socket, which is not shared across containers.
- *Why is root only `@'localhost'`?* → So the superuser is unreachable over the network; only the
  scoped `wpuser` is.
- *Why `bind-address = 0.0.0.0`, and is it dangerous?* → A container's loopback is private to its
  namespace, so `127.0.0.1` would be unreachable from the WordPress container. It is acceptable
  because the port is not published and the network is private.
- *Why start a temporary mysqld and then shut it down?* → SQL requires a running server, but the
  final server must be started with `exec` so it is PID 1 and receives `docker stop` correctly.
- *Why `exec`?* → So `mysqld` becomes PID 1 and shuts down gracefully instead of being SIGKILLed
  after Docker's 10-second grace period, which would force InnoDB crash recovery.
- *Why `rm -rf /var/lib/mysql/*` in the Dockerfile?* → Debian's postinst pre-initialises the
  datadir at build time; Docker's copy-up would seed the volume with it and the entrypoint's
  first-run block would be skipped.
- *Why the escaped backticks in the heredoc?* → The heredoc is unquoted so the shell expands
  `${VAR}`; an unescaped backtick would be command substitution instead of an SQL identifier
  quote.
- *Is `FLUSH PRIVILEGES` necessary?* → Not after `CREATE USER`/`GRANT`/`ALTER USER`, which update
  the in-memory cache themselves; it is required only after direct `INSERT`/`UPDATE` on
  `mysql.user`.
- *What is a volume and why does this container need one?* → A directory managed outside the
  container's writable layer; without it, `docker compose down` would delete every post, user and
  setting stored in `/var/lib/mysql`.
