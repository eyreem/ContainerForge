# Inception `docker-compose.yml` — Full Word-by-Word Breakdown, Daemon Internals, and "What Breaks If You Change This" Analysis

This file has four top-level keys: `services`, `networks`, `volumes`, `secrets`. Everything below is organized around those four blocks, then a full trace of what happens when you run `up`, then — the part you specifically asked for — a section going through nearly every line asking "what changes if I delete or edit this word."

---

## Part 1 — `services:` block, word by word

### 1a. `nginx:` service

```yaml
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
```

| Line | Meaning |
|---|---|
| `nginx:` | The **service name**. This is not arbitrary decoration — it becomes the **DNS hostname** other containers on the same network use to reach this container (via Docker's embedded DNS at `127.0.0.11`), and it's also the key Compose uses internally to track this service's containers, and the default component of the auto-generated container name if you didn't set `container_name`. |
| `build: ./requirements/nginx` | Tells Compose "don't just pull an image, **build one from this directory**." The path is the **build context**: the directory whose entire contents get sent to the builder, and inside which Compose looks for a file literally named `Dockerfile` (unless you override that with a `dockerfile:` sub-key, which this file doesn't use, so it's implicitly `./requirements/nginx/Dockerfile`). |
| `image: nginx` | This is the **tag** Compose will give the image once it finishes building it (and also what it would try to *pull* instead, if `build:` weren't present — but here `build:` is present, so this is purely the resulting tag, not a pull source). Because `build:` exists, this line does **not** mean "use Docker Hub's official `nginx` image" — that would only happen if `build:` were absent. This is a very common point of confusion, and it matters a lot for 42's Inception subject specifically, which usually forbids pulling pre-built service images. |
| `container_name: nginx` | Overrides Compose's default auto-generated container name (which would otherwise be something like `srcs-nginx-1`, `<project>_<service>_<n>`, depending on Compose version) with a fixed literal name, `nginx`. Useful for predictable `docker logs nginx` / `docker exec -it nginx sh` commands. |
| `restart: always` | A **restart policy** told directly to the Docker daemon, not something Compose enforces itself in userspace. It's stored as container metadata; `dockerd` watches the container's exit and, if the policy is `always`, restarts it unconditionally — whether it crashed, was OOM-killed, or even if you manually stopped it and then the **Docker daemon itself** restarts (e.g. after a host reboot with Docker configured to start on boot). This is what makes the stack self-healing. |
| `ports: - "443:443"` | Publishes a port from the container to the host. Format is `"HOST:CONTAINER"`. The container's internal process must be listening on `443` inside its own network namespace; this line tells the Docker daemon to set up a mapping — concretely, an `iptables` DNAT rule (or the eBPF-based equivalent in newer Docker networking, but classically iptables) that forwards traffic hitting the **host's** port 443 into the container's network namespace on the **container's** port 443. Without this, the container could still listen on 443 internally, but nothing outside the container's own network namespace — not even your host machine's browser — could reach it. |
| `volumes: - wp_data:/var/www/html` | Mounts the **named volume** `wp_data` (declared later, at the top level) into this container's filesystem at `/var/www/html`. This is nginx's **only** way to see WordPress's PHP files and uploaded media: nginx serves static assets directly from this path and proxies dynamic PHP requests elsewhere (see WordPress's Dockerfile/config for the FastCGI proxy target, typically `wordpress:9000`) — nginx needs this shared mount specifically to hand back static files (images, CSS, JS) without going through PHP at all. |
| `networks: - inception_net` | Attaches this container to the custom bridge network declared at the bottom of the file (rather than Compose's own auto-created default network). This is what makes DNS names like `wordpress` resolvable from inside this container. |
| `depends_on: - wordpress` | Tells Compose "don't even attempt to **start** this container until the `wordpress` container has been started." Important nuance for defense: this is a **start-order** guarantee only — it does *not* wait for WordPress's PHP-FPM process to actually be accepting connections, just for the container to exist and be running. There's no built-in "wait until healthy" here unless the file also used `condition: service_healthy` with a `healthcheck:` block, which this file doesn't. |

### 1b. `wordpress:` service

```yaml
wordpress:
  build: ./requirements/wordpress
  image: wordpress
  container_name: wordpress
  restart: always
  volumes:
    - wp_data:/var/www/html
  env_file:
    - .env
  secrets:
    - db_password
    - credentials
    - wp_user_password
  networks:
    - inception_net
  depends_on:
    - mariadb
```

Most keys are identical in meaning to nginx's — I'll only cover what's new here.

| Line | Meaning |
|---|---|
| `env_file: - .env` | Instead of listing `environment:` key-value pairs inline, this tells Compose to read a `.env` file and inject **every line in it** as an environment variable inside this container (available to the container's process via `getenv()`/`os.environ`/`$VAR`, same as any normal env var — visible in `docker exec wordpress env`, for what it's worth, which is one reason **secrets** are used for the actually-sensitive values instead of dumping them in here too). Typically this carries things like `WORDPRESS_DB_HOST=mariadb`, `WORDPRESS_DB_NAME=wordpress`, non-secret configuration. |
| `secrets: - db_password / credentials / wp_user_password` | Grants this specific container access to these three named secrets (declared at the bottom of the file). Mechanically: Docker mounts each one as a **read-only file** inside the container at `/run/secrets/<secret_name>` — so this container will see `/run/secrets/db_password`, `/run/secrets/credentials`, `/run/secrets/wp_user_password`, each containing exactly the raw text of the corresponding file listed at the bottom. Your WordPress setup script (entrypoint) is expected to **read these files itself** (e.g. `$(cat /run/secrets/db_password)`) rather than expecting them as environment variables — that's the entire point of using secrets instead of `env_file` for these three: env vars are visible to any process that can read `/proc/<pid>/environ` inside the container or via `docker inspect`, while `/run/secrets/*` files are more restricted. |
| `depends_on: - mariadb` | Same start-order-only guarantee as nginx→wordpress, but here for wordpress→mariadb: WordPress's container won't even start until mariadb's container has started (again, not necessarily *finished initializing* — this is a real, known gap, covered again below). |

### 1c. `mariadb:` service

```yaml
mariadb:
  build: ./requirements/mariadb
  image: mariadb
  container_name: mariadb
  restart: always
  volumes:
    - db_data:/var/lib/mysql
  env_file:
    - .env
  secrets:
    - db_root_password
    - db_password
  networks:
    - inception_net
```

Everything here follows the same patterns already explained. Two things worth calling out specifically:
- `volumes: - db_data:/var/lib/mysql` — `/var/lib/mysql` is MariaDB's real, actual data directory (the literal location it reads/writes its InnoDB/MyISAM table files, redo logs, etc.), so mounting a persistent volume here is what makes your database survive a container restart or rebuild — without it, every `docker compose down`/`up` cycle would start from a completely empty database.
- `secrets: - db_root_password / db_password` — two secrets here, not three: the root MariaDB superuser password, and the application-level database user's password (the same `db_password` secret WordPress also gets access to — they need to agree on the same value so WordPress's DB connection with that user/password actually works. Same secret file, mounted into two different containers).
- No `depends_on:` on this service — it has nothing else in the file to wait on; it's the bottom of the dependency chain (mariadb → wordpress → nginx).

---

## Part 2 — `networks:` block

```yaml
networks:
  inception_net:
    driver: bridge
```

| Word | Meaning |
|---|---|
| `networks:` (top-level) | Declares network *resources* that services can attach to, separate from the `networks:` *key* inside each service (which just lists which of these to join). |
| `inception_net:` | The name of this network. Chosen by you — this is what shows up in `docker network ls` and what services reference under their own `networks:` list. |
| `driver: bridge` | Selects the **bridge** network driver — Docker creates an actual Linux bridge device on the host (visible via `ip link show`, something like `br-xxxxxxxx`) and gives each attached container a `veth` pair, one end inside the container's network namespace, one end plugged into the bridge (exactly the veth-pair/bridge mechanism you already went deep on for Inception networking). This is the standard, single-host container-to-container networking mode — as opposed to `host` (share the host's network namespace directly, no isolation at all) or `overlay` (multi-host networking, only meaningful in Swarm mode, irrelevant here). `bridge` also happens to be Compose's own default if you don't specify a driver at all, so explicitly writing it here is really about **naming and documentation clarity**, not changing behavior from the default. |

