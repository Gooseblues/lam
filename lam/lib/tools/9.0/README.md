# LAM 9.0 variant of the User help tool

These files are the LAM **9.0** build of the User help tool. The 9.8 build
lives one directory up in `lib/tools/`.

**Status (Dec 2026):** the MLH802 instance at `/lam` was upgraded from the
packaged LAM 9.0 to the upstream LAM **9.8** Debian package, so it now runs
the 9.8 build in `lib/tools/`. This 9.0 copy is kept for reference and for
anyone still on a packaged 9.0 install - it is not deployed anywhere.

The single most important difference to know: 9.0's `parseHtml()` takes a
fifth `$scope` argument, 9.8's does not.

Both are installed from the same source of truth; this copy exists because
the packaged Debian/Ubuntu install of LAM 9.0 is still in use on some hosts
and the tool must run there too.

## What differs from the 9.8 build

| Area | 9.8 | 9.0 |
|---|---|---|
| Property type hints | `private array $dns` | `private $dns` |
| Password change (non-AD) | `ldapChangePasswordExop()` wrapper | `ldap_exop_passwd()` called directly — 9.0 has no wrapper |
| Audit trail | `logAuditMessage()` | `logNewMessage(LOG_NOTICE, ...)` — 9.0 has no audit helper |

Everything else is identical: the same search filter, the same lock detection,
the same unlock and password-reset logic, the same page template.

## Installing into a packaged LAM 9.0

Copy the three files into the LAM webroot:

```bash
install -m 644 -o root -g root userHelp.inc       /usr/share/ldap-account-manager/lib/tools/
install -m 644 -o root -g root userHelpTool.inc   /usr/share/ldap-account-manager/lib/tools/
install -m 644 -o root -g root userHelp.php       /usr/share/ldap-account-manager/templates/tools/
```

Then restart Apache so the opcache picks up the new files:

```bash
kill -TERM "$(cat /var/run/apache2/apache2.pid)"
apache2ctl -k start
```

Verify:

```bash
cd /usr/share/ldap-account-manager && php -r 'include_once "lib/tools.inc";
  foreach (getTools() as $t) { if (strpos(get_class($t),"USERHELP")!==false) print $t->getName(),"\n"; }'
```

## A 9.0 quirk worth knowing

LAM 9.0's `lib/config.inc` and `lib/security.inc` use **relative** includes
(`include_once 'persistence.inc';`) instead of `__DIR__ . '/persistence.inc'`.
They resolve against the process working directory, not the file's location.

Under Apache this works because the working directory is the LAM webroot.
Under `php -S` from any other directory the include silently fails, and the
page then dies with:

```
PHP Fatal error: Uncaught DateError: Timezone database is corrupt.
  in lib/security.inc:309  (date_default_timezone_get())
```

That message is misleading — the timezone is fine, the include is the real
problem. If you run LAM 9.0 under `php -S`, either start it from the LAM
webroot or patch those includes to use `__DIR__`.

This was fixed upstream in 9.8.
