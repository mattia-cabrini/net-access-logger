# net-access-logger

PAM-based access logger. On every login and logout it writes one `.noeml`
message (an e-mail file) reporting date and time, source (console, or SSH
shown as `hostname [address]` when the client's address has a confirmed
reverse record), user, remote IP, authentication method and — for
key-based SSH logins — the
full SSH public key together with its holder, resolved from the comment of
the matching line in the accessing user's `authorized_keys` (via the OpenSSH
`ExposeAuthInfo` directive and the `SSH_AUTH_INFO_0` PAM variable).

Its only jobs are writing files and logging what it does:

- the `.noeml` is built entirely in a temporary path (`mktemp`) and only
  when complete is it moved into the destination directory (`DEPOSIT`):
  first as `<name>.noeml.part`, then — after `chown` and `chmod` — renamed
  to `<name>.noeml`. Whoever watches the directory never sees a partial
  file, nor a root-owned one;
- deposited files belong to the configured user and group (`OWNER`,
  `GROUP`), mode `0640`. The collector always runs as root (PAM session
  stack), so the chown always succeeds;
- every operation is logged to syslog under the tag `net-access-logger`:
  events, deposits (with path), skips, and every error;
- nothing is sent from here: no mailer is invoked. Whatever consumes the
  deposit directory does the rest.

The same script runs unmodified on FreeBSD (OpenPAM, `PAM_SM_FUNC`) and on
Linux (Linux-PAM, `PAM_TYPE`). sshd hands PAM a hostname where its
`UseDNS` default is `yes` (FreeBSD) and a bare address where it is `no`
(upstream, most Linux systems). A delivered address can be enriched into
`hostname [address]` — the reverse record is used only after a
hostname-charset check and forward-confirmation — while a delivered
hostname is reported as such, since none of its addresses is known to be
the peer's; whether DNS is queried at all is decided, like everything
else, at install time. It can never
delay or block a login: the PAM line uses the `optional` control flag and
the heavy lifting happens in a detached worker (`setsid`/`nohup`) while
`pam_exec` returns immediately.

## Requirements

- OpenSSH ≥ 7.6 (for `ExposeAuthInfo`);
- [`cmc-eml`](https://github.com/mattia-cabrini/SimpleQueueMailing) to build
  the messages (path asked at install time);
- `gpg`, only if signing is enabled at install time.

## Installation

```sh
sudo make install
```

The whole configuration — every value of the generated file — is decided
during installation, by answering questions; the file can still be edited
later, but never has to be. The installer asks:

1. the user that will own the deposited `.noeml` files (must exist);
2. their group (must exist);
3. the deposit directory (must exist: it belongs to the consumer of the
   files, not to this package);
4. the recipient of the reports (the `To:` header);
5. the host label used in subjects and filenames (empty = `hostname -s`);
6. the path of `cmc-eml` (empty = `/usr/local/bin/cmc-eml`; a missing
   binary is only warned about — it may be installed later);
7. whether to report SSH logins and whether to report console logins:
   two distinct questions, which decide `SERVICES` and `REMOTE_ONLY` and
   which PAM files get wired;
8. whether the collector may query DNS to name the client in the
   `Source` field (`hostname [address]`): the reverse record of a
   delivered address is used only if it passes a hostname-charset check
   and forward-confirms to that same address;
9. whether to sign the reports with GPG, and if so the key id (it must
   exist in root's keyring), an optional passphrase file (it must be
   readable), and the path of `gpg` itself when it cannot be found
   automatically.

Every answer is validated and asked again until valid, then written to
`/usr/local/etc/net-access-logger.conf`. An existing configuration is never
overwritten, and in that case nothing is asked: the wiring follows the
decisions already recorded there.

The installer then wires the system according to those decisions
(idempotent: what is already wired is detected and reported):

- if SSH logins are reported: `ExposeAuthInfo yes` in
  `/etc/ssh/sshd_config` (one last yes/no question, since it touches the
  sshd configuration), reloading `sshd`, and the `pam_exec` line in
  `/etc/pam.d/sshd`;
- if console logins are reported: the same line in the console PAM file
  (`/etc/pam.d/system` on FreeBSD, `/etc/pam.d/login` on Linux).

Non-interactive: every answer can be given in advance:

```sh
make install OWNER=user GROUP=group DEPOSIT=/dir RECIPIENT=a@b \
             HOSTLABEL=host CMC=/path/to/cmc-eml GPG=/path/to/gpg \
             REPORT_SSH=y REPORT_CONSOLE=n RESOLVE_RHOST=y \
             GPG_SIGN=y SIGN_KEY=id SIGN_PASSFILE=/file \
             SSHD_EXPOSE=y
```

With `DESTDIR` set (staging/packaging) the system wiring is skipped.

> Golden rule: keep a spare SSH session open until you have seen a new
> login succeed.

## Manual wiring (only if you answered no)

In `/etc/ssh/sshd_config`, then reload `sshd`:

```
ExposeAuthInfo yes
```

In `/etc/pam.d/sshd` — and, for console logins, in `/etc/pam.d/system`
(FreeBSD) or `/etc/pam.d/login` (Linux) — at the end of the session stack.
Never in `su` nor `sudo`:

```
session   optional   pam_exec.so   /usr/local/libexec/net-access-logger
```

## Testing

```sh
ssh -o PreferredAuthentications=publickey user@host
```

Then check: the file shows up in `DEPOSIT` with the expected owner, group
and mode `0640`; the login is not slowed down; a logout produces its own
file; syslog (`grep net-access-logger`) has one `deposited ...` line per
event. If `Key Holder` stays `unknown` on a key login, compare the base64
in `SSH_AUTH_INFO_0` with the key field of the `authorized_keys` line: they
must be identical.

## Files

- `net-access-logger` — the collector (`pam_exec` entry + detached worker);
- `net-access-logger.conf.sample` — configuration sample;
- `install.sh` — the installation logic, plain shell;
- `Makefile` — `install` / `uninstall` / `check` (BSD make and GNU make).

## License

MIT — Copyright (c) 2026 Mattia Cabrini. See `LICENSE`.
