# shellcheck shell=bash
# System: room on the disks, memory, and whether the operating system and Koha itself still get fixes.
#
#: System | `system.disk` | a disk Koha uses is 97 % full or out of inodes (✗), or 90 % full (⚠) |
#: System | `system.memory` | under 10 % of memory is free, or Linux killed a process for lack of memory in the last 7 days (⚠) |
#: System | `system.os` | the Debian or Ubuntu release no longer gets free security updates (✗), or will stop within 90 days (⚠) | [Which Ubuntu or Debian](koha-supported-ubuntu-debian-versions)
#: Koha | `koha.version` | this Koha is over two years old, or is a development version (⚠) | [Upgrade Koha](koha-upgrade-step-by-step)

khc_register server check_disk
khc_register server check_memory
khc_register server check_os
khc_register instance check_koha_version

# Percent used, one line per disk that holds something of Koha's: "used mount kind", kind = space | inodes.
khc_disk_usage() {
  local p paths=()
  for p in / "$KHC_VARLIB" "$KHC_LOGS" "$KHC_SPOOL" /var/lib/mysql /tmp; do [ -e "$p" ] && paths+=("$p"); done
  khc_run df -P "${paths[@]}" 2>/dev/null | awk 'NR > 1 { sub(/%/, "", $5); print $5, $6, "space" }' | sort -u
  # Some filesystems have no fixed number of inodes and print "-".
  khc_run df -Pi "${paths[@]}" 2>/dev/null | awk 'NR > 1 && $5 ~ /%/ { sub(/%/, "", $5); print $5, $6, "inodes" }' | sort -u
}

check_disk() {
  local used mount kind worst=0 status=ok detail='' fix='' usage
  usage=$(khc_disk_usage)
  if [ -z "$usage" ]; then
    khc_result warn system.disk "Could not check how full the disks are" "df gave no answer."
    return 0
  fi
  while read -r used mount kind; do
    [ "$used" -gt "$worst" ] && worst=$used
    [ "$used" -ge 90 ] || continue
    status=warn
    detail+="$mount: $used % of its $kind used"$'\n'
    if [ "$kind" = space ]; then
      fix+="sudo du -xh --max-depth=3 $mount | sort -h | tail -n 15    # what takes the room"$'\n'
    else
      fix+="sudo du -x --inodes --max-depth=3 $mount | sort -n | tail -n 15    # where the many small files are"$'\n'
    fi
  done <<<"$usage"
  [ "$worst" -ge 97 ] && status=fail
  case $status in
    ok) khc_result ok system.disk "The disks have room" "fullest: $worst %" ;;
    warn) khc_result warn system.disk "A disk is nearly full" "${detail%$'\n'}" "${fix%$'\n'}" ;;
    fail) khc_result fail system.disk "A disk is full or almost: Koha and its database stop when they cannot write" \
      "${detail%$'\n'}" "${fix%$'\n'}" ;;
  esac
  return 0
}

check_memory() {
  local free killed
  # MemAvailable, not MemFree: Linux uses spare memory as cache and gives it back when asked.
  free=$(awk '/^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2 } END { if (t && a != "") printf "%d", a * 100 / t }' "$KHC_MEMINFO" 2>/dev/null)
  killed=$(khc_run journalctl -k --since '7 days ago' --no-pager -q 2>/dev/null | grep -iE 'out of memory: Killed process')
  if [ -n "$killed" ]; then
    khc_result warn system.memory "Linux killed $(wc -l <<<"$killed" | tr -d ' ') process(es) in the last 7 days because memory ran out" \
      "Last: $(tail -n 1 <<<"$killed" | sed 's/.*[Oo]ut of memory: //' | cut -c1-160)" \
      "ps aux --sort=-rss | head -n 10    # what uses the memory; then add memory or run fewer Plack workers"
  elif [ -z "$free" ]; then
    khc_result warn system.memory "Could not check the free memory" "$KHC_MEMINFO gave no answer."
  elif [ "$free" -lt 10 ]; then
    khc_result warn system.memory "The server is short of memory" "$free % is available." \
      "ps aux --sort=-rss | head -n 10    # what uses it"
  else
    khc_result ok system.memory "There is free memory" "$free % available"
  fi
  return 0
}

