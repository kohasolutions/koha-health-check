# The server of the live test: Debian that boots systemd, with MariaDB, a mail server and Koha from Koha's own
# package repository, as a library installs it. No instance yet: tests/live/setup.sh makes one.
ARG BASE=debian:trixie
FROM ${BASE}
ARG SUITE=26.11
ENV container=docker DEBIAN_FRONTEND=noninteractive
# Services must not start while the image is built (policy-rc.d), and the downloaded packages are kept, so that the
# test can reinstall Koha's schedule files (the fix of cron.files) without a network.
RUN printf '#!/bin/sh\nexit 101\n' >/usr/sbin/policy-rc.d && chmod +x /usr/sbin/policy-rc.d \
 && rm -f /etc/apt/apt.conf.d/docker-clean \
 && apt-get -o Acquire::Retries=8 update -qq \
 && apt-get -o Acquire::Retries=8 install -y -qq systemd systemd-sysv dbus sudo cron curl ca-certificates jq \
      exim4-daemon-light mariadb-server
RUN curl -fsSL --retry 8 https://debian.koha-community.org/koha/gpg.asc -o /usr/share/keyrings/koha.asc \
 && echo "deb [signed-by=/usr/share/keyrings/koha.asc] https://debian.koha-community.org/koha ${SUITE} main" \
      >/etc/apt/sources.list.d/koha.list \
 && apt-get -o Acquire::Retries=8 update -qq \
 && apt-get -o Acquire::Retries=8 install -y -qq koha-common \
 && rm -f /usr/sbin/policy-rc.d \
 && systemctl mask getty.target console-getty.service systemd-udevd.service
STOPSIGNAL SIGRTMIN+3
COPY boot.sh /usr/local/sbin/boot.sh
CMD ["/bin/sh", "/usr/local/sbin/boot.sh"]
