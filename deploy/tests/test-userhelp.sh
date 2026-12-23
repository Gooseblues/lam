#!/bin/bash
# End-to-end functional test of the User help tool on the packaged LAM 9.0
# at http://10.168.10.125/lam/  (override BASE to test a vhost)
#
# Runs from the Hermes box:
#   - the HTTP calls go over the network to MLH802
#   - the LDAP checks run locally against the test LDAP on 127.0.0.1:389
#
# The temporary server profile on MLH802 points at the test LDAP. The
# production profiles (MLH, CPP) and the production DC are NOT touched.
#
# The temporary profile is removed when the script exits.
set -e

MLH=10.168.10.125
BASE="http://$MLH/lam"
SSHP="sshpass -p ${LAM_SSH_PASSWORD:?set LAM_SSH_PASSWORD} ssh -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 ace@$MLH"
CONF=/var/lib/ldap-account-manager/config
COOKIES=/tmp/lam-test-cookies
LDAP="ldap://127.0.0.1:389"
BINDDN="cn=admin,dc=meadowlark,dc=org"
BINDPW="${LAM_TEST_LDAP_PASSWORD:-secret}"
PROFILE="verifytest"
USERDN="cn=Ana Rivera,ou=People,dc=meadowlark,dc=org"
SAM=a.rivera
NEWPW="TestPass123!"

cleanup() {
	$SSHP "sudo -n rm -f $CONF/$PROFILE.conf" 2>/dev/null || true
	$SSHP "sudo -n kill -HUP \$(cat /run/apache2/apache2.pid)" 2>/dev/null || true
	echo ">> temporary profile removed"
}
trap cleanup EXIT

echo ">> creating temporary profile '$PROFILE' on MLH802 (points at $MLH's test LDAP)"
$SSHP "sudo -n tee $CONF/$PROFILE.conf > /dev/null" <<EOF
{
  "ServerURL": "ldap://10.168.13.7:389",
  "useTLS": "no",
  "followReferrals": "false",
  "pagedResults": "false",
  "Admins": "cn=admin,dc=meadowlark,dc=org",
  "defaultLanguage": "en_GB.utf8",
  "serverDisplayName": "Verify Test",
  "activeTypes": "user",
  "accessLevel": "100",
  "loginMethod": "list",
  "loginSearchSuffix": "ou=People,dc=meadowlark,dc=org",
  "loginSearchFilter": "sAMAccountName=%USER%",
  "searchLimit": "0",
  "httpAuthentication": "false",
  "timeZone": "UTC",
  "typeSettings": {
    "suffix_user": "ou=People,dc=meadowlark,dc=org",
    "active_user": "true",
    "ldapFilter_user": "(objectClass=testUser)",
    "attr_user_sAMAccountName": "sAMAccountName",
    "attr_user_cn": "cn",
    "attr_user_displayName": "displayName",
    "attr_user_mail": "mail",
    "attr_user_userAccountControl": "userAccountControl",
    "attr_user_lockoutTime": "lockoutTime"
  }
}
EOF
$SSHP "sudo -n chown www-data:www-data $CONF/$PROFILE.conf; sudo -n chmod 600 $CONF/$PROFILE.conf; sudo -n kill -HUP \$(cat /run/apache2/apache2.pid)" 2>/dev/null || true
sleep 2

lock_attr() {
	ldapsearch -x -H "$LDAP" -D "$BINDDN" -w "$BINDPW" \
		-b "ou=People,dc=meadowlark,dc=org" "(sAMAccountName=$SAM)" lockoutTime 2>/dev/null \
		| grep -E '^lockoutTime:' | head -1 | awk '{print $2}'
}

echo ">> preparing the fixture: lock the account"
ldapmodify -x -H "$LDAP" -D "$BINDDN" -w "$BINDPW" >/dev/null 2>&1 <<EOF
dn: $USERDN
changetype: modify
replace: lockoutTime
lockoutTime: 133456789000000000
EOF
echo "   lockoutTime = $(lock_attr)"

echo ">> logging in"
rm -f "$COOKIES"
LIST=$(curl -s -c "$COOKIES" -b "$COOKIES" "$BASE/templates/login.php?useProfile=$PROFILE")
ADMIN=$(echo "$LIST" | grep -oE '<option value="[^"]*"' | head -1 | sed -E 's/.*value="([^"]*)"/\1/')
if [ -z "$ADMIN" ]; then echo "   ERROR: no admin in the dropdown"; exit 1; fi
curl -s -c "$COOKIES" -b "$COOKIES" -X POST \
	--data-urlencode "username=$ADMIN" \
	--data-urlencode "passwd=secret" \
	--data-urlencode "checklogin=Login" \
	"$BASE/templates/login.php" -o /dev/null
if curl -s -c "$COOKIES" -b "$COOKIES" "$BASE/templates/tools/userHelp.php" | grep -q 'expired=yes'; then
	echo "   ERROR: login did not succeed"
	curl -s -c "$COOKIES" -b "$COOKIES" "$BASE/templates/login.php?useProfile=$PROFILE" | grep -oE 'statusTitle">[^<]*' | head -2
	exit 1
fi
echo "   OK   logged in"

page() { curl -s -c "$COOKIES" -b "$COOKIES" "$BASE/templates/tools/userHelp.php"; }
token() { page | grep -oE 'name="sec_token" value="[^"]*"' | sed -E 's/.*value="([^"]*)"/\1/' | head -1; }
post() { curl -s -c "$COOKIES" -b "$COOKIES" -X POST "$@" "$BASE/templates/tools/userHelp.php"; }

FAIL=0

