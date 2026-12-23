<?php

namespace LAM\TOOLS\USERHELP;

/*

  This code is part of LDAP Account Manager (http://www.ldap-account-manager.org/)
  Copyright (C) 2026  Meadowlark IT

  This program is free software; you can redistribute it and/or modify
  it under the terms of the GNU General Public License as published by
  the Free Software Foundation; either version 2 of the License, or
  (at your option) any later version.

  This program is distributed in the hope that it will be useful,
  but WITHOUT ANY WARRANTY; without even the implied warranty of
  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
  GNU General Public License for more details.

  You should have received a copy of the GNU General Public License
  along with this program; if not, write to the Free Software
  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA

*/

use LAM\TYPE\windowsUser;

/**
 * Result of a user lookup.
 */
class UserSearchResult {

	/** @var string[] matching DNs */
	private $dns = [];

	/** @var array<string, array<string, string[]|string>> attributes per DN */
	private $attributes = [];

	/**
	 * Adds a matching entry.
	 *
	 * @param string $dn DN of the entry
	 * @param array<string, string[]|string> $attributes attributes of the entry
	 */
	public function add(string $dn, array $attributes): void {
		$this->dns[] = $dn;
		$this->attributes[$dn] = $attributes;
	}

	/**
	 * Returns the matching DNs.
	 *
	 * @return string[] DNs
	 */
	public function getDns(): array {
		return $this->dns;
	}

	/**
	 * Returns the attributes of a given DN.
	 *
	 * @param string $dn DN
	 * @return array<string, string[]|string> attributes
	 */
	public function getAttributes(string $dn): array {
		return $this->attributes[$dn] ?? [];
	}

	/**
	 * Returns if any entry was found.
	 *
	 * @return bool entries found
	 */
	public function hasResults(): bool {
		return !empty($this->dns);
	}

	/**
	 * Returns the number of matching entries.
	 *
	 * @return int count
	 */
	public function count(): int {
		return count($this->dns);
	}

}

/**
 * Performs user searches and account actions.
 *
 * This is the LAM 9.0 variant. It differs from the 9.8 version in three
 * places: the type hints are relaxed to match 9.0's untyped widget API,
 * the password change uses ldap_exop_passwd() directly because 9.0 has no
 * ldapChangePasswordExop() wrapper, and audit messages go through
 * logNewMessage() because 9.0 has no logAuditMessage().
 */
class UserHelp {

	/** maximum number of search hits shown */
	private const MAX_RESULTS = 25;

	/**
	 * Attributes that may hold the login name, in order of preference.
	 * The first one the directory actually uses is used for display.
	 */
	private const LOGIN_ATTRIBUTES = ['samaccountname', 'uid', 'userprincipalname'];

	/**
	 * Attributes that may hold a lockout state, in order of preference.
	 */
	private const LOCKOUT_ATTRIBUTES = ['lockouttime', 'failedlogincount'];

	/**
	 * Searches for user accounts matching the given search term.
	 *
	 * The term is matched against the account's login name, display name and
	 * mail address.
	 *
	 * @param string $term search term
	 * @return UserSearchResult matching accounts
	 */
	public function searchUsers(string $term): UserSearchResult {
		$result = new UserSearchResult();
		$term = trim($term);
		if ($term === '') {
			return $result;
		}
		// escape the term so it cannot break out of the LDAP filter
		$escaped = ldap_escape($term, '', LDAP_ESCAPE_FILTER);
		// Only user accounts. The search suffix is the whole domain in some
		// profiles, so without this the OR-filter also matches groups,
		// computers and contacts that happen to share a name.
		$nameClause = '(|(' . $this->getLoginNameAttribute() . '=*' . $escaped . '*)'
			. '(cn=*' . $escaped . '*)'
			. '(displayName=*' . $escaped . '*)'
			. '(mail=*' . $escaped . '*)'
			. '(uid=*' . $escaped . '*)'
			. '(sAMAccountName=*' . $escaped . '*))';
		$filter = $this->getUserOnlyFilter($nameClause);
		$attributes = array_merge(self::LOGIN_ATTRIBUTES, [
			'cn',
			'displayname',
			'mail',
			'useraccountcontrol',
			'lockouttime',
			'failedlogincount',
			'accountexpires',
			'pwdlastset',
		]);
		try {
			$entries = searchLDAPByFilter($filter, $attributes, ['user']);
		}
		catch (Exception $e) {
			logNewMessage(LOG_ERR, 'User search failed: ' . $e->getMessage());
			return $result;
		}
		$count = 0;
		foreach ($entries as $entry) {
			if (!isset($entry['dn'])) {
				continue;
			}
			$entryAttributes = [];
			foreach ($entry as $key => $value) {
				if ($key === 'dn' || $key === 'count') {
					continue;
				}
				if (is_array($value) && isset($value['count'])) {
					unset($value['count']);
				}
				$entryAttributes[strtolower($key)] = $value;
			}
			$result->add($entry['dn'], $entryAttributes);
			$count++;
			if ($count >= self::MAX_RESULTS) {
				break;
			}
		}
		return $result;
	}

	/**
	 * Returns the LDAP filter that restricts a search to user accounts.
	 *
	 * The account type filter is not enough on its own: when the profile's
	 * user suffix covers the whole domain, a name filter also matches
	 * groups, computers and contacts. This narrows the result to accounts
	 * a person can log in with.
	 *
	 * @param string $nameClause the name matching filter
	 * @return string LDAP filter
	 */
	private function getUserOnlyFilter(string $nameClause): string {
		if ($_SESSION['ldap']->isActiveDirectory()) {
			// LAM's own definition of a user account (windowsUser module):
			// a user that is not a machine account.
			return '(&(objectClass=user)(!(objectClass=computer))' . $nameClause . ')';
		}
		// Other directories have no single object class for a user, so
		// require one of the login attributes to be present instead.
		// Groups and computers do not carry them.
		//
		// Negative objectClass filters are avoided on purpose: a directory
		// that does not define a class (computer, contact) makes the
		// negated filter match nothing at all.
		return '(&(|(uid=*)(sAMAccountName=*)(userPrincipalName=*))' . $nameClause . ')';
	}

