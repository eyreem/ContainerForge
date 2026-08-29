# Plan dyal Bonus Part - Inception (Redis + Static Website + Netdata + Adminer + FTP)

> Had plan mktoub bl Darija b horouf Englizia (Arabizi), bach ykun sahel n'khedmo bih step b step. Howa ghi plan/roadmap, mazal makatbnach le code - ghadi ndiro chi haja kifma bghiti (kolla wa7d wa7d, awla kolshi f la fois).

## 0. Chart dyal l9bel matbdaw

- L bonus **ma katchekiw fih walou** ila l mandatory part machi 100% perfect. Had l7aja katban clair f subject (Chapter VIII, l warning box l7amra): "**If you have not passed ALL the mandatory requirements, your bonus part will not be evaluated at all**".
- Pour hakda, 9bel matbdaw f Redis/Static/Netdata, khass ndiro re-check kamla dyal:
  - `make re` w check bla erreur, les 3 containers (nginx, wordpress, mariadb) khadmin w ma3ndhomch crash-loop.
  - HTTPS f `https://meryem.42.fr` khdam mzyan (TLSv1.2/1.3 ghi houma).
  - Login l WordPress khdam (admin_user machi fih "admin"), w l user tani likhr b role "author" khdam.
  - `docker volume ls` kayb9aw les data f `/home/meryem/data/mariadb` w `/home/meryem/data/wordpress` mn b3d `docker compose down` (bla `-v`).
  - Restart automatique: `docker kill mariadb` w tcheki wach kaye3awd yttele3 (`restart: always` khdam).
- Ila kolshi mzyan, ndiro branch jdida bach ma nkhalto walou f mandatory (mesalan `git checkout -b bonus`), w nbdaw.

## 1. L Architecture w les Dossiers li Ghadi Nzido

Subject nafso f page 10 (l exemple dyal `ls -alR`) kaywri li bonus services khass ykono f dossier `requirements/bonus/`, jnb `mariadb`, `nginx`, `wordpress`. Ghadi ncontinuiw b nafs l convention:

```
srcs/
├── docker-compose.yml          <- ghadi nzido fih les 3 services jdad
├── .env                         <- ghadi nzido chi variables jdad (REDIS_HOST, khdmat static, ...)
└── requirements/
    ├── mariadb/          (kayn deja)
    ├── nginx/            (kayn deja)
    ├── wordpress/        (kayn deja - ghadi n'modifiw entrypoint.sh bach ndakhlo Redis)
    └── bonus/
        ├── redis/
        │   ├── Dockerfile
        │   └── conf/redis.conf
        ├── static-site/
        │   ├── Dockerfile
        │   └── html/index.html + style.css
        ├── netdata/
        │   ├── Dockerfile
        │   └── conf/netdata.conf  (optionnel)
        ├── adminer/
        │   ├── Dockerfile
        │   └── html/adminer.php
        └── ftp/
            ├── Dockerfile
            └── conf/vsftpd.conf
```

**Qa3ida li khassha tb9a f rasi f had les 3 Dockerfiles:**
- Base image khass tkun **Alpine walla Debian** (l penultimate stable version, bhal li dayrين f mandatory). Ma neqdrch nzid Dockerhub image jahza (mesalan `redis:alpine` walla `netdata/netdata`) - khass **nbniw l image b rasna** mn base Debian/Alpine, w nzido package bl `apt`/`apk` walla b download script.
- `image:` w `container_name:` f docker-compose khassهم ykono b nafs smiya dyal service (bhal `nginx`, `wordpress`, `mariadb` daba).
- Kolla service f container dyalo b7alo, `restart: always` bach yre-starti f crash.
- Hta wa7d fihom ma khasso yst3ml `tail -f`, `sleep infinity`, `bash` bla script, `while true` - khass ykon fih process principal li khdam f foreground (PID 1 mzyana).
- Passwords/secrets: nafs style li kayn - `.env` l variables li mchi confidentiels, w `secrets/*.txt` + Docker secrets l li7ssas.

### 1.1 Diagram - Kifash Bonus Katr-tbط m3a Mandatory (Network + Volumes + Ports)