---

## Part 3 — `volumes:` block

```yaml
volumes:
  wp_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /home/mery/data/wordpress
  db_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /home/mery/data/mariadb
```

This is the part most people misread, so slow down here.

| Word | Meaning |
|---|---|
| `wp_data:` / `db_data:` | These are **named volumes** — Docker-managed storage objects, trackable with `docker volume ls`, `docker volume inspect wp_data`, referenced by name from `services:` (as you saw above: `- wp_data:/var/www/html`). This is fundamentally different from the plain shorthand bind mount syntax you might see elsewhere (`- ./somepath:/container/path`), even though — as configured here — the *end result* is functionally a bind mount too. |
| `driver: local` | The `local` volume driver — the default, built-in driver that stores volume data directly on the host's own filesystem (as opposed to a network-storage driver like NFS or a cloud-provider driver). |
| `driver_opts:` | Extra options passed straight through to the `local` driver, which in turn passes them to the actual `mount(2)` syscall on Linux. This is the mechanism that makes `driver: local` capable of pretending to be a bind mount. |
| `type: none` | The filesystem *type* argument for the underlying mount call. `none` is the conventional value used specifically when you're doing a bind mount rather than mounting a real filesystem like `ext4` or `tmpfs` — a bind mount doesn't format or interpret a filesystem, it just re-exposes an existing directory tree at a new path, so there's no "type" to name. |
| `o: bind` | The mount **options** string (the same thing you'd pass to `-o` on the real `mount` command, or set in `MS_BIND` at the syscall level — directly the mechanism you already studied for Inception's volume internals). `bind` specifically requests: "don't create new storage, just make `device` visible at the volume's internal storage path too" — i.e. this *is* a bind mount, dressed up as a named volume. |
| `device: /home/mery/data/wordpress` / `.../mariadb` | The actual host path being bound. This is the "real" location of the data on disk — same role as `$(DATA_DIR)/wordpress` and `$(DATA_DIR)/mariadb` from your Makefile in the earlier conversation. **These three options (`type: none`, `o: bind`, `device: <path>`) are a fixed idiom, not independently meaningful settings** — Docker's `local` driver docs define this exact trio as "how you get a bind mount via the named-volume interface." |