# The day free security updates end for ID VERSION_ID. The system's own list (package distro-info-data) is asked
# first, because it is kept up to date; the short list below is copied from it (2026-12) for servers without it.
# Ubuntu: eol-server. Debian: eol-lts. Prints nothing for a release neither list knows.
khc_os_end() {
  local file=$KHC_DISTRO_INFO/$1.csv column=eol-lts day
  [ "$1" = ubuntu ] && column=eol-server
  if [ -r "$file" ]; then
    day=$(awk -F, -v want="$2" -v column="$column" '
      NR == 1 { for (i = 1; i <= NF; i++) { if ($i == column) c = i; if ($i == "eol") e = i } next }
      { v = $1; sub(/ .*/, "", v); if (v == want) { print ($c != "" ? $c : $e); exit } }' "$file")
    [ -n "$day" ] && { printf '%s\n' "$day"; return 0; }
  fi
  case $1-$2 in
    ubuntu-18.04) echo 2023-05-31 ;;
    ubuntu-20.04) echo 2025-05-29 ;;
    ubuntu-22.04) echo 2027-06-01 ;;
    ubuntu-24.04) echo 2029-05-31 ;;
    ubuntu-26.04) echo 2031-05-29 ;;
    debian-11) echo 2026-08-31 ;;
    debian-12) echo 2028-06-30 ;;
    debian-13) echo 2030-06-30 ;;
  esac
}

check_os() {
  local id version name end days kb=koha-supported-ubuntu-debian-versions
  # Read, not sourced: this file is data here, and sourcing would run it.
  id=$(sed -nE 's/^ID="?([^"]*)"?$/\1/p' "$KHC_ETC/os-release" 2>/dev/null)
  version=$(sed -nE 's/^VERSION_ID="?([^"]*)"?$/\1/p' "$KHC_ETC/os-release" 2>/dev/null)
  name=$(sed -nE 's/^PRETTY_NAME="?([^"]*)"?$/\1/p' "$KHC_ETC/os-release" 2>/dev/null)
  end=$(khc_os_end "$id" "$version")
  if [ -z "$end" ]; then
    case $id in
      ubuntu | debian) khc_result warn system.os "Could not check how long this system gets security updates" \
        "${name:-unknown}" "sudo apt install distro-info-data    # the list of dates" "$kb" ;;
      *) khc_result warn system.os "Koha's packages are made for Debian and Ubuntu; this is neither" "${name:-unknown}" "" "$kb" ;;
    esac
    return 0
  fi
  days=$((($(date -d "$end" +%s) - $(date +%s)) / 86400))
  if [ "$days" -lt 0 ]; then
    khc_result fail system.os "The operating system no longer gets free security updates" "$name, since $end." \
      "Move Koha to a new server with the current Debian or Ubuntu LTS." "$kb"
  elif [ "$days" -le 90 ]; then
    khc_result warn system.os "The operating system stops getting free security updates in $days days" "$name, on $end." \
      "Plan the move to a new server with the current Debian or Ubuntu LTS." "$kb"
  else
    khc_result ok system.os "The operating system gets security updates" "$name, until $end"
  fi
  return 0
}

# Koha's version is its date: 26.05 is May 2026, and a release comes every May and November. Months 06 and 12 are
# the development versions in between. The tool cannot know which releases the community maintains today, so it
# states the age, which it does know.
check_koha_version() {
  local code year month age
  code=$(khc_code_version "$1") || return 0 # db.version already said Koha.pm was not found
  [[ $code =~ ^([0-9][0-9])\.([0-9][0-9])\. ]] || return 0
  year=$((10#${BASH_REMATCH[1]})) month=$((10#${BASH_REMATCH[2]}))
  age=$(((10#$(date +%y) - year) * 12 + 10#$(date +%m) - month))
  if [ "$month" = 6 ] || [ "$month" = 12 ]; then
    khc_result warn koha.version "This is a development version of Koha, not a release for libraries" "Koha $code" \
      "apt policy koha-common    # which package source it comes from" koha-upgrade-step-by-step
  elif [ "$age" -gt 24 ]; then
    khc_result warn koha.version "This Koha is over two years old; a new one comes every six months" \
      "Koha $code, $age months old." "apt policy koha-common    # then follow the article" koha-upgrade-step-by-step
  else
    khc_result ok koha.version "Koha is a recent release" "$code"
  fi
  return 0
}