L mabda2 asasi: **kolla les 8 containers (mandatory + bonus) kaykono f nafs `inception_net`** (nafs docker-network li deja kayn), pour hadchi kayeqdro yت-كلمو bin-athom b **smiyat service** ghi (DNS automatique dyal docker-compose, mesalan `wordpress` kaycontacti `mariadb` b ghi l host `mariadb`, machi IP). Machi kolla bonus service khass ykon mرتبط m3a mandatory - kayن des services **stateless w mستقلين** (static-site), w kayن des services li 3andهم link 7a9i9i (redis, ftp, adminer, netdata).

**A) Network - chkoun kaytkalem m3a chkoun:**

```
                                    WWW (Internet)
                                         |
                                         | 443/tcp GHI (TLSv1.2/1.3)
                                         v
  +----------------------------- inception_net (bridge) -----------------------------+
  |                                                                                   |
  |   [nginx] --9000 fastcgi--> [wordpress] --3306--> [mariadb] <--3306-- [adminer]   |
  |      ^                          |                                        ^        |
  |      | 443 (host)               | 6379                                    | 8082  |
  |      |                          v                                         | (host)|
  |  (WWW dakhla mn hna ghi)     [redis]  (BONUS - object cache)                       |
  |                                                                                   |
  |   [ftp]  (BONUS)             [static-site]  (BONUS)         [netdata]  (BONUS)    |
  |      | 21 + 30000-30009         | 8080 (host)                   | 19999 (host)    |
  |      | (host)                   | khدام wa7do, ma3ndosh          | + docker.sock:ro|
  |      v                          | dependency network             v  (kayshouf     |
  |  (kaydkhol l volume wp_data)                                  koulla container)   |
  +-----------------------------------------------------------------------------------+
```

**B) Volumes - chkoun kayقسم data m3a chkoun:**

```
  wp_data  (named volume, host: /home/meryem/data/wordpress)
     |
     +-- nginx        (kayqra mnha: /var/www/html, bach yserve fichiers static/php)
     +-- wordpress    (kaykteb fiha: core, themes, plugins, uploads, wp-config.php)
     +-- ftp          (BONUS - kaykteb/kayqra nafs data, "pointing to the volume
     |                  of your WordPress website" li subject katalبha)
     +-- (adminer/redis/netdata/static-site MA كايمسوهاش)

  db_data  (named volume, host: /home/meryem/data/mariadb)
     +-- mariadb      (ghi howa, 7ta wa7ed mn bonus ma3ndosh access mباشر ليها -
                        adminer/wordpress kaydkhلو l data 3n tari9 mariadb service,
                        machi b mount dyal nفس volume)

  redis / netdata / adminer / static-site  =====>  STATELESS (ma3ndhomch volume خاص)
     netdata ghi 3ندها bind-mounts read-only (/proc, /sys, docker.sock) - hadchi
     access l "OS stats", machi persistent data, pour hadchi machi named volume.
```

**Khلاصة (jdwal sریع):**

| Bonus service | Katkلم m3a (network) | Kaست3مل volume | Port l host |
|---|---|---|---|
| `redis` | `wordpress` (b `WP_REDIS_HOST=redis:6379`) | La (stateless) | La (interne ghi) |
| `static-site` | 7ta wa7ed (mستقل تماما) | La (fichiers dakhل l image) | `8080` |
| `netdata` | Docker daemon (`docker.sock`) - kayshouf koulla container | La (ghi bind-mount read-only l `/proc`, `/sys`) | `19999` |
| `adminer` | `mariadb` (b `Server=mariadb`, credentials mn secrets) | La (stateless) | `8082` |
| `ftp` | `wordpress` (indirectement, 3ن tari9 volume) | **Iyeh** - `wp_data` (mشترك) | `21` + `30000-30009` |

**Ya3ni f nقطة wa7da**: bonus services kaترتبطو m3a mandatory b 3 طرق ghi: **(1)** network sharing (`inception_net` + DNS b smiyat service, bhal `redis`↔`wordpress` w `adminer`↔`mariadb`), **(2)** volume sharing (`ftp`↔`wp_data` ghi, l wa7id li kayقسم fichiers m3a mandatory), w **(3)** access special l Docker socket (`netdata` ghi, bach yqder yraقب koulla container bla ma يكون huwa nafso f "network:host").

## 2. Service 1: Redis (Cache dyal WordPress)

