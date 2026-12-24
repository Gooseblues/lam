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
| `deploy/lam-vhost-helper` | Root helper that keeps Apache in step with LAM's `virtualHost` setting. |
| `deploy/cron.d/lam-vhost` | Cron job that runs the helper every minute. |
| `deploy/patch/apply-vhost-setting.py` | Adds the `virtualHost` setting to the packaged LAM. |

## Install

On the LAM host, from a checkout of this fork:

```bash
sudo ./deploy/install-debian.sh
```

It backs up what it touches to `/root/lam-backup-<date>/`, installs the
theme and the tool, patches `templates/main.php`, fixes the int-typed
settings, configures Apache and restarts it.

## The virtual host

The host name LAM is served under is a LAM setting, not a hand written
Apache file. It lives in LAM's configuration (`virtualHost` in `config.cfg`)
and is edited on the general settings page.

LAM runs as `www-data` and cannot write `/etc/apache2`, so it does not
write the virtual host itself. A small root helper reads the setting and
reconciles Apache with it:

| File | Purpose |
|------|---------|
| `deploy/lam-vhost-helper` | Root helper. Reads `virtualHost` from LAM's config, writes `/etc/apache2/sites-available/lam-vhost.conf`, checks it with `apache2ctl configtest` and reloads Apache. An empty setting removes the virtual host. |
| `deploy/cron.d/lam-vhost` | Runs the helper every minute, so a change made in LAM takes effect on its own. |
| `deploy/patch/apply-vhost-setting.py` | Adds the `virtualHost` setting to the packaged LAM. It patches `lib/config.inc` and `templates/config/mainmanage.php`, which the package owns. |

The helper only ever writes one file - the one it marks `Managed by LAM.` -
and it validates the name against a plain host name pattern before using
it, so it cannot be used to inject arbitrary Apache configuration.

The access rules are not repeated in the virtual host. The LAM package
already ships an Apache configuration that denies the json files, `lib/`,
`help/`, `locale/` and the config directory, and a virtual host is merged
after that global configuration - repeating the rules would override them.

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
