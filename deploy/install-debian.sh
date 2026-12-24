#!/bin/bash
#
# Deploy the Meadowlark fork to a packaged LAM 9.8 install.
#
# Upstream's Debian/Ubuntu package owns most of /usr/share/ldap-account-manager,
# so a package upgrade overwrites anything written there. This script puts
# the fork's files in place and records what it changed, so the upgrade can
# be followed by ./reapply-after-upgrade.sh.
#
# Usage: sudo ./deploy/install-debian.sh [webroot]
#        webroot defaults to /usr/share/ldap-account-manager
#
# Run as root on the LAM host.

set -euo pipefail

WEBROOT="${1:-/usr/share/ldap-account-manager}"
CONFDIR="/var/lib/ldap-account-manager/config"
BACKUP="/root/lam-backup-$(date +%Y%m%d)"
SCRIPTDIR="$(cd "$(dirname "$0")" && pwd)"
# the fork checkout, two levels up from deploy/
FORK="$(cd "$SCRIPTDIR/.." && pwd)"

echo "== Meadowlark LAM deploy =="
echo "   fork:    $FORK"
echo "   webroot: $WEBROOT"
echo "   backup:  $BACKUP"

if [ ! -d "$WEBROOT" ]; then
	echo "ERROR: $WEBROOT does not exist" >&2
	exit 1
fi
if [ ! -f "$FORK/lam/style/700_meadowlark.css" ]; then
	echo "ERROR: $FORK does not look like the LAM fork" >&2
	exit 1
fi

mkdir -p "$BACKUP"

# ---------------------------------------------------------------------------
# 1. back up everything we are about to touch
# ---------------------------------------------------------------------------
echo "-- backing up"
for f in templates/main.php lib/tools/userHelp.inc lib/tools/userHelpTool.inc \
         templates/tools/userHelp.php config/config.cfg.sample; do
	if [ -f "$WEBROOT/$f" ]; then
		mkdir -p "$BACKUP/$(dirname "$f")"
		cp -a "$WEBROOT/$f" "$BACKUP/$f"
		echo "   $f"
	fi
done
if [ -d "$CONFDIR" ]; then
	tar -C /var/lib -czf "$BACKUP/lam-config.tar.gz" ldap-account-manager/config 2>/dev/null || true
	echo "   config.tar.gz"
fi

# ---------------------------------------------------------------------------
# 2. the theme and the tool
#
# These are new files. dpkg does not know about them, so a package upgrade
# leaves them alone - they only need to be copied once.
# ---------------------------------------------------------------------------
echo "-- installing the theme and the tool"
install -m 644 -o root -g root "$FORK/lam/style/700_meadowlark.css" \
	"$WEBROOT/style/700_meadowlark.css"
install -m 644 -o root -g root "$FORK/lam/style/750_meadowlark-mobile.css" \
	"$WEBROOT/style/750_meadowlark-mobile.css"
install -m 644 -o root -g root "$FORK/lam/lib/tools/userHelp.inc" \
	"$WEBROOT/lib/tools/userHelp.inc"
install -m 644 -o root -g root "$FORK/lam/lib/tools/userHelpTool.inc" \
	"$WEBROOT/lib/tools/userHelpTool.inc"
install -m 644 -o root -g root "$FORK/lam/templates/tools/userHelp.php" \
	"$WEBROOT/templates/tools/userHelp.php"

# ---------------------------------------------------------------------------
# 3. templates/main.php
#
# dpkg owns this file, so a package upgrade reverts it. The landing-page
# redirect is applied by patching the file rather than replacing it, so the
# result stays close to whatever upstream shipped.
# ---------------------------------------------------------------------------
echo "-- patching templates/main.php (landing page)"
if grep -q 'Meadowlark: the User help tool is the landing page' "$WEBROOT/templates/main.php"; then
	echo "   already patched"