### 2.1 3lash Redis?
Howa wa7d mn les 4 options li subject kayeqtar7hom b nafso ("Set up redis cache for your WordPress website in order to properly manage the cache"). Redis ghadi ykhdem b7al **object cache** l WordPress, ya3ni la base dyal database (MariaDB) ma t9raش b zaf mn l ard - WordPress ghadi ykhezzen les résultats dyal queries f Redis (f RAM), w hadchi ghadi ysare3 l site bzaf.

### 2.2 Dockerfile dyal Redis (`srcs/requirements/bonus/redis/Dockerfile`)
Khtawat:
1. `FROM debian:bookworm` (walla alpine, bhal les images l khrin).
2. `apt-get install redis-server` (kayn f les repos dyal debian, ma khassnash npull image jahza).
3. `COPY conf/redis.conf /etc/redis/redis.conf` - config fina khassin nbedlo fiha:
   - `bind 0.0.0.0` (bach yqbel connections mn containers okhrin f nafs network, machi ghi localhost).
   - `protected-mode no` (7it l isolation dyalna kayna f docker-network, machi f redis nafso).
   - `port 6379`.
4. `EXPOSE 6379`.
5. `CMD ["redis-server", "/etc/redis/redis.conf"]` - hada howa l process principal, foreground, bla trick.

### 2.3 Wash khassna volume l Redis?
La. Redis hna kayeb9a **cache** ghi, mashi source of truth (MariaDB houwa source of truth). Ila ttreda l container, cache ghadi yetba9a fash (yet-rebuild automatiquement mn WordPress). Pour hadchi, **ma khassnach named volume ijbari** l Redis - ghankhalliwh stateless bach ykon plus simple. (Ila bghiti persistence dyal RDB pour des raisons pédagogiques, ymken tzid volume optionnel, walakin machi requirement).

### 2.4 Integration m3a WordPress (had l jozz howa l muhim)
Bach Redis ykhdem, khass:
1. **Nzido plugin f WordPress**: `redis-cache` (official plugin, kayt-installa b WP-CLI, li deja kayn f `wordpress/Dockerfile`).
2. F `srcs/requirements/wordpress/tools/entrypoint.sh`, mn b3d `wp core install`, nzido:
   ```
   wp plugin install redis-cache --activate --allow-root --path='/var/www/html'
   wp redis enable --allow-root --path='/var/www/html'
   ```
3. Khass nzido f `wp-config.php` (ya imma b `wp config set` ya imma f entrypoint):
   - `WP_REDIS_HOST=redis` (smiyat service f docker-network, DNS automatique dyal compose).
   - `WP_REDIS_PORT=6379`.
   - Njmeo nzido had variables f `.env` (mesalan `REDIS_HOST=redis`) w n'passiw-hom l wordpress container b `env_file`.
4. F `docker-compose.yml`, service `wordpress` khass yzid `depends_on: - redis` (b jنb `mariadb`), bach WordPress matbdach 9bel matkon Redis rayح.

### 2.5 Kifash n-testiw?
- `docker exec -it redis redis-cli ping` -> khass yrje3 `PONG`.
- `docker exec -it wordpress wp redis status --allow-root` -> khass ykteb "Connected".
- Njarrbo n-refreshiw page dyal site bezzaf dyal marrat, w nchoufo f logs dyal redis (`redis-cli monitor`) wach kayn commands li dazin (GET/SET) - hadchi kaywri li cache 7ay khdam.

## 3. Service 2: Static Website (HTML + CSS ghi, bla PHP)

### 3.1 Fikra dyal content
Subject kayeqtare7 exemple: "showcase site" walla "site li kaye3red CV". N9dro ndiro:
- Page bsita dyalك (portfolio/CV) - `index.html` + `style.css`.
- Walla page dyal "chno howa Inception project" (présentation dyal l projet).
Khtiyar dyalك, l mohim tebda simple: `index.html`, `style.css`, w folder `assets/` ila bghiti tzid tsawer.

### 3.2 Dockerfile (`srcs/requirements/bonus/static-site/Dockerfile`)
Khtawat:
1. `FROM debian:bookworm` (walla alpine).
2. `RUN apt-get install -y nginx` (ghadi nst3mlo nginx bsit ghi bach ysarvi les fichiers static - **hada nginx tani, differet 3la l nginx l principal dyal mandatory**, hna ghadi ykhdem ghi kposte statique, ma3ndoش PHP wla TLS wla WordPress).
3. `COPY html/ /usr/share/nginx/html/` - njibo les fichiers dyalna l HTML/CSS l ghadi ysarvihom.
4. Config nginx bsita: `server { listen 8080; root /usr/share/nginx/html; index index.html; }`.
5. `EXPOSE 8080`.
6. `CMD ["nginx", "-g", "daemon off;"]`.

