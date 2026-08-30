#!/bin/sh
#
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Mattia Cabrini
#
# install.sh -- installer for net-access-logger, run by `make install`.
#
# EVERY value of the configuration is decided here, by answering
# questions; the generated file can still be edited later, but never has
# to be. The installer asks for:
#
#   - the user that will own the deposited .noeml files (must exist);
#   - the group (must exist);
#   - the deposit directory (must exist: it belongs to whatever consumes
#     the .noeml files, not to this package);
#   - the recipient of the reports (the To: header);
#   - the host label used in subjects and filenames (optional: empty
#     keeps the collector's default, `hostname -s`);
#   - the path of cmc-eml (optional: empty keeps the default; a missing
#     binary is only warned about, it may be installed later);
#   - whether to report SSH logins and whether to report console logins:
#     two distinct questions, which decide SERVICES and REMOTE_ONLY in the
#     configuration and which PAM files get wired below;
#   - whether the collector may query DNS to name the client: a delivered
#     bare address (UseDNS no, the upstream default) is reported as
#     "hostname [address]" when its reverse record passes a charset check
#     and forward-confirms to that same address;
#   - whether to sign the reports with GPG, and if so the key id (it must
#     exist in root's keyring, because the collector runs gpg as root),
#     an optional passphrase file (it must be readable), and the path of
#     gpg itself when it cannot be found automatically.
#
# Each answer is checked and asked again until valid. The installer then
# wires the system according to those decisions:
#
#   - SSH reported:     "ExposeAuthInfo yes" in /etc/ssh/sshd_config (one
#                       last yes/no, since it touches the sshd config),
#                       reloading sshd, and the pam_exec line in
#                       /etc/pam.d/sshd;
#   - console reported: the same line in the console PAM file
#                       (/etc/pam.d/system on FreeBSD, /etc/pam.d/login
#                       on Linux).
#
# Installed files:
#     $PREFIX/libexec/net-access-logger     the collector (0755)
#     $PREFIX/etc/net-access-logger.conf    the configuration (0644),
#                                           generated from the sample
#
# An existing configuration is never touched, and in that case the
# configuration questions are skipped: the answers are already in the
# file and the wiring follows them. The wiring is idempotent: what is
# already wired is reported, not redone.
#
# Environment (all optional, for non-interactive runs):
#     OWNER, GROUP, DEPOSIT, RECIPIENT, HOSTLABEL, CMC, GPG,
#     SIGN_KEY, SIGN_PASSFILE   answers to the value questions
#                               (SIGN_KEY set implies GPG_SIGN=y)
#     REPORT_SSH, REPORT_CONSOLE, RESOLVE_RHOST, GPG_SIGN, SSHD_EXPOSE
#                               y or n (1/0 also understood), answers to
#                               the yes/no questions
#     PREFIX                    defaults to /usr/local
#     DESTDIR                   staging root for packaging; when set, the
#                               system wiring is skipped (do it on the
#                               target system)

set -eu

PREFIX=${PREFIX:-/usr/local}
DESTDIR=${DESTDIR:-}
OWNER=${OWNER:-}
GROUP=${GROUP:-}
DEPOSIT=${DEPOSIT:-}
RECIPIENT=${RECIPIENT:-}
HOSTLABEL=${HOSTLABEL:-}
CMC=${CMC:-}
GPG=${GPG:-}
SIGN_KEY=${SIGN_KEY:-}
SIGN_PASSFILE=${SIGN_PASSFILE:-}
REPORT_SSH=${REPORT_SSH:-}
REPORT_CONSOLE=${REPORT_CONSOLE:-}
RESOLVE_RHOST=${RESOLVE_RHOST:-}
GPG_SIGN=${GPG_SIGN:-}
SSHD_EXPOSE=${SSHD_EXPOSE:-}

libexec="$DESTDIR$PREFIX/libexec"
sysconf="$DESTDIR$PREFIX/etc"
conf="$sysconf/net-access-logger.conf"
collector="$PREFIX/libexec/net-access-logger"    # path as seen at runtime

