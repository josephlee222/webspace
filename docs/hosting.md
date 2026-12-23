# Hosting wsd

How to run wsd on the internet: HTTPS, reverse proxies, the admin page, what it serves, limits, bans and its optional features.

**For:** hosts running wsd for others to visit.

Clients open public spaces only over `https://`, so a hosted wsd needs a
certificate. There are three ways to get one; pick the first that fits.

| Setup | When | wsd.toml |
| --- | --- | --- |
| **Built-in ACME** | wsd is the only web server on the machine and ports 80/443 are free | `[tls] acme = true` |
| **Certificate files** | you already renew certificates with another tool (certbot, acme.sh, a company CA) | `[tls] cert_file`, `key_file` |
| **Reverse proxy** | the machine already runs Caddy, nginx, Traefik or Coolify, or you use Cloudflare Tunnel | no `[tls]`; `[realtime] trust_proxy = true` |

A LAN or a test machine can serve plain HTTP (no `[tls]`): the client opens
`http://` addresses for local and private hosts.

## Built-in ACME (Let's Encrypt)

```toml
data_dir = "./spaces"

[tls]
acme = true
domains = ["spaces.example.com"]   # every name clients use; DNS must point here
email = "you@example.com"          # optional: expiry and policy mail from the CA
# cache_dir = "certs"              # default, next to wsd.toml: keep it between restarts
# listen = ":443" and http_listen = ":80" are the defaults with [tls]
```

On start wsd asks the CA for each domain in the background, then renews
about 30 days before expiry, with no restart. It proves it owns the name with
TLS-ALPN-01 on port 443 or HTTP-01 on port 80, so at least one of them must be
reachable from the internet. Port 80 also redirects every other request to
HTTPS; set `http_listen = "off"` to close it (then 443 must be reachable).