### 3.3 Kifash ghadi n3erdo had site l l internet? (dicision khassك takhoudha)
Subject f Bonus chapter kayqol b clair: "**you may open more ports to suit your needs**". Ya3ni 3andna 2 options:

**Option A - Simple (li kan-nasa7 biha):** Container `static-site` kaykhrej port dyalo mباشرة l host, mesalan:
```yaml
ports:
  - "8080:8080"
```
Kate7taj chi walou zaid f nginx l principal. Sahla, w subject nafso howa li 9al li n9edro nzido ports jdad f bonus.

**Option B - Advanced (single entrypoint):** T-configuriw nginx l mandatory (`443`) bach ydir reverse-proxy l static-site (b `server_name` khor walla `location` khassa), bach kolshi ydouz mn nafs l port 443 b TLS. Had l7al a7san "philosophiquement" (ki9oul "NGINX kaykon houwa l entrypoint l wa7id"), walakin ktar complexité (khassk tzid SNI walla path-based routing), w l warning dyal "NGINX must be the only entrypoint" mramat 3la l mandatory triangle (nginx/wordpress/mariadb), machi 3la les bonus services - li deja subject 9al n9dro n7ello ports jodod.

**-> Nasi7a: Option A ahsan w asrا3 l bonus, ila bghiti tzid securité/style zwina mnba3d n9dro nbedlo l Option B.**

## 4. Service 3: Netdata (Service dyali - khtiyar 7or)

### 4.1 3lash 5tart Netdata w machi FTP walla Adminer?
Subject kayqol: "Set up a service of your choice that you think is useful. During the defense, you will have to justify your choice." Hadchi arguments l defense:
- Netdata howa **dashboard dyal monitoring f temps réel**: kaywrik CPU, RAM, disk I/O, network, w b specifically **l état dyal koulla container** (grâce l Docker socket).
- F stack fiha 3 (mnba3d 6) containers, mochkil bhal "wordpress kayakol RAM bzaf" wla "mariadb 3andha disk I/O 3alia" isir difficile ن-diagnostiqih bla tool. Netdata katmken minha b UI web bsita w bla configuration ktira.
- Katkhdem ghir b package wa7ed, real-time (per-second data), w khafifa (low overhead) - muناسba bzaf l VM sghira dyal l projet.
- Hiya "**operations/observability**" tool, tkamel m3a l esprit dyal Inception (system administration).

### 4.2 Dockerfile dyal Netdata (`srcs/requirements/bonus/netdata/Dockerfile`)
Netdata ma kaynach f package manager dyal Debian b version récente daymen, walakin 3andهم **static install script** (kickstart.sh) li kaydowwez binaries jahzين w kaydirhom install f l machine - had la7al kaeb9a "bناء l image b rasna" (7it 7na li kandiro download w install dakhel Dockerfile dyalna, bhal li dernا m3a WordPress b wget dyal wp-cli/wordpress.tar.gz), machi pulling docker image jahza mn Docker Hub (li howa l ممنوع).

Khtawat:
1. `FROM debian:bookworm`.
2. Install dependencies (`curl`, `ca-certificates`, ...).
3. `RUN curl -Ss https://.../kickstart.sh | bash -s -- --dont-wait --disable-telemetry` (install non-interactif). *(Nchecki l script b `--dry-run` 9bel, w n-freezi version ila khassni pour stabilité).*
4. `EXPOSE 19999`.
5. `CMD` khassha tddir netdata **f foreground** (netdata b default kaydir daemon f background - khass nzido flag/config bach yeb9a f foreground, bhal `NETDATA_LISTENER_BACKLOG` walla l fichier `/etc/netdata/netdata.conf` b `daemon = no` ila kayn, walla n-lanciw `/usr/sbin/netdata -D` - `-D` kate3ni "don't fork/daemonize"). Had nou9ta muhima bzaf bach ma nsta3mlouch trickممنوع bhal `tail -f`.

