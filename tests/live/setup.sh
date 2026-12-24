#!/usr/bin/env bash
# Inside the test server: makes the Koha instance "library" as the installation guide does, fills its database as
# Koha's web installer does (fill.pl), and leaves every service running and one backup made.
set -euo pipefail
sed -i -e 's/^DOMAIN=.*/DOMAIN=".example.org"/' -e 's/^INTRAPORT=.*/INTRAPORT="8080"/' /etc/koha/koha-sites.conf
a2enmod -q rewrite cgi headers proxy_http
# Only for this container: without full privileges mpm-itk cannot hand a request to the instance's user.
printf '<IfModule mpm_itk_module>\n    EnableCapabilities Off\n</IfModule>\n' >/etc/apache2/conf-available/itk.conf
a2enconf -q itk
grep -q '^Listen 8080' /etc/apache2/ports.conf || echo 'Listen 8080' >>/etc/apache2/ports.conf
systemctl restart apache2 mariadb
koha-create --create-db --marcflavor marc21 --zebralang en library
a2dissite -q 000-default
koha-plack --enable library
koha-email-enable library
cp /khc/tests/live/fill.pl /tmp/fill.pl && chmod 644 /tmp/fill.pl
koha-shell library -c 'perl /tmp/fill.pl'
systemctl reset-failed
koha-plack --restart library || koha-plack --start library
koha-worker --all-queues --restart library
systemctl restart apache2 memcached
koha-rebuild-zebra -f library
koha-dump library
# What the installation itself logged is not what the test is about.
for f in /var/log/koha/library/*.log; do : >"$f"; done
