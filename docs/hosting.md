# Hosting wsd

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

`/admin` shows the served spaces, open rooms and their users, and run-time
bans; it can kick, ban for a while, lift bans and reload `wsd.toml` at once.

Who gets in:

- **The same machine**: open `http://localhost:8080/admin` (or the HTTPS
  address) on the server. Requests from loopback that carry proxy headers do
  not count, so a local reverse proxy does not open the page to everyone.
- **Anyone with the token**: set `[admin] token` (16 characters or more, for
  example from `openssl rand -base64 24`), then open
  `https://spaces.example.com/admin?token=<token>` once; the token moves into
  an HTTP-only cookie for 7 days. Scripts send `Authorization: Bearer <token>`.
- From another machine without a token, use an SSH tunnel:
  `ssh -L 8080:localhost:8080 server`, then `http://localhost:8080/admin`.

In a container, requests come from the container network, not loopback, so
use a token. The token is read at start-up; restart wsd after changing it.

The JSON API behind the page (`GET /admin/api/status`, `rooms`, `bans`;
`POST /admin/api/kick`, `ban`, `unban`, `reload`) needs the same access, and
every POST needs the header `X-WSD-Admin: 1`, which a form on another site
cannot send.

```
curl -H "Authorization: Bearer $TOKEN" https://spaces.example.com/admin/api/rooms
curl -X POST -H "Authorization: Bearer $TOKEN" -H "X-WSD-Admin: 1" \
     -d '{"key":"<base64url key>","minutes":60}' https://spaces.example.com/admin/api/ban
```

Bans made here last until they run out (at most 30 days) or wsd restarts. For
a lasting ban, add the key to `[realtime] banned` in `wsd.toml`.

## Shared links

A space's address opened in a web browser (`https://example.com/plaza`)
shows a small page: the space's picture, title and description, an
**Open in 3D Webspace** button (the `webspace://` link) and a link to get
the app. Open Graph tags give chat apps a preview card. The app's Share
button shares this address, so a link works for people with and without
the app. To send the "Get 3D Webspace" link to your own builds:

```toml
[page]
app_url = "https://example.com/download"
```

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
