# INCEPTION — The Deep, Crazy, No-BS Guide
### 42 Network — Docker Infrastructure Project (3-Day Survival Edition)

> Goal of this document: after reading it once, you should be able to (1) explain **why** every line in your Dockerfiles/configs exists, (2) explain it at the **kernel level** when a evaluator pushes you, and (3) rebuild the whole thing from a blank VM in under an hour.

---

## 0. TABLE OF CONTENTS

1. What Inception actually asks you to build
1.2. Absolute basics (OS, process, server, HTTP/HTTPS, package manager) — start here if needed
1.5. What is a container — the full picture (definition, purpose, C-level proof)
2. Docker — simple definition → low-level definition (with C)
3. Containers vs VMs (the classic soutenance question)
4. Namespaces (the isolation mechanism) — with C syscalls
5. Cgroups (the resource limiter) — with C-level detail
6. Union filesystems / OverlayFS — how the image layers actually work
7. Docker networking — bridge networks, veth pairs, DNS
8. Docker Compose — what it does under the hood
9. Your project architecture (the 3 mandatory containers)
10. Container 1: NGINX (TLS entrypoint)
11. Container 2: WordPress + php-fpm
12. Container 3: MariaDB
13. Volumes — bind mounts, why WP + DB data must persist
14. Secrets & environment variables — the 42 rules
15. The Makefile
16. PID 1 problem — why every entrypoint needs `exec`
17. Healthchecks & container startup ordering
18. Bonus services (optional, if you have time)
19. The 3-Day Plan (hour by hour)
20. Soutenance Q&A bank (the exact questions you'll get)
21. Debugging cheat sheet
22. Full evaluation presentation script (requirement → concept → line-by-line)
23. Complete file reference — every file, fully written, copy-paste ready

---

## 1. WHAT INCEPTION ACTUALLY ASKS YOU TO BUILD

**Simple definition:** You must build a small, self-hosted infrastructure using **Docker** where:

- Everything runs inside **Virtual Machine → Docker → Containers** (you do this inside the school's VM, since you don't have root on the physical machine).
- You write your **own Dockerfiles** (no ready-made images from Docker Hub except the base OS image, e.g. `debian:bullseye` or `alpine`).
- You use **docker-compose** to orchestrate everything.
- Each container runs **one service**, in its own dedicated container, each built from a **penultimate stable version** of its base image (e.g. `debian:bullseye`, not `debian:latest`).
- **Mandatory containers:**
  1. **NGINX** with **TLSv1.2 or TLSv1.3 only** — this is the only entry point into your infrastructure (port 443).
  2. **WordPress + php-fpm** (no nginx bundled inside — php-fpm only, no built-in webserver).
  3. **MariaDB** (not MySQL) — the database for WordPress.
- **Volumes:** two required:
  - One for the WordPress database (MariaDB data).
  - One for the WordPress website files.
- **Network:** a custom docker-network connecting the containers (no `--link`, that's deprecated/forbidden).
- Containers **must restart automatically** on crash (`restart: always` or `restart: on-failure`).
- **No `latest` tags**, no hardcoded passwords in Dockerfiles, no `network: host`, no infinite loops (`tail -f`, `sleep infinity`) as a hack to keep containers alive — the container's main process must legitimately be the service.

**The deep "why":** 42 is testing whether you understand **container orchestration as a systems concept**, not just "copy-paste a docker-compose from GitHub." The subject is deliberately strict (no `latest`, no `network: host`, one process per container) to force you to understand *isolation*, *reproducibility*, and *service boundaries* — the actual engineering reasons Docker exists in production.


## 1.2 ABSOLUTE BASICS — read this if any of Section 1.5 feels unfamiliar

If you're 100% comfortable with "what is a Linux process", "what is a server", "what is HTTP/HTTPS", "what is a package manager" — skip to 1.5. Otherwise, read this first. Nothing below assumes prior knowledge.

**What is an operating system (OS)?**
Software that manages a computer's hardware (CPU, RAM, disk, network card) and lets programs use it safely without stepping on each other. Linux is an OS **kernel** — the core program that talks directly to hardware. "Debian", "Ubuntu" etc. are **distributions**: the Linux kernel + a set of tools + a package manager, packaged together.

**What is a process?**
A running instance of a program. When you type `nginx` in a terminal, the kernel loads the nginx program into memory, gives it a unique **PID** (Process ID), and starts executing its instructions. Every process the kernel knows about is tracked internally as a `task_struct` (a C struct in the kernel source). "Killing" a process means the kernel sends it a signal (e.g. `SIGKILL`) telling it to stop.

**What is a server (in the software sense)?**
Any program that sits idle, listening on a network **port**, waiting for other programs ("clients") to connect and send it requests, then responds. NGINX is an HTTP server: it listens on port 80/443 and responds to web requests. MariaDB is a database server: it listens on port 3306 and responds to SQL queries.

**What is a port?**
A number (0–65535) that identifies a specific "door" on a machine's network address for a specific service. One machine can run many servers simultaneously as long as each listens on a different port (e.g. NGINX on 443, MariaDB on 3306).

**What is HTTP / HTTPS?**
HTTP (HyperText Transfer Protocol) is the plain-text protocol web browsers and servers use to exchange requests ("give me this page") and responses ("here's the HTML"). HTTPS is HTTP wrapped inside **TLS encryption**, so a third party intercepting the traffic can't read or tamper with it. This is why NGINX needs an SSL certificate — it's the cryptographic identity used to set up that encrypted channel (see Section 10 for TLS details).

**What is a package manager?**
A tool that installs/removes/updates software and its dependencies automatically, from a trusted repository, instead of you manually downloading and compiling source code. Debian/Ubuntu use `apt`/`apt-get`. `apt-get install nginx` downloads the nginx binary and everything it depends on, and puts the files in the right system locations.

**What is a shell script (`.sh` file)?**
A text file containing a sequence of terminal commands, executed top to bottom by a shell interpreter (`bash`, `sh`). The first line, `#!/bin/bash` (called a **shebang**), tells the kernel which interpreter to run the file with when it's executed directly.

**What is an environment variable?**
A named value (`KEY=value`) available to a process and any processes it starts, used to pass configuration without hardcoding it into files. `$DB_PASSWORD` inside a script reads the value of the `DB_PASSWORD` environment variable at that moment.

**What is a config file?**
A text file a program reads at startup to change its behavior without changing its code — e.g. `nginx.conf` tells nginx which port to listen on, where to find your website files, how to route requests.

With this vocabulary, everything from Section 1.5 onward should read as combinations of these basic ideas — nothing past this point requires anything beyond what's defined above.

---

## 1.5 WHAT IS A CONTAINER — THE FULL PICTURE (read this before anything else)

This is the single most important concept in the whole project. Every evaluator will ask "what is a container?" in the first two minutes. Answer it in **layers**, from casual to hardcore, and you'll dominate the rest of the soutenance.

### Layer 1 — Casual definition (say this first, in one breath)
A container is **a running program that has been convinced it's alone on its own computer**, while actually sharing the same physical machine and the same kernel as everything else running on that host.

### Layer 2 — What a container is FOR (the "why", never skip this)
Before Docker, if you wanted to deploy an app reliably, you had two bad options:
- **Install it directly on the server** → "works on my machine" hell: different library versions, different OS, dependency conflicts between two apps on the same server.
- **Run it in a full VM per app** → correct isolation, but each VM needs its own kernel, its own boot, GBs of RAM/disk just for overhead — wasteful and slow to start.

A container solves this by packaging **the app + all its exact dependencies** (specific PHP version, specific libraries, specific config) into one portable unit, and isolating it from other apps on the same host **without duplicating the kernel**. Purpose = **reproducibility** (runs identically everywhere) + **isolation** (apps don't interfere with each other) + **efficiency** (no wasted overhead of a full OS per app).

For Inception specifically: this is *why* the subject forces one service per container. NGINX's dependencies (nginx, openssl) never mix with WordPress's dependencies (php-fpm, php extensions), which never mix with MariaDB's dependencies (mariadb-server). Each container is a clean, disposable, reproducible box for exactly one job.

### Layer 3 — What a container IS, technically
**A container is not a real, separate "thing" that exists in the kernel.** There is no `struct container` anywhere in Linux source code. A container is a **label we give to a regular process** once the kernel has been told to isolate it using a specific combination of features:

1. It was started with `clone()` (or `unshare()`) using **namespace flags** → so it has its own restricted *view* of PIDs, network interfaces, mounts, hostname, users (see Section 4).
2. It was placed into a **cgroup** → so its resource usage (CPU, RAM, I/O) is *limited and accounted for* by the kernel (see Section 5).
3. Its root filesystem `/` was changed via `pivot_root()` to point at a **union-mounted stack of image layers** (OverlayFS) → so it sees its own isolated filesystem, built from your Dockerfile instructions (see Section 6).
4. It usually has its own **veth network interface** attached to a bridge, giving it a private IP (see Section 7).

If you strip away namespaces, cgroups, and the filesystem root swap — **it's just `nginx` running as a normal process on Linux.** That's the whole trick: Docker doesn't invent a new execution model, it just combines four *already-existing* kernel features (`clone()` flags, cgroups, `pivot_root`/`chroot`, and virtual networking) that had all individually existed in Linux for years before Docker packaged them together nicely in 2013.

### Layer 4 — "What is a container as code" — proof, not analogy
You can literally see a process's namespaces from the host, because they're exposed as files:

```bash
# Find nginx's PID inside your container, then from the HOST:
ls -la /proc/<PID>/ns/
# pid   -> pid:[4026532345]
# net   -> net:[4026532346]
# mnt   -> mnt:[4026532347]
# uts   -> uts:[4026532348]
# ipc   -> ipc:[4026532349]
# user  -> user:[4026532350]
```
Each of these is a symlink to an inode representing a namespace instance. Two processes sharing the same namespace inode number are in the same namespace — this is *literally* how the kernel tracks isolation: it's just inode-tagged grouping, nothing exotic.

Minimal C proof that "containerizing" is just calling `clone()` with the right flags, then `execve()`-ing your real program (this is conceptually what `runc` does, stripped to the essentials):

```c
#define _GNU_SOURCE
#include <sched.h>
#include <unistd.h>
#include <sys/wait.h>
#include <stdio.h>

#define STACK_SIZE (1024*1024)
static char stack[STACK_SIZE];

int run_container(void *arg) {
    sethostname("my-container", 12);      // isolated hostname (UTS namespace)
    chroot("/path/to/rootfs");             // swap the visible filesystem root
    chdir("/");
    execlp("nginx", "nginx", "-g", "daemon off;", NULL); // replace this process with nginx
    return 1; // only reached if execlp fails
}

int main(void) {
    int flags = CLONE_NEWPID | CLONE_NEWNET | CLONE_NEWNS |
                CLONE_NEWUTS | CLONE_NEWIPC | SIGCHLD;
    pid_t pid = clone(run_container, stack + STACK_SIZE, flags, NULL);
    waitpid(pid, NULL, 0);
    return 0;
}
```
Run this as root (with a proper rootfs prepared) and you have, in ~20 lines, the conceptual core of what `docker run nginx` does. Everything else Docker adds on top (image layer management, networking automation, the CLI, the daemon, volume handling) is **tooling and convenience around this exact core mechanism.**

### Layer 5 — One-liner to say out loud in the soutenance
> "A container is a normal Linux process, isolated from the rest of the system using kernel namespaces for what it can see, cgroups for what resources it can use, and a union-mounted filesystem for its own root — all created by `clone()`/`unshare()` and `pivot_root()` under the hood. There's no separate container kernel object; 'container' is just the name we give this combination of already-existing Linux features."

---

## 2. DOCKER — SIMPLE → LOW-LEVEL

### 2.1 Simple definition
Docker is a tool that packages an application **with everything it needs to run** (code, runtime, libraries, config) into a **container** — a lightweight, isolated unit that runs consistently on any machine with a Docker engine.

### 2.2 The lie you were told in school
"Docker containers are lightweight VMs." **False.** A container is **not a virtual machine**. There is no hypervisor, no virtual hardware, no separate kernel. A container is just **a normal Linux process** that the kernel tricks into believing it has:
- its own filesystem,
- its own process tree,
- its own network stack,
- its own hostname,
- limited CPU/RAM.

All containers on a host **share the same Linux kernel**. Docker itself doesn't do the isolation — **the Linux kernel does**, through two mechanisms: **namespaces** (isolation of *what you can see*) and **cgroups** (limitation of *what you can use*). Docker (via `containerd` and `runc`) is just an orchestrator that calls the right kernel syscalls to set this up.

### 2.3 What actually happens when you run `docker run`
1. Docker CLI talks to the **Docker daemon** (`dockerd`) over a Unix socket (`/var/run/docker.sock`).
2. `dockerd` asks `containerd` (a separate daemon, manages container lifecycle) to create the container.
3. `containerd` invokes `runc` (a low-level CLI tool implementing the OCI runtime spec).
4. `runc` calls the kernel directly via syscalls: `clone()` (with namespace flags), `pivot_root()` or `chroot()`, sets up cgroups via `cgroupfs`/`cgroupfs v2`, sets up networking (creates a `veth` pair), then finally `execve()`s your process (e.g. `nginx`) as **PID 1** inside the new namespace.
5. From that point, `nginx` believes it's the only process alive on a fresh machine.

**This is the one-sentence answer every evaluator wants to hear:**
> "A container is just a regular Linux process launched with `clone()` using namespace flags, confined by cgroups, and chrooted into a new root filesystem built from union-mounted image layers."


## 3. CONTAINERS VS VMs (classic question — answer this perfectly)

| | Virtual Machine | Container |
|---|---|---|
| Isolation unit | Hardware (via hypervisor: KVM, VirtualBox) | Kernel structures (namespaces + cgroups) |
| Kernel | Each VM has its **own kernel** | All containers **share the host kernel** |
| Boot time | Seconds to minutes (boots a full OS) | Milliseconds (just starts a process) |
| Size | GBs (full OS image) | MBs (just app + deps) |
| Overhead | High (emulated/virtualized hardware) | Near-zero (native process) |
| Security boundary | Very strong (hardware-enforced) | Weaker (shared kernel = larger attack surface) |

**Why this matters for Inception:** since you're running Docker *inside* a VM at 42, you actually have **two layers**: the VM gives you hardware isolation from the host, and Docker gives you process-level isolation for each service inside that VM. This is a very common real-world pattern (e.g. AWS EC2 instance running Docker containers).

---

## 4. NAMESPACES — the "what you can see" isolation

**Simple definition:** A namespace wraps a global system resource in an abstraction that makes it appear to processes within the namespace that they have their own isolated instance of that resource.

**Low-level:** Namespaces are created via the `clone()` syscall (or later `unshare()` / `setns()`) with specific flags. Each namespace type isolates a different kernel resource:

| Namespace | Flag | Isolates |
|---|---|---|
| PID | `CLONE_NEWPID` | Process IDs — container's first process becomes PID 1 inside |
| NET | `CLONE_NEWNET` | Network interfaces, routing tables, ports |
| MNT | `CLONE_NEWNS` | Mount points (filesystem view) |
| UTS | `CLONE_NEWUTS` | Hostname, domain name |
| IPC | `CLONE_NEWIPC` | System V IPC, message queues, semaphores |
| USER | `CLONE_NEWUSER` | UID/GID mapping (root inside ≠ root outside) |
| CGROUP | `CLONE_NEWCGROUP` | Cgroup root directory view |

### C-level example: creating a PID namespace manually
```c
#define _GNU_SOURCE
#include <sched.h>
#include <sys/wait.h>
#include <unistd.h>
#include <stdio.h>

#define STACK_SIZE (1024 * 1024)
static char child_stack[STACK_SIZE];

int child_func(void *arg) {
    printf("Inside new namespace, my PID is: %d\n", getpid()); // prints 1
    execlp("/bin/bash", "bash", NULL);
    return 0;
}

int main(void) {
    pid_t pid = clone(child_func, child_stack + STACK_SIZE,
                       CLONE_NEWPID | CLONE_NEWNS | CLONE_NEWUTS | SIGCHLD, NULL);
    waitpid(pid, NULL, 0);
    return 0;
}
```
Run this as root and `getpid()` inside `child_func` prints `1`. This is *exactly* what `runc` does under the hood (with many more flags) when Docker starts your `nginx` container — that's why `ps aux` **inside** a container shows `nginx` as PID 1.

**Key insight for the soutenance:** PID namespaces are **nested and one-directional**. The host can see all container PIDs (with different numbers) via `/proc`, but a container cannot see host or sibling-container PIDs. This is why processes look isolated but the kernel still fully manages/schedules them as normal processes.

---

## 5. CGROUPS — the "what you can use" limiter

**Simple definition:** Control Groups (cgroups) limit, account for, and isolate resource usage (CPU, memory, disk I/O, network) of a group of processes.

**Low-level:** Cgroups are implemented as a **virtual filesystem**, mounted at `/sys/fs/cgroup`. Each cgroup is literally a directory; putting a PID into `cgroup.procs` of that directory attaches it (and it inherits limits from files like `memory.max`, `cpu.max`).

### Example — limiting memory manually in C (what dockerd does for you)
```c
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(void) {
    // Create a cgroup (v2) directory
    system("mkdir -p /sys/fs/cgroup/mygroup");

    // Limit to 100MB of memory
    FILE *f = fopen("/sys/fs/cgroup/mygroup/memory.max", "w");
    fprintf(f, "104857600"); // 100 MB in bytes
    fclose(f);

    // Add current process to the cgroup
    f = fopen("/sys/fs/cgroup/mygroup/cgroup.procs", "w");
    fprintf(f, "%d", getpid());
    fclose(f);

    // From here on, this process (and any children) is capped at 100MB RAM.
    // If it tries to exceed it, the OOM killer inside the cgroup kills it.
    return 0;
}
```
When you set `mem_limit` or `cpus` in `docker-compose.yml`, Docker just writes these same cgroup files for you.

**Difference to memorize:** *Namespaces = what you can SEE. Cgroups = what you can USE.* A container has both applied simultaneously — that combo is the whole trick.


## 6. UNION FILESYSTEMS / OVERLAYFS — how images actually work

**Simple definition:** A Docker image is made of **read-only layers** stacked on top of each other. When you run a container, Docker adds one **thin writable layer** on top. This whole stack is presented to the process as a single, normal-looking filesystem.

**Low-level:** Docker's default storage driver on Linux is **OverlayFS**, a union mount filesystem built into the kernel. It combines multiple directories (`lowerdir` = read-only image layers, `upperdir` = writable container layer, `workdir` = internal bookkeeping) into one `merged` mount point using the `mount()` syscall with `-t overlay`.

```
mount -t overlay overlay -o lowerdir=/layer1:/layer2,upperdir=/container-rw,workdir=/work /merged
```

- **Reads:** the kernel searches top-down through the layers (upperdir first, then lowerdir stack) and returns the first match found.
- **Writes:** OverlayFS uses **copy-on-write (COW)**. If a container modifies a file that lives in a read-only lower layer, the kernel first copies that file up into `upperdir`, then applies the write there. The original image layer is never touched — that's why the same image can be shared across 100 running containers safely, and why `docker commit` / `docker diff` only need to look at the writable layer.

**Why this matters for your `Dockerfile`:** every `RUN`, `COPY`, `ADD` instruction creates a **new image layer**. This is why the subject penalizes bad Dockerfile practice — e.g. `apt-get update && apt-get install -y X` **must be in the same RUN line**, otherwise Docker caches the `update` layer, and a rebuild days later installs stale/broken package lists (a very common eval bug).

---

## 7. DOCKER NETWORKING — bridge networks, veth pairs, embedded DNS

**Simple definition:** `docker-compose` creates a private virtual network so your containers can talk to each other by **service name** (e.g. `mariadb`, `wordpress`) instead of IP addresses, while staying isolated from the host's other traffic.

**Low-level:**
1. Docker creates a **Linux bridge** (a virtual switch) on the host, e.g. `br-xxxxx`, via `ip link add name br0 type bridge`.
2. For every container attached to that network, Docker creates a **`veth` pair** — two virtual Ethernet interfaces that act like a virtual cable. One end (`eth0`) is placed **inside** the container's network namespace; the other end is attached to the bridge on the host side.
3. The bridge acts as a Layer-2 switch: any packet from one container's `eth0` hits the bridge, and the bridge forwards it to the right destination `veth` end based on the container's virtual MAC/IP.
4. Docker also runs a lightweight **embedded DNS server** at `127.0.0.11` inside each container's network namespace. When your WordPress container tries to connect to `mariadb`, its resolver (configured via `/etc/resolv.conf`) queries `127.0.0.11`, which resolves `mariadb` → the container's internal IP on that bridge network. This is the mechanism that replaces the deprecated `--link` flag.
5. For the outside world to reach your NGINX container, `docker-compose.yml`'s `ports: "443:443"` sets up an **iptables DNAT rule** that forwards traffic hitting the host's port 443 to the container's veth IP:443.

**Why the subject bans `network: host`:** using host networking skips all of this — the container shares the host's network namespace directly, defeating the entire point of network isolation (any port collision, no isolation, security risk). 42 wants you to demonstrate you understand and use the *real* Docker networking model, not shortcut around it.


## 8. DOCKER COMPOSE — what it does under the hood

**Simple definition:** `docker-compose.yml` is a declarative file describing a multi-container application: which images to build, how they're networked, what volumes they mount, in what order they start.

**Low-level:** `docker-compose` is just a client that translates your YAML into a sequence of Docker Engine API calls — it's not magic, it does exactly what you'd do manually with `docker build`, `docker network create`, `docker volume create`, and `docker run`, just orchestrated together and kept idempotent (re-running `up` won't recreate unchanged containers).

Key directives you must master and be able to explain line-by-line:
- `build: context / dockerfile` — where to find your custom Dockerfile.
- `image:` — the tag you give your built image (must follow the naming the subject demands, often `login/service`).
- `container_name:` — fixed name instead of a random one.
- `networks:` — attaches the container to your custom bridge network.
- `volumes:` — bind-mounts host directories/named volumes into the container.
- `env_file:` / `environment:` — injects variables (should point to your `.env`, not hardcoded).
- `restart: always` — tells the Docker daemon to always restart this container if it stops, using an internal restart-policy state machine watched by `dockerd`.
- `depends_on:` — controls **start order only** (not "wait until ready" — a huge trap; MariaDB container can be "started" but not yet accepting connections when WordPress tries to connect — this is why proper entrypoint scripts with wait-loops or healthchecks matter).

---

## 9. YOUR PROJECT ARCHITECTURE

```
                          Internet (HTTPS :443)
                                  │
                        ┌─────────▼─────────┐
                        │   NGINX container  │   <- only exposed port
                        │  (TLS termination)  │
                        └─────────┬─────────┘
                                  │ fastcgi_pass :9000
                        ┌─────────▼─────────┐
                        │ WordPress + php-fpm │
                        │   (no webserver!)    │
                        └─────────┬─────────┘
                                  │ mysqli :3306
                        ┌─────────▼─────────┐
                        │  MariaDB container  │
                        └──────────────────────┘

Volumes:
  wp_data      -> /var/www/html   (shared between wordpress & nginx-adjacent needs)
  db_data      -> /var/lib/mysql

Network:
  inception_net (custom bridge, internal DNS resolves service names)
```

All three containers sit on one custom bridge network. Only NGINX's port 443 is published to the host — WordPress and MariaDB are **not** reachable from outside directly; they only talk to each other over the internal network. This mirrors real production architecture: a reverse proxy/TLS-terminator is the only public surface.


## 10. CONTAINER 1 — NGINX (TLS entrypoint)

**Role:** the *only* container exposed to the outside world. Terminates TLS, and forwards PHP requests to php-fpm via **FastCGI** over the internal network.

**Base image:** something like `debian:bullseye` (never `nginx:latest` — you must build nginx yourself, installing the `nginx` package inside your own Dockerfile).

**Dockerfile skeleton (annotated):**
```dockerfile
FROM debian:bullseye

RUN apt-get update && apt-get install -y nginx openssl && rm -rf /var/lib/apt/lists/*
# apt-get update + install in ONE RUN: avoids stale layer cache (see OverlayFS section)
# rm -rf apt lists: shrinks image size (deletes package index cache)

RUN mkdir -p /etc/nginx/ssl && \
    openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout /etc/nginx/ssl/inception.key \
    -out /etc/nginx/ssl/inception.crt \
    -subj "/C=MA/ST=Casablanca/L=Casa/O=42/CN=login.42.fr"
# Self-signed cert: fine for the project, evaluator expects this, not a CA-signed cert

COPY conf/nginx.conf /etc/nginx/nginx.conf

EXPOSE 443

CMD ["nginx", "-g", "daemon off;"]
# CRITICAL: "daemon off" forces nginx to run in the FOREGROUND as PID 1.
# By default nginx daemonizes (forks and exits) — if you don't disable that,
# Docker thinks your container's main process died immediately and kills it.
```

**nginx.conf key block:**
```nginx
server {
    listen 443 ssl;
    server_name login.42.fr;

    ssl_protocols TLSv1.2 TLSv1.3;   # subject requires exactly this
    ssl_certificate     /etc/nginx/ssl/inception.crt;
    ssl_certificate_key /etc/nginx/ssl/inception.key;

    root /var/www/html;
    index index.php;

    location ~ \.php$ {
        fastcgi_pass wordpress:9000;      # "wordpress" resolved via embedded DNS
        fastcgi_index index.php;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        include fastcgi_params;
    }
}
```

**Deep concept — why NGINX + php-fpm instead of Apache/mod_php:** NGINX is event-driven (single-threaded, non-blocking I/O via `epoll`), extremely efficient at serving static files and proxying, but has **no built-in ability to execute PHP**. `php-fpm` (FastCGI Process Manager) is a separate process pool that executes PHP scripts and speaks the **FastCGI protocol** — a binary protocol over a TCP or Unix socket that lets a webserver hand off dynamic requests to an external interpreter. This separation of concerns (webserver ≠ interpreter) is exactly why the subject forces you to split them into two containers: **one process, one responsibility, one container**.

---

## 11. CONTAINER 2 — WORDPRESS + PHP-FPM

**Role:** runs WordPress's PHP code, executed by `php-fpm`, listening on port 9000, with **no built-in webserver** (that's NGINX's job).

**Dockerfile skeleton (annotated):**
```dockerfile
FROM debian:bullseye

RUN apt-get update && apt-get install -y php-fpm php-mysqli php-curl php-gd \
    php-mbstring php-xml php-zip curl wget mariadb-client && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /var/www/html

RUN curl -O https://wordpress.org/latest.tar.gz && \
    tar -xzf latest.tar.gz --strip-components=1 && \
    rm latest.tar.gz
# Downloads WP core files directly into /var/www/html

COPY conf/www.conf /etc/php/7.4/fpm/pool.d/www.conf
COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 9000
ENTRYPOINT ["/entrypoint.sh"]
```

**`www.conf` — critical change:**
```ini
listen = 0.0.0.0:9000
; DEFAULT is "listen = /run/php/php-fpm.sock" (Unix socket, host-only).
; You MUST change it to a TCP socket bound to all interfaces, because
; NGINX is in a DIFFERENT container/network-namespace and cannot reach
; a Unix socket living inside WordPress's filesystem namespace.
```

**`entrypoint.sh` (this is where most students lose points if done wrong):**
```bash
#!/bin/bash
set -e

# 1. Wait for MariaDB to actually be ready to accept connections
#    (depends_on only guarantees the container STARTED, not that mysqld
#    finished initializing — a classic race condition)
until mysqladmin ping -h mariadb -u root -p"$DB_ROOT_PASSWORD" --silent; do
    echo "Waiting for MariaDB..."
    sleep 2
done

# 2. Configure WordPress (wp-config.php) using env vars from .env / Docker secrets
if [ ! -f wp-config.php ]; then
    cp wp-config-sample.php wp-config.php
    sed -i "s/database_name_here/$DB_NAME/" wp-config.php
    sed -i "s/username_here/$DB_USER/" wp-config.php
    sed -i "s/password_here/$DB_PASSWORD/" wp-config.php
    sed -i "s/localhost/mariadb/" wp-config.php
fi

# 3. Fix permissions for www-data (php-fpm's execution user)
chown -R www-data:www-data /var/www/html

# 4. exec is MANDATORY here (see PID 1 section) — replaces the shell
#    process with php-fpm, so signals (SIGTERM on `docker stop`) reach
#    php-fpm directly instead of being swallowed by the bash wrapper.
exec php-fpm7.4 -F
# -F = run in foreground (same daemon-off idea as nginx)
```


## 12. CONTAINER 3 — MARIADB

**Role:** the relational database backing WordPress. Must be **MariaDB**, not MySQL (MariaDB is a community fork of MySQL, drop-in compatible on the protocol level, but the subject specifically forbids MySQL/MySQL images).

**Dockerfile skeleton (annotated):**
```dockerfile
FROM debian:bullseye

RUN apt-get update && apt-get install -y mariadb-server && rm -rf /var/lib/apt/lists/*

COPY conf/50-server.cnf /etc/mysql/mariadb.conf.d/50-server.cnf
COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 3306
ENTRYPOINT ["/entrypoint.sh"]
```

**`50-server.cnf` critical line:**
```ini
[mysqld]
bind-address = 0.0.0.0
# Default is 127.0.0.1 (localhost only). Must open it so WordPress's
# container (a different network namespace) can reach it over the bridge.
```

**`entrypoint.sh` (this is the trickiest one — explains the "why" behind `exec mysqld`):**
```bash
#!/bin/bash
set -e

# First-time initialization only
if [ ! -d "/var/lib/mysql/mysql" ]; then
    mysql_install_db --user=mysql --datadir=/var/lib/mysql > /dev/null

    # Start mysqld TEMPORARILY in background to run setup SQL,
    # since we can't run `mysql` client commands until a server is listening.
    mysqld_safe --datadir=/var/lib/mysql --skip-networking &
    until mysqladmin ping --silent; do sleep 1; done

    mysql -u root <<-EOSQL
        CREATE DATABASE IF NOT EXISTS ${DB_NAME};
        CREATE USER IF NOT EXISTS '${DB_USER}'@'%' IDENTIFIED BY '${DB_PASSWORD}';
        GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'%';
        ALTER USER 'root'@'localhost' IDENTIFIED BY '${DB_ROOT_PASSWORD}';
        FLUSH PRIVILEGES;
EOSQL

    # Shut the temporary instance down cleanly before handing off to PID 1
    mysqladmin -u root -p"${DB_ROOT_PASSWORD}" shutdown
fi

# exec replaces THIS bash process with mysqld as PID 1.
exec mysqld --user=mysql --datadir=/var/lib/mysql
```

**Why the temporary background instance + shutdown, then final `exec`?** Because initial DB setup (creating databases/users) requires a running server to connect to, but the container's actual **PID 1** must end up being the real, permanent `mysqld` process — not a backgrounded one wrapped by a shell. If you leave the setup instance running in the background and let the script `exit`, Docker sees the entrypoint script (PID 1) die and kills the whole container even though `mysqld` is technically still alive as an orphan child.

---

## 13. VOLUMES — bind mounts, why data must persist

**Simple definition:** A volume maps a directory **on the host** to a directory **inside the container**, so that data written by the container survives even if the container is destroyed and recreated.

**Low-level:** Docker volumes are implemented via **bind mounts** — another use of the `mount()` syscall (`mount --bind /host/path /container/path`), which makes a host directory appear at a path inside the container's mount namespace. Unlike OverlayFS layers, bind-mounted volume data is **not** part of the image's copy-on-write layers — it's a direct pass-through to the host disk, so it's persistent and independent of the container's lifecycle.

Inception requires:
```yaml
volumes:
  db_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /home/<login>/data/mariadb
  wp_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /home/<login>/data/wordpress
```
This gives you **named volumes backed by explicit host paths** (a common subject requirement: data must live under `/home/<login>/data/`, not in Docker's default `/var/lib/docker/volumes/`).

**Why it must be this way:** if MariaDB's `/var/lib/mysql` was just part of the container's writable OverlayFS layer, `docker-compose down` / `docker rm` would **permanently delete your entire database**. Volumes decouple *data lifecycle* from *container lifecycle* — the whole point of running stateful services (databases) in containers.

---

## 14. SECRETS & ENV VARIABLES — the 42 rules

- **Never** hardcode passwords in Dockerfiles or `docker-compose.yml` directly — they get baked into the image or leaked in `docker inspect`.
- Use a `.env` file at the project root (excluded from git via `.gitignore`) referenced by `docker-compose.yml`, e.g. `${DB_PASSWORD}`.
- Advanced/bonus setups use **Docker secrets** (files mounted into `/run/secrets/xxx` inside the container, never as env vars, since env vars are visible via `docker inspect` and `/proc/<pid>/environ`). Real-world production strongly prefers Docker secrets over `.env` for this reason.

```yaml
secrets:
  db_password:
    file: ./secrets/db_password.txt

services:
  mariadb:
    secrets:
      - db_password
```
Inside the container, your entrypoint script would read `$(cat /run/secrets/db_password)` instead of an env var.


## 15. THE MAKEFILE

A thin wrapper around `docker-compose` — mostly for convenience/grading consistency, not conceptually deep, but you should know these targets:

```makefile
all: build up

build:
	docker-compose -f srcs/docker-compose.yml build

up:
	docker-compose -f srcs/docker-compose.yml up -d

down:
	docker-compose -f srcs/docker-compose.yml down

clean: down
	docker system prune -af

fclean: clean
	sudo rm -rf /home/<login>/data/wordpress/*
	sudo rm -rf /home/<login>/data/mariadb/*

re: fclean all
```

---

## 16. PID 1 PROBLEM — explain this PERFECTLY, evaluators love it

**Simple definition:** Inside a container, the first process launched becomes **PID 1**. In a normal Linux system, PID 1 (`init`/`systemd`) has special responsibilities: it **reaps zombie processes** and correctly **forwards/handles signals**. If your container's PID 1 is a shell script that just calls a service in the background, that shell doesn't know how to properly forward a `SIGTERM` (from `docker stop`) to the real service, and it doesn't reap orphaned child processes — leading to **zombie processes** or a service that never receives a graceful shutdown signal (Docker then waits out the full timeout and sends `SIGKILL`, a hard kill).

**The fix — `exec`:** In bash, `exec command` **replaces the current process image** with the new command **in place**, reusing the same PID, instead of forking a child. So:
```bash
#!/bin/bash
# BAD — mysqld runs as PID 2, bash stays PID 1
mysqld --datadir=/var/lib/mysql

# GOOD — bash's process image is replaced by mysqld, mysqld becomes PID 1
exec mysqld --datadir=/var/lib/mysql
```
This is literally a wrapper around the `execve()` syscall — same syscall used internally when Docker starts your `CMD`/`ENTRYPOINT`. `exec` doesn't create a new process; it **replaces the memory image of the current process** with the new program while keeping the same PID.

---

## 17. HEALTHCHECKS & STARTUP ORDERING

`depends_on` only guarantees **start order**, not **readiness**. Two fixes:

**A. Manual wait-loop in entrypoint (what we used above):**
```bash
until mysqladmin ping -h mariadb --silent; do sleep 2; done
```

**B. Native Compose healthchecks (cleaner, some subjects require this):**
```yaml
mariadb:
  healthcheck:
    test: ["CMD", "mysqladmin", "ping", "-h", "localhost"]
    interval: 5s
    timeout: 3s
    retries: 5

wordpress:
  depends_on:
    mariadb:
      condition: service_healthy
```
`condition: service_healthy` makes Compose actually wait for the healthcheck to pass before starting the dependent container — solving the race condition properly at the orchestration level instead of inside your script.

---

## 18. BONUS SERVICES (only if you finish the mandatory part with time to spare)

Common bonus options: **Redis** (WordPress object cache), **FTP server** (access to the WP volume), **static website** (a small extra site served by NGINX), **Adminer** (DB admin GUI), **your own custom service**. Each bonus = its own container, its own Dockerfile, same rules as mandatory part. **Given your 3-day deadline: skip bonus entirely unless mandatory is 100% done and evaluated-ready with time left over.** Bonus won't be graded if mandatory isn't perfect.


## 19. THE 3-DAY PLAN

### Day 1 — Foundations + MariaDB + WordPress (no NGINX yet)
- [ ] Set up project structure: `srcs/docker-compose.yml`, `srcs/requirements/nginx/`, `srcs/requirements/wordpress/`, `srcs/requirements/mariadb/`, `.env`, `secrets/`.
- [ ] Build **MariaDB** container fully: Dockerfile, `50-server.cnf`, `entrypoint.sh`. Test standalone: `docker run` it, exec in, confirm `mysql -u root -p` works and your DB/user exist.
- [ ] Build **WordPress** container: Dockerfile, `www.conf` (TCP listen), `entrypoint.sh` (wait-loop + wp-config.php templating). Test that php-fpm starts and connects to MariaDB (check with `docker logs`, `docker exec -it wordpress bash`, `mysql -h mariadb -u ...`).
- [ ] Get the custom bridge network + volumes wired in `docker-compose.yml`. Confirm `docker exec wordpress ping mariadb` resolves via embedded DNS.

### Day 2 — NGINX + full stack integration
- [ ] Build **NGINX** container: Dockerfile, self-signed cert generation, `nginx.conf` with `fastcgi_pass wordpress:9000`.
- [ ] `docker-compose up --build`, load `https://localhost` (or your login domain mapped in `/etc/hosts`), get through the WordPress install wizard.
- [ ] Verify: HTTPS works (curl -k or browser cert-bypass), TLS version restricted (`openssl s_client -connect localhost:443 -tls1_1` should FAIL, `-tls1_2`/`-tls1_3` should SUCCEED).
- [ ] Verify persistence: `docker-compose down`, `docker-compose up`, confirm WP site + DB data survived (this is where volumes matter).
- [ ] Verify restart policy: `docker kill <container>`, confirm it auto-restarts.
- [ ] Clean up: no hardcoded secrets, `.env` used everywhere, `.gitignore` covers `.env`/`secrets/`.

### Day 3 — Hardening + soutenance prep
- [ ] Re-read the **exact subject PDF** line by line, check every mandatory rule against your setup (no `latest`, no `network: host`, no `--link`, restart policy present, one process per container, images named `login/service`).
- [ ] Full clean rebuild test from scratch: `make fclean && make` — must work with zero manual intervention.
- [ ] Read Sections 2–8 of this guide again out loud, as if explaining to an evaluator — that's your actual test.
- [ ] Go through Section 21 (Q&A bank) below and answer every question without looking at your Dockerfiles.
- [ ] Sleep. Seriously — soutenances are as much about calm explanation as correctness.


## 20. SOUTENANCE Q&A BANK

**Q: What is a container, really?**
A: A regular Linux process, started via `clone()` with namespace flags, confined by cgroups, running inside a chroot/pivot_root'd filesystem built from OverlayFS layers. Not a VM — no hypervisor, shares the host kernel.

**Q: Difference between an image and a container?**
A: An image is a read-only, layered filesystem template (built once, never runs). A container is a running instance of that image — an image plus a writable layer plus a live process plus namespaces/cgroups applied.

**Q: Why can't you use `docker-compose`'s `links:`?**
A: Deprecated. Modern Docker networking uses a single custom bridge network per compose project with an embedded DNS server (`127.0.0.11`), which automatically resolves service names to container IPs — no manual linking needed.

**Q: Why one process per container?**
A: Isolation of failure domains and lifecycle. If `nginx` crashes, only that container restarts — it doesn't take MariaDB down with it. It also makes `docker logs`, healthchecks, and resource limits meaningful per-service instead of ambiguous.

**Q: Why is `exec` used in your entrypoint scripts?**
A: Without it, the shell script stays PID 1 and the real service runs as a child. PID 1 has special signal-handling/zombie-reaping duties in Linux; a shell doesn't do this correctly, causing improper shutdown behavior and zombie processes. `exec` replaces the shell's process image with the service via `execve()`, so the service itself becomes PID 1 and receives signals directly.

**Q: Why must MariaDB's `bind-address` change from `127.0.0.1`?**
A: `127.0.0.1` inside a container only refers to loopback traffic within that same container's own network namespace. WordPress lives in a different network namespace, connecting over the bridge network — so MariaDB must listen on `0.0.0.0` (all interfaces) to accept that external-to-it traffic.

**Q: How does WordPress reach MariaDB by name `mariadb` instead of an IP?**
A: Docker's embedded DNS server at `127.0.0.11` (configured in each container's `/etc/resolv.conf`) resolves service names defined in `docker-compose.yml` to the container's current IP on the shared bridge network.

**Q: What happens if you `docker-compose down` — do you lose your data?**
A: No, if volumes are correctly bind-mounted to host paths outside the container's OverlayFS writable layer. The container (and its writable layer) is destroyed, but the volume data lives independently on the host disk.

**Q: Why TLSv1.2/1.3 only?**
A: Earlier versions (SSLv3, TLS 1.0/1.1) have known cryptographic weaknesses (e.g. POODLE, BEAST). Restricting to 1.2/1.3 is a baseline modern security practice enforced at the `ssl_protocols` directive in nginx.conf.

**Q: What's the difference between `CMD` and `ENTRYPOINT`?**
A: `ENTRYPOINT` defines the fixed executable that always runs; `CMD` supplies default arguments to it (and can be overridden at `docker run`). Using `ENTRYPOINT ["/entrypoint.sh"]` guarantees your init/wait-loop logic always runs, regardless of how the container is invoked.

**Q: Why no `tail -f /dev/null` hacks to keep a container alive?**
A: That fakes liveness without a real foreground service — defeats the purpose of "one meaningful long-running process per container" and hides failures (nginx could crash and the container would stay "up" forever due to the dummy tail process).

**Q: What is `fastcgi_pass` doing?**
A: NGINX doesn't execute PHP itself. It forwards the request over the FastCGI protocol (a binary protocol for handing requests to an external application server) to `wordpress:9000`, where `php-fpm` executes the PHP interpreter and returns the rendered response.

---

## 21. DEBUGGING CHEAT SHEET

```bash
docker ps -a                         # see all containers, even stopped/crashed ones
docker logs <container> --tail 100   # see why a container is crash-looping
docker exec -it <container> bash     # get a shell inside a running container
docker inspect <container>           # full JSON: mounts, network, env, restart policy
docker network inspect <network>     # confirm containers are on the right bridge, check IPs
docker volume inspect <volume>       # confirm host path binding is correct
docker exec <container> ping <other> # test embedded DNS resolution between containers
docker stats                         # live CPU/RAM usage per container (cgroup limits check)
openssl s_client -connect localhost:443 -tls1_3   # verify TLS version enforcement
```

**Most common failure patterns to check first:**
1. Container restart-looping → `docker logs` almost always shows the exact line that crashed (missing env var, wrong file path, permission denied on `/var/www/html`).
2. "Connection refused" from WordPress to MariaDB → check `bind-address`, check they're on the same `networks:` entry, check the wait-loop actually waits long enough.
3. 502 Bad Gateway from NGINX → php-fpm isn't listening on 9000 yet, or `fastcgi_pass` hostname/port mismatch, or php-fpm crashed (check its logs).
4. Data disappearing after `docker-compose down` → volume not correctly bind-mounted to a real host path; double check `driver_opts.device`.
5. `docker build` succeeds but `latest`-tag rule violation → double-check every `FROM` line uses a pinned version tag (e.g. `debian:bullseye`, never `debian:latest`).

---

## CLOSING NOTE

You already have real depth here from your earlier work (kernel-level container internals, epoll-style low-level thinking from webserv, the MariaDB `exec mysqld` pattern). This guide is meant to consolidate everything into one linear pass you can read start to finish, then rebuild and defend under pressure. Focus your 3 days in this order: **get it running → get it correct against every subject rule → get it explainable out loud.** Good luck — bon courage, and n7ellik.

---

## 22. FULL EVALUATION PRESENTATION SCRIPT — subject requirement → concept → implementation → line-by-line

Use this as your actual **talk track**. For each subject requirement: (a) state the requirement, (b) explain the underlying concept in plain words, (c) explain it at low-level, (d) point to exactly where in your code it's satisfied and read the relevant lines out loud with explanation. Practice saying this, don't just read it silently.

---

### REQUIREMENT 1: "Set up a small infrastructure of different services using Docker"

**What to say:**
"The subject wants a multi-service application split across isolated containers instead of one monolithic server. I'll first explain what a container is, then walk through my three services."

→ **Deliver Layer 1–5 of Section 1.5 here, out loud, from memory.** This is your opening. Don't rush it — this single explanation, done well, sets the tone for the whole evaluation.

---

### REQUIREMENT 2: "Everything must be built from Dockerfiles, no ready-made images (except the base OS)"

**What to say:**
"A Dockerfile is a text file of instructions that Docker reads top-to-bottom to build an image. Each instruction (`RUN`, `COPY`, `ADD`, `ENV`, etc.) creates a new, read-only, immutable layer on top of the previous one — this is why I said images are 'layered' earlier (see OverlayFS, Section 6). The subject forbids pulling `nginx:latest` or `wordpress:latest` because that would mean someone else already did the actual configuration work — the whole point of the project is that YOU build the image, instruction by instruction, so you understand and control every dependency inside it."

**Then literally open your `nginx/Dockerfile` and read it line by line:**
- `FROM debian:bullseye` → "This is my base layer — a minimal Debian image, pinned to a specific stable release, not `latest`, because `latest` is a moving target that could silently change between builds and break reproducibility."
- `RUN apt-get update && apt-get install -y nginx openssl && rm -rf /var/lib/apt/lists/*` → "I combine update+install in a single RUN so Docker doesn't cache a stale package index as a separate layer — if I split these into two RUN lines, a rebuild days later could install nginx against an outdated package list cached from the first RUN, which is a classic Dockerfile bug. I also clean apt's list cache in the same layer to keep the image lean."
- `COPY conf/nginx.conf /etc/nginx/nginx.conf` → "Copies my own written config, replacing the package's default, into the image at build time — this becomes part of the image, baked in, reproducible."
- `EXPOSE 443` → "Documents which port this container listens on. Purely informational for Docker itself — it doesn't actually open the port; that's what `ports:` in compose does."
- `CMD ["nginx", "-g", "daemon off;"]` → "This is the process that becomes PID 1 when the container starts. `daemon off` is critical — nginx by default forks into the background and the parent exits; if I let that happen, Docker sees the foreground process die instantly and kills the container, even though nginx is technically still running as an orphan."

*(Repeat this exact line-by-line breakdown for `wordpress/Dockerfile` and `mariadb/Dockerfile` using Sections 11 and 12 as your script.)*

---

### REQUIREMENT 3: "NGINX with TLSv1.2/1.3 only, as the sole entry point (port 443)"

**What to say:**
"TLS is the encryption layer for HTTPS. I restrict it to versions 1.2 and 1.3 because older versions (SSLv3, TLS 1.0/1.1) have known, exploitable cryptographic weaknesses — for example, POODLE against SSLv3. Setting `ssl_protocols TLSv1.2 TLSv1.3;` in nginx.conf tells nginx to reject any client trying to negotiate an older, insecure protocol version during the TLS handshake."

**Prove it live:**
```bash
openssl s_client -connect localhost:443 -tls1_1   # must FAIL / connection refused
openssl s_client -connect localhost:443 -tls1_2   # must SUCCEED
```
"Only NGINX's port is published in `docker-compose.yml` (`ports: - "443:443"`) — WordPress and MariaDB have no `ports:` entry at all, so they are completely unreachable from outside the Docker network. That's what 'sole entry point' means at the infrastructure level: NGINX is the only container with a path from the host's network into the Docker bridge network."

---

### REQUIREMENT 4: "WordPress with php-fpm, no NGINX inside that container"

**What to say:**
"php-fpm is a FastCGI Process Manager — a pool of PHP interpreter processes that execute `.php` files and return HTML. It is *not* a webserver: it can't parse raw HTTP requests, handle TLS, or serve static files by itself. It only understands the FastCGI binary protocol, spoken over TCP or a Unix socket. This is exactly why I need NGINX as a separate container in front of it: NGINX receives the real HTTP/HTTPS request, and if the request is for a `.php` file, forwards it to php-fpm via `fastcgi_pass wordpress:9000` instead of trying to execute the PHP itself."

**Then read `www.conf`:**
- `listen = 0.0.0.0:9000` → "By default this listens on a local Unix socket, which only works if the caller is in the same filesystem/container. Since NGINX is in a *different* container with its own network namespace, I switch php-fpm to listen on a TCP port bound to all interfaces, so it's reachable over the Docker bridge network."

---

### REQUIREMENT 5: "MariaDB, not MySQL"

**What to say:**
"MariaDB is a community-maintained fork of MySQL, created after Oracle acquired MySQL, and remains wire-protocol-compatible — WordPress's `mysqli` PHP extension talks to MariaDB exactly as it would to MySQL. The subject requires MariaDB specifically, likely to steer students away from grabbing the official `mysql` Docker image and toward actually configuring the server themselves."

**Then read your `mariadb` entrypoint.sh line by line** using Section 12's annotated breakdown — explain the temporary background instance for setup, the SQL that creates the DB/user, then the final `exec mysqld` and *why* `exec` matters (tie this directly back to Section 16, PID 1).

---

### REQUIREMENT 6: "Volumes for the database and the website files"

**What to say:**
"A volume is a bind mount — the kernel-level `mount --bind` mechanism that makes a host directory appear at a path inside the container's mount namespace. Unlike the container's own writable layer (which is deleted along with the container), a bind-mounted volume points directly at real disk space on the host, so the data's lifecycle is completely decoupled from the container's lifecycle."

**Prove it live:**
```bash
docker-compose down          # destroys containers
docker-compose up -d         # recreates them fresh
# → WordPress site + DB content are still there, because they never lived
#   inside the container's OverlayFS writable layer — they lived on the host disk.
```

---

### REQUIREMENT 7: "A docker-network connecting the containers, no `--link`"

**What to say:**
"`--link` is deprecated legacy Docker networking that manually wired container `/etc/hosts` entries together at container start. Modern Docker instead creates a **user-defined bridge network** — a virtual switch on the host — and every container attached to it gets a virtual ethernet interface (`veth` pair) connected to that switch, plus automatic DNS resolution of container/service names via Docker's embedded DNS server at `127.0.0.11`. This is why `fastcgi_pass wordpress:9000;` and `mysqladmin ping -h mariadb` just work by service name, with zero manual configuration."

---

### REQUIREMENT 8: "Containers must restart in case of a crash"

**What to say:**
"`restart: always` (or `on-failure`) in `docker-compose.yml` tells the Docker daemon to watch this container's exit status and automatically start it again if it stops unexpectedly — implemented as a restart policy state machine inside `dockerd` itself, independent of my own code."

**Prove it live:**
```bash
docker kill wordpress
docker ps   # show it's already back up, new START time
```

---

### REQUIREMENT 9: "No hardcoded passwords/credentials"

**What to say:**
"All secrets come from a `.env` file (git-ignored) referenced in `docker-compose.yml` as `${DB_PASSWORD}` — or, in the bonus/production-grade version, from Docker secrets mounted as files at `/run/secrets/`, which never appear in `docker inspect` or process environment listings the way plain env vars do."

---

### CLOSING LINE FOR YOUR EVALUATION

"Every container here is, at its core, just a normal Linux process — isolated by namespaces, limited by cgroups, and given its own filesystem view via OverlayFS. Docker Compose is just automation on top of `docker build`/`docker network create`/`docker run`. Nothing here is magic; it's all standard Linux kernel features, wired together with a specific, opinionated set of conventions that Docker popularized."


---

## 23. COMPLETE FILE REFERENCE — every file, fully written, copy-paste ready

This section assumes zero access to outside resources. Every file below is complete — not a skeleton. Adjust `<login>` to your 42 login and passwords to your own values.

### 23.1 Directory structure

```
inception/
├── Makefile
├── .env
├── secrets/
│   ├── db_password.txt
│   ├── db_root_password.txt
│   └── wp_admin_password.txt
└── srcs/
    ├── docker-compose.yml
    └── requirements/
        ├── nginx/
        │   ├── Dockerfile
        │   └── conf/
        │       └── nginx.conf
        ├── wordpress/
        │   ├── Dockerfile
        │   ├── conf/
        │   │   └── www.conf
        │   └── tools/
        │       └── entrypoint.sh
        └── mariadb/
            ├── Dockerfile
            ├── conf/
            │   └── 50-server.cnf
            └── tools/
                └── entrypoint.sh
```

### 23.2 `.env` (project root — never commit this to git)

**Important distinction:** `.env` holds **non-secret configuration** (names, not passwords). Actual passwords live **only** in `secrets/` (Section 23.8) and are read at runtime via `/run/secrets/<name>` — this is the correct, non-redundant split, and it's exactly what "no hardcoded passwords" (Requirement 9) means in practice: passwords never appear in a Dockerfile, an image layer, or `docker inspect` output.

```env
DOMAIN_NAME=<login>.42.fr

DB_NAME=wordpress
DB_USER=wp_user

WP_ADMIN_USER=admin
WP_ADMIN_EMAIL=admin@example.com
WP_TITLE=Inception
```

### 23.3 `Makefile` (project root)

```makefile
NAME = inception
COMPOSE = docker-compose -f srcs/docker-compose.yml
DATA_PATH = /home/$(USER)/data

all: build up

build:
	mkdir -p $(DATA_PATH)/wordpress $(DATA_PATH)/mariadb
	$(COMPOSE) build

up:
	$(COMPOSE) up -d

down:
	$(COMPOSE) down

stop:
	$(COMPOSE) stop

start:
	$(COMPOSE) start

logs:
	$(COMPOSE) logs -f

clean: down
	docker system prune -af

fclean: clean
	sudo rm -rf $(DATA_PATH)/wordpress/*
	sudo rm -rf $(DATA_PATH)/mariadb/*

re: fclean all

.PHONY: all build up down stop start logs clean fclean re
```

### 23.4 `srcs/docker-compose.yml` (the complete file)

```yaml
version: '3.8'

services:

  nginx:
    build:
      context: ./requirements/nginx
    container_name: nginx
    image: nginx_inception
    ports:
      - "443:443"
    networks:
      - inception_net
    volumes:
      - wp_data:/var/www/html
    env_file:
      - ../.env
    depends_on:
      - wordpress
    restart: always

  wordpress:
    build:
      context: ./requirements/wordpress
    container_name: wordpress
    image: wordpress_inception
    networks:
      - inception_net
    volumes:
      - wp_data:/var/www/html
    env_file:
      - ../.env
    secrets:
      - db_password
      - db_root_password
      - wp_admin_password
    depends_on:
      - mariadb
    restart: always

  mariadb:
    build:
      context: ./requirements/mariadb
    container_name: mariadb
    image: mariadb_inception
    networks:
      - inception_net
    volumes:
      - db_data:/var/lib/mysql
    env_file:
      - ../.env
    secrets:
      - db_password
      - db_root_password
    restart: always

networks:
  inception_net:
    driver: bridge

volumes:
  wp_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /home/${USER}/data/wordpress
  db_data:
    driver: local
    driver_opts:
      type: none
      o: bind
      device: /home/${USER}/data/mariadb

secrets:
  db_password:
    file: ../secrets/db_password.txt
  db_root_password:
    file: ../secrets/db_root_password.txt
  wp_admin_password:
    file: ../secrets/wp_admin_password.txt
```

### 23.5 NGINX — complete files

**`srcs/requirements/nginx/Dockerfile`**
```dockerfile
FROM debian:bullseye

RUN apt-get update && apt-get install -y --no-install-recommends \
    nginx openssl && \
    rm -rf /var/lib/apt/lists/*

RUN mkdir -p /etc/nginx/ssl && \
    openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout /etc/nginx/ssl/inception.key \
    -out /etc/nginx/ssl/inception.crt \
    -subj "/C=MA/ST=Casablanca/L=Casablanca/O=42/OU=42/CN=login.42.fr"

COPY conf/nginx.conf /etc/nginx/nginx.conf

RUN mkdir -p /var/www/html && chown -R www-data:www-data /var/www/html

EXPOSE 443

CMD ["nginx", "-g", "daemon off;"]
```

**`srcs/requirements/nginx/conf/nginx.conf`**
```nginx
user www-data;
worker_processes auto;
pid /run/nginx.pid;

events {
    worker_connections 768;
}

http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;
    sendfile        on;
    keepalive_timeout 65;

    server {
        listen 443 ssl;
        listen [::]:443 ssl;
        server_name login.42.fr;

        ssl_protocols TLSv1.2 TLSv1.3;
        ssl_certificate     /etc/nginx/ssl/inception.crt;
        ssl_certificate_key /etc/nginx/ssl/inception.key;

        root /var/www/html;
        index index.php index.html;

        location / {
            try_files $uri $uri/ /index.php?$args;
        }

        location ~ \.php$ {
            fastcgi_pass wordpress:9000;
            fastcgi_index index.php;
            fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
            include fastcgi_params;
        }
    }
}
```

### 23.6 WordPress — complete files

**`srcs/requirements/wordpress/Dockerfile`**
```dockerfile
FROM debian:bullseye

RUN apt-get update && apt-get install -y --no-install-recommends \
    php7.4-fpm php7.4-mysqli php7.4-curl php7.4-gd php7.4-mbstring \
    php7.4-xml php7.4-zip curl wget mariadb-client && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /var/www/html

RUN curl -O https://wordpress.org/latest.tar.gz && \
    tar -xzf latest.tar.gz --strip-components=1 && \
    rm latest.tar.gz

COPY conf/www.conf /etc/php/7.4/fpm/pool.d/www.conf
COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh && \
    curl -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar && \
    chmod +x wp-cli.phar && \
    mv wp-cli.phar /usr/local/bin/wp

EXPOSE 9000

ENTRYPOINT ["/entrypoint.sh"]
```

**`srcs/requirements/wordpress/conf/www.conf`** — this is a complete, intentionally minimal pool config file. Any directive not listed here simply falls back to php-fpm's built-in default (this is normal and safe — pool config files are not required to repeat every possible default), so this file fully replaces the package's version:
```ini
[www]
user = www-data
group = www-data

listen = 0.0.0.0:9000
listen.owner = www-data
listen.group = www-data

pm = dynamic
pm.max_children = 5
pm.start_servers = 2
pm.min_spare_servers = 1
pm.max_spare_servers = 3

clear_env = no
```

**`srcs/requirements/wordpress/tools/entrypoint.sh`**
```bash
#!/bin/bash
set -e

DB_PASSWORD=$(cat /run/secrets/db_password)
DB_ROOT_PASSWORD=$(cat /run/secrets/db_root_password)
WP_ADMIN_PASSWORD=$(cat /run/secrets/wp_admin_password)

# 1. Wait for MariaDB to be ready to accept connections
until mysqladmin ping -h mariadb -u root -p"$DB_ROOT_PASSWORD" --silent 2>/dev/null; do
    echo "Waiting for MariaDB to be ready..."
    sleep 2
done

cd /var/www/html

# 2. Generate wp-config.php if it doesn't exist yet
if [ ! -f wp-config.php ]; then
    wp config create \
        --dbname="$DB_NAME" \
        --dbuser="$DB_USER" \
        --dbpass="$DB_PASSWORD" \
        --dbhost=mariadb \
        --allow-root

    # 3. Install WordPress (creates admin user, site title, etc.) if not already installed
    wp core install \
        --url="https://${DOMAIN_NAME}" \
        --title="${WP_TITLE}" \
        --admin_user="${WP_ADMIN_USER}" \
        --admin_password="${WP_ADMIN_PASSWORD}" \
        --admin_email="${WP_ADMIN_EMAIL}" \
        --skip-email \
        --allow-root
fi

# 4. Fix ownership so php-fpm (running as www-data) can read/write site files
chown -R www-data:www-data /var/www/html

# 5. exec replaces this script's process with php-fpm -> php-fpm becomes PID 1
exec php-fpm7.4 -F
```

**Note on `wp` (WP-CLI):** WP-CLI is the official command-line tool for WordPress, used above to generate `wp-config.php` and run the installer non-interactively (`wp core install`), instead of manually `sed`-ing the sample config and visiting the browser install wizard. This is the cleaner, more robust approach than raw `sed` — use whichever your subject/mentor prefers; both are valid, the raw `sed` version was shown earlier in Section 11 as the more "manual/explainable" alternative if you'd rather not depend on WP-CLI.

### 23.7 MariaDB — complete files

**`srcs/requirements/mariadb/Dockerfile`**
```dockerfile
FROM debian:bullseye

RUN apt-get update && apt-get install -y --no-install-recommends \
    mariadb-server && \
    rm -rf /var/lib/apt/lists/*

COPY conf/50-server.cnf /etc/mysql/mariadb.conf.d/50-server.cnf
COPY tools/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh && \
    mkdir -p /var/run/mysqld && \
    chown -R mysql:mysql /var/run/mysqld /var/lib/mysql

EXPOSE 3306

ENTRYPOINT ["/entrypoint.sh"]
```

**`srcs/requirements/mariadb/conf/50-server.cnf`**
```ini
[mysqld]
user            = mysql
pid-file        = /var/run/mysqld/mysqld.pid
socket          = /var/run/mysqld/mysqld.sock
datadir         = /var/lib/mysql
bind-address    = 0.0.0.0
skip-networking = 0
```

**`srcs/requirements/mariadb/tools/entrypoint.sh`**
```bash
#!/bin/bash
set -e

DB_PASSWORD=$(cat /run/secrets/db_password)
DB_ROOT_PASSWORD=$(cat /run/secrets/db_root_password)

if [ ! -d "/var/lib/mysql/mysql" ]; then
    echo "First run: initializing MariaDB data directory..."
    mysql_install_db --user=mysql --datadir=/var/lib/mysql > /dev/null

    # Start a temporary instance, no networking, just to run setup SQL
    mysqld_safe --datadir=/var/lib/mysql --skip-networking &
    until mysqladmin ping --silent 2>/dev/null; do
        sleep 1
    done

    mysql -u root <<-EOSQL
        CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`;
        CREATE USER IF NOT EXISTS '${DB_USER}'@'%' IDENTIFIED BY '${DB_PASSWORD}';
        GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'%';
        ALTER USER 'root'@'localhost' IDENTIFIED BY '${DB_ROOT_PASSWORD}';
        FLUSH PRIVILEGES;
EOSQL

    mysqladmin -u root -p"${DB_ROOT_PASSWORD}" shutdown
    echo "Initialization complete."
fi

echo "Starting MariaDB..."
exec mysqld --user=mysql --datadir=/var/lib/mysql
```

### 23.8 Secrets files (project root `secrets/`, git-ignored)

```
secrets/db_password.txt         -> change_this_password
secrets/db_root_password.txt    -> change_this_root_password
secrets/wp_admin_password.txt   -> change_this_admin_password
```
(One line each, no trailing text, no quotes — plain password value only. These three files are the **only** place passwords exist in the whole project. `.env` never contains a password — see the note in Section 23.2.)

### 23.9 `.gitignore` (project root)

```
.env
secrets/
```

### 23.10 First-time setup commands (run these once, on the 42 VM)

```bash
# Confirm Docker + docker-compose are installed (should be, on the school VM):
docker --version
docker-compose --version

# Map your login domain to localhost so the browser/curl can resolve it:
echo "127.0.0.1 <login>.42.fr" | sudo tee -a /etc/hosts

# Build and launch everything:
cd inception
make

# Watch logs while it comes up:
make logs

# Visit in browser:
# https://<login>.42.fr   (accept the self-signed cert warning — this is expected)
```