	/**
	 * Returns the attribute used as login name.
	 *
	 * @return string attribute name
	 */
	private function getLoginNameAttribute(): string {
		return $_SESSION['ldap']->isActiveDirectory() ? 'sAMAccountName' : 'uid';
	}

	/**
	 * Returns the display name of an account.
	 *
	 * @param array<string, string[]|string> $attributes account attributes
	 * @return string display name
	 */
	public function getDisplayName(array $attributes): string {
		foreach (['displayname', 'cn'] as $name) {
			if (isset($attributes[$name][0]) && ($attributes[$name][0] !== '')) {
				return $attributes[$name][0];
			}
		}
		return '';
	}

	/**
	 * Returns the login name of an account.
	 *
	 * @param array<string, string[]|string> $attributes account attributes
	 * @return string login name
	 */
	public function getLoginName(array $attributes): string {
		foreach (self::LOGIN_ATTRIBUTES as $loginAttribute) {
			if (isset($attributes[$loginAttribute][0]) && ($attributes[$loginAttribute][0] !== '')) {
				return $attributes[$loginAttribute][0];
			}
		}
		return '';
	}

	/**
	 * Returns if the given account is locked out.
	 *
	 * @param array<string, string[]|string> $attributes account attributes
	 * @return bool locked out
	 */
	public function isLockedOut(array $attributes): bool {
		// Active Directory: lockoutTime is a FILETIME, 0 means "not locked"
		if (isset($attributes['lockouttime'][0])) {
			return (float) $attributes['lockouttime'][0] > 0;
		}
		// other directories: a non-zero failed login counter means locked
		if (isset($attributes['failedlogincount'][0])) {
			return (int) $attributes['failedlogincount'][0] > 0;
		}
		return false;
	}

	/**
	 * Returns if the given account is disabled.
	 *
	 * @param array<string, string[]|string> $attributes account attributes
	 * @return bool disabled
	 */
	public function isDisabled(array $attributes): bool {
		if (!isset($attributes['useraccountcontrol'][0])) {
			return false;
		}
		return (intval($attributes['useraccountcontrol'][0]) & 2) === 2;
	}

	/**
	 * Unlocks the given account.
	 *
	 * On Active Directory this resets 'lockoutTime' to 0. On other
	 * directories the failed login counter is reset if the directory has one.
	 *
	 * @param string $dn DN of the account
	 * @return bool success
	 */
	public function unlockAccount(string $dn): bool {
		$attributes = [];
		if ($_SESSION['ldap']->isActiveDirectory()) {
			$attributes['lockouttime'] = '0';
		}
		else {
			// check which attribute this directory actually uses
			$entry = $this->readEntry($dn);
			foreach (self::LOCKOUT_ATTRIBUTES as $name) {
				if (array_key_exists($name, $entry)) {
					$attributes[$name] = '0';
					break;
				}
			}
			if (empty($attributes)) {
				logNewMessage(LOG_WARNING, 'Directory does not support unlocking accounts.');
				return false;
			}
		}
		$success = ldap_modify($_SESSION['ldap']->server(), $dn, $attributes);
		if ($success) {
			logNewMessage(LOG_NOTICE, 'Unlocked account ' . $dn);
			logNewMessage(LOG_DEBUG, 'Unlocked account ' . $dn);
		}
		else {
			logNewMessage(LOG_ERR, 'Unable to unlock account ' . $dn . ': ' . ldap_error($_SESSION['ldap']->server()));
		}
		return $success;
	}

	/**
	 * Sets a new password for the given account.
	 *
	 * @param string $dn DN of the account
	 * @param string $password new password
	 * @return bool success
	 */
	public function setPassword(string $dn, string $password): bool {
		if ($password === '') {
			return false;
		}
		if ($_SESSION['ldap']->isActiveDirectory()) {
			// Active Directory expects the password as UTF-16LE in quotes
			$value = windowsUser::pwdAttributeValue($password);
			$success = ldap_modify($_SESSION['ldap']->server(), $dn, ['unicodePwd' => $value]);
		}
		else {
			// other directories use the password modify extended operation
			$success = @ldap_exop_passwd($_SESSION['ldap']->server(), $dn, '', $password);
		}
		if ($success) {
			logNewMessage(LOG_NOTICE, 'Set new password for ' . $dn);
			logNewMessage(LOG_DEBUG, 'Set new password for ' . $dn);
		}
		else {
			logNewMessage(LOG_ERR, 'Unable to set password for ' . $dn . ': ' . ldap_error($_SESSION['ldap']->server()));
		}
		return $success;
	}

	/**
	 * Reads a single entry and returns its attributes.
	 *
	 * @param string $dn DN to read
	 * @return array<string, string[]|string> attributes
	 */
	private function readEntry(string $dn): array {
		$result = @ldap_read($_SESSION['ldap']->server(), $dn, '(objectClass=*)', ['*']);
		if (!$result) {
			return [];
		}
		$entries = ldap_get_entries($_SESSION['ldap']->server(), $result);
		if (!is_array($entries) || !isset($entries[0])) {
			return [];
		}
		$attributes = [];
		foreach ($entries[0] as $key => $value) {
			if ($key === 'count') {
				continue;
			}
			if (is_array($value) && isset($value['count'])) {
				unset($value['count']);
			}
			$attributes[strtolower($key)] = $value;
		}
		return $attributes;
	}

}
