# Docker Compose Commands & Makefile — Full Word-by-Word Breakdown

This covers exactly what you asked: every word in the three `docker compose` commands, then every line and every word of your Makefile, then a deep (not brief) explanation of what actually happens, mechanically, from the moment you type `make` to a running WordPress + MariaDB stack.

---

## Part 1 — The three raw commands, word by word

### `docker compose up -d --build`

| Word | Meaning |
|---|---|
| `docker` | The CLI binary. It's a thin client — it doesn't do the work itself, it talks over a Unix socket (`/var/run/docker.sock`) to the **Docker daemon** (`dockerd`), which is the actual process that manages containers, images, networks, volumes. |
| `compose` | A **subcommand** of the `docker` CLI (in old versions this was a separate binary called `docker-compose`, now it's built in as `docker compose`, no hyphen). Compose reads a YAML file (`docker-compose.yml`) describing multiple services and turns that description into a coordinated set of containers, networks, and volumes — instead of you typing a dozen `docker run` commands by hand. |
| `up` | The Compose action meaning "bring everything described in the file into existence and start it": build images if needed, create the network(s), create the volume(s), create the container(s), start the container(s), and wire them together according to the file. |
| `-d` | Short for `--detach`. Without it, Compose runs in the **foreground** and streams every container's stdout/stderr straight into your terminal — and if you Ctrl+C, it stops everything. With `-d`, Compose starts the containers, confirms they're up, and **gives your shell back**; the containers keep running in the background. This is what lets `make` finish and return control to you instead of hanging forever. |
| `--build` | Normally, `up` uses an image if one already exists with the right name/tag, even if the Dockerfile changed since. `--build` forces Compose to **rebuild the images first** (run `docker build` for every service that has a `build:` key in the YAML) before starting containers. This matters constantly during development: you edit a Dockerfile or a script it copies in, and without `--build` your old, stale image would just get reused. |

### `docker compose down`

| Word | Meaning |
|---|---|
| `docker compose` | Same as above. |
| `down` | The opposite of `up`. It **stops and removes** the containers and the network(s) that this Compose file created. It does **not** touch images, and by default it does **not** touch named volumes either — those survive so your data isn't wiped just because you stopped the stack. |

### `docker compose down --volumes --rmi all`

| Word | Meaning |
|---|---|
| `--volumes` | Extends `down` to **also remove the named volumes** declared in the `volumes:` section of the compose file (and referenced by at least one service). Anonymous volumes get removed too. This is destructive — any data stored only inside those volumes is gone (this is different from your bind-mounted `$(DATA_DIR)` folders — more on that distinction below, it's important). |
| `--rmi` | Tells `down` to also delete **images**, after removing containers/networks/volumes. It takes an argument that controls *which* images. |
| `all` | The argument to `--rmi`. Docker Compose recognizes two values here: `local` removes only images that were **built locally** by Compose and have no custom tag (i.e. images that only exist because of this project's `build:` instructions) — pulled base images stay. `all` is broader: it removes **every image used by any service in the file**, whether it was built locally or pulled from a registry (e.g. a base `debian` or `alpine` image your Dockerfile started `FROM`). So `all` gives you the closest thing to "erase every trace this project ever touched on this machine." |

---

## Part 2 — Your Makefile, line by line, word by word

```makefile
DATA_DIR = /home/mery/data
```
`DATA_DIR` is a **Makefile variable** (`make` calls these "macros" internally, but "variable" is the normal term). This line does nothing by itself — it doesn't create a directory, doesn't run anything. It's pure text substitution setup: from now on, anywhere you write `$(DATA_DIR)` in this file, `make` will literally paste the text `/home/mery/data` in its place before running the recipe line. You're right that this exists purely so you don't retype that path everywhere and risk a typo in one of the five places it's used — one source of truth.

```makefile
COMPOSE = docker compose -f srcs/docker-compose.yml
```
Same mechanism, different content. `COMPOSE` is a variable whose value is the **entire command prefix** `docker compose -f srcs/docker-compose.yml`.

The new part here is `-f srcs/docker-compose.yml`: `-f` (short for `--file`) tells `docker compose` **where to find the YAML file** instead of assuming it's `./docker-compose.yml` in your current directory. Since you run `make` from the project root but the compose file actually lives inside `srcs/`, every `docker compose` invocation needs `-f srcs/docker-compose.yml` or it would fail with "no configuration file provided." Wrapping that whole prefix in `COMPOSE` means you never have to type `-f srcs/docker-compose.yml` by hand again — you just write `$(COMPOSE)` and `make` expands it.

### `all:` target

```makefile
all:
	mkdir -p $(DATA_DIR)/mariadb $(DATA_DIR)/wordpress
	$(COMPOSE) up -d --build
```

- `all:` — the **target name**. In Make, `all` is the conventional name for "the default thing to build when you just run `make` with no arguments." It's not a magic keyword to Make itself — Make just happens to run the **first target it sees in the file** when given no target name, and by convention people call that one `all`.
- `mkdir -p $(DATA_DIR)/mariadb $(DATA_DIR)/wordpress` — after variable expansion this literally becomes `mkdir -p /home/mery/data/mariadb /home/mery/data/wordpress`. `mkdir` creates directories; `-p` means "create any missing parent directories too, and don't error if the directory already exists." This is **preparing the bind-mount targets** — see Part 3 for why this has to happen *before* `docker compose up`, not after.
- `$(COMPOSE) up -d --build` — expands to `docker compose -f srcs/docker-compose.yml up -d --build`, exactly the command explained in Part 1.

### `down:` target

```makefile
down:
	$(COMPOSE) down
```

To directly answer your question — **"what does `docker compose (path) down` mean"**: there is no special meaning to the path being followed by `down`. `$(COMPOSE)` expands to `docker compose -f srcs/docker-compose.yml`, and then Make just appends the literal word `down` from the recipe line right after that, giving the full command:
```
docker compose -f srcs/docker-compose.yml down
```
That's just the plain `docker compose down` command from Part 1, run with an explicit `-f` so it knows which file's containers/networks to tear down (Compose needs to know the file again on `down`, because it identifies "which containers belong to this project" using labels derived from the compose file's project name — it's not tracking that from memory of the earlier `up` call).

### `clean:` target — your questions here specifically

```makefile
clean:
	$(COMPOSE) down --volumes --rmi all
```

**"Here we call compose that mean docker compose -f srcs/docker-compose.yml, and also same is exist in down — so double call or what?"**

Not a double call, and nothing runs twice. Each recipe line under each target is its **own independent shell invocation**. `$(COMPOSE)` is just a variable — every single place you write `$(COMPOSE)` anywhere in the Makefile, Make does the *same* text substitution independently, right before running that specific line. Think of it exactly like a find-and-replace done fresh each time, not like calling a function that remembers state. So:
- Running `make down` expands and runs `docker compose -f srcs/docker-compose.yml down` **once**.
- Running `make clean` expands and runs `docker compose -f srcs/docker-compose.yml down --volumes --rmi all` **once**.

These are two separate `make` invocations for two separate targets. The fact that both recipes start with `$(COMPOSE)` is just reuse of the same variable text — it's not "calling down inside clean" and it's not two calls stacked into one `make clean` run. If you literally ran `make down` and then `make clean` back to back, *then* yes, `docker compose down` would effectively run twice (once plain, once with the extra flags) — but that's you running two targets, not the Makefile secretly doing it once.

**"Is `--volumes` about volumes with a name that exist in docker compose, or what?"**

Yes, precisely. `--volumes` removes the **named volumes** declared under the compose file's top-level `volumes:` section (things like a volume literally named `mariadb_data:` that a service mounts via `volumes: - mariadb_data:/var/lib/mysql`). It's important to keep this mentally separate from your `$(DATA_DIR)` bind mounts (`/home/mery/data/mariadb`, `/home/mery/data/wordpress`): if your compose file mounts those as **bind mounts** (host path → container path, e.g. `${DATA_DIR}/mariadb:/var/lib/mysql`) rather than as named Docker volumes, then `docker compose down --volumes` **will not touch them at all** — bind-mounted host folders are just regular files on disk from Docker's point of view, Docker doesn't "own" or track them the way it tracks named volumes, so `--volumes` has nothing to remove there. That's exactly why your Makefile has a separate `fclean` step that manually `rm -rf`'s those folders — if you were using named volumes instead of bind mounts, that manual `rm -rf` step wouldn't be necessary, `--volumes` would already have handled it.

**"`--rmi` what is that?"**

Covered in Part 1's table, repeating concisely here: `--rmi` (**r**e**m**ove **i**mages) tells `down` to delete the Docker images associated with this project's services, in addition to stopping/removing containers and networks. Without `--rmi`, `down` leaves the built images sitting on disk (in `/var/lib/docker/`), so a future `up` is fast because it just reuses them — that's the normal, non-destructive behavior of plain `down`. `--rmi` opts into deleting them.

**"And also `all` here what mean?"**

`all` is the *value* passed to `--rmi` — it selects **which** images get removed, as explained in Part 1: every image any service in the file uses (both custom-built ones and pulled base images), as opposed to `--rmi local` which would only remove the custom-built ones and leave pulled base images cached. Since your `clean` target is meant to be a full teardown of everything Docker-related this project touched, `all` is the right choice here.

### `fclean:` target — why `sudo`

```makefile
fclean: clean
	sudo rm -rf $(DATA_DIR)/mariadb/* $(DATA_DIR)/wordpress/*
```

`fclean: clean` — the `clean` after the colon is a **prerequisite**. It tells Make "before running `fclean`'s own recipe, first make sure `clean` has been run." So `make fclean` first fully executes the `clean` target (tearing down containers/networks/volumes/images), *then* runs `fclean`'s own line.

**Why `sudo` is actually needed here — the real mechanism:**

Your bind mounts hand a real host directory (`/home/mery/data/mariadb`, `/home/mery/data/wordpress`) straight through to a process running *inside* a container. Critically, a bind mount does **not** remap user IDs between the container and the host — whatever UID the process inside the container runs as, that's the UID that ends up owning the files **on your actual host filesystem**, because it's the same filesystem, just visible from two different mount namespaces (this connects directly to the mount-namespace internals you already studied for Inception: a bind mount is literally the same inode made visible at two paths, one inside the container's mount namespace, one in the host's — there's no ownership translation layer at all).

Concretely:
- MariaDB's official process typically runs as a dedicated system user inside the container (commonly UID `999`, sometimes `mysql`). Every data file it writes under `/var/lib/mysql` (which you've bind-mounted from `$(DATA_DIR)/mariadb`) is created with UID `999` as the owner — as seen from the host, because again, it's the same physical files.
- On your host, your own login user is a *different* UID (whatever your `mery` user is, typically starting around 1000). That UID doesn't own those files and isn't root, so a plain `rm -rf` as yourself gets `Permission denied` on files you don't own and don't have write permission to delete (deleting a file actually requires write permission on the *containing directory*, but with default permissions on files owned by another UID inside a directory you also don't fully control, you'll typically still be blocked).
- `sudo` sidesteps this entirely: root can delete any file regardless of who owns it, because standard Unix permission checks are bypassed for the root user. That's the whole reason it's there — it's not optional, a non-root `rm -rf` would very likely fail partway through with permission errors on at least the MariaDB directory.

This is also, incidentally, one of the standard arguments *for* using named volumes instead of bind mounts for stateful services like databases: Docker-managed named volumes live under `/var/lib/docker/volumes/...` and Docker itself handles their lifecycle (including deletion via `--volumes`, no `sudo rm -rf` needed from you) — bind mounts trade that convenience for the ability to see/inspect the raw files directly from the host, which is often preferred for things like WordPress's `wp-content` where you might want to poke around manually.

### `re:` target

```makefile
re: fclean all
```
`re` (short for "rebuild") has **two prerequisites** listed in order: `fclean`, then `all`. Make runs them left to right: first the complete teardown-and-wipe (`fclean`, which itself first triggers `clean`), then the complete rebuild-and-start (`all`, which recreates the data directories and does `up -d --build`). This is your "nuke everything and start completely fresh" command — the Docker equivalent of "turn it off, wipe it, turn it back on."

### `.PHONY: all down clean fclean re`

`.PHONY` is a **special built-in target name** that Make recognizes, not a target you're defining yourself. Normally, Make treats every target name as if it *might* correspond to an actual file it needs to build — before running a target's recipe, Make checks: "does a file with this exact name already exist in this directory, and is it newer than its prerequisites?" If so, Make assumes the target is already "up to date" and **skips the recipe entirely**.

That check makes total sense for real build targets (e.g. compiling `main.o` from `main.c` — no point recompiling if `main.o` is already newer than the source). But `all`, `down`, `clean`, `fclean`, `re` aren't files you're producing — they're just labels for command sequences you want to *always* run when invoked. Declaring them under `.PHONY` tells Make: "these are not files, never check the filesystem for something with this name, never skip their recipe based on timestamps — just always run the recipe when this target is requested." It's a safety net against the (admittedly unlikely, but real) scenario where a stray file or directory literally named `clean` or `all` ends up sitting in your project folder, which would otherwise make `make clean` silently do nothing.

---

## Part 3 — Deep dive: what actually happens when the project starts

This is the mechanical trace of `make` (i.e. `make all`) from the first keystroke to a browser-accessible WordPress site, not the summary version.

**Step 1 — `mkdir -p` runs first, on purpose, not by accident.**
Before Compose ever touches Docker, your two data directories get created on the host filesystem. This ordering matters: if `docker compose up` ran *first* and tried to bind-mount `/home/mery/data/mariadb` before that path existed, Docker would auto-create it for you — but as a directory **owned by root**, because it's the Docker daemon (running as root) doing the creation on the container's behalf, not your shell. That would immediately break MariaDB's ability to write its own files inside (UID 999 vs. root-owned parent directory permissions), and you'd hit confusing failures deep inside the MariaDB container instead of a clean, predictable state. Pre-creating the directories yourself as your own user avoids that whole class of bug.

**Step 2 — `docker compose up -d --build` is parsed.**
The Compose engine reads `srcs/docker-compose.yml` (because of your `-f` flag) and builds an internal model of: which services exist, what each service's `build:` context and Dockerfile path are, what networks are declared, what volumes (named and/or bind) are declared, and what `depends_on` ordering constraints exist between services (typically `wordpress` depends on `mariadb` in an Inception-style setup, so the database container should be up — or at least started — before WordPress tries to connect to it).

**Step 3 — Images get built.**
Because of `--build`, for every service with a `build:` key, Compose invokes the equivalent of `docker build` using that service's Dockerfile. Each Dockerfile's `FROM` line pulls (or reuses a cached) base image, then every subsequent instruction (`RUN`, `COPY`, etc.) executes inside a temporary container and gets committed as a new image layer — this is the same layered-filesystem mechanism (OverlayFS) you've already gone deep on for the Inception guide. The end result is one final image per service, tagged for this project.

**Step 4 — A dedicated bridge network is created.**
Compose creates a Docker network (a Linux bridge, by default) scoped to this project, unless the file specifies otherwise. Every container Compose starts for this project gets attached to it. Inside that network, Docker's embedded DNS server (the one you already studied, at `127.0.0.11` from each container's own resolv.conf) lets each container reach the others **by service name** — e.g. WordPress's container can connect to `mariadb:3306` and that hostname resolves correctly, without you hardcoding any IP address anywhere. This is what lets your WordPress config just say `DB_HOST=mariadb` instead of some fragile IP.

**Step 5 — Volumes get mounted, containers get created, then started.**
For each service, Docker creates the container from its image, attaches the declared volumes/bind mounts (your `$(DATA_DIR)/mariadb` and `$(DATA_DIR)/wordpress` paths land here, mapped to whatever internal paths the compose file specifies — typically `/var/lib/mysql` for MariaDB and `/var/www/html` for WordPress), attaches it to the network from Step 4, and starts the container's entrypoint process.

**Step 6 — MariaDB's entrypoint does first-run initialization.**
On a completely fresh bind-mounted data directory (empty `$(DATA_DIR)/mariadb`), MariaDB's startup script detects there's no existing database and runs its initialization sequence: creates the system tables, sets up the root/application user and password (usually from environment variables passed via the compose file or a `.env`), creates the WordPress database. On subsequent restarts, it detects the directory is *not* empty and skips straight to just starting the `mysqld` daemon on the existing data — this is why wiping `$(DATA_DIR)/mariadb` (your `fclean`) forces a completely fresh database next time, and why *not* wiping it lets your WordPress data persist across `down`/`up` cycles.

**Step 7 — WordPress comes up and connects out to MariaDB by service name**, using the DNS resolution from Step 4, finishes its own setup (or resumes existing state from the bind-mounted `wp-content`/install), and starts serving.

**Step 8 — `-d` returns control to your shell** once Compose has confirmed the containers started (this doesn't necessarily mean the *application inside* is fully ready — WordPress might still be a few seconds from actually answering HTTP requests — but the containers themselves are up).

**What `down` undoes, precisely:** stops each container (SIGTERM, then SIGKILL after a grace period if it doesn't exit), removes the containers, removes the network from Step 4. Images (Step 3) and any named volumes stay untouched — this is intentionally the "safe" teardown.

**What `down --volumes --rmi all` additionally undoes:** removes any named volumes (not your bind mounts, per Part 2's distinction) and deletes every image tied to this project's services, both custom-built and pulled base images — the images from Step 3 are gone, so the *next* `up --build` starts completely from scratch, re-pulling base images and rebuilding every layer.

**What only your `fclean`'s `sudo rm -rf` undoes:** the actual bind-mounted data on your host disk (`$(DATA_DIR)/mariadb`, `$(DATA_DIR)/wordpress`) — the one piece of state that Docker itself has no concept of "owning" and therefore no built-in command to clean up, which is exactly why it needed its own manual line in the Makefile in the first place.