`cache_dir` holds the ACME account key and the certificates. Keep it (a
volume, in a container): without it every restart orders new certificates
and soon hits [Let's Encrypt's rate limits](https://letsencrypt.org/docs/rate-limits/).
To try the setup without those limits, point `directory_url` at the staging
CA, `https://acme-staging-v02.api.letsencrypt.org/directory` (browsers and the
app do not trust staging certificates).

Ports below 1024:

| OS | What to do |
| --- | --- |
| Linux | `sudo setcap cap_net_bind_service=+ep ./wsd` once per binary, or `AmbientCapabilities=CAP_NET_BIND_SERVICE` in a systemd unit; never run wsd as root |
| Windows | nothing; allow wsd through Windows Defender Firewall when asked |
| macOS | nothing (10.14 and later let any user listen on 80 and 443) |

## Certificate files

```toml
[tls]
cert_file = "/etc/letsencrypt/live/spaces.example.com/fullchain.pem"
key_file = "/etc/letsencrypt/live/spaces.example.com/privkey.pem"
```

wsd checks both files once a minute and serves a renewed pair without a
restart; a broken or half-written pair is ignored until the next check.
`cert_file` must hold the full chain. Port 80 redirects to HTTPS as above.

## Behind a reverse proxy

wsd serves plain HTTP on `listen` (default `:8080`) and the proxy terminates
TLS. Set `trust_proxy = true` so per-address limits use `X-Forwarded-For`.
The proxy must pass WebSocket upgrades on `/rt` and set `X-Forwarded-Proto`,
which wsd uses to hand out `wss://` room addresses.

Caddy (does both by default):

```
spaces.example.com {
	reverse_proxy 127.0.0.1:8080
}
```

nginx:

```nginx
location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;  # map $http_upgrade in http {}
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_read_timeout 120s;
}
```

Coolify and Traefik pass upgrades and forwarded headers already; see
[server/README.md](../server/README.md#hosting-coolify-docker) for the
Coolify settings. Cloudflare Tunnel: `cloudflared tunnel --url
http://localhost:8080`, with WebSockets on in the zone (the default).

## Admin page

`/admin` is a small web app with eight tabs, the same on a desktop (a side
rail) and a phone (a top bar with the tabs as pills):

- **Overview**: players now (and the peak today), open rooms, tick time
  against its budget, bandwidth, open reports, the last backup; the busiest
  rooms, health checks (saved data, stalled rooms, spaces that do not load or
  run without logic), **Message everyone** and the recent actions.
- **Rooms**: every open room; pick one to see its logic (variables, running
  timers, recent events, which you can filter and pause), its players (with
  their app version, ping and when they joined), its chat and saved data.
  **Message room…** writes to that room only; **Close room…** sends everyone
  in it back with your reason.
- **People**: who is online (search by name or key; Online, All, Banned,
  Staff); a person's card shows where they are, their app and ping, their ban
  and reports, their role, and their last chat, with **Message**, **Mute
  here…**, **Kick…**, **Ban…** and **Lift ban**. The bans list is below.
- **Builds**: every canvas of the open rooms, drawn as a small picture
  (block count, who builds, its label and owner, who last changed it), with
  **Clear…** for one that needs it (it empties for everyone at once), and below
  them the saved builds of each space: saved canvases and slots (a slot
  stored with `"player": true` shows its player), with **View** and
  **Delete…**. A saved canvas can only be deleted while its space has no
  open room, since the room holds its blocks; clear it from the room instead.
- **Reports**, **Saved data**, **Spaces** (each served space with its
  picture, status, people now, minimum app, size and access; with
  `[creator]` on, also the creator spaces, creators and invite links, see
  [Letting people make spaces](#letting-people-make-spaces)) and
  **Settings** (roles, **Reload config…**, this server, sign out).

**Reload config…** first lists what the new `wsd.toml` changes (spaces added
or removed, their access, roles, bans, home, redirects, the admin token)
and applies it only when you confirm. Kicks, bans, roles, mutes, messages,
closed rooms, reloads and saved data changes, from this page or a moderator
in the app, are listed under **Recent actions** (the last 200, kept until
wsd restarts). Ping is measured with a WebSocket ping every 10 seconds.

Who gets in:

- **The same machine**: open `http://localhost:8080/admin` (or the HTTPS
  address) on the server. Requests from loopback that carry proxy headers do
  not count, so a local reverse proxy does not open the page to everyone.
- **Anyone with the token**: set `[admin] token` (16 characters or more, for
  example from `openssl rand -base64 24`), open `https://spaces.example.com/admin`
  and sign in with it. The sign-in lasts 12 hours in an HTTP-only cookie
  (**Log out** ends it); five wrong tries in a minute from one address are
  refused for the rest of that minute. An old `/admin?token=<token>` link
  still works once: it signs in and drops the token from the address.
  Scripts send `Authorization: Bearer <token>`.
- From another machine without a token, use an SSH tunnel:
  `ssh -L 8080:localhost:8080 server`, then `http://localhost:8080/admin`.

In a container, requests come from the container network, not loopback, so
use a token. A changed token in `wsd.toml` takes effect when the file is
reloaded and signs everyone out.

The JSON API behind the page (`GET /admin/api/status`, `rooms`, `bans`,
`roles`, `mutes`, `reports`, `logic?space=<path>&instance=<n>`, `saved`,
`saved/players?space=&q=`, `saved/values?space=&key=`,
`saved/export?space=`, `saved/backup`, `stats`, `actions`, `reload/preview`,
`builds` (`?saved=1` adds saved builds), `builds/cells?space=&kind=&name=`;
`POST /admin/api/kick`, `ban`, `unban`, `role`, `mute`, `unmute`, `reload`,
`broadcast`, `message`, `close`, `reports/resolve`,
`saved/set`, `saved/reset`, `saved/import?space=&replace=1`, `builds/clear`,
`builds/delete`) needs the same
access, lists `[]` (never `null`) when a list is empty, and
every POST needs the header `X-WSD-Admin: 1`, which a form on another site
cannot send.

```
curl -H "Authorization: Bearer $TOKEN" https://spaces.example.com/admin/api/rooms
curl -X POST -H "Authorization: Bearer $TOKEN" -H "X-WSD-Admin: 1" \
     -d '{"key":"<base64url key>","minutes":60,"address":true,"reason":"spam"}' https://spaces.example.com/admin/api/ban
```

Bans keep a reason, who made them and when, and last until they run out
(`minutes` up to 30 days) or, with `"minutes": 0`, until lifted. They are
kept in the saved data file (`[store]`, on by default), so they outlast a
restart and ride in its backups; without a store they end when wsd
restarts, and a change that could not be saved answers with a `warning`.
`[realtime] banned` in `wsd.toml` still works for bans you want in the
config file.

Roles granted here (`POST /admin/api/role {"key", "role": "moderator" |
"owner" | ""}`) add to `[roles]` in `wsd.toml` and are kept the same way;
`""` takes a granted role back (a `wsd.toml` role changes only there).
`GET /admin/api/roles` lists both, each with its `source`.

A key costs nothing to make, so a ban can also block **the address** the key
last joined from (the "Also block their address" box, `"address": true`):
new keys from that connection are then refused too. Addresses are often
shared (a school, an office, a phone network), so keep these bans short. The
answer and the bans list show the address; lifting the key's ban lifts it.
Behind a reverse proxy, set `[realtime] trust_proxy = true`, or every ban
lands on the proxy.

**Message everyone** sends a line to every room (or one space, with
`"space": "/farm"`) as a chat from **Server**: `POST /admin/api/broadcast
{"text": "Restarting in 5 minutes"}`, up to 500 characters. When wsd stops
(Ctrl+C, `docker stop`), every room gets "Restarting, back in a moment" and
wsd waits up to 5 seconds for it to go out, under Docker's 10 second limit.

The overview shows live numbers from `GET /admin/api/stats`: players, rooms,
tick time (median and 95th percentile over the last 2048 ticks), snapshot
bytes per second, logic errors, saved data size, the last backup, uptime and
memory. `GET /admin/metrics` gives the same in Prometheus text format, with
the same access rules, for a scraper that sends the token.

## Health check and version

`GET /healthz` answers 200 `{"ok": true, "version", "store": "ok", "stalled": []}`
when wsd can serve, and 503 when the saved data store failed to open or a
room has gone 5 seconds without a tick (`stalled` names it, such as
`"/farm#1"`). It needs no token and shows nothing private. The images in
`deploy/` and `server/Dockerfile` use it as their `HEALTHCHECK` through
`wsd health` (they have no shell or curl); point any uptime monitor at it.

wsd reports its version in its log, the admin page, `/healthz` and
`wsd version`. A release build says the release (`0.4.0`); any other build
says the repository's `VERSION` with `-dev` and, when it knows it, the
commit (`0.4.0-dev+3f2a1bc`). The container images take `--build-arg
VERSION=0.4.0` for a release; Coolify passes the commit when "Include source
commit in build" is on.

`/healthz` is reserved, like `/api`, `/rt` and `/admin`: no space can be
served there.

## What wsd serves

wsd serves the files of each space folder, except `logic/` (the server's
rules, which can hold quiz answers) and **author files**, which answer 404:
`.py`, `.pyc`, `.vox`, `.blend`, `.blend1` and `.md` files, `voxspace.json`
and `__pycache__/`. The one exception is a `.vox` directly inside a
`blueprints/` folder: those are the blueprints of canvases, which apps draw as
outlines ([logic.md](logic.md#canvases)). So a space can be served straight from its source folder
without giving away a generator's secrets. `wsd validate DIR` lists the files
it will not serve.

## Building on the server

wsd builds voxel space sources itself, so a server needs no Python or
numpy to turn a `voxspace.json` and its `.vox` files into a space
([voxel-spaces.md](voxel-spaces.md#building-with-wsd)):

```sh
wsd build /srv/sources/garden --out /srv/spaces/garden
wsd build /srv/spaces/garden          # or build in place: the source folder is served as it is
```

Each build checks the source, keeps to the triangle and light budgets,
writes what the space serves, then checks the
result like `wsd validate` (exit 1 on any problem). In place, the author
files stay in the folder and wsd never serves them (above). With `--out`,
only what the space serves goes over. Builds take about a second for a
plaza-sized space; creator publishing ([below](#letting-people-make-spaces))
runs them one at a time.

Big models and JSON (`.glb`, `.gltf`, `.vrm`, `.bin`, `.json` over 1 KiB)
go out gzipped to clients that ask for it (`Accept-Encoding: gzip`), when
that saves at least a tenth. Each file is compressed once per version and
kept in memory (256 MiB at most, least recently used out). A request with
`Range` (a resumed download) gets the file as it is.

## Shared links

A space's address opened in a web browser (`https://example.com/plaza`)
shows a small page: the space's picture, title and description, **Play in this
browser**, **Open in the app** (the `webspace://` link) and a link to get the
app. Open Graph tags give chat apps a preview card. The app's Share
button shares this address, so a link works for people with and without
the app. To send the "Get 3D Webspace" link to your own builds:

```toml
[page]
app_url = "https://example.com/download"
```

The bare address (`https://example.com/`) opened in a browser lists every
space the server hosts: picture, title, description, **Play** and **Open in
app** links, the home space first, and a tag on spaces that need a password
or an invite. A space with `hidden = true` in its `[[space]]` entry, or one
whose files are broken, is left off (its address still works). Like the space page it is plain HTML with no scripts. Apps
asking for the same address still get the home space (below). To turn the
list off (browsers then follow the home redirect, or get 404 without one):

```toml
[page]
index = false
```

## Playing in a browser

Every released wsd carries the app for browsers, in its own version, and serves
it under `/_play` (`https://example.com/_play/plaza` starts in the plaza). There
is nothing to set up. A first visit downloads about 11 MB besides the space, and
the browser keeps it until the server is updated.

- **It needs https.** Browsers give a page the threads the app runs on only over
  a secure address, or on the same machine (`http://localhost:8080`). On plain
  http, for example over the local network, the pages offer only the installed
  app. A reverse proxy may hide the https from wsd; that works too.
- **A proxy must pass headers and bodies on as they are.** The page is isolated
  from other sites (`Cross-Origin-Opener-Policy` and
  `Cross-Origin-Embedder-Policy`), and its files are sent Brotli-compressed.
- **Files on other hosts** (`assetOrigins` in `space.json`) must allow it: that
  host has to answer with `Access-Control-Allow-Origin`. The installed app
  doesn't need this. `wsd validate` names the hosts to check.
- **Visitors with the app** can be the same person in a browser, with their coins
  and roles, by scanning a code there ([identity.md](identity.md#in-a-browser)).
  wsd passes the sealed answer on (`/api/handover`) and keeps none of it.
- **Portals to other servers**, and paths with a `[[redirect]]` to one, take the
  tab to that server's own page.

To offer only the installed app:

```toml
[web]
enabled = false
```

A wsd you build yourself has the browser app when `python tools/build.py web
--release` ran before ([web.md](web.md)); wsd says at start whether it does.
Images built straight from the repository, as Coolify does, download the one
last built for `main`.

## Space list for apps and sites

`GET /api/spaces` lists the same spaces as JSON, for the app's space list or
another site: `{"spaces": [{"path", "title", "description", "thumbnail",
"players", "min_app", "auth", "home"}]}`, home first, then by title.
`thumbnail` is a path on this server (`/plaza/thumb.jpg`) or empty,
`players` counts everyone in the space's rooms right now and `auth` is
`"open"`, `"password"` or `"allowlist"`. It sends `Access-Control-Allow-Origin: *`
and leaves hidden and broken spaces out.

The app (0.4.0) shows this list on its start page for the last server you
visited ("Spaces on play.example.net", with how many people are in each now)
and in the site panel inside a space ("Spaces on this server"). It keeps the
last answer and the pictures on the device, so the list still shows offline.

## Home space

A visitor who types only your server's name (`example.com`, or a `webspace://example.com` link) lands on the home space:

```toml
home = "/plaza"
```

wsd answers an app at the bare address with a redirect (307) to `/plaza`, so every app version follows it and the address bar then shows the space's own address. A web browser gets the space list instead (see above), unless `[page] index = false`. Only `/` moves; a space served at `/` itself (`[[space]] path = "/"`) wins over `home` and the list.

## Crash reports

Apps send crash reports only to a server their user names in Settings > About, and only after turning reports on. To receive them on yours:

```toml
[crash]
enabled = true
dir = "crash"        # next to wsd.toml; one JSON file per report
max_reports = 1000   # the oldest are deleted past this
per_hour = 10        # per client address
```

Each report holds the app version, OS, device model, renderer and the last 64 KB of the app's log; wsd logs one line per report. The format is in [protocol.md](protocol.md#crash-reports).

## Shared avatars

People who imported their own avatar (Settings > You > Avatar > Import) can show it to everyone in a room on your server. The app uploads the file with its room session token; others fetch it by its SHA-256. Off by default:

```toml
[avatars]
enabled = true
dir = "avatars"      # next to wsd.toml; one <sha256>.glb per avatar
quota_mb = 512       # least recently used files are deleted past this
per_hour = 20        # uploads per person and per client address
```

Every upload must hash to its name and fit the phone budget in [avatars.md](avatars.md#what-you-can-import) (8 MB, 32 000 triangles, 4 textures up to 2048 px, 8 materials, 128 bones, 32 spring chains); anything else is refused with the reason. Fetching needs no token: a file is only reachable by a hash that only the people in a room learn, and answers are `Cache-Control: immutable`, so any HTTP cache in front of wsd can keep them. Without `[avatars]`, people wear the default built-in avatar on your server.

In the Docker image the writable folder is `/data`: set `dir = "/data/avatars"` and mount a volume at `/data` to keep the files across deploys (without one, apps upload again after a redeploy).

## Saved data

Spaces whose rules save variables ([logic.md](logic.md#saved-data)), like a farm's coins and plots, keep them in one file that wsd opens the first time it needs it: when such a space opens a room, or for the first join or ban, since bans, granted roles and mutes are kept there too:

```toml
[store]
path = "logic.db"    # default: logic.db in data_dir; relative paths are next to wsd.toml
max_mb = 16          # saved data of one space; past it, new players play unsaved
backup_dir = "backups"   # optional: a copy of the file every backup_every_hours
backup_every_hours = 24  # default 24
backup_keep = 14         # newest copies kept; default 14
```

wsd writes changes every 2 seconds in one transaction, soon after a player leaves, when a space's last room closes, and on shutdown (Ctrl+C or SIGTERM, which `docker stop` sends), so a crash loses at most the last 2 seconds. The file is [bbolt](https://github.com/etcd-io/bbolt), safe against power cuts. Only one wsd can have it open; a second one waits 2 seconds and then runs its spaces without saving (the admin page shows the room's logic as "on, not saving").

In the Docker image the writable folder is `/data`: set `path = "/data/logic.db"` (and `backup_dir = "/data/backups"`) with a volume at `/data`, or saved data starts over on every deploy.

### Looking after saved data

- **Admin page, Saved data**: every space with saved data and its size; pick one to see and edit its room values, search its players by name or key id, edit or reset one player, export the space as a JSON file (`webspace-saved/1`), import one (into the same or another path), reset the whole space, and download a backup of the file. Edits keep a value's kind (a number stays a number). A room value edited while the space is open reaches its rooms at once; players who are in a room, and spaces with an open room, can't be reset or imported into, because their rooms hold the values.
- **Backups**: with `backup_dir` set, wsd copies the file there while rooms keep running (named `logic-YYYYMMDD-HHMMSS.db`, UTC) and keeps the newest `backup_keep`. A copy is a whole store file: to restore, stop wsd and put the copy in place of `path`.
- **`wsd data`**, on the server's own command line, reads the same config (`--config`, `WSD_CONFIG` or `./wsd.toml`) or a file (`--store FILE`):

  ```
  wsd data list                         # spaces, sizes, players
  wsd data players /farm ann            # search by name or key id
  wsd data show /farm [KEY]             # room values, or one player's
  wsd data export /farm farm.json
  wsd data import /farm farm.json [--replace]
  wsd data reset /farm [--player KEY] --yes
  wsd data backup copy.db
  wsd data canvas list /yard            # saved build canvases and slots
  wsd data canvas export /yard bench1 bench1.vox [--slot] [--canvas NAME]
  wsd data canvas clear /yard bench1 [--slot] --yes
  ```

  `canvas export` writes a MagicaVoxel file with the canvas's palette when the config finds the space's files (a slot takes its colours from `--canvas NAME`), so a visitor's build can become part of a space.

  While wsd runs it holds the file: `export` and `backup` then go through the admin page on the same machine (no token needed there, or the config's `[admin] token`); the others ask you to use the admin page or stop wsd.

Before you deploy changed rules, `wsd validate --saved logic.db --as /farm samples/farm` says what they will do to the data already saved: values whose kind changed reset to their start values, and `saved_renames` moves data to new names. It needs a copy of the file, since a running wsd keeps it locked.

## Letting people make spaces

People you name can make voxel spaces in the app and publish them on your
server: no files to copy, no Python, no redeploy (0.4.0). It is off until
you turn it on:

```toml
[roles]
creator = ["<key>"]      # beside owner and moderator; invites add more

[creator]
enabled = true
dir = "creator"          # sources, drafts and revisions; next to wsd.toml
prefix = "/"             # creator spaces live under this path ("/make" puts them at /make/...)
spaces_per_creator = 5
source_mb = 32           # one space's source: voxspace.json, .vox files, panes, sounds
revisions_kept = 10      # published revisions kept per space (the live one always stays)
builds_per_hour = 20     # draft builds per creator
```

| Who | May |
| --- | --- |
| Owner (`[roles] owner`, or granted on the admin page) | Everything below, on every creator space, plus invites |
| Creator (`[roles] creator`, or an invite) | Make up to `spaces_per_creator` spaces under `prefix`; edit, test, publish, roll back and delete their own; choose their editors and who may remix them |
| Editor of one space | Edit, test and publish that space only |
| Everyone else | Visit published spaces; remix one whose creator lets them |

Spaces from `wsd.toml` and `data_dir` are never editable this way, and keep
their paths: a creator can't take an address that is in use (or `/api`,
`/rt`, `/admin`, `/healthz`).

**How a space goes live.** The app uploads the source by hash (only files
wsd doesn't have yet travel, so an edit usually sends one `.vox`). **Test
on server** builds it into a draft at `/<path>~draft`, which only the
space's editors can open: their app adds its creator token to the
downloads, its room is separate from visitors', and its saved data starts
empty and is thrown away with the room. The build report lists problems,
the triangle and download budgets, the oldest app the space lets in (from
the pieces it uses), and what the new rules do to the published space's
saved data. **Publish** renames the draft into a new revision and points
the address at it in one step, so a visitor never gets half a space; people
in the old one see "This space was updated" with Reload. Saved data carries
over. A publish says which revision it started from; if someone else
published since, it is refused, and nothing changes.

**Builds** run one at a time per server, each in its own `wsd` process at
low priority, stopped after 60 s, with its Go heap held near 1 GB
(`GOMEMLIMIT`), so a big build can't starve the rooms. Nothing a creator
uploads runs: the builder reads JSON, `.vox` files and the pictures,
sounds and avatars a space shows. Uploads take only those file types, with
short plain names (letters, digits, `.`, `_`, `-`); zips are checked for
paths, links and real sizes before anything is kept.

**Remixing.** Each space's creator chooses who may take a copy to go on
with: **nobody** (the default), **people allowed**, who ask with a short
message first, or **anyone**. A copy is the published revision's source,
never the draft, and never saved data or anything about players. Its first
credit names the space it came from, with the maker's name when they want
that, and the credits travel along, so a remix of a remix names both
(`credits` in [voxel-spaces.md](voxel-spaces.md)). A person has one open
request per space; after **Not now** they can ask again a week later, and
someone muted in the space can't ask. Closing a space to remixes stops new
copies; the ones already made stay with the people who made them. The
**Remixing** button on the Spaces tab shows and changes the same for any
space.

**Taking things down.** On the admin page's **Spaces** tab, every creator
space shows its address, creator, revisions and draft, with **Upload
source** (a zip of a voxel space folder: Goxel users and generator authors
can publish without the app), **Revisions** (make an older one live,
download any revision's source), **Delete** and, for 7 days after,
**Restore**. **Creators** lists who may make spaces; **Revoke** takes the
role away and their spaces offline in one step. **Make invite link** makes
a `webspace://<host>/_invite/<code>` link for one person, up to 10 or
anyone, lasting 1, 7 or 30 days, shown once as a link and a QR code. The
same from a shell, which a running wsd picks up within seconds:

```sh
wsd creator list                       # spaces, creators, open invites
wsd creator invite --uses 1 --days 7   # prints the link (host from tls.domains, or --host)
wsd creator add <key>                  # or revoke <key>, delete <id>, restore <id>
```

The folder holds `creators.json` (creators from invites, and the invites;
only a hash of each code), and per space `meta.json`, `remix.json` (who may
remix it, the open requests and the people allowed), the uploaded files by
SHA-256 in `blobs/`, the draft and each kept revision. Back it up with
`data_dir`.

**The API** (for the app; `docs/realtime.md` has the session handshake it
shares): `POST /api/create/session {"key"}` answers a nonce; the app signs
`webspace-create-v1\n<host>\n<nonce>` and `POST
/api/create/session/verify {"nonce", "signature"}` answers a token for an
hour. Every call then sends `Authorization: Bearer <token>`, and every
write `X-WSD-Create: 1`:

```
GET    /api/create/me                    role, quota, the spaces this key may edit
POST   /api/create/invite/redeem         {"code"}
POST   /api/create/spaces                {"path", "title"} -> the space
GET    /api/create/spaces/<id>           path, title, live revision, revisions, editors, draft and its report
PUT    /api/create/spaces/<id>/files     {"files": [{"path", "sha256", "size"}]} -> {"missing": [sha256...]}
PUT    /api/create/spaces/<id>/blobs/<sha256>   one missing file; then PUT files again
PUT    /api/create/spaces/<id>/zip       a zipped voxel space folder instead
POST   /api/create/spaces/<id>/draft     build -> the report
PUT    /api/create/spaces/<id>/stand_ins {"count": 0 to 7}: stand-in players in the draft's rooms, until the next build
POST   /api/create/spaces/<id>/publish   {"base": the live revision you started from (0: none)}
POST   /api/create/spaces/<id>/rollback  {"revision"}
PUT    /api/create/spaces/<id>/editors   {"editors": [keys]}
DELETE /api/create/spaces/<id>           offline now, removed after 7 days
GET    /api/create/spaces/<id>/source.zip[?revision=n]
PUT    /api/create/spaces/<id>/remix     {"who": "nobody", "allowed" or "anyone", "name": shown in credits, or ""}
POST   /api/create/spaces/<id>/remix/answer   {"key", "allow"}: Allow, Not now, or taking it back
```

Visitors use the space's address instead of its id, and need no role:

```
GET    /api/create/remix?path=/garden              title, maker's name, revision, who may remix it (no token needed),
                                                   and with a token where you stand: "may", "asked", "later" or ""
POST   /api/create/remix/ask                       {"path", "name", "message"} (200 characters)
DELETE /api/create/remix/ask?path=/garden          take the request back
GET    /api/create/remix/source.zip?path=/garden   the published source with its credits, for people who may
```

Errors are `{"error", "message"}` with `unauthorized` (sign in again),
`forbidden`, `not_found`, `conflict` (taken address, stale publish, nothing
uploaded or built yet), `limit` (a quota) or `busy` (a build is running).

## Roles and reports

People find each other's tag and person card by tapping a name, a people row or an avatar. On that card everyone can **Mute** and **Block** (both stay on their device) and **Report**. To give someone more say, put their public key in `wsd.toml`:

```toml
[roles]
owner = ["<key>"]
moderator = ["<key>", "<key>"]
```

Moderators can **Kick** a visitor out of a room and **Mute in this space** (nobody in that space gets their chat for 24 hours, or until unmuted; leaving and coming back keeps it, and so does a restart with a `[store]`); the admin page lists mutes and can set or lift them (`POST /admin/api/mute {"space", "key", "minutes"}`, `unmute`). Owners can do the same to moderators. Roles show as a chip on name tags, chat lines and people rows. The file is reloaded live, like the space list.

Reports are on by default: each holds the reason, an optional note and the room's last 20 chat lines, and appears in the admin page's **Reports** list, where you can mark it done. `[reports]` sets `enabled`, `per_hour` (per reporter, default 5) and `file` (JSON lines next to `wsd.toml`; the newest 500 are kept). A reporter's name never reaches the reported person.

The app calls these with its room token, which wsd still accepts for 24 hours after it expires as long as the person is in a room of that space:

```
GET  /api/roles      {"owner": [keys], "moderator": [keys]}
POST /api/moderate   {"action": "kick" | "mute" | "unmute", "key": target}
POST /api/report     {"key": target, "reason": "spam" | "harassment" | "inappropriate" | "cheating" | "other", "note": "..."}
```

Errors are `{"error", "message"}` with `unauthorized`, `forbidden` (your role does not outrank theirs), `not_found` (not in your room), `rate_limited` (30 moderator actions a minute) or `reports_off`.

## Space logic

A space with logic ([logic.md](logic.md)) keeps its rules, private variables and data files in a `logic/` folder inside the space folder. wsd never serves that folder, whatever the spelling of the request (`/plaza/logic/rules.json`, `/plaza/LOGIC/...`, `/plaza/logic./...` all answer 404), so a reverse proxy needs no extra rule. Do not copy `logic/` to a separate static host or CDN in front of wsd: that would publish the answers. `wsd validate` checks the logic files with the rest of the space. Logic needs wsd 0.2 or newer: wsd 0.1 serves `logic/` like any other folder ([compatibility.md](compatibility.md#logic-needs-a-matching-wsd)).

To see what a room's logic is doing, open the app's debug menu (Logic page)
while in the space: on a wsd you run on the same computer it asks
`/admin/api/logic` without a token; elsewhere paste the admin token there (the
app keeps it until it quits). The answer holds the room's whole state,
private variables included, and its last 50 events, so it needs admin access
like the rest of the API. Without it the page shows what the app was sent.

## See also

- [getting-started.md](getting-started.md): the first ten minutes, from download to a phone
- [compatibility.md](compatibility.md): upgrading wsd while older apps still visit
- [realtime.md](realtime.md): sessions, rooms and their limits in detail
- [releasing.md](releasing.md): where release binaries and images come from
