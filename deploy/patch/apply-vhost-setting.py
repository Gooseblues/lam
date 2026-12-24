#!/usr/bin/env python3
"""Add the Meadowlark virtual host setting to a LAM installation.

Usage: apply-vhost-setting.py <webroot>

Two files that the Debian/Ubuntu package owns are patched:

  lib/config.inc                  the setting itself
  templates/config/mainmanage.php the field on the general settings page

Every patch carries its own tag, and a patch is skipped when its tag is
already in the file. The script can therefore be run again after a package
upgrade without applying anything twice.

The same script is run against the checkout in this repository, so the
fork and the deployed installation always carry the same change.

Run as root on the LAM host.
"""
import os
import sys

TAG_PROPERTY = "Meadowlark: virtual host setting (property)"
TAG_SETTINGS = "Meadowlark: virtual host setting (settings list)"
TAG_SAVE = "Meadowlark: virtual host setting (save)"
TAG_FIELD = "Meadowlark: virtual host setting (field)"

CONFIG_INC_PROPERTY_ANCHOR = """\t/** list of hosts which may access LAM Pro self-service */
\tpublic string $allowedHostsSelfService = '';
"""

CONFIG_INC_PROPERTY = """
\t// TAG_PROPERTY
\t/**
\t * Host name of the Apache virtual host that serves LAM.
\t * Empty means LAM is only served under its path.
\t */
\tpublic string $virtualHost = '';
""".replace("TAG_PROPERTY", TAG_PROPERTY)

CONFIG_INC_SETTINGS_ANCHOR = "\t\t'errorReporting', 'allowedHostsSelfService',\n"
CONFIG_INC_SETTINGS = "\t\t// TAG_SETTINGS\n\t\t'virtualHost',\n".replace("TAG_SETTINGS", TAG_SETTINGS)
# the new entry is added after the anchor, the anchor itself stays

MAINMANAGE_SAVE_ANCHOR = """\t// set log level
\t$cfg->logLevel = intval($_POST['logLevel']);
"""

MAINMANAGE_SAVE = """\t// TAG_SAVE
\t$virtualHost = trim((string) ($_POST['virtualHost'] ?? ''));
\tif (($virtualHost !== '') && (!preg_match('/^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\\\\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$/', $virtualHost) || (strlen($virtualHost) > 253))) {
\t\t$errors[] = _('Please enter a valid host name.');
\t}
\telse {
\t\t$cfg->virtualHost = $virtualHost;
\t}
\t// set log level
\t$cfg->logLevel = intval($_POST['logLevel']);
""".replace("TAG_SAVE", TAG_SAVE)

MAINMANAGE_FIELD_ANCHOR = """\t// password policy
\t$row->add(new htmlSubTitle(_("Password policy")));
"""

MAINMANAGE_FIELD = """\t// TAG_FIELD
\t$row->add(new htmlSubTitle(_("Web server")));
\t$row->add(new htmlResponsiveInputField(_("Virtual host name (leave empty to serve LAM only under its path)"), 'virtualHost', $cfg->virtualHost, null));
\t// password policy
\t$row->add(new htmlSubTitle(_("Password policy")));
""".replace("TAG_FIELD", TAG_FIELD)


def patch(path, anchor, replacement, tag):
    """Applies one patch. The tag marks this specific patch, so a file that
    carries several patches is not skipped as a whole."""
    if not os.path.isfile(path):
        sys.exit("ERROR: %s does not exist" % path)
    with open(path, encoding='utf-8') as handle:
        source = handle.read()
    if tag in source:
        print("   %s: %s already applied" % (path, tag))
        return
    if source.count(anchor) != 1:
        sys.exit("ERROR: anchor for %s not found exactly once in %s" % (tag, path))
    with open(path, 'w', encoding='utf-8') as handle:
        handle.write(source.replace(anchor, replacement, 1))
    print("   %s: %s applied" % (path, tag))


def main():
    if len(sys.argv) != 2:
        sys.exit("Usage: %s <webroot>" % sys.argv[0])
    webroot = sys.argv[1].rstrip('/')
    print("-- adding the virtual host setting")
    patch(webroot + '/lib/config.inc',
          CONFIG_INC_PROPERTY_ANCHOR, CONFIG_INC_PROPERTY_ANCHOR + CONFIG_INC_PROPERTY,
          TAG_PROPERTY)
    patch(webroot + '/lib/config.inc',
          CONFIG_INC_SETTINGS_ANCHOR, CONFIG_INC_SETTINGS + CONFIG_INC_SETTINGS_ANCHOR,
          TAG_SETTINGS)
    patch(webroot + '/templates/config/mainmanage.php',
          MAINMANAGE_SAVE_ANCHOR, MAINMANAGE_SAVE,
          TAG_SAVE)
    patch(webroot + '/templates/config/mainmanage.php',
          MAINMANAGE_FIELD_ANCHOR, MAINMANAGE_FIELD,
          TAG_FIELD)


main()