# yes_no QUESTION PRESET DEFAULT: true for yes. The preset, when given,
# answers without asking; y/n and 1/0 are both understood, so an answer
# may also be given in the 1/0 form the generated configuration uses. An
# empty interactive answer (or a closed stdin) picks the DEFAULT.
yes_no() {
	case "$2" in
	[Yy1]*) return 0 ;;
	[Nn0]*) return 1 ;;
	esac
	if [ "$3" = y ]; then hint='[Y/n]'; else hint='[y/N]'; fi
	printf '%s %s ' "$1" "$hint"
	read -r answer || answer=""
	[ -n "$answer" ] || answer=$3
	case "$answer" in
	[Yy1]*) return 0 ;;
	*)      return 1 ;;
	esac
}

# Installing under $PREFIX and wiring /etc requires root. A staged DESTDIR
# install is the one exception: it only writes into the staging tree.
if [ -z "$DESTDIR" ] && [ "$(id -u)" -ne 0 ]; then
	echo "ERROR: run me as root (sudo make install)" >&2
	exit 1
fi

# --- 1. The configuration questions. ----------------------------------------
# Every answer is validated and asked again until it is valid. When the
# configuration already exists nothing is asked: the answers are in there.
if [ -f "$conf" ]; then
	echo "==> keeping existing $conf (nothing asked)"
