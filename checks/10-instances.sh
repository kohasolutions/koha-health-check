# shellcheck shell=bash
# Instances: is Koha installed, and can each instance's configuration be read?
#
#: Koha | `koha.installed`, `koha.instances` | Koha's commands are missing; no instance exists |
#: Instance | `instance.config` | `koha-conf.xml` missing, unreadable or not valid XML | [koha-conf.xml not found](koha-conf-xml-not-found)
#: Instance | `instance.enabled`, `instance.apache_site` | the instance is disabled (`koha-disable`); it has no Apache site |
#
# Every other check depends on these two answers, so an instance whose koha-conf.xml cannot be read stops there
# (the function returns 1) instead of producing a cascade of failures that all have the same cause.

khc_register server check_koha_installed
khc_register instance check_instance_config
khc_register instance check_instance_enabled

check_koha_installed() {
  if ! khc_has_koha_functions || ! command -v koha-list >/dev/null 2>&1; then
    khc_result fail koha.installed "Koha's server commands (koha-list, koha-plack …) are not installed" \
      "Not found: $KHC_FUNCTIONS or koha-list. This tool checks a Koha installed from the Debian/Ubuntu packages." \
      "sudo apt install koha-common    # after adding the Koha package repository"
    return 0
  fi
  local n
  n=$(find -L "$KHC_SITES" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l)
  if [ "$n" = 0 ]; then
    khc_result fail koha.instances "Koha is installed but has no instance" "$KHC_SITES is empty." \
      "sudo koha-create --create-db mylibrary    # 'mylibrary' is the name you choose"
  else
    khc_result ok koha.instances "Koha is installed" "$n instance$([ "$n" = 1 ] || echo s)"
  fi
  return 0
}

check_instance_config() {
  local inst=$1 conf="$KHC_SITES/$1/koha-conf.xml"
  if [ ! -e "$conf" ]; then
    khc_result fail instance.config "koha-conf.xml is missing, so this instance cannot start" "Expected: $conf" \
      "ls -l $KHC_SITES/$inst/    # restore koha-conf.xml from your last koha-dump" koha-conf-xml-not-found
    return 1
  fi
  if [ ! -r "$conf" ]; then
    khc_result fail instance.config "koha-conf.xml cannot be read" "$(ls -l "$conf" 2>&1)" \
      "sudo chown root:$inst-koha $conf && sudo chmod 640 $conf" koha-conf-xml-not-found
    return 1
  fi
  local err
  if ! err=$(khc_run xmlstarlet val -e -q "$conf" 2>&1); then
    khc_result fail instance.config "koha-conf.xml is not valid XML, so Koha cannot read it" \
      "$(head -n 3 <<<"$err")" "sudo xmlstarlet val -e $conf    # shows the line to correct" koha-conf-xml-not-found
    return 1
  fi
  khc_result ok instance.config "koha-conf.xml is present and valid"
  return 0
}

check_instance_enabled() {
  local inst=$1 site
  if ! site=$(khc_apache_site "$inst"); then
    khc_result fail instance.apache_site "This instance has no Apache site, so no page of it can be opened" \
      "Not found: $KHC_APACHE/sites-available/$inst.conf" \
      "sudo koha-create --help    # the site file is written by koha-create; restore it from a backup" \
      koha-apache-ports-8080
    return 0
  fi
  # Koha disables an instance by including apache-shared-disable.conf (koha-disable); the same test as is_enabled.
  if grep -q '^[[:space:]]*Include /etc/koha/apache-shared-disable.conf' "$site"; then
    khc_result warn instance.enabled "This instance is disabled: its OPAC and staff pages are switched off" \
      "$site includes apache-shared-disable.conf" "sudo koha-enable $inst && sudo systemctl reload apache2"
  else
    khc_result ok instance.enabled "Instance is enabled"
  fi
  return 0
}