**Why go through this trouble instead of just writing `- /home/mery/data/wordpress:/var/www/html` directly under the service's `volumes:`?** Both end up bind-mounting the same host path. The differences: (1) with the named-volume-wrapping-a-bind-mount approach, the path lives in exactly one place (the top-level `volumes:` block) instead of being repeated in every service that needs it; (2) it shows up in `docker volume ls` / `docker volume inspect`, giving you a normal Docker-native way to inspect it; (3) many Inception subject checklists specifically require this named-volume style rather than the raw shorthand, so this is very likely a deliberate subject-compliance choice.

**Critical asymmetry to know:** the plain shorthand bind mount (`- ./host/path:/container/path`) **auto-creates** the host directory if it doesn't exist. This named-volume-with-bind-opts style does **not** — if `/home/mery/data/wordpress` doesn't already exist when `docker compose up` runs, volume creation fails outright with an error, and nothing starts. This is exactly why the earlier Makefile's `mkdir -p $(DATA_DIR)/mariadb $(DATA_DIR)/wordpress` step, run *before* `docker compose up`, isn't just tidy — it's load-bearing for this specific compose file.

---

## Part 4 — `secrets:` block

```yaml
secrets:
  db_root_password:
    file: ../secrets/db_root_password.txt
  db_password:
    file: ../secrets/db_password.txt
  credentials:
    file: ../secrets/credentials.txt
  wp_user_password:
    file: ../secrets/wp_user_password.txt
```

| Word | Meaning |
|---|---|
| `secrets:` (top-level) | Declares secret *resources*, same relationship to services' own `secrets:` lists as `networks:`/`volumes:` have to their service-level counterparts — declare once here, reference by name per-service to grant access. |
| `db_root_password:`, etc. | The **secret's name** as Docker/Compose knows it — this is what determines the mount path inside a container (`/run/secrets/db_root_password`), and it does **not** have to match the source file's name at all (here it happens to, but that's a convention choice, not a requirement). |
| `file: ../secrets/db_root_password.txt` | Where Compose reads the actual secret content **from, at build/up time, on the host**. The path is relative to the compose file's own location (this being why it's `../secrets/...` — one directory up from wherever this `docker-compose.yml` lives, likely `srcs/`). |

