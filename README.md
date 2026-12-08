# stack-ntfy

[ntfy](https://ntfy.sh) as a stack for
[homelab-ngx](https://github.com/homelab-ngx/homelab-ngx).

Built from nixpkgs (`ntfy-sh`), listening on port 2586 behind Caddy with
`behind-proxy` enabled (`X-Forwarded-For`). Users, access rules and tokens live
in SQLite at `/var/lib/ntfy-sh/user.db`. Cached messages (`cache-file.db`, 12
hours by default) and cached attachments (`attachments/`, 3 hours by default)
live beside it.

## Access control

The server starts with `auth-default-access` set to `deny-all` and self-signup
off. Clients must authenticate to publish or subscribe, and the web app asks
for a sign-in. ntfy has no OIDC sign-in, so the stack defines no OIDC
variables.

On the first start, if `ADMIN_PASSWORD` is unset and no admin account exists,
the stack creates `admin` with a random password and writes it to
`/var/lib/ntfy-sh/first-admin-password` inside the stack. Change that password
under Account in the web app and delete the file, or set `ADMIN_PASSWORD` and
restart `ntfy-sh.service` (which updates `admin`'s password and removes the
file). While `ADMIN_PASSWORD` stays set, each restart of `ntfy-sh.service`
applies that password to `admin`. Existing access tokens stay valid when the
password changes.

For scripts, mobile apps and homelab-ngx's own notification channels (under
Settings > Notifications), create an access token in the web app under Account
> Access tokens, or inside the stack shell:

```sh
runuser -u ntfy-sh -- ntfy token add admin
```

Manage extra accounts and per-topic permissions from the stack shell:

```sh
runuser -u ntfy-sh -- ntfy user add alice
runuser -u ntfy-sh -- ntfy access alice alerts read-write
runuser -u ntfy-sh -- ntfy access '*' status write-only
```

To open topics to unauthenticated clients on your private network instead, set
`AUTH_DEFAULT_ACCESS` to `read-write`, `read-only` or `write-only` and restart
the stack.

## Phone push (iOS)

Phone push through ntfy.sh's upstream relay for instant iOS notifications is
optional and off unless `UPSTREAM_BASE_URL` is set. When unset, no poll
requests leave the server.

To enable iOS instant delivery, set `UPSTREAM_BASE_URL` to `https://ntfy.sh`
(and `UPSTREAM_ACCESS_TOKEN` if the upstream server requires one) and restart
the stack. On each published message, ntfy sends a poll request containing the
message ID and a SHA-256 hash of the topic URL to the upstream relay so Apple
Push Notification service wakes the iOS app. The app still fetches the message
body directly from your server's `base-url` (`https://ntfy.<your domain>`, or
`BASE_URL` if set), so the phone must be able to reach that address over your
network or VPN. On Android, the ntfy app connects directly to your server
without an upstream relay.

## Backup and restore

`ntfy-dump.service` copies `/var/lib/ntfy-sh/user.db` to
`/var/backup/ntfy-sh/user.db` with SQLite's online backup API. Cached messages
in `cache-file.db` and temporary files in `attachments/` are not backed up.

To restore from a backup copy of `user.db`:

1. Stop `ntfy-sh.service`: `systemctl -M ntfy stop ntfy-sh.service`.
2. Copy `user.db` into `/var/lib/ntfy-sh/user.db` and remove any old `user.db-wal` and `user.db-shm`.
3. Start `ntfy-sh.service`: `systemctl -M ntfy start ntfy-sh.service`.

`ntfy-sh.service` resets ownership of `/var/lib/ntfy-sh/user.db` to `ntfy-sh`
when it starts.

## Getting started

1. Add the stack: `homelab stacks add github:homelab-ngx/stack-ntfy`, or Add stack on the dashboard's Stacks page.
2. Optionally set `ADMIN_PASSWORD` on the stack's page before the first start.
3. Approve the route grant and start the stack.
4. Open `https://ntfy.<your domain>` and sign in as `admin` using `ADMIN_PASSWORD` or `/var/lib/ntfy-sh/first-admin-password`.
5. Create an access token under Account > Access tokens for your clients and notification channels.

<!-- manifest:start -->
<!-- Made from homelab-stack.json. Change the manifest, not these lines. -->

ntfy push notification server over HTTP.

## Services

- [ntfy](https://ntfy.sh) (`ntfy-sh.service`): Send push notifications to your phone or desktop using PUT/POST.

## Grants

You approve each of these before the stack starts.

- Route: `ntfy.<your domain>` to port 2586 in the stack. ntfy web app and HTTP API.

## Variables

| Name | Kind | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `ADMIN_PASSWORD` | secret | no |  | Password for the admin account. Unset at the first start, the stack makes a random one and writes it to /var/lib/ntfy-sh/first-admin-password. |
| `AUTH_DEFAULT_ACCESS` | env: `deny-all`, `read-only`, `write-only`, `read-write` | no |  | Access for clients that do not sign in. Defaults to deny-all. |
| `BASE_URL` | env | no |  | External URL for ntfy, such as https://ntfy.example.com. Defaults to https://ntfy.<your domain>. |
| `UPSTREAM_BASE_URL` | env | no |  | Upstream ntfy server for iOS push notifications, such as https://ntfy.sh. Unset, no poll requests leave the server. |
| `UPSTREAM_ACCESS_TOKEN` | secret | no |  | Access token for UPSTREAM_BASE_URL, when that server requires authentication or rate-limits anonymous requests. |

## Backup

The stack recommends these folders. None is backed up until you add it to a backup.

- User database copy: `/var/backup/ntfy-sh` in the stack.

A backup run starts `ntfy-dump.service` in the stack and waits for it before it copies.

## Health

An update is kept when all of this holds, and rolled back when it does not.

- `ntfy-sh.service` is active.
- Port 2586 answers at `/v1/health`.

Manifest version 1.1, built with nixpkgs `nixos-unstable`. Runs on [homelab-ngx](https://github.com/homelab-ngx/homelab-ngx).

<!-- manifest:end -->

## License

MIT, see [LICENSE](LICENSE).
