# Meadowlark deployment

Deploying this fork onto a packaged LAM install (Debian/Ubuntu).

## What is in the fork

| Path | Purpose |
|---|---|
| `lam/style/700_meadowlark.css` | The theme. Loads after upstream's CSS because LAM sorts `style/*.css` alphabetically. |
| `lam/style/750_meadowlark-mobile.css` | Mobile overrides. The `750_` prefix puts it **after** `700_` — `700_meadowlark-mobile.css` would sort *before* it (`-` sorts before `.`) and lose. |
| `lam/lib/tools/userHelp.inc` | The User help tool: search a user, unlock the account, reset the password. |
| `lam/lib/tools/userHelpTool.inc` | Tool registration. |
| `lam/templates/tools/userHelp.php` | The tool's page. |
| `lam/lib/tools/9.0/` | The LAM 9.0 build of the same tool. 9.0's `parseHtml()` takes a fifth `$scope` argument that 9.8's does not, so the two builds cannot share a file. |
| `lam/templates/main.php` | Redirects to the User help tool after login. |
| `lam/config/config.cfg.sample` | `sessionTimeout`, `logLevel` and `passwordMinLength` as integers. |
| `deploy/apache/aduc-vhost.conf` | Apache vhost so `aduc.meadowlark.org` serves LAM. DNS for that name already points at the LAM host. |

## Install

On the LAM host, from a checkout of this fork:

```bash
sudo ./deploy/install-debian.sh
```

It backs up what it touches to `/root/lam-backup-<date>/`, installs the
theme and the tool, patches `templates/main.php`, fixes the int-typed
settings, configures Apache and restarts it.

## The aduc.meadowlark.org vhost

`aduc.meadowlark.org` already resolves to the LAM host, so without a vhost
the name lands on the catch-all (`000-default.conf`) and serves an empty
`/var/www/html`.

`deploy/apache/aduc-vhost.conf` gives that name LAM at the root:

```
http://aduc.meadowlark.org/             -> the LAM login page
http://aduc.meadowlark.org/lam/         -> the same, for older links
```

**It uses `DocumentRoot`, not `Alias /`.** An Apache alias only matches at a
path boundary, so `Alias / /usr/share/ldap-account-manager` matches the bare
root and nothing below it — `/templates/login.php` comes back 404 while
`/` returns 403. `DocumentRoot` maps the whole tree.

Both depths work because LAM builds its links relative to the page: it
works out the prefix by testing `is_file()` from the script's own
directory, so `templates/login.php` uses `..` either way and reaches the
webroot from `/templates/` as well as from `/lam/templates/`.

The vhost also adds `%{Host}i` to the access log through a named
`LogFormat`. `CustomLog` cannot carry the extra field inline — that is a
syntax error and Apache refuses to start.

**ufw blocks port 80 by default** on the LAM host, so the name resolves
but nothing reaches Apache. The install script opens it with
`ufw allow 80/tcp`, matching the existing 22 and 8080 rules.

## After a package upgrade

`apt upgrade` replaces the files the Debian/Ubuntu package owns:

- `/usr/share/ldap-account-manager/templates/main.php` — the landing page
- `/usr/share/ldap-account-manager/config/config.cfg.sample` — the int bug

The theme stylesheets and the User help tool are **not** package-owned, so
they survive untouched.

Re-apply the two lost pieces:

```bash
sudo ./deploy/reapply-after-upgrade.sh
```

## Why the Apache cache header

LAM links its CSS by fixed filename, so a browser can reuse a cached copy
of `700_*.css` after the file changed on disk. That makes a theme change
look like it did not apply even though the server is serving the new file.

`deploy/apache/lam-style-cache.conf` sets `Cache-Control: no-cache,
must-revalidate` on the style directory, which means "always revalidate":
the browser sends a conditional request and Apache answers `304` when
nothing changed, `200` with the new bytes when it did.

`mod_headers` has to be enabled for this to work — the script does it, but
on a hand-built config check `apache2ctl -M | grep headers` first. Without
the module the `<IfModule>` block does nothing *silently*.

## Notes for the record

**LAM's own `config.cfg.sample` has a bug on PHP 8.5.** It writes
`sessionTimeout`, `logLevel` and `passwordMinLength` as JSON strings while
`LAMCfgMain` declares them as `int`. `importData()` assigns the value
straight to the property, so PHP throws
`Cannot assign string to property LAMCfgMain::$sessionTimeout of type int`,
the session dies, and every page returns HTTP 500.

**LAM's mobile breakpoint is `40.0625em`** (641px). A Galaxy Z Fold is
673px wide unfolded, so it is *above* the breakpoint. The mobile stylesheet
therefore also matches on `(pointer: coarse)` — a touch device is a touch
device at any width.

**`templates/main.php` and `config.cfg.sample` are package-owned**, so
they are patched rather than replaced, and the patch is re-applied after
upgrades. The theme and the tool are new files and are not touched by an
upgrade.