else
	# The owner of the deposited files: must be an existing user.
	while :; do
		if [ -z "$OWNER" ]; then
			printf 'Owner (user) of the deposited .noeml files: '
			read -r OWNER || exit 1
			[ -n "$OWNER" ] || continue
		fi
		getent passwd "$OWNER" >/dev/null && break
		echo "    no such user: $OWNER" >&2
		OWNER=
	done

	# Their group: must exist as well.
	while :; do
		if [ -z "$GROUP" ]; then
			printf 'Group of the deposited .noeml files: '
			read -r GROUP || exit 1
			[ -n "$GROUP" ] || continue
		fi
		getent group "$GROUP" >/dev/null && break
		echo "    no such group: $GROUP" >&2
		GROUP=
	done

	# The deposit directory: must exist. It belongs to whatever consumes
	# the .noeml files, so this installer refuses to invent it.
	while :; do
		if [ -z "$DEPOSIT" ]; then
			printf 'Deposit directory (where the .noeml files are picked up): '
			read -r DEPOSIT || exit 1
			[ -n "$DEPOSIT" ] || continue
		fi
		[ -d "$DEPOSIT" ] && break
		echo "    no such directory: $DEPOSIT" >&2
		DEPOSIT=
	done

	# The recipient of the reports: goes into the To: header.
	while :; do
		if [ -z "$RECIPIENT" ]; then
			printf 'Recipient of the reports (To: header): '
			read -r RECIPIENT || exit 1
			[ -n "$RECIPIENT" ] || continue
		fi
		case "$RECIPIENT" in
		*@*) break ;;
		esac
		echo "    not an e-mail address: $RECIPIENT" >&2
		RECIPIENT=
	done

	# The host label used in subjects and filenames. Optional: an empty
	# answer keeps the collector's default, `hostname -s`.
	if [ -z "$HOSTLABEL" ]; then
		printf 'Host label [hostname -s]: '
		read -r HOSTLABEL || HOSTLABEL=""
	fi

	# Where cmc-eml lives. Optional: an empty answer keeps the default.
	# A missing binary is only warned about, it may well be installed
	# after this package; the collector checks again at every run.
	if [ -z "$CMC" ]; then
		printf 'Path of cmc-eml [/usr/local/bin/cmc-eml]: '
		read -r CMC || CMC=""
	fi
	if [ ! -x "${CMC:-/usr/local/bin/cmc-eml}" ]; then
		echo "    WARNING: cmc-eml is not executable yet; the collector" >&2
		echo "    will log errors until it is installed" >&2
	fi

	# What to report: SSH and console are enabled distinctly. These two
	# answers decide SERVICES and REMOTE_ONLY here, and which PAM files
	# get wired in the last section.
	SERVICES=""
	if yes_no "Report SSH logins?" "$REPORT_SSH" y; then
		SERVICES="sshd"
	fi
	if yes_no "Report console logins?" "$REPORT_CONSOLE" y; then
		SERVICES="$SERVICES login"
		REMOTE_ONLY=0
	else
		REMOTE_ONLY=1
	fi
	SERVICES=${SERVICES# }
	if [ -z "$SERVICES" ]; then
		echo "WARNING: neither SSH nor console: the collector will stay idle" >&2
	fi

	# Whether the collector may ask DNS to name the client in the
	# Source field ("hostname [address]"); the name is used only when
	# it passes the collector's charset and forward-confirmation checks.
	if yes_no "Complete the Source field via DNS (hostname [address])?" "$RESOLVE_RHOST" y; then
		RESOLVE_RHOST=1
	else
		RESOLVE_RHOST=0
	fi

	# GPG signing. A preset SIGN_KEY implies yes. The key must live in
	# root's keyring, because the collector runs gpg as root.
	if [ -n "$SIGN_KEY" ] || yes_no "Sign the reports with GPG?" "$GPG_SIGN" n; then
		# Locate gpg: the given path, or probe like the collector
		# does. Asked only when nothing works.
		while :; do
			gpg_cmd=${GPG:-$(command -v gpg || echo /usr/local/bin/gpg)}
			[ -x "$gpg_cmd" ] && break
			echo "    gpg not found at $gpg_cmd" >&2
			printf 'Path of gpg: '
			read -r GPG || exit 1
		done

		# The signing key: must exist as a secret key.
		while :; do
			if [ -z "$SIGN_KEY" ]; then
				printf "GPG key id (e-mail or fingerprint) in root's keyring: "
				read -r SIGN_KEY || exit 1
				[ -n "$SIGN_KEY" ] || continue
			fi
			"$gpg_cmd" --list-secret-keys -- "$SIGN_KEY" >/dev/null 2>&1 && break
			echo "    no such secret key in root's keyring: $SIGN_KEY" >&2
			SIGN_KEY=
		done

		# The passphrase file: optional; when given it must be readable.
		while :; do
			if [ -z "$SIGN_PASSFILE" ]; then
				printf 'Passphrase file for the key (empty = none): '
				read -r SIGN_PASSFILE || SIGN_PASSFILE=""
				[ -n "$SIGN_PASSFILE" ] || break
			fi
			[ -r "$SIGN_PASSFILE" ] && break
			echo "    not a readable file: $SIGN_PASSFILE" >&2
			SIGN_PASSFILE=
		done
	else
		SIGN_KEY=""
		SIGN_PASSFILE=""
	fi
fi

# --- 2. The collector script and the configuration. --------------------------
install -d -m 0755 "$libexec" "$sysconf"
install -m 0755 net-access-logger "$libexec/net-access-logger"
echo "==> installed $libexec/net-access-logger"

if [ ! -f "$conf" ]; then
	sed -e "s|@OWNER@|$OWNER|" \
	    -e "s|@GROUP@|$GROUP|" \
	    -e "s|@DEPOSIT@|$DEPOSIT|" \
	    -e "s|@RECIPIENT@|$RECIPIENT|" \
	    -e "s|@HOSTLABEL@|$HOSTLABEL|" \
	    -e "s|@CMC@|$CMC|" \
	    -e "s|@GPG@|$GPG|" \
	    -e "s|@SERVICES@|$SERVICES|" \
	    -e "s|@REMOTE_ONLY@|$REMOTE_ONLY|" \
	    -e "s|@RESOLVE_RHOST@|$RESOLVE_RHOST|" \
	    -e "s|@SIGN_KEY@|$SIGN_KEY|" \
	    -e "s|@SIGN_PASSFILE@|$SIGN_PASSFILE|" \
		net-access-logger.conf.sample > "$conf"
	chmod 0644 "$conf"
	echo "==> installed $conf"
	echo "    (OWNER=$OWNER GROUP=$GROUP DEPOSIT=$DEPOSIT RECIPIENT=$RECIPIENT"
	echo "     SERVICES='$SERVICES' REMOTE_ONLY=$REMOTE_ONLY RESOLVE_RHOST=$RESOLVE_RHOST"
	echo "     SIGN_KEY=${SIGN_KEY:-none})"
fi

# --- 3. System wiring. --------------------------------------------------------
if [ -n "$DESTDIR" ]; then
	echo "==> DESTDIR set: system wiring skipped (do it on the target system)"
	exit 0
fi

# The wiring follows the decisions recorded in the configuration, whether
# written a moment ago or kept from a previous installation.
. "$conf"
report_ssh=no
report_console=no
case " ${SERVICES:-} " in *" sshd "*)  report_ssh=yes  ;; esac
case " ${SERVICES:-} " in *" login "*) report_console=yes ;; esac