### 4.3 Chno ghadi yraqeb Netdata? (limitation muhima)
7it l projet **kaman3 `network: host`**, Netdata ghadi ykon dakhel `inception_net` ghi, w ma ghadich yeqder yshouf **kolla** l host machine b nafs l 3omq (bhal les interfaces réseau dyal l host). Bach neqdro nraqbo l **containers** (li houwa l muhim l na l bonus), khassna:
- N-montiw (bind mount, machi named volume - hadchi غير haja dyal data, howa access l OS stats) had les dossiers b **read-only**:
  - `/var/run/docker.sock:/var/run/docker.sock:ro` (bach netdata yشوف les containers li khaddamin, CPU/RAM dyalهم).
  - `/proc:/host/proc:ro`
  - `/sys:/host/sys:ro`
  - `/etc/os-release:/host/os-release:ro`
- **Nuqta dyal securité li khassني n-mentioniha f defense**: `docker.sock` kayeqtي access quasi-root l docker daemon. Pour hadchi:
  - Nmontiwh **read-only** (`:ro`).
  - N9oulo b clair f README/defense li hadchi howa trade-off ma3roud (monitoring vs. surface d'attaque), w n9tre7o li f production 7a9i9iya kaykono des solutions bhal `cadvisor` + access limité, walla netdata b permissions mqallsa.

### 4.4 Dashboard - kifash n-wsslo lih?
- Port `19999` n-khrjoh l host (`ports: - "19999:19999"`), bhal static-site.
- Optionnel (bonus dyal bonus): n7ttiw basic-auth quddam netdata (b nginx reverse-proxy) bach makol chi 7ad yeqder ydkhol l dashboard - had l7aja n9dro ngoulوها f defense b7al amélioration mستقبلية ila l corrector s2al.

## 5. Service 4: Adminer (Web-based DB admin tool)

### 5.1 3lash Adminer?
Howa item mستقل f l liste dyal subject ("Set up Adminer"). Adminer howa **fichier PHP wa7ed ghi** (single-file), khفيف bzاف muقارنة m3a phpMyAdmin, kayعطيك interface web bsita bach tشوف/تbدل l base `wordpress` (jadawel, rows, structure...) bla matدخل l container `mariadb` ب CLI kolla marra. Muفيد bzaf pour debug w pour l defense (t9der tورري l corrector data li kayn f DB b UI).

### 5.2 Dockerfile (`srcs/requirements/bonus/adminer/Dockerfile`)
Khtawat:
1. `FROM debian:bookworm` (walla alpine).
2. `apt-get install -y php8.2-cli php8.2-mysqli` (ghi `php-cli`, machi php-fpm - Adminer sghir bzaf, ma khassoش nginx wla fpm جnبو).
3. `RUN wget -q https://www.adminer.org/latest.php -O /var/www/html/index.php` - njيبو l fichier officiel dyal Adminer b download (bناء l image b rasna, machi pulling docker image jahza).
4. `WORKDIR /var/www/html`.
5. `EXPOSE 8080`.
6. `CMD ["php", "-S", "0.0.0.0:8080", "-t", "/var/www/html"]` - had serveur PHP li mbني f PHP nafso (`php -S`), khدام f foreground b default, howa l process principal dyal container (mashi hack/trick - howa exactement kifash Adminer khassha تخدم).

### 5.3 Volume w connection l MariaDB
- **Ma khassoش volume**: Adminer stateless kamlin, ghi fichier PHP wa7ed, ma3ndoش data يخزنها.
- Connection: Adminer 3andha login page (Server / Username / Password / Database) - kanktbو `mariadb` f "Server" (smiyat service f `inception_net`), w l user kayeddخل b yddو l credentials (mesalan `wp_user` + password mn `secrets/db_password.txt`, walla root b `db_root_password.txt`). **Ma khassenaش n-hardcodiw walo f Adminer nafso** - howa ghi interface, l authentification kat-dir manuellement mn l user.

### 5.4 docker-compose w Test
- Service `adminer`: `build`, `image: adminer`, `container_name: adminer`, `restart: always`, `depends_on: [mariadb]`, `networks: [inception_net]`, `ports: ["8082:8080"]`.
- Test: nemشيو l `http://<ip-vm>:8082`, ndkhلو Server=`mariadb`, User=`wp_user`, Password= (mn secret file), Database=`wordpress` -> khass n-shوfو jadawel `wp_posts`, `wp_users`, `wp_options`...

## 6. Service 5: FTP Server (mربوط b volume dyal WordPress)

### 6.1 3lash FTP?
Subject katqol b clair: "Set up a FTP server container **pointing to the volume of your WordPress website**". Ya3ni had container khass ykon 3andha access l **nafs named volume `wp_data`** li fiha les fichiers dyal WordPress (themes, plugins, uploads, `wp-config.php`...), bach chi wا7ed (developer/admin) يقدر يدير transfer دyal fichiers b client FTP (bhal FileZilla) bla ma يدخل l container ب `docker exec`.

### 6.2 Dockerfile (`srcs/requirements/bonus/ftp/Dockerfile`)
Khtawat:
1. `FROM debian:bookworm`.
2. `apt-get install -y vsftpd` (Very Secure FTPD - klasik w khفيف, kayn f repos dyal Debian b rasu, ma khassoش pull image jahza).
3. `COPY conf/vsftpd.conf /etc/vsftpd.conf` - config muhima:
   - `listen=YES`
   - `anonymous_enable=NO` (khtar - ma bghinaش connections bla authentification).
   - `local_enable=YES` w `write_enable=YES`.
   - `chroot_local_user=YES` (l user FTP يبقى محبوس f dossier dyalو ghi, ma يقدرش يطلع يشوف باقي l filesystem dyal container - securité muhima).
   - `pasv_enable=YES` + `pasv_min_port=30000` / `pasv_max_port=30009` (passive mode, khass n-exposiw had range f docker-compose).
4. `COPY tools/entrypoint.sh /entrypoint.sh` - f entrypoint:
   - `useradd` l user FTP (mesalan `ftpuser`) ila مازال ماكاينش.
   - Password dyalو ma khassoش يكون hardcoded f Dockerfile: `echo "ftpuser:$(cat /run/secrets/ftp_password)" | chpasswd` (b Docker secret, bhal `db_password`).
   - `chown -R ftpuser:www-data /var/www/html` (walla UID/GID matching m3a `www-data` li deja kayست3مل f wordpress container, bach l bدلات دyal FTP يبانو مباشرة f site w l3aks).
5. `EXPOSE 21 30000-30009`.
6. `CMD ["vsftpd", "/etc/vsftpd.conf"]` - vsftpd b default kaydوز f foreground ki ttlansa direct (mashi service systemd li kayدير daemonize), pas de hack.

### 6.3 Volume
- **Ma khassoش volume jdid** - had l point muhim: FTP khass "**tpointi**" l volume li deja kayn `wp_data` (nafso li mشترك bin `nginx` w `wordpress`), machi named volume خاص biha.
- F docker-compose: `volumes: - wp_data:/var/www/html` (nafs mount path li 3and wordpress).

### 6.4 docker-compose w Secrets
- Service `ftp`: `build`, `image: ftp`, `container_name: ftp`, `restart: always`, `depends_on: [wordpress]` (bach l volume ykon feh contenu 9bel matبدا ftp), `volumes: [wp_data:/var/www/html]`, `secrets: [ftp_password]`, `networks: [inception_net]`, `ports: ["21:21", "30000-30009:30000-30009"]`.
- `secrets:` f top-level dyal `docker-compose.yml`: `ftp_password: file: ../secrets/ftp_password.txt` (bnafs style li `db_password`).

### 6.5 Nuqta dyal Securité l Defense
FTP (l classique, machi FTPS) kayebعث **username/password b clair, bla chiffrement**, khلاف SSH/SFTP. Hadi limitation ma3روفa dyal protocole nafso, machi bug. F defense n9der نقول:
- Subject katطلب ghi "FTP server", w vsftpd b config bسيطة كافية l requirement.
- **Amélioration ممكنة** (bonus dyal bonus): تفعيل `ssl_enable=YES` f vsftpd (FTPS, ب certificate bhal li دايرين f nginx) بach ykon transfer mشفر. N9dro نديروها ila bغينا نزيدو نقطة قوية f defense.

### 6.6 Test
- `ftp <ip-vm>` (walla FileZilla b host/port/user/pass) -> ndkhol b `ftpuser` + password mn `secrets/ftp_password.txt`.
- Khass n-shوfو nafs les fichiers li kayn f WordPress (`wp-content/`, `wp-config.php`, themes, plugins...).
- Njarreb n-uploadi test file (mesalan sغير taswira f `wp-content/uploads/`) w n-check-ha تbان f site l 7a9i9i (via `https://meryem.42.fr`) - hadchi kaywri li l volume mشترك 7a9i9atan bin ftp w wordpress/nginx.

## 7. Tbdilat li khassni ndir f `srcs/docker-compose.yml`

Ghadi nzido had les 3 services (ta7t comment `# ---- BONUS ----`):

```yaml
  redis:
    build: ./requirements/bonus/redis
    image: redis
    container_name: redis
    restart: always
    networks:
      - inception_net

  static-site:
    build: ./requirements/bonus/static-site
    image: static-site
    container_name: static-site
    restart: always
    ports:
      - "8080:8080"
    networks:
      - inception_net

  netdata:
    build: ./requirements/bonus/netdata
    image: netdata
    container_name: netdata
    restart: always
    ports:
      - "19999:19999"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
      - /proc:/host/proc:ro
      - /sys:/host/sys:ro
      - /etc/os-release:/host/os-release:ro
    networks:
      - inception_net

  adminer:
    build: ./requirements/bonus/adminer
    image: adminer
    container_name: adminer
    restart: always
    ports:
      - "8082:8080"
    networks:
      - inception_net
    depends_on:
      - mariadb

  ftp:
    build: ./requirements/bonus/ftp
    image: ftp
    container_name: ftp
    restart: always
    volumes:
      - wp_data:/var/www/html
    secrets:
      - ftp_password
    ports:
      - "21:21"
      - "30000-30009:30000-30009"
    networks:
      - inception_net
    depends_on:
      - wordpress
```

W f `secrets:` top-level dyal `docker-compose.yml`, nzido:
```yaml
secrets:
  ftp_password:
    file: ../secrets/ftp_password.txt
```

W f service `wordpress` li deja kayna, nzidو:
```yaml
    depends_on:
      - mariadb
      - redis
```

**Fine 7atta khessni nzid `docker-compose.bonus.yml` mnfsel?** La khassenا - subject had l version ma katehki 3la separate bonus compose file, w Makefile deja kayqol "build Docker images using docker-compose.yml" (wa7ed ghi). Ghادi nkhaliw kolshi f nafs `docker-compose.yml`, ghi taht comment bin le sections. Sahel w wadeh l corrector.

## 8. `.env` w `secrets/` - wach kayn 7aja jdida bghat tkon secret?

- `.env` (non-confidentiel): nzido `REDIS_HOST=redis` (w `REDIS_PORT=6379` ila bghiti explicite).
- **Redis w Netdata f had l setup 3andhomch password** (7it houma dakhel network privé, ma khrjinsh l internet mباشرة ghير b ports li 7na 7ddedna). Pour hadchi, **ma khassenaش nzido secret jdid** l `secrets/` folder l had les 2 services.
- Ila bghiti tzid securité (recommandé pour bonus dyal bonus): n9dro nzido `requirepass` l Redis config, w npoutiw password dyalو f `secrets/redis_password.txt` + Docker secret, bhal li dayrين m3a `db_password`. **Hadi optionnelle, walakin katzid points f defense (kat-wri fhem dyal secrets vs env vars, li subject katal7e7 3lih f README).**
- **Adminer** khدام bnafs credentials dyal MariaDB li deja kaynين f `secrets/` (`db_password.txt` / `db_root_password.txt`) - l user kayktbهم mباشرة f login page dyal Adminer, pas besoin de nouveau secret.
- **FTP** 3andha secret jdid **ijbari**: `secrets/ftp_password.txt` (w `ftp_password` f `docker-compose.yml`). Had wa7ed khass ykon secret machi env var, 7it howa 7a9i9atan password li kayeqdر chi 7ad ydkhol bih l fichiers dyal site - nafs logique li subject katal7e7 3liha ("no password must be present in your Dockerfiles").

## 9. `Makefile` - wach khass tbdil?

Ghaliban **la**, 7it `all:` target deja kaydir `docker compose up -d --build` li ghadi yb ni w yshaghal automatiquement les services jodod machi f docker-compose.yml. Ghi ila zdna volume jdid b bind mount (mesalan `netdata_data` ila bghiti persistence dyal history), khass nzido mkdir dyalo:
```makefile
all:
	mkdir -p $(DATA_DIR)/mariadb $(DATA_DIR)/wordpress $(DATA_DIR)/netdata
	$(COMPOSE) up -d --build
```
(w nzido `$(DATA_DIR)/netdata/*` f `fclean` tani).

**Adminer w FTP ma khassهمش mkdir jdid** f Makefile: Adminer stateless (walou ma kaykhezzen), w FTP kaست3مل nafس volume `wp_data` li deja mخلق (mchترك m3a wordpress/nginx).

## 10. Documentation - README / USER_DOC / DEV_DOC

Subject katal7e7 bzaf 3la documentation. Khass:
- **README.md**: nzido section "Bonus" tqol chno houma les 3 services, w 3lash 5tarna Netdata (justification).
- **USER_DOC.md**: nzido kifash l user yeqder:
  - Ywsel l static-site (`http://<IP>:8080`).
  - Ywsel l netdata dashboard (`http://<IP>:19999`).
  - Ywsel l adminer (`http://<IP>:8082`) w ydkhol l MariaDB.
  - Ydir connection FTP (`ftp <IP>`) bach يشوف/يبدل fichiers dyal WordPress.
  - Ychecki wach Redis khdam (`wp redis status`).
- **DEV_DOC.md**: nzido kifash developer y-build/y-debug had les 3 services jodod, w fin l7et les fichiers dyalهم.

## 11. Checklist Finale dyal Test (9bel matgol "khlast")

- [ ] `make re` -> les 8 containers (`nginx`, `wordpress`, `mariadb`, `redis`, `static-site`, `netdata`, `adminer`, `ftp`) f l 7ala `Up`.
- [ ] `docker exec redis redis-cli ping` -> `PONG`.
- [ ] `docker exec wordpress wp redis status --allow-root` -> `Connected` / `Status: Connected`.
- [ ] `https://meryem.42.fr` mazal khdam mzyan bhal 9bel (bonus ma khassoش ykassar mandatory!).
- [ ] `http://<ip-dyal-vm>:8080` kaywri l page static (HTML/CSS).
- [ ] `http://<ip-dyal-vm>:19999` kaywri dashboard dyal Netdata, w kayban fiha les containers.
- [ ] `http://<ip-dyal-vm>:8082` kaywri login page dyal Adminer, w b `mariadb`/`wp_user`/password mn secret ndkholو w nchوfو jadawel WordPress.
- [ ] `ftp <ip-dyal-vm>` (walla FileZilla) b `ftpuser`/password mn `secrets/ftp_password.txt` -> ndkhol w nchouf nafs les fichiers dyal `wp-content` (upload test file w nchecki tban f site).
- [ ] `docker kill redis` (walla netdata, static-site, adminer, ftp) -> `restart: always` khass y-re-lanciهم automatiquement.
- [ ] `docker compose down` (bla `-v`) mnba3d `docker compose up` -> data mazal kayn (WordPress w MariaDB mazal khadmin bla mochkil).
- [ ] Rani ma sta3malt walou "hacky" (bla `tail -f`, bla `sleep infinity`, bla `network: host`, bla `--link`).
- [ ] `image:` w `container_name:` dyal koulla service bnafs smiyto.
- [ ] Hta password/secret ma kayn f Dockerfile wla f git history (checki b `git status` + `git diff` 9bel commit).

## 12. Roadmap - Tertib li Kan9tare7 Ndiro Bih

1. Nchecki mandatory 100% khdam (section 0).
2. Ndir branch `bonus` w dossier `srcs/requirements/bonus/`.
3. **Redis f l wa7el**: Dockerfile + conf + docker-compose + entrypoint dyal wordpress (plugin) + test. (Hada howa l aktar muhim 7it howa mn les options li subject katqtare7hom b nafso.)
4. **Static-site**: Dockerfile + HTML/CSS + docker-compose + test.
5. **Adminer**: Dockerfile + docker-compose + test (login w chouf jadawel).
6. **FTP**: Dockerfile + vsftpd conf + secret jdid (`ftp_password`) + docker-compose (volume `wp_data` mshترك) + test.
7. **Netdata**: Dockerfile + docker-compose (volumes read-only) + test + justification l defense.
8. Documentation (README/USER_DOC/DEV_DOC).
9. Checklist finale (section 11) kaملة.
10. Commit + review bl 3in 9bel push (bla secrets, bla `latest` tag, bla fichiers zaydin ma7tajinch).

---

*Melاحظa akhira: had plan howa l base ghi. F kola khtwa n9dro nbedlo chi detail (mesalan smiyat service, ports, walla structure dyal fichiers) 7sb chno ghadi nal9aw m3a l implementation l 7a9i9iya.*
