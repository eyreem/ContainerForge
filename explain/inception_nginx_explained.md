# Inception — NGINX Container: Complete Explanation

This document explains, word by word, the NGINX `Dockerfile` and `nginx.conf` used in the
42 **Inception** project. It also explains what the Docker Engine actually does from the
moment you type `docker compose up` until NGINX is serving HTTPS traffic, and how this
container relates to the other containers (WordPress/php-fpm and MariaDB).

---

## Table of Contents

1. [What a Dockerfile actually is](#1-what-a-dockerfile-actually-is)
2. [The role of NGINX in Inception](#2-the-role-of-nginx-in-inception)
3. [The full lifecycle: CLI → Compose → Docker Engine → running container](#3-the-full-lifecycle)
4. [Dockerfile explained line by line, word by word](#4-dockerfile-explained-line-by-line)
5. [nginx.conf explained line by line, word by word](#5-nginxconf-explained-line-by-line)
6. [How NGINX relates to the other containers](#6-how-nginx-relates-to-the-other-containers)
7. [End-to-end request flow](#7-end-to-end-request-flow)
8. [Common pitfalls and evaluation questions](#8-common-pitfalls-and-evaluation-questions)

---

## 1. What a Dockerfile actually is

A **Dockerfile is a build recipe**. It is *not* a script that runs when your container
starts. It is a declarative list of instructions that the Docker Engine reads at **build
time** to produce an **image** — a read-only, layered filesystem snapshot plus metadata.

Two very different phases must be kept separate in your head:

| Phase | Who runs it | What it produces | Instructions involved |
|---|---|---|---|
| **Build time** | `docker build` / `docker compose build` | An **image** (immutable layers + metadata) | `FROM`, `RUN`, `COPY`, `ADD`, `ARG`, `WORKDIR` |
| **Run time** | `docker run` / `docker compose up` | A **container** (a running process, isolated) | `CMD`, `ENTRYPOINT`, `ENV`, `EXPOSE`, `VOLUME` |

Key mental model:

- **Image = class**, **container = instance**. One image can spawn many containers.
- Each build instruction that changes the filesystem creates a **new layer**. Layers are
  stacked by a **union filesystem** (OverlayFS on modern Linux). Lower layers are read-only;
  the running container gets a thin **writable layer** on top (copy-on-write).
- Metadata instructions (`CMD`, `EXPOSE`, `ENV`, `LABEL`) do not add filesystem content —
  they only write fields into the image's JSON config.

Why Inception forces you to write your own Dockerfiles: the subject forbids pulling
ready-made images like `nginx:latest` from Docker Hub (except the base OS image). You must
demonstrate that you understand how an image is assembled from a bare Debian rootfs.

---

## 2. The role of NGINX in Inception

In this project NGINX plays **exactly one architectural role**: it is the **single, sole
entry point** into the whole infrastructure.

The subject requires:

- Only **port 443** may be exposed to the host. No port 80, no HTTP.
- TLS must be **TLSv1.2 or TLSv1.3 only**.
- The NGINX container must **not** be the one running WordPress. It must not contain PHP.

So NGINX here is a **reverse proxy / TLS terminator / static file server** all at once:

1. **TLS termination** — it holds the certificate and private key, decrypts the HTTPS
   traffic from the browser, and speaks plaintext internally on the private Docker network.
2. **Static file server** — CSS, JS, images, fonts belonging to WordPress are served
   directly from disk by NGINX. PHP never gets involved for these. This is why NGINX must
   **share the WordPress volume**.
3. **FastCGI gateway** — any request for a `.php` file is *not* executed by NGINX (NGINX
   cannot execute PHP). It is forwarded over the FastCGI protocol to the `wordpress`
   container where **php-fpm** listens on port 9000.
4. **Virtual host / routing** — it answers only for `server_name mery.42.fr`, and rewrites
   pretty permalinks (`/2024/hello-world/`) into `/index.php?...` so WordPress's router works.

Everything else in the stack is invisible from outside. MariaDB is never reachable from the
host; WordPress's php-fpm is never reachable from the host. Only NGINX:443 is.

---

## 3. The full lifecycle

You asked specifically about what happens after the CLI call and after `docker-compose.yml`
is read. Here is the whole chain, in order, with which Docker component does what.

### 3.0 The components involved

| Component | What it is |
|---|---|
| `docker` / `docker compose` CLI | A client binary. It has **no** power itself; it only builds HTTP requests. |
| **Docker daemon (`dockerd`)** | The Docker Engine server. Listens on the Unix socket `/var/run/docker.sock`. Manages images, networks, volumes, builds. |
| **BuildKit** | The modern build backend inside/next to dockerd. Parses the Dockerfile, resolves a DAG of build steps, executes them, caches them. |
| **containerd** | The container supervisor. dockerd delegates "actually run this container" to it. Handles image pulls, snapshots, container lifecycle. |
| **containerd-shim** | One small process per container; it is the parent of the container process so containerd can restart without killing containers. |
| **runc** | The low-level OCI runtime. It is the thing that actually calls `clone()`, sets up namespaces, cgroups, mounts, capabilities, then `execve()`s your process. |
| **Linux kernel** | Provides namespaces, cgroups, OverlayFS, netfilter/iptables, veth pairs. Docker is a *user-space orchestrator of kernel features*. |

Flow of authority: `CLI → dockerd → containerd → shim → runc → kernel`.

### 3.1 You type the command

```bash
docker compose -f srcs/docker-compose.yml up --build -d
```

The Compose CLI:

1. **Parses and validates the YAML.** It interpolates `${VARIABLES}` from the `.env` file
   and from your shell environment. If a variable is missing you get a warning/empty string.
2. **Computes a project name** (by default the directory name, e.g. `srcs`, or whatever
   `COMPOSE_PROJECT_NAME` says). Every resource it creates is prefixed with this name:
   `srcs-nginx-1`, `srcs_inception-network`, `srcs_wordpress-data`.
3. **Builds a dependency graph** from `depends_on` to know the start order.
4. Opens `/var/run/docker.sock` and starts issuing REST calls to dockerd.

Nothing has happened to your machine yet — no files, no processes. The CLI is just a
translator from YAML into API calls.

### 3.2 Compose creates the network and volumes

Before any container, Compose ensures the declared resources exist:

- **`POST /networks/create`** — for a `bridge` network. dockerd asks its **libnetwork**
  component to create a Linux bridge device (e.g. `br-a1b2c3...`), allocate a subnet
  (e.g. `172.18.0.0/16`) from its IPAM pool, and install iptables rules for NAT/isolation.
  It also starts an **embedded DNS server at 172.0.0.11:53** for that network — this is what
  later makes the name `wordpress` resolvable from inside the NGINX container.
- **`POST /volumes/create`** — for `wordpress-data` and `mariadb-data`. dockerd creates a
  directory under `/var/lib/docker/volumes/<name>/_data`. In Inception these are usually
  `driver_opts` bind volumes pointing to `/home/<login>/data/...` on the host, as the
  subject demands.

### 3.3 Build phase — the Dockerfile is finally read

For each service with a `build:` key, the CLI:

1. **Collects the build context** — the directory given in `build: context:` (e.g.
   `./requirements/nginx`). It walks that directory, applies `.dockerignore`, tars it up and
   streams it to the daemon. **This is why `COPY conf/nginx.conf ...` works only if
   `conf/nginx.conf` is inside the context.** You cannot `COPY ../../something` — it is
   outside the context and the daemon simply does not have those bytes.
2. **`POST /build`** with that tar stream + build args + the Dockerfile path.

Then **BuildKit** takes over inside the daemon:

- It **parses the Dockerfile** into an internal graph (LLB). Each instruction becomes a node.
- For `FROM debian:bookworm`: it resolves the reference to a registry
  (`docker.io/library/debian:bookworm`), fetches the **manifest**, then downloads the missing
  **layer blobs** (compressed tarballs), verifies their SHA256 digests, decompresses them,
  and registers them as **snapshots** via containerd's snapshotter.
- For each `RUN`: BuildKit creates a **temporary container** on top of the current snapshot,
  executes the command inside it (through runc, with real namespaces — a build step is a real
  container), waits for exit code 0, then **commits the filesystem diff as a new layer**.
  A non-zero exit code aborts the whole build.
- For each `COPY`: it copies files from the context into a new layer. No container is started.
- For `EXPOSE` / `CMD`: no layer; it only mutates the image config JSON.
- **Cache**: before executing a step, BuildKit computes a cache key (parent layer digest +
  the instruction text; for `COPY`, plus the checksum of the copied files). If a matching
  cached result exists, the step is skipped and the cached layer is reused. This is why
  changing line 3 invalidates every line after it, and why `COPY` of a changed file busts the
  cache for everything below.
- Finally it writes the **image manifest + config** and tags it (e.g. `srcs-nginx:latest`).

### 3.4 Create phase

**`POST /containers/create`** for each service, in dependency order. dockerd:

1. Merges the image config (`CMD`, `EXPOSE`, `ENV`, `WORKDIR`) with the Compose overrides
   (`ports`, `volumes`, `env_file`, `restart`, `networks`). Compose values win.
2. Asks the snapshotter to prepare the container's **writable layer**: an OverlayFS mount
   where `lowerdir` = the image's read-only layers, `upperdir` = the new writable diff,
   `merged` = what the container sees as `/`.
3. Allocates an IP on the network, creates a **veth pair** (one end in the bridge, one end
   destined for the container's netns), registers the container name + aliases in the
   embedded DNS.
4. Prepares the **mount list**: your volumes, plus Docker's own injections
   (`/etc/hosts`, `/etc/hostname`, `/etc/resolv.conf` are generated per container and
   bind-mounted in — this is how `nameserver 127.0.0.11` gets there).
5. Writes an **OCI runtime spec** (`config.json`) describing namespaces, mounts, cgroup
   limits, capabilities, seccomp profile, and the process to run.

### 3.5 Start phase

**`POST /containers/{id}/start`**. dockerd → containerd → shim → **runc**. runc:

1. `clone()`/`unshare()` with the namespace flags, creating:
   - **PID ns** → your `nginx` master becomes **PID 1** inside.
   - **MNT ns** → private mount table; `pivot_root` into the OverlayFS merged dir.
   - **NET ns** → its own loopback, its own routing table; the veth end is moved in and
     renamed `eth0`, given the allocated IP, with a default route to the bridge gateway.
   - **UTS ns** → own hostname.
   - **IPC ns**, and **user ns** if enabled.
2. Puts the process into **cgroups v2** slices (memory, cpu, pids limits).
3. Drops capabilities to the default set, applies the seccomp filter, applies AppArmor.
4. `execve()` the `CMD` → `nginx -g "daemon off;"`.

For the port publishing (`ports: - "443:443"`), dockerd additionally:
- Inserts a **DNAT rule** in iptables' `nat` table chain `DOCKER`:
  `-p tcp --dport 443 -j DNAT --to-destination 172.18.0.X:443`, plus a matching `FORWARD`
  ACCEPT rule, and starts a `docker-proxy` userland helper for edge cases (localhost/IPv6).

At this point the container is alive. `docker ps` shows it as `Up` for as long as **PID 1
keeps running** — which is exactly why `daemon off;` matters (see below).

---

## 4. Dockerfile explained line by line

```dockerfile
FROM debian:bookworm
```

- **`FROM`** — mandatory first instruction (after optional `ARG`). It sets the **base image**:
  the starting filesystem and the starting metadata for your image. Everything you build is a
  diff on top of it.
- **`debian`** — the image *repository* name. Because it has no slash, Docker expands it to
  the official namespace: `docker.io/library/debian`.
- **`bookworm`** — the **tag**, i.e. Debian 12. The subject requires "the penultimate stable
  version" of Debian or Alpine. Do **not** use `latest`: `latest` is a moving target and
  breaks reproducibility, and it will fail the evaluation.
- Effect: pulls ~30 layers? No — Debian is a single ~30–50 MB layer containing a minimal
  rootfs (`/bin`, `/etc`, `/usr`, apt, dpkg). No kernel: the container **shares the host
  kernel**. That is the fundamental difference from a VM.

---

```dockerfile
RUN apt-get update && apt-get install -y --no-install-recommends \
    nginx openssl && \
    rm -rf /var/lib/apt/lists/*
```

- **`RUN`** — execute a command **at build time**, in a temporary container, and commit the
  resulting filesystem changes as a layer. In *shell form* (as here) the command is wrapped:
  `/bin/sh -c "apt-get update && ..."`. That is why `&&`, `\`, `*` globs and variables work.
- **`apt-get update`** — downloads the package index files listed in
  `/etc/apt/sources.list.d/` from the Debian mirrors and stores them under
  `/var/lib/apt/lists/`. Without this, `apt-get install` fails with "Unable to locate package"
  because the base image ships **no** package lists.
- **`&&`** — shell AND: run the next command **only if the previous exited 0**. Two purposes:
  (a) correctness — never install with a stale/failed index; (b) **all of this becomes one
  single layer**. If you wrote `RUN apt-get update` and `RUN apt-get install` as two
  instructions, Docker could reuse a months-old cached `update` layer with a fresh `install`
  → the infamous *cache-staleness* bug where install fails with 404s on removed package
  versions.
- **`apt-get install`** — the non-interactive, script-safe package installer. (`apt` is for
  humans; its CLI is explicitly "not stable for scripts".)
- **`-y`** — assume "yes" to every confirmation prompt. Without it, the build hangs waiting
  for stdin that will never come, and eventually fails.
- **`--no-install-recommends`** — Debian packages declare `Depends`, `Recommends` and
  `Suggests`. By default apt installs `Recommends` too. This flag installs **only hard
  dependencies**, which cuts image size significantly and reduces attack surface. This is a
  best practice the evaluator likes to hear about.
- **`\`** (backslash at end of line) — shell line continuation. Purely cosmetic; the whole
  thing is still one command, one layer. Improves readability.
- **`nginx`** — installs the NGINX web server binary at `/usr/sbin/nginx`, the default config
  tree in `/etc/nginx/` (including `mime.types` and `fastcgi_params`, which we `include`
  later), the `www-data` user/group, and log dirs `/var/log/nginx/`.
- **`openssl`** — the CLI toolkit we need in the *next* instruction to generate the
  self-signed certificate. Note it is only needed at **build time**, but since it is in the
  same image it will still be present at runtime (acceptable; a multi-stage build could
  remove it, but Inception does not require that).
- **`rm -rf /var/lib/apt/lists/*`** — deletes the downloaded package indexes (tens of MB of
  useless metadata). **Crucially it must be in the same `RUN`**: layers are additive, so if
  you delete a file in a *later* layer, the bytes still exist in the earlier layer and the
  image is not smaller — you only get a "whiteout" marker. Same-layer deletion means the
  files never get committed at all.

---

```dockerfile
RUN mkdir -p /etc/nginx/ssl && \
    openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout /etc/nginx/ssl/inception.key \
    -out /etc/nginx/ssl/inception.crt \
    -subj "/C=MA/ST=Casablanca/L=Casablanca/O=42/OU=42/CN=mery.42.fr"
```

Why this exists at all: the subject demands TLSv1.2/1.3. TLS requires a **certificate**
(public, sent to the browser) and a **private key** (secret, used to prove ownership and to
negotiate the session keys). You have no Certificate Authority, so you **self-sign**.

- **`mkdir -p`** — create the directory. `-p` means "create parent directories as needed" and
  "do not error if it already exists" — which makes the build idempotent and safe.
- **`openssl req`** — the OpenSSL sub-command for **PKCS#10 certificate requests** (CSRs).
  With `-x509` it is diverted to produce a certificate instead.
- **`-x509`** — "don't make a CSR, make a **self-signed X.509 certificate** directly". X.509
  is the standard format/structure of a TLS certificate (subject, issuer, validity dates,
  public key, signature). Self-signed = issuer == subject, so no CA vouches for it → the
  browser shows the "Your connection is not private" warning. That is expected and normal in
  Inception; you click "Advanced → Proceed".
- **`-nodes`** — "**no DES**", i.e. do **not encrypt the private key** with a passphrase.
  Essential: an encrypted key would make NGINX prompt for a password on startup, and a
  container has no interactive terminal → it would fail to start. (Modern OpenSSL 3 spells it
  `-noenc`; `-nodes` is still accepted.)
- **`-days 365`** — validity period. After the `notAfter` date, browsers reject the cert.
- **`-newkey rsa:2048`** — generate a **new** private key at the same time, RSA algorithm,
  2048-bit modulus. 2048 is the minimum considered secure today. (`-newkey` avoids a separate
  `openssl genrsa` step.)
- **`-keyout <path>`** — where to write the generated **private key** (PEM,
  `-----BEGIN PRIVATE KEY-----`). Must match `ssl_certificate_key` in nginx.conf.
- **`-out <path>`** — where to write the **certificate** (PEM,
  `-----BEGIN CERTIFICATE-----`). Must match `ssl_certificate`.
- **`-subj "..."`** — supplies the Distinguished Name **non-interactively**. Without it,
  OpenSSL asks 7 interactive questions and the build hangs forever. Fields:
  - **`/C=MA`** — Country, ISO 3166 two-letter code (Morocco).
  - **`/ST=Casablanca`** — State/Province.
  - **`/L=Casablanca`** — Locality (city).
  - **`/O=42`** — Organization.
  - **`/OU=42`** — Organizational Unit.
  - **`/CN=mery.42.fr`** — **Common Name**. This is the only field that functionally matters:
    it must equal the domain the browser types. The subject requires `<login>.42.fr`. It must
    also match `server_name` in nginx.conf and the `/etc/hosts` entry
    `127.0.0.1 mery.42.fr` on the host machine.

Security note worth saying out loud at defense: baking a private key into an image layer is
bad practice in the real world (anyone with the image can extract it). It is accepted here
because the cert is throwaway and self-signed.

---

```dockerfile
COPY conf/nginx.conf /etc/nginx/nginx.conf
```

- **`COPY`** — copy files **from the build context** (the tar the CLI sent to the daemon) into
  the image filesystem, as a new layer. Prefer it over `ADD`: `ADD` additionally auto-extracts
  tarballs and fetches URLs, which is implicit magic and a footgun.
- **`conf/nginx.conf`** — source path, **relative to the build context root**, not to your
  shell's cwd and not to `/`. So the file must live at
  `srcs/requirements/nginx/conf/nginx.conf`.
- **`/etc/nginx/nginx.conf`** — destination, an absolute path inside the image. This
  **overwrites** the default Debian config. That is intentional: we replace the distro's
  multi-file `sites-enabled` setup with one self-contained config.
- Ownership/permissions are preserved from the context, defaulting to `root:root 0644`,
  which is correct — NGINX's master reads the config as root.
- Cache note: if you edit `nginx.conf`, its checksum changes, this `COPY` layer is
  invalidated, and every instruction after it re-runs. Because it is placed **after** the
  expensive `apt-get`, editing the config triggers a fast rebuild. **Ordering instructions
  from least-frequently-changed to most-frequently-changed is the core Docker caching
  discipline.**

---

```dockerfile
EXPOSE 443
```

- **`EXPOSE`** — **pure documentation/metadata**. It writes `443/tcp` into the image config's
  `ExposedPorts`. It **does not open, publish, or forward anything**. No iptables rule is
  created by it.
- What actually makes port 443 reachable from your host is the Compose file:
  ```yaml
  ports:
    - "443:443"
  ```
  which is the equivalent of `docker run -p 443:443` and *that* is what makes dockerd install
  the DNAT rule described in §3.5.
- Its real uses: (a) humans reading the image know which port matters; (b) `docker run -P`
  (capital P) publishes all exposed ports to random high host ports; (c) some tooling and
  legacy `--link` behaviour read it.
- **443** is the IANA-registered port for HTTPS. The subject forbids exposing anything else.

---

```dockerfile
CMD ["nginx", "-g", "daemon off;"]
```

- **`CMD`** — declares the **default process to run when a container starts**. It runs at
  runtime, not build time. Only the **last** `CMD` in a Dockerfile counts. It can be
  overridden by appending a command to `docker run`, or by `command:` in Compose.
- **Exec form `["a","b","c"]`** (JSON array) vs shell form `CMD nginx -g "daemon off;"`.
  This is a real, testable difference:
  - **Exec form**: the binary is `execve()`d directly → **nginx becomes PID 1** and receives
    signals directly. `docker stop` sends `SIGTERM` → nginx shuts down gracefully → clean exit.
  - **Shell form**: Docker runs `/bin/sh -c "nginx -g 'daemon off;'"` → **sh is PID 1**, nginx
    is its child. `sh` does not forward signals → `docker stop` waits 10 s and then `SIGKILL`s
    everything. Always prefer exec form for the main process.
  Note the JSON array requires **double quotes**; single quotes are invalid JSON and Docker
  silently falls back to shell form.
- **`nginx`** — the binary at `/usr/sbin/nginx`. On start it reads `/etc/nginx/nginx.conf`
  (compiled-in default prefix), validates it, opens the listening sockets, then forks
  **worker processes**.
- **`-g "daemon off;"`** — `-g` injects a **global directive** as if it were the first line of
  the config file. `daemon off;` tells NGINX **not to fork into the background and detach**.
- **Why `daemon off;` is mandatory in Docker:** a container lives exactly as long as its PID 1
  lives. If NGINX daemonized, the original process would exit immediately after forking, PID 1
  would return 0, and Docker would consider the container finished → status `Exited (0)`,
  instantly. Keeping it in the foreground is the standard "one container = one foreground
  process" rule. The subject explicitly forbids hacks like `tail -f /dev/null`, `sleep
  infinity`, `command: sh -c "while true"` — `daemon off;` is the **correct** way.
- The `;` inside the string is required: it is NGINX config syntax, not shell syntax.

### Resulting image structure

```
Layer 5 (metadata only) : CMD, EXPOSE            ← no filesystem bytes
Layer 4                 : /etc/nginx/nginx.conf  (COPY)
Layer 3                 : /etc/nginx/ssl/*       (openssl)
Layer 2                 : /usr/sbin/nginx, /etc/nginx/*, openssl bins  (apt)
Layer 1                 : debian:bookworm rootfs (FROM)
```

At runtime a **writable layer** is added on top; anything NGINX writes (e.g.
`/var/log/nginx/access.log`, PID file) lands there and **disappears when the container is
removed** — which is precisely why persistent data (WordPress files, MariaDB data) must live
in **volumes**, not in the container layer.

---

## 5. nginx.conf explained line by line

NGINX config is a tree of **directives** (ending in `;`) and **blocks/contexts** (`{ }`).
Directives are only valid in specific contexts. The top level is the *main* context.

```nginx
user www-data;
```

- **`user`** — main-context directive setting the **unprivileged user (and optionally group)
  that worker processes run as**.
- **`www-data`** — the standard Debian web-server account, created by the `nginx` package.
- Mechanism: NGINX's **master process starts as root** (it must, to `bind()` port 443 — ports
  < 1024 are privileged) then immediately `setuid()`s the **workers** to `www-data`. The
  workers are the ones that touch network input and files, so a bug in them cannot give an
  attacker root. This is **privilege separation**.
- Consequence: `www-data` must have **read permission on `/var/www/html`** (the shared
  WordPress volume). If your WordPress container writes files as a different UID with
  restrictive modes, NGINX will return **403 Forbidden**. Keeping `www-data` on both sides
  (Debian gives it UID 33 in both images) avoids that.
- Warning: NGINX ignores `user` (with a warning) if the master is not root.

---

```nginx
events {
    worker_connections 768;
}
```

- **`events { }`** — mandatory context configuring the **connection processing model**.
  NGINX is **event-driven and asynchronous**: one worker handles thousands of connections in a
  single thread using `epoll` on Linux, instead of one thread/process per connection (Apache
  prefork). That is the reason for its low memory footprint.
- **`worker_connections 768;`** — max **simultaneous connections per worker process**
  (768 is Debian's shipped default). Theoretical max clients ≈
  `worker_processes × worker_connections`. Note each proxied request may consume **two**
  connection slots (one client-side, one to php-fpm). It is also bounded by the
  `RLIMIT_NOFILE` (open file descriptor) limit of the process.
- Related implicit directive: `worker_processes` defaults to `1` here since it is not set;
  in production you would set `auto` (one per CPU core). For Inception, 1 is fine.

---

```nginx
http {
```

- **`http { }`** — the context for everything HTTP-related. Its siblings would be `stream {}`
  (TCP/UDP proxying) and `mail {}`. Directives set here are inherited by all `server {}`
  blocks inside.

```nginx
    include       /etc/nginx/mime.types;
```

- **`include`** — textually inserts another file at this point. Used to keep configs modular.
- **`mime.types`** — a file shipped by the nginx package containing a `types { }` map from
  file extension to MIME type (`css → text/css`, `png → image/png`, `js →
  application/javascript`, …). NGINX uses it to set the **`Content-Type` response header**.
- **Why it matters:** without it, every static file is served as the default type below, and
  the browser refuses to apply your stylesheets (or downloads them instead of rendering). Your
  WordPress site would appear as unstyled raw HTML. This single line is the difference between
  "my site looks broken" and "my site looks fine".

```nginx
    default_type  application/octet-stream;
```

- **`default_type`** — the `Content-Type` used when the extension is unknown/absent.
- **`application/octet-stream`** — "arbitrary binary data". Browsers treat it as a download
  rather than trying to render it. A safe, conservative fallback (rendering unknown content as
  HTML would be an XSS risk).

---

```nginx
    server {
```

- **`server { }`** — defines a **virtual host**: a set of listening sockets + names + rules.
  You can have many; NGINX picks one per request (see below).

```nginx
        listen 443 ssl;
```

- **`listen`** — which address/port this server binds. With no IP, it means `0.0.0.0:443`
  (all interfaces **inside the container's network namespace**).
- **`443`** — the HTTPS port. Combined with the Compose `ports: "443:443"` mapping this is
  what the host reaches.
- **`ssl`** — a **listen parameter** telling NGINX that connections on this socket start with
  a **TLS handshake**, not with plaintext HTTP. Without it, a browser sending
  `ClientHello` would get "400 Bad Request: The plain HTTP request was sent to HTTPS port"
  behaviour (or garbage).
- Note: there is deliberately **no `listen 80;`** anywhere. The subject requires HTTPS-only.
  A plain `http://mery.42.fr` will simply fail to connect — that is correct behaviour here.

```nginx
        server_name mery.42.fr;
```

- **`server_name`** — the **virtual-host name matching** rule. NGINX compares it against the
  `Host:` header (and, for HTTPS, against the **SNI** field sent in the TLS ClientHello, which
  is how the right certificate is chosen *before* the HTTP request even exists).
- **`mery.42.fr`** — must equal: the certificate's `CN`, the URL in the browser, and the
  `/etc/hosts` line on the host (`127.0.0.1 mery.42.fr`) that makes the domain resolve to your
  own machine.
- If no `server_name` matches, NGINX falls back to the **default server** for that
  `listen` socket (the first one declared), which here is this same block — so it works even
  via `https://localhost`, but the certificate name will then mismatch.

---

```nginx
        ssl_protocols TLSv1.2 TLSv1.3;
```

- **`ssl_protocols`** — the whitelist of TLS versions the server will negotiate.
- **`TLSv1.2 TLSv1.3`** — exactly what the subject mandates. Everything older (SSLv2, SSLv3,
  TLSv1.0, TLSv1.1) is **deprecated and vulnerable** (POODLE, BEAST, weak MACs/ciphers) and is
  refused. A client offering only TLS 1.0 gets a handshake failure. This is a line the
  evaluator will explicitly check.

```nginx
        ssl_certificate     /etc/nginx/ssl/inception.crt;
        ssl_certificate_key /etc/nginx/ssl/inception.key;
```

- **`ssl_certificate`** — path to the PEM certificate chain sent to the client during the
  handshake. Must match the `-out` path from the Dockerfile.
- **`ssl_certificate_key`** — path to the PEM private key, used to sign the handshake and
  derive session keys. Must match `-keyout`. It is read by the **master process while still
  root**, before dropping privileges — another reason the key file can (and should) be
  root-owned `0600`.
- If either path is wrong, **NGINX refuses to start** and the container exits immediately.
  `docker logs nginx` will show `cannot load certificate ... No such file or directory`.

---

```nginx
        root /var/www/html;
```

- **`root`** — the **document root**: the directory prefix prepended to the request URI to
  build a filesystem path. Request `/wp-content/style.css` → file
  `/var/www/html/wp-content/style.css`.
- **`/var/www/html`** — this path must be the **mount point of the shared WordPress volume**,
  declared in `docker-compose.yml` for *both* the nginx and the wordpress services:
  ```yaml
  volumes:
    - wordpress-data:/var/www/html
  ```
  **This is the single most important link between the two containers.** NGINX needs the files
  to serve static assets and to compute `$document_root$fastcgi_script_name`; php-fpm needs
  the very same files at the very same absolute path to execute them. If the paths differ,
  php-fpm returns *"Primary script unknown"* and you get **404/502**.

```nginx
        index index.php;
```

- **`index`** — the file to serve when the URI ends in `/` (a directory). Here `index.php`,
  because WordPress is a PHP application. It is used by `try_files $uri/`.

---

```nginx
        location / {
            try_files $uri $uri/ /index.php?$args;
        }
```

- **`location / { }`** — a **prefix location** matching every URI (since every URI starts with
  `/`). It is the lowest-priority match, i.e. the catch-all/fallback.
- **`try_files`** — try each argument in order as a filesystem path; serve the first one that
  exists. The **last** argument is special: it is an internal **redirect/fallback**, not a
  file test.
  - **`$uri`** — the normalized request URI. "Is there a real file at
    `/var/www/html$uri`?" → yes: serve it directly (this is how CSS/JS/images are served by
    NGINX with zero PHP involvement — fast).
  - **`$uri/`** — "is it a directory?" → if yes, use the `index` directive → `index.php`.
  - **`/index.php?$args`** — otherwise, **hand the request to WordPress's front controller**.
    `$args` is the original query string, preserved so `?p=123` etc. still work.
- **Why this line exists:** WordPress uses **pretty permalinks** like
  `/2026/08/hello-world/`. No such directory exists on disk. Without `try_files`, NGINX would
  return **404**. With it, the request is rewritten to `index.php`, WordPress reads
  `$_SERVER['REQUEST_URI']`, looks the post up in **MariaDB**, and renders it. This one line is
  what makes WordPress routing work at all.
- Security bonus: the fallback goes to a fixed script, so a request for `/evil.php` that does
  not exist never reaches php-fpm as an arbitrary path.

---

```nginx
        location ~ \.php$ {
```

- **`location ~ ...`** — the `~` makes it a **case-sensitive regular expression** location.
  Priority rules: exact `=` first, then longest literal prefix, then **regex in declaration
  order**, then the prefix fallback. So a `.php` URI is caught here rather than by `location /`.
- **`\.php$`** — regex: literal dot, `php`, anchored at **end of string** (`$`). The anchor
  matters for security: without it, `/uploads/evil.php.jpg` or path-info tricks could be
  routed to PHP.

```nginx
            fastcgi_split_path_info ^(.+\.php)(/.+)$;
```

- Splits the URI into two capture groups for URIs of the form `/index.php/some/path`:
  - group 1 → `$fastcgi_script_name` = `/index.php` (the actual script to execute)
  - group 2 → `$fastcgi_path_info` = `/some/path` (extra path data for the app)
- Needed so that `SCRIPT_FILENAME` points at a real file even when PATH_INFO is present.

```nginx
            fastcgi_pass wordpress:9000;
```

- **`fastcgi_pass`** — forward this request to a **FastCGI server**, speaking the binary
  **FastCGI protocol** (not HTTP). NGINX cannot execute PHP; it delegates.
- **`wordpress`** — the **service/container name** from `docker-compose.yml`. It is resolved by
  **Docker's embedded DNS at `127.0.0.11`** (injected into the container's
  `/etc/resolv.conf`), which returns the WordPress container's private IP on the shared user
  -defined bridge network. **This automatic name resolution only works on user-defined
  networks**, not on the legacy default bridge — which is why Compose creates one and why the
  subject forbids `network: host` / `--link`.
- **`9000`** — the port php-fpm listens on inside the WordPress container. It must match the
  `listen = 9000` in that container's `www.conf` pool config, and php-fpm must listen on
  `0.0.0.0:9000` (or `9000`), **not** on `127.0.0.1:9000` — otherwise it is unreachable from
  another container's network namespace.
- **Important startup detail:** for a literal (non-variable) upstream name, NGINX resolves it
  **once, when the configuration is loaded**. If the `wordpress` container is not up yet, NGINX
  can fail to start with `host not found in upstream "wordpress"`. Mitigations: `depends_on`,
  `restart: always` (so it retries), or a `resolver 127.0.0.11 valid=30s;` + variable upstream.
- Note **port 9000 is never published to the host** — it is only reachable inside the Docker
  network. That is the required architecture.

```nginx
            fastcgi_index index.php;
```

- Which script to append when the FastCGI request URI ends with `/`. Mostly redundant here
  given `try_files`, but harmless and conventional.

```nginx
            include fastcgi_params;
```

- Includes `/etc/nginx/fastcgi_params`, shipped by the package: a long list of
  `fastcgi_param` lines that build the CGI environment php-fpm expects —
  `QUERY_STRING`, `REQUEST_METHOD`, `CONTENT_TYPE`, `CONTENT_LENGTH`, `SCRIPT_NAME`,
  `REQUEST_URI`, `DOCUMENT_ROOT`, `SERVER_PROTOCOL`, `REMOTE_ADDR`, `HTTPS`, etc.
  These become `$_SERVER[...]` inside PHP.
- Note this file deliberately does **not** define `SCRIPT_FILENAME` — hence the next line.

```nginx
            fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
```

- **The single most important FastCGI parameter.** It tells php-fpm the **absolute path of the
  PHP file to execute**.
- **`$document_root`** — expands to `root`, i.e. `/var/www/html`.
- **`$fastcgi_script_name`** — the script portion of the URI, e.g. `/index.php`.
- Result: `/var/www/html/index.php`. php-fpm opens **that exact path in its own filesystem** —
  which is why the shared volume must be mounted at the same path in both containers. Get this
  wrong and php-fpm answers **"Primary script unknown"** → NGINX turns it into a 404/502.

```nginx
            fastcgi_param PATH_INFO $fastcgi_path_info;
```

- Passes the second capture group from `fastcgi_split_path_info` as the CGI `PATH_INFO`
  variable, available in PHP as `$_SERVER['PATH_INFO']`. Some WordPress permalink styles and
  plugins rely on it.

```nginx
        }
    }
}
```

Closing `location`, `server`, `http`.

---

## 6. How NGINX relates to the other containers

```
                     HOST MACHINE
   browser ──https://mery.42.fr──► 127.0.0.1:443
                                     │ (iptables DNAT, from ports: "443:443")
   ┌─────────────────────────────────┼──────────────────────────────────────┐
   │            docker user-defined bridge network (e.g. 172.18.0.0/16)     │
   │   embedded DNS 127.0.0.11 resolves service names → container IPs       │
   │                                 ▼                                      │
   │   ┌────────────┐  fastcgi   ┌──────────────┐   mysql    ┌───────────┐  │
   │   │   nginx    │──:9000────►│  wordpress   │──:3306────►│  mariadb  │  │
   │   │  TLS, 443  │            │   php-fpm    │            │           │  │
   │   └─────┬──────┘            └──────┬───────┘            └─────┬─────┘  │
   │         │  read-only-ish           │ read+write               │        │
   │         └────► volume: wordpress-data (/var/www/html) ◄───────┘        │
   │                                              volume: mariadb-data      │
   └────────────────────────────────────────────────────────────────────────┘
```

**Relationship with the WordPress (php-fpm) container**

1. **Shared volume** `wordpress-data` mounted at `/var/www/html` in **both**. WordPress's
   entrypoint downloads/installs WordPress there; NGINX reads it. Same path on both sides is
   mandatory because `SCRIPT_FILENAME` is a path string that both must interpret identically.
2. **Network call** on `wordpress:9000` over FastCGI. NGINX handles TLS + static files;
   php-fpm handles only PHP execution. This is the "one service per container" rule the
   subject enforces.
3. **Startup order**: `depends_on: [wordpress]` in Compose. Be aware `depends_on` only waits
   for the container to be *started*, not *ready* — hence `restart: always` (or a healthcheck)
   so NGINX retries if php-fpm is not yet listening.

**Relationship with the MariaDB container**

- **NGINX never talks to MariaDB.** There is no direct link at all. NGINX does not know it
  exists. The chain is `nginx → wordpress → mariadb:3306`. WordPress's `wp-config.php` holds
  `DB_HOST=mariadb`, credentials injected from the `.env`/secrets.
- MariaDB publishes **no port to the host** and lives only on the internal network. Its data
  lives in the `mariadb-data` volume so it survives `docker compose down`.

**What NGINX gives the whole stack**

- The only attack surface is one TLS-protected port.
- Static assets never touch PHP → far fewer php-fpm workers needed.
- Internal traffic is plaintext but confined to the private bridge network.

---

## 7. End-to-end request flow

Take `https://mery.42.fr/about-us/`:

1. **DNS**: the host's `/etc/hosts` maps `mery.42.fr → 127.0.0.1`.
2. **TCP** to `127.0.0.1:443`; the kernel's iptables DNAT rewrites the destination to the
   nginx container's IP:443; the packet crosses the bridge and the veth into the container's
   network namespace.
3. **TLS handshake**: browser sends ClientHello with SNI `mery.42.fr` and its supported
   versions. NGINX matches `server_name`, checks `ssl_protocols` (must be 1.2 or 1.3), sends
   `inception.crt`, proves possession of `inception.key`, session keys derived. Browser warns
   about the self-signed issuer; you accept.
4. **HTTP request** `GET /about-us/` arrives decrypted.
5. **Location matching**: `/about-us/` does not match `\.php$`, so `location /` handles it.
6. **`try_files`**: `/var/www/html/about-us` — no. `/var/www/html/about-us/` — no.
   → internal rewrite to `/index.php`.
7. The rewritten URI now **re-enters location matching** and hits `location ~ \.php$`.
8. **FastCGI**: NGINX builds the parameter set (`SCRIPT_FILENAME=/var/www/html/index.php`,
   `REQUEST_URI=/about-us/`, …), resolves `wordpress` via 127.0.0.11, opens a TCP connection to
   `172.18.0.X:9000`, and sends a FastCGI record stream.
9. **php-fpm** master hands the request to a worker; the worker opens
   `/var/www/html/index.php` **from the shared volume**, executes WordPress.
10. WordPress reads `wp-config.php`, connects to `mariadb:3306`, runs `SELECT`s to find the
    page, renders HTML.
11. php-fpm streams the response body + headers back over FastCGI.
12. NGINX converts it into an HTTP response, encrypts it with the TLS session keys, sends it
    back through the same path.
13. The browser then requests `/wp-content/themes/.../style.css` — this time `try_files` finds
    a **real file**, and NGINX serves it directly from the volume with the right
    `Content-Type` from `mime.types`. **PHP is never invoked.**

---

## 8. Common pitfalls and evaluation questions

**Pitfalls**

| Symptom | Cause |
|---|---|
| Container exits immediately, `Exited (0)` | Missing `daemon off;` — nginx daemonized, PID 1 returned. |
| `host not found in upstream "wordpress"` | NGINX started before the wordpress container; add `depends_on` + `restart: always`. |
| `502 Bad Gateway` | php-fpm not listening, or listening on `127.0.0.1:9000` instead of `9000`/`0.0.0.0:9000`. |
| `File not found` / *Primary script unknown* | `SCRIPT_FILENAME` path does not exist inside the **wordpress** container → volume not shared, or mounted at a different path. |
| `403 Forbidden` | `www-data` cannot read `/var/www/html`; permission/ownership mismatch on the volume. |
| Site renders with no CSS | `include mime.types;` missing. |
| 404 on every post but homepage works | `try_files ... /index.php?$args;` missing. |
| `cannot load certificate` and instant exit | Cert/key paths in nginx.conf ≠ paths in the Dockerfile's openssl command. |
| Build hangs forever | Missing `-y` on apt-get, or missing `-subj` on openssl. |

**Likely defense questions**

- *Why `daemon off;` and not `tail -f /dev/null`?* → A container's lifetime is its PID 1;
  the correct solution is to keep the real service in the foreground, not to fake liveness
  with a dummy process (explicitly forbidden by the subject).
- *Difference between `EXPOSE` and `ports:`?* → `EXPOSE` is metadata only; `ports:` creates
  the actual host DNAT mapping.
- *Why is `rm -rf /var/lib/apt/lists/*` in the same `RUN`?* → Layers are additive; deleting in
  a later layer does not shrink the image.
- *How does `wordpress` resolve to an IP?* → Docker's embedded DNS server at 127.0.0.11 on a
  user-defined bridge network.
- *Why is the certificate self-signed and why does the browser complain?* → No CA in the chain
  of trust; issuer == subject.
- *What is the difference between a container and a VM?* → Containers share the host kernel and
  are isolated by namespaces + cgroups; a VM runs its own kernel on virtualized hardware.
- *Why one service per container?* → Independent lifecycle, scaling, restart policy, and a
  smaller failure/attack surface; it is also a hard requirement of the subject.
