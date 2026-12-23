<?php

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

/** security functions */
include_once __DIR__ . "/../../lib/security.inc";
/** access to configuration options */
include_once __DIR__ . "/../../lib/config.inc";
/** the tool logic */
include_once __DIR__ . "/../../lib/tools/userHelp.inc";

use LAM\TOOLS\USERHELP\UserHelp;

// start session
startSecureSession();
enforceUserIsLoggedIn();

checkIfWriteAccessIsAllowed();
checkIfPasswordChangeIsAllowed();
checkIfToolIsActive('toolUserHelp');

setlanguage();

// make sure a security token is available for the form
addSecurityTokenToSession(false);

$userHelp = new UserHelp();
$messages = [];
$searchTerm = '';
$searchResult = null;
$selectedDn = '';
$selectedAttributes = null;

// ---------------------------------------------------------------------------
// handle the posted action
// ---------------------------------------------------------------------------
if (!empty($_POST['userHelpAction'])) {
	validateSecurityToken();
	$action = (string) $_POST['userHelpAction'];
	$searchTerm = trim((string) ($_POST['searchTerm'] ?? ''));
	$selectedDn = (string) ($_POST['selectedDn'] ?? '');

	// keep the search result on screen so the user does not have to search again
	if ($searchTerm !== '') {
		$searchResult = $userHelp->searchUsers($searchTerm);
	}
	// resolve the selected account's attributes from the search result
	if (($selectedDn !== '') && ($searchResult !== null)) {
		foreach ($searchResult->getDns() as $dn) {
			if ($dn === $selectedDn) {
				$selectedAttributes = $searchResult->getAttributes($dn);
				break;
			}
		}
	}

	if ($action === 'search') {
		if ($searchTerm === '') {
			$messages[] = new htmlStatusMessage('ERROR', _('Please enter a search term.'));
			$searchResult = null;
		}
		elseif (($searchResult === null) || !$searchResult->hasResults()) {
			$messages[] = new htmlStatusMessage('WARN', _('No matching user found.'));
		}
	}
	elseif ($action === 'select') {
		if ($selectedAttributes === null) {
			$messages[] = new htmlStatusMessage('ERROR', _('Please select a user.'));
			$selectedDn = '';
		}
	}
	elseif ($action === 'unlock') {
		if ($selectedDn === '') {
			$messages[] = new htmlStatusMessage('ERROR', _('Please select a user.'));
		}
		elseif ($userHelp->unlockAccount($selectedDn)) {
			$messages[] = new htmlStatusMessage('INFO', _('The account was unlocked.'));
		}
		else {
			$messages[] = new htmlStatusMessage('ERROR', _('Unable to unlock the account.'), getExtendedLDAPErrorMessage($_SESSION['ldap']->server()));
		}
	}
	elseif ($action === 'resetPassword') {
		$password1 = (string) ($_POST['password1'] ?? '');
		$password2 = (string) ($_POST['password2'] ?? '');
		if ($selectedDn === '') {
			$messages[] = new htmlStatusMessage('ERROR', _('Please select a user.'));
		}
		elseif (($password1 === '') || ($password2 === '')) {
			$messages[] = new htmlStatusMessage('ERROR', _('No password was entered!'));
		}
		elseif ($password1 !== $password2) {
			$messages[] = new htmlStatusMessage('ERROR', _('Passwords are different!'));
		}
		else {
			$policyResult = checkPasswordStrength($password1, null, null);
			if (!$policyResult->isValid()) {
				$messages[] = new htmlStatusMessage('ERROR', $policyResult->getTextMessage());
			}
			elseif ($userHelp->setPassword($selectedDn, $password1)) {
				$messages[] = new htmlStatusMessage('INFO', _('Password changed.'));
			}
			else {
				$messages[] = new htmlStatusMessage('ERROR', _('Unable to set password'), getExtendedLDAPErrorMessage($_SESSION['ldap']->server()));
			}
		}
	}
}
// ---------------------------------------------------------------------------
// link with a pre-filled search term
// ---------------------------------------------------------------------------
elseif (isset($_GET['search'])) {
	$searchTerm = trim((string) $_GET['search']);
	if ($searchTerm !== '') {
		$searchResult = $userHelp->searchUsers($searchTerm);
		if (!$searchResult->hasResults()) {
			$messages[] = new htmlStatusMessage('WARN', _('No matching user found.'));
		}
	}
}

