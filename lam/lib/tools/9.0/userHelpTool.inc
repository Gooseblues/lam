<?php

namespace LAM\TOOLS\USERHELP;

use LAMTool;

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

/**
 * User help tool.
 *
 * Searches for a user and offers to unlock the account or reset its password.
 * Built for use on a phone.
 *
 * @package tools
 * @author Meadowlark IT
 */
class toolUserHelp extends LAMTool {

	/**
	 * {@inheritDoc}
	 */
	public function getName(): string {
		return _('User help');
	}

	/**
	 * {@inheritDoc}
	 */
	public function getDescription(): string {
		return _("Find a user and unlock their account or reset their password.");
	}

	/**
	 * {@inheritDoc}
	 */
	public function getLink(): string {
		return "tools/userHelp.php";
	}

	/**
	 * {@inheritDoc}
	 */
	public function getRequiresWriteAccess(): bool {
		return true;
	}

	/**
	 * {@inheritDoc}
	 */
	public function getRequiresPasswordChangeRights(): bool {
		return true;
	}

	/**
	 * {@inheritDoc}
	 */
	public function getImageLink(): string {
		return 'user.svg';
	}

	/**
	 * {@inheritDoc}
	 */
	public function getPosition(): int {
		return 100;
	}

	/**
	 * {@inheritDoc}
	 */
	public function isVisible(): bool {
		return true;
	}

}