**Important honesty point for your defense:** Docker's "secrets" feature was originally designed for **Swarm mode**, where secrets genuinely get encrypted at rest, transmitted encrypted between manager/worker nodes, and mounted into containers via an in-memory (`tmpfs`) filesystem that never touches disk. When you use `secrets:` in a **plain `docker compose`** file (no Swarm), you get a much simpler mechanism: Compose just reads the file from your host and bind-mounts it read-only into the container at `/run/secrets/<name>`. It's still meaningfully better than putting passwords in `environment:`/`.env` (not visible via `docker inspect`'s environment listing, not inherited by child processes the same way, less likely to leak into logs that dump env vars) — but it is **not** getting Swarm's encryption-at-rest or in-memory-only guarantees. Good to know precisely so you don't overstate the security properties if asked.

---

## Part 5 — Who actually builds the images and creates the layers (the daemon chain)

This directly answers "who is responsible for creation image and build layers":

1. **`docker compose` (the CLI you type)** — parses this YAML, figures out which services need building (anything with a `build:` key), and for each one, packages the build context directory (`./requirements/nginx`, etc.) and sends it, along with the Dockerfile, to the Docker Engine over its API (`/var/run/docker.sock`). Compose itself does **not** build anything — it's purely the orchestrator that decides *what* needs to happen and asks the engine to do it.
2. **`dockerd`** — the Docker daemon receives the build request. On modern Docker (23+, which is the default today), it hands the build off to **BuildKit** (`buildkitd`, either as a separate process or embedded, depending on installation), which is the actual build engine — the older "classic" builder still exists as a fallback but isn't the default anymore.
3. **BuildKit** — parses the Dockerfile into a build graph (internally, an "LLB" — low-level build definition — a DAG of steps), figures out what can be cached vs. must re-run, and executes each instruction. For instructions that need to actually run a command (`RUN`), BuildKit needs a real, isolated process to execute it in.
4. **`containerd`** — the daemon that actually manages container lifecycle and image storage on the machine (both `dockerd` and `buildkitd` sit on top of it). It's responsible for pulling/storing image layers in its content store and for spinning up the low-level execution environment for each step.
5. **`runc`** — the actual OCI (Open Container Initiative) runtime. For each `RUN` instruction, `runc` is what creates the Linux namespaces (mount, PID, network, etc.) and cgroups, and starts the actual process for that one instruction inside an ephemeral, ultra-short-lived container. Once that command finishes, the **filesystem diff** produced by that step (everything written/changed) is captured.
6. **OverlayFS (kernel)** — each captured diff becomes a new **read-only layer**, stacked on top of the previous ones via the OverlayFS union filesystem (the same "upperdir/lowerdir/merged" mechanism you already studied). Each layer is content-addressed (identified by the SHA-256 hash of its contents), stored under `/var/lib/docker/overlay2/...` (or containerd's equivalent content store path). This is exactly why identical `RUN` lines across different Dockerfiles, or unchanged early layers on a rebuild, get reused from cache instead of re-executed — the hash matches, so BuildKit/containerd knows nothing changed.
7. Once every instruction has produced its layer, the builder writes a final **image manifest**: an ordered list of layer hashes plus a config JSON (environment variables, entrypoint, default command, exposed ports, etc.), and tags the whole thing with the name from your compose file's `image:` key (`nginx`, `wordpress`, `mariadb`).
8. Only **after** the image exists does Compose move on to actually creating and starting **containers** from it — a separate step from building, using the same `containerd` → `runc` chain, just running the final assembled image's entrypoint instead of one throwaway instruction at a time.

**One-line summary of responsibility:** Compose decides *what* to build and asks; `dockerd`/BuildKit decide *how* to build it and manage caching; `containerd` manages the resulting layers/images on disk; `runc` is the only piece that ever actually touches the kernel to create the isolated execution environment, for both the temporary build-time containers and the final long-running service containers.

---

## Part 6 — Full step-by-step trace of `docker compose up -d --build` on this exact file

1. Compose parses the file, resolves that all three services have `build:` contexts.
2. Because of `--build`, all three images get (re)built via the chain in Part 5, in an order BuildKit decides based on dependency/cache analysis (build order is **not** dictated by `depends_on` — `depends_on` only affects **container start order**, not build order; builds can even happen in parallel since the three Dockerfiles don't depend on each other's images).
3. The `inception_net` bridge network is created (if it doesn't already exist) — a real bridge device on the host, per Part 2.
4. The `wp_data` and `db_data` volumes are created (if they don't already exist) using the bind-mount trick from Part 3 — **this step fails immediately if `/home/mery/data/wordpress` or `/home/mery/data/mariadb` don't already exist on the host**, which is why they must be pre-created (by your Makefile's `mkdir -p`, or manually).
5. Compose computes the start order from `depends_on`: `mariadb` has no dependencies, so it starts first; `wordpress` depends on `mariadb`, so it starts once mariadb's container is running; `nginx` depends on `wordpress`, so it starts last.
6. **`mariadb` container starts.** Its entrypoint script reads `/run/secrets/db_root_password` and `/run/secrets/db_password`, plus whatever's in `.env`. If `/var/lib/mysql` (the bind-mounted `db_data`) is empty, it performs first-run initialization: builds the system tables, creates the root user with that password, creates the application database and user with `db_password`. If it's not empty (a previous run already initialized it), it skips straight to starting `mysqld` on the existing data.
7. **`wordpress` container starts.** Reads its `.env` variables plus `/run/secrets/db_password`, `/run/secrets/credentials`, `/run/secrets/wp_user_password`. Connects out to MariaDB using the hostname `mariadb` (resolved via the embedded DNS at `127.0.0.11` because both containers share `inception_net`) on the default MySQL port `3306`. If the shared `wp_data` volume at `/var/www/html` is empty, it typically performs first-run WordPress installation (core files, `wp-config.php` generation using the DB credentials, admin account creation using `wp_user_password`); if not, it resumes existing state.
8. **`nginx` container starts.** Listens on `443` inside its own network namespace (almost certainly with a self-signed TLS certificate generated at build time inside its own Dockerfile, since 42's Inception subject usually mandates HTTPS-only, no plaintext HTTP). Serves static files directly by reading them off the shared `wp_data` volume at `/var/www/html`, and proxies PHP requests to WordPress's PHP-FPM process (typically `fastcgi_pass wordpress:9000;` in its config — resolved via the same DNS mechanism).
9. The host's port `443` now forwards (via the iptables DNAT rule from Part 1) into the `nginx` container's port `443` — so `https://<host-ip>` reaches nginx, which is the sole entry point into the whole stack; neither `wordpress` nor `mariadb` publish any ports to the host at all in this file (no `ports:` key on either) — they're reachable **only** from inside `inception_net`, which is the correct, secure design: your database should never be directly reachable from outside the Docker network.

**Known gap worth being able to name at defense:** step 5–7's ordering, guaranteed by `depends_on`, only guarantees each container has *started* before the next one's container is created — not that MariaDB has *finished* initializing and is actually accepting TCP connections on 3306 before WordPress's container starts trying to connect. In practice this usually works because MariaDB initializes fast and WordPress's connection code typically retries a few times — but it's a real race condition this file doesn't explicitly close (closing it properly would need a `healthcheck:` block on `mariadb` and `condition: service_healthy` under `wordpress`'s `depends_on`, which this file doesn't use).

---

## Part 7 — What changes if you delete or edit each word

Going through the file roughly top to bottom.

| If you… | What happens |
|---|---|
| **Delete `build:` from any service, keep `image:`** | Compose no longer builds a custom image — it tries to **pull** the named image from Docker Hub instead (e.g. the real, official `nginx` image). This almost certainly violates 42's Inception subject rule against using pre-built service images for anything except the mandated base OS image — a serious compliance break, not just a style issue. |
| **Delete `image:`, keep `build:`** | The image still gets built, just tagged with Compose's own auto-generated name (something like `<project>-nginx`) instead of the short custom tag. Purely cosmetic — nothing breaks functionally. |
| **Delete `container_name:`** | Compose auto-generates one instead (e.g. `srcs-nginx-1`). `docker ps`/`docker logs` need the new name; DNS resolution between containers is unaffected since that's driven by **service name**, not `container_name`. |
| **Delete `restart: always`** | The default restart policy becomes `no` — if the container crashes, or the host reboots, it stays stopped until you manually run `up` again. This likely breaks an Inception subject requirement that containers must auto-restart on failure. |
| **Change `restart: always` to `restart: on-failure`** | Only restarts on a non-zero exit code, not on a clean/manual stop (`docker stop`) — a real behavioral difference, worth understanding the distinction even if `always` is usually what's wanted here. |
| **Delete `ports:` from nginx** | The container still runs and still listens on 443 internally, but nothing on the host (or outside Docker entirely) can reach it — no browser access, full stack effectively unreachable from outside. |
| **Change `"443:443"` to `"8443:443"`** | Same container-internal behavior, but you'd now access it via `https://<host>:8443` instead of the standard 443 — still works, just a different host-facing port. |
| **Delete nginx's `volumes:` entry** | nginx's `/var/www/html` becomes empty (or whatever's baked into its own image, which is likely nothing) — it can no longer serve WordPress's static files directly, breaking image/CSS/JS delivery even if PHP proxying to WordPress still technically functions. |
| **Delete a service's `networks:` line** | That container falls back to Compose's own separate, auto-created default network instead of `inception_net`. It would then be **isolated** from the other two containers — DNS lookups for `mariadb` or `wordpress` from inside it would fail entirely, since they're not on the same bridge anymore. This is a total-failure change, not a minor one. |
| **Delete a `depends_on:` line** | Compose starts that container immediately, in parallel with the others, instead of waiting. Usually "mostly works" in practice thanks to app-level retry logic, but reintroduces the exact startup race condition described in Part 6 — much more likely to surface as an intermittent failure. |
| **Delete `env_file:`** | That container loses every variable that file provided (DB host/name, WordPress site settings, etc.) — depending on the entrypoint script, this typically causes a hard failure at startup (missing required config) rather than silently using defaults. |
| **Remove a secret from a service's `secrets:` list (but keep it declared at the top level)** | That specific container simply never gets `/run/secrets/<name>` created inside it. Any script inside that container expecting to read that file will fail with a "file not found" — the top-level declaration alone grants nothing; access is per-service, opt-in. |
| **Delete the top-level `networks:` block entirely (while services still reference `inception_net`)** | This is a hard **configuration error** — Compose validates that any network name referenced under a service must be declared at the top level; `docker compose up` would refuse to start at all with a "network not declared" error, not silently fall back to anything. |
| **Change `driver: bridge` to `driver: host`** | A drastic change: `host` mode removes network namespace isolation entirely — the container shares the host's actual network stack directly, no veth pair, no bridge, no port-mapping needed or possible (`ports:` becomes meaningless). This almost certainly violates 42's isolation requirements and is a real security regression, not a neutral config tweak. |
| **Delete the top-level `volumes:` block (services still reference `wp_data`/`db_data`)** | Same category of hard error as the networks case — undeclared named volume referenced by a service, Compose refuses to start. |
| **Delete `driver_opts:` but keep `driver: local`** | Docker now manages the volume's storage **internally**, under its own managed path (`/var/lib/docker/volumes/<name>/_data`) instead of your specified host path. The volume still works and still persists across restarts — but the data is no longer sitting at the specific host location (`/home/mery/data/...`) that the Inception subject typically requires for inspection/grading purposes. |
| **Change `device:` to a path that doesn't exist yet** | `docker compose up` fails outright at volume-creation time — no auto-create happens for this bind-via-local-driver style, unlike the plain bind-mount shorthand. Covered in Part 3. |
| **Change `type: none` to `type: tmpfs`** | Completely different backing store: RAM-based, non-persistent — all data vanishes on container removal or host reboot. Would silently defeat the entire purpose of persisting the MariaDB database. |
| **Change or remove `o: bind`** | Breaks the fixed `type: none` + `o: bind` + `device:` idiom this driver-opts trick depends on — volume creation would either fail or, depending on exact value, behave unpredictably; these three keys aren't independently meaningful, they're a matched set. |
| **Change a secret's `file:` path to a nonexistent file** | `docker compose up` fails at the point it tries to read that secret, before the affected container(s) can even start. |
| **Rename a secret's top-level key (e.g. `db_password:` → `dbpass:`) without updating every service's `secrets:` list that references it** | Any service still listing the old name (`db_password`) under its own `secrets:` fails validation — undeclared secret referenced, same class of hard error as the network/volume cases. |

---

## One-paragraph summary

Compose is purely a translator and orchestrator: it turns this YAML into a sequence of API calls to `dockerd`, which delegates actual image building to BuildKit (backed by `containerd` + `runc` executing each Dockerfile instruction in a throwaway container and committing the resulting filesystem diff as an OverlayFS layer), and delegates actual container execution to the same `containerd`/`runc` pair once images exist. Every value in this file maps to a concrete kernel-level mechanism you already understand from your Inception deep-dives — `ports:` is an iptables DNAT rule, `networks:`/`driver: bridge` is a real Linux bridge device with veth pairs, `volumes:`/`driver_opts:` is a literal `MS_BIND` mount, `secrets:` is a read-only file mount at `/run/secrets/`, `depends_on:` is nothing more than start-order sequencing with no readiness guarantee. Nothing here is Compose "magic" — it's all standard Linux container primitives, described declaratively instead of typed out as a dozen raw `docker run`/`docker network`/`docker volume` commands.