echo ">> TEST 1: the page renders the form (not blank)"
BODY=$(page)
echo "   body length: $(echo "$BODY" | wc -c) bytes"
for needle in 'userHelpForm' 'name="searchTerm"' 'name="userHelpAction"' 'name="selectedDn"' 'name="sec_token"'; do
	echo "$BODY" | grep -q "$needle" && echo "   OK   $needle" || { echo "   FAIL missing $needle"; FAIL=1; }
done

echo ">> TEST 2: search finds the locked user and shows the locked badge"
R=$(post --data-urlencode "searchTerm=rivera" \
	--data-urlencode "userHelpAction=search" \
	--data-urlencode "sec_token=$(token)")
echo "$R" | grep -q 'Ana Rivera' && echo "   OK   found 'Ana Rivera'" || { echo "   FAIL not found"; FAIL=1; }
echo "$R" | grep -q 'lam-userhelp-badge-locked' && echo "   OK   locked badge present" || { echo "   FAIL no locked badge"; FAIL=1; }
# the DN sits in the result link's onclick, HTML-encoded as &quot;dn&quot;
DN=$(echo "$R" | grep -oE 'value = &quot;[^&]*&quot;' | head -1 | sed -E 's/.*&quot;([^&]*)&quot;.*/\1/')
if [ "$DN" = "$USERDN" ]; then echo "   OK   result link carries the right dn"; else echo "   FAIL dn is [$DN], expected [$USERDN]"; FAIL=1; fi

echo ">> TEST 3: selecting the user"
SEL=$(post --data-urlencode "userHelpAction=select" \
	--data-urlencode "searchTerm=rivera" \
	--data-urlencode "selectedDn=$DN" \
	--data-urlencode "sec_token=$(token)")
echo "$SEL" | grep -q 'Selected user' && echo "   OK   selected-user panel shown" || { echo "   FAIL selection failed"; echo "$SEL" | grep -oE 'statusTitle">[^<]*' | head -2; FAIL=1; }

echo ">> TEST 4: unlock clears the lockout"
U=$(post --data-urlencode "userHelpAction=unlock" \
	--data-urlencode "selectedDn=$DN" \
	--data-urlencode "sec_token=$(token)")
echo "$U" | grep -qiE 'unlock' && echo "   OK   unlock reported" || { echo "   FAIL no unlock message"; echo "$U" | grep -oE 'statusTitle">[^<]*|statusText">[^<]*' | head -3; FAIL=1; }
LOCK=$(lock_attr)
if [ -z "$LOCK" ] || [ "$LOCK" = "0" ]; then echo "   OK   lockoutTime now '$LOCK' (cleared)"; else echo "   FAIL lockoutTime still '$LOCK'"; FAIL=1; fi

echo ">> TEST 5: password reset"
P=$(post --data-urlencode "userHelpAction=resetPassword" \
	--data-urlencode "selectedDn=$DN" \
	--data-urlencode "password1=$NEWPW" \
	--data-urlencode "password2=$NEWPW" \
	--data-urlencode "sec_token=$(token)")
if echo "$P" | grep -qiE 'password' && ! echo "$P" | grep -q 'Please select a user'; then echo "   OK   password reset reported"; else echo "   FAIL no password message"; echo "$P" | grep -oE 'statusTitle">[^<]*|statusText">[^<]*' | head -3; FAIL=1; fi
if ldapsearch -x -H "$LDAP" -D "$USERDN" -w "$NEWPW" \
	-b "ou=People,dc=meadowlark,dc=org" "(sAMAccountName=$SAM)" dn >/dev/null 2>&1; then
	echo "   OK   new password binds successfully"
else
	echo "   FAIL new password does not bind"
	FAIL=1
fi

echo ">> TEST 6: weak password is rejected"
W=$(post --data-urlencode "userHelpAction=resetPassword" \
	--data-urlencode "selectedDn=$DN" \
	--data-urlencode "password1=abc" \
	--data-urlencode "password2=abc" \
	--data-urlencode "sec_token=$(token)")
echo "$W" | grep -qiE 'weak|short|strength' && echo "   OK   weak password rejected" || { echo "   FAIL weak password not rejected"; echo "$W" | grep -oE 'statusTitle">[^<]*|statusText">[^<]*' | head -3; FAIL=1; }

echo ">> TEST 7: mismatched passwords are rejected"
M=$(post --data-urlencode "userHelpAction=resetPassword" \
	--data-urlencode "selectedDn=$DN" \
	--data-urlencode "password1=$NEWPW" \
	--data-urlencode "password2=DifferentPass123!" \
	--data-urlencode "sec_token=$(token)")
echo "$M" | grep -qiE 'differen|match|same' && echo "   OK   mismatched passwords rejected" || { echo "   FAIL mismatched passwords not rejected"; echo "$M" | grep -oE 'statusTitle">[^<]*|statusText">[^<]*' | head -3; FAIL=1; }

echo ">> TEST 8: search finds an unlocked user too"
R2=$(post --data-urlencode "searchTerm=okafor" \
	--data-urlencode "userHelpAction=search" \
	--data-urlencode "sec_token=$(token)")
echo "$R2" | grep -q 'Joseph Okafor' && echo "   OK   found 'Joseph Okafor'" || { echo "   FAIL not found"; FAIL=1; }

echo ">> TEST 9: the tool is reachable from the Tools menu"
MENU=$(curl -sL -c "$COOKIES" -b "$COOKIES" "$BASE/templates/main.php")
echo "$MENU" | grep -q 'tools/userHelp.php' && echo "   OK   Tools menu links to the tool" || { echo "   FAIL no menu link"; FAIL=1; }

if [ "$FAIL" -ne 0 ]; then
	echo ">> FAILED"
	exit 1
fi
echo ">> ALL TESTS PASSED"