echo ""
echo "System wiring. Golden rule: keep a spare SSH session open until you"
echo "have seen a new login succeed."

# The pam_exec line. Appending at the end of a PAM file puts it last in
# the session stack, which is where it belongs; 'optional' means a failure
# of ours can never block a login.
pam_line="session   optional   pam_exec.so   $collector"

# wire_pam FILE: append the pam_exec line to FILE (idempotent).
wire_pam() {
	if [ ! -f "$1" ]; then
		echo "==> $1 not present on this system; wire your PAM setup yourself:"
		echo "      $pam_line"
	elif grep -q "pam_exec.so.*net-access-logger" "$1"; then
		echo "==> $1 already wired"
	else
		{
			echo ""
			echo "# net-access-logger: report session opens and closes"
			echo "$pam_line"
		} >> "$1"
		echo "==> $1 wired"
	fi
}

if [ "$report_ssh" = yes ]; then
	# ExposeAuthInfo: without it sshd does not put the SSH key in the
	# PAM environment, and the reports lose the Key Holder line.
	sshd_conf=/etc/ssh/sshd_config
	if grep -Eiq '^[[:space:]]*ExposeAuthInfo[[:space:]]+yes' "$sshd_conf" 2>/dev/null; then
		echo "==> ExposeAuthInfo already enabled in $sshd_conf"
	elif grep -Eiq '^[[:space:]]*ExposeAuthInfo' "$sshd_conf" 2>/dev/null; then
		echo "WARNING: $sshd_conf already sets ExposeAuthInfo to another value;" >&2
		echo "         review that line yourself, I will not fight it" >&2
	elif yes_no "Append 'ExposeAuthInfo yes' to $sshd_conf and reload sshd?" "$SSHD_EXPOSE" y; then
		{
			echo ""
			echo "# net-access-logger: expose the SSH key to PAM (SSH_AUTH_INFO_0)"
			echo "ExposeAuthInfo yes"
		} >> "$sshd_conf"
		# The reload command differs across systems: try them in turn.
		if service sshd reload >/dev/null 2>&1 \
		   || systemctl reload sshd >/dev/null 2>&1 \
		   || systemctl reload ssh >/dev/null 2>&1; then
			echo "==> ExposeAuthInfo enabled, sshd reloaded"
		else
			echo "==> ExposeAuthInfo enabled"
			echo "WARNING: could not reload sshd myself; please reload it" >&2
		fi
	else
		echo "==> $sshd_conf left alone (the reports will say 'pubkey not exposed')"
	fi

	wire_pam /etc/pam.d/sshd
else
	echo "==> SSH logins not reported: sshd_config and /etc/pam.d/sshd left alone"
fi

if [ "$report_console" = yes ]; then
	# The console PAM file differs: FreeBSD groups tty logins under
	# "system", Linux under "login".
	case "$(uname -s)" in
		FreeBSD) wire_pam /etc/pam.d/system ;;
		*)       wire_pam /etc/pam.d/login ;;
	esac
else
	echo "==> console logins not reported: console PAM file left alone"
fi

echo ""
echo "Done. Verify with a NEW SSH login (keep the spare session open):"
echo "    ssh -o PreferredAuthentications=publickey user@host"
echo "then check the deposit directory and syslog (tag net-access-logger)."