include_once __DIR__ . '/../../lib/adminHeader.inc';

$container = new htmlResponsiveRow();
$container->add(new htmlTitle(_('User help')));
$container->add(new htmlOutputText(_('Find a user to unlock their account or reset their password.')));
$container->addVerticalSpacer('1rem');

foreach ($messages as $message) {
	$container->add($message);
	$container->addVerticalSpacer('0.5rem');
}

// ---------------------------------------------------------------------------
// search
// ---------------------------------------------------------------------------
$container->add(new htmlOutputText('<b>' . _('Search for a user') . '</b>', false));
$container->addVerticalSpacer('0.5rem');

$searchRow = new htmlResponsiveRow();
$searchField = new htmlResponsiveInputField(_('Username, name or email'), 'searchTerm', $searchTerm, null, true);
$searchRow->add($searchField, 12, 12, 8);
$searchButton = new htmlButton('searchSubmit', _('Search'));
$searchButton->setCSSClasses(['lam-primary', 'lam-userhelp-search']);
$searchButton->setOnClick('document.getElementById(\'userHelpAction\').value = \'search\';'
	. 'document.getElementById(\'userHelpForm\').submit();');
$searchRow->add($searchButton, 12, 12, 4);
$container->add($searchRow);
$container->addVerticalSpacer('1rem');

// ---------------------------------------------------------------------------
// search results
// ---------------------------------------------------------------------------
if (($searchResult !== null) && $searchResult->hasResults()) {
	$container->add(new htmlOutputText('<b>' . _('Matching users') . '</b>', false));
	$container->addVerticalSpacer('0.5rem');

	foreach ($searchResult->getDns() as $dn) {
		$attributes = $searchResult->getAttributes($dn);
		$displayName = $userHelp->getDisplayName($attributes);
		$loginName = $userHelp->getLoginName($attributes);
		$label = ($displayName !== '') ? $displayName : $loginName;
		if (($loginName !== '') && ($loginName !== $displayName)) {
			$label .= ' (' . $loginName . ')';
		}
		$isLocked = $userHelp->isLockedOut($attributes);
		$isDisabled = $userHelp->isDisabled($attributes);

		$resultRow = new htmlResponsiveRow();
		// a link so the friendly name can be shown; the click fills the
		// hidden selectedDn field and submits the form
		$selectLink = new htmlLink($label, '#');
		$selectLink->setCSSClasses(['lam-userhelp-result']);
		$selectLink->setOnClick('document.getElementById(\'selectedDn\').value = '
			. json_encode($dn) . ';'
			. 'document.getElementById(\'userHelpAction\').value = \'select\';'
			. 'document.getElementById(\'userHelpForm\').submit();'
			. ' return false;');
		$resultRow->add($selectLink, 12, 12, 9);
		if ($isLocked) {
			// raw HTML so the badge can carry its own classes
			$resultRow->add(new htmlOutputText('<span class="lam-userhelp-badge lam-userhelp-badge-locked">' . _('locked') . '</span>', false), 12, 12, 3);
		}
		elseif ($isDisabled) {
			$resultRow->add(new htmlOutputText('<span class="lam-userhelp-badge">' . _('disabled') . '</span>', false), 12, 12, 3);
		}
		else {
			$resultRow->add(new htmlOutputText(''), 12, 12, 3);
		}
		$container->add($resultRow);
	}
	$container->addVerticalSpacer('1rem');
}

