# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Mattia Cabrini
#
# net-access-logger -- nothing to build; make only installs and removes.
#
# Targets:
#   make install     decide the WHOLE configuration by answering questions,
#                    then wire sshd_config and the PAM files accordingly.
#                    The real work is in install.sh, kept there so it stays
#                    readable plain shell. Every answer can be given in
#                    advance for a non-interactive run:
#                        make install OWNER=u GROUP=g DEPOSIT=/dir \
#                                     RECIPIENT=a@b HOSTLABEL=host \
#                                     CMC=/path GPG=/path \
#                                     REPORT_SSH=y REPORT_CONSOLE=n \
#                                     RESOLVE_RHOST=y \
#                                     GPG_SIGN=y SIGN_KEY=id SIGN_PASSFILE=/f \
#                                     SSHD_EXPOSE=y
#   make uninstall   remove the collector (configuration and PAM/sshd
#                    wiring are kept)
#   make check       syntax-check the shell scripts
#
# Works with both BSD make and GNU make.

PREFIX?=	/usr/local

install: check
	@OWNER="$(OWNER)" GROUP="$(GROUP)" DEPOSIT="$(DEPOSIT)" RECIPIENT="$(RECIPIENT)" \
	 HOSTLABEL="$(HOSTLABEL)" CMC="$(CMC)" GPG="$(GPG)" \
	 REPORT_SSH="$(REPORT_SSH)" REPORT_CONSOLE="$(REPORT_CONSOLE)" \
	 RESOLVE_RHOST="$(RESOLVE_RHOST)" \
	 GPG_SIGN="$(GPG_SIGN)" SIGN_KEY="$(SIGN_KEY)" SIGN_PASSFILE="$(SIGN_PASSFILE)" \
	 SSHD_EXPOSE="$(SSHD_EXPOSE)" \
	 PREFIX="$(PREFIX)" DESTDIR="$(DESTDIR)" sh ./install.sh

uninstall:
	@echo "note: remove the pam_exec lines from /etc/pam.d/sshd and from the"
	@echo "      console PAM file (system/login) BEFORE removing the collector"
	rm -f "$(DESTDIR)$(PREFIX)/libexec/net-access-logger"
	@echo "note: $(PREFIX)/etc/net-access-logger.conf kept; remove it manually if desired"

check:
	@sh -n net-access-logger && echo "net-access-logger: syntax OK"
	@sh -n install.sh && echo "install.sh: syntax OK"

.PHONY: install uninstall check