else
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
# 4. config.cfg - the int bug
#
# LAM 9.8's config.cfg.sample ships sessionTimeout, logLevel and
# passwordMinLength as JSON strings, but declares them as int properties.
# On PHP 8.5 that is a fatal TypeError that kills the session.
# ---------------------------------------------------------------------------
echo "-- fixing the int-typed settings in config.cfg"
python3 - "$CONFDIR/config.cfg" "$WEBROOT/config/config.cfg.sample" <<'PYEOF'
import json
import sys

live, sample = sys.argv[1], sys.argv[2]

with open(live, encoding='utf-8') as handle:
    data = json.load(handle)
changed = []
for key in ('sessionTimeout', 'logLevel', 'passwordMinLength'):
    if isinstance(data.get(key), str):
        data[key] = int(data[key])
        changed.append(key)
if changed:
    with open(live, 'w', encoding='utf-8') as handle:
        json.dump(data, handle, indent=2)
print("   live config.cfg: " + (", ".join(changed) if changed else "already ints"))

with open(sample, encoding='utf-8') as handle:
    data = json.load(handle)
changed = []
for key in ('sessionTimeout', 'logLevel', 'passwordMinLength'):
    if isinstance(data.get(key), str):
        data[key] = int(data[key])
        changed.append(key)
if changed:
    with open(sample, 'w', encoding='utf-8') as handle:
        json.dump(data, handle, indent=2)
print("   sample:          " + (", ".join(changed) if changed else "already ints"))
PYEOF

# ---------------------------------------------------------------------------
# 5. Apache - always revalidate the stylesheets
#
# LAM links its CSS by fixed filename, so a browser can reuse a cached copy
# after the file changed on disk. That makes a theme change look like it
# did not apply.
# ---------------------------------------------------------------------------
echo "-- configuring Apache"
a2enmod headers >/dev/null 2>&1 || true
install -m 644 -o root -g root "$SCRIPTDIR/apache/lam-style-cache.conf" \
	/etc/apache2/conf-available/lam-style-cache.conf
a2enconf lam-style-cache >/dev/null 2>&1 || true
apache2ctl configtest

# ---------------------------------------------------------------------------
# 6. the virtual host
#
# The host name lives in LAM's own configuration (config.cfg, key
# "virtualHost") and is edited on LAM's general settings page. LAM runs as
# www-data and cannot write /etc/apache2, so a root job reconciles the
# virtual host from that setting once a minute.
# ---------------------------------------------------------------------------
echo "-- installing the virtual host reconciler"
install -m 755 -o root -g root "$FORK/lam/deploy/lam-vhost-helper" /usr/local/sbin/lam-vhost-helper
install -m 644 -o root -g root "$FORK/lam/deploy/cron.d/lam-vhost" /etc/cron.d/lam-vhost
echo "   helper: /usr/local/sbin/lam-vhost-helper"
echo "   cron:   /etc/cron.d/lam-vhost"

# ---------------------------------------------------------------------------
# 7. the setting that drives it
#
# config.inc and mainmanage.php are owned by the package, so the change is
# patched in rather than replaced - the same way templates/main.php is
# handled. It is re-applied by deploy/reapply-after-upgrade.sh.
# ---------------------------------------------------------------------------
echo "-- adding the virtual host setting to LAM"
python3 "$SCRIPTDIR/patch/apply-vhost-setting.py" "$WEBROOT"

# ---------------------------------------------------------------------------
# 8. firewall
#
# ufw denies incoming traffic by default and port 80 is not open, so the
# name resolves but nothing reaches Apache. The rule matches the existing
# 22 and 8080 rules.
# ---------------------------------------------------------------------------
if command -v ufw >/dev/null 2>&1; then
	echo "-- opening port 80"
	ufw allow 80/tcp comment 'LAM Account Manager' >/dev/null || true
fi

# ---------------------------------------------------------------------------
# 9. restart
# ---------------------------------------------------------------------------
echo "-- restarting Apache"
systemctl restart apache2
sleep 3
systemctl is-active apache2

echo
echo "== done =="
echo "   backup: $BACKUP"
echo "   check:  curl -sI http://127.0.0.1/lam/style/700_meadowlark.css | grep -i cache-control"
echo "   after a package upgrade, run: $SCRIPTDIR/reapply-after-upgrade.sh"