// ---------------------------------------------------------------------------
// actions for the selected user
// ---------------------------------------------------------------------------
if ($selectedAttributes !== null) {
	$loginName = $userHelp->getLoginName($selectedAttributes);
	$displayName = $userHelp->getDisplayName($selectedAttributes);
	$isLocked = $userHelp->isLockedOut($selectedAttributes);

	$container->add(new htmlOutputText('<b>' . _('Selected user') . '</b>', false));
	$container->addVerticalSpacer('0.5rem');

	$selectedRow = new htmlResponsiveRow();
	$selectedRow->add(new htmlOutputText('<b>' . htmlspecialchars(($displayName !== '') ? $displayName : $loginName) . '</b>'
		. (($loginName !== '') && ($loginName !== $displayName) ? ' (' . htmlspecialchars($loginName) . ')' : ''), false), 12);
	$container->add($selectedRow);
	$selectedRow = new htmlResponsiveRow();
	$selectedRow->add(new htmlOutputText('<span class="lam-userhelp-dn">' . htmlspecialchars($selectedDn) . '</span>', false), 12);
	$container->add($selectedRow);
	$container->addVerticalSpacer('1rem');

	// unlock
	$unlockRow = new htmlResponsiveRow();
	$unlockButton = new htmlButton('unlockSubmit', _('Unlock account'));
	$unlockButton->setCSSClasses(['lam-secondary', 'lam-userhelp-action']);
	$unlockButton->setOnClick('document.getElementById(\'userHelpAction\').value = \'unlock\';'
		. 'document.getElementById(\'userHelpForm\').submit();');
	if (!$isLocked) {
		$unlockButton->setIsEnabled(false);
	}
	$unlockRow->add($unlockButton, 12, 12, 6);
	$unlockRow->add(new htmlOutputText($isLocked ? _('Account is locked.') : _('Account is not locked.')), 12, 12, 6);
	$container->add($unlockRow);
	$container->addVerticalSpacer('1rem');

	// password reset
	$container->add(new htmlOutputText('<b>' . _('Reset password') . '</b>', false));
	$container->addVerticalSpacer('0.5rem');
	$pwdRow = new htmlResponsiveRow();
	$pwdField1 = new htmlResponsiveInputField(_('New password'), 'password1', '');
	$pwdField1->setIsPassword(true, true, true);
	$pwdRow->add($pwdField1, 12);
	$container->add($pwdRow);
	$pwdRow = new htmlResponsiveRow();
	$pwdField2 = new htmlResponsiveInputField(_('Repeat password'), 'password2', '');
	$pwdField2->setIsPassword(true);
	$pwdField2->setSameValueFieldID('password1');
	$pwdRow->add($pwdField2, 12);
	$container->add($pwdRow);
	$pwdRow = new htmlResponsiveRow();
	$resetButton = new htmlButton('resetSubmit', _('Set new password'));
	$resetButton->setCSSClasses(['lam-primary', 'lam-userhelp-action']);
	$resetButton->setOnClick('document.getElementById(\'userHelpAction\').value = \'resetPassword\';'
		. 'document.getElementById(\'userHelpForm\').submit();');
	$pwdRow->add($resetButton, 12);
	$container->add($pwdRow);
	$container->addVerticalSpacer('1rem');
}

// the form has to wrap everything that can be posted
echo '<form id="userHelpForm" action="userHelp.php" method="post">';
echo '<input type="hidden" name="sec_token" value="' . htmlspecialchars($_SESSION[getSecurityTokenName()]) . '">';
echo '<input type="hidden" name="selectedDn" id="selectedDn" value="' . htmlspecialchars($selectedDn) . '">';
echo '<input type="hidden" name="userHelpAction" id="userHelpAction" value="">';
echo '<div class="smallPaddingContent">';
// LAM 9.0's parseHtml() takes a scope as 5th argument
parseHtml(null, $container, [], false, 'user');
echo '</div>';
echo '</form>';
