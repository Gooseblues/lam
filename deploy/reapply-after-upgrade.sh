#!/bin/bash
#
# Re-apply the Meadowlark changes after a LAM package upgrade.
#
# apt upgrade overwrites the files the Debian/Ubuntu package owns:
#
#   /usr/share/ldap-account-manager/templates/main.php   (landing page)
#   /usr/share/ldap-account-manager/config/config.cfg.sample  (int bug)
#
# The theme stylesheets and the User help tool are NOT owned by the
# package, so they survive an upgrade untouched.
#
# Usage: sudo ./deploy/reapply-after-upgrade.sh [webroot]
#
# Run as root on the LAM host, after the package upgrade.

set -euo pipefail

WEBROOT="${1:-/usr/share/ldap-account-manager}"
CONFDIR="/var/lib/ldap-account-manager/config"

echo "== re-applying Meadowlark after the package upgrade =="
echo "   webroot: $WEBROOT"

# ---------------------------------------------------------------------------
# templates/main.php - the landing page redirect
# ---------------------------------------------------------------------------
if grep -q 'Meadowlark: the User help tool is the landing page' "$WEBROOT/templates/main.php"; then
	echo "-- templates/main.php: already patched"
else
	echo "-- templates/main.php: patching"
	python3 - "$WEBROOT/templates/main.php" <<'PYEOF'
import sys

path = sys.argv[1]
with open(path, encoding='utf-8') as handle:
    source = handle.read()

anchor = """if (count($types) > 0) {"""
patch = """// Meadowlark: the User help tool is the landing page.
//
// The tool does the two things an administrator does most often from a
// phone - unlock an account and reset a password - so it is the most useful
// first screen after login. It is only used when the logged-in user would
// actually be allowed to open it; otherwise the normal type list is shown.
if (($_SESSION['config']->isToolActive('toolUserHelp'))
\t\t&& checkIfWriteAccessIsAllowed()
\t\t&& checkIfPasswordChangeIsAllowed()) {
\tmetaRefresh("tools/userHelp.php");
\texit();
}

if (count($types) > 0) {"""

if anchor not in source:
    sys.exit("ERROR: could not find the redirect block in " + path)

with open(path, 'w', encoding='utf-8') as handle:
    handle.write(source.replace(anchor, patch, 1))
print("   patched")
PYEOF
fi

# ---------------------------------------------------------------------------
# config.cfg - the int bug
#
# LAM 9.8's config.cfg.sample ships sessionTimeout, logLevel and
# passwordMinLength as JSON strings, but declares them as int properties.
# On PHP 8.5 that is a fatal TypeError that kills the session and every
# page returns HTTP 500.
# ---------------------------------------------------------------------------
echo "-- fixing the int-typed settings"
python3 - "$CONFDIR/config.cfg" "$WEBROOT/config/config.cfg.sample" <<'PYEOF'
import json
import sys

for path in sys.argv[1:]:
    try:
        with open(path, encoding='utf-8') as handle:
            data = json.load(handle)
    except (OSError, ValueError) as exc:
        print("   {0}: skipped ({1})".format(path, exc))
        continue
    changed = []
    for key in ('sessionTimeout', 'logLevel', 'passwordMinLength'):
        if isinstance(data.get(key), str):
            data[key] = int(data[key])
            changed.append(key)
    if changed:
        with open(path, 'w', encoding='utf-8') as handle:
            json.dump(data, handle, indent=2)
        print("   {0}: fixed {1}".format(path, ", ".join(changed)))
    else:
        print("   {0}: already ints".format(path))
PYEOF

# ---------------------------------------------------------------------------
# the virtual host setting
#
# config.inc and mainmanage.php are owned by the package, so the upgrade
# reverts the virtual host setting along with the landing page redirect.
# ---------------------------------------------------------------------------
echo "-- re-applying the virtual host setting"
SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
# the fork checkout, two levels up from deploy/
FORK="$(cd "$SCRIPTDIR/.." && pwd)"
python3 "$SCRIPTDIR/patch/apply-vhost-setting.py" "$WEBROOT"

# ---------------------------------------------------------------------------
# Apache
# ---------------------------------------------------------------------------
echo "-- checking the Apache cache header"
a2enmod headers >/dev/null 2>&1 || true
a2enconf lam-style-cache >/dev/null 2>&1 || true
apache2ctl configtest

# ---------------------------------------------------------------------------
# the virtual host reconciler
#
# It is not owned by the package either - but it lives in /usr/local/sbin,
# so an upgrade leaves it alone. It is still re-installed here so that a
# fresh host and an upgraded host end up the same.
# ---------------------------------------------------------------------------
echo "-- reinstalling the virtual host reconciler"
install -m 755 -o root -g root "$FORK/lam/deploy/lam-vhost-helper" /usr/local/sbin/lam-vhost-helper
install -m 644 -o root -g root "$FORK/lam/deploy/cron.d/lam-vhost" /etc/cron.d/lam-vhost
/usr/local/sbin/lam-vhost-helper || true

systemctl restart apache2
sleep 3
echo "   apache: $(systemctl is-active apache2)"
echo "   header: $(curl -sI --max-time 10 http://127.0.0.1/lam/style/700_meadowlark.css | grep -i cache-control | tr -d '\r')"

echo
echo "== done =="
