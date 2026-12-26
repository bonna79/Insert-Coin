#!/bin/bash
# =============================================================================
#  Insert-Coin - MAME ROM storage manager (MiSTer FPGA)
#
#  On-screen menu to:
#   - choose where MAME ROMs are stored: micro SD (/media/fat, default) or a
#     connected USB device (/media/usb0 ... /media/usb5) -> <device>/games/mame
#   - download ONLY the Insert-Coin MAME ROMs to that location, with
#     integrity checks (size + MD5 from archive.org, zip test, read-back
#     check after writing, retries)
#   - verify the ROMs already present
#   - find and remove duplicate ROMs
#   - migrate the whole games/mame folder to another device
#   - check that every .mra file resolves to an existing ROM zip
#   - keep a ROM database (rom_db.tsv: the quick verification only reads new
#     or changed ROMs) and a history of every operation (history.log)
#   - keep all settings in mame_storage.ini (edited from the menu)
#   - keep merged ROMs (several regions / other version, bigger than the
#     archive.org copy): never "bad", never re-downloaded or replaced
#   - Insert-Coin setup menu (setup.ini options, same GUI), install / update of
#     the official Insert-Coin files and update run (run.sh), Neo Geo and
#     Game & Watch ROMs also on USB
#   - CRT settings for the menu / scripts picture on the VGA output (15/31 kHz)
#   - every window also works with a USB mouse; "Gestione risorse": two panel
#     file manager (SD / USB), text editor, format a USB disk
#
#  How MiSTer finds MAME ROMs (Main_MiSTer: file_io.cpp findPrefixDir() and
#  support/arcade/mra_loader.cpp set_arcade_root()):
#   MiSTer uses ONE mame folder only: the first existing one in this order
#     /media/usb0..usb5/mame, /media/usb0..usb5/games/mame,
#     /media/network/mame, /media/network/games/mame,
#     /media/fat/cifs/mame, /media/fat/cifs/games/mame,
#     /media/fat/mame, /media/fat/games/mame
#   and an .mra entry zip="pacman.zip" is loaded from <that folder>/pacman.zip.
#   The .mra files only contain zip names (no device path), so they point to
#   the right place as long as all ROMs are in that "active" folder. This
#   script makes sure the folder you choose is the active one.
#
#  Usage:
#   insertcoin_mame_storage.sh               interactive menu
#   insertcoin_mame_storage.sh --download    download missing ROMs (no menu)
#   insertcoin_mame_storage.sh --verify [--full]  verify ROMs already present
#                                            (--full also re-reads unchanged ROMs)
#   insertcoin_mame_storage.sh --history     operation history and errors
#   insertcoin_mame_storage.sh --insertcoin  Insert-Coin setup menu (setup.ini) and update
#   insertcoin_mame_storage.sh --ic-update   Insert-Coin update without menu (run.sh + ROMs)
#   insertcoin_mame_storage.sh --ic-install  install / update only the Insert-Coin files (official list)
#   insertcoin_mame_storage.sh --neogeo | --gnw   Neo Geo ROMs / Game & Watch (SD or USB)
#   insertcoin_mame_storage.sh --crt         CRT settings (VGA output of menu and scripts)
#   insertcoin_mame_storage.sh --crt-off     emergency: remove the CRT settings from MiSTer.ini
#   insertcoin_mame_storage.sh --files       "Gestione risorse": file manager SD / USB (mouse)
#   insertcoin_mame_storage.sh --edit FILE   DOS style text editor (keeps line endings, .bak)
#   insertcoin_mame_storage.sh --db-status   ROM database summary
#   insertcoin_mame_storage.sh --duplicates [--yes]  report (and remove) duplicates
#   insertcoin_mame_storage.sh --check-mra   check .mra -> ROM resolution
#   insertcoin_mame_storage.sh --print-mame-dir   folder MiSTer actually uses
#   insertcoin_mame_storage.sh --print-dest       configured destination folder
#   MS_LIB_ONLY=1 source insertcoin_mame_storage.sh   load functions only
# =============================================================================

MS_VERSION="1.6.0"

# ----- paths (overridable through the environment, used by the test suite) --
MS_BASE="${MS_BASE:-/media/fat}"
MS_MEDIA="${MS_MEDIA:-/media}"
MS_MOUNTS_FILE="${MS_MOUNTS_FILE:-/proc/mounts}"
MS_IC_DIR="${MS_IC_DIR:-$MS_BASE/Scripts/#insertcoin}"
MS_INI="${MS_INI:-$MS_IC_DIR/mame_storage.ini}"
MS_WORK="${MS_WORK:-$MS_IC_DIR/mame_storage}"
MS_LOG="${MS_LOG:-$MS_WORK/mame_storage.log}"
MS_ARCADE_DIRS="${MS_ARCADE_DIRS:-}"
MS_DROP_CACHES="${MS_DROP_CACHES:-/proc/sys/vm/drop_caches}"

MS_ARCHIVE_ITEM="${MS_ARCHIVE_ITEM:-insert_coin_mame}"
MS_ARCHIVE_URL="${MS_ARCHIVE_URL:-https://archive.org/download/$MS_ARCHIVE_ITEM}"
MS_META_URL="${MS_META_URL:-$MS_ARCHIVE_URL/${MS_ARCHIVE_ITEM}_files.xml}"
MS_LIST_URL="${MS_LIST_URL:-https://raw.githubusercontent.com/funkycochise/Insert-Coin/main/Scripts/%23insertcoin/update}"
MS_LIST_FILES="mame.sh mame_cv1k.sh"

MS_TMP_NAME=".ms_tmp"
MS_USB_MAX=5          # MiSTer only looks at usb0..usb5

# ----- colours (prefixed: this file can be sourced by other scripts) --------
MS_C_RED='\033[0;31m'
MS_C_GREEN='\033[0;32m'
MS_C_YELLOW='\033[1;33m'
MS_C_BLUE='\033[0;34m'
MS_C_NC='\033[0m'

# ----- defaults --------------------------------------------------------------
ms_config_defaults() {
   MS_CFG_TARGET="$MS_BASE"
   MS_CFG_VERIFY_MD5=1
   MS_CFG_VERIFY_ZIP=1
   MS_CFG_VERIFY_READBACK=1
   MS_CFG_RETRIES=3
   MS_CFG_USE_IN_INSERTCOIN=1
   MS_CFG_DUP_AFTER_DOWNLOAD=0
   MS_CFG_PACK_TARGET=""
   MS_CFG_UI=mouse
   MS_CFG_MOUSE_SPEED=3
   MS_CFG_UI_BORDERS=auto
}

# =============================================================================
#  Generic helpers
# =============================================================================
ms_log() {
   mkdir -p "$MS_WORK" 2>/dev/null
   printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$MS_LOG" 2>/dev/null
}

ms_say() {   # coloured terminal output + log
   local colour="$1"; shift
   echo -e "${colour}$*${MS_C_NC}"
   ms_log "$*"
}

ms_size() {   # file size in bytes
   local s
   s=$(stat -c %s -- "$1" 2>/dev/null) || s=$(wc -c < "$1" 2>/dev/null)
   echo "${s:-0}" | tr -d ' '
}

ms_md5() {
   md5sum -- "$1" 2>/dev/null | awk '{print tolower($1)}'
}

ms_human() {  # bytes -> human readable
   awk -v b="${1:-0}" 'BEGIN{
      split("B KB MB GB TB", u, " "); i=1
      while (b >= 1024 && i < 5) { b /= 1024; i++ }
      if (i == 1) printf "%d %s", b, u[i]; else printf "%.1f %s", b, u[i] }'
}

ms_free_bytes() {  # free bytes on the filesystem holding $1
   df -Pk -- "$1" 2>/dev/null | awk 'NR==2 {printf "%.0f", $4 * 1024}'
}

ms_fstype() {
   awk -v p="$1" '$2 == p {t=$3} END {print t}' "$MS_MOUNTS_FILE" 2>/dev/null
}

ms_realpath() {
   readlink -f -- "$1" 2>/dev/null || echo "$1"
}

ms_urlencode() {
   local s="$1" out="" c i
   for (( i = 0; i < ${#s}; i++ )); do
      c="${s:i:1}"
      case "$c" in
         [a-zA-Z0-9.~_/-]) out+="$c" ;;
         *) out+=$(printf '%%%02X' "'$c") ;;
      esac
   done
   echo "$out"
}

ms_drop_cache() {  # so that the next read really comes from the device
   sync
   if [ -w "$MS_DROP_CACHES" ]; then
      echo 1 > "$MS_DROP_CACHES" 2>/dev/null
   fi
   return 0
}

ms_strip_ansi() {  # [file] -> text without colour codes (busybox sed has no \x1b: real ESC byte)
   local e
   e=$(printf '\033')
   sed "s/${e}\[[0-9;]*m//g" "$@"
}

ms_python() {
   if command -v python3 >/dev/null 2>&1; then echo python3
   elif command -v python >/dev/null 2>&1; then echo python
   fi
}

ms_zip_ok() {  # 0 = zip archive is readable and all CRCs are good
   local f="$1" py
   # python first: it is always there on MiSTer (Insert-Coin's setup.py needs
   # it), while the busybox unzip may not support -t
   py=$(ms_python)
   if [ -n "$py" ]; then
      "$py" -c 'import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
sys.exit(1 if z.testzip() is not None else 0)' "$f" >/dev/null 2>&1
      return $?
   fi
   if command -v unzip >/dev/null 2>&1 && unzip -tq -- "$f" >/dev/null 2>&1; then
      return 0
   fi
   # no usable tool: at least check the zip signature
   [ "$(head -c 2 -- "$f" 2>/dev/null)" = "PK" ]
}

ms_fetch_progress() {  # url file [expected size] : ms_fetch, showing the MB received while it runs
   local tk rc pct="${MS_PG_PCT:-0}" txt="${MS_PG_TXT:-}" exp="${3:-}"
   if [ "${MS_GAUGE:-0}" != 1 ]; then ms_fetch "$1" "$2"; return; fi
   (
      while sleep 2; do
         s=$(ms_size "$2")
         if [ -n "$exp" ] && [ "$exp" -gt 0 ] 2>/dev/null; then t="$(ms_human "$s") di $(ms_human "$exp")"; else t=$(ms_human "$s"); fi
         ms_progress "$pct" "$txt\\nfile in corso: $t"
      done
   ) &
   tk=$!
   ms_fetch "$1" "$2"; rc=$?
   kill "$tk" 2>/dev/null; wait "$tk" 2>/dev/null
   return "$rc"
}

ms_fetch() {  # url -> file ; 0 on success
   local url="$1" out="$2"
   rm -f -- "$out"
   if command -v curl >/dev/null 2>&1; then
      curl -fsSL --connect-timeout 20 --retry 2 --retry-delay 2 -o "$out" -- "$url" 2>/dev/null && [ -s "$out" ] && return 0
   fi
   if command -v wget >/dev/null 2>&1; then
      wget -q -T 30 -t 2 -O "$out" -- "$url" 2>/dev/null && [ -s "$out" ] && return 0
   fi
   rm -f -- "$out"
   return 1
}

# Progress reporting. In the menu, long jobs run behind a dialog --gauge
# window (ms_run_gauge): the job writes "XXX/pct/text/XXX" blocks on fd 5 and
# its normal output goes to a log shown at the end. Elsewhere: one status line.
ms_progress() {  # pct text
   local pct="${1:-0}"
   MS_PG_PCT="$pct"; MS_PG_TXT="${2:-}"
   [ "$pct" -lt 0 ] 2>/dev/null && pct=0
   [ "$pct" -gt 100 ] 2>/dev/null && pct=100
   if [ "${MS_GAUGE:-0}" = 1 ]; then
      printf 'XXX\n%d\n%s\nXXX\n' "$pct" "$2" >&5 2>/dev/null
   elif [ -t 2 ]; then
      printf '\r[%3d%%] %-66.66s' "$pct" "${2//\\n/ - }" >&2
   fi
   return 0
}

ms_progress_end() { [ "${MS_GAUGE:-0}" = 1 ] || { [ -t 2 ] && printf '\n' >&2; }; return 0; }

ms_pct() { [ "${2:-0}" -gt 0 ] 2>/dev/null && echo $(( $1 * 100 / $2 )) || echo 0; }

ms_list_sizes() {  # dir [maxdepth] -> "size|path" for every file, one process
   if [ -n "${2:-}" ]; then
      find "$1" -maxdepth "$2" -path "$1/$MS_TMP_NAME" -prune -o -type f -exec stat -c '%s|%n' {} + 2>/dev/null
   else
      find "$1" -path "$1/$MS_TMP_NAME" -prune -o -type f -exec stat -c '%s|%n' {} + 2>/dev/null
   fi
}

# =============================================================================
#  Settings (mame_storage.ini, separate from setup.ini so that setup.py never
#  rewrites or drops these keys)
# =============================================================================
ms_ini_get() {
   awk -F= -v k="$2" '
      { gsub(/\r/, "") }
      /^[[:space:]]*[#;\[]/ { next }
      NF < 2 { next }
      { key = $1; gsub(/^[ \t]+|[ \t]+$/, "", key)
        if (key == k) { v = substr($0, index($0, "=") + 1); gsub(/^[ \t]+|[ \t]+$/, "", v); print v; exit } }
   ' "$1" 2>/dev/null
}

ms_bool() { case "$1" in 0|1) echo "$1" ;; *) echo "$2" ;; esac; }

ms_valid_target() {  # only the SD root or /media/usbN are accepted
   local t="$1"
   [ "$t" = "$MS_BASE" ] && return 0
   case "$t" in
      "$MS_MEDIA"/usb[0-9]|"$MS_MEDIA"/usb[0-9][0-9]) return 0 ;;
   esac
   return 1
}

ms_config_load() {
   ms_config_defaults
   [ -f "$MS_INI" ] || return 0
   local v
   v=$(ms_ini_get "$MS_INI" target)
   if [ -n "$v" ]; then
      if ms_valid_target "$v"; then MS_CFG_TARGET="$v"
      else ms_log "invalid target '$v' in $MS_INI, using $MS_BASE"; fi
   fi
   MS_CFG_VERIFY_MD5=$(ms_bool "$(ms_ini_get "$MS_INI" verify_md5)" 1)
   MS_CFG_VERIFY_ZIP=$(ms_bool "$(ms_ini_get "$MS_INI" verify_zip)" 1)
   MS_CFG_VERIFY_READBACK=$(ms_bool "$(ms_ini_get "$MS_INI" verify_readback)" 1)
   MS_CFG_USE_IN_INSERTCOIN=$(ms_bool "$(ms_ini_get "$MS_INI" use_in_insertcoin)" 1)
   MS_CFG_DUP_AFTER_DOWNLOAD=$(ms_bool "$(ms_ini_get "$MS_INI" remove_duplicates_after_download)" 0)
   v=$(ms_ini_get "$MS_INI" retries)
   case "$v" in [1-9]) MS_CFG_RETRIES="$v" ;; esac
   v=$(ms_ini_get "$MS_INI" packs_target)
   if [ -n "$v" ] && ms_valid_target "$v"; then MS_CFG_PACK_TARGET="$v"; fi
   v=$(ms_ini_get "$MS_INI" interface)
   case "$v" in mouse|dialog) MS_CFG_UI="$v" ;; esac
   v=$(ms_ini_get "$MS_INI" mouse_speed)
   case "$v" in [1-5]) MS_CFG_MOUSE_SPEED="$v" ;; esac
   v=$(ms_ini_get "$MS_INI" window_borders)
   case "$v" in auto|lines|ascii) MS_CFG_UI_BORDERS="$v" ;; esac
   return 0
}

ms_config_save() {  # atomic write + read back check
   mkdir -p "$(dirname "$MS_INI")" || return 1
   local tmp="$MS_INI.tmp.$$"
   {
      echo "; Insert-Coin MAME storage settings (edit from the menu:"
      echo ";   /media/fat/Scripts/insertcoin_mame_storage.sh)"
      echo "[mame_storage]"
      echo "target=$MS_CFG_TARGET"
      echo "verify_md5=$MS_CFG_VERIFY_MD5"
      echo "verify_zip=$MS_CFG_VERIFY_ZIP"
      echo "verify_readback=$MS_CFG_VERIFY_READBACK"
      echo "retries=$MS_CFG_RETRIES"
      echo "use_in_insertcoin=$MS_CFG_USE_IN_INSERTCOIN"
      echo "remove_duplicates_after_download=$MS_CFG_DUP_AFTER_DOWNLOAD"
      echo "packs_target=$MS_CFG_PACK_TARGET"
      echo "interface=$MS_CFG_UI"
      echo "mouse_speed=$MS_CFG_MOUSE_SPEED"
      echo "window_borders=$MS_CFG_UI_BORDERS"
   } > "$tmp" || { rm -f "$tmp"; return 1; }
   sync
   mv -f "$tmp" "$MS_INI" || { rm -f "$tmp"; return 1; }
   sync
   [ "$(ms_ini_get "$MS_INI" target)" = "$MS_CFG_TARGET" ] || return 1
   ms_log "settings saved: target=$MS_CFG_TARGET md5=$MS_CFG_VERIFY_MD5 zip=$MS_CFG_VERIFY_ZIP readback=$MS_CFG_VERIFY_READBACK retries=$MS_CFG_RETRIES insertcoin=$MS_CFG_USE_IN_INSERTCOIN dup=$MS_CFG_DUP_AFTER_DOWNLOAD"
   return 0
}

# =============================================================================
#  Devices and MiSTer mame folder resolution
# =============================================================================
ms_is_mounted() {
   awk -v p="$1" '$2 == p {f = 1} END {exit !f}' "$MS_MOUNTS_FILE" 2>/dev/null
}

ms_target_available() {  # SD is always there; a USB target must be mounted
   [ "$1" = "$MS_BASE" ] && return 0
   ms_is_mounted "$1"
}

ms_usb_index() { local b="${1##*/usb}"; echo "$b"; }

ms_list_usb() {  # mounted /media/usbN, sorted by N
   awk -v m="$MS_MEDIA/usb" '
      index($2, m) == 1 { n = substr($2, length(m) + 1); if (n ~ /^[0-9]+$/) print n }
   ' "$MS_MOUNTS_FILE" 2>/dev/null | sort -n -u | while read -r n; do echo "$MS_MEDIA/usb$n"; done
}

ms_device_name() {
   if [ "$1" = "$MS_BASE" ]; then echo "micro SD"
   else echo "USB $(ms_usb_index "$1")"; fi
}

ms_dest_dir() { echo "${1:-$MS_CFG_TARGET}/games/mame"; }

ms_candidates() {  # MiSTer search order (see header)
   local x
   for (( x = 0; x <= MS_USB_MAX; x++ )); do
      echo "$MS_MEDIA/usb$x/mame"
      echo "$MS_MEDIA/usb$x/games/mame"
   done
   echo "$MS_MEDIA/network/mame"
   echo "$MS_MEDIA/network/games/mame"
   echo "$MS_BASE/cifs/mame"
   echo "$MS_BASE/cifs/games/mame"
   echo "$MS_BASE/mame"
   echo "$MS_BASE/games/mame"
}

ms_effective_mame_dir() {  # the folder MiSTer will really read ROMs from
   local d list=()
   mapfile -t list < <(ms_candidates)
   for d in "${list[@]}"; do
      if [ -d "$d" ]; then echo "$d"; return 0; fi
   done
   return 1
}

ms_mister_mame_dir() {  # effective folder, or MiSTer's default when none exists
   ms_effective_mame_dir || echo "$MS_BASE/games/mame"
}

ms_all_mame_dirs() {  # every existing mame folder (incl. usb6+), unique by device:inode (one disk mounted twice counts once)
   local d seen=" " r n
   {
      ms_candidates
      while IFS= read -r d; do
         n=$(ms_usb_index "$d")
         if [ "$n" -gt "$MS_USB_MAX" ] 2>/dev/null; then
            echo "$d/mame"; echo "$d/games/mame"
         fi
      done < <(ms_list_usb)
   } | while IFS= read -r d; do
      [ -d "$d" ] || continue
      r=$(ms_dir_id "$d")
      case "$seen" in *" $r "*) continue ;; esac
      seen="$seen$r "
      echo "$d"
   done
}

ms_dir_id() {  # dir -> device:inode (same folder even through two mount points)
   stat -L -c '%d:%i' -- "$1" 2>/dev/null || ms_realpath "$1"
}

ms_same_dir() {
   [ "$(ms_realpath "$1")" = "$(ms_realpath "$2")" ] && return 0
   [ -e "$1" ] && [ -e "$2" ] && [ "$(ms_dir_id "$1")" = "$(ms_dir_id "$2")" ]
}

ms_double_mounts() {  # -> "mountpoint<TAB>mountpoint<TAB>device" for every device mounted twice under /media/usbN
   awk -v m="$MS_MEDIA/usb" 'index($2, m) == 1 && substr($2, length(m) + 1) ~ /^[0-9]+$/ {
         if ($1 in first) print first[$1] "\t" $2 "\t" $1; else first[$1] = $2 }' "$MS_MOUNTS_FILE" 2>/dev/null
}

ms_count_files() {
   find "$1" -path "$1/$MS_TMP_NAME" -prune -o -type f -print 2>/dev/null | wc -l | tr -d ' '
}

ms_dir_bytes() {  # approximate size of a folder (du is fast even with thousands of files)
   du -sk -- "$1" 2>/dev/null | awk '{printf "%.0f", $1 * 1024} END {if (NR == 0) print 0}'
}

ms_write_test() {  # write, flush, re-read from the device and compare
   local dir="$1" t a b
   mkdir -p "$dir/$MS_TMP_NAME" 2>/dev/null || return 1
   t="$dir/$MS_TMP_NAME/write_test.$$"
   head -c 262144 /dev/urandom > "$t" 2>/dev/null || { rm -f "$t"; return 1; }
   a=$(ms_md5 "$t")
   ms_drop_cache
   b=$(ms_md5 "$t")
   rm -f "$t"
   rmdir "$dir/$MS_TMP_NAME" 2>/dev/null
   [ -n "$a" ] && [ "$a" = "$b" ]
}

# Problems that make MiSTer ignore the configured destination
ms_status_warnings() {
   local dest eff
   dest=$(ms_dest_dir)
   if ! ms_target_available "$MS_CFG_TARGET"; then
      echo "ATTENZIONE: $(ms_device_name "$MS_CFG_TARGET") ($MS_CFG_TARGET) non e' collegato/montato."
   fi
   if [ "$MS_CFG_TARGET" != "$MS_BASE" ] && [ "$(ms_usb_index "$MS_CFG_TARGET")" -gt "$MS_USB_MAX" ] 2>/dev/null; then
      echo "ATTENZIONE: MiSTer cerca le ROM solo su usb0..usb$MS_USB_MAX: $MS_CFG_TARGET viene ignorato."
   fi
   eff=$(ms_effective_mame_dir)
   if [ -n "$eff" ] && [ -d "$dest" ] && ! ms_same_dir "$eff" "$dest"; then
      echo "ATTENZIONE: MiSTer usa $eff (ha priorita') e NON $dest."
      echo "  Usa 'Migra cartella games/mame' per spostare tutto nella destinazione."
   fi
   if [ -n "$eff" ] && [ ! -d "$dest" ]; then
      echo "Nota: $dest non esiste ancora (verra' creata). Ora MiSTer usa $eff."
   fi
   local d n dirs=() a b dev
   while IFS=$'\t' read -r a b dev; do
      [ -n "$a" ] && echo "Nota: $a e $b sono lo stesso disco ($dev) montato due volte: viene contato una volta sola."
   done < <(ms_double_mounts)
   mapfile -t dirs < <(ms_all_mame_dirs)
   for d in "${dirs[@]}"; do
      [ -n "$eff" ] && ms_same_dir "$d" "$eff" && continue
      n=$(ms_count_files "$d")
      [ "$n" -gt 0 ] && echo "Nota: $n file in $d NON sono usati da MiSTer (voce 6 per spostarli o eliminarli)."
   done
   return 0
}

# =============================================================================
#  ROM list and archive.org metadata
# =============================================================================
ms_rom_list() {  # unique ROM names from Insert-Coin's mame.sh + mame_cv1k.sh
   local f src files=()
   mkdir -p "$MS_WORK" 2>/dev/null
   for f in $MS_LIST_FILES; do
      src="$MS_IC_DIR/update/$f"
      if [ ! -f "$src" ]; then
         src="$MS_WORK/$f"
         if ! ms_fetch "$MS_LIST_URL/$f" "$src.new"; then
            [ -f "$src" ] || continue
         else
            mv -f "$src.new" "$src"
         fi
      fi
      files+=("$src")
   done
   [ "${#files[@]}" -gt 0 ] || return 1
   sed -n 's/^[[:space:]]*dl[[:space:]][[:space:]]*"\([^"/]*\)".*/\1/p' "${files[@]}" | tr -d '\r' | awk 'NF && !seen[$0]++'
}

declare -A MS_META_SIZE=() MS_META_MD5=()
MS_META_OK=0

ms_meta_parse() {  # archive.org _files.xml -> "name<TAB>size<TAB>md5"
   awk '
      /<file[ \t]/ {
         name = ""; size = ""; md5 = ""
         if (match($0, /name="[^"]*"/)) name = substr($0, RSTART + 6, RLENGTH - 7)
         gsub(/&amp;/, "\\&", name); gsub(/&apos;/, "'\''", name); gsub(/&quot;/, "\"", name)
      }
      /<size>/ { s = $0; sub(/.*<size>/, "", s); sub(/<\/size>.*/, "", s); size = s }
      /<md5>/  { s = $0; sub(/.*<md5>/, "", s);  sub(/<\/md5>.*/, "", s);  md5 = tolower(s) }
      /<\/file>/ { if (name != "") print name "\t" size "\t" md5; name = "" }
   ' "$1"
}

ms_meta_load() {  # fills MS_META_SIZE / MS_META_MD5 ; cached copy used offline
   local cache="$MS_WORK/${MS_ARCHIVE_ITEM}_files.xml" name size md5
   mkdir -p "$MS_WORK" 2>/dev/null
   MS_META_SIZE=(); MS_META_MD5=(); MS_META_OK=0
   if ms_fetch "$MS_META_URL" "$cache.new" && grep -q "<files" "$cache.new"; then
      mv -f "$cache.new" "$cache"
   else
      rm -f "$cache.new"
      [ -f "$cache" ] && ms_log "archive.org metadata not reachable, using cached copy"
   fi
   [ -f "$cache" ] || { ms_log "no archive.org metadata: only zip/size checks"; return 1; }
   while IFS=$'\t' read -r name size md5; do
      [ -n "$name" ] || continue
      MS_META_SIZE["$name"]="$size"
      MS_META_MD5["$name"]="$md5"
   done < <(ms_meta_parse "$cache")
   [ "${#MS_META_SIZE[@]}" -gt 0 ] && MS_META_OK=1
   [ "$MS_META_OK" = 1 ]
}

# =============================================================================
#  ROM database and history
#   rom_db.tsv  one line per ROM file that was checked:
#      path  size  mtime  md5  status(ok|bad)  reason  epoch  source
#   The file is a journal: new lines are appended (an interrupted job keeps
#   what it already checked), the last line of a path wins, status "del"
#   forgets it. ms_romdb_compact rewrites it with one line per path.
#   A ROM whose size and date did not change since an "ok" check is not read
#   again by the quick verification.
#   history.log  what every operation did: one line per event, tab separated
#      date  operation  result  file  detail
#   with a RIEPILOGO line at the end of each operation.
# =============================================================================
MS_RDB="${MS_RDB:-$MS_WORK/rom_db.tsv}"
MS_HIST="${MS_HIST:-$MS_WORK/history.log}"
MS_HIST_MAX="${MS_HIST_MAX:-20000}"
declare -A MS_RDB_E=()

ms_romdb_load() {  # fills MS_RDB_E[path]="size<TAB>mtime<TAB>md5<TAB>status<TAB>reason<TAB>epoch<TAB>source"
   local p rest
   MS_RDB_E=()
   [ -s "$MS_RDB" ] || return 0
   while IFS=$'\t' read -r p rest; do
      [ -n "$p" ] && MS_RDB_E["$p"]="$rest"
   done < <(awk -F'\t' 'NF >= 5 { if (!($1 in a)) o[++n] = $1; a[$1] = $0 }
      END { for (i = 1; i <= n; i++) { split(a[o[i]], f, "\t"); if (f[5] != "del") print a[o[i]] } }' "$MS_RDB")
   return 0
}

ms_romdb_put() {  # path status reason source [md5] [size] [mtime]
   # no empty fields ("-"): bash "read" with IFS=tab would merge them
   local p="$1" st="$2" why="${3//$'\t'/ }" src="${4:--}" md5="${5:--}" size="${6:-}" mt="${7:-}" now line
   [ -n "$why" ] || why="-"
   [ -n "$size" ] || size=$(ms_size "$p")
   [ -n "$mt" ] || mt=$(stat -c %Y -- "$p" 2>/dev/null || echo 0)
   now=$(date +%s)
   line="$size"$'\t'"$mt"$'\t'"$md5"$'\t'"$st"$'\t'"$why"$'\t'"$now"$'\t'"$src"
   MS_RDB_E["$p"]="$line"
   mkdir -p "$MS_WORK" 2>/dev/null
   printf '%s\t%s\n' "$p" "$line" >> "$MS_RDB" 2>/dev/null
   return 0
}

ms_romdb_forget() {  # path [source]
   unset 'MS_RDB_E["$1"]'
   [ -s "$MS_RDB" ] || return 0
   printf '%s\t0\t0\t-\tdel\t-\t%s\t%s\n' "$1" "$(date +%s)" "${2:--}" >> "$MS_RDB" 2>/dev/null
   return 0
}

ms_romdb_move() {  # old_path new_path source : the file was copied and verified identical
   local e md5 st why
   e="${MS_RDB_E[$1]:-}"
   if [ -n "$e" ]; then
      IFS=$'\t' read -r _ _ md5 st why _ _ <<< "$e"
      ms_romdb_forget "$1" "$3"
      [ "$md5" = "-" ] && md5=""
      ms_romdb_put "$2" "$st" "$why" "$3" "$md5"
   else
      ms_romdb_forget "$2" "$3"   # unknown copy: must be verified again
   fi
}

# 0 = the quick verification can trust the last check of this file
ms_romdb_fresh() {  # path size mtime want_md5
   local e esize emt emd5 est esrc
   e="${MS_RDB_E[$1]:-}"
   [ -n "$e" ] || return 1
   IFS=$'\t' read -r esize emt emd5 est _ _ esrc <<< "$e"
   [ "$est" = ok ] && [ "$esize" = "$2" ] && [ "$emt" = "$3" ] || return 1
   [ "$esrc" = MERGE ] && return 0       # merged ROM kept on purpose: not the archive.org one
   [ -z "$4" ] || [ "$MS_CFG_VERIFY_MD5" != 1 ] || [ "$emd5" = "$4" ]
}

ms_romdb_trusted() {  # path : merged ROM (several regions / other version) kept on purpose
   local e esrc
   e="${MS_RDB_E[$1]:-}"
   [ -n "$e" ] || return 1
   IFS=$'\t' read -r _ _ _ _ _ _ esrc <<< "$e"
   [ "$esrc" = MERGE ]
}

# stdin: name<TAB>path<TAB>size<TAB>mtime<TAB>reason<TAB>archive_size
# stdout: same + <TAB>KEEP|BAD<TAB>detail
# KEEP = readable zip (every CRC tested) that holds every part CRC the .mra
# files ask for, or (no CRC in the .mra files) bigger than the archive.org copy
ms_merge_classify() {
   local py
   py=$(ms_python); [ -n "$py" ] || { awk -F'\t' '{ print $0 "\tBAD\tpython non disponibile" }'; return 0; }
   "$py" -c '
import sys, zipfile
idx = {}
try:
    for line in open(sys.argv[1]):
        z, _, c = line.rstrip("\n").partition("\t")
        idx.setdefault(z, set()).add(c)
except OSError:
    pass
for line in sys.stdin:
    f = line.rstrip("\n").split("\t")
    if len(f) < 6:
        continue
    name, path, size, asize = f[0], f[1], f[2], f[5]
    try:
        with zipfile.ZipFile(path) as z:
            good = z.testzip() is None
            have = {"%08x" % (i.CRC & 0xffffffff) for i in z.infolist()}
        # a real zip ends with its end record: bytes after it = damaged / appended data
        with open(path, "rb") as fh:
            fh.seek(0, 2); fsz = fh.tell(); fh.seek(max(0, fsz - 65557)); tail = fh.read()
        k = tail.rfind(b"PK\x05\x06")
        if k < 0 or k + 22 + int.from_bytes(tail[k + 20:k + 22], "little") != len(tail):
            good = False
    except Exception:
        good, have = False, set()
    want = idx.get(name.lower(), set())
    if not good:
        res, det = "BAD", "archivio zip danneggiato"
    else:
        try:
            big = int(size or 0) > int(asize or 0) > 0
        except ValueError:
            big = False
        n = len(want & have)
        if want and n == len(want):
            res, det = "KEEP", "zip integro con tutti i CRC richiesti dagli MRA (%d/%d)" % (n, len(want))
        elif big:
            # merged sets of several regions are bigger: never thrown away
            cov = (" (CRC MRA %d/%d)" % (n, len(want))) if want else ""
            res, det = "KEEP", "zip integro e piu grande della copia archive.org (merge)" + cov
        elif want:
            res, det = "BAD", "zip integro ma mancano CRC richiesti dagli MRA (%d/%d)" % (n, len(want))
        else:
            res, det = "BAD", "zip integro ma diverso da archive.org e nessun CRC negli MRA per verificarlo"
    print("\t".join(f[:6] + [res, det]), flush=True)
' "$MS_WORK/mra_crc.idx" 2>>"$MS_LOG"
}

ms_romdb_compact() {  # one line per path, deleted entries dropped ; atomic
   local t="$MS_RDB.new"
   if [ -f "$MS_RDB" ]; then
      awk -F'\t' 'NF >= 5 { if (!($1 in a)) o[++n] = $1; a[$1] = $0 }
         END { for (i = 1; i <= n; i++) { split(a[o[i]], f, "\t"); if (f[5] != "del") print a[o[i]] } }' "$MS_RDB" > "$t" &&
         mv -f -- "$t" "$MS_RDB"
      rm -f -- "$t"
   fi
   if [ -f "$MS_HIST" ] && [ "$(wc -l < "$MS_HIST")" -gt "$MS_HIST_MAX" ]; then
      tail -n "$MS_HIST_MAX" "$MS_HIST" > "$MS_HIST.new" && mv -f -- "$MS_HIST.new" "$MS_HIST"
   fi
   return 0
}

ms_hist() {  # operation result file detail
   mkdir -p "$MS_WORK" 2>/dev/null
   printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2" "${3//$'\t'/ }" "${4//$'\t'/ }" >> "$MS_HIST" 2>/dev/null
   return 0
}

ms_hist_run() {  # operation summary : end of an operation
   ms_hist "$1" RIEPILOGO "" "$2"
   ms_romdb_compact
}

ms_romdb_stats() {  # dir -> report of the ROMs of the Insert-Coin list in dir
   local dir="$1" names=() name e st ok=0 bad=0 never=0 missing=0 last=""
   ms_romdb_load
   mapfile -t names < <(ms_rom_list 2>/dev/null)
   for name in "${names[@]}"; do
      if [ ! -e "$dir/$name" ]; then missing=$(( missing + 1 )); continue; fi
      e="${MS_RDB_E[$dir/$name]:-}"
      IFS=$'\t' read -r _ _ _ st _ <<< "$e"
      case "$st" in ok) ok=$(( ok + 1 )) ;; bad) bad=$(( bad + 1 )) ;; *) never=$(( never + 1 )) ;; esac
   done
   [ -f "$MS_HIST" ] && last=$(awk -F'\t' '$2 == "VERIFICA" && $3 == "RIEPILOGO" { l = $1 } END { print l }' "$MS_HIST")
   echo "Database ROM: $MS_RDB"
   echo "Cartella: $dir"
   echo "ROM nell'elenco Insert-Coin: ${#names[@]}"
   echo "  verificate e corrette: $ok"
   echo "  non valide (da riscaricare): $bad"
   echo "  presenti ma mai verificate: $never"
   echo "  mancanti: $missing"
   echo "Ultima verifica: ${last:-mai}"
   if [ "$bad" -gt 0 ]; then
      echo
      echo "ROM non valide:"
      for name in "${names[@]}"; do
         e="${MS_RDB_E[$dir/$name]:-}"
         IFS=$'\t' read -r _ _ _ st why _ <<< "$e"
         [ "$st" = bad ] && echo "  $name: $why"
      done
   fi
   return 0
}

ms_hist_summary() {  # -> RIEPILOGO lines, newest first
   [ -s "$MS_HIST" ] || { echo "Storico vuoto."; return 0; }
   awk -F'\t' '$3 == "RIEPILOGO" { printf "%s  %-12s %s\n", $1, $2, $5 }' "$MS_HIST" | tail -n 200 | ms_tac
}

ms_hist_errors() {  # -> error events, newest first
   [ -s "$MS_HIST" ] || { echo "Storico vuoto."; return 0; }
   awk -F'\t' '$3 == "ERRORE" { printf "%s  %-12s %s: %s\n", $1, $2, $4, $5 }' "$MS_HIST" | tail -n 300 | ms_tac
}

ms_tac() { awk '{ l[NR] = $0 } END { for (i = NR; i > 0; i--) print l[i] }'; }

# =============================================================================
#  Verified download of one ROM
#   return 0 = downloaded and verified, 2 = already present, 1 = failed
#   MS_LAST_MSG holds the reason
# =============================================================================
ms_check_file() {  # file name -> 0 good, 1 bad (MS_LAST_MSG = reason)
   local f="$1" name="$2" want_size want_md5 got
   want_size="${MS_META_SIZE[$name]:-}"
   want_md5="${MS_META_MD5[$name]:-}"
   MS_LAST_MD5=""
   if [ ! -s "$f" ]; then MS_LAST_MSG="file vuoto o mancante"; return 1; fi
   if [ -n "$want_size" ]; then
      got=$(ms_size "$f")
      if [ "$got" != "$want_size" ]; then MS_LAST_MSG="dimensione errata ($got invece di $want_size)"; return 1; fi
   fi
   if [ "$MS_CFG_VERIFY_MD5" = 1 ] && [ -n "$want_md5" ]; then
      got=$(ms_md5 "$f")
      MS_LAST_MD5="$got"
      if [ "$got" != "$want_md5" ]; then MS_LAST_MSG="MD5 errato"; return 1; fi
   fi
   if [ "$MS_CFG_VERIFY_ZIP" = 1 ] && ! ms_zip_ok "$f"; then
      MS_LAST_MSG="archivio zip danneggiato"; return 1
   fi
   MS_LAST_MSG="ok"
   return 0
}

ms_download_rom() {
   local name="$1" dir="$2" target tmpdir tmp attempt before after
   MS_LAST_MSG=""
   case "$name" in ""|*/*|.*) MS_LAST_MSG="nome non valido"; return 1 ;; esac
   target="$dir/$name"
   if [ -s "$target" ]; then MS_LAST_MSG="gia' presente"; return 2; fi
   [ -e "$target" ] && rm -f -- "$target"          # zero byte leftover
   tmpdir="$dir/$MS_TMP_NAME"
   mkdir -p "$tmpdir" || { MS_LAST_MSG="impossibile creare $tmpdir"; return 1; }
   tmp="$tmpdir/$name.part"
   for (( attempt = 1; attempt <= MS_CFG_RETRIES; attempt++ )); do
      rm -f -- "$tmp"
      if ! ms_fetch_progress "$MS_ARCHIVE_URL/$(ms_urlencode "$name")" "$tmp" "${MS_META_SIZE[$name]:-}"; then
         MS_LAST_MSG="download fallito"
         ms_log "$name: attempt $attempt: download failed"
         continue
      fi
      before=""
      if [ "$MS_CFG_VERIFY_READBACK" = 1 ] && [ -z "${MS_META_MD5[$name]:-}" ]; then
         before=$(ms_md5 "$tmp")   # no reference MD5: compare with what was received
      fi
      if [ "$MS_CFG_VERIFY_READBACK" = 1 ]; then
         ms_drop_cache              # following checks read back from the device
      fi
      if ! ms_check_file "$tmp" "$name"; then
         ms_log "$name: attempt $attempt: $MS_LAST_MSG"
         continue
      fi
      if [ -n "$before" ]; then
         after=$(ms_md5 "$tmp")
         if [ "$before" != "$after" ]; then
            MS_LAST_MSG="rilettura diversa dai dati scritti"
            ms_log "$name: attempt $attempt: read-back mismatch"
            continue
         fi
      fi
      if [ -e "$target" ]; then     # appeared meanwhile: keep the existing one
         rm -f -- "$tmp"; MS_LAST_MSG="gia' presente"; return 2
      fi
      if ! mv -f -- "$tmp" "$target"; then
         MS_LAST_MSG="spostamento in $dir fallito"; break
      fi
      sync
      if [ ! -s "$target" ] || { [ -n "${MS_META_SIZE[$name]:-}" ] && [ "$(ms_size "$target")" != "${MS_META_SIZE[$name]}" ]; }; then
         MS_LAST_MSG="file finale non valido"; rm -f -- "$target"; continue
      fi
      rmdir "$tmpdir" 2>/dev/null
      ms_log "$name: downloaded and verified ($attempt)"
      [ -n "$MS_LAST_MD5" ] || MS_LAST_MD5="$before"
      ms_romdb_put "$target" ok "scaricata e verificata" "${MS_OP:-DOWNLOAD}" "$MS_LAST_MD5"
      ms_hist "${MS_OP:-DOWNLOAD}" OK "$target" "scaricata e verificata (tentativo $attempt)"
      MS_LAST_MSG="ok"
      return 0
   done
   rm -f -- "$tmp"
   rmdir "$tmpdir" 2>/dev/null
   ms_log "$name: FAILED: $MS_LAST_MSG"
   ms_hist "${MS_OP:-DOWNLOAD}" ERRORE "$target" "$MS_LAST_MSG"
   return 1
}

# Put back originals left in .ms_tmp/old by an interrupted re-download
ms_restore_backups() {
   local dir="$1" f
   [ -d "$dir/$MS_TMP_NAME/old" ] || return 0
   for f in "$dir/$MS_TMP_NAME/old"/*; do
      [ -f "$f" ] || continue
      if [ ! -e "$dir/${f##*/}" ]; then
         mv -f -- "$f" "$dir/${f##*/}" && ms_log "restored interrupted backup ${f##*/}"
      fi
   done
   rmdir "$dir/$MS_TMP_NAME/old" "$dir/$MS_TMP_NAME" 2>/dev/null
   return 0
}

# Common checks before writing to the destination ; sets MS_DEST
ms_prepare_dest() {
   MS_DEST=$(ms_dest_dir)
   if ! ms_target_available "$MS_CFG_TARGET"; then
      MS_LAST_MSG="$(ms_device_name "$MS_CFG_TARGET") ($MS_CFG_TARGET) non e' montato: collegalo o cambia destinazione."
      return 1
   fi
   if ! mkdir -p "$MS_DEST"; then
      MS_LAST_MSG="impossibile creare $MS_DEST"
      return 1
   fi
   ms_restore_backups "$MS_DEST"
   if ! ms_write_test "$MS_DEST"; then
      MS_LAST_MSG="test di scrittura/lettura fallito su $MS_DEST (dispositivo in sola lettura o difettoso?)"
      return 1
   fi
   return 0
}

ms_download_all() {  # non-interactive worker, prints progress ; 0 if no failure
   local names=() name i=0 n ok=0 skip=0 fail=0 rc need=0 free failed=() never=0 known_bad=0 e st
   MS_OP=DOWNLOAD
   if ! ms_prepare_dest; then ms_say "$MS_C_RED" "Errore: $MS_LAST_MSG"; ms_hist DOWNLOAD ERRORE "" "$MS_LAST_MSG"; return 1; fi
   ms_romdb_load
   ms_status_warnings
   mapfile -t names < <(ms_rom_list)
   n=${#names[@]}
   if [ "$n" -eq 0 ]; then ms_say "$MS_C_RED" "Errore: elenco ROM non disponibile."; return 1; fi
   if ms_meta_load; then
      echo "Metadati archive.org caricati: controllo dimensione + MD5 attivo."
   else
      ms_say "$MS_C_YELLOW" "Metadati archive.org non disponibili: solo controllo zip e rilettura."
   fi
   for name in "${names[@]}"; do
      [ -s "$MS_DEST/$name" ] || need=$(( need + ${MS_META_SIZE[$name]:-0} ))
   done
   free=$(ms_free_bytes "$MS_DEST")
   if [ -n "$free" ] && [ "$need" -gt 0 ] && [ "$need" -gt "$free" ]; then
      ms_say "$MS_C_RED" "Spazio insufficiente su $MS_DEST: servono $(ms_human "$need"), liberi $(ms_human "$free")."
      return 1
   fi
   ms_say "$MS_C_BLUE" "Download ROM MAME in $MS_DEST ($n ROM nell'elenco, da scaricare circa $(ms_human "$need"))"
   for name in "${names[@]}"; do
      i=$(( i + 1 ))
      if [ -s "$MS_DEST/$name" ]; then
         skip=$(( skip + 1 ))
         e="${MS_RDB_E[$MS_DEST/$name]:-}"; st=""
         [ -n "$e" ] && IFS=$'\t' read -r _ _ _ st _ <<< "$e"
         case "$st" in ok) ;; bad) known_bad=$(( known_bad + 1 )) ;; *) never=$(( never + 1 )) ;; esac
         (( i % 100 == 0 )) && ms_progress $(( i * 100 / n )) "Controllo ROM presenti ($i/$n)"
         continue
      fi
      ms_progress $(( i * 100 / n )) "ROM $i di $n: $name\\nscaricate $ok - gia' presenti $skip - errori $fail"
      printf '[%d/%d] %s ... ' "$i" "$n" "$name"
      ms_download_rom "$name" "$MS_DEST"; rc=$?
      case $rc in
         0) ok=$(( ok + 1 )); echo -e "${MS_C_GREEN}OK${MS_C_NC}" ;;
         2) skip=$(( skip + 1 )); echo "presente" ;;
         *) fail=$(( fail + 1 )); failed+=("$name"); echo -e "${MS_C_RED}ERRORE: $MS_LAST_MSG${MS_C_NC}" ;;
      esac
   done
   ms_progress 100 "Fatto"; ms_progress_end
   ms_say "$MS_C_BLUE" "Fine: $ok scaricate e verificate, $skip gia' presenti, $fail errori."
   if [ "$fail" -gt 0 ]; then
      printf '%s\n' "${failed[@]}" > "$MS_WORK/failed.lst"
      echo "ROM non scaricate: ${failed[*]}"
      echo "Elenco errori: $MS_WORK/failed.lst"
   fi
   if [ "$never" -gt 0 ] || [ "$known_bad" -gt 0 ]; then
      ms_say "$MS_C_YELLOW" "Nel database: $never ROM presenti mai verificate, $known_bad segnate non valide (usa 'Verifica integrita' ROM')."
   fi
   ms_hist_run DOWNLOAD "$MS_DEST: $ok scaricate, $skip gia' presenti, $fail errori ($never mai verificate, $known_bad non valide nel database)"
   if [ "$MS_CFG_DUP_AFTER_DOWNLOAD" = 1 ]; then
      ms_dup_scan && ms_dup_delete
   fi
   [ "$fail" -eq 0 ]
}

# Verify ROMs already present ; writes MS_WORK/bad.lst
#   mode "quick" (default): ROMs whose size and date did not change since an
#   "ok" check in the database are not read again ; "full": read everything
ms_verify_existing() {
   local mode="${1:-quick}" names=() name n=0 bad=0 good=0 unknown=0 cached=0 dest total i=0
   local size mt f p want merged=0 mcand=()
   declare -A cur=()
   dest=$(ms_dest_dir)
   : > "$MS_WORK/bad.lst" 2>/dev/null || { mkdir -p "$MS_WORK"; : > "$MS_WORK/bad.lst"; }
   [ -d "$dest" ] || { ms_say "$MS_C_RED" "$dest non esiste."; return 1; }
   ms_meta_load || ms_say "$MS_C_YELLOW" "Metadati archive.org non disponibili: solo test zip."
   mapfile -t names < <(ms_rom_list)
   total=${#names[@]}
   ms_progress 0 "Lettura database e dimensioni dei file..."
   ms_romdb_load
   # size and date of every file with one process
   while IFS='|' read -r size mt f; do
      [ -n "$f" ] && cur["${f##*/}"]="$size|$mt"
   done < <(find "$dest" -maxdepth 1 -type f -exec stat -c '%s|%Y|%n' {} + 2>/dev/null)
   if [ "$mode" = full ]; then
      ms_say "$MS_C_BLUE" "Verifica completa ROM in $dest (rilettura di tutti i file)..."
   else
      ms_say "$MS_C_BLUE" "Verifica ROM in $dest (solo nuove o cambiate dall'ultimo controllo)..."
   fi
   for name in "${names[@]}"; do
      i=$(( i + 1 ))
      p="$dest/$name"
      [ -e "$p" ] || continue
      n=$(( n + 1 ))
      size=""; mt=""
      if [ -n "${cur[$name]:-}" ]; then size="${cur[$name]%%|*}"; mt="${cur[$name]#*|}"; fi
      want="${MS_META_MD5[$name]:-}"
      if [ "$mode" != full ] && [ -n "$size" ] && ms_romdb_fresh "$p" "$size" "$mt" "$want" &&
         { [ -z "${MS_META_SIZE[$name]:-}" ] || [ "${MS_META_SIZE[$name]}" = "$size" ] || ms_romdb_trusted "$p"; }; then
         good=$(( good + 1 )); cached=$(( cached + 1 ))
         [ -n "${MS_META_SIZE[$name]:-}" ] || unknown=$(( unknown + 1 ))
         (( cached % 50 == 0 )) && ms_progress $(( i * 100 / total )) "Verifica ROM $n: $name (gia' controllata)\\ncorrette $good - non valide $bad - dal database $cached"
         continue
      fi
      ms_progress $(( i * 100 / total )) "Verifica ROM $n: $name\\ncorrette $good - non valide $bad - dal database $cached"
      if ms_check_file "$p" "$name"; then
         good=$(( good + 1 ))
         [ -n "${MS_META_SIZE[$name]:-}" ] || unknown=$(( unknown + 1 ))
         ms_romdb_put "$p" ok "verificata" VERIFICA "$MS_LAST_MD5" "$size" "$mt"
      else
         case "$MS_LAST_MSG" in
            "dimensione errata"*|"MD5 errato")
               # different from archive.org: maybe a merged / other version, decided below
               mcand+=("$name"$'\t'"$p"$'\t'"$size"$'\t'"$mt"$'\t'"$MS_LAST_MSG"$'\t'"${MS_META_SIZE[$name]:-0}")
               continue ;;
         esac
         bad=$(( bad + 1 ))
         printf '%s\t%s\n' "$name" "$MS_LAST_MSG" >> "$MS_WORK/bad.lst"
         ms_romdb_put "$p" bad "$MS_LAST_MSG" VERIFICA "$MS_LAST_MD5" "$size" "$mt"
         ms_hist VERIFICA ERRORE "$p" "$MS_LAST_MSG"
      fi
   done
   : > "$MS_WORK/merge_kept.txt"
   if [ "${#mcand[@]}" -gt 0 ]; then
      local mname mp msz mmt mwhy res detail
      ms_progress 96 "ROM diverse da archive.org: controllo se sono merge complete (CRC degli MRA)..."
      ms_mra_scan "" >/dev/null 2>&1
      while IFS=$'\t' read -r mname mp msz mmt mwhy _ res detail; do
         [ -n "$mname" ] || continue
         if [ "$res" = KEEP ]; then
            good=$(( good + 1 )); merged=$(( merged + 1 ))
            ms_romdb_put "$mp" ok "versione diversa da archive.org, tenuta: $detail" MERGE "" "$msz" "$mmt"
            ms_hist VERIFICA TENUTA "$mp" "versione diversa da archive.org ($mwhy): $detail"
            printf '%s\t%s\n' "$mname" "$detail" >> "$MS_WORK/merge_kept.txt"
         else
            bad=$(( bad + 1 ))
            printf '%s\t%s\n' "$mname" "$mwhy; $detail" >> "$MS_WORK/bad.lst"
            ms_romdb_put "$mp" bad "$mwhy; $detail" VERIFICA "" "$msz" "$mmt"
            ms_hist VERIFICA ERRORE "$mp" "$mwhy; $detail"
         fi
      done < <(printf '%s\n' "${mcand[@]}" | ms_merge_classify)
   fi
   ms_progress 100 "Fatto"; ms_progress_end
   if [ "$merged" -gt 0 ]; then
      echo "ROM diverse da archive.org ma complete (merge o altra versione): $merged, tenute e mai sostituite:"
      awk -F'\t' '{ print "  " $1 " (" $2 ")" }' "$MS_WORK/merge_kept.txt"
   fi
   ms_say "$MS_C_BLUE" "Verificate $n ROM: $good corrette, $bad da riscaricare ($unknown senza riferimento archive.org)."
   if [ "$cached" -gt 0 ]; then
      echo "Di queste $cached erano gia' state controllate e non sono cambiate (database): non rilette."
      echo "Per rileggere tutto usa la verifica completa."
   fi
   ms_hist_run VERIFICA "$dest ($mode): $n ROM, $good corrette ($cached dal database), $bad non valide"
   [ "$bad" -eq 0 ]
}

ms_redownload_bad() {  # keeps the old file until the new one is verified
   local name reason dest bakdir ok=0 fail=0 n i=0
   dest=$(ms_dest_dir)
   MS_OP=RISCARICA
   ms_prepare_dest || { ms_say "$MS_C_RED" "Errore: $MS_LAST_MSG"; return 1; }
   ms_romdb_load
   bakdir="$dest/$MS_TMP_NAME/old"
   mkdir -p "$bakdir" || return 1
   n=$(wc -l < "$MS_WORK/bad.lst" | tr -d ' ')
   while IFS=$'\t' read -r name reason; do
      [ -n "$name" ] || continue
      i=$(( i + 1 ))
      if ms_romdb_trusted "$dest/$name"; then   # merged ROM: never replaced
         echo "$name: tenuta (ROM merge / altra versione), non sostituita"; continue
      fi
      ms_progress $(( i * 100 / n )) "Nuovo download $i di $n: $name"
      mv -f -- "$dest/$name" "$bakdir/$name" 2>/dev/null
      printf '%s (%s) ... ' "$name" "$reason"
      if ms_download_rom "$name" "$dest"; then
         rm -f -- "$bakdir/$name"; ok=$(( ok + 1 )); echo "OK"
      else
         mv -f -- "$bakdir/$name" "$dest/$name" 2>/dev/null
         fail=$(( fail + 1 )); echo "ERRORE: $MS_LAST_MSG (file originale ripristinato)"
      fi
   done < "$MS_WORK/bad.lst"
   rmdir "$bakdir" "$dest/$MS_TMP_NAME" 2>/dev/null
   ms_say "$MS_C_BLUE" "Riscaricate: $ok, errori: $fail"
   ms_hist_run RISCARICA "$dest: $ok riscaricate, $fail errori (originale tenuto)"
   [ "$fail" -eq 0 ]
}

# =============================================================================
#  Duplicates
#   Writes MS_WORK/dup_delete.lst (path<TAB>reason, safe to delete) and
#   MS_WORK/dup_report.txt (human readable, incl. items that are only reported)
# =============================================================================
ms_dup_scan() {
   local dest eff d f rel other a b lst rep names_file
   dest=$(ms_dest_dir)
   lst="$MS_WORK/dup_delete.lst"; rep="$MS_WORK/dup_report.txt"
   mkdir -p "$MS_WORK"; : > "$lst"; : > "$rep"
   eff=$(ms_effective_mame_dir)
   names_file="$MS_WORK/romlist.txt"
   ms_rom_list > "$names_file" 2>/dev/null

   ms_progress 0 "Preparazione..."
   {
      echo "Controllo duplicati - destinazione: $dest"
      echo "Cartella usata da MiSTer: ${eff:-nessuna}"
      echo
   } >> "$rep"

   # 1) leftovers: zero byte files, wget copies (name.zip.1), temporary files
   ms_progress 2 "Ricerca file vuoti e residui di download..."
   while IFS= read -r d; do
      while IFS= read -r -d '' f; do
         printf '%s\t%s\n' "$f" "file vuoto o residuo di download" >> "$lst"
      done < <(find "$d" -type f \( -size 0 -o -name '*.zip.[0-9]' -o -name '*.zip.[0-9][0-9]' -o -path "*/$MS_TMP_NAME/*.part" -o -path "*/$MS_TMP_NAME/write_test.*" \) -print0 2>/dev/null)
   done < <(ms_all_mame_dirs)

   # 2) same name with different upper/lower case in one folder (ext4 drives)
   ms_progress 8 "Ricerca nomi uguali con maiuscole/minuscole diverse..."
   while IFS= read -r d; do
      find "$d" -maxdepth 1 -type f -print 2>/dev/null | awk -F/ '
         { n = $NF; l = tolower(n); c[l]++; p[l] = p[l] "\t" $0 }
         END { for (l in c) if (c[l] > 1) print substr(p[l], 2) }' |
      while IFS=$'\t' read -r -a group; do
         local keep="" g same=1 lc
         for g in "${group[@]}"; do
            if grep -qxF "${g##*/}" "$names_file"; then keep="$g"; fi
         done
         if [ -z "$keep" ]; then
            for g in "${group[@]}"; do
               lc="${g##*/}"; lc="${lc,,}"
               [ "${g##*/}" = "$lc" ] && keep="$g"
            done
         fi
         [ -n "$keep" ] || keep="${group[0]}"
         a=$(ms_md5 "$keep")
         for g in "${group[@]}"; do
            [ "$g" = "$keep" ] && continue
            [ "$(ms_md5 "$g")" = "$a" ] || same=0
         done
         if [ "$same" = 1 ]; then
            for g in "${group[@]}"; do
               [ "$g" = "$keep" ] || printf '%s\t%s\n' "$g" "stesso file di ${keep##*/} (maiuscole/minuscole)" >> "$lst"
            done
         else
            echo "SOLO SEGNALATO: nomi uguali ma contenuto diverso: ${group[*]}" >> "$rep"
         fi
      done
   done < <(ms_all_mame_dirs)

   # 3) the same ROM in another mame folder (only when the destination is the
   #    folder MiSTer uses, otherwise deleting could remove the copies in use)
   ms_progress 12 "Lettura cartella $dest..."
   local -A dsize=()
   local size total i
   if [ -d "$dest" ]; then
      while IFS='|' read -r size f; do
         [ -n "$f" ] && dsize["${f#"$dest"/}"]="$size"
      done < <(ms_list_sizes "$dest")
   fi
   if [ -d "$dest" ] && [ -n "$eff" ] && ms_same_dir "$eff" "$dest"; then
      local cands=() others=()
      while IFS= read -r other; do
         ms_same_dir "$other" "$dest" || others+=("$other")
      done < <(ms_all_mame_dirs)
      for other in "${others[@]}"; do
         ms_progress 15 "Lettura cartella $other..."
         while IFS='|' read -r size f; do
            [ -n "$f" ] || continue
            rel="${f#"$other"/}"
            [ "$size" -gt 0 ] 2>/dev/null || continue
            [ -n "${dsize[$rel]:-}" ] || continue
            if [ "${dsize[$rel]}" = "$size" ]; then
               cands+=("$f|$dest/$rel")
            else
               echo "SOLO SEGNALATO: $f diverso da $dest/$rel (dimensione diversa, tenuti entrambi)" >> "$rep"
            fi
         done < <(ms_list_sizes "$other")
      done
      total=${#cands[@]}; i=0
      local pair
      for pair in "${cands[@]}"; do
         i=$(( i + 1 ))
         f="${pair%%|*}"; other="${pair#*|}"
         ms_progress $(( 20 + 60 * i / total )) "Confronto copie su altre periferiche ($i/$total)\n${f##*/}"
         # never delete the same physical file seen through two paths
         [ "$(stat -c '%d:%i' -- "$f" 2>/dev/null)" = "$(stat -c '%d:%i' -- "$other" 2>/dev/null)" ] && continue
         if [ "$(ms_md5 "$f")" = "$(ms_md5 "$other")" ]; then
            printf '%s\t%s\n' "$f" "copia identica di $other" >> "$lst"
         else
            echo "SOLO SEGNALATO: $f diverso da $other (tenuti entrambi)" >> "$rep"
         fi
      done
   elif [ -n "$eff" ] && [ -d "$dest" ]; then
      echo "Copie su altri dispositivi NON controllate: MiSTer usa $eff e non $dest." >> "$rep"
      echo "Esegui prima 'Migra cartella games/mame'." >> "$rep"
   fi

   # 4) same content under different names in the destination: reported only,
   #    because each .mra asks for a precise zip name. Only files with the same
   #    size are hashed.
   if [ -d "$dest" ]; then
      local same=()
      mapfile -t same < <(ms_list_sizes "$dest" 1 | awk -F'|' '
         { n = $2; l = tolower(n) } l ~ /\.zip$/ && $1 > 0 { print $1 "|" n }' | sort -t'|' -k1,1n | awk -F'|' '
         { s[NR] = $1; p[NR] = $2 }
         END { for (i = 1; i <= NR; i++) if (s[i] == s[i-1] || s[i] == s[i+1]) print p[i] }')
      total=${#same[@]}; i=0
      for f in "${same[@]}"; do
         i=$(( i + 1 ))
         ms_progress $(( 80 + 19 * i / total )) "Confronto ROM con la stessa dimensione ($i/$total)\n${f##*/}"
         printf '%s\t%s\n' "$(ms_md5 "$f")" "$f"
      done | sort | awk -F'\t' '
         $1 == last { if (!shown) { print "SOLO SEGNALATO: contenuto identico (servono per .mra diversi): " lastp; shown = 1 }
                      print "      " $2; next }
         { last = $1; lastp = $2; shown = 0 }' >> "$rep"
   fi
   ms_progress 100 "Fatto"

   sort -u -o "$lst" "$lst"
   echo >> "$rep"
   if [ -s "$lst" ]; then
      echo "File che possono essere eliminati in sicurezza: $(wc -l < "$lst" | tr -d ' ')" >> "$rep"
      awk -F'\t' '{print "  " $1 "  (" $2 ")"}' "$lst" >> "$rep"
   else
      echo "Nessun duplicato da eliminare." >> "$rep"
   fi
   ms_log "duplicate scan: $(wc -l < "$lst" | tr -d ' ') removable"
   [ -s "$lst" ]
}

ms_dup_delete() {  # deletes what ms_dup_scan marked as safe
   local f reason n=0 d
   [ -s "$MS_WORK/dup_delete.lst" ] || return 0
   while IFS=$'\t' read -r f reason; do
      [ -n "$f" ] && [ -f "$f" ] || continue
      if rm -f -- "$f"; then
         n=$(( n + 1 )); ms_log "deleted duplicate: $f ($reason)"
         ms_romdb_forget "$f" DUPLICATI; ms_hist DUPLICATI ELIMINATO "$f" "$reason"
      fi
   done < "$MS_WORK/dup_delete.lst"
   while IFS= read -r d; do       # clean empty temp folders
      rmdir "$d/$MS_TMP_NAME" 2>/dev/null
   done < <(ms_all_mame_dirs)
   : > "$MS_WORK/dup_delete.lst"
   ms_say "$MS_C_BLUE" "Eliminati $n file duplicati."
   ms_hist_run DUPLICATI "eliminati $n file duplicati"
}

# =============================================================================
#  Migration of a whole mame folder (copy, verify, then delete the source)
# =============================================================================


# .mra analysis engine (python, one pass). Keeps a database (mra_db.json) with
# size+date and the parsed content of every .mra and the CRC list of every zip,
# so later runs only read the files that were added or changed; entries of
# deleted files are dropped. Real .mra files are always taken; symbolic links
# (Insert-Coin builds its menus with them) only when they point to an existing
# .mra, never followed into folders; dead links are listed.
read -r -d '' MS_PY_MRA <<'PYEOF'
import json, os, re, sys, zipfile, time
# usage: scan WORKDIR ROOT DIR...   (ROOT = parent of the mame folder MiSTer uses, or "")
VERSION = 2
work, root, dirs = sys.argv[2], sys.argv[3], sys.argv[4:]
ATTR = re.compile(r"([A-Za-z_]+)\s*=\s*(?:\"([^\"]*)\"|'([^']*)')")
ZIPA = re.compile(r"(?:^|\s)zip\s*=\s*(?:\"([^\"]*)\"|'([^']*)')")
ROM = re.compile(r"<rom\b([^>]*?)(/?)>", re.I)
PART = re.compile(r"<part\b([^>]*?)/?>", re.I)
def say(pct, text):
    print("@P %d %s" % (pct, text), flush=True)
def sig(st):
    return "%d:%d" % (st.st_mtime_ns, st.st_size)
dbp = os.path.join(work, "mra_db.json")
try:
    db = json.load(open(dbp))
    if db.get("version") != VERSION:
        raise ValueError
except Exception:
    db = {"version": VERSION, "mra": {}, "zip": {}}
# 1) find .mra files: real files always, links only if they point to an existing .mra
say(1, "Ricerca dei file .mra...")
dead, seen, count = [], {}, 0
for d in dirs:
    if not os.path.isdir(d):
        continue
    for cur, dn, fn in os.walk(d, followlinks=False):
        for n in dn:
            p = os.path.join(cur, n)
            if os.path.islink(p) and not os.path.exists(p):
                dead.append("%s -> %s" % (p, os.readlink(p)))
        for n in fn:
            count += 1
            if count % 500 == 0:
                say(2, "Ricerca dei file .mra: %d file esaminati" % count)
            p = os.path.join(cur, n)
            if os.path.islink(p):
                if not os.path.exists(p):
                    dead.append("%s -> %s" % (p, os.readlink(p)))
                    continue
                if not os.path.isfile(p):
                    continue
            if not n.lower().endswith(".mra"):
                continue
            r = os.path.realpath(p)
            if r in seen and not (seen[r] != r and p == r):
                continue
            seen[r] = p                    # prefer the real file over a link to it

files = [(p, r) for r, p in seen.items()]
# 2) parse only new or changed .mra (database by real path)
old, new = db["mra"], {}
parsed = cached = 0
total = len(files) or 1
for i, (p, r) in enumerate(files, 1):
    if i % 100 == 0:
        say(5 + 60 * i // total, "Lettura MRA %d di %d (nuovi o modificati: %d)\\n%s" % (i, len(files), parsed, os.path.basename(p)))
    try:
        s = sig(os.stat(r))
    except OSError:
        continue
    e = old.get(r)
    if e and e.get("sig") == s:
        cached += 1
        e["path"] = p
        new[r] = e
        continue
    parsed += 1
    try:
        txt = open(r, encoding="utf-8", errors="replace").read()
    except OSError:
        continue
    zips = [a or b for a, b in ZIPA.findall(txt)]
    roms = []
    for m in ROM.finditer(txt):
        if m.group(2) == "/":
            continue
        a = {k.lower(): (v1 or v2) for k, v1, v2 in ATTR.findall(m.group(1))}
        end = txt.find("</rom>", m.end())
        body = txt[m.end(): end if end >= 0 else len(txt)]
        need = {}
        for pm in PART.finditer(body):
            pa = {k.lower(): (v1 or v2) for k, v1, v2 in ATTR.findall(pm.group(1))}
            c = pa.get("crc", "").strip().lower()
            z = pa.get("zip") or a.get("zip") or ""
            if c and z:
                need.setdefault(z, set()).add(c.zfill(8))
        roms += [[z, sorted(c)] for z, c in need.items()]
    new[r] = {"sig": s, "path": p, "zips": zips, "roms": roms}
removed = len(set(old) - set(new))
db["mra"] = new
with open(os.path.join(work, "mra_files.lst"), "w") as f:
    for e in new.values():
        f.write(e["path"] + "\n")
with open(os.path.join(work, "mra_deadlinks.txt"), "w") as f:
    for l in dead:
        f.write(l + "\n")
with open(os.path.join(work, "mra_zips.txt"), "w") as f:
    for e in new.values():
        for z in e["zips"]:
            f.write("%s\t%s\n" % (e["path"], z))
idx = set()
for e in new.values():
    for spec, crcs in e["roms"]:
        for z in spec.split("|"):
            z = z.strip().rsplit("/", 1)[-1].lower()
            if z:
                idx.update("%s\t%s" % (z, c) for c in crcs)
with open(os.path.join(work, "mra_crc.idx"), "w") as f:
    for l in sorted(idx):
        f.write(l + "\n")
# 3) CRC check against the zips of the folder MiSTer uses (zip contents cached too)
checked = bad = 0
zold, znew = db["zip"], {}
def crcs(z):
    p = root + z if z.startswith("/") else os.path.join(root, "mame", z)
    if p in znew:
        return znew[p]["crcs"]
    try:
        s = sig(os.stat(p))
    except OSError:
        return None
    e = zold.get(p)
    if not (e and e.get("sig") == s):
        try:
            c = sorted("%08x" % (i.CRC & 0xffffffff) for i in zipfile.ZipFile(p).infolist())
        except Exception:
            c = []
        e = {"sig": s, "crcs": c}
    znew[p] = e
    return e["crcs"]
badf = open(os.path.join(work, "mra_crc_bad.txt"), "w")
if root:
    n = 0
    for e in new.values():
        n += 1
        if n % 100 == 0:
            say(65 + 30 * n // total, "Controllo CRC dentro gli zip: MRA %d di %d" % (n, len(new)))
        for spec, want in e["roms"]:
            have, exists = set(), False
            for z in [x.strip() for x in spec.split("|") if x.strip()]:
                h = crcs(z)
                if h is not None:
                    exists = True
                    have.update(h)
            if not exists:
                continue
            checked += 1
            miss = set(want) - have
            if miss:
                bad += 1
                badf.write("%s\t%s\t%d/%d\n" % (os.path.basename(e["path"]), spec, len(want) - len(miss), len(want)))
    db["zip"] = znew
badf.close()
tmp = dbp + ".tmp"
with open(tmp, "w") as f:
    json.dump(db, f)
os.replace(tmp, dbp)
print("@S %d %d %d %d %d %d %d" % (len(new), len(dead), parsed, cached, removed, checked, bad), flush=True)
PYEOF

ms_mra_scan() {  # [mame_root] -> files in MS_WORK, sets MS_MRA_STATS="mra dead parsed cached removed checked bad"
   local py line
   py=$(ms_python); [ -n "$py" ] || { MS_MRA_STATS="0 0 0 0 0 0 0"; return 1; }
   mkdir -p "$MS_WORK"
   MS_MRA_STATS=""
   local dirs=()
   mapfile -t dirs < <(ms_mra_dirs)
   while IFS= read -r line; do
      case "$line" in
         "@P "*) line="${line#@P }"; ms_progress "${line%% *}" "${line#* }" ;;
         "@S "*) MS_MRA_STATS="${line#@S }" ;;
      esac
   done < <("$py" -c "$MS_PY_MRA" scan "$MS_WORK" "${1:-}" "${dirs[@]}" 2>>"$MS_LOG")
   [ -n "$MS_MRA_STATS" ] || { MS_MRA_STATS="0 0 0 0 0 0 0"; return 1; }
   ms_log "mra scan: $MS_MRA_STATS (mra dead parsed cached removed checked bad)"
   MS_MRA_IDX_OK=1
   return 0
}

ms_mra_files() { ms_mra_scan ""; }
ms_mra_crc_index() { ms_mra_scan ""; }

ms_mra_score() {  # zipname file -> "matched/expected" CRCs the .mra files ask for in that zip
   local py
   py=$(ms_python); [ -n "$py" ] && [ -s "$MS_WORK/mra_crc.idx" ] || { echo "0/0"; return 0; }
   "$py" -c '
import sys, zipfile
name = sys.argv[1].lower()
want = set()
for line in open(sys.argv[3]):
    z, _, c = line.rstrip("\n").partition("\t")
    if z == name:
        want.add(c)
try:
    have = {"%08x" % (i.CRC & 0xffffffff) for i in zipfile.ZipFile(sys.argv[2]).infolist()}
except Exception:
    print("-1/%d" % len(want)); sys.exit(0)
print("%d/%d" % (len(want & have), len(want)))
' "$1" "$2" "$MS_WORK/mra_crc.idx" 2>/dev/null || echo "0/0"
}

# Decide which of two different copies of the same ROM to keep.
# Order: zip readable > MD5 of archive.org > CRCs asked by the .mra files >
# bigger file > the one already in the destination. Sets MS_PICK (src|dst)
# and MS_PICK_WHY.
ms_pick_better() {  # src_file dst_file
   local s="$1" d="$2" name="${1##*/}" zs zd want ms md ss sd ssz dsz
   zs=0; zd=0
   ms_zip_ok "$s" && zs=1
   ms_zip_ok "$d" && zd=1
   if [ "$zs" != "$zd" ]; then
      if [ "$zs" = 1 ]; then MS_PICK=src; else MS_PICK=dst; fi
      MS_PICK_WHY="l'altra copia e' uno zip danneggiato"; return 0
   fi
   want="${MS_META_MD5[$name]:-}"
   if [ -n "$want" ]; then
      ms=$(ms_md5 "$s"); md=$(ms_md5 "$d")
      if [ "$ms" = "$want" ] && [ "$md" != "$want" ]; then MS_PICK=src; MS_PICK_WHY="MD5 uguale a quello di Insert-Coin (archive.org)"; return 0; fi
      if [ "$md" = "$want" ] && [ "$ms" != "$want" ]; then MS_PICK=dst; MS_PICK_WHY="MD5 uguale a quello di Insert-Coin (archive.org)"; return 0; fi
   fi
   if [ "${MS_MRA_IDX_OK:-0}" = 1 ]; then
      ss=$(ms_mra_score "$name" "$s"); sd=$(ms_mra_score "$name" "$d")
      if [ "${ss#*/}" != 0 ] && [ "${ss%/*}" != "${sd%/*}" ]; then
         if [ "${ss%/*}" -gt "${sd%/*}" ]; then MS_PICK=src; else MS_PICK=dst; fi
         MS_PICK_WHY="CRC richiesti dagli MRA: $ss contro $sd"; return 0
      fi
   fi
   ssz=$(ms_size "$s"); dsz=$(ms_size "$d")
   if [ "$ssz" -gt "$dsz" ]; then MS_PICK=src; MS_PICK_WHY="piu' grande ($(ms_human "$ssz") contro $(ms_human "$dsz"))"; return 0; fi
   if [ "$dsz" -gt "$ssz" ]; then MS_PICK=dst; MS_PICK_WHY="piu' grande ($(ms_human "$dsz") contro $(ms_human "$ssz"))"; return 0; fi
   MS_PICK=dst; MS_PICK_WHY="stessa dimensione e nessun riferimento: tenuta quella gia' presente"
   return 0
}

ms_migrate() {  # src_dir dst_dir ; writes MS_WORK/migrate_report.txt
   local src="$1" dst="$2" f rel tmp need=0 free moved=0 dups=0 conflicts=0 errors=0 rep
   local replaced=0 discard="$MS_WORK/migrate_discarded.lst" dname
   rep="$MS_WORK/migrate_report.txt"
   mkdir -p "$MS_WORK"; : > "$rep"; : > "$discard"
   MS_MRA_IDX_OK=0
   if [ ! -d "$src" ]; then echo "Sorgente $src inesistente" | tee -a "$rep"; return 1; fi
   local rsrc rdst
   rsrc=$(ms_realpath "$src")
   rdst=$(ms_realpath "$(dirname "$dst")")/$(basename "$dst")
   if [ "$rsrc" = "$rdst" ]; then echo "Sorgente e destinazione coincidono." | tee -a "$rep"; return 1; fi
   case "$rdst/" in "$rsrc/"*)
      echo "La destinazione e' dentro la sorgente." | tee -a "$rep"; return 1 ;;
   esac
   mkdir -p "$dst" || { echo "Impossibile creare $dst" | tee -a "$rep"; return 1; }
   if ms_same_dir "$src" "$dst"; then echo "Sorgente e destinazione coincidono." | tee -a "$rep"; return 1; fi
   if ! ms_write_test "$dst"; then echo "Test di scrittura/lettura fallito su $dst" | tee -a "$rep"; return 1; fi
   ms_restore_backups "$src"
   ms_romdb_load

   echo "Analisi di $src in corso (calcolo spazio necessario)..."
   local size total=0 count=0
   # one stat call for all files instead of one process per file (slow on MiSTer)
   while IFS='|' read -r size f; do
      [ -n "$f" ] || continue
      total=$(( total + 1 ))
      rel="${f#"$src"/}"
      if [ ! -e "$dst/$rel" ]; then need=$(( need + size )); count=$(( count + 1 ))
      else need=$(( need + size )); fi      # a better copy may replace the existing one
   done < <(find "$src" -path "$src/$MS_TMP_NAME" -prune -o -type f -exec stat -c '%s|%n' {} + 2>/dev/null)
   free=$(ms_free_bytes "$dst")
   if [ -n "$free" ] && [ "$need" -gt "$free" ]; then
      echo "Spazio insufficiente su $dst: servono $(ms_human "$need"), liberi $(ms_human "$free")." | tee -a "$rep"
      return 1
   fi
   ms_say "$MS_C_BLUE" "Migrazione $src -> $dst: $total file, $count da copiare ($(ms_human "$need"))"
   echo "Ogni file viene copiato, riletto e confrontato: con molti GB puo' richiedere decine di minuti."
   local i=0 idx_built=0
   mkdir -p "$dst/$MS_TMP_NAME" || return 1
   ms_meta_load >/dev/null 2>&1
   dname="$(ms_device_name "$(ms_device_of "$src")") ($src)"

   while IFS= read -r -d '' f; do
      rel="${f#"$src"/}"
      i=$(( i + 1 ))
      if [ ! -s "$f" ]; then rm -f -- "$f"; continue; fi
      if [ -e "$dst/$rel" ]; then
         if [ "$(ms_size "$f")" = "$(ms_size "$dst/$rel")" ] && [ "$(ms_md5 "$f")" = "$(ms_md5 "$dst/$rel")" ]; then
            rm -f -- "$f"; dups=$(( dups + 1 ))
            ms_log "migrate: $rel already in destination, source copy removed"
            ms_romdb_forget "$f" MIGRAZIONE
            continue
         fi
         # two different copies: keep the better one in the destination, the
         # other one stays (or ends up) in the source folder as "discarded"
         conflicts=$(( conflicts + 1 ))
         if [ "$idx_built" = 0 ]; then
            idx_built=1
            ms_progress $(( i * 100 / total )) "Copie diverse trovate: lettura dei CRC richiesti dagli MRA..."
            ms_mra_crc_index
         fi
         ms_progress $(( i * 100 / total )) "File $i di $total: confronto $rel\\nspostati $moved - gia' presenti $dups - copie diverse $conflicts - errori $errors"
         case "$rel" in
            */*) MS_PICK=dst; MS_PICK_WHY="file in sottocartella: tenuta quella gia' presente" ;;
            *)   ms_pick_better "$f" "$dst/$rel" ;;
         esac
         if [ "$MS_PICK" = dst ]; then
            printf '%s\t%s\n' "$f" "scartata, in $dst tenuta quella migliore: $MS_PICK_WHY" >> "$discard"
            echo "SCARTATA: $f ($MS_PICK_WHY)" >> "$rep"
            continue
         fi
         # the source copy is better: swap the two files, verifying each copy
         printf '[%d/%d] %s (sostituisce la copia peggiore) ... ' "$i" "$total" "$rel"
         if ms_swap_copies "$f" "$dst/$rel"; then
            replaced=$(( replaced + 1 )); echo "OK"
            ms_romdb_forget "$f" MIGRAZIONE; ms_romdb_forget "$dst/$rel" MIGRAZIONE
            ms_hist MIGRAZIONE SOSTITUITO "$dst/$rel" "copia di $src migliore: $MS_PICK_WHY"
            printf '%s\t%s\n' "$f" "scartata (era in $dst), sostituita da quella migliore: $MS_PICK_WHY" >> "$discard"
            echo "SOSTITUITA: $dst/$rel con la copia di $src ($MS_PICK_WHY)" >> "$rep"
         else
            errors=$(( errors + 1 )); echo "ERRORE (file lasciati come prima)"
            echo "ERRORE sostituzione: $dst/$rel" >> "$rep"
            ms_hist MIGRAZIONE ERRORE "$dst/$rel" "sostituzione con la copia di $src fallita"
         fi
         continue
      fi
      ms_progress $(( i * 100 / total )) "File $i di $total: $rel\\nspostati $moved - gia' presenti $dups - copie diverse $conflicts - errori $errors"
      printf '[%d/%d] %s ... ' "$i" "$total" "$rel"
      mkdir -p "$(dirname "$dst/$rel")" || { errors=$(( errors + 1 )); echo "ERRORE"; continue; }
      tmp="$dst/$MS_TMP_NAME/migrate.part"
      if cp -- "$f" "$tmp" 2>/dev/null; then
         touch -r "$f" "$tmp" 2>/dev/null
         ms_drop_cache
         if [ "$(ms_size "$f")" = "$(ms_size "$tmp")" ] && [ "$(ms_md5 "$f")" = "$(ms_md5 "$tmp")" ] && mv -f -- "$tmp" "$dst/$rel"; then
            sync
            rm -f -- "$f"; moved=$(( moved + 1 )); echo "OK"
            ms_romdb_move "$f" "$dst/$rel" MIGRAZIONE
            continue
         fi
      fi
      rm -f -- "$tmp"
      errors=$(( errors + 1 )); echo "ERRORE (sorgente conservata)"
      echo "ERRORE copia: $f" >> "$rep"
      ms_hist MIGRAZIONE ERRORE "$f" "copia in $dst fallita, sorgente conservata"
   done < <(find "$src" -path "$src/$MS_TMP_NAME" -prune -o -type f -print0 2>/dev/null)
   ms_progress 100 "Pulizia cartelle vuote..."; ms_progress_end
   rmdir "$dst/$MS_TMP_NAME" 2>/dev/null
   rm -rf -- "${src:?}/$MS_TMP_NAME"

   # remove empty folders of the source, the source itself included: an empty
   # folder with higher priority would still be chosen by MiSTer
   find "$src" -depth -type d 2>/dev/null | while IFS= read -r f; do rmdir -- "$f" 2>/dev/null; done
   {
      echo "Spostati e verificati: $moved"
      echo "Gia' presenti identiche (copia sorgente eliminata): $dups"
      echo "Copie diverse: $conflicts (sostituite con quella migliore: $replaced)"
      echo "Duplicati scartati rimasti in $dname: $(wc -l < "$discard" | tr -d ' ')"
      echo "Errori: $errors"
      if [ -d "$src" ]; then echo "La cartella $src contiene ancora file."; else echo "Cartella $src rimossa (vuota)."; fi
   } >> "$rep"
   ms_log "migrate $src -> $dst: moved=$moved dups=$dups different=$conflicts replaced=$replaced errors=$errors"
   ms_hist_run MIGRAZIONE "$src -> $dst: $moved spostati, $dups gia' presenti, $conflicts copie diverse ($replaced sostituite), $errors errori"
   [ "$errors" -eq 0 ]
}

ms_device_of() {  # path -> device root (MS_BASE or MS_MEDIA/usbN, network...)
   case "$1" in
      "$MS_MEDIA"/usb[0-9]*) local r="${1#"$MS_MEDIA"/}"; echo "$MS_MEDIA/${r%%/*}" ;;
      *) echo "$MS_BASE" ;;
   esac
}

# The source copy is better than the destination one: put the source copy in
# the destination and the old destination copy in the source folder, so it
# can be kept or deleted at the end. Every copy is verified with MD5.
ms_swap_copies() {  # src_file dst_file
   local s="$1" d="$2" name="${1##*/}" sd dd new old back ms md
   sd="${s%/*}/$MS_TMP_NAME"; dd="${d%/*}/$MS_TMP_NAME"
   mkdir -p "$sd" "$dd/old" || return 1
   new="$dd/swap_new.part"; old="$dd/old/$name"; back="$sd/swap_back.part"
   ms=$(ms_md5 "$s"); md=$(ms_md5 "$d")
   cp -- "$s" "$new" 2>/dev/null || { rm -f -- "$new"; return 1; }
   ms_drop_cache
   [ "$(ms_md5 "$new")" = "$ms" ] || { rm -f -- "$new"; return 1; }
   mv -f -- "$d" "$old" || { rm -f -- "$new"; return 1; }       # same filesystem: rename
   if ! mv -f -- "$new" "$d"; then mv -f -- "$old" "$d"; rm -f -- "$new"; return 1; fi
   sync
   # old destination copy -> source folder (replaces the source copy, now in $d)
   if cp -- "$old" "$back" 2>/dev/null && ms_drop_cache && [ "$(ms_md5 "$back")" = "$md" ] && mv -f -- "$back" "$s"; then
      rm -f -- "$old"
   else
      # could not bring it back: keep it next to the destination, never lose it
      rm -f -- "$back"
      mv -f -- "$old" "${d%/*}/$MS_TMP_NAME/kept_$name" 2>/dev/null
      ms_log "swap: old copy of $name kept in ${d%/*}/$MS_TMP_NAME/kept_$name"
   fi
   rmdir "$dd/old" "$dd" "$sd" 2>/dev/null
   sync
   return 0
}

ms_delete_discarded() {  # deletes the files listed by the last migration
   local f why n=0
   [ -s "$MS_WORK/migrate_discarded.lst" ] || return 0
   while IFS=$'\t' read -r f why; do
      [ -n "$f" ] && [ -f "$f" ] || continue
      rm -f -- "$f" && { n=$(( n + 1 )); ms_log "deleted discarded duplicate: $f ($why)"; ms_romdb_forget "$f" MIGRAZIONE; ms_hist MIGRAZIONE ELIMINATO "$f" "$why"; }
      rmdir -- "${f%/*}" 2>/dev/null
   done < "$MS_WORK/migrate_discarded.lst"
   : > "$MS_WORK/migrate_discarded.lst"
   ms_romdb_compact
   echo "$n"
}

# =============================================================================
#  ROMs in mame folders that MiSTer does not read (e.g. the SD card after
#  choosing a USB drive)
# =============================================================================
ms_unused_dirs() {  # existing mame folders with files, not used by MiSTer and not the destination
   local d eff dest
   eff=$(ms_effective_mame_dir); dest=$(ms_dest_dir)
   while IFS= read -r d; do
      [ -n "$eff" ] && ms_same_dir "$d" "$eff" && continue
      [ -d "$dest" ] && ms_same_dir "$d" "$dest" && continue
      [ "$(ms_count_files "$d")" -gt 0 ] || continue
      echo "$d"
   done < <(ms_all_mame_dirs)
}

ms_delete_unused() {  # dir mode(dups|all) ; writes MS_WORK/unused_report.txt
   local dir="$1" mode="$2" eff rep f rel size total=0 i=0 del=0 kept=0 list=()
   rep="$MS_WORK/unused_report.txt"
   mkdir -p "$MS_WORK"; : > "$rep"
   eff=$(ms_effective_mame_dir)
   # safety: never touch the folder MiSTer uses or the chosen destination
   if [ ! -d "$dir" ] || { [ -n "$eff" ] && ms_same_dir "$dir" "$eff"; } || { [ -d "$(ms_dest_dir)" ] && ms_same_dir "$dir" "$(ms_dest_dir)"; }; then
      echo "Rifiutato: $dir e' la cartella usata da MiSTer o la destinazione scelta." >> "$rep"
      return 1
   fi
   ms_progress 0 "Lettura cartella $dir..."
   while IFS='|' read -r size f; do [ -n "$f" ] && list+=("$size|$f"); done < <(ms_list_sizes "$dir")
   total=${#list[@]}
   for f in "${list[@]}"; do
      size="${f%%|*}"; f="${f#*|}"; rel="${f#"$dir"/}"
      i=$(( i + 1 ))
      ms_progress $(( i * 100 / total )) "File $i di $total: $rel\\neliminati $del - tenuti $kept"
      if [ "$mode" = all ]; then
         # never delete a file that is the very same file of the active folder (same disk mounted twice)
         if [ -n "$eff" ] && [ -e "$eff/$rel" ] &&
            [ "$(stat -c '%d:%i' -- "$f" 2>/dev/null)" = "$(stat -c '%d:%i' -- "$eff/$rel" 2>/dev/null)" ]; then
            kept=$(( kept + 1 )); echo "TENUTO (e' lo stesso file di $eff): $f" >> "$rep"; continue
         fi
         rm -f -- "$f" && { del=$(( del + 1 )); ms_romdb_forget "$f" NON_USATE; }
         continue
      fi
      # dups: delete only when the active folder has an identical copy
      if [ -n "$eff" ] && [ -f "$eff/$rel" ] && [ "$(ms_size "$eff/$rel")" = "$size" ] &&
         [ "$(stat -c '%d:%i' -- "$f" 2>/dev/null)" != "$(stat -c '%d:%i' -- "$eff/$rel" 2>/dev/null)" ] &&
         [ "$(ms_md5 "$f")" = "$(ms_md5 "$eff/$rel")" ]; then
         rm -f -- "$f" && { del=$(( del + 1 )); ms_romdb_forget "$f" NON_USATE; }
      else
         kept=$(( kept + 1 ))
         echo "TENUTO (non presente o diverso in ${eff:-cartella attiva}): $f" >> "$rep"
      fi
   done
   find "$dir" -depth -type d 2>/dev/null | while IFS= read -r f; do rmdir -- "$f" 2>/dev/null; done
   ms_progress 100 "Fatto"; ms_progress_end
   {
      echo
      echo "Eliminati: $del   Tenuti: $kept"
      if [ -d "$dir" ]; then echo "La cartella $dir contiene ancora file."; else echo "Cartella $dir rimossa."; fi
   } >> "$rep"
   ms_log "delete unused ($mode) $dir: deleted=$del kept=$kept"
   ms_hist_run NON_USATE "$dir ($mode): $del eliminati, $kept tenuti"
   return 0
}

# =============================================================================
#  MRA check: every zip="..." must exist in the folder MiSTer uses
# =============================================================================
ms_mra_dirs() {  # _Arcade folders to analyse, one per line
   local d dirs=()
   if [ -n "$MS_ARCADE_DIRS" ]; then
      read -r -a dirs <<< "$MS_ARCADE_DIRS"
   else
      dirs=("$MS_BASE/_Arcade")
      while IFS= read -r d; do [ -d "$d/_Arcade" ] && dirs+=("$d/_Arcade"); done < <(ms_list_usb)
   fi
   printf '%s\n' "${dirs[@]}"
}


ms_check_mra() {  # writes MS_WORK/mra_report.txt ; 0 when nothing is missing
   local eff root dirs=() d rep zips mra spec alt found missing=0 total=0 elsewhere=0 z cand
   rep="$MS_WORK/mra_report.txt"
   mkdir -p "$MS_WORK"; : > "$rep"
   eff=$(ms_effective_mame_dir)
   if [ -z "$eff" ]; then
      echo "Nessuna cartella mame trovata: MiSTer non trovera' le ROM." >> "$rep"
      return 1
   fi
   root="${eff%/*}"
   mapfile -t dirs < <(ms_mra_dirs)
   zips="$MS_WORK/mra_zips.txt"
   : > "$zips"
   local nmra ndead st=()
   ms_mra_scan "$root"
   read -r -a st <<< "$MS_MRA_STATS"
   nmra=${st[0]}; ndead=${st[1]}
   ms_progress 96 "Controllo delle ROM mancanti..."
   {
      echo "Verifica MRA"
      echo "Cartella ROM usata da MiSTer: $eff"
      echo "Cartelle MRA analizzate: ${dirs[*]}"
      echo "File .mra analizzati: $nmra (anche tramite collegamenti validi, senza doppioni)"
      echo "  letti ora (nuovi o modificati): ${st[2]}, dal database: ${st[3]}, tolti dal database (eliminati): ${st[4]}"
      echo "Collegamenti morti saltati: $ndead"
      echo
   } >> "$rep"
   declare -A ms_seen=()
   local others=()
   while IFS= read -r d; do
      ms_same_dir "$d" "$eff" || others+=("$d")
   done < <(ms_all_mame_dirs)
   local lines line=0
   lines=$(wc -l < "$zips" | tr -d ' ')
   while IFS=$'\t' read -r mra spec; do
      line=$(( line + 1 ))
      (( line % 25 == 0 )) && ms_progress $(( 10 + 90 * line / lines )) "Controllo ROM richieste dagli MRA ($line/$lines)\\n${mra##*/}"
      [ -n "$spec" ] || continue
      if [ -n "${ms_seen[$spec]:-}" ]; then
         [ "${ms_seen[$spec]}" = 0 ] && echo "MANCANTE: $spec   <- ${mra##*/}" >> "$rep"
         continue
      fi
      total=$(( total + 1 ))
      found=0
      IFS='|' read -r -a alt <<< "$spec"
      for z in "${alt[@]}"; do
         [ -n "$z" ] || continue
         if [ "${z:0:1}" = "/" ]; then cand="$root$z"; else cand="$root/mame/$z"; fi
         if [ -f "$cand" ]; then found=1; break; fi
      done
      ms_seen[$spec]=$found
      if [ "$found" = 0 ]; then
         missing=$(( missing + 1 ))
         echo "MANCANTE: $spec   <- ${mra##*/}" >> "$rep"
         for z in "${alt[@]}"; do
            for d in "${others[@]}"; do
               if [ -f "$d/${z#/mame/}" ]; then
                  echo "   presente in $d (cartella NON usata da MiSTer)" >> "$rep"
                  elsewhere=$(( elsewhere + 1 ))
                  break 2
               fi
            done
         done
      fi
   done < "$zips"
   local crcres="${st[5]} ${st[6]}"
   {
      echo
      echo "ROM richieste dagli MRA: $total, mancanti: $missing (di cui $elsewhere presenti in un'altra cartella mame)."
      [ "$elsewhere" -gt 0 ] && echo "Usa 'Migra cartella games/mame' per portarle nella cartella usata da MiSTer."
      echo "Nota: alcune mancanti possono essere normali (giochi non forniti da Insert-Coin)."
      if [ "${crcres:-}" ]; then
         echo
         echo "Controllo CRC (le parti richieste da ogni .mra sono dentro lo zip?): ${crcres% *} controllati, ${crcres#* } con CRC diversi."
         if [ "${crcres#* }" != 0 ]; then
            echo "Questi zip esistono ma sono una versione diversa da quella che l'MRA si aspetta:"
            head -n 300 "$MS_WORK/mra_crc_bad.txt" | awk -F'\t' '{print "  " $2 "  CRC trovati " $3 "   <- " $1}'
         fi
      fi
      if [ "$ndead" -gt 0 ]; then
         echo
         echo "Collegamenti morti (saltati, puntano a file o cartelle che non esistono):"
         head -n 300 "$MS_WORK/mra_deadlinks.txt" | sed 's/^/  /'
         [ "$ndead" -gt 300 ] && echo "  ... e altri $(( ndead - 300 )) (elenco completo: $MS_WORK/mra_deadlinks.txt)"
      fi
   } >> "$rep"
   ms_progress 100 "Fatto"; ms_progress_end
   MS_MRA_SUMMARY="MRA: $total ROM richieste, $missing mancanti ($elsewhere in altre cartelle), CRC diversi: ${crcres#* }"
   ms_log "$MS_MRA_SUMMARY"
   ms_hist_run MRA "$MS_MRA_SUMMARY"
   [ "$missing" -eq 0 ]
}

# =============================================================================
#  Hooks used by Insert-Coin's update/mame.sh and update/mame_cv1k.sh
# =============================================================================
ms_insertcoin_prepare() {  # 0 = use MS_DEST, 1 = integration off, 2 = unavailable
   ms_config_load
   MS_OP=INSERTCOIN
   [ "$MS_CFG_USE_IN_INSERTCOIN" = 1 ] || return 1
   if ! ms_prepare_dest; then
      echo -e "${MS_C_RED}MAME: $MS_LAST_MSG - download ROM MAME saltato.${MS_C_NC}"
      ms_log "insertcoin: $MS_LAST_MSG"
      return 2
   fi
   ms_status_warnings
   ms_meta_load >/dev/null 2>&1
   return 0
}

ms_insertcoin_dl() {  # same output style as Insert-Coin's dl()
   local rc
   [ -s "$MS_DEST/$1" ] && return 0
   echo -n "downloading $1"
   ms_download_rom "$1" "$MS_DEST"; rc=$?
   case $rc in
      0) echo -e "\r${MS_C_BLUE}*${MS_C_NC} $1 (verificato)                    " ;;
      2) echo -e "\r  $1 presente                    " ;;
      *) echo -e "\r${MS_C_RED}Errore $1: $MS_LAST_MSG${MS_C_NC}                    " ;;
   esac
   return 0
}

# =============================================================================
#  Insert-Coin setup (setup.ini) and update, with the same GUI.
#  The ROM downloads (MAME, Neo Geo, Game & Watch) are done by this script,
#  in the folder MiSTer really uses (micro SD or USB): run.sh is started with
#  mame_rom=0 gnw_rom=0 main_mister=0 and setup.ini is put back right after.
# =============================================================================
MS_IC_INI="${MS_IC_INI:-$MS_IC_DIR/setup.ini}"
MS_NEO_URL="${MS_NEO_URL:-https://archive.org/download/mister-neogeo-pack}"
MS_NEO_META_URL="${MS_NEO_META_URL:-$MS_NEO_URL/mister-neogeo-pack_files.xml}"
MS_NEO_XML_URL="${MS_NEO_XML_URL:-https://raw.githubusercontent.com/funkycochise/Insert-Coin_Res/main/romsets.xml}"
MS_GNW_URL="${MS_GNW_URL:-https://archive.org/download/gw_mister}"
MS_GNW_META_URL="${MS_GNW_META_URL:-$MS_GNW_URL/gw_mister_files.xml}"
MS_MAIN_URL="${MS_MAIN_URL:-https://raw.githubusercontent.com/funkycochise/Main_MiSTer/master/releases/MiSTer}"
MS_REBOOT_CMD="${MS_REBOOT_CMD:-reboot}"

# section key default label  (same keys and defaults as Insert-Coin's setup.py)
MS_IC_KEYS='update insertcoin_menu 1 Crea/aggiorna il menu Insert-Coin (MRA arcade)
update additional_res 0 Risorse aggiuntive (core arcade rbf e MRA extra)
update console_core 0 Aggiorna core console e home computer (rbf)
update mame_rom 0 Scarica ROM MAME (nella cartella scelta: SD o USB)
update neo_rom 0 Scarica ROM Neo Geo (SD o USB)
update gnw_rom 0 Scarica Game & Watch (SD o USB)
update main_mister 0 Aggiorna il Main MiSTer beta (poi riavvio)
update dualsdram 0 Core Single/Dual SDRAM
console psx 1 PlayStation
console s32x 1 Sega 32X
console saturn 1 Sega Saturn
console sgb 1 Super Game Boy
console neogeo 1 Neo Geo
console n64 1 Nintendo 64
console jaguar 1 Atari Jaguar
console cdi 1 Philips CD-i
console pce 1 PC Engine / TurboGrafx
console nes 1 NES
console snes 1 SNES
console megadrive 1 Mega Drive / Genesis
console virtualboy 1 Virtual Boy
console pana3do 1 Panasonic 3DO
clean console_mgl 0 Elimina i vecchi file .mgl delle console
clean obsolete_core 0 Elimina i core obsoleti
clean remove_other 0 Elimina altri file inutili (vecchie versioni)
folder essential 1 Cartella Essential
folder rootfolder 1 Menu Insert-Coin nella radice (non in _Arcade)
folder show_system 1 Cartelle per sistema
folder show_genre 1 Cartelle per genere
folder manufacturer_subfolder 0 Sottocartelle per produttore
folder action 1 Genere: Action
folder beat 1 Genere: Beat em up
folder horizontal 1 Genere: Orizzontali
folder newest 1 Cartella Novita
folder puzzle 1 Genere: Puzzle
folder sport 1 Genere: Sport
folder stg_h 1 Genere: Sparatutto orizzontali
folder stg_v 1 Genere: Sparatutto verticali
folder vertical 1 Genere: Verticali
folder vsf 1 Genere: Picchiaduro
folder rng_h 1 Genere: Run and gun orizzontali
folder rng_v 1 Genere: Run and gun verticali'

ms_ic_keys() {  # [section] -> "section key default label" lines
   if [ -n "${1:-}" ]; then awk -v s="$1" '$1 == s' <<< "$MS_IC_KEYS"; else echo "$MS_IC_KEYS"; fi
}

ms_ic_default() {  # key
   awk -v k="$1" '$2 == k { print $3; exit }' <<< "$MS_IC_KEYS"
}

ms_ic_get() {  # key -> value from setup.ini, default when missing or not valid
   local v d
   d=$(ms_ic_default "$1")
   v=$(ms_ini_get "$MS_IC_INI" "$1")
   if [ "$1" = dualsdram ]; then
      case "$v" in 0|1|2) echo "$v" ;; *) echo "$d" ;; esac
   else
      case "$v" in 0|1) echo "$v" ;; *) echo "$d" ;; esac
   fi
}

# Writes key=value pairs into setup.ini like setup.py does (sections kept,
# missing sections/keys added with the defaults, "key=value" without spaces),
# atomically, with a read back check. Only known keys with valid values.
ms_ic_set() {  # key=value ...
   local py kv k v
   for kv in "$@"; do
      k="${kv%%=*}"; v="${kv#*=}"
      [ -n "$(ms_ic_default "$k")" ] || { MS_LAST_MSG="opzione sconosciuta: $k"; return 1; }
      case "$k:$v" in dualsdram:[012]|*:[01]) ;; *) MS_LAST_MSG="valore non valido: $kv"; return 1 ;; esac
   done
   py=$(ms_python); [ -n "$py" ] || { MS_LAST_MSG="python non disponibile"; return 1; }
   [ -d "${MS_IC_INI%/*}" ] || { MS_LAST_MSG="cartella Insert-Coin non trovata (${MS_IC_INI%/*})"; return 1; }
   if ! printf '%s\n' "$MS_IC_KEYS" | "$py" -c '
import configparser, os, sys
ini, pairs = sys.argv[1], sys.argv[2:]
defaults = []
for line in sys.stdin:
    f = line.split()
    if len(f) >= 3:
        defaults.append((f[0], f[1], f[2]))
p = configparser.RawConfigParser()
p.optionxform = str
if os.path.exists(ini):
    p.read(ini, encoding="utf-8")
for sec, key, val in defaults:
    if not p.has_section(sec):
        p.add_section(sec)
    if not p.has_option(sec, key):
        p.set(sec, key, val)
where = {key: sec for sec, key, _ in defaults}
for kv in pairs:
    k, v = kv.split("=", 1)
    p.set(where[k], k, v)
tmp = ini + ".ms_tmp"
with open(tmp, "w", encoding="utf-8") as f:
    for sec in p.sections():
        f.write("[%s]\n" % sec)
        for k, v in p.items(sec):
            f.write("%s=%s\n" % (k.strip(), str(v).strip()))
        f.write("\n")
    f.flush()
    os.fsync(f.fileno())
chk = configparser.RawConfigParser()
chk.optionxform = str
chk.read(tmp, encoding="utf-8")
for kv in pairs:
    k, v = kv.split("=", 1)
    if chk.get(where[k], k) != v:
        sys.exit("read back")
os.replace(tmp, ini)
' "$MS_IC_INI" "$@" 2>>"$MS_LOG"; then
      rm -f -- "$MS_IC_INI.ms_tmp"
      MS_LAST_MSG="scrittura di setup.ini non riuscita"
      return 1
   fi
   sync
   ms_log "setup.ini: $*"
   return 0
}

ms_ic_reset() {  # every option back to Insert-Coin's default
   local s k d pairs=()
   while read -r s k d _; do pairs+=("$k=$d"); done <<< "$MS_IC_KEYS"
   ms_ic_set "${pairs[@]}"
}

# A run interrupted (power off...) leaves setup.ini with the ROM options off:
# the original copy is put back at the next start.
ms_ic_recover() {
   [ -f "$MS_IC_INI.ms_orig" ] || return 0
   mv -f -- "$MS_IC_INI.ms_orig" "$MS_IC_INI" && sync && ms_log "setup.ini restored after an interrupted update"
   return 0
}

# ----- Neo Geo / Game & Watch: lists, folders, downloads ---------------------
ms_pack_info() {  # kind -> sets PK_DIR PK_TITLE PK_URL PK_META PK_LIST PK_FN PK_OP PK_ZIP
   case "$1" in
      neo) PK_DIR=NEOGEO; PK_TITLE="Neo Geo"; PK_URL="$MS_NEO_URL"; PK_META="$MS_NEO_META_URL"
           PK_LIST=neogeo.sh; PK_FN=neo; PK_OP=NEOGEO; PK_ZIP=1 ;;
      gnw) PK_DIR="Game And Watch"; PK_TITLE="Game & Watch"; PK_URL="$MS_GNW_URL"; PK_META="$MS_GNW_META_URL"
           PK_LIST=gw.sh; PK_FN=dl; PK_OP=GNW; PK_ZIP=0 ;;
      *) return 1 ;;
   esac
}

ms_pack_list() {  # kind -> file names from Insert-Coin's neogeo.sh / gw.sh
   local src
   ms_pack_info "$1" || return 1
   src="$MS_IC_DIR/update/$PK_LIST"
   if [ ! -f "$src" ]; then
      mkdir -p "$MS_WORK" 2>/dev/null
      src="$MS_WORK/$PK_LIST"
      if ms_fetch "$MS_LIST_URL/$PK_LIST" "$src.new"; then mv -f -- "$src.new" "$src"
      else rm -f -- "$src.new"; [ -f "$src" ] || return 1; fi
   fi
   sed -n "s/^[[:space:]]*${PK_FN}[[:space:]][[:space:]]*\"\\([^\"/]*\\)\".*/\\1/p" "$src" | tr -d '\r' |
      awk 'NF && substr($0, 1, 1) != "." && !seen[$0]++'
}

ms_pack_candidates() {  # folder name -> MiSTer search order (same rule as games/mame)
   local x n="$1"
   for (( x = 0; x <= MS_USB_MAX; x++ )); do
      echo "$MS_MEDIA/usb$x/$n"
      echo "$MS_MEDIA/usb$x/games/$n"
   done
   echo "$MS_MEDIA/network/$n"; echo "$MS_MEDIA/network/games/$n"
   echo "$MS_BASE/cifs/$n"; echo "$MS_BASE/cifs/games/$n"
   echo "$MS_BASE/$n"; echo "$MS_BASE/games/$n"
}

ms_pack_effective() {  # folder name -> folder MiSTer uses now (nothing if none)
   local d
   while IFS= read -r d; do
      [ -d "$d" ] && { echo "$d"; return 0; }
   done < <(ms_pack_candidates "$1")
   return 1
}

ms_pack_rank() {  # folder name, path -> position in the search order (99 = never used)
   local d i=0
   while IFS= read -r d; do
      i=$(( i + 1 ))
      [ "$d" = "$2" ] && { echo "$i"; return 0; }
   done < <(ms_pack_candidates "$1")
   echo 99
}

ms_pack_target() {  # -> device for Neo Geo / Game & Watch (setting, else the MAME one)
   if [ -n "${MS_CFG_PACK_TARGET:-}" ] && ms_valid_target "$MS_CFG_PACK_TARGET"; then
      echo "$MS_CFG_PACK_TARGET"
   else
      echo "$MS_CFG_TARGET"
   fi
}

ms_pack_dest() {  # kind [target] -> folder to fill on that device
   local t="${2:-$(ms_pack_target)}"
   ms_pack_info "$1" || return 1
   if [ -d "$t/$PK_DIR" ]; then echo "$t/$PK_DIR"; else echo "$t/games/$PK_DIR"; fi
}

# 0 = ok to use dest ; sets MS_PACK_FROM when the files of the folder used now
# must be copied first (the new folder takes priority in MiSTer)
ms_pack_plan() {  # kind dest
   local eff rd re
   MS_PACK_FROM=""; MS_LAST_MSG=""
   ms_pack_info "$1" || return 1
   eff=$(ms_pack_effective "$PK_DIR") || return 0
   ms_same_dir "$eff" "$2" && return 0
   rd=$(ms_pack_rank "$PK_DIR" "$2"); re=$(ms_pack_rank "$PK_DIR" "$eff")
   if [ "$rd" -lt "$re" ]; then
      [ -n "$(find "$eff" -mindepth 1 -maxdepth 1 ! -name "$MS_TMP_NAME" -print -quit 2>/dev/null)" ] && MS_PACK_FROM="$eff"
      return 0
   fi
   MS_LAST_MSG="MiSTer usa gia' $eff, che ha la precedenza su $2: i file scaricati in $2 non verrebbero visti. Scegli il dispositivo di $eff."
   return 1
}

ms_pack_copy() {  # src dst : copy every file not yet in dst (verified) ; never deletes
   local py
   py=$(ms_python); [ -n "$py" ] || { echo "python non disponibile"; return 1; }
   "$py" -c '
import hashlib, os, sys
src, dst, tmpn = sys.argv[1], sys.argv[2], sys.argv[3]
def md5(p):
    h = hashlib.md5()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()
files = []
for root, dirs, names in os.walk(src):
    dirs[:] = [d for d in dirs if d != tmpn]
    for n in names:
        files.append(os.path.relpath(os.path.join(root, n), src))
ok = skip = err = 0
for i, rel in enumerate(sorted(files), 1):
    s, d = os.path.join(src, rel), os.path.join(dst, rel)
    print("@P %d Copia %d di %d: %s" % (i * 100 // max(len(files), 1), i, len(files), rel), flush=True)
    if os.path.exists(d):
        skip += 1
        continue
    t = d + ".ms_copy"
    try:
        os.makedirs(os.path.dirname(d), exist_ok=True)
        with open(s, "rb") as fi, open(t, "wb") as fo:
            for b in iter(lambda: fi.read(1 << 20), b""):
                fo.write(b)
            fo.flush()
            os.fsync(fo.fileno())
        if md5(s) != md5(t):
            raise OSError("copia diversa dall originale")
        os.replace(t, d)
        ok += 1
    except OSError as e:
        err += 1
        try:
            os.unlink(t)
        except OSError:
            pass
        print("ERRORE copia %s: %s" % (rel, e), flush=True)
print("@C %d %d %d" % (ok, skip, err), flush=True)
sys.exit(1 if err else 0)
' "$1" "$2" "$MS_TMP_NAME" 2>>"$MS_LOG"
}

ms_neo_romsets() {  # dest : romsets.xml of Insert-Coin (old one kept as romsets.bak)
   local d="$1" t="$1/$MS_TMP_NAME/romsets.xml.part"
   mkdir -p "$d/$MS_TMP_NAME" || return 1
   if ! ms_fetch "$MS_NEO_XML_URL" "$t" || ! grep -q "<romsets" "$t" || ! grep -q "</romsets>" "$t"; then
      rm -f -- "$t"; rmdir "$d/$MS_TMP_NAME" 2>/dev/null
      echo "romsets.xml: download non riuscito (file attuale tenuto)"
      return 1
   fi
   if [ -f "$d/romsets.xml" ] && cmp -s "$t" "$d/romsets.xml"; then
      rm -f -- "$t"; rmdir "$d/$MS_TMP_NAME" 2>/dev/null
      echo "romsets.xml: gia' aggiornato"; return 0
   fi
   [ -f "$d/romsets.xml" ] && [ ! -f "$d/romsets.bak" ] && cp -p -- "$d/romsets.xml" "$d/romsets.bak"
   mv -f -- "$t" "$d/romsets.xml" && sync
   rmdir "$d/$MS_TMP_NAME" 2>/dev/null
   echo "romsets.xml: aggiornato ($d/romsets.xml)"
   ms_hist "$PK_OP" OK "$d/romsets.xml" "aggiornato"
}

# Gauge job: Neo Geo or Game & Watch files into the folder MiSTer uses.
# MS_PACK_COPY_OK=1 allows copying the files of the folder used until now.
ms_pack_job() { ( ms_pack_job_run "$@" ); }   # subshell: archive.org settings changed only there
ms_pack_job_run() {  # kind
   local kind="$1" target dest names=() name i=0 n ok=0 skip=0 fail=0 moved=0 need=0 free rc mame line failed=() cst=()
   ms_pack_info "$kind" || exit 1
   MS_OP="$PK_OP"
   target=$(ms_pack_target)
   if ! ms_target_available "$target"; then
      echo "ERRORE: $(ms_device_name "$target") ($target) non e' montato."; ms_hist "$PK_OP" ERRORE "" "$target non montato"; exit 1
   fi
   dest=$(ms_pack_dest "$kind" "$target")
   if ! ms_pack_plan "$kind" "$dest"; then echo "ERRORE: $MS_LAST_MSG"; ms_hist "$PK_OP" ERRORE "$dest" "$MS_LAST_MSG"; exit 1; fi
   if [ -n "$MS_PACK_FROM" ] && [ "${MS_PACK_COPY_OK:-0}" != 1 ]; then
      echo "ERRORE: $MS_PACK_FROM contiene file: vanno prima copiati in $dest (non confermato)."; exit 1
   fi
   mkdir -p "$dest" || { echo "ERRORE: impossibile creare $dest"; exit 1; }
   if ! ms_write_test "$dest"; then echo "ERRORE: test di scrittura/lettura fallito su $dest"; exit 1; fi
   if [ -n "$MS_PACK_FROM" ]; then
      echo "Copia dei file di $MS_PACK_FROM in $dest (MiSTer usera' la nuova cartella)..."
      while IFS= read -r line; do
         case "$line" in
            "@P "*) line="${line#@P }"; ms_progress $(( ${line%% *} / 4 )) "${line#* }" ;;
            "@C "*) read -r -a cst <<< "${line#@C }"; echo "Copiati ${cst[0]}, gia' presenti ${cst[1]}, errori ${cst[2]}" ;;
            *) echo "$line" ;;
         esac
      done < <(ms_pack_copy "$MS_PACK_FROM" "$dest")
      if [ "${cst[2]:-1}" != 0 ]; then
         echo "ERRORE: copia non completa: download annullato, nulla cancellato."
         ms_hist "$PK_OP" ERRORE "$dest" "copia da $MS_PACK_FROM non completa"; exit 1
      fi
      ms_hist "$PK_OP" COPIA "$dest" "da $MS_PACK_FROM: ${cst[0]} copiati (originali non cancellati)"
   fi
   ms_restore_backups "$dest"
   mapfile -t names < <(ms_pack_list "$kind")
   n=${#names[@]}
   [ "$n" -gt 0 ] || { echo "ERRORE: elenco $PK_TITLE non disponibile ($PK_LIST)"; exit 1; }
   # archive.org item of this pack
   MS_ARCHIVE_URL="$PK_URL"; MS_META_URL="$PK_META"; MS_ARCHIVE_ITEM="${PK_URL##*/}"
   [ "$PK_ZIP" = 1 ] || MS_CFG_VERIFY_ZIP=0
   if ms_meta_load; then echo "Metadati archive.org caricati: controllo dimensione + MD5 attivo."
   else echo "Metadati archive.org non disponibili: solo controllo zip e rilettura."; fi
   mame=$(ms_effective_mame_dir 2>/dev/null)
   for name in "${names[@]}"; do
      [ -s "$dest/$name" ] || need=$(( need + ${MS_META_SIZE[$name]:-0} ))
   done
   free=$(ms_free_bytes "$dest")
   if [ -n "$free" ] && [ "$need" -gt "$free" ]; then
      echo "ERRORE: spazio insufficiente su $dest: servono $(ms_human "$need"), liberi $(ms_human "$free")."; exit 1
   fi
   echo "$PK_TITLE in $dest ($n file nell'elenco Insert-Coin)"
   for name in "${names[@]}"; do
      i=$(( i + 1 ))
      if [ -s "$dest/$name" ]; then skip=$(( skip + 1 )); continue; fi
      ms_progress $(( 25 + i * 74 / n )) "$PK_TITLE $i di $n: $name\\nscaricati $ok - presenti $skip - errori $fail"
      # Neo Geo ROMs downloaded in the mame folder by old versions: copied, verified
      if [ "$kind" = neo ] && [ -n "$mame" ] && [ -s "$mame/$name" ] && ms_zip_ok "$mame/$name"; then
         if cp -- "$mame/$name" "$dest/$name.ms_copy" && sync && cmp -s "$mame/$name" "$dest/$name.ms_copy" &&
            mv -f -- "$dest/$name.ms_copy" "$dest/$name"; then
            moved=$(( moved + 1 )); echo "$name: copiato da $mame"
            ms_romdb_put "$dest/$name" ok "copiato da $mame" "$PK_OP"
            continue
         fi
         rm -f -- "$dest/$name.ms_copy"
      fi
      ms_download_rom "$name" "$dest"; rc=$?
      case $rc in
         0) ok=$(( ok + 1 )); echo "$name: OK" ;;
         2) skip=$(( skip + 1 )) ;;
         *) fail=$(( fail + 1 )); failed+=("$name"); echo "$name: ERRORE: $MS_LAST_MSG" ;;
      esac
   done
   [ "$kind" = neo ] && ms_neo_romsets "$dest"
   ms_progress 100 "Fatto"; ms_progress_end
   echo "Fine $PK_TITLE: $ok scaricati e verificati, $moved copiati dalla cartella mame, $skip gia' presenti, $fail errori."
   [ "$fail" -gt 0 ] && echo "Non scaricati: ${failed[*]}"
   ms_hist_run "$PK_OP" "$dest: $ok scaricati, $moved copiati, $skip presenti, $fail errori"
   [ "$fail" -eq 0 ]
}

# ----- Main MiSTer beta ------------------------------------------------------
ms_ic_update_main() {  # downloads, checks (ARM ELF) and installs; old one kept as MiSTer.bak
   local dst="$MS_BASE/MiSTer" tmp="$MS_BASE/MiSTer.ms_new" hdr size
   rm -f -- "$tmp"
   if ! ms_fetch "$MS_MAIN_URL" "$tmp"; then rm -f -- "$tmp"; echo "Main MiSTer: download non riuscito (nulla cambiato)"; return 1; fi
   size=$(ms_size "$tmp")
   hdr=$(od -A n -t x1 -N 20 "$tmp" 2>/dev/null | tr -d ' \n')
   # 7f454c46 = ELF, 01 = 32 bit, e_machine (offset 18) 28 00 = ARM
   if [ "${hdr:0:10}" != 7f454c4601 ] || [ "${hdr:36:4}" != 2800 ] || [ "${size:-0}" -lt 500000 ]; then
      rm -f -- "$tmp"; echo "Main MiSTer: file scaricato non valido (nulla cambiato)"
      ms_hist MAIN ERRORE "$dst" "file non valido"; return 1
   fi
   chmod +x "$tmp"; sync
   if [ -f "$dst" ] && cmp -s "$tmp" "$dst"; then rm -f -- "$tmp"; echo "Main MiSTer: gia' aggiornato"; return 0; fi
   [ -f "$dst" ] && cp -p -- "$dst" "$dst.bak"
   if ! mv -f -- "$tmp" "$dst"; then rm -f -- "$tmp"; echo "Main MiSTer: installazione non riuscita"; return 1; fi
   sync
   echo "Main MiSTer aggiornato (il precedente e' in $dst.bak). Serve un riavvio."
   ms_hist MAIN OK "$dst" "aggiornato, precedente in MiSTer.bak"
   : > "$MS_WORK/reboot_needed"
   return 0
}


# ----- Insert-Coin files: install / update from the official list ------------
# Same list update_all uses (downloader.ini entry [funkycochise/Insert-Coin]):
# every file is checked by size + MD5 before it replaces the old one. Only the
# Insert-Coin scripts are written; setup.ini / names.ini are never overwritten.
MS_ICDB_URL="${MS_ICDB_URL:-https://raw.githubusercontent.com/funkycochise/Insert-Coin/db/db.json.zip}"
MS_ICDB_PREFIX="${MS_ICDB_PREFIX:-https://raw.githubusercontent.com/funkycochise/Insert-Coin/}"

# shellcheck disable=SC2016
MS_ICDB_PY='import hashlib, json, os, re, sys, zipfile
from urllib.parse import quote
zpath, base, prefix = sys.argv[1], sys.argv[2], sys.argv[3]
def die(msg):
    sys.stderr.write(msg + "\n"); sys.exit(2)
try:
    z = zipfile.ZipFile(zpath)
    info = z.getinfo("db.json")
    if info.file_size > 20 * 1024 * 1024:
        die("elenco troppo grande")
    d = json.loads(z.read("db.json").decode("utf-8"))
except SystemExit:
    raise
except Exception as e:
    die("elenco illeggibile: %s" % e.__class__.__name__)
if not isinstance(d, dict) or d.get("db_id") != "funkycochise/Insert-Coin":
    die("elenco non di Insert-Coin")
bu = d.get("base_files_url")
url_ok = re.compile(r"[A-Za-z0-9._~/:%-]+$")
if not isinstance(bu, str) or not bu.startswith(prefix) or not bu.endswith("/") or not url_ok.match(bu):
    die("indirizzo dei file non ammesso")
files = d.get("files")
if not isinstance(files, dict) or not 1 <= len(files) <= 3000:
    die("elenco file non valido")
allowed_dirs = ("Scripts/#insertcoin/", "Scripts/#insertcoin_maint/")
allowed_files = ("Scripts/update_all_insertcoin.sh", "Scripts/update_all_insertcoin_legacy.sh", "names.py")
name_ok = re.compile(r"[A-Za-z0-9 #_.,()&+!@=~-]+$")
rbase = os.path.realpath(base)
out = []
for rel in sorted(files):
    v = files[rel]
    parts = rel.split("/") if isinstance(rel, str) else [""]
    if (not isinstance(v, dict) or rel.startswith("/") or "\\" in rel
            or any(p in ("", ".", "..") or not name_ok.match(p) for p in parts)
            or not (rel.startswith(allowed_dirs) or rel in allowed_files)):
        die("percorso non ammesso: %r" % (rel,))
    md5, size = v.get("hash"), v.get("size")
    if not isinstance(md5, str) or not re.match(r"[0-9a-f]{32}$", md5):
        die("MD5 non valido: %s" % rel)
    if not isinstance(size, int) or isinstance(size, bool) or not 0 <= size <= 50 * 1024 * 1024:
        die("dimensione non valida: %s" % rel)
    url = v.get("url", bu + quote(rel, safe="/"))
    if not isinstance(url, str) or not url.startswith(prefix) or not url_ok.match(url):
        die("indirizzo non ammesso: %s" % rel)
    dst = os.path.join(base, rel)
    if not os.path.realpath(dst).startswith(rbase + os.sep):
        die("percorso fuori dalla scheda: %s" % rel)
    if os.path.isdir(dst):
        die("al posto del file c'\''e'\'' una cartella: %s" % rel)
    if not os.path.exists(dst):
        st = "NEW"
    else:
        h = hashlib.md5()
        with open(dst, "rb") as f:
            for b in iter(lambda: f.read(1 << 20), b""):
                h.update(b)
        st = "SAME" if (h.hexdigest() == md5 and os.path.getsize(dst) == size) else "CHANGED"
    out.append("%s\t%s\t%s\t%s\t%d" % (st, url, rel, md5, size))
ts = d.get("timestamp")
print("TS\t%s\t%d" % (ts if isinstance(ts, int) else 0, len(out)))
print("\n".join(out))'

ms_ic_say() {  # message line: the "[ nn%]" status line of the terminal is cleared first
   if [ "${MS_GAUGE:-0}" != 1 ] && [ -t 2 ]; then printf '\r%-78s\r' '' >&2; fi
   echo "$*"
}

ms_ic_installed() { [ -f "$MS_IC_DIR/run.sh" ] && [ -f "$MS_IC_DIR/setup.py" ] && [ -f "$MS_IC_DIR/folders/setup.sh" ]; }

ms_ic_prepare() {  # setup.ini and names.ini: created when missing, missing keys added, values kept
   local py
   [ -d "$MS_IC_DIR" ] || return 1
   ms_ic_set || return 1
   py=$(ms_python); [ -n "$py" ] || return 1
   [ -f "$MS_IC_DIR/names.py" ] || return 0
   ( cd "$MS_IC_DIR" && "$py" -c 'import sys; sys.path.insert(0, "."); import names; names.ensure_names()' ) >/dev/null 2>>"$MS_LOG" ||
      { MS_LAST_MSG="names.ini non creato"; return 1; }
   sync
   return 0
}

ms_ic_install() {  # official Insert-Coin files: only new or changed ones ; 0 = everything up to date
   local py w="$MS_WORK/icinst" st url rel md5 size dst tmp ts total todo=0 i=0 new=0 upd=0 nsame=0 fail=0 bk
   mkdir -p "$w" || return 1
   py=$(ms_python); [ -n "$py" ] || { echo "Python non trovato: impossibile leggere l'elenco di Insert-Coin."; return 1; }
   rm -f -- "$w/db.json.zip" "$w/plan.tsv" "$w/plan.err"
   ms_progress 2 "Scarico l'elenco ufficiale dei file di Insert-Coin..."
   if ! ms_fetch "$MS_ICDB_URL" "$w/db.json.zip"; then
      ms_ic_say "Elenco di Insert-Coin non scaricato (connessione internet?). Nulla e' stato cambiato."
      ms_hist ICINSTALL ERRORE "$MS_ICDB_URL" "elenco non scaricato"; return 1
   fi
   if ! "$py" -c "$MS_ICDB_PY" "$w/db.json.zip" "$MS_BASE" "$MS_ICDB_PREFIX" > "$w/plan.tsv" 2> "$w/plan.err"; then
      ms_ic_say "Elenco di Insert-Coin rifiutato: $(head -c 200 "$w/plan.err"). Nulla e' stato cambiato."
      ms_hist ICINSTALL ERRORE "$MS_ICDB_URL" "elenco rifiutato"; return 1
   fi
   IFS=$'\t' read -r _ ts total < "$w/plan.tsv"
   todo=$(awk -F '\t' 'NR > 1 && $1 != "SAME"' "$w/plan.tsv" | wc -l | tr -d ' ')
   bk="$w/backup_$(date +%Y%m%d_%H%M%S)"
   while IFS=$'\t' read -r st url rel md5 size; do
      [ -n "$rel" ] || continue
      if [ "$st" = SAME ]; then nsame=$(( nsame + 1 )); continue; fi
      i=$(( i + 1 ))
      ms_progress $(( 5 + i * 90 / (todo > 0 ? todo : 1) )) "Insert-Coin: file $i di $todo\\n$rel"
      dst="$MS_BASE/$rel"; tmp="$dst.ms_new"
      mkdir -p -- "${dst%/*}" || { fail=$(( fail + 1 )); ms_ic_say "ERRORE cartella: $rel"; continue; }
      if [ "$size" = 0 ]; then
         : > "$tmp"
      elif ! ms_fetch "$url" "$tmp"; then
         rm -f -- "$tmp"; fail=$(( fail + 1 )); ms_ic_say "ERRORE download: $rel"; ms_hist ICINSTALL ERRORE "$dst" "download"; continue
      fi
      if [ "$(ms_size "$tmp")" != "$size" ] || [ "$(ms_md5 "$tmp")" != "$md5" ]; then
         rm -f -- "$tmp"; fail=$(( fail + 1 )); ms_ic_say "ERRORE controllo MD5: $rel (file scartato)"; ms_hist ICINSTALL ERRORE "$dst" "MD5 diverso"; continue
      fi
      if [ "$st" = CHANGED ] && [ -f "$dst" ]; then
         mkdir -p -- "$bk/${rel%/*}" 2>/dev/null; [ "${rel%/*}" = "$rel" ] && mkdir -p -- "$bk"
         cp -p -- "$dst" "$bk/$rel" 2>/dev/null
      fi
      if mv -f -- "$tmp" "$dst"; then
         if [ "$st" = NEW ]; then new=$(( new + 1 )); ms_ic_say "NUOVO: $rel"; else upd=$(( upd + 1 )); ms_ic_say "AGGIORNATO: $rel"; fi
      else
         rm -f -- "$tmp"; fail=$(( fail + 1 )); ms_ic_say "ERRORE scrittura: $rel"
      fi
   done < <(tail -n +2 "$w/plan.tsv")
   sync
   ms_progress 97 "Insert-Coin: impostazioni (setup.ini, names.ini)..."
   if ms_ic_installed && ! ms_ic_prepare; then ms_ic_say "Attenzione: setup.ini / names.ini non preparati ($MS_LAST_MSG)."; fail=$(( fail + 1 )); fi
   [ "$fail" -eq 0 ] && printf 'timestamp=%s\nfiles=%s\n' "$ts" "$total" > "$MS_WORK/insertcoin_installed.txt"
   ms_progress 100 "Insert-Coin: fatto"; ms_progress_end
   echo "File di Insert-Coin: elenco ufficiale di $total file."
   echo "Risultato: $new nuovi, $upd aggiornati, $nsame gia' a posto, $fail errori."
   [ -d "$bk" ] && echo "Le versioni precedenti dei file aggiornati sono in $bk"
   ms_hist_run ICINSTALL "$new nuovi, $upd aggiornati, $nsame uguali, $fail errori"
   [ "$fail" -eq 0 ] && ms_ic_installed
}

ms_ic_install_ui() {  # menu: install / update the Insert-Coin files, then show what was done
   local rc
   ms_run_gauge "Installa / aggiorna Insert-Coin" ms_ic_install; rc=$?
   ms_show_output "File di Insert-Coin: esito"
   return "$rc"
}

# ----- full update -----------------------------------------------------------
ms_ic_run_upstream() {  # runs Insert-Coin's run.sh with the ROM options off ; output to the terminal + log
   local rc
   [ -x "$MS_IC_DIR/run.sh" ] || [ -f "$MS_IC_DIR/run.sh" ] || { echo "run.sh di Insert-Coin non trovato in $MS_IC_DIR"; return 1; }
   ms_ic_recover
   ms_ic_prepare || { echo "ERRORE: ${MS_LAST_MSG:-setup.ini non pronto}"; return 1; }
   cp -p -- "$MS_IC_INI" "$MS_IC_INI.ms_orig" || return 1
   sync
   trap 'ms_ic_recover' INT TERM HUP
   if ! ms_ic_set mame_rom=0 gnw_rom=0 main_mister=0; then
      ms_ic_recover; trap - INT TERM HUP; echo "ERRORE: $MS_LAST_MSG"; return 1
   fi
   ( cd "$MS_IC_DIR" && bash ./run.sh ) 2>&1 | tee "$MS_WORK/insertcoin_run.log"
   rc=${PIPESTATUS[0]}
   ms_ic_recover
   trap - INT TERM HUP
   ms_hist INSERTCOIN "$([ "$rc" = 0 ] && echo OK || echo ERRORE)" "$MS_IC_DIR/run.sh" "uscita $rc"
   return "$rc"
}

ms_ic_update() {  # non interactive: run.sh + our downloads ; MS_WORK/reboot_needed when needed
   local r=0 mame neo gnw main
   mkdir -p "$MS_WORK"; rm -f -- "$MS_WORK/reboot_needed"
   ms_ic_recover
   mame=$(ms_ic_get mame_rom); neo=$(ms_ic_get neo_rom); gnw=$(ms_ic_get gnw_rom); main=$(ms_ic_get main_mister)
   echo "=== File di Insert-Coin (elenco ufficiale) ==="
   if ! ms_ic_install; then
      ms_ic_installed || { echo "Insert-Coin non installato: aggiornamento annullato."; return 1; }
      r=1; echo "Proseguo con i file di Insert-Coin gia' installati."
   fi
   echo; echo "=== Aggiornamento Insert-Coin (run.sh) ==="
   ms_ic_run_upstream || { r=1; echo "run.sh di Insert-Coin terminato con errori."; }
   if [ "$mame" = 1 ]; then echo; echo "=== ROM MAME ==="; ms_download_all || r=1; fi
   if [ "$neo" = 1 ]; then echo; echo "=== ROM Neo Geo ==="; ms_pack_job neo || r=1; fi
   if [ "$gnw" = 1 ]; then echo; echo "=== Game & Watch ==="; ms_pack_job gnw || r=1; fi
   if [ "$main" = 1 ]; then echo; echo "=== Main MiSTer beta ==="; ms_ic_update_main || r=1; fi
   ms_hist_run INSERTCOIN "aggiornamento completo: $([ $r = 0 ] && echo ok || echo con errori)"
   return $r
}

# =============================================================================
#  CRT settings (VGA output of the menu: scripts / console)
#  Main_MiSTer: fb_terminal=2 with no vga_scaler and no direct_video gives a
#  console of 640x240 (menu_pal=1: 288; forced_scandoubler=1: x2) with an
#  8 (or 16) pixel font: big, progressive text on a CRT. The settings are
#  written in a marked [Menu] block at the end of MiSTer.ini (menu core only:
#  cores and games are not touched).
# =============================================================================
MS_MISTER_INI="${MS_MISTER_INI:-$MS_BASE/MiSTer.ini}"
MS_CMD_FIFO="${MS_CMD_FIFO:-/dev/MiSTer_cmd}"
MS_FB_MODE="${MS_FB_MODE:-/sys/module/MiSTer_fb/parameters/mode}"
MS_FONT_DIR="${MS_FONT_DIR:-/usr/share/consolefonts}"
MS_SETFONT="${MS_SETFONT:-setfont}"
MS_MENU_RBF="${MS_MENU_RBF:-$MS_BASE/menu.rbf}"
MS_CRT_WAIT="${MS_CRT_WAIT:-60}"     # seconds to reopen the script after a menu restart
MS_CRT_TEST="${MS_CRT_TEST:-10}"     # seconds to confirm a setting
MS_CRT_B1="; >>> insertcoin_mame_storage: impostazioni CRT (modificare dal menu dello script)"
MS_CRT_B2="; <<< insertcoin_mame_storage: fine impostazioni CRT"

# id fb_terminal menu_pal forced_scandoubler width height label
MS_CRT_PRESETS='15n 2 0 0 640 240 15 kHz NTSC 60 Hz - 640x240p, testo 80x30 (consigliata)
15p 2 1 0 640 288 15 kHz PAL 50 Hz - 640x288p (non piu offerta: rompe la grafica)
31n 2 0 1 640 480 31 kHz VGA 60 Hz - 640x480p, testo 80x30
31p 2 1 1 640 576 31 kHz VGA 50 Hz - 640x576p (non piu offerta: rompe la grafica)'

ms_crt_preset() {  # id -> sets CR_FBT CR_PAL CR_SD CR_W CR_H CR_LABEL
   local line
   line=$(awk -v i="$1" '$1 == i' <<< "$MS_CRT_PRESETS")
   [ -n "$line" ] || return 1
   read -r _ CR_FBT CR_PAL CR_SD CR_W CR_H CR_LABEL <<< "$line"
}

# Values the menu core gets now: [MiSTer] then [Menu] sections, in file order
ms_crt_current() {  # -> "fb_terminal menu_pal forced_scandoubler vga_scaler direct_video"
   local py
   py=$(ms_python); [ -n "$py" ] || { echo "1 0 0 0 0"; return 0; }
   "$py" -c '
import sys
v = {"fb_terminal": "1", "menu_pal": "0", "forced_scandoubler": "0", "vga_scaler": "0", "direct_video": "0"}
on = False
try:
    data = open(sys.argv[1], "rb").read().decode("latin-1")
except OSError:
    data = ""
for line in data.splitlines():
    s = line.strip()
    if s.startswith("["):
        name = s[1:].split("]", 1)[0].strip().lower()
        on = name in ("mister", "menu")
        continue
    if not on or "=" not in s or s.startswith(";") or s.startswith("#"):
        continue
    k, val = s.split("=", 1)
    k = k.strip().lower()
    val = val.split(";", 1)[0].split("#", 1)[0].strip()
    if k in v and val.isdigit():
        v[k] = val
print(v["fb_terminal"], v["menu_pal"], v["forced_scandoubler"], v["vga_scaler"], v["direct_video"])
' "$MS_MISTER_INI" 2>>"$MS_LOG"
}

ms_crt_active() {  # -> id of the preset in use, "off" when our block is absent
   local fbt pal sd id
   if ! grep -qF -- "$MS_CRT_B1" "$MS_MISTER_INI" 2>/dev/null; then echo off; return 0; fi
   read -r fbt pal sd _ _ <<< "$(ms_crt_current)"
   for id in 15n 15p 31n 31p; do
      ms_crt_preset "$id"
      [ "$fbt $pal $sd" = "$CR_FBT $CR_PAL $CR_SD" ] && { echo "$id"; return 0; }
   done
   echo custom
}

# Writes (or removes, id=off) our block at the end of MiSTer.ini, atomically.
# The very first original is kept as MiSTer.ini.ms_crt_orig.
ms_crt_write() {  # id
   local py
   if [ "$1" != off ]; then ms_crt_preset "$1" || { MS_LAST_MSG="impostazione sconosciuta"; return 1; }; fi
   py=$(ms_python); [ -n "$py" ] || { MS_LAST_MSG="python non disponibile"; return 1; }
   [ -f "$MS_MISTER_INI" ] && [ ! -f "$MS_MISTER_INI.ms_crt_orig" ] && cp -p -- "$MS_MISTER_INI" "$MS_MISTER_INI.ms_crt_orig"
   if ! "$py" -c '
import os, sys
ini, b1, b2, mode = sys.argv[1:5]
try:
    data = open(ini, "rb").read().decode("latin-1")
except FileNotFoundError:
    data = ""
nl = "\r\n" if "\r\n" in data else "\n"
out, skip = [], False
for line in data.splitlines():
    if line.strip() == b1:
        skip = True
        continue
    if skip:
        if line.strip() == b2:
            skip = False
        continue
    out.append(line)
while out and not out[-1].strip():
    out.pop()
if mode != "off":
    fbt, pal, sd = sys.argv[5:8]
    out += ["", b1, "[Menu]", "fb_terminal=" + fbt, "menu_pal=" + pal, "forced_scandoubler=" + sd, b2]
text = nl.join(out) + (nl if out else "")
tmp = ini + ".ms_tmp"
with open(tmp, "wb") as f:
    f.write(text.encode("latin-1"))
    f.flush()
    os.fsync(f.fileno())
if open(tmp, "rb").read() != text.encode("latin-1"):
    sys.exit("read back")
os.replace(tmp, ini)
' "$MS_MISTER_INI" "$MS_CRT_B1" "$MS_CRT_B2" "$1" "${CR_FBT:-}" "${CR_PAL:-}" "${CR_SD:-}" 2>>"$MS_LOG"; then
      rm -f -- "$MS_MISTER_INI.ms_tmp"; MS_LAST_MSG="scrittura di MiSTer.ini non riuscita"; return 1
   fi
   sync
   ms_log "CRT: MiSTer.ini set to $1"
   ms_hist CRT OK "$MS_MISTER_INI" "impostazione $1"
   return 0
}

ms_crt_cmd() {  # text -> MiSTer command fifo (never blocks)
   [ -e "$MS_CMD_FIFO" ] || return 1
   printf '%s\n' "$1" | timeout 3 tee -a -- "$MS_CMD_FIFO" > /dev/null 2>&1
}

ms_crt_font() {  # height -> console font like Main_MiSTer (8 below 400 lines, else 16)
   local f=16 i
   [ "$1" -lt 400 ] && f=08
   for i in 1 2; do
      "$MS_SETFONT" -C "/dev/tty$i" "$MS_FONT_DIR/lat1-$f.psfu.gz" >/dev/null 2>&1
   done
   return 0
}

ms_crt_fb_size() {  # -> "width height" of the Linux frame buffer now
   local fmt rb w h
   read -r fmt rb w h _ 2>/dev/null < "$MS_FB_MODE" || return 1
   case "$fmt$rb$w$h" in ""|*[!0-9]*) return 1 ;; esac
   echo "$w $h"
}

ms_crt_preview() {  # width height : live change of the console size
   ms_crt_cmd "fb_cmd1 8888 1 $1 $2" || return 1
   ms_crt_font "$2"
   sleep 0.5
   return 0
}

ms_crt_needs_restart() {  # id -> 0 when the video timing of the menu changes
   local pal sd
   read -r _ pal sd _ _ <<< "$(ms_crt_current)"
   if [ "$1" = off ]; then
      [ "$(ms_crt_active)" = off ] && return 1
      local tmp="$MS_WORK/crt_check.ini"
      awk -v b1="$MS_CRT_B1" -v b2="$MS_CRT_B2" '$0 == b1 { s = 1; next } s && $0 == b2 { s = 0; next } !s' "$MS_MISTER_INI" > "$tmp"
      local npal nsd
      read -r _ npal nsd _ _ <<< "$(MS_MISTER_INI=$tmp ms_crt_current)"
      rm -f -- "$tmp"
      [ "$pal $sd" != "$npal $nsd" ]
      return
   fi
   ms_crt_preset "$1"
   [ "$pal $sd" != "$CR_PAL $CR_SD" ]
}

# ----- change with a menu restart: automatic return unless confirmed ---------
ms_crt_pending() { [ -f "$MS_WORK/crt_pending" ]; }

ms_crt_restore_prev() {  # back to the MiSTer.ini saved before the test
   [ -f "$MS_WORK/crt_prev.ini" ] || { rm -f -- "$MS_WORK/crt_pending"; return 1; }
   cp -p -- "$MS_WORK/crt_prev.ini" "$MS_MISTER_INI.ms_tmp" && mv -f -- "$MS_MISTER_INI.ms_tmp" "$MS_MISTER_INI"
   sync
   rm -f -- "$MS_WORK/crt_pending"
   ms_hist CRT RIPRISTINO "$MS_MISTER_INI" "impostazione CRT non confermata: tornato tutto com'era"
   return 0
}

ms_crt_start_restart_test() {  # id : saves, starts the watchdog, restarts the menu
   mkdir -p "$MS_WORK" || return 1
   if [ -f "$MS_MISTER_INI" ]; then cp -p -- "$MS_MISTER_INI" "$MS_WORK/crt_prev.ini" || return 1
   else : > "$MS_WORK/crt_prev.ini"; fi
   ms_crt_write "$1" || return 1
   echo "$1 $(( $(date +%s) + MS_CRT_WAIT ))" > "$MS_WORK/crt_pending"; sync
   # watchdog, independent from this script (the menu restart may stop it)
   # shellcheck disable=SC2016
   setsid nohup bash -c '
      sleep "$1"
      if [ -f "$2/crt_pending" ]; then
         cp -p -- "$2/crt_prev.ini" "$3.ms_tmp" && mv -f -- "$3.ms_tmp" "$3"; sync
         rm -f -- "$2/crt_pending"
         printf "%s\tCRT\tRIPRISTINO\t%s\t%s\n" "$(date "+%Y-%m-%d %H:%M:%S")" "$3" "non confermata entro il tempo: tornato tutto com era" >> "$2/history.log"
         [ -e "$4" ] && printf "load_core %s\n" "$5" | timeout 3 tee -a -- "$4" > /dev/null
      fi' _ "$MS_CRT_WAIT" "$MS_WORK" "$MS_MISTER_INI" "$MS_CMD_FIFO" "$MS_MENU_RBF" > /dev/null 2>&1 < /dev/null &
   ms_crt_cmd "load_core $MS_MENU_RBF"
   return 0
}

# At start: a test waiting for confirmation (menu restarted with the new setting)
ms_crt_check_pending() {
   local id dl now
   ms_crt_pending || return 0
   read -r id dl < "$MS_WORK/crt_pending"
   now=$(date +%s)
   if [ -z "$dl" ] || [ "$now" -gt "$dl" ]; then ms_crt_restore_prev; return 0; fi
   ms_crt_preset "$id" 2>/dev/null
   if ms_crt_ask_keep "${CR_LABEL:-$id}"; then
      rm -f -- "$MS_WORK/crt_pending" "$MS_WORK/crt_prev.ini"
      ms_hist CRT CONFERMATA "$MS_MISTER_INI" "impostazione $id"
   else
      ms_crt_restore_prev
      ms_crt_cmd "load_core $MS_MENU_RBF"
   fi
}

ms_crt_ask_keep() {  # label -> 0 only when confirmed within MS_CRT_TEST seconds
   local a
   if ms_have_dialog; then
      dialog --title "Impostazioni CRT: prova" --timeout "$MS_CRT_TEST" --defaultno --yes-label "Tieni" --no-label "Annulla" \
         --yesno "Nuova impostazione:\n$1\n\nSi vede bene? Scegli \"Tieni\" entro $MS_CRT_TEST secondi per salvarla.\nSe non fai nulla tutto torna come prima." 12 74
      return $?
   fi
   echo; echo "Nuova impostazione: $1"
   read -r -t "$MS_CRT_TEST" -p "Si vede bene? Scrivi s e INVIO entro $MS_CRT_TEST secondi per tenerla: " a || return 1
   case "$a" in s|S|si|SI) return 0 ;; *) return 1 ;; esac
}

# ----- menu ------------------------------------------------------------------
ms_crt_label() {  # id -> text
   case "$1" in
      off) echo "Disattivata (console come su HDMI)" ;;
      custom) echo "Personalizzata (valori nel blocco CRT di MiSTer.ini)" ;;
      *) ms_crt_preset "$1" && echo "$CR_LABEL" ;;
   esac
}

ms_crt_apply_ui() {  # id
   local id="$1" vs dv old ow oh
   read -r _ _ _ vs dv <<< "$(ms_crt_current)"
   if [ "$id" != off ] && { [ "$vs" != 0 ] || [ "$dv" != 0 ]; }; then
      ms_ui_msg "Impostazioni CRT" "In MiSTer.ini e' attivo vga_scaler=$vs / direct_video=$dv:\nl'uscita VGA copia quella HDMI e la console CRT di MiSTer non si puo' usare.\nPer usare queste impostazioni metti vga_scaler=0 e direct_video=0."
      return 1
   fi
   case "$id" in
      31*) ms_ui_yesno_no "Impostazioni CRT" "ATTENZIONE: 31 kHz e' per monitor VGA.\nUn televisore o un monitor arcade solo 15 kHz non lo visualizza e i CRT piu' vecchi possono soffrirne.\n\nIl tuo schermo accetta 31 kHz?" || return 1 ;;
   esac
   if ms_crt_needs_restart "$id"; then
      ms_ui_yesno "Impostazioni CRT" "Questa scelta cambia la frequenza video del menu:\nil menu di MiSTer si riavvia con la nuova impostazione.\n\nSe lo schermo si vede bene riapri questo script entro $MS_CRT_WAIT secondi e conferma con \"Tieni\".\nSe non lo fai, dopo $MS_CRT_WAIT secondi tutto torna da solo come prima.\n\nProcedo?" || return 1
      if ! ms_crt_start_restart_test "$id"; then ms_ui_msg "Impostazioni CRT" "Errore: $MS_LAST_MSG"; return 1; fi
      clear 2>/dev/null
      echo "Riavvio del menu con: $(ms_crt_label "$id")"
      echo "Riapri lo script entro $MS_CRT_WAIT secondi per confermare."
      sleep 3
      return 0
   fi
   if [ "$id" = off ]; then
      ms_ui_yesno "Impostazioni CRT" "Togliere le impostazioni CRT da MiSTer.ini?\nLa console tornera' come su HDMI dal prossimo avvio del menu." || return 1
      ms_crt_write off || { ms_ui_msg "Impostazioni CRT" "Errore: $MS_LAST_MSG"; return 1; }
      ms_ui_msg "Impostazioni CRT" "Impostazioni CRT tolte. Valgono dal prossimo avvio del menu."
      return 0
   fi
   ms_crt_preset "$id"
   old=$(ms_crt_fb_size)
   if [ -z "$old" ] || ! ms_crt_preview "$CR_W" "$CR_H"; then
      ms_ui_yesno_no "Impostazioni CRT" "Prova dal vivo non disponibile (MiSTer non risponde ai comandi video).\nSalvare comunque \"$CR_LABEL\"? Vale dal prossimo avvio del menu." || return 1
      ms_crt_write "$id" || { ms_ui_msg "Impostazioni CRT" "Errore: $MS_LAST_MSG"; return 1; }
      return 0
   fi
   if ms_crt_ask_keep "$CR_LABEL"; then
      if ms_crt_write "$id"; then
         ms_ui_msg "Impostazioni CRT" "Salvata: $CR_LABEL\n(blocco [Menu] in fondo a MiSTer.ini: vale solo per il menu e gli script, non per i core)."
         return 0
      fi
      ms_ui_msg "Impostazioni CRT" "Errore: $MS_LAST_MSG"
   fi
   read -r ow oh <<< "$old"
   ms_crt_preview "$ow" "$oh"
   ms_hist CRT ANNULLATA "$MS_MISTER_INI" "prova $id non confermata: nulla cambiato"
   ms_ui_msg "Impostazioni CRT" "Nessuna modifica: tutto e' tornato come prima."
   return 1
}

ms_menu_crt() {
   local c cur
   ms_crt_check_pending
   while true; do
      cur=$(ms_crt_active)
      c=$(ms_ui_menu "Impostazioni CRT (uscita VGA)" "Testo grande e progressivo sul CRT per menu e script (HDMI: stessa risoluzione video, testo piu' grande).\nAttuale: $(ms_crt_label "$cur")\nOgni scelta si prova per $MS_CRT_TEST secondi: senza conferma tutto torna come prima.\nLe modalita' PAL 50 Hz (288 e 576 righe) non sono offerte: sul MiSTer rompono la grafica." \
         15n "$(ms_crt_label 15n)" \
         31n "$(ms_crt_label 31n)" \
         off "Disattiva (come prima, console come su HDMI)" \
         0 "Indietro") || break
      case "$c" in
         0) break ;;
         *) ms_crt_apply_ui "$c" ;;
      esac
   done
}

read -r -d '' MS_PY_UI <<'PYUIEOF'
# msui: dialog-compatible windows with USB mouse support.
# Usage: same options as dialog for the widgets the script uses:
#   --msgbox --yesno --infobox --textbox --gauge --menu --checklist --mixedform
# Draws on /dev/tty (MS_UI_TTY; else the terminal of stdin/stdout), result on stderr, exit codes like dialog:
# 0 OK/Yes, 1 Cancel/No, 3 Extra button, 255 Esc / timeout, 99 internal error.
# Mouse: real mice from /proc/bus/input/devices (/dev/input/mouseN, else
# /dev/input/mice; MS_MOUSE_DEV forces one; MS_MOUSE=0 disables), cursor = light
# orange block; over SSH the terminal's own mouse (xterm SGR reports) works too.
import os
import sys
import time
import select
import socket
import struct
import termios
import fcntl
import signal
import re

ESC = "\x1b"
# attributes: (fg, bg, bold)  colours 0..7, 8 = orange (cursor)
A_SCREEN = (7, 4, False)
A_WIN = (0, 7, False)
A_BORDER = (7, 7, True)
A_BORDER2 = (0, 7, False)
A_TITLE = (4, 7, True)
A_BTN = (0, 7, False)
A_BTN_ON = (7, 4, True)
A_BTN_KEY = (1, 7, True)
A_BTN_KEY_ON = (3, 4, True)
A_ITEM = (0, 7, False)
A_ITEM_ON = (7, 4, True)
A_TAG = (1, 7, True)
A_TAG_ON = (3, 4, True)
A_SHADOW = (0, 0, False)
A_FIELD = (7, 4, True)
A_FIELD_OFF = (0, 6, False)
A_CUR = (0, 8, False)
A_TCUR = (0, 7, False)       # text caret: black on white (the mouse is orange)
A_BAR = (7, 4, True)
A_ARROW = (2, 7, True)

KEYS = {
    "[A": "up", "[B": "down", "[C": "right", "[D": "left",
    "OA": "up", "OB": "down", "OC": "right", "OD": "left",
    "[5~": "pgup", "[6~": "pgdn", "[1~": "home", "[7~": "home", "[H": "home", "OH": "home",
    "[4~": "end", "[8~": "end", "[F": "end", "OF": "end", "[2~": "ins", "[3~": "del", "[Z": "btab",
    "[[A": "f1", "[[B": "f2", "[[C": "f3", "[[D": "f4", "[[E": "f5",
    "OP": "f1", "OQ": "f2", "OR": "f3", "OS": "f4",
    "[11~": "f1", "[12~": "f2", "[13~": "f3", "[14~": "f4", "[15~": "f5", "[17~": "f6",
    "[18~": "f7", "[19~": "f8", "[20~": "f9", "[21~": "f10", "[23~": "f11", "[24~": "f12",
}
KEY_PREFIXES = set()
for _k in KEYS:
    for _i in range(1, len(_k)):
        KEY_PREFIXES.add(_k[:_i])
SGR_RE = re.compile(r"\[<(\d+);(\d+);(\d+)([Mm])")


def ascii_mode():
    """plain + - | borders: asked for, or a Linux console that is not in UTF-8 mode"""
    v = os.environ.get("MS_UI_ASCII", "")
    if v in ("0", "1"):
        return v == "1"
    if os.environ.get("TERM", "") == "linux":
        # python itself turns a C locale into C.UTF-8 (PEP 538): the script passes the real one
        loc = os.environ.get("MS_UI_LOCALE")
        if loc is None:
            loc = os.environ.get("LC_ALL") or os.environ.get("LC_CTYPE") or os.environ.get("LANG") or ""
        return "utf" not in loc.lower()
    return False


class Quit(Exception):
    def __init__(self, code, out=""):
        Exception.__init__(self, code)
        self.code = code
        self.out = out


# ----------------------------------------------------------------------------
LOADER = "import msui; msui.entry()"


def pid_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except OSError:
        return True


def same_tty(pid, rdev):
    if not rdev:
        return False
    try:
        for fdn in os.listdir("/proc/%d/fd" % pid):
            try:
                st = os.stat("/proc/%d/fd/%s" % (pid, fdn))
            except OSError:
                continue
            if st.st_rdev in rdev:
                return True
    except OSError:
        pass
    return False


def kill_orphans(rdev=None):
    """a window left behind by a script that was killed (no parent any more)
    keeps reading the mouse and the keys: end it. Only our own engine
    processes whose parent is gone (ppid 1) are touched."""
    me = os.getpid()
    try:
        names = os.listdir("/proc")
    except OSError:
        return
    for n in names:
        if not n.isdigit() or int(n) == me:
            continue
        try:
            with open("/proc/%s/cmdline" % n, "rb") as f:
                cmd = f.read()
            with open("/proc/%s/stat" % n) as f:
                st = f.read()
            ppid = int(st.rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            continue
        if LOADER.encode() not in cmd:
            continue
        owner = 0
        try:
            with open("/proc/%s/environ" % n, "rb") as f:
                for kv in f.read().split(b"\0"):
                    if kv.startswith(b"MS_UI_SCRIPT_PID="):
                        owner = int(kv.split(b"=", 1)[1] or 0)
        except (OSError, ValueError):
            pass
        try:
            mine = int(os.environ.get("MS_UI_SCRIPT_PID", "0") or 0)
        except ValueError:
            mine = 0
        if (ppid == 1 or (owner > 1 and not pid_alive(owner))
                or (mine > 1 and owner != mine and same_tty(int(n), rdev))):
            # gone script, or a window of another run (older version included)
            # drawing on our own screen: two windows there = two mouse cursors
            try:
                os.kill(int(n), signal.SIGTERM)
            except OSError:
                pass


class MouseOwner:
    """only the newest window shows and uses the mouse cursor: a window
    opened while another one is still running (e.g. a question during a
    progress bar) takes the mouse, and gives it back when it closes"""

    def __init__(self):
        self.path = os.environ.get("MS_MOUSE_OWNER", "/tmp/msui_mouse.owner")
        self.prev = 0
        self.last = 0.0
        self.ok = True
        try:
            with open(self.path) as f:
                self.prev = int(f.read().strip() or 0)
        except (OSError, ValueError):
            self.prev = 0
        self.write(os.getpid())

    def write(self, pid):
        try:
            tmp = "%s.%d" % (self.path, os.getpid())
            with open(tmp, "w") as f:
                f.write("%d\n" % pid)
            os.replace(tmp, self.path)
        except OSError:
            pass

    def mine(self):
        now = time.time()
        if now - self.last < 0.2:
            return self.ok
        self.last = now
        try:
            with open(self.path) as f:
                pid = int(f.read().strip() or 0)
        except (OSError, ValueError):
            pid = 0
        self.ok = pid in (0, os.getpid()) or not pid_alive(pid)
        if self.ok and pid != os.getpid():
            self.write(os.getpid())
        return self.ok

    def release(self):
        try:
            with open(self.path) as f:
                pid = int(f.read().strip() or 0)
        except (OSError, ValueError):
            return
        if pid != os.getpid():
            return
        if self.prev and self.prev != os.getpid() and pid_alive(self.prev):
            self.write(self.prev)
        else:
            try:
                os.unlink(self.path)
            except OSError:
                pass


def vt_number(fds):
    """number of the Linux console the window is on (2 = /dev/tty2). When it can
    not be told from the terminal itself: the console on the screen, else 0."""
    for fd in fds:
        try:
            rd = os.fstat(fd).st_rdev
            if os.isatty(fd) and os.major(rd) == 4 and 0 < os.minor(rd) < 64:
                return os.minor(rd)
        except OSError:
            pass
    try:
        with open("/sys/class/tty/tty0/active") as f:
            m = re.match(r"tty([0-9]+)$", f.read().strip())
        return int(m.group(1)) if m else 0
    except OSError:
        return 0


class GpmQuiet:
    """keeps gpm (the console mouse daemon) quiet while a window is open.

    gpm draws its own pointer on the Linux console, selects text with the left
    button and pastes it (as typed keys!) with the others. It never hands clicks
    to the console. A program that connects to its socket /dev/gpmctl gets the
    mouse for its own console instead. We ask for no events (eventMask 0) and
    pass none on (defaultMask 0): gpm then does nothing at all on this console,
    and writes nothing to us. The mouse is read by us as without gpm. When the
    connection is closed, also because we were killed, gpm goes on as before."""

    def __init__(self, vc):
        self.sock = None
        path = os.environ.get("MS_GPM_SOCKET", "/dev/gpmctl")
        if not path or not os.path.exists(path):
            return
        so = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            so.settimeout(0.5)
            so.connect(path)
            # Gpm_Connect: eventMask, defaultMask, minMod, maxMod, pid, vc
            so.sendall(struct.pack("=HHHHii", 0, 0, 0, 0xFFFF, os.getpid(), vc))
            so.setblocking(False)
            self.sock = so
        except OSError:
            so.close()

    def fileno(self):
        return self.sock.fileno()

    def drain(self):
        """called when the socket is readable: normally gpm has gone away"""
        try:
            if self.sock.recv(4096):
                return
        except (BlockingIOError, InterruptedError):
            return
        except OSError:
            pass
        self.close()

    def close(self):
        if self.sock is not None:
            self.sock.close()
            self.sock = None


VIRTUAL_MICE = re.compile(r"mrext|virtual|uinput|touchpad|remote", re.I)


def mouse_paths():
    """the real mice only. /dev/input/mice mixes in every mouse, also virtual
    ones made by other programs (MiSTer Extensions "mrext-mouse" and
    "mrext-touchpad"): their events moved the pointer as well. So each real
    mouse is read from its own /dev/input/mouseN; /dev/input/mice only when no
    real mouse is listed."""
    if os.environ.get("MS_MOUSE", "1") == "0":
        return []
    if os.environ.get("MS_MOUSE_DEV"):
        return [os.environ["MS_MOUSE_DEV"]]
    d = os.environ.get("MS_INPUT_DIR", "/dev/input")
    out = []
    try:
        with open(os.environ.get("MS_INPUT_DEVICES", "/proc/bus/input/devices"), errors="replace") as f:
            blocks = f.read().split("\n\n")
    except OSError:
        blocks = []
    for b in blocks:
        m = re.search(r'^N: Name="(.*)"', b, re.M)
        h = re.search(r"^H: Handlers=(.*)$", b, re.M)
        if not m or not h or VIRTUAL_MICE.search(m.group(1)):
            continue
        for hd in h.group(1).split():
            if re.match(r"mouse[0-9]+$", hd) and os.path.exists(os.path.join(d, hd)):
                out.append(os.path.join(d, hd))
    return out or [os.path.join(d, "mice")]


class Mouse:
    """one USB mouse (PS/2 protocol of /dev/input/mouseN or mice, IntelliMouse wheel when possible)."""

    def __init__(self, path=None):
        self.fd = None
        self.psz = 3
        self.buf = b""
        self.btn = 0
        self.fx = self.fy = 0
        sp = os.environ.get("MS_MOUSE_SPEED", "3")
        sp = int(sp) if sp in ("1", "2", "3", "4", "5") else 3
        self.sx = (14, 10, 7, 5, 3)[sp - 1]
        self.sy = self.sx * 2
        if path is None:
            return
        try:
            self.fd = os.open(path, os.O_RDWR | os.O_NONBLOCK)
        except OSError:
            try:
                self.fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
                return
            except OSError:
                self.fd = None
                return
        if os.environ.get("MS_MOUSE_IMPS", "1") == "1":
            self._imps()

    def _imps(self):
        # IntelliMouse handshake: sample rate 200,100,80 then "get id" -> 3 = wheel
        try:
            os.write(self.fd, bytes([0xF3, 200, 0xF3, 100, 0xF3, 80, 0xF2]))
        except OSError:
            return
        got = b""
        end = time.time() + 0.3
        while time.time() < end and len(got) < 8:
            r, _, _ = select.select([self.fd], [], [], 0.05)
            if r:
                try:
                    got += os.read(self.fd, 8 - len(got))
                except OSError:
                    break
        if got[:7] == b"\xfa" * 7 and len(got) >= 8 and got[7] in (3, 4):
            self.psz = 4
        elif got[:7] == b"\xfa" * 7 and len(got) >= 8:
            self.psz = 3
        else:
            self.buf = b""   # unexpected answer: keep the plain 3 byte protocol

    def read(self, ui):
        """-> list of events ('move'|'down'|'up'|'wheel', button/delta)"""
        ev = []
        try:
            data = os.read(self.fd, 4096)
        except (OSError, TypeError):
            return ev
        if not data:
            return ev
        self.buf += data
        while len(self.buf) >= self.psz:
            b0 = self.buf[0]
            if not b0 & 0x08:         # not the first byte of a packet: resync
                self.buf = self.buf[1:]
                continue
            pk, self.buf = self.buf[:self.psz], self.buf[self.psz:]
            dx = pk[1] - 256 if b0 & 0x10 else pk[1]
            dy = pk[2] - 256 if b0 & 0x20 else pk[2]
            if self.psz == 4:
                w = pk[3] & 0x0F
                if w & 0x08:
                    w -= 16
                if w:
                    ev.append(("wheel", 1 if w > 0 else -1))
            if dx or dy:
                self.fx += dx
                self.fy -= dy
                mx = int(self.fx / self.sx)
                my = int(self.fy / self.sy)
                if mx or my:
                    self.fx -= mx * self.sx
                    self.fy -= my * self.sy
                    ui.move_mouse(ui.mx + mx, ui.my + my)
                    ev.append(("move", 0))
            nb = b0 & 0x07
            for bit, name in ((1, 1), (2, 3), (4, 2)):
                if nb & bit and not self.btn & bit:
                    ev.append(("down", name))
                elif self.btn & bit and not nb & bit:
                    ev.append(("up", name))
            self.btn = nb
        return ev

    def close(self):
        if self.fd is not None:
            try:
                os.close(self.fd)
            except OSError:
                pass


def fbcon_blink(v):
    """set the Linux framebuffer console cursor blink (0/1); -> old value or None"""
    path = os.environ.get("MS_FBCON_BLINK", "/sys/class/graphics/fbcon/cursor_blink")
    try:
        with open(path) as f:
            old = f.read().strip()
        with open(path, "w") as f:
            f.write("%s\n" % v)
        return old
    except OSError:
        return None


def is_vt(fd):
    """True on a Linux virtual console (/dev/ttyN, e.g. tty2 on the MiSTer)"""
    try:
        return re.match(r"/dev/tty[0-9]+$", os.ttyname(fd)) is not None
    except OSError:
        return False


def open_tty():
    """the terminal to draw on and read keys from.
    /dev/tty needs a controlling terminal: scripts started from the MiSTer menu
    (agetty on tty2) may have none (ENXIO), so fall back to the terminal that
    stdin / stdout / fd 3 are connected to (e.g. /dev/tty2)."""
    path = os.environ.get("MS_UI_TTY", "")
    if path:
        return os.open(path, os.O_RDWR | os.O_NOCTTY)
    try:
        return os.open("/dev/tty", os.O_RDWR | os.O_NOCTTY)
    except OSError as e:
        first = e
    for fd in (0, 1, 3, 2):
        try:
            if not os.isatty(fd):
                continue
        except OSError:
            continue
        try:
            return os.open(os.ttyname(fd), os.O_RDWR | os.O_NOCTTY)
        except OSError:
            pass
        try:
            if fcntl.fcntl(fd, fcntl.F_GETFL) & os.O_ACCMODE == os.O_RDWR:
                return os.dup(fd)
        except OSError:
            pass
    raise first


A_KEYF = (1, 0, True)       # the "F" of the function keys: bright red on black
A_KEYN = (7, 0, True)       # the number: white on black


def draw_keybar(ui, keys, y, a_label):
    """bottom bar "F1Aiuto F2Disco ...": red F, white number, label; the free
    space is spread between the keys. -> [(x, width, "fN")] for mouse clicks"""
    cols = ui.cols
    ui.fill(0, y, cols, 1, a_label)
    need = sum(1 + len(n) + len(label) for n, label in keys)
    spare = max(0, cols - need)
    rects = []
    x = 0
    for i, (n, label) in enumerate(keys):
        w = 1 + len(n) + len(label) + spare // len(keys) + (1 if i < spare % len(keys) else 0)
        w = min(w, cols - x)
        if w <= 0:
            break
        ui.put(x, y, "F", A_KEYF, w)
        ui.put(x + 1, y, n, A_KEYN, max(0, w - 1))
        ui.put(x + 1 + len(n), y, label, a_label, max(0, w - 1 - len(n)))
        rects.append((x, w, "f" + n))
        x += w
    return rects


# ----------------------------------------------------------------------------
class UI:
    def __init__(self):
        self.fd = open_tty()
        self.old = termios.tcgetattr(self.fd)
        new = termios.tcgetattr(self.fd)
        new[0] &= ~(termios.IXON | termios.ICRNL | termios.INLCR | termios.IGNCR | termios.ISTRIP | termios.BRKINT)
        new[3] &= ~(termios.ECHO | termios.ICANON | termios.ISIG | termios.IEXTEN)
        new[6][termios.VMIN] = 0
        new[6][termios.VTIME] = 0
        termios.tcsetattr(self.fd, termios.TCSANOW, new)
        self.linux = os.environ.get("TERM", "") == "linux" or is_vt(self.fd)
        self.ascii = ascii_mode()
        self.rows, self.cols = self.size()
        self.prev = None
        self.inbuf = ""
        self.pending = b""
        self.mx, self.my = self.cols // 2, self.rows // 2
        self.mouse_seen = False
        self.bg = None              # callable drawing what lies behind a modal window
        self.ppid = os.getppid()
        try:
            self.script_pid = int(os.environ.get("MS_UI_SCRIPT_PID", "0"))
        except ValueError:
            self.script_pid = 0
        rdev = set()
        for f in (self.fd, 0, 1):
            try:
                if os.isatty(f):
                    rdev.add(os.fstat(f).st_rdev)
            except OSError:
                pass
        rdev.discard(os.makedev(5, 0))       # /dev/tty itself says nothing
        rdev.discard(0)
        kill_orphans(rdev)
        self.mice = [mo for mo in (Mouse(p) for p in mouse_paths()) if mo.fd is not None]
        self.owner = MouseOwner() if self.mice else None
        # only when we have a mouse to read ourselves, else gpm keeps its pointer
        self.gpm = GpmQuiet(vt_number((self.fd, 0, 1))) if self.linux and self.mice else None
        self.last_click = (0, -1, -1)
        start = ESC + "[0m" + ESC + "[?25l"
        if self.linux:
            start += ESC + "]P5FFB347"          # palette 5 (magenta) = light orange
            start += ESC + "[?1c"               # console cursor shape "none": only our cursors are seen
            self.blink_old = fbcon_blink(0)
        else:
            start += ESC + "[?1000h" + ESC + "[?1002h" + ESC + "[?1006h"
        self.write(start)
        self.clear_buf()

    def size(self):
        try:
            r, c, _, _ = struct.unpack("hhhh", fcntl.ioctl(self.fd, termios.TIOCGWINSZ, b"\0" * 8))
        except OSError:
            r = c = 0
        if r < 10 or c < 40:
            r, c = 25, 80
        return r, c

    def write(self, s):
        b = s.encode("utf-8", "replace")
        while b:
            try:
                n = os.write(self.fd, b)
            except BlockingIOError:
                time.sleep(0.01)
                continue
            b = b[n:]

    def close(self, clear=False):
        end = ESC + "[0m"
        if self.linux:
            end += ESC + "]R" + ESC + "[?0c"
            if getattr(self, "blink_old", None) is not None:
                fbcon_blink(self.blink_old)
                self.blink_old = None
        else:
            end += ESC + "[?1006l" + ESC + "[?1002l" + ESC + "[?1000l"
        if clear:
            end += ESC + "[2J" + ESC + "[H"
        else:
            end += ESC + "[%d;1H" % self.rows
        end += ESC + "[?25h"
        try:
            self.write(end)
            termios.tcsetattr(self.fd, termios.TCSADRAIN, self.old)
        except OSError:
            pass
        for mo in self.mice:
            mo.close()
        if self.gpm is not None:
            self.gpm.close()
        if self.owner is not None:
            self.owner.release()

    # ---- screen buffer
    def clear_buf(self):
        self.caret = None           # (x, y) of a text caret drawn by a widget
        self.buf = [[(" ", A_SCREEN) for _ in range(self.cols)] for _ in range(self.rows)]
        if self.bg is not None:
            self.bg()

    def put(self, x, y, s, a, maxw=None):
        if y < 0 or y >= self.rows:
            return
        if maxw is not None:
            s = s[:max(0, maxw)]
        row = self.buf[y]
        for i, ch in enumerate(s):
            xx = x + i
            if 0 <= xx < self.cols:
                if ch < " " or ch == "\x7f":
                    ch = " "
                row[xx] = (ch, a)

    def fill(self, x, y, w, h, a, ch=" "):
        for yy in range(y, y + h):
            self.put(x, yy, ch * w, a)

    def hl(self):
        return "-" if self.ascii else "\u2500"

    def box(self, x, y, w, h, a1, a2, title=""):
        if self.ascii:
            tl, tr, bl, br, hz, vt = "+", "+", "+", "+", "-", "|"
        else:
            tl, tr, bl, br, hz, vt = "\u250c", "\u2510", "\u2514", "\u2518", "\u2500", "\u2502"
        self.put(x, y, tl + hz * (w - 2), a1)
        self.put(x + w - 1, y, tr, a2)
        for yy in range(y + 1, y + h - 1):
            self.put(x, yy, vt, a1)
            self.put(x + w - 1, yy, vt, a2)
        self.put(x, y + h - 1, bl, a1)
        self.put(x + 1, y + h - 1, hz * (w - 2) + br, a2)
        if title:
            t = " " + title[:w - 6] + " "
            self.put(x + (w - len(t)) // 2, y, t, A_TITLE)

    def window(self, x, y, w, h, title):
        self.fill(x, y, w, h, A_WIN)
        self.box(x, y, w, h, A_BORDER, A_BORDER2, title)
        for yy in range(y + 1, y + h + 1):           # shadow
            self.put(x + w, yy, "  ", A_SHADOW)
        self.put(x + 2, y + h, " " * w, A_SHADOW)

    def sgr(self, a):
        fg, bg, bold = a
        s = ESC + "[0"
        if bold:
            s += ";1"
        s += ";3%d" % (0 if fg == 8 else fg)
        if bg == 8:
            s += ";45" if self.linux else ";48;5;215"
        else:
            s += ";4%d" % bg
        return s + "m"

    def flush(self):
        rows = [list(r) for r in self.buf]
        if self.owner is not None and not self.owner.mine():
            self.mouse_seen = False          # another window has the mouse now
        if self.mouse_seen and 0 <= self.my < self.rows and 0 <= self.mx < self.cols:
            ch, _ = rows[self.my][self.mx]
            rows[self.my][self.mx] = (ch, A_CUR)
        rows = [tuple(r) for r in rows]
        out = []
        for y, row in enumerate(rows):
            if self.prev is not None and self.prev[y] == row:
                continue
            out.append(ESC + "[%d;1H" % (y + 1))
            cur = None
            for ch, a in row:
                if a != cur:
                    out.append(self.sgr(a))
                    cur = a
                out.append(ch)
        # the terminal's own cursor stays hidden and parked: on the text caret,
        # else still in the bottom right corner. It never follows the mouse: the
        # MiSTer console redraws it late (blink timer), which looked like a second
        # mouse pointer trailing behind ours
        if self.caret is not None:
            px, py = self.caret
        else:
            px, py = self.cols - 1, self.rows - 1
        px = max(0, min(self.cols - 1, px))
        py = max(0, min(self.rows - 1, py))
        if out or (px, py) != getattr(self, "parked", None):
            out.append(ESC + "[0m" + ESC + "[?25l" + ESC + "[%d;%dH" % (py + 1, px + 1))
            self.write("".join(out))
            self.parked = (px, py)
        self.prev = rows

    def resized(self):
        r, c = self.size()
        if (r, c) != (self.rows, self.cols):
            self.rows, self.cols = r, c
            self.prev = None
            self.mx = min(self.mx, c - 1)
            self.my = min(self.my, r - 1)
            return True
        return False

    def move_mouse(self, x, y):
        self.mx = max(0, min(self.cols - 1, x))
        self.my = max(0, min(self.rows - 1, y))
        self.mouse_seen = True

    # ---- input
    def events(self, timeout):
        """-> list of events: ('key', name|char) or ('mouse', kind, button, x, y)"""
        fds = [self.fd]
        fds += [mo.fd for mo in self.mice]
        if self.gpm is not None and self.gpm.sock is not None:
            fds.append(self.gpm)
        try:
            r, _, _ = select.select(fds, [], [], timeout)
        except InterruptedError:
            return []
        ev = []
        if os.getppid() != self.ppid or (self.script_pid > 1 and not pid_alive(self.script_pid)):
            # the script is gone: never stay behind (it would keep the mouse and the keys)
            self.close()
            os._exit(255)
        if self.gpm in r:
            self.gpm.drain()
        for mo in self.mice:
            if mo.fd not in r:
                continue
            mev = mo.read(self)
            if self.owner is None or self.owner.mine():
                for kind, b in mev:
                    ev.append(self._mouse_ev(kind, b, self.mx, self.my))
        if self.fd in r:
            try:
                data = os.read(self.fd, 1024)
            except OSError:
                data = b""
            if data:
                self.pending += data
                try:
                    txt = self.pending.decode("utf-8")
                    self.pending = b""
                except UnicodeDecodeError as e:
                    if e.reason == "unexpected end of data":
                        txt = self.pending[:e.start].decode("utf-8", "replace")
                        self.pending = self.pending[e.start:]
                    else:
                        txt = self.pending.decode("utf-8", "replace")
                        self.pending = b""
                self.inbuf += txt
        ev += self._parse_keys()
        # pressing the wheel (middle button) does nothing: the wheel only scrolls
        return [e for e in ev if not (e[0] == "mouse" and e[1] in ("down", "up", "dbl") and e[2] == 2)]

    def _mouse_ev(self, kind, b, x, y):
        if kind == "down" and b == 1:
            now = time.time()
            t, lx, ly = self.last_click
            self.last_click = (now, x, y)
            if now - t < 0.45 and (lx, ly) == (x, y):
                self.last_click = (0, -1, -1)
                return ("mouse", "dbl", 1, x, y)
        return ("mouse", kind, b, x, y)

    def _parse_keys(self):
        ev = []
        s = self.inbuf
        while s:
            c = s[0]
            if c != ESC:
                s = s[1:]
                if c in ("\r", "\n"):
                    ev.append(("key", "enter"))
                elif c == "\t":
                    ev.append(("key", "tab"))
                elif c in ("\x7f", "\x08"):
                    ev.append(("key", "bs"))
                elif c == "\x03":
                    ev.append(("key", "esc"))
                elif c == "\x15":
                    ev.append(("key", "ctrl-u"))
                elif c < " ":
                    ev.append(("key", "ctrl-" + chr(ord(c) + 96)))
                else:
                    ev.append(("key", c))
                continue
            rest = s[1:]
            m = SGR_RE.match(rest)
            if m:
                s = rest[m.end():]
                b, x, y, t = int(m.group(1)), int(m.group(2)) - 1, int(m.group(3)) - 1, m.group(4)
                self.move_mouse(x, y)
                if b & 128 or (b & 64 and b & 2):
                    # side buttons (back / forward) and the sideways wheel: ignored,
                    # only the left / right buttons and the up / down wheel are used
                    ev.append(("mouse", "move", 0, x, y))
                elif b & 64:
                    ev.append(self._mouse_ev("wheel", -1 if b & 1 else 1, x, y))
                elif b & 32:
                    ev.append(("mouse", "move", 0, x, y))
                else:
                    btn = (1, 2, 3)[b & 3] if b & 3 != 3 else 1
                    ev.append(self._mouse_ev("down" if t == "M" else "up", btn, x, y))
                continue
            best = None
            for k in KEYS:
                if rest.startswith(k) and (best is None or len(k) > len(best)):
                    best = k
            if best:
                ev.append(("key", KEYS[best]))
                s = rest[len(best):]
                continue
            if rest == "" or rest in KEY_PREFIXES or rest.startswith("[<"):
                # maybe an incomplete sequence: wait a moment for the rest
                r, _, _ = select.select([self.fd], [], [], 0.06)
                if r:
                    try:
                        more = os.read(self.fd, 1024).decode("utf-8", "replace")
                    except OSError:
                        more = ""
                    if more:
                        s += more
                        continue
            ev.append(("key", "esc"))
            s = rest
        self.inbuf = ""
        return ev


# ----------------------------------------------------------------------------
def fix_text(t):
    t = t.replace("\\n", "\n").replace("\t", "        ")
    return t


def wrap(text, width):
    out = []
    for para in fix_text(text).split("\n"):
        line = ""
        for word in para.split(" "):
            while len(word) > width:
                if line:
                    out.append(line)
                    line = ""
                out.append(word[:width])
                word = word[width:]
            if not line:
                line = word
            elif len(line) + 1 + len(word) <= width:
                line += " " + word
            else:
                out.append(line)
                line = word
        out.append(line)
    return out


class Buttons:
    def __init__(self, labels):
        self.labels = labels           # [(label, code)]
        self.sel = 0
        self.rects = []

    def draw(self, ui, x, y, w, focus=True):
        n = len(self.labels)
        bw = [len(l) + 4 for l, _ in self.labels]
        gap = max(2, (w - sum(bw)) // (n + 1))
        tot = sum(bw) + gap * (n - 1)
        xx = x + max(0, (w - tot) // 2)
        self.rects = []
        for i, (l, code) in enumerate(self.labels):
            on = focus and i == self.sel
            a = A_BTN_ON if on else A_BTN
            ui.put(xx, y, "<" + " " + l + " " + ">", a)
            ui.put(xx + 2, y, l[:1], A_BTN_KEY_ON if on else A_BTN_KEY)
            self.rects.append((xx, y, bw[i], code))
            xx += bw[i] + gap

    def hit(self, x, y):
        for i, (bx, by, bw, code) in enumerate(self.rects):
            if y == by and bx <= x < bx + bw:
                return i
        return -1

    def hotkey(self, ch):
        for i, (l, _) in enumerate(self.labels):
            if l[:1].lower() == ch.lower():
                return i
        return -1


class Base:
    """Common window: title, text (scrollable), buttons."""

    def __init__(self, ui, opts, text, h, w):
        self.ui = ui
        self.o = opts
        self.title = opts.get("title", "")
        self.text = text
        self.req_h, self.req_w = h, w
        self.deadline = None
        if opts.get("timeout"):
            try:
                self.deadline = time.time() + int(opts["timeout"])
            except ValueError:
                pass
        self.tscroll = 0

    def need(self, w):
        return None             # rows the content needs (None = keep the requested height)

    def geom(self, min_h=6):
        ui = self.ui
        w = self.req_w if self.req_w > 0 else 76
        w = max(30, min(w, ui.cols - 4))
        h = self.req_h if self.req_h > 0 else 20
        n = self.need(w)
        if n is not None:
            h = min(h, n)       # no big empty windows (easier to read on a CRT)
        h = max(min_h, min(h, ui.rows - 2))
        x = (ui.cols - w) // 2
        y = max(0, (ui.rows - h) // 2 - 1)
        return x, y, w, h

    def run(self):
        ui = self.ui
        while True:
            ui.resized()
            ui.clear_buf()
            self.draw()
            ui.flush()
            to = 0.5
            if self.deadline is not None:
                left = self.deadline - time.time()
                if left <= 0:
                    raise Quit(255)
                to = min(to, left)
            for ev in ui.events(to):
                r = self.handle(ev)
                if r is not None:
                    return r

    def draw_text(self, x, y, w, maxh):
        lines = wrap(self.text, w)
        self.tlines = len(lines)
        self.tmax = max(0, len(lines) - maxh)
        self.tscroll = max(0, min(self.tscroll, self.tmax))
        for i, l in enumerate(lines[self.tscroll:self.tscroll + maxh]):
            self.ui.put(x, y + i, l, A_WIN, w)
        if self.tscroll > 0:
            self.ui.put(x + w - 5, y, "(-)", A_ARROW)
        if self.tscroll < self.tmax:
            self.ui.put(x + w - 5, y + maxh - 1, "(+)", A_ARROW)
        self.trect = (x, y, w, maxh)

    def scroll_text(self, ev):
        if ev[0] == "key" and ev[1] in ("up", "down", "pgup", "pgdn") and getattr(self, "tmax", 0) > 0:
            d = {"up": -1, "down": 1, "pgup": -5, "pgdn": 5}[ev[1]]
            self.tscroll = max(0, min(self.tmax, self.tscroll + d))
            return True
        if ev[0] == "mouse" and ev[1] == "wheel":
            self.tscroll = max(0, min(getattr(self, "tmax", 0), self.tscroll - ev[2] * 3))
            return True
        return False


class MsgBox(Base):
    def __init__(self, ui, opts, text, h, w, kind):
        Base.__init__(self, ui, opts, text, h, w)
        self.kind = kind
        if kind == "yesno":
            self.btn = Buttons([(opts.get("yes-label", "Si" if ui.ascii else "S\u00ec"), 0), (opts.get("no-label", "No"), 1)])
            if opts.get("defaultno"):
                self.btn.sel = 1
        else:
            self.btn = Buttons([(opts.get("ok-label", "OK"), 0)])

    def need(self, w):
        n = len(wrap(self.text, w - 4))
        return n + 2 if self.kind == "infobox" else n + 4

    def draw(self):
        x, y, w, h = self.geom(min_h=3 if self.kind == "infobox" else 6)
        ui = self.ui
        ui.window(x, y, w, h, self.title)
        if self.kind == "infobox":
            self.draw_text(x + 2, y + 1, w - 4, h - 2)
            return
        self.draw_text(x + 2, y + 1, w - 4, h - 4)
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2)
        if self.deadline is not None:
            ui.put(x + w - 8, y + h - 1, " %3ds " % max(0, int(self.deadline - time.time() + 0.99)), A_TITLE)

    def handle(self, ev):
        if self.scroll_text(ev):
            return None
        if ev[0] == "key":
            k = ev[1]
            if k == "enter" or k == " ":
                raise Quit(self.btn.labels[self.btn.sel][1])
            if k == "esc":
                raise Quit(255)
            if k in ("left", "btab"):
                self.btn.sel = (self.btn.sel - 1) % len(self.btn.labels)
            elif k in ("right", "tab"):
                self.btn.sel = (self.btn.sel + 1) % len(self.btn.labels)
            elif len(k) == 1:
                i = self.btn.hotkey(k)
                if i >= 0:
                    raise Quit(self.btn.labels[i][1])
        elif ev[0] == "mouse" and ev[1] in ("down", "dbl") and ev[2] == 1:
            i = self.btn.hit(ev[3], ev[4])
            if i >= 0:
                self.btn.sel = i
                raise Quit(self.btn.labels[i][1])
        elif ev[0] == "mouse" and ev[1] == "down" and ev[2] == 3:
            raise Quit(255)
        return None


class ListBox(Base):
    """--menu and --checklist"""

    def __init__(self, ui, opts, text, h, w, lh, items, check):
        Base.__init__(self, ui, opts, text, h, w)
        self.items = items              # [tag, label, on]
        self.check = check
        self.req_lh = lh
        self.sel = 0
        self.top = 0
        self.focus = 0                  # 0 = list, 1 = buttons
        self.clicked = -1               # item chosen by a previous click (a 2nd click confirms it)
        di = opts.get("default-item")
        if di is not None:
            for i, it in enumerate(items):
                if it[0] == di:
                    self.sel = i
        self.btn = Buttons([(opts.get("ok-label", "OK"), 0), (opts.get("cancel-label", "Annulla"), 1)])

    def need(self, w):
        lh = min(len(self.items), self.req_lh if self.req_lh > 0 else len(self.items))
        return len(wrap(self.text, w - 4)) + max(1, lh) + 6

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom(min_h=8)
        ui.window(x, y, w, h, self.title)
        tl = wrap(self.text, w - 4)
        avail = h - 4 - 2                # minus buttons area and list border
        lh = min(len(self.items), self.req_lh if self.req_lh > 0 else len(self.items))
        th = len(tl)
        if th + lh > avail:
            th = max(1, min(th, avail - max(3, min(lh, avail - 1))))
            lh = max(1, avail - th)
        lh = max(1, min(lh, avail - 1)) if avail > 1 else 1
        self.draw_text(x + 2, y + 1, w - 4, th)
        lw = w - 4
        ly = y + 1 + th
        ui.box(x + 2, ly, lw, lh + 2, A_BORDER2, A_BORDER)
        tagw = max([len(it[0]) for it in self.items] + [1])
        if self.check:
            tagw = 0
        self.lh = lh
        self.sel = max(0, min(self.sel, len(self.items) - 1))
        if self.sel < self.top:
            self.top = self.sel
        if self.sel >= self.top + lh:
            self.top = self.sel - lh + 1
        self.rows = []
        for i in range(lh):
            n = self.top + i
            if n >= len(self.items):
                break
            tag, label, on = self.items[n]
            cur = (n == self.sel)
            ya = ly + 1 + i
            ia = A_ITEM_ON if cur and self.focus == 0 else A_ITEM
            ui.fill(x + 3, ya, lw - 2, 1, A_ITEM)
            if self.check:
                mark = "[X]" if on else "[ ]"
                ui.put(x + 4, ya, mark, A_TAG_ON if cur and self.focus == 0 else A_TAG)
                ui.put(x + 8, ya, " " + label + " ", ia, lw - 8)
            else:
                ui.put(x + 4, ya, tag.ljust(tagw), A_TAG_ON if cur and self.focus == 0 else A_TAG)
                ui.put(x + 4 + tagw + 1, ya, " " + label + " ", ia, lw - tagw - 5)
            self.rows.append((ya, n))
        if self.top > 0:
            ui.put(x + lw - 4, ly, "(-)", A_ARROW)
        if self.top + lh < len(self.items):
            ui.put(x + lw - 4, ly + lh + 1, "(+)", A_ARROW)
        self.lrect = (x + 3, ly + 1, lw - 2, lh)
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2, focus=True)

    def result(self):
        if self.check:
            tags = [it[0] for it in self.items if it[2]]
            if self.o.get("separate-output"):
                return "".join(t + "\n" for t in tags)
            return " ".join('"%s"' % t for t in tags)
        return self.items[self.sel][0] if self.items else ""

    def finish(self, code):
        if code == 0:
            raise Quit(0, self.result())
        raise Quit(code)

    def handle(self, ev):
        n = len(self.items)
        if ev[0] == "key":
            k = ev[1]
            if k == "esc":
                raise Quit(255)
            if k == "enter":
                self.finish(self.btn.labels[self.btn.sel][1])
            if k in ("left", "right", "tab", "btab"):
                d = -1 if k in ("left", "btab") else 1
                self.btn.sel = (self.btn.sel + d) % len(self.btn.labels)
            elif k == "up":
                self.sel = max(0, self.sel - 1)
            elif k == "down":
                self.sel = min(n - 1, self.sel + 1)
            elif k == "pgup":
                self.sel = max(0, self.sel - max(1, self.lh - 1))
            elif k == "pgdn":
                self.sel = min(n - 1, self.sel + max(1, self.lh - 1))
            elif k == "home":
                self.sel = 0
            elif k == "end":
                self.sel = n - 1
            elif k == " " and self.check and n:
                self.items[self.sel][2] = not self.items[self.sel][2]
            elif len(k) == 1 and n:
                # like dialog: a key selects the next item whose tag starts with it
                kk = k.lower()
                order = list(range(self.sel + 1, n)) + list(range(0, self.sel + 1))
                key_of = (lambda it: it[1][:1]) if self.check else (lambda it: it[0][:1])
                for i in order:
                    if key_of(self.items[i]).lower() == kk:
                        self.sel = i
                        self.focus = 0
                        break
                else:
                    i = self.btn.hotkey(k)
                    if i >= 0:
                        self.finish(self.btn.labels[i][1])
            return None
        if ev[0] == "mouse":
            kind, b, mx, my = ev[1], ev[2], ev[3], ev[4]
            if kind == "wheel":
                self.sel = max(0, min(n - 1, self.sel - b))
                return None
            if kind in ("down", "dbl") and b == 3:
                raise Quit(255)
            if kind not in ("down", "dbl") or b != 1:
                return None
            i = self.btn.hit(mx, my)
            if i >= 0:
                self.btn.sel = i
                self.finish(self.btn.labels[i][1])
            lx, ly, lw, lh = self.lrect
            if lx <= mx < lx + lw:
                for ya, idx in self.rows:
                    if ya == my:
                        self.focus = 0
                        if self.check:
                            self.sel = idx
                            self.items[idx][2] = not self.items[idx][2]
                        elif kind == "dbl" or idx == self.clicked:
                            self.sel = idx
                            self.finish(0)
                        else:
                            self.sel = idx
                            self.clicked = idx
                        return None
                if my == ly - 1 and self.top > 0:
                    self.sel = max(0, self.top - 1)
                elif my == ly + lh:
                    self.sel = min(n - 1, self.top + lh)
        return None


class TextBox(Base):
    def __init__(self, ui, opts, path, h, w):
        try:
            with open(path, "rb") as f:
                data = f.read(4 * 1024 * 1024)
            txt = data.decode("utf-8", "replace")
        except OSError as e:
            txt = "Impossibile leggere %s: %s" % (path, e.strerror)
        txt = txt.replace("\r\n", "\n").expandtabs(8)
        Base.__init__(self, ui, opts, "", h, w)
        self.lines = txt.split("\n")
        if self.lines and self.lines[-1] == "":
            self.lines.pop()
        self.top = 0
        self.left = 0
        self.btn = Buttons([(opts.get("exit-label", "Esci"), 0)])

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom(min_h=8)
        ui.window(x, y, w, h, self.title)
        vh = h - 4
        self.vh = vh
        self.tmax = max(0, len(self.lines) - vh)
        self.top = max(0, min(self.top, self.tmax))
        for i, l in enumerate(self.lines[self.top:self.top + vh]):
            ui.put(x + 2, y + 1 + i, l[self.left:self.left + w - 4], A_WIN)
        pct = 100 if self.tmax == 0 else self.top * 100 // self.tmax
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        ui.put(x + w - 8, y + h - 3, " %3d%% " % pct, A_TITLE)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2)

    def handle(self, ev):
        if ev[0] == "key":
            k = ev[1]
            d = {"up": -1, "down": 1, "pgup": -(self.vh - 1), "pgdn": self.vh - 1, " ": self.vh - 1}.get(k)
            if d is not None:
                self.top += d
            elif k == "home" or k == "g":
                self.top = 0
            elif k == "end" or k == "G":
                self.top = self.tmax
            elif k == "left":
                self.left = max(0, self.left - 8)
            elif k == "right":
                self.left += 8
            elif k in ("enter", "esc", "e", "E", "q"):
                raise Quit(0)
        elif ev[0] == "mouse":
            if ev[1] == "wheel":
                self.top -= ev[2] * 3
            elif ev[1] in ("down", "dbl") and ev[2] == 1 and self.btn.hit(ev[3], ev[4]) >= 0:
                raise Quit(0)
            elif ev[1] == "down" and ev[2] == 3:
                raise Quit(0)
        return None


class Gauge(Base):
    def __init__(self, ui, opts, text, h, w, pct):
        Base.__init__(self, ui, opts, text, h, w)
        self.pct = pct
        self.inbuf = b""
        self.block = None
        os.set_blocking(0, False)

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom(min_h=7)
        ui.window(x, y, w, h, self.title)
        self.draw_text(x + 2, y + 1, w - 4, h - 4)
        bw = w - 8
        bx, by = x + 4, y + h - 2
        ui.box(bx - 1, by - 1, bw + 2, 3, A_BORDER2, A_BORDER) if h >= 7 else None
        fill = bw * self.pct // 100
        lab = "%d%%" % self.pct
        bar = lab.center(bw)
        for i, ch in enumerate(bar):
            ui.put(bx + i, by, ch, A_BAR if i < fill else A_WIN)

    def run(self):
        ui = self.ui
        eof = False
        while not eof:
            ui.resized()
            ui.clear_buf()
            self.draw()
            ui.flush()
            r, _, _ = select.select([0], [], [], 0.2)
            if r:
                try:
                    d = os.read(0, 65536)
                except BlockingIOError:
                    d = b""
                except OSError:
                    d = b""
                    eof = True
                if r and not d:
                    eof = True
                self.inbuf += d
                self.parse()
            ui.events(0)          # keeps the mouse cursor moving
        raise Quit(0)

    def parse(self):
        while b"\n" in self.inbuf:
            line, self.inbuf = self.inbuf.split(b"\n", 1)
            line = line.decode("utf-8", "replace")
            if self.block is not None:
                if line == "XXX":
                    if self.block:
                        try:
                            self.pct = max(0, min(100, int(self.block[0])))
                        except ValueError:
                            pass
                        self.text = "\n".join(self.block[1:])
                    self.block = None
                else:
                    self.block.append(line)
            elif line == "XXX":
                self.block = []
            else:
                try:
                    self.pct = max(0, min(100, int(line.strip())))
                except ValueError:
                    pass


class Form(Base):
    """--mixedform: label ly lx item iy ix flen ilen itype (bit 0 = hidden, bit 1 = read only)"""

    def __init__(self, ui, opts, text, h, w, fh, fields):
        Base.__init__(self, ui, opts, text, h, w)
        self.fields = fields
        self.cur = 0
        self.focus = 0
        for f in fields:
            f["pos"] = len(f["val"])
        labels = [(opts.get("ok-label", "OK"), 0)]
        if opts.get("extra-button"):
            labels.append((opts.get("extra-label", "Extra"), 3))
        labels.append((opts.get("cancel-label", "Annulla"), 1))
        self.btn = Buttons(labels)
        self.editable = [i for i, f in enumerate(fields) if not f["type"] & 2]
        if self.editable:
            self.cur = self.editable[0]

    def need(self, w):
        maxfy = max([f["ly"] for f in self.fields] + [f["iy"] for f in self.fields] + [1])
        return len(wrap(self.text, w - 4)) + maxfy + 5

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom(min_h=8)
        ui.window(x, y, w, h, self.title)
        maxfy = max([f["ly"] for f in self.fields] + [f["iy"] for f in self.fields] + [1])
        th = max(1, h - 5 - maxfy)
        self.draw_text(x + 2, y + 1, w - 4, th)
        fy0 = y + 1 + th
        self.frects = []
        for i, f in enumerate(self.fields):
            ui.put(x + 1 + f["lx"], fy0 + f["ly"] - 1, f["label"], A_WIN)
            fx, fyy = x + 1 + f["ix"], fy0 + f["iy"] - 1
            fl = max(1, min(f["flen"], w - 2 - f["ix"]))
            on = (i == self.cur and self.focus == 0)
            a = A_FIELD if on else A_FIELD_OFF
            v = f["val"]
            shown = ("*" * len(v)) if f["type"] & 1 else v
            if f["type"] & 1 and not self.o.get("insecure"):
                shown = ""
            off = max(0, f["pos"] - fl + 1) if on else 0
            ui.put(fx, fyy, shown[off:off + fl].ljust(fl), a)
            if on:
                cx = fx + min(len(shown), f["pos"]) - off
                if f["type"] & 1 and not self.o.get("insecure"):
                    cx = fx
                if cx < fx + fl:
                    ch = ui.buf[fyy][cx][0] if 0 <= cx < ui.cols and 0 <= fyy < ui.rows else " "
                    ui.put(cx, fyy, ch, A_TCUR)
                    ui.caret = (cx, fyy)
            self.frects.append((fx, fyy, fl, i))
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2, focus=self.focus == 1)

    def result(self):
        return "".join(f["val"] + "\n" for f in self.fields)

    def press(self, code):
        if code == 0 or code == 3:
            raise Quit(code, self.result())
        raise Quit(code)

    def handle(self, ev):
        f = self.fields[self.cur] if self.fields else None
        if ev[0] == "key":
            k = ev[1]
            if k == "esc":
                raise Quit(255)
            if k == "enter":
                self.press(self.btn.labels[self.btn.sel][1] if self.focus == 1 else 0)
            if k == "tab":
                if self.focus == 0:
                    self.focus = 1
                    self.btn.sel = 0
                elif self.btn.sel < len(self.btn.labels) - 1:
                    self.btn.sel += 1
                else:
                    self.focus = 0
                return None
            if k == "btab":
                self.focus = 1 - self.focus
                return None
            if self.focus == 1:
                if k in ("left", "right"):
                    d = -1 if k == "left" else 1
                    self.btn.sel = (self.btn.sel + d) % len(self.btn.labels)
                elif k in ("up", "down"):
                    self.focus = 0
                return None
            if f is None:
                return None
            if k in ("up", "down"):
                if self.editable:
                    i = self.editable.index(self.cur) if self.cur in self.editable else 0
                    i = (i + (1 if k == "down" else -1)) % len(self.editable)
                    self.cur = self.editable[i]
            elif k == "left":
                f["pos"] = max(0, f["pos"] - 1)
            elif k == "right":
                f["pos"] = min(len(f["val"]), f["pos"] + 1)
            elif k == "home":
                f["pos"] = 0
            elif k == "end":
                f["pos"] = len(f["val"])
            elif k == "bs":
                if f["pos"] > 0:
                    f["val"] = f["val"][:f["pos"] - 1] + f["val"][f["pos"]:]
                    f["pos"] -= 1
            elif k == "del":
                f["val"] = f["val"][:f["pos"]] + f["val"][f["pos"] + 1:]
            elif k == "ctrl-u":
                f["val"] = ""
                f["pos"] = 0
            elif len(k) == 1 and not f["type"] & 2 and len(f["val"]) < f["ilen"]:
                f["val"] = f["val"][:f["pos"]] + k + f["val"][f["pos"]:]
                f["pos"] += 1
            return None
        if ev[0] == "mouse" and ev[1] in ("down", "dbl"):
            if ev[2] == 3:
                raise Quit(255)
            if ev[2] != 1:
                return None
            mx, my = ev[3], ev[4]
            i = self.btn.hit(mx, my)
            if i >= 0:
                self.btn.sel = i
                self.press(self.btn.labels[i][1])
            for fx, fyy, fl, idx in self.frects:
                if my == fyy and fx <= mx < fx + fl and idx in self.editable:
                    self.cur = idx
                    self.focus = 0
                    ff = self.fields[idx]
                    ff["pos"] = min(len(ff["val"]), mx - fx)
        return None


# ----------------------------------------------------------------------------
WIDGETS = ("--msgbox", "--yesno", "--infobox", "--textbox", "--gauge", "--menu", "--checklist", "--mixedform")
FLAG_OPTS = ("defaultno", "insecure", "separate-output", "extra-button", "no-collapse", "cr-wrap", "clear", "stdout")
VAL_OPTS = ("title", "backtitle", "yes-label", "no-label", "ok-label", "cancel-label", "extra-label",
            "exit-label", "timeout", "default-item", "colors")


def to_int(s, d=0):
    try:
        return int(s)
    except (TypeError, ValueError):
        return d


def parse(argv):
    opts = {}
    i = 0
    widget = None
    while i < len(argv):
        a = argv[i]
        if a in WIDGETS:
            widget = a[2:]
            i += 1
            break
        if a.startswith("--") and a[2:] in FLAG_OPTS:
            opts[a[2:]] = True
            i += 1
        elif a.startswith("--") and a[2:] in VAL_OPTS and i + 1 < len(argv):
            opts[a[2:]] = argv[i + 1]
            i += 2
        else:
            i += 1          # unknown option: ignored
    return opts, widget, argv[i:]


def build(ui, opts, widget, a):
    if widget in ("msgbox", "yesno", "infobox"):
        return MsgBox(ui, opts, a[0] if a else "", to_int(a[1:2] and a[1]), to_int(a[2:3] and a[2]), widget)
    if widget == "textbox":
        return TextBox(ui, opts, a[0] if a else "", to_int(a[1:2] and a[1]), to_int(a[2:3] and a[2]))
    if widget == "gauge":
        return Gauge(ui, opts, a[0] if a else "", to_int(a[1:2] and a[1]), to_int(a[2:3] and a[2]),
                     max(0, min(100, to_int(a[3] if len(a) > 3 else 0))))
    if widget == "menu":
        items = [[a[i], a[i + 1], False] for i in range(4, len(a) - 1, 2)]
        return ListBox(ui, opts, a[0], to_int(a[1]), to_int(a[2]), to_int(a[3]), items, False)
    if widget == "checklist":
        items = [[a[i], a[i + 1], a[i + 2].lower() in ("on", "1", "yes")] for i in range(4, len(a) - 2, 3)]
        return ListBox(ui, opts, a[0], to_int(a[1]), to_int(a[2]), to_int(a[3]), items, True)
    if widget == "mixedform":
        fields = []
        for i in range(4, len(a) - 8, 9):
            fields.append({"label": a[i], "ly": to_int(a[i + 1]), "lx": to_int(a[i + 2]), "val": a[i + 3],
                           "iy": to_int(a[i + 4]), "ix": to_int(a[i + 5]), "flen": to_int(a[i + 6]),
                           "ilen": to_int(a[i + 7]) or 128, "type": to_int(a[i + 8])})
        return Form(ui, opts, a[0], to_int(a[1]), to_int(a[2]), to_int(a[3]), fields)
    return None


def main(argv):
    if argv[:1] == ["--filemanager"]:
        import msfm
        return msfm.main(argv[1:])
    if argv[:1] == ["--edit"] and len(argv) == 2:
        import msed
        return msed.main(argv[1:])
    opts, widget, args = parse(argv)
    if widget is None:
        return 99
    ui = UI()
    code, out = 255, ""

    def on_term(sig, frm):
        raise Quit(255)
    signal.signal(signal.SIGTERM, on_term)
    signal.signal(signal.SIGHUP, on_term)
    try:
        w = build(ui, opts, widget, args)
        if w is None:
            code = 99
        elif widget == "infobox":
            ui.clear_buf()
            w.draw()
            ui.flush()
            code = 0
        else:
            w.run()
    except Quit as q:
        code, out = q.code, q.out
    finally:
        ui.close(clear=(widget != "infobox" and opts.get("clear", False)))
    if out:
        sys.stderr.write(out)
        sys.stderr.flush()
    return code


def entry():
    """called by the script; an internal error never reaches stderr (that is the result channel)"""
    try:
        code = main(sys.argv[1:])
    except Exception:
        import traceback
        log = os.environ.get("MS_UI_LOG", "")
        if log:
            try:
                with open(log, "a") as f:
                    f.write("msui: internal error\n" + traceback.format_exc())
            except OSError:
                pass
        code = 99
    sys.exit(code)


if __name__ == "__main__":
    entry()
PYUIEOF
read -r -d '' MS_PY_FM <<'PYFMEOF'
# msfm: "Gestione risorse" - two panel file manager for MiSTer.
# Left panel: micro SD, right panel: one USB device at a time (any panel can
# switch device). Copy / cut / paste / delete / rename / new folder, text
# viewer and editor, USB format. Every copy, move, delete and format is
# confirmed with OK first. Mouse (msui) and keyboard.
import os

import time
import stat
import errno
import hashlib

import msui
from msui import Quit, MsgBox, ListBox, Form, TextBox, Buttons, wrap

A_PANEL = (7, 4, False)
A_PANEL_HDR = (3, 4, True)
A_PANEL_DIR = (7, 4, True)
A_PANEL_SEL = (0, 6, False)
A_PANEL_SEL_OFF = (0, 7, False)
A_MARK = (3, 4, True)
A_STATUS = (0, 6, False)
A_KEYS = (0, 6, False)
A_TOP = (0, 7, False)
A_TOP_HI = (4, 7, True)

CHUNK = 1024 * 1024
TMP_PREFIX = ".msfm_tmp_"
FAT_MAX = 4 * 1024 * 1024 * 1024 - 1
# MiSTer system files on the SD: deleting / moving them needs a second confirmation
SYSTEM_NAMES = {"linux", "mister", "menu.rbf", "mister.ini", "boot.rbf", "scripts", "config", "saves"}

ERRS = {
    errno.ENOSPC: "spazio esaurito sulla destinazione",
    errno.EACCES: "permesso negato",
    errno.EPERM: "operazione non permessa",
    errno.EROFS: "disco in sola lettura",
    errno.EIO: "errore di lettura/scrittura (disco rovinato o staccato?)",
    errno.ENOENT: "file o cartella non trovato",
    errno.EEXIST: "esiste gia'",
    errno.ENAMETOOLONG: "nome troppo lungo",
    errno.EINVAL: "nome non valido per questo disco (caratteri come : * ? \" < > | non sono ammessi su FAT/exFAT)",
    errno.ENOTEMPTY: "cartella non vuota",
    errno.EXDEV: "dischi diversi",
    errno.EBUSY: "in uso",
    errno.EFBIG: "file troppo grande per questo disco (FAT32: massimo 4 GB per file)",
}


def errtext(e):
    if isinstance(e, OSError):
        return ERRS.get(e.errno, e.strerror or str(e))
    return str(e)


def human(n):
    n = float(n)
    for u in ("B", "K", "M", "G", "T"):
        if n < 1024 or u == "T":
            if u == "B":
                return "%d B" % n
            return ("%.1f %s" if n < 10 else "%.0f %s") % (n, u)
        n /= 1024.0
    return "?"


def env_path(name, default):
    return os.environ.get(name, default)


# ----------------------------------------------------------------------------
# devices
def read_mounts():
    res = []
    try:
        with open(env_path("MS_MOUNTS_FILE", "/proc/mounts")) as f:
            for line in f:
                p = line.split()
                if len(p) >= 3:
                    res.append((p[0], p[1].replace("\\040", " "), p[2]))
    except OSError:
        pass
    return res


def devices():
    """-> [(label, root, source_device, fstype)] : SD first, then each USB mount (a disk mounted twice once)"""
    base = env_path("MS_BASE", "/media/fat")
    media = env_path("MS_MEDIA", "/media")
    mounts = read_mounts()
    fs_of = {}
    for src, mp, fs in mounts:
        fs_of.setdefault(mp, (src, fs))
    sd_src, sd_fs = fs_of.get(base, ("", ""))
    res = [("SD interna", base, sd_src, sd_fs)]
    seen = set()
    usb = []
    for src, mp, fs in mounts:
        if not mp.startswith(media + "/usb"):
            continue
        n = mp[len(media) + 4:]
        if not n.isdigit() or src in seen or not os.path.isdir(mp):
            continue
        seen.add(src)
        usb.append((int(n), "USB %s" % n, mp, src, fs))
    for _, label, mp, src, fs in sorted(usb):
        res.append((label, mp, src, fs))
    return res


def fs_type(path):
    """fstype of the mount holding path"""
    best, fs = "", ""
    rp = os.path.realpath(path)
    for _, mp, t in read_mounts():
        rmp = os.path.realpath(mp)
        if (rp == rmp or rp.startswith(rmp.rstrip("/") + "/")) and len(rmp) > len(best):
            best, fs = rmp, t
    return fs


def free_space(path):
    try:
        st = os.statvfs(path)
        return st.f_bavail * st.f_frsize
    except OSError:
        return -1


def is_text_file(path):
    """True for a text file (any extension or none): no NUL bytes, valid utf-8 or latin-1 text"""
    try:
        with open(path, "rb") as f:
            data = f.read(65536)
    except OSError:
        return False
    if b"\0" in data:
        return False
    bad = sum(1 for b in data if b < 32 and b not in (9, 10, 12, 13, 27))
    return bad == 0 or bad * 100 < len(data) // 100


# ----------------------------------------------------------------------------
class Entry:
    __slots__ = ("name", "isdir", "size", "mtime", "islink")

    def __init__(self, name, isdir, size, mtime, islink):
        self.name, self.isdir, self.size, self.mtime, self.islink = name, isdir, size, mtime, islink


class Panel:
    def __init__(self, root, label):
        self.set_root(root, label)

    def set_root(self, root, label):
        self.root = os.path.realpath(root)
        self.label = label
        self.cwd = self.root
        self.cur = 0
        self.top = 0
        self.marked = set()
        self.reload()

    def inside(self, p):
        rp = os.path.realpath(p)
        return rp == self.root or rp.startswith(self.root.rstrip("/") + "/")

    def reload(self, keep=None):
        ents = []
        err = ""
        try:
            names = os.listdir(self.cwd)
        except OSError as e:
            names = []
            err = errtext(e)
        for n in names:
            if n.startswith(TMP_PREFIX):
                continue
            p = os.path.join(self.cwd, n)
            try:
                lst = os.lstat(p)
            except OSError:
                continue
            islink = stat.S_ISLNK(lst.st_mode)
            isdir = stat.S_ISDIR(lst.st_mode)
            ents.append(Entry(n, isdir, 0 if isdir else lst.st_size, lst.st_mtime, islink))
        ents.sort(key=lambda e: (not e.isdir, e.name.lower()))
        if self.cwd != self.root:
            ents.insert(0, Entry("..", True, 0, 0, False))
        self.ents = ents
        self.err = err
        self.marked = set(n for n in self.marked if any(e.name == n for e in ents))
        if keep is not None:
            for i, e in enumerate(ents):
                if e.name == keep:
                    self.cur = i
        self.cur = max(0, min(self.cur, len(ents) - 1))

    def current(self):
        return self.ents[self.cur] if self.ents else None

    def chdir(self, path, keep=None):
        if not self.inside(path) or not os.path.isdir(path):
            return False
        try:
            os.listdir(path)
        except OSError:
            return False
        self.cwd = os.path.realpath(path)
        self.cur = 0
        self.top = 0
        self.marked = set()
        self.reload(keep)
        return True

    def up(self):
        if self.cwd == self.root:
            return
        old = os.path.basename(self.cwd)
        self.chdir(os.path.dirname(self.cwd), keep=old)

    def selection(self):
        """names of the marked entries, or of the entry under the cursor"""
        if self.marked:
            return [e.name for e in self.ents if e.name in self.marked]
        e = self.current()
        if e is None or e.name == "..":
            return []
        return [e.name]

    def shown_path(self):
        rel = os.path.relpath(self.cwd, self.root)
        return self.label + ":" + ("/" if rel == "." else "/" + rel)


# ----------------------------------------------------------------------------
class Stop(Exception):
    pass


class Progress:
    """progress window drawn over the file manager; Esc / Interrompi stops after the current file"""

    def __init__(self, fm, title):
        self.fm = fm
        self.title = title
        self.text = ""
        self.pct = 0
        self.stop = False
        self.last = 0
        self.btn = Buttons([("Interrompi", 1)])

    def update(self, pct, text, force=False):
        self.pct = max(0, min(100, int(pct)))
        self.text = text
        now = time.time()
        if not force and now - self.last < 0.15:
            self.poll()
            return
        self.last = now
        ui = self.fm.ui
        ui.resized()
        ui.clear_buf()
        w = min(76, ui.cols - 4)
        h = 9
        x = (ui.cols - w) // 2
        y = (ui.rows - h) // 2
        ui.window(x, y, w, h, self.title)
        for i, l in enumerate(wrap(self.text, w - 4)[:3]):
            ui.put(x + 2, y + 1 + i, l, msui.A_WIN, w - 4)
        bw = w - 8
        fill = bw * self.pct // 100
        bar = ("%d%%" % self.pct).center(bw)
        for i, ch in enumerate(bar):
            ui.put(x + 4 + i, y + 5, ch, msui.A_BAR if i < fill else msui.A_WIN)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2)
        ui.flush()
        self.poll()

    def poll(self):
        for ev in self.fm.ui.events(0):
            if ev[0] == "key" and ev[1] in ("esc", "enter"):
                self.stop = True
            elif ev[0] == "mouse" and ev[1] in ("down", "dbl") and ev[2] == 1 and self.btn.hit(ev[3], ev[4]) >= 0:
                self.stop = True
        if self.stop:
            raise Stop()


class FileManager:
    KEYS = [("1", "Aiuto"), ("2", "Disco"), ("3", "Vedi"), ("4", "Modif."), ("5", "Copia"),
            ("6", "Sposta"), ("7", "Crea"), ("8", "Elimina"), ("9", "Menu"), ("10", "Esci")]

    def __init__(self, ui):
        self.ui = ui
        os.chdir("/")                    # never keep a USB device busy
        devs = devices()
        sd = devs[0]
        right = devs[1] if len(devs) > 1 else devs[0]
        self.left = Panel(sd[1], sd[0])
        self.right = Panel(right[1], right[0])
        self.active = 0 if len(devs) > 1 else 0
        self.clip = None                 # ("copy"|"cut", [abs paths])
        self.msg = "" if len(devs) > 1 else "Nessuna chiavetta USB: a destra c'e' la SD. F2 = scegli disco."
        self.keyrects = []
        self.prects = []

    # ---- helpers
    def panels(self):
        return (self.left, self.right)

    def act(self):
        return self.panels()[self.active]

    def other(self):
        return self.panels()[1 - self.active]

    def modal(self, w):
        self.ui.bg = self.draw
        try:
            w.run()
            return 0, ""
        except Quit as q:
            return q.code, q.out
        finally:
            self.ui.bg = None

    def ask(self, title, text, defaultno=True, yes="OK", no="Annulla"):
        o = {"title": title, "yes-label": yes, "no-label": no}
        if defaultno:
            o["defaultno"] = True
        return self.modal(MsgBox(self.ui, o, text, 22, 74, "yesno"))[0] == 0

    def info(self, title, text):
        self.modal(MsgBox(self.ui, {"title": title}, text, 22, 74, "msgbox"))

    def menu(self, title, text, items, default=None):
        o = {"title": title}
        if default is not None:
            o["default-item"] = default
        rc, out = self.modal(ListBox(self.ui, o, text, 22, 70, 14, [[t, l, False] for t, l in items], False))
        return out if rc == 0 else None

    def input(self, title, text, label, value, maxlen=255):
        f = [{"label": label, "ly": 1, "lx": 1, "val": value, "iy": 1, "ix": len(label) + 2,
              "flen": 62 - len(label), "ilen": maxlen, "type": 0}]
        rc, out = self.modal(Form(self.ui, {"title": title}, text, 12, 72, 1, f))
        if rc != 0:
            return None
        return out[:-1] if out.endswith("\n") else out

    # ---- drawing
    def draw(self):
        ui = self.ui
        cols, rows = ui.cols, ui.rows
        ui.fill(0, 0, cols, rows, A_PANEL)
        ui.fill(0, 0, cols, 1, A_TOP)
        ui.put(1, 0, "Gestione risorse", A_TOP_HI)
        ui.put(19, 0, "tasto destro = menu   doppio clic = apri   Tab = pannello", A_TOP, cols - 20)
        pw = cols // 2
        ph = rows - 4
        self.prects = []
        for i, p in enumerate(self.panels()):
            self.draw_panel(p, i * pw, 1, pw if i == 0 else cols - pw, ph, i == self.active)
        # status line
        p = self.act()
        sel = [e for e in p.ents if e.name in p.marked]
        if sel:
            st = "Selezionati: %d (%s)" % (len(sel), human(sum(e.size for e in sel)))
        else:
            e = p.current()
            st = "" if e is None else ("%s  %s" % (e.name, "<CARTELLA>" if e.isdir else human(e.size)))
        fr = free_space(p.cwd)
        st += "   Libero: %s" % (human(fr) if fr >= 0 else "?")
        if self.clip:
            st += "   Appunti: %d da %s" % (len(self.clip[1]), "copiare" if self.clip[0] == "copy" else "spostare")
        ui.fill(0, rows - 3, cols, 1, A_STATUS)
        ui.put(1, rows - 3, st, A_STATUS, cols - 2)
        ui.fill(0, rows - 2, cols, 1, A_PANEL)
        if self.msg:
            ui.put(1, rows - 2, self.msg, (3, 4, True), cols - 2)
        # function keys (clickable)
        self.keyrects = msui.draw_keybar(ui, self.KEYS, rows - 1, A_KEYS)

    def draw_panel(self, p, x, y, w, h, active):
        ui = self.ui
        ui.fill(x, y, w, h, A_PANEL)
        ui.box(x, y, w, h, (7, 4, True), (7, 4, True))
        t = " " + p.shown_path() + " "
        if len(t) > w - 4:
            t = " ..." + t[-(w - 8):]
        ui.put(x + 2, y, t, A_PANEL_SEL if active else A_PANEL_HDR, w - 4)
        inner = w - 2
        sizew, datew = 7, 8
        namew = inner - sizew - datew - 3
        ui.put(x + 1, y + 1, " Nome".ljust(namew + 1) + "Dimens.".rjust(sizew) + "  Data".ljust(datew + 2), A_PANEL_HDR, inner)
        lh = h - 3
        p.lh = lh
        if p.cur < p.top:
            p.top = p.cur
        if p.cur >= p.top + lh:
            p.top = p.cur - lh + 1
        rows = []
        for i in range(lh):
            n = p.top + i
            yy = y + 2 + i
            if n >= len(p.ents):
                break
            e = p.ents[n]
            cur = (n == p.cur)
            if cur:
                a = A_PANEL_SEL if active else A_PANEL_SEL_OFF
            else:
                a = A_PANEL_DIR if e.isdir else A_PANEL
            mark = e.name in p.marked
            ui.fill(x + 1, yy, inner, 1, a)
            ui.put(x + 1, yy, "*" if mark else " ", (1, a[1], True) if cur else A_MARK)
            name = ("/" + e.name) if e.isdir and e.name != ".." else e.name
            if e.islink:
                name = "@" + name
            if len(name) > namew:
                name = name[:namew - 1] + "~"
            ui.put(x + 2, yy, name, (3, a[1], True) if mark and not cur else a, namew)
            if e.name == "..":
                sz = "<SU>"
            elif e.isdir:
                sz = "<DIR>"
            else:
                sz = human(e.size)
            ui.put(x + 2 + namew, yy, sz.rjust(sizew), a)
            if e.mtime:
                ui.put(x + 3 + namew + sizew, yy, time.strftime("%d/%m/%y", time.localtime(e.mtime)), a)
            rows.append((yy, n))
        if p.err:
            ui.put(x + 2, y + 2, "Errore: " + p.err, (1, 7, True), inner - 2)
        if p.top > 0:
            ui.put(x + w - 5, y + 1, "(-)", (2, 4, True))
        if p.top + lh < len(p.ents):
            ui.put(x + w - 5, y + h - 1, "(+)", (2, 4, True))
        self.prects.append((x, y, w, h, rows))

    # ---- main loop
    def run(self):
        ui = self.ui
        while True:
            ui.resized()
            ui.clear_buf()
            self.draw()
            ui.flush()
            for ev in ui.events(1.0):
                if self.handle(ev) == "quit":
                    return
            # devices plugged / unplugged: follow them
            self.check_devices()

    def check_devices(self):
        roots = [d[1] for d in devices()]
        for p in self.panels():
            if os.path.realpath(p.root) not in [os.path.realpath(r) for r in roots]:
                sd = devices()[0]
                p.set_root(sd[1], sd[0])
                self.msg = "Il disco del pannello e' stato scollegato: torno alla SD."
            elif not os.path.isdir(p.cwd):
                p.chdir(p.root)

    def handle(self, ev):
        p = self.act()
        if ev[0] == "key":
            self.msg = ""
            k = ev[1]
            n = len(p.ents)
            if k in ("f10", "esc"):
                return "quit"
            elif k == "tab":
                self.active = 1 - self.active
            elif k == "up":
                p.cur = max(0, p.cur - 1)
            elif k == "down":
                p.cur = min(n - 1, p.cur + 1)
            elif k == "pgup":
                p.cur = max(0, p.cur - max(1, p.lh - 1))
            elif k == "pgdn":
                p.cur = min(n - 1, p.cur + max(1, p.lh - 1))
            elif k == "home":
                p.cur = 0
            elif k == "end":
                p.cur = n - 1
            elif k == "left" and self.active == 1:
                self.active = 0
            elif k == "right" and self.active == 0:
                self.active = 1
            elif k == "enter":
                self.open_entry(p)
            elif k == "bs":
                p.up()
            elif k in (" ", "ins"):
                self.toggle_mark(p)
                p.cur = min(n - 1, p.cur + 1)
            elif k == "+":
                p.marked = set(e.name for e in p.ents if e.name != "..")
            elif k == "-":
                p.marked = set()
            elif k == "*":
                p.marked = set(e.name for e in p.ents if e.name != ".." and e.name not in p.marked)
            elif k in ("f1", "?"):
                self.help()
            elif k == "f2":
                self.choose_device()
            elif k == "f3":
                self.view()
            elif k == "f4":
                self.edit()
            elif k == "f5":
                self.transfer("copy", [os.path.join(p.cwd, s) for s in p.selection()], self.other().cwd)
            elif k == "f6":
                self.transfer("cut", [os.path.join(p.cwd, s) for s in p.selection()], self.other().cwd)
            elif k == "f7":
                self.mkdir()
            elif k in ("f8", "del"):
                self.delete()
            elif k == "f9":
                self.context_menu()
            elif k == "ctrl-r":
                for q in self.panels():
                    q.reload(q.current().name if q.current() else None)
            elif len(k) == 1 and k.isprintable():
                kk = k.lower()     # jump to the next name starting with that letter
                order = list(range(p.cur + 1, n)) + list(range(0, p.cur + 1))
                for i in order:
                    if p.ents[i].name.lower().startswith(kk):
                        p.cur = i
                        break
            return None
        if ev[0] == "mouse":
            kind, b, mx, my = ev[1], ev[2], ev[3], ev[4]
            if kind == "wheel":
                for i, (x, y, w, h, rows) in enumerate(self.prects):
                    if x <= mx < x + w:
                        q = self.panels()[i]
                        q.cur = max(0, min(len(q.ents) - 1, q.cur - b * 3))
                return None
            if kind not in ("down", "dbl"):
                return None
            self.msg = ""
            if my == self.ui.rows - 1 and b == 1:
                for x, kw, key in self.keyrects:
                    if x <= mx < x + kw:
                        return self.handle(("key", key))
                return None
            for i, (x, y, w, h, rows) in enumerate(self.prects):
                if not (x <= mx < x + w and y <= my < y + h):
                    continue
                self.active = i
                q = self.panels()[i]
                for yy, n in rows:
                    if yy == my:
                        if b == 1 and mx == x + 1 and q.ents[n].name != "..":
                            q.cur = n
                            self.toggle_mark(q)          # click on the mark column
                            return None
                        q.cur = n
                        if b == 1 and kind == "dbl":
                            self.open_entry(q)
                        elif b == 3:
                            self.context_menu()
                        return None
                if b == 3:
                    self.context_menu()
                elif my == y and b == 1:
                    self.choose_device()
                return None
        return None

    def toggle_mark(self, p):
        e = p.current()
        if e is None or e.name == "..":
            return
        if e.name in p.marked:
            p.marked.discard(e.name)
        else:
            p.marked.add(e.name)

    def open_entry(self, p):
        e = p.current()
        if e is None:
            return
        if e.name == "..":
            p.up()
        elif e.isdir and not e.islink:
            if not p.chdir(os.path.join(p.cwd, e.name)):
                self.msg = "Impossibile aprire la cartella."
        else:
            path = os.path.join(p.cwd, e.name)
            if e.islink:
                self.info("Collegamento", "%s e' un collegamento simbolico: non viene aperto." % e.name)
            elif is_text_file(path):
                self.edit()
            else:
                self.info("File", "%s\n\nDimensione: %s\nNon e' un file di testo (ROM, core, immagine...):\nnon si apre nell'editor per non rovinarlo." % (e.name, human(e.size)))

    def help(self):
        self.info("Gestione risorse: aiuto", (
            "MOUSE: clic = scegli, doppio clic = apri, tasto destro = menu\n"
            "(Copia, Taglia, Incolla, Elimina, Rinomina...), clic sulla colonna\n"
            "a sinistra del nome = seleziona, rotella = scorri (premerla non fa nulla),\n"
            "clic sul titolo del pannello = cambia disco.\n\n"
            "TASTIERA: frecce, Invio = apri, Backspace = cartella sopra,\n"
            "Tab = altro pannello, Spazio/Ins = seleziona, + tutto, - niente,\n"
            "* inverti, lettera = vai al nome.\n"
            "F2 disco  F3 vedi  F4 modifica testo  F5 copia nell'altro pannello\n"
            "F6 sposta nell'altro pannello  F7 nuova cartella  F8 elimina\n"
            "F9 menu  F10/Esc esci.\n\n"
            "Ogni copia, spostamento, cancellazione e formattazione chiede OK.\n"
            "Le copie vengono rilette e confrontate con l'originale; spostando\n"
            "su un altro disco l'originale si cancella solo a copia verificata."))

    # ---- device choice
    def choose_device(self):
        p = self.act()
        items = []
        devs = devices()
        for i, (label, root, src, fs) in enumerate(devs):
            fr = free_space(root)
            items.append((str(i + 1), "%-10s %-14s %-6s libero %s" % (label, root, fs or "?", human(fr) if fr >= 0 else "?")))
        items.append(("F", "Formatta una chiavetta / disco USB..."))
        c = self.menu("Scegli il disco", "Disco da mostrare nel pannello %s:" % ("sinistro" if self.active == 0 else "destro"), items)
        if c is None:
            return
        if c == "F":
            self.format_menu()
            return
        d = devs[int(c) - 1]
        p.set_root(d[1], d[0])

    # ---- context menu
    def context_menu(self):
        p = self.act()
        e = p.current()
        sel = p.selection()
        items = []
        if sel:
            items += [("c", "Copia (%d)" % len(sel)), ("x", "Taglia (%d)" % len(sel))]
        if self.clip:
            items.append(("v", "Incolla qui (%d da %s)" % (len(self.clip[1]), "copiare" if self.clip[0] == "copy" else "spostare")))
        if sel:
            items.append(("5", "Copia nell'altro pannello (F5)"))
            items.append(("6", "Sposta nell'altro pannello (F6)"))
            items.append(("d", "Elimina (%d)" % len(sel)))
        if e is not None and e.name != "..":
            items.append(("r", "Rinomina"))
            if not e.isdir:
                items.append(("e", "Modifica come testo (F4)"))
                items.append(("w", "Vedi (F3)"))
        items += [("n", "Nuova cartella (F7)"), ("t", "Nuovo file di testo"),
                  ("a", "Seleziona tutto"), ("u", "Deseleziona tutto")]
        if self.clip:
            items.append(("z", "Svuota appunti"))
        items.append(("k", "Cambia disco (F2) / Formatta USB"))
        c = self.menu("Menu", p.shown_path(), items)
        if c is None:
            return
        paths = [os.path.join(p.cwd, s) for s in sel]
        if c == "c":
            self.clip = ("copy", paths)
            self.msg = "Copiati negli appunti: %d. Vai nella cartella di destinazione e scegli Incolla." % len(paths)
        elif c == "x":
            self.clip = ("cut", paths)
            self.msg = "Tagliati negli appunti: %d. Vai nella cartella di destinazione e scegli Incolla." % len(paths)
        elif c == "v":
            mode, src = self.clip
            if self.transfer(mode, src, p.cwd) and mode == "cut":
                self.clip = None
        elif c == "5":
            self.transfer("copy", paths, self.other().cwd)
        elif c == "6":
            self.transfer("cut", paths, self.other().cwd)
        elif c == "d":
            self.delete()
        elif c == "r":
            self.rename()
        elif c == "e":
            self.edit()
        elif c == "w":
            self.view()
        elif c == "n":
            self.mkdir()
        elif c == "t":
            self.new_text()
        elif c == "a":
            p.marked = set(x.name for x in p.ents if x.name != "..")
        elif c == "u":
            p.marked = set()
        elif c == "z":
            self.clip = None
        elif c == "k":
            self.choose_device()

    # ---- simple operations
    def valid_name(self, name):
        if not name or name in (".", "..") or "/" in name or "\0" in name:
            return False
        return len(name.encode("utf-8")) <= 255

    def mkdir(self):
        p = self.act()
        name = self.input("Nuova cartella", "Cartella dentro %s" % p.shown_path(), "Nome:", "")
        if name is None:
            return
        name = name.strip()
        if not self.valid_name(name):
            self.info("Nuova cartella", "Nome non valido.")
            return
        try:
            os.mkdir(os.path.join(p.cwd, name))
            os.sync()
            p.reload(name)
        except OSError as e:
            self.info("Nuova cartella", "Impossibile creare %s:\n%s" % (name, errtext(e)))

    def new_text(self):
        p = self.act()
        name = self.input("Nuovo file di testo", "File dentro %s (qualsiasi estensione, anche nessuna)" % p.shown_path(), "Nome:", "nuovo.txt")
        if name is None:
            return
        name = name.strip()
        if not self.valid_name(name):
            self.info("Nuovo file", "Nome non valido.")
            return
        path = os.path.join(p.cwd, name)
        if os.path.lexists(path):
            self.info("Nuovo file", "%s esiste gia'." % name)
            return
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
            os.close(fd)
            os.sync()
        except OSError as e:
            self.info("Nuovo file", "Impossibile creare %s:\n%s" % (name, errtext(e)))
            return
        p.reload(name)
        self.edit()

    def rename(self):
        p = self.act()
        e = p.current()
        if e is None or e.name == "..":
            return
        new = self.input("Rinomina", "Nuovo nome per %s" % e.name, "Nome:", e.name)
        if new is None or new == e.name:
            return
        new = new.strip()
        if not self.valid_name(new):
            self.info("Rinomina", "Nome non valido.")
            return
        dst = os.path.join(p.cwd, new)
        if os.path.lexists(dst) and new.lower() != e.name.lower():
            self.info("Rinomina", "%s esiste gia': scegli un altro nome." % new)
            return
        if not self.system_ok([os.path.join(p.cwd, e.name)], "rinominare"):
            return
        try:
            os.rename(os.path.join(p.cwd, e.name), dst)
            os.sync()
            p.reload(new)
        except OSError as ex:
            self.info("Rinomina", "Impossibile rinominare:\n%s" % errtext(ex))

    def view(self):
        p = self.act()
        e = p.current()
        if e is None or e.isdir:
            return
        path = os.path.join(p.cwd, e.name)
        if not is_text_file(path):
            self.info("Vedi", "%s non e' un file di testo." % e.name)
            return
        self.modal(TextBox(self.ui, {"title": e.name}, path, self.ui.rows - 2, self.ui.cols - 4))

    def edit(self):
        p = self.act()
        e = p.current()
        if e is None or e.isdir or e.name == "..":
            return
        path = os.path.join(p.cwd, e.name)
        if e.islink:
            self.info("Modifica", "%s e' un collegamento: non viene modificato." % e.name)
            return
        if not is_text_file(path):
            self.info("Modifica", "%s non e' un file di testo (ROM, core, immagine...):\nnon si apre nell'editor per non rovinarlo." % e.name)
            return
        if e.size > 2 * 1024 * 1024:
            self.info("Modifica", "%s e' troppo grande per l'editor (massimo 2 MB)." % e.name)
            return
        import msed
        self.ui.bg = None
        msed.Editor(self.ui, path).run()
        p.reload(e.name)

    # ---- system files on the SD
    def system_ok(self, paths, what):
        base = os.path.realpath(env_path("MS_BASE", "/media/fat"))
        sysf = [x for x in paths if os.path.dirname(os.path.realpath(x)) == base and os.path.basename(x).lower() in SYSTEM_NAMES]
        if not sysf:
            return True
        return self.ask("ATTENZIONE: file di sistema",
                        "Stai per %s file di sistema della MiSTer:\n%s\n\nSenza questi file la MiSTer puo' non avviarsi o perdere le impostazioni.\nSei proprio sicuro?" % (what, "\n".join(os.path.basename(x) for x in sysf)))

    # ---- plan of a copy / move
    def scan(self, paths):
        """-> (files [(src, rel, size)], dirs [(src, rel)], links [src], total bytes)"""
        files, dirs, links = [], [], []
        total = 0
        for src in paths:
            base = os.path.dirname(src.rstrip("/"))
            try:
                st = os.lstat(src)
            except OSError:
                continue
            if stat.S_ISLNK(st.st_mode):
                links.append(src)
            elif stat.S_ISDIR(st.st_mode):
                dirs.append((src, os.path.relpath(src, base)))
                for dp, dn, fn in os.walk(src):
                    keep = []
                    for d in sorted(dn):
                        full = os.path.join(dp, d)
                        if os.path.islink(full):
                            links.append(full)
                        else:
                            keep.append(d)
                            dirs.append((full, os.path.relpath(full, base)))
                    dn[:] = keep
                    for f in sorted(fn):
                        full = os.path.join(dp, f)
                        try:
                            fst = os.lstat(full)
                        except OSError:
                            continue
                        if stat.S_ISLNK(fst.st_mode):
                            links.append(full)
                        elif stat.S_ISREG(fst.st_mode) and not f.startswith(TMP_PREFIX):
                            files.append((full, os.path.relpath(full, base), fst.st_size))
                            total += fst.st_size
            elif stat.S_ISREG(st.st_mode):
                files.append((src, os.path.basename(src), st.st_size))
                total += st.st_size
        return files, dirs, links, total

    def transfer(self, mode, paths, dest):
        """copy / move paths into dest, with every check. True when done (even partially)."""
        verb = "Copia" if mode == "copy" else "Sposta"
        paths = [x for x in paths if os.path.lexists(x)]
        if not paths:
            self.info(verb, "Niente da %s: seleziona prima uno o piu' file." % ("copiare" if mode == "copy" else "spostare"))
            return False
        dest = os.path.realpath(dest)
        for src in paths:
            rs = os.path.realpath(src)
            if os.path.isdir(rs) and (dest == rs or dest.startswith(rs + "/")):
                self.info(verb, "Non puoi mettere la cartella %s dentro se stessa." % os.path.basename(src))
                return False
        same_dir = all(os.path.realpath(os.path.dirname(x.rstrip("/"))) == dest for x in paths)
        if same_dir and mode == "cut":
            self.info(verb, "Origine e destinazione sono la stessa cartella: niente da spostare.")
            return False
        if mode == "cut" and not self.system_ok(paths, "spostare"):
            return False
        files, dirs, links, total = self.scan(paths)
        fr = free_space(dest)
        try:
            same_fs = all(os.stat(x).st_dev == os.stat(dest).st_dev for x in paths)
        except OSError:
            same_fs = False
        need = 0 if (mode == "cut" and same_fs) else total
        dfs = fs_type(dest)
        big = [f for f in files if f[2] > FAT_MAX] if dfs in ("vfat", "msdos", "fat") else []
        txt = "%s:\n  %d file, %d cartelle, %s\nda:  %s\na:   %s\n\nSpazio libero sulla destinazione: %s" % (
            "Copia" if mode == "copy" else "Spostamento", len(files), len(dirs), human(total),
            os.path.dirname(paths[0].rstrip("/")), dest, human(fr) if fr >= 0 else "?")
        if mode == "cut" and not same_fs:
            txt += "\nGli originali vengono cancellati solo dopo la copia verificata."
        if same_dir:
            txt += "\nStessa cartella: le copie avranno il nome \"... - copia\"."
        if links:
            txt += "\n%d collegamenti simbolici vengono saltati (FAT/exFAT non li supporta)." % len(links)
        if big:
            txt += "\nATTENZIONE: %d file piu' grandi di 4 GB non possono andare su FAT32: verranno saltati." % len(big)
        if fr >= 0 and need > fr:
            self.info(verb, txt + "\n\nSPAZIO INSUFFICIENTE: servono %s, liberi %s.\nOperazione annullata." % (human(need), human(fr)))
            return False
        if not self.ask(verb + ": conferma", txt + "\n\nProcedo?", defaultno=False):
            return False
        return self.do_transfer(mode, paths, dest, files, dirs, total, same_dir, same_fs, big)

    def unique_copy_name(self, dest, name):
        stem, ext = os.path.splitext(name)
        if name.startswith(".") and not ext:
            stem, ext = name, ""
        i = 1
        while True:
            cand = "%s - copia%s%s" % (stem, "" if i == 1 else " %d" % i, ext)
            if not os.path.lexists(os.path.join(dest, cand)):
                return cand
            i += 1

    def conflict(self, path, state):
        if state.get("all") is not None:
            return state["all"]
        o = {"title": "File gia' presente"}
        try:
            st = os.stat(path)
            det = "%s, %s" % (human(st.st_size), time.strftime("%d/%m/%Y %H:%M", time.localtime(st.st_mtime)))
        except OSError:
            det = ""
        w = MsgBox(self.ui, o, "Esiste gia':\n%s\n(%s)\n\nCosa faccio?" % (path, det), 14, 76, "msgbox")
        w.btn = Buttons([("Sostituisci", 10), ("Sost. tutti", 11), ("Salta", 12), ("Salta tutti", 13), ("Annulla", 255)])
        w.btn.sel = 2
        rc, _ = self.modal(w)
        if rc == 11:
            state["all"] = "replace"
            return "replace"
        if rc == 13:
            state["all"] = "skip"
            return "skip"
        return {10: "replace", 12: "skip"}.get(rc, "stop")

    def copy_file(self, src, dst, size, prog, done_before, total, label):
        """copy to a temporary name, fsync, re-read and compare MD5, then rename"""
        d = os.path.dirname(dst)
        tmp = os.path.join(d, TMP_PREFIX + os.path.basename(dst))
        h1 = hashlib.md5()
        done = 0
        try:
            with open(src, "rb") as fi, open(tmp, "wb") as fo:
                while True:
                    b = fi.read(CHUNK)
                    if not b:
                        break
                    fo.write(b)
                    h1.update(b)
                    done += len(b)
                    prog.update((done_before + done) * 100 // max(1, total), "%s\n%s (%s di %s)" % (label, os.path.basename(src), human(done), human(size)))
                fo.flush()
                os.fsync(fo.fileno())
            try:
                fdc = os.open(tmp, os.O_RDONLY)
                os.posix_fadvise(fdc, 0, 0, os.POSIX_FADV_DONTNEED)
                os.close(fdc)
            except (OSError, AttributeError):
                pass
            h2 = hashlib.md5()
            n = 0
            with open(tmp, "rb") as fr:
                while True:
                    b = fr.read(CHUNK)
                    if not b:
                        break
                    h2.update(b)
                    n += len(b)
                    prog.poll()
            if n != done or h1.digest() != h2.digest():
                raise OSError(errno.EIO, "la copia riletta non e' uguale all'originale")
            st = os.stat(src)
            try:
                os.utime(tmp, (st.st_atime, st.st_mtime))
            except OSError:
                pass
            os.replace(tmp, dst)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
        return done

    def do_transfer(self, mode, paths, dest, files, dirs, total, same_dir, same_fs, big):
        verb = "Copia" if mode == "copy" else "Spostamento"
        prog = Progress(self, verb + " in corso")
        ok = skipped = failed = 0
        errs = []
        state = {}
        done = 0
        moved_src = []
        rename_map = {}
        stopped = False
        bigset = set(f[0] for f in big)
        try:
            prog.update(0, "Preparazione...", force=True)
            # top level names (copies in the same folder get a new name)
            for src in paths:
                name = os.path.basename(src.rstrip("/"))
                rename_map[name] = self.unique_copy_name(dest, name) if same_dir else name

            def target(rel):
                parts = rel.split(os.sep)
                parts[0] = rename_map.get(parts[0], parts[0])
                return os.path.join(dest, *parts)

            if mode == "cut" and same_fs:
                # same disk: a rename moves everything at once, nothing is copied
                for i, src in enumerate(paths):
                    name = os.path.basename(src.rstrip("/"))
                    dst = os.path.join(dest, name)
                    prog.update(i * 100 // max(1, len(paths)), "Sposto %s" % name)
                    if os.path.lexists(dst):
                        what = self.conflict(dst, state)
                        if what == "stop":
                            stopped = True
                            break
                        if what == "skip" or os.path.isdir(dst) or os.path.isdir(src):
                            if what != "skip":
                                errs.append("%s: esiste gia' una cartella con questo nome, saltato" % name)
                            skipped += 1
                            continue
                    try:
                        os.replace(src, dst)
                        ok += 1
                    except OSError as e:
                        failed += 1
                        errs.append("%s: %s" % (name, errtext(e)))
                os.sync()
            else:
                for src, rel in dirs:
                    t = target(rel)
                    if not os.path.isdir(t):
                        try:
                            os.makedirs(t, exist_ok=True)
                        except OSError as e:
                            errs.append("%s: %s" % (rel, errtext(e)))
                for src, rel, size in files:
                    t = target(rel)
                    if src in bigset:
                        skipped += 1
                        errs.append("%s: piu' grande di 4 GB, non entra su FAT32" % rel)
                        done += size
                        continue
                    if os.path.lexists(t):
                        if os.path.realpath(t) == os.path.realpath(src):
                            skipped += 1
                            done += size
                            continue
                        what = self.conflict(t, state)
                        if what == "stop":
                            stopped = True
                            break
                        if what == "skip" or os.path.isdir(t):
                            skipped += 1
                            done += size
                            continue
                    if not os.path.isdir(os.path.dirname(t)):
                        failed += 1
                        errs.append("%s: cartella di destinazione mancante" % rel)
                        done += size
                        continue
                    try:
                        self.copy_file(src, t, size, prog, done, total, verb)
                        ok += 1
                        if mode == "cut":
                            moved_src.append(src)
                    except Stop:
                        raise
                    except OSError as e:
                        failed += 1
                        errs.append("%s: %s" % (rel, errtext(e)))
                    done += size
                os.sync()
                if mode == "cut" and not stopped:
                    # originals removed only now, after every copy was verified
                    for i, src in enumerate(moved_src):
                        prog.update(i * 100 // max(1, len(moved_src)), "Cancello gli originali verificati...")
                        try:
                            os.unlink(src)
                        except OSError as e:
                            errs.append("%s: copiato ma non cancellato: %s" % (src, errtext(e)))
                    for src, rel in sorted(dirs, key=lambda x: -len(x[0])):
                        try:
                            os.rmdir(src)
                        except OSError:
                            pass
                    os.sync()
        except Stop:
            stopped = True
            os.sync()
            if mode == "cut" and moved_src:
                # copies already verified: their originals are removed, the rest stays where it was
                for src in moved_src:
                    try:
                        os.unlink(src)
                    except OSError:
                        pass
                os.sync()
        for q in self.panels():
            q.reload(q.current().name if q.current() else None)
        res = "%s %s.\n\nRiusciti: %d   Saltati: %d   Errori: %d" % (
            verb, "INTERROTTO" if stopped else "finito", ok, skipped, failed)
        if errs:
            res += "\n\n" + "\n".join(errs[:30])
            if len(errs) > 30:
                res += "\n... altri %d" % (len(errs) - 30)
        self.info(verb, res)
        return ok > 0

    def delete(self):
        p = self.act()
        sel = p.selection()
        if not sel:
            return
        paths = [os.path.join(p.cwd, s) for s in sel]
        files, dirs, links, total = self.scan(paths)
        lst = "\n".join(sel[:8]) + ("\n... e altri %d" % (len(sel) - 8) if len(sel) > 8 else "")
        txt = "Elimino DEFINITIVAMENTE (non c'e' un cestino):\n%s\n\nIn tutto: %d file, %d cartelle, %s\nda: %s" % (
            lst, len(files) + len(links), len(dirs), human(total), p.shown_path())
        if not self.ask("Elimina: conferma", txt + "\n\nConfermi?", defaultno=True, yes="Elimina", no="Annulla"):
            return
        if not self.system_ok(paths, "eliminare"):
            return
        prog = Progress(self, "Eliminazione in corso")
        n = ok = 0
        errs = []
        allp = [f[0] for f in files] + links
        stopped = False
        try:
            for f in allp:
                n += 1
                prog.update(n * 100 // max(1, len(allp)), "Elimino %s" % os.path.basename(f))
                try:
                    os.unlink(f)
                    ok += 1
                except OSError as e:
                    errs.append("%s: %s" % (f, errtext(e)))
            for d, rel in sorted(dirs, key=lambda x: -len(x[0])):
                try:
                    os.rmdir(d)
                except OSError as e:
                    if os.path.isdir(d):
                        errs.append("%s: %s" % (rel, errtext(e)))
        except Stop:
            stopped = True
        os.sync()
        p.marked = set()
        p.reload()
        res = "Eliminazione %s.\nEliminati %d file." % ("INTERROTTA" if stopped else "finita", ok)
        if errs:
            res += "\n\nErrori:\n" + "\n".join(errs[:30])
        self.info("Elimina", res)

    # ---- format
    def format_menu(self):
        import msfmt
        msfmt.format_ui(self)
        for q in self.panels():
            if not os.path.isdir(q.root):
                sd = devices()[0]
                q.set_root(sd[1], sd[0])
            else:
                q.reload()


def main(argv):
    ui = msui.UI()
    try:
        FileManager(ui).run()
    except Quit:
        pass
    finally:
        ui.close(clear=True)
    return 0
PYFMEOF
read -r -d '' MS_PY_ED <<'PYEDEOF'
# msed: DOS style text editor for any text file (with or without extension).
# Never corrupts a file: every line keeps its own line ending (CR LF, LF or CR),
# the encoding (UTF-8 with or without BOM, or Latin-1) is kept, an unchanged
# line is written back byte for byte. Saving writes a temporary file, syncs it,
# reads it back and compares it, keeps the original as <name>.bak (first save)
# and only then replaces the file.
import os

import msui
from msui import Quit, MsgBox, Form, Buttons

A_ED = (7, 4, False)
A_ED_TOP = (0, 7, False)
A_ED_TOPHI = (4, 7, True)
A_ED_STATUS = (0, 6, False)
A_ED_KEYS = (0, 6, False)
A_ED_CUR = (0, 7, False)     # text caret: black on white (the mouse cursor is orange)
A_ED_CTRL = (3, 4, True)
A_ED_FOUND = (0, 2, False)
TMP_PREFIX = ".msfm_tmp_"
TAB = 8


class Editor:
    KEYS = [("1", "Aiuto"), ("2", "Salva"), ("3", "Cerca"), ("4", "Succ."), ("5", "VaiRiga"),
            ("8", "CancRiga"), ("10", "Esci")]

    def __init__(self, ui, path):
        self.ui = ui
        self.path = path
        self.load()
        self.cy = self.cx = 0
        self.top = self.left = 0
        self.modified = False
        self.overwrite = False
        self.backup_done = False
        self.msg = ""
        self.find = ""
        self.found = None
        self.keyrects = []

    # ---- file
    def load(self):
        with open(self.path, "rb") as f:
            data = f.read()
        self.orig = data
        self.bom = data.startswith(b"\xef\xbb\xbf")
        if self.bom:
            data = data[3:]
        try:
            txt = data.decode("utf-8")
            self.enc = "utf-8"
        except UnicodeDecodeError:
            txt = data.decode("latin-1")
            self.enc = "latin-1"
        lines = []
        i = 0
        n = len(txt)
        crlf = lf = cr = 0
        while i < n:
            j = i
            while j < n and txt[j] not in "\r\n":
                j += 1
            if j >= n:
                lines.append([txt[i:], ""])
                break
            if txt[j] == "\r" and j + 1 < n and txt[j + 1] == "\n":
                lines.append([txt[i:j], "\r\n"])
                crlf += 1
                i = j + 2
            elif txt[j] == "\r":
                lines.append([txt[i:j], "\r"])
                cr += 1
                i = j + 1
            else:
                lines.append([txt[i:j], "\n"])
                lf += 1
                i = j + 1
        if not lines or lines[-1][1] != "":
            lines.append(["", ""])          # the (empty) text after the last line ending
        self.lines = lines
        if crlf >= lf and crlf >= cr and crlf > 0:
            self.eol = "\r\n"
        elif cr > lf:
            self.eol = "\r"
        else:
            self.eol = "\n"
        self.mixed = sum(1 for x in (crlf, lf, cr) if x) > 1

    def encoded(self):
        txt = "".join(t + e for t, e in self.lines)
        b = txt.encode(self.enc, "strict")
        if self.bom:
            b = b"\xef\xbb\xbf" + b
        return b

    def save(self):
        try:
            data = self.encoded()
        except UnicodeEncodeError:
            self.info("Salva", "Il file e' in Latin-1 e contiene caratteri che Latin-1 non puo' scrivere.\nToglili e riprova: il file non e' stato toccato.")
            return False
        d = os.path.dirname(self.path) or "."
        tmp = os.path.join(d, TMP_PREFIX + os.path.basename(self.path))
        try:
            if not self.backup_done and self.orig is not None:
                bak = self.path + ".bak"
                with open(bak + ".tmp", "wb") as f:
                    f.write(self.orig)
                    f.flush()
                    os.fsync(f.fileno())
                os.replace(bak + ".tmp", bak)
                self.backup_done = True
            with open(tmp, "wb") as f:
                f.write(data)
                f.flush()
                os.fsync(f.fileno())
            try:
                fd = os.open(tmp, os.O_RDONLY)
                os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
                os.close(fd)
            except (OSError, AttributeError):
                pass
            with open(tmp, "rb") as f:
                back = f.read()
            if back != data:
                raise OSError(5, "il file riletto non e' uguale a quello scritto")
            try:
                os.chmod(tmp, os.stat(self.path).st_mode & 0o7777)
            except OSError:
                pass
            os.replace(tmp, self.path)
            os.sync()
        except OSError as e:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            self.info("Salva", "Salvataggio NON riuscito: %s\nIl file originale non e' stato toccato." % (e.strerror or e))
            return False
        self.orig = data
        self.modified = False
        self.msg = "Salvato (%d righe). Copia dell'originale: %s.bak" % (len(self.lines), os.path.basename(self.path))
        return True

    # ---- modal helpers
    def modal(self, w):
        self.ui.bg = self.draw
        try:
            w.run()
            return 0, ""
        except Quit as q:
            return q.code, q.out
        finally:
            self.ui.bg = None

    def info(self, title, text):
        self.modal(MsgBox(self.ui, {"title": title}, text, 20, 74, "msgbox"))

    def ask_field(self, title, label, value):
        f = [{"label": label, "ly": 1, "lx": 1, "val": value, "iy": 1, "ix": len(label) + 2,
              "flen": 50, "ilen": 200, "type": 0}]
        rc, out = self.modal(Form(self.ui, {"title": title}, "", 8, 70, 1, f))
        if rc != 0:
            return None
        return out[:-1] if out.endswith("\n") else out

    # ---- display helpers
    def dcol(self, text, cx):
        """display column of character index cx"""
        c = 0
        for ch in text[:cx]:
            c = (c // TAB + 1) * TAB if ch == "\t" else c + 1
        return c

    def cidx(self, text, col):
        """character index at display column col"""
        c = 0
        for i, ch in enumerate(text):
            nc = (c // TAB + 1) * TAB if ch == "\t" else c + 1
            if nc > col:
                return i
            c = nc
        return len(text)

    def draw(self):
        ui = self.ui
        cols, rows = ui.cols, ui.rows
        ui.fill(0, 0, cols, rows, A_ED)
        ui.fill(0, 0, cols, 1, A_ED_TOP)
        title = " Editor: " + self.path
        ui.put(0, 0, title[:cols - 2], A_ED_TOPHI)
        eh = rows - 3
        self.eh = eh
        self.cy = max(0, min(self.cy, len(self.lines) - 1))
        self.cx = max(0, min(self.cx, len(self.lines[self.cy][0])))
        if self.cy < self.top:
            self.top = self.cy
        if self.cy >= self.top + eh:
            self.top = self.cy - eh + 1
        dc = self.dcol(self.lines[self.cy][0], self.cx)
        if dc < self.left:
            self.left = max(0, dc - 10)
        if dc >= self.left + cols - 1:
            self.left = dc - cols + 11
        for i in range(eh):
            n = self.top + i
            if n >= len(self.lines):
                break
            t = self.lines[n][0]
            col = 0
            for ci, ch in enumerate(t):
                w = (col // TAB + 1) * TAB - col if ch == "\t" else 1
                for k in range(w):
                    sx = col + k - self.left
                    if 0 <= sx < cols:
                        if ch == "\t":
                            ui.put(sx, 1 + i, " ", A_ED)
                        elif ch < " " or ch == "\x7f":
                            ui.put(sx, 1 + i, "\u00b7" if not ui.ascii else ".", A_ED_CTRL)
                        else:
                            a = A_ED
                            if self.found and self.found[0] == n and self.found[1] <= ci < self.found[1] + len(self.find):
                                a = A_ED_FOUND
                            ui.put(sx, 1 + i, ch, a)
                col += w
        # text cursor
        sx = dc - self.left
        sy = 1 + self.cy - self.top
        if 0 <= sx < cols and 0 <= sy < rows:
            ui.put(sx, sy, ui.buf[sy][sx][0], A_ED_CUR)
            ui.caret = (sx, sy)
        eolname = {"\r\n": "CR LF (Windows)", "\n": "LF (Linux)", "\r": "CR (Mac)"}[self.eol]
        if self.mixed:
            eolname += " misti"
        st = " Riga %d/%d  Col %d  %s  %s  %s%s" % (self.cy + 1, len(self.lines), dc + 1,
                                                  "SOV" if self.overwrite else "INS", eolname,
                                                  "UTF-8" if self.enc == "utf-8" else "Latin-1",
                                                  "  MODIFICATO" if self.modified else "")
        ui.fill(0, rows - 2, cols, 1, A_ED_STATUS)
        ui.put(0, rows - 2, st, A_ED_STATUS, cols)
        if self.msg:
            m = " " + self.msg + " "
            ui.put(max(0, cols - len(m) - 1), 0, m, A_ED_TOPHI, cols)
        self.keyrects = msui.draw_keybar(ui, self.KEYS, rows - 1, A_ED_KEYS)

    # ---- editing
    def line(self):
        return self.lines[self.cy][0]

    def set_line(self, t):
        self.lines[self.cy][0] = t
        self.modified = True

    def insert(self, ch):
        t = self.line()
        if self.overwrite and self.cx < len(t):
            t = t[:self.cx] + ch + t[self.cx + 1:]
        else:
            t = t[:self.cx] + ch + t[self.cx:]
        self.set_line(t)
        self.cx += 1

    def newline(self):
        t, e = self.lines[self.cy]
        self.lines[self.cy] = [t[:self.cx], e if e else self.eol]
        if e == "":
            # splitting the last line: the new last line has no line ending, like before
            self.lines.insert(self.cy + 1, [t[self.cx:], ""])
        else:
            self.lines[self.cy][1] = self.eol
            self.lines.insert(self.cy + 1, [t[self.cx:], e])
        self.cy += 1
        self.cx = 0
        self.modified = True

    def backspace(self):
        if self.cx > 0:
            t = self.line()
            self.set_line(t[:self.cx - 1] + t[self.cx:])
            self.cx -= 1
        elif self.cy > 0:
            prev = self.lines[self.cy - 1]
            self.cx = len(prev[0])
            prev[0] += self.lines[self.cy][0]
            prev[1] = self.lines[self.cy][1]
            del self.lines[self.cy]
            self.cy -= 1
            self.modified = True

    def delete(self):
        t = self.line()
        if self.cx < len(t):
            self.set_line(t[:self.cx] + t[self.cx + 1:])
        elif self.cy < len(self.lines) - 1:
            nxt = self.lines[self.cy + 1]
            self.lines[self.cy] = [t + nxt[0], nxt[1]]
            del self.lines[self.cy + 1]
            self.modified = True

    def delete_line(self):
        if self.cy == len(self.lines) - 1:
            self.lines[self.cy][0] = ""       # last line: emptied, the line endings stay as they are
        else:
            del self.lines[self.cy]
        self.cx = 0
        self.modified = True

    def search(self, again=False):
        if not again or not self.find:
            s = self.ask_field("Cerca", "Testo:", self.find)
            if not s:
                return
            self.find = s
        low = self.find.lower()
        n = len(self.lines)
        start_x = self.cx + (1 if again and self.found else 0)
        for k in range(n + 1):
            y = (self.cy + k) % n
            t = self.lines[y][0].lower()
            i = t.find(low, start_x if k == 0 else 0)
            if i >= 0:
                self.cy, self.cx = y, i
                self.found = (y, i)
                self.msg = ""
                return
        self.found = None
        self.msg = "\"%s\" non trovato" % self.find

    def goto(self):
        s = self.ask_field("Vai alla riga", "Riga:", "")
        if s and s.strip().isdigit():
            self.cy = max(0, min(len(self.lines) - 1, int(s) - 1))
            self.cx = 0

    def help(self):
        self.info("Editor: aiuto", (
            "Frecce, Home/Fine, PagSu/PagGiu': muovi   Invio: nuova riga\n"
            "Backspace / Canc: cancella   Tab: tabulazione   Ins: inserisci/sovrascrivi\n"
            "F2 o Ctrl-S: salva   F3 o Ctrl-F: cerca   F4: cerca ancora\n"
            "F5 o Ctrl-G: vai alla riga   F8 o Ctrl-Y: cancella la riga\n"
            "F10 o Esc: esci (se hai modificato chiede se salvare)\n\n"
            "Mouse: clic = sposta il cursore, rotella = scorri, clic sui tasti in basso.\n\n"
            "Il file mantiene i suoi a capo (Windows CR LF o Linux LF) e la sua\n"
            "codifica. Al primo salvataggio l'originale resta in <nome>.bak.\n"
            "Il salvataggio scrive un file temporaneo, lo rilegge e solo se e'\n"
            "identico sostituisce il file: un .ini non resta mai mezzo scritto."))

    def quit(self):
        if not self.modified:
            raise Quit(0)
        w = MsgBox(self.ui, {"title": "Esci dall'editor"}, "Il file e' stato modificato.\nVuoi salvare le modifiche?", 9, 60, "msgbox")
        w.btn = Buttons([("Salva", 10), ("Non salvare", 11), ("Annulla", 255)])
        rc, _ = self.modal(w)
        if rc == 10:
            if self.save():
                raise Quit(0)
        elif rc == 11:
            raise Quit(0)

    def handle(self, ev):
        if ev[0] == "key":
            k = ev[1]
            self.msg = ""
            if k not in ("f4",):
                self.found = None
            n = len(self.lines)
            if k in ("esc", "f10"):
                self.quit()
            elif k == "up":
                self.cx = self.cidx(self.lines[max(0, self.cy - 1)][0], self.dcol(self.line(), self.cx))
                self.cy = max(0, self.cy - 1)
            elif k == "down":
                self.cx = self.cidx(self.lines[min(n - 1, self.cy + 1)][0], self.dcol(self.line(), self.cx))
                self.cy = min(n - 1, self.cy + 1)
            elif k == "left":
                if self.cx > 0:
                    self.cx -= 1
                elif self.cy > 0:
                    self.cy -= 1
                    self.cx = len(self.line())
            elif k == "right":
                if self.cx < len(self.line()):
                    self.cx += 1
                elif self.cy < n - 1:
                    self.cy += 1
                    self.cx = 0
            elif k == "home":
                self.cx = 0
            elif k == "end":
                self.cx = len(self.line())
            elif k == "pgup":
                self.cy = max(0, self.cy - (self.eh - 1))
            elif k == "pgdn":
                self.cy = min(n - 1, self.cy + (self.eh - 1))
            elif k == "enter":
                self.newline()
            elif k == "bs":
                self.backspace()
            elif k == "del":
                self.delete()
            elif k == "tab":
                self.insert("\t")
            elif k == "ins":
                self.overwrite = not self.overwrite
            elif k in ("f2", "ctrl-s"):
                self.save()
            elif k in ("f3", "ctrl-f"):
                self.search()
            elif k == "f4":
                self.search(again=True)
            elif k in ("f5", "ctrl-g"):
                self.goto()
            elif k in ("f8", "ctrl-y"):
                self.delete_line()
            elif k in ("f1",):
                self.help()
            elif len(k) == 1 and k.isprintable():
                self.insert(k)
            return
        if ev[0] == "mouse":
            kind, b, mx, my = ev[1], ev[2], ev[3], ev[4]
            if kind == "wheel":
                self.top = max(0, min(len(self.lines) - 1, self.top - b * 3))
                self.cy = max(self.top, min(self.cy, self.top + self.eh - 1))
                return
            if kind not in ("down", "dbl"):
                return
            if b == 3:
                self.quit()
                return
            if my == self.ui.rows - 1:
                for x, kw, key in self.keyrects:
                    if x <= mx < x + kw:
                        self.handle(("key", key))
                return
            if 1 <= my < 1 + self.eh:
                y = self.top + my - 1
                if y < len(self.lines):
                    self.cy = y
                    self.cx = self.cidx(self.lines[y][0], mx + self.left)

    def run(self):
        ui = self.ui
        try:
            while True:
                ui.resized()
                ui.clear_buf()
                self.draw()
                ui.flush()
                for ev in ui.events(1.0):
                    self.handle(ev)
        except Quit:
            return


def main(argv):
    import msfm
    if not os.path.isfile(argv[0]) or not msfm.is_text_file(argv[0]):
        print("Non e' un file di testo: non lo apro per non rovinarlo (%s)." % argv[0])
        return 1
    if os.path.getsize(argv[0]) > 2 * 1024 * 1024:
        print("File troppo grande per l'editor (massimo 2 MB).")
        return 1
    ui = msui.UI()
    try:
        Editor(ui, argv[0]).run()
    finally:
        ui.close(clear=True)
    return 0
PYEDEOF
read -r -d '' MS_PY_FMT <<'PYFMTEOF'
# msfmt: format a USB disk (FAT16, FAT32, exFAT, Linux ext4).
# Only USB disks (/sys/block/sdX behind a USB controller), never the micro SD
# or a disk holding /media/fat or /. Two confirmations: OK on a warning with
# "No" preselected, then typing the disk name. One MBR partition, then mkfs.
import os
import re
import time
import subprocess
from msui import wrap
import msui

FS = {
    "fat32": ("FAT32", "c", "vfat"),
    "exfat": ("exFAT", "7", "exfat"),
    "fat16": ("FAT16", "e", "vfat"),
    "ext4": ("Linux ext4", "83", "ext4"),
}
GIB = 1024 ** 3


def sys_block():
    return os.environ.get("MS_SYS_BLOCK", "/sys/block")


def dev_dir():
    return os.environ.get("MS_DEV_DIR", "/dev")


def rd(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default


def log(msg):
    p = os.environ.get("MS_UI_LOG", "")
    if p:
        try:
            with open(p, "a") as f:
                f.write(time.strftime("%Y-%m-%d %H:%M:%S") + " format: " + msg + "\n")
        except OSError:
            pass


def mounts_of(disk):
    """[(source, mountpoint, fstype)] for the disk and its partitions"""
    import msfm
    d = dev_dir() + "/" + disk
    res = []
    for src, mp, fs in msfm.read_mounts():
        if src == d or (src.startswith(d) and src[len(d):].isdigit()):
            res.append((src, mp, fs))
    return res


def usb_disks():
    """-> [dict(name, size, model, mounts, reason)] ; reason != "" = not allowed"""
    res = []
    base = os.path.realpath(os.environ.get("MS_BASE", "/media/fat"))
    try:
        names = sorted(os.listdir(sys_block()))
    except OSError:
        names = []
    for n in names:
        if not re.match(r"^sd[a-z]{1,2}$", n):
            continue
        real = os.path.realpath(os.path.join(sys_block(), n))
        if "/usb" not in real:
            continue
        size = int(rd(os.path.join(sys_block(), n, "size"), "0") or 0) * 512
        model = (rd(os.path.join(sys_block(), n, "device", "vendor")) + " " +
                 rd(os.path.join(sys_block(), n, "device", "model"))).strip() or "disco USB"
        mts = mounts_of(n)
        reason = ""
        for _, mp, _ in mts:
            if os.path.realpath(mp) in (base, "/") or mp in ("/", base):
                reason = "contiene la SD di sistema"
        if size <= 0:
            reason = reason or "nessun supporto inserito"
        res.append({"name": n, "size": size, "model": model, "mounts": mts, "reason": reason})
    return res


def run(args, stdin_data=None, timeout=1800):
    log("run: " + " ".join(args))
    try:
        p = subprocess.run(args, input=stdin_data, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=timeout, universal_newlines=True)
    except (OSError, subprocess.TimeoutExpired) as e:
        log("  failed: %s" % e)
        return 127, str(e)
    if p.stdout:
        log("  " + p.stdout.strip().replace("\n", "\n  "))
    log("  rc=%d" % p.returncode)
    return p.returncode, p.stdout or ""


class FormatError(Exception):
    pass


class Steps:
    """progress window without "stop": a format must never be left half done"""

    def __init__(self, fm, title, total):
        self.fm = fm
        self.title = title
        self.total = total
        self.n = 0

    def step(self, text):
        self.n += 1
        ui = self.fm.ui
        ui.resized()
        ui.clear_buf()
        w = min(76, ui.cols - 4)
        h = 9
        x = (ui.cols - w) // 2
        y = (ui.rows - h) // 2
        ui.window(x, y, w, h, self.title)
        for i, l in enumerate(wrap("Passo %d di %d: %s\nNon scollegare il disco e non spegnere la MiSTer." % (self.n, self.total, text), w - 4)[:4]):
            ui.put(x + 2, y + 1 + i, l, msui.A_WIN, w - 4)
        bw = w - 8
        pct = self.n * 100 // self.total
        fill = bw * pct // 100
        for i, ch in enumerate(("%d%%" % pct).center(bw)):
            ui.put(x + 4 + i, y + 6, ch, msui.A_BAR if i < fill else msui.A_WIN)
        ui.flush()
        ui.events(0)


def mkfs_args(kind, label, part):
    if kind == "fat32":
        return ["mkfs.vfat", "-F", "32", "-n", label, part]
    if kind == "fat16":
        return ["mkfs.vfat", "-F", "16", "-n", label, part]
    if kind == "exfat":
        # exfatprogs: -L label ; old exfat-utils: -n label
        _, out = run(["mkfs.exfat", "--help"], timeout=20)
        opt = "-L" if ("-L" in out or "volume-label" in out) else "-n"
        return ["mkfs.exfat", opt, label, part]
    return ["mkfs.ext4", "-F", "-L", label, part]


def valid_label(kind, label):
    if kind in ("fat32", "fat16"):
        return re.match(r"^[A-Z0-9_-]{1,11}$", label) is not None
    if kind == "exfat":
        return re.match(r"^[A-Za-z0-9_-]{1,11}$", label) is not None
    return re.match(r"^[A-Za-z0-9_-]{1,16}$", label) is not None


def wipe(path, nbytes):
    fd = os.open(path, os.O_WRONLY)
    try:
        z = b"\0" * (1024 * 1024)
        left = nbytes
        while left > 0:
            n = os.write(fd, z[:min(left, len(z))])
            left -= n
        os.fsync(fd)
    finally:
        os.close(fd)


def free_mountpoint(prefer):
    import msfm
    media = os.environ.get("MS_MEDIA", "/media")
    used = set(mp for _, mp, _ in msfm.read_mounts())
    for mp in prefer:
        if mp not in used:
            return mp
    for i in range(8):
        mp = "%s/usb%d" % (media, i)
        if mp not in used:
            return mp
    return media + "/usb7"


def do_format(fm, disk, kind, label):
    name = disk["name"]
    dev = dev_dir() + "/" + name
    part = dev + "1"
    old_mps = [mp for _, mp, _ in disk["mounts"]]
    st = Steps(fm, "Formattazione di %s (%s)" % (name, FS[kind][0]), 7)
    log("start %s %s label=%s size=%d mounts=%s" % (name, kind, label, disk["size"], old_mps))
    # 1. unmount every partition (also a disk mounted twice)
    st.step("smonto il disco")
    os.sync()
    for src, mp, _ in sorted(mounts_of(name), key=lambda m: -len(m[1])):
        rc, out = run(["umount", mp], timeout=60)
        if rc != 0:
            raise FormatError("Non riesco a smontare %s (in uso?): %s\nNessun dato e' stato toccato." % (mp, out.strip()[:200]))
    if mounts_of(name):
        raise FormatError("Il disco risulta ancora montato.\nNessun dato e' stato toccato.")
    # 2. clear the old partition table / file system signatures
    st.step("cancello la vecchia tabella delle partizioni")
    try:
        wipe(dev, 1024 * 1024)
    except OSError as e:
        raise FormatError("Scrittura sul disco non riuscita: %s" % (e.strerror or e))
    # 3. one primary partition over the whole disk (MBR)
    st.step("creo la partizione (%s)" % FS[kind][0])
    rc, out = run(["sfdisk", dev], stdin_data="label: dos\nstart=2048, type=%s\n" % FS[kind][1], timeout=120)
    if rc != 0:
        raise FormatError("Creazione della partizione non riuscita:\n%s" % out.strip()[-400:])
    # 4. wait for the partition device; the system may auto-mount it: unmount again
    st.step("attendo la nuova partizione")
    end = time.time() + 15
    while time.time() < end and not os.path.exists(part):
        time.sleep(0.3)
    if not os.path.exists(part):
        run(["blockdev", "--rereadpt", dev], timeout=30)
        end = time.time() + 10
        while time.time() < end and not os.path.exists(part):
            time.sleep(0.3)
    if not os.path.exists(part):
        raise FormatError("La partizione %s non e' comparsa.\nScollega e ricollega il disco, poi riprova." % part)
    time.sleep(1.5)
    for src, mp, _ in mounts_of(name):
        run(["umount", mp], timeout=60)
    if mounts_of(name):
        raise FormatError("La nuova partizione e' stata montata dal sistema e non si smonta.\nScollega e ricollega il disco, poi riprova.")
    try:
        wipe(part, 4 * 1024 * 1024)
    except OSError as e:
        raise FormatError("Scrittura sulla partizione non riuscita: %s" % (e.strerror or e))
    # 5. file system
    st.step("creo il file system %s (puo' richiedere qualche minuto)" % FS[kind][0])
    rc, out = run(mkfs_args(kind, label, part), stdin_data="", timeout=3600)
    if rc != 0:
        raise FormatError("Formattazione non riuscita:\n%s" % out.strip()[-400:])
    os.sync()
    # 6. mount it again where it was (or the first free /media/usbN), unless the
    #    system already did it (never mount the same disk twice)
    st.step("rimonto il disco")
    time.sleep(2)
    already = mounts_of(name)
    if already:
        log("done %s, mounted by the system at %s" % (name, already[0][1]))
        st.step("fatto")
        return already[0][1]
    mp = free_mountpoint(old_mps)
    if not os.path.isdir(mp):
        try:
            os.makedirs(mp)
        except OSError:
            pass
    rc, out = run(["mount", "-t", FS[kind][2], part, mp], timeout=60)
    mounted = rc == 0 and any(m == mp for _, m, _ in mounts_of(name))
    # 7. done
    st.step("fatto")
    log("done %s mounted=%s at %s" % (name, mounted, mp))
    return mp if mounted else ""


def format_ui(fm):
    disks = usb_disks()
    ok = [d for d in disks if not d["reason"]]
    if not disks:
        fm.info("Formatta", "Nessun disco USB collegato.\n(La micro SD interna non si puo' formattare da qui.)")
        return
    items = []
    for i, d in enumerate(disks):
        mts = ", ".join(os.path.basename(mp) for _, mp, _ in d["mounts"]) or "non montato"
        items.append((str(i + 1), "%-4s %-22s %7s  %s" % (d["name"], d["model"][:22], fmt_size(d["size"]),
                                                         ("NON FORMATTABILE: " + d["reason"]) if d["reason"] else mts)))
    c = fm.menu("Formatta un disco USB", "Scegli il disco da formattare. TUTTI i suoi dati verranno cancellati.", items)
    if c is None:
        return
    disk = disks[int(c) - 1]
    if disk["reason"]:
        fm.info("Formatta", "%s non si puo' formattare: %s." % (disk["name"], disk["reason"]))
        return
    if not ok:
        return
    fitems = [("fat32", "FAT32  - consigliato: va ovunque (file fino a 4 GB)"),
              ("exfat", "exFAT  - file anche piu' grandi di 4 GB, va su Windows e Mac")]
    if disk["size"] <= 2 * GIB:
        fitems.append(("fat16", "FAT16  - vecchio formato, solo dischi fino a 2 GB"))
    fitems.append(("ext4", "Linux ext4 - solo MiSTer / Linux (Windows non lo legge)"))
    kind = fm.menu("Formatta %s" % disk["name"], "Formato per %s (%s, %s):" % (disk["name"], disk["model"], fmt_size(disk["size"])), fitems, default="fat32")
    if kind is None:
        return
    label = fm.input("Nome del disco", "Nome (etichetta) del disco: lettere, numeri, _ e -, al massimo %d caratteri." % (16 if kind == "ext4" else 11),
                     "Nome:", "MISTER", maxlen=16)
    if label is None:
        return
    label = label.strip()
    if kind in ("fat32", "fat16"):
        label = label.upper()
    if not valid_label(kind, label):
        fm.info("Formatta", "Nome non valido: usa solo lettere, numeri, _ e -, al massimo %d caratteri." % (16 if kind == "ext4" else 11))
        return
    warn = ""
    for _, mp, _ in disk["mounts"]:
        if os.path.isdir(os.path.join(mp, "games", "mame")) or os.path.isdir(os.path.join(mp, "mame")):
            warn = "\nATTENZIONE: su questo disco ci sono le ROM MAME (games/mame)!"
    used = ""
    for _, mp, _ in disk["mounts"]:
        try:
            s = os.statvfs(mp)
            used = "\nOra contiene %s di dati." % fmt_size((s.f_blocks - s.f_bfree) * s.f_frsize)
        except OSError:
            pass
        break
    txt = ("Stai per FORMATTARE:\n\n  %s  %s  %s\n  montato in: %s\n\nformato: %s   nome: %s\n%s%s\n\n"
           "TUTTI I DATI DEL DISCO VERRANNO CANCELLATI per sempre.\nVuoi continuare?") % (
        disk["name"], disk["model"], fmt_size(disk["size"]),
        ", ".join(mp for _, mp, _ in disk["mounts"]) or "non montato", FS[kind][0], label, used, warn)
    if not fm.ask("ATTENZIONE: formattazione", txt, defaultno=True, yes="Continua", no="Annulla"):
        return
    typed = fm.input("Conferma finale", "Per confermare scrivi il nome del disco: %s\n(qualsiasi altra cosa annulla)" % disk["name"], "Disco:", "", maxlen=8)
    if typed is None or typed.strip() != disk["name"]:
        fm.info("Formatta", "Formattazione annullata: non e' stato toccato niente.")
        return
    # the disk must be the same one (not swapped meanwhile)
    again = [d for d in usb_disks() if d["name"] == disk["name"]]
    if not again or again[0]["size"] != disk["size"] or again[0]["reason"]:
        fm.info("Formatta", "Il disco e' cambiato nel frattempo: formattazione annullata.")
        return
    try:
        mp = do_format(fm, again[0], kind, label)
    except FormatError as e:
        log("error: %s" % e)
        fm.info("Formattazione NON riuscita", str(e))
        return
    if mp:
        fm.info("Formattazione riuscita", "%s formattato in %s (nome %s) e montato in %s." % (disk["name"], FS[kind][0], label, mp))
    else:
        fm.info("Formattazione riuscita", "%s formattato in %s (nome %s).\nNon sono riuscito a rimontarlo: scollegalo e ricollegalo." % (disk["name"], FS[kind][0], label))


def fmt_size(n):
    if n >= GIB:
        return "%.1f GB" % (n / 1e9)
    return "%d MB" % (n // 1000000)
PYFMTEOF

# ----- windows with USB mouse (msui engine) --------------------------
# Every "dialog" call of the script goes to the msui engine (python, same
# options and exit codes as dialog) unless interface=dialog in the settings,
# MS_UI=dialog in the environment or the engine failed (exit 99: then the
# real dialog is used for the rest of the run).
ms_ui_engine_on() {
   [ "${MS_UI:-$MS_CFG_UI}" != dialog ] || return 1
   [ ! -e "$MS_WORK/.ui_failed.$$" ] || return 1
   return 0
}

ms_ui_prepare() {  # engine files in MS_WORK/ui (written only when they changed) -> MS_UI_PY
   local d="$MS_WORK/ui" f v changed=0
   MS_UI_PY=$(ms_python); [ -n "$MS_UI_PY" ] || return 1
   [ -n "${MS_PY_UI:-}" ] || return 1
   mkdir -p "$d" 2>/dev/null || return 1
   for f in msui msfm msed msfmt; do
      case "$f" in
         msui) v="$MS_PY_UI" ;; msfm) v="$MS_PY_FM" ;; msed) v="$MS_PY_ED" ;; *) v="$MS_PY_FMT" ;;
      esac
      [ -n "$v" ] || return 1
      # stderr is the result channel of dialog(): nothing here may write to it
      # (printf gets "Broken pipe" when cmp stops at the first difference)
      { printf '%s\n' "$v" | cmp -s - "$d/$f.py"; } 2>/dev/null && continue
      if ! { printf '%s\n' "$v" > "$d/$f.py.tmp.$$" && mv -f -- "$d/$f.py.tmp.$$" "$d/$f.py"; } 2>/dev/null; then
         rm -f -- "$d/$f.py.tmp.$$" 2>/dev/null; return 1
      fi
      changed=1
   done
   [ "$changed" = 0 ] || rm -rf -- "$d/__pycache__" 2>/dev/null
   return 0
}

ms_ui_run() {  # msui arguments... (dialog compatible)
   local asc="${MS_UI_ASCII:-}"
   if [ -z "$asc" ]; then
      case "${MS_CFG_UI_BORDERS:-auto}" in ascii) asc=1 ;; lines) asc=0 ;; esac
   fi
   MS_UI_SCRIPT_PID=$$ MS_UI_LOCALE="${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" MS_UI_ASCII="$asc" MS_UI_LOG="$MS_LOG" MS_MOUSE_SPEED="${MS_CFG_MOUSE_SPEED:-3}" \
      "$MS_UI_PY" -I -c 'import sys; sys.path.insert(0, sys.argv.pop(1)); import msui; msui.entry()' "$MS_WORK/ui" "$@"
}

dialog() {
   local rc
   if ms_ui_engine_on && ms_ui_prepare 2>/dev/null; then
      ms_ui_run "$@"; rc=$?
      [ "$rc" -ne 99 ] && return "$rc"
      : > "$MS_WORK/.ui_failed.$$" 2>/dev/null
      ms_log "msui window engine failed: using dialog for the rest of this run"
   fi
   type -P dialog >/dev/null 2>&1 || return 255   # the real program, not this function
   command dialog "$@"
}

# ----- "Gestione risorse": file manager, text editor, USB format ---------------
ms_menu_files() {
   local rc
   if ! ms_ui_prepare; then
      ms_ui_msg "$MS_TITLE" "Gestione risorse non disponibile: serve python3 (c'e' sempre sulla MiSTer)."
      return 1
   fi
   ms_log "file manager opened"
   ms_ui_run --filemanager; rc=$?
   clear 2>/dev/null
   if [ "$rc" -eq 99 ]; then
      ms_ui_msg "$MS_TITLE" "Gestione risorse: errore interno (dettagli nel registro tecnico)."
      return 1
   fi
   return 0
}

ms_edit_file() {  # file : DOS style editor on one file
   [ -f "$1" ] || { echo "File non trovato: $1"; return 1; }
   ms_ui_prepare || { echo "Editor non disponibile: serve python3."; return 1; }
   ms_ui_run --edit "$1"
}

# =============================================================================
#  User interface (dialog when available, plain text otherwise)
# =============================================================================
MS_TITLE="Insert-Coin - ROM MAME"

ms_have_dialog() {
   [ -z "$MS_NO_DIALOG" ] || return 1
   command -v dialog >/dev/null 2>&1 && return 0
   ms_ui_engine_on && ms_ui_prepare     # no dialog installed: the mouse windows are enough
}

ms_ui_msg() {
   if ms_have_dialog; then dialog --title "$1" --msgbox "$2" 20 74
   else echo; echo "== $1 =="; echo -e "$2"; read -r -p "Premi INVIO per continuare..." _; fi
}

ms_ui_yesno() {
   if ms_have_dialog; then dialog --title "$1" --yesno "$2" 20 74
   else
      local a; echo; echo "== $1 =="; echo -e "$2"
      read -r -p "Confermi? [s/N] " a
      case "$a" in s|S|si|SI|y|Y) return 0 ;; *) return 1 ;; esac
   fi
}

ms_ui_text() {  # title file
   if ms_have_dialog; then
      expand -t 8 -- "$2" 2>/dev/null | fold -s -w 72 > "$MS_WORK/.view72" 2>/dev/null || cp -- "$2" "$MS_WORK/.view72"
      dialog --title "$1" --textbox "$MS_WORK/.view72" 22 76; rm -f -- "$MS_WORK/.view72"
   else echo; echo "== $1 =="; cat "$2"; read -r -p "Premi INVIO per continuare..." _; fi
}

ms_ui_menu() {  # title text tag item [tag item ...] -> chosen tag on stdout
   local title="$1" text="$2"; shift 2
   if ms_have_dialog; then
      local out rc
      # fd 3 is the real terminal (opened in ms_main_menu): this function is
      # called inside $(...), so its own stdout is a pipe, not the screen
      out=$(dialog --title "$title" --menu "$text" 22 76 12 "$@" 2>&1 1>&3); rc=$?
      [ $rc -eq 0 ] || return 1
      echo "$out"; return 0
   fi
   local tags=() labels=() i a short=1 t
   echo >&2; echo "== $title ==" >&2; echo -e "$text" >&2
   while [ $# -ge 2 ]; do
      tags+=("$1"); labels+=("$2")
      case "$1" in ''|*[!0-9a-z]*|?????*) short=0 ;; esac
      shift 2
   done
   for (( i = 0; i < ${#tags[@]}; i++ )); do
      if [ "$short" = 1 ]; then t="${tags[i]}"; else t=$(( i + 1 )); fi
      echo "  $t) ${labels[i]}" >&2
   done
   read -r -p "Scelta (INVIO = annulla): " a
   [ -n "$a" ] || return 1
   if [ "$short" = 1 ]; then
      for t in "${tags[@]}"; do [ "$t" = "$a" ] && { echo "$t"; return 0; }; done
      return 1
   fi
   case "$a" in *[!0-9]*) return 1 ;; esac
   [ "$a" -ge 1 ] && [ "$a" -le "${#tags[@]}" ] || return 1
   echo "${tags[$((a - 1))]}"
}

ms_pause() { echo; read -r -p "Premi INVIO per tornare al menu..." _; }

ms_ui_yesno_no() {  # like ms_ui_yesno, but "No" is preselected
   if ms_have_dialog; then dialog --defaultno --title "$1" --yesno "$2" 20 74
   else ms_ui_yesno "$1" "$2"; fi
}

# Run a long job behind a progress window: message + bar 0..100%.
# The job's normal output is kept in MS_WORK/last_run.txt.
ms_run_gauge() {  # title command [args...] ; returns the command's status
   local title="$1" out="$MS_WORK/last_run.txt" rc
   shift
   mkdir -p "$MS_WORK"; : > "$out"
   if ms_have_dialog; then
      ( MS_GAUGE=1; "$@" 5>&1 >> "$out" 2>&1 ) | dialog --title "$title" --gauge "Avvio..." 10 76 0
      rc=${PIPESTATUS[0]}
   else
      clear 2>/dev/null
      echo "== $title =="
      "$@"; rc=$?
   fi
   return "$rc"
}

ms_show_output() {  # title : show the output of the last ms_run_gauge job
   local f="$MS_WORK/last_run.txt"
   ms_have_dialog || { ms_pause; return 0; }
   [ -s "$f" ] || return 0
   ms_strip_ansi "$f" | tail -n 400 > "$f.view"
   ms_ui_text "$1" "$f.view"
}

ms_onoff() { [ "$1" = 1 ] && echo "SI" || echo "NO"; }

ms_device_line() {  # path -> "micro SD  exfat  libero 12.3 GB ..."
   local p="$1" free fs extra=""
   free=$(ms_free_bytes "$p"); fs=$(ms_fstype "$p")
   if [ "$p" != "$MS_BASE" ] && [ "$(ms_usb_index "$p")" -gt "$MS_USB_MAX" ] 2>/dev/null; then
      extra=" [ignorato da MiSTer]"
   fi
   [ -d "$(ms_dest_dir "$p")" ] && extra="$extra [games/mame: $(ms_count_files "$(ms_dest_dir "$p")") file]"
   echo "$(ms_device_name "$p") ${fs:+($fs) }libero $(ms_human "${free:-0}")$extra"
}

ms_menu_device() {
   local args=() p choice old="$MS_CFG_TARGET" eff dest
   args+=("$MS_BASE" "$(ms_device_line "$MS_BASE") (predefinita)")
   while IFS= read -r p; do args+=("$p" "$(ms_device_line "$p")"); done < <(ms_list_usb)
   if [ ${#args[@]} -eq 2 ]; then
      ms_ui_msg "$MS_TITLE" "Nessuna periferica USB montata in $MS_MEDIA/usbN.\nE' disponibile solo la micro SD."
   fi
   choice=$(ms_ui_menu "Destinazione ROM MAME" "Attuale: $old\nLe ROM andranno in <periferica>/games/mame" "${args[@]}") || return 0
   if [ "$choice" != "$MS_BASE" ] && [ "$(ms_usb_index "$choice")" -gt "$MS_USB_MAX" ] 2>/dev/null; then
      ms_ui_msg "$MS_TITLE" "MiSTer legge le ROM solo da usb0..usb$MS_USB_MAX.\n$choice non puo' essere usato."
      return 0
   fi
   MS_CFG_TARGET="$choice"
   dest=$(ms_dest_dir)
   if ! ms_prepare_dest; then
      MS_CFG_TARGET="$old"
      ms_ui_msg "$MS_TITLE" "Destinazione non utilizzabile:\n$MS_LAST_MSG"
      return 0
   fi
   if ! ms_config_save; then
      MS_CFG_TARGET="$old"
      ms_ui_msg "$MS_TITLE" "Errore nel salvataggio di $MS_INI"
      return 0
   fi
   eff=$(ms_effective_mame_dir)
   local asked=0 d n dirs=()
   if [ -n "$eff" ] && ! ms_same_dir "$eff" "$dest"; then
      asked=1
      if ms_ui_yesno "$MS_TITLE" "Salvato: $dest\n\nMiSTer pero' usa $eff ($(ms_count_files "$eff") file), che ha priorita', e ignorera' $dest.\nVuoi spostare ora tutto il contenuto di $eff in $dest?"; then
         ms_run_migrate "$eff" "$dest"
      fi
   fi
   # other mame folders that still hold files MiSTer will not read
   # (list read first: the dialogs below need the terminal on stdin)
   mapfile -t dirs < <(ms_all_mame_dirs)
   for d in "${dirs[@]}"; do
      [ -d "$d" ] || continue
      ms_same_dir "$d" "$dest" && continue
      n=$(ms_count_files "$d")
      [ "$n" -gt 0 ] || continue
      if [ "$(ms_mister_mame_dir)" = "$d" ]; then continue; fi
      asked=1
      if ms_ui_yesno "$MS_TITLE" "In $d ci sono $n file che MiSTer NON usa (usa $(ms_mister_mame_dir)).\nVuoi spostarli in $dest?"; then
         ms_run_migrate "$d" "$dest"
      fi
   done
   if [ "$asked" = 0 ]; then
      ms_ui_msg "$MS_TITLE" "Destinazione salvata: $dest\nMiSTer usera' questa cartella."
   fi
}

ms_run_migrate() {
   local src="$1" dst="$2" rc eff f
   ms_run_gauge "Migrazione in corso" ms_migrate "$src" "$dst"; rc=$?
   if [ -s "$MS_WORK/migrate_discarded.lst" ]; then
      local nd dev
      nd=$(wc -l < "$MS_WORK/migrate_discarded.lst" | tr -d ' ')
      dev="$(ms_device_name "$(ms_device_of "$src")")"
      awk -F'\t' '{print $1; print "    " $2}' "$MS_WORK/migrate_discarded.lst" > "$MS_WORK/migrate_discarded.view"
      ms_ui_text "Duplicati scartati rimasti in $dev ($src)" "$MS_WORK/migrate_discarded.view"
      if ms_ui_yesno "$MS_TITLE" "Ci sono $nd duplicati scartati in $dev ($src):\ncopie peggiori (zip rovinato, MD5 o CRC diversi da quelli attesi, oppure piu' piccole) di ROM gia' presenti in $dst.\n\nEliminarli?\n  Si = vengono eliminati\n  No = restano in $src"; then
         echo "Duplicati scartati eliminati: $(ms_delete_discarded)" >> "$MS_WORK/migrate_report.txt"
         find "$src" -depth -type d 2>/dev/null | while IFS= read -r f; do rmdir -- "$f" 2>/dev/null; done
      else
         echo "Duplicati scartati mantenuti in $src." >> "$MS_WORK/migrate_report.txt"
      fi
   fi
   eff=$(ms_effective_mame_dir)
   if [ -d "$src" ] && [ -n "$eff" ] && ms_same_dir "$eff" "$src"; then
      local ren
      ren="${src}_old_$(date +%Y%m%d_%H%M%S)"
      if ms_ui_yesno "$MS_TITLE" "$src contiene ancora file (conflitti o errori) e MiSTer continuerebbe a usarla.\nRinominarla in ${ren##*/} (nulla viene cancellato)?"; then
         mv -- "$src" "$ren" && echo "Rinominata in $ren" >> "$MS_WORK/migrate_report.txt"
      fi
   fi
   echo "Cartella usata ora da MiSTer: $(ms_mister_mame_dir)" >> "$MS_WORK/migrate_report.txt"
   ms_ui_text "Esito migrazione" "$MS_WORK/migrate_report.txt"
   return $rc
}

ms_menu_migrate() {
   local args=() d src dst p
   clear 2>/dev/null
   echo "Ricerca delle cartelle mame in corso..."
   while IFS= read -r d; do
      args+=("$d" "$(ms_count_files "$d") file, $(ms_human "$(ms_dir_bytes "$d")")")
   done < <(ms_all_mame_dirs)
   if [ ${#args[@]} -eq 0 ]; then ms_ui_msg "$MS_TITLE" "Nessuna cartella mame trovata."; return 0; fi
   src=$(ms_ui_menu "Migrazione: sorgente" "Cartella da spostare (Attiva per MiSTer: $(ms_mister_mame_dir))" "${args[@]}") || return 0
   args=()
   for p in "$MS_BASE" $(ms_list_usb); do
      d=$(ms_dest_dir "$p")
      ms_same_dir "$d" "$src" && continue
      if [ "$p" != "$MS_BASE" ] && [ "$(ms_usb_index "$p")" -gt "$MS_USB_MAX" ] 2>/dev/null; then continue; fi
      args+=("$p" "$(ms_device_line "$p")")
   done
   if [ ${#args[@]} -eq 0 ]; then ms_ui_msg "$MS_TITLE" "Nessuna destinazione disponibile."; return 0; fi
   p=$(ms_ui_menu "Migrazione: destinazione" "Sposta $src in <periferica>/games/mame" "${args[@]}") || return 0
   dst=$(ms_dest_dir "$p")
   ms_ui_yesno "$MS_TITLE" "Spostare tutto il contenuto di\n  $src\nin\n  $dst ?\n\nOgni file viene copiato, riletto e confrontato (MD5) prima di eliminare l'originale." || return 0
   ms_run_migrate "$src" "$dst"
   if [ "$p" != "$MS_CFG_TARGET" ] && ms_ui_yesno "$MS_TITLE" "Impostare $(ms_device_name "$p") come destinazione predefinita delle ROM MAME?"; then
      local old="$MS_CFG_TARGET"
      MS_CFG_TARGET="$p"
      ms_config_save || { MS_CFG_TARGET="$old"; ms_ui_msg "$MS_TITLE" "Errore nel salvataggio."; }
   fi
}

ms_menu_unused() {
   local dirs=() args=() d dir act eff n
   mapfile -t dirs < <(ms_unused_dirs)
   eff=$(ms_mister_mame_dir)
   if [ ${#dirs[@]} -eq 0 ]; then
      ms_ui_msg "$MS_TITLE" "Non ci sono ROM in cartelle che MiSTer non usa.\nCartella usata da MiSTer: $eff"
      return 0
   fi
   for d in "${dirs[@]}"; do
      args+=("$d" "$(ms_count_files "$d") file, $(ms_human "$(ms_dir_bytes "$d")")")
   done
   dir=$(ms_ui_menu "ROM non usate da MiSTer" "MiSTer legge le ROM solo da: $eff\nQueste cartelle vengono ignorate:" "${args[@]}") || return 0
   n=$(ms_count_files "$dir")
   act=$(ms_ui_menu "ROM non usate: $dir" "$n file in $dir.\nCartella usata da MiSTer: $eff" \
      m "Spostale nella cartella usata da MiSTer (consigliato)" \
      d "Elimina solo quelle gia' presenti (identiche) in $eff" \
      a "Elimina TUTTO il contenuto di $dir") || return 0
   case "$act" in
      m) ms_ui_yesno "$MS_TITLE" "Spostare $n file da\n  $dir\na\n  $eff ?\nQuelle gia' presenti e identiche vengono solo eliminate da $dir." || return 0
         ms_run_migrate "$dir" "$eff" ;;
      d) ms_ui_yesno "$MS_TITLE" "Eliminare da $dir le ROM che esistono gia' identiche (MD5) in $eff?\nLe altre vengono tenute." || return 0
         ms_run_gauge "Eliminazione ROM non usate" ms_delete_unused "$dir" dups
         ms_ui_text "Esito" "$MS_WORK/unused_report.txt" ;;
      a) ms_ui_yesno_no "ATTENZIONE" "Eliminare DEFINITIVAMENTE tutti i $n file ($(ms_human "$(ms_dir_bytes "$dir")")) di\n  $dir ?\n\nLe ROM che non sono anche in $eff andranno perse e dovrai riscaricarle." || return 0
         ms_run_gauge "Eliminazione ROM non usate" ms_delete_unused "$dir" all
         ms_ui_text "Esito" "$MS_WORK/unused_report.txt" ;;
   esac
}

ms_menu_settings() {
   local c
   while true; do
      c=$(ms_ui_menu "Impostazioni" "Le modifiche vengono salvate subito in\n$MS_INI" \
         md5 "Verifica dimensione + MD5 (archive.org): $(ms_onoff "$MS_CFG_VERIFY_MD5")" \
         zip "Test integrita' archivio zip: $(ms_onoff "$MS_CFG_VERIFY_ZIP")" \
         rb  "Rilettura dal dispositivo dopo la scrittura: $(ms_onoff "$MS_CFG_VERIFY_READBACK")" \
         ret "Tentativi per ogni ROM: $MS_CFG_RETRIES" \
         ic  "Usa la destinazione anche in update_all_insertcoin: $(ms_onoff "$MS_CFG_USE_IN_INSERTCOIN")" \
         dup "Elimina duplicati dopo il download: $(ms_onoff "$MS_CFG_DUP_AFTER_DOWNLOAD")" \
         ui  "Finestre: $([ "$MS_CFG_UI" = dialog ] && echo "classiche (solo tastiera)" || echo "nuove con mouse")" \
         msp "Velocita' del mouse: $MS_CFG_MOUSE_SPEED (1 lento - 5 veloce)" \
         brd "Bordi delle finestre: $(case "$MS_CFG_UI_BORDERS" in lines) echo "linee" ;; ascii) echo "semplici + - |" ;; *) echo "automatico" ;; esac)") || return 0
      case "$c" in
         md5) MS_CFG_VERIFY_MD5=$(( 1 - MS_CFG_VERIFY_MD5 )) ;;
         zip) MS_CFG_VERIFY_ZIP=$(( 1 - MS_CFG_VERIFY_ZIP )) ;;
         rb)  MS_CFG_VERIFY_READBACK=$(( 1 - MS_CFG_VERIFY_READBACK )) ;;
         ret) MS_CFG_RETRIES=$(( MS_CFG_RETRIES % 5 + 1 )) ;;
         ic)  MS_CFG_USE_IN_INSERTCOIN=$(( 1 - MS_CFG_USE_IN_INSERTCOIN )) ;;
         dup) MS_CFG_DUP_AFTER_DOWNLOAD=$(( 1 - MS_CFG_DUP_AFTER_DOWNLOAD )) ;;
         ui)  if [ "$MS_CFG_UI" = dialog ]; then MS_CFG_UI=mouse; else MS_CFG_UI=dialog; fi ;;
         msp) MS_CFG_MOUSE_SPEED=$(( MS_CFG_MOUSE_SPEED % 5 + 1 )) ;;
         brd) case "$MS_CFG_UI_BORDERS" in auto) MS_CFG_UI_BORDERS=lines ;; lines) MS_CFG_UI_BORDERS=ascii ;; *) MS_CFG_UI_BORDERS=auto ;; esac ;;
      esac
      ms_config_save || ms_ui_msg "$MS_TITLE" "Errore nel salvataggio di $MS_INI"
   done
}

ms_menu_history() {
   local c v="$MS_WORK/history.view"
   while true; do
      c=$(ms_ui_menu "Storico, errori e registro" "Storico: $MS_HIST\nDatabase ROM: $MS_RDB" \
         s "Storico operazioni (riepiloghi, dal piu' recente)" \
         e "Errori registrati (dal piu' recente)" \
         d "Stato database ROM (verificate, non valide, mai verificate)" \
         l "Registro tecnico (ultime 300 righe)") || return 0
      case "$c" in
         s) ms_hist_summary > "$v"; ms_ui_text "Storico operazioni" "$v" ;;
         e) { ms_hist_errors; } > "$v"; [ -s "$v" ] || echo "Nessun errore registrato." > "$v"
            ms_ui_text "Errori registrati" "$v" ;;
         d) clear 2>/dev/null; echo "Lettura database..."
            ms_romdb_stats "$(ms_dest_dir)" > "$v"; ms_ui_text "Stato database ROM" "$v" ;;
         l) if [ -f "$MS_LOG" ]; then tail -n 300 "$MS_LOG" > "$v"; ms_ui_text "Registro tecnico" "$v"
            else ms_ui_msg "$MS_TITLE" "Registro vuoto."; fi ;;
      esac
   done
}

# ----- Insert-Coin setup menu ------------------------------------------------
ms_ui_checklist() {  # title text section -> saves the chosen options of that section
   local title="$1" text="$2" sec="$3" s k d label args=() out rc pairs=() on i
   while read -r s k d label; do
      [ "$k" = dualsdram ] && continue
      on=off; [ "$(ms_ic_get "$k")" = 1 ] && on=on
      args+=("$k" "$label" "$on")
   done < <(ms_ic_keys "$sec")
   if ms_have_dialog; then
      out=$(dialog --title "$title" --separate-output --checklist "$text\n(SPAZIO = attiva/disattiva, INVIO = salva)" 22 76 14 "${args[@]}" 2>&1 1>&3); rc=$?
      [ $rc -eq 0 ] || return 1
   else
      local a sel=" "
      echo; echo "== $title =="; echo -e "$text"
      for (( i = 0; i < ${#args[@]}; i += 3 )); do
         [ "${args[i+2]}" = on ] && sel+="${args[i]} "
      done
      while true; do
         for (( i = 0; i < ${#args[@]}; i += 3 )); do
            case "$sel" in *" ${args[i]} "*) on="X" ;; *) on=" " ;; esac
            echo "  $(( i / 3 + 1 ))) [$on] ${args[i+1]}"
         done
         read -r -p "Numero da cambiare, S = salva, INVIO = annulla: " a
         case "$a" in
            "") return 1 ;;
            s|S) break ;;
            *[!0-9]*) continue ;;
         esac
         i=$(( (a - 1) * 3 ))
         [ "$a" -ge 1 ] && [ "$i" -lt "${#args[@]}" ] || continue
         case "$sel" in *" ${args[i]} "*) sel="${sel/ ${args[i]} / }" ;; *) sel+="${args[i]} " ;; esac
      done
      out=$(for k in $sel; do echo "$k"; done)
   fi
   for (( i = 0; i < ${#args[@]}; i += 3 )); do
      if grep -qx -- "${args[i]}" <<< "$out"; then pairs+=("${args[i]}=1"); else pairs+=("${args[i]}=0"); fi
   done
   ms_ic_set "${pairs[@]}" || { ms_ui_msg "$MS_TITLE" "Errore: $MS_LAST_MSG"; return 1; }
   return 0
}

ms_nl() { ms_strip_ansi "$1" | awk '{ printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }'; }   # file -> one line with \n (dialog)

ms_ic_sdram_label() { case "$1" in 1) echo "Dual SDRAM" ;; 2) echo "Single e Dual" ;; *) echo "Single SDRAM" ;; esac; }

ms_ic_summary() {  # what the update will do
   local s k d label
   echo "Cosa verra' fatto:"
   while read -r s k d label; do
      [ "$k" = dualsdram ] && continue
      [ "$(ms_ic_get "$k")" = 1 ] && echo " - $label"
   done < <(ms_ic_keys update)
   echo " - Core: $(ms_ic_sdram_label "$(ms_ic_get dualsdram)")"
   echo
   echo "ROM MAME in: $(ms_dest_dir)"
   echo "Neo Geo in: $(ms_pack_dest neo)"
   echo "Game & Watch in: $(ms_pack_dest gnw)"
}

ms_menu_pack_target() {
   local items=() u cur
   cur=$(ms_pack_target)
   items+=(same "Come le ROM MAME ($(ms_device_name "$MS_CFG_TARGET"))")
   items+=("$MS_BASE" "micro SD ($MS_BASE/games)")
   while IFS= read -r u; do items+=("$u" "$(ms_device_name "$u") ($u/games)"); done < <(ms_list_usb)
   u=$(ms_ui_menu "Neo Geo e Game & Watch" "Dove salvare le ROM Neo Geo e i Game & Watch.\nAttuale: $(ms_device_name "$cur") ($cur)\n\nMiSTer usa la prima cartella NEOGEO / Game And Watch che trova (prima USB, poi SD): se cambi dispositivo i file gia' presenti vengono copiati, mai cancellati." "${items[@]}") || return 0
   [ "$u" = same ] && u=""
   MS_CFG_PACK_TARGET="$u"
   ms_config_save || ms_ui_msg "$MS_TITLE" "Errore nel salvataggio delle impostazioni."
}

ms_ic_pack_ui() {  # kind : asks for the copy when needed, then runs the job
   local dest
   ms_pack_info "$1"
   dest=$(ms_pack_dest "$1")
   if ! ms_pack_plan "$1" "$dest"; then ms_ui_msg "$PK_TITLE" "$MS_LAST_MSG"; return 1; fi
   MS_PACK_COPY_OK=0
   if [ -n "$MS_PACK_FROM" ]; then
      ms_ui_yesno "$PK_TITLE" "Creando $dest MiSTer usera' questa cartella al posto di\n$MS_PACK_FROM\n\nPer non perdere nulla (BIOS, romsets.xml, giochi) i file di $MS_PACK_FROM vengono prima copiati e verificati in $dest. Gli originali NON vengono cancellati.\n\nProcedo?" || return 1
      MS_PACK_COPY_OK=1
   fi
   ms_run_gauge "Download $PK_TITLE" ms_pack_job "$1"
   local rc=$?
   ms_show_output "Esito $PK_TITLE"
   return $rc
}

ms_ic_run_ui() {
   local r=0 mame neo gnw main
   [ -f "$MS_IC_DIR/run.sh" ] || { ms_ui_msg "$MS_TITLE" "Insert-Coin non trovato in $MS_IC_DIR (manca run.sh)."; return 1; }
   ms_ic_summary > "$MS_WORK/ic_summary.txt"
   ms_ui_yesno "Avvia aggiornamento Insert-Coin" "$(ms_nl "$MS_WORK/ic_summary.txt")\n\nProcedo?" || return 0
   if ! ms_run_gauge "File di Insert-Coin (ultima versione ufficiale)" ms_ic_install; then
      ms_show_output "File di Insert-Coin: esito"
      if ! ms_ic_installed || ! ms_ui_yesno "$MS_TITLE" "Aggiornamento dei file di Insert-Coin non riuscito.\nProseguo con la versione gia' installata?"; then
         return 1
      fi
      r=1
   fi
   mame=$(ms_ic_get mame_rom); neo=$(ms_ic_get neo_rom); gnw=$(ms_ic_get gnw_rom); main=$(ms_ic_get main_mister)
   rm -f -- "$MS_WORK/reboot_needed"
   clear 2>/dev/null
   echo "== Aggiornamento Insert-Coin (run.sh) =="
   ms_ic_run_upstream || r=1
   if ms_have_dialog; then read -r -t 15 -p "Premi INVIO per continuare (prosegue da solo fra 15 s)..." _; echo; fi
   if [ "$mame" = 1 ]; then ms_run_gauge "Download ROM MAME" ms_download_all || r=1; ms_show_output "Esito ROM MAME"; fi
   if [ "$neo" = 1 ]; then ms_ic_pack_ui neo || r=1; fi
   if [ "$gnw" = 1 ]; then ms_ic_pack_ui gnw || r=1; fi
   if [ "$main" = 1 ]; then
      ms_ic_update_main > "$MS_WORK/last_run.txt" 2>&1 || r=1
      ms_ui_msg "Main MiSTer beta" "$(ms_nl "$MS_WORK/last_run.txt")"
   fi
   ms_hist_run INSERTCOIN "aggiornamento completo: $([ $r = 0 ] && echo ok || echo con errori)"
   if [ -f "$MS_WORK/reboot_needed" ]; then
      if ms_ui_yesno "$MS_TITLE" "Il Main MiSTer e' stato aggiornato: serve un riavvio.\nRiavviare adesso?"; then
         rm -f -- "$MS_WORK/reboot_needed"; sync; $MS_REBOOT_CMD
      fi
   else
      ms_ui_msg "$MS_TITLE" "Aggiornamento Insert-Coin finito $([ $r = 0 ] && echo "senza errori" || echo "con errori: vedi Storico, errori e registro").\nRegistro di run.sh: $MS_WORK/insertcoin_run.log"
   fi
   return $r
}

ms_menu_insertcoin() {
   local c v
   ms_ic_recover
   if ! ms_ic_installed; then
      ms_ui_yesno "$MS_TITLE" "Insert-Coin non e' installato in $MS_IC_DIR.\nLo installo adesso? Scarico l'ultima versione ufficiale (lo stesso elenco di update_all)." || return 1
      ms_ic_install_ui || return 1
   fi
   while true; do
      c=$(ms_ui_menu "Insert-Coin: setup e aggiornamento" "Le scelte vengono salvate in setup.ini di Insert-Coin.\nLe ROM (MAME, Neo Geo, Game & Watch) vanno nella cartella che MiSTer usa davvero (SD o USB)." \
         1 "Cosa aggiornare (MRA, core, ROM, Main beta)" \
         2 "Core: $(ms_ic_sdram_label "$(ms_ic_get dualsdram)")" \
         3 "Core console da aggiornare" \
         4 "Pulizia" \
         5 "Cartelle e categorie del menu" \
         6 "Neo Geo e Game & Watch su: $(ms_device_name "$(ms_pack_target)")" \
         7 "Ripristina i valori predefiniti di Insert-Coin" \
         N "Scarica solo le ROM Neo Geo" \
         G "Scarica solo i Game & Watch" \
         U "Installa / aggiorna i file di Insert-Coin (ufficiale)" \
         R "AVVIA AGGIORNAMENTO INSERT-COIN" \
         0 "Indietro") || break
      case "$c" in
         1) ms_ui_checklist "Cosa aggiornare" "Opzioni di aggiornamento di Insert-Coin" update ;;
         2) v=$(ms_ui_menu "Core Single/Dual SDRAM" "Quali core arcade installare" \
               0 "Single SDRAM" 1 "Dual SDRAM" 2 "Entrambi (Single e Dual)") || continue
            ms_ic_set "dualsdram=$v" || ms_ui_msg "$MS_TITLE" "Errore: $MS_LAST_MSG" ;;
         3) ms_ui_checklist "Core console" "Core console da aggiornare" console ;;
         4) ms_ui_checklist "Pulizia" "File e core da eliminare durante l'aggiornamento" clean ;;
         5) ms_ui_checklist "Cartelle e categorie" "Come organizzare il menu Insert-Coin" folder ;;
         6) ms_menu_pack_target ;;
         7) ms_ui_yesno_no "$MS_TITLE" "Riportare tutte le opzioni di Insert-Coin ai valori predefiniti?" &&
               { ms_ic_reset || ms_ui_msg "$MS_TITLE" "Errore: $MS_LAST_MSG"; } ;;
         N) ms_ic_pack_ui neo ;;
         G) ms_ic_pack_ui gnw ;;
         U) ms_ic_install_ui ;;
         R) ms_ic_run_ui ;;
         0) break ;;
      esac
   done
}

ms_status_text() {
   local eff
   eff=$(ms_effective_mame_dir)
   echo "Destinazione: $(ms_dest_dir) [$(ms_device_name "$MS_CFG_TARGET")]"
   [ -n "$eff" ] || eff="nessuna (verra' creata)"
   echo "Usata da MiSTer: $eff"
   ms_status_warnings
}

ms_main_menu() {
   local c vm
   mkdir -p "$MS_WORK" 2>/dev/null
   exec 3>&1
   while true; do
      ms_config_load
      c=$(ms_ui_menu "$MS_TITLE v$MS_VERSION" "$(ms_status_text)" \
         1 "Scegli destinazione (micro SD / USB)" \
         2 "Scarica / aggiorna ROM MAME (solo MAME)" \
         I "Insert-Coin: setup e aggiornamento (core, MRA, Neo Geo...)" \
         C "Impostazioni CRT (uscita VGA 15/31 kHz)" \
         G "Gestione risorse: file SD / USB, editor di testo, formatta USB" \
         3 "Verifica integrita' ROM presenti" \
         4 "Cerca ed elimina duplicati" \
         5 "Migra cartella games/mame su un'altra periferica" \
         6 "ROM non usate da MiSTer (es. su SD): sposta o elimina" \
         7 "Verifica file MRA" \
         8 "Impostazioni" \
         9 "Storico, errori e registro" \
         0 "Esci") || break
      case "$c" in
         1) ms_menu_device ;;
         I) ms_menu_insertcoin ;;
         C) ms_menu_crt ;;
         G) ms_menu_files ;;
         2) ms_run_gauge "Download ROM MAME" ms_download_all
            ms_show_output "Esito download" ;;
         3) vm=$(ms_ui_menu "Verifica integrita' ROM" "La verifica veloce rilegge solo le ROM nuove o cambiate dall'ultimo controllo (database).\nQuella completa rilegge tutto (lenta)." \
               quick "Veloce: solo ROM nuove o cambiate (consigliata)" \
               full  "Completa: rilegge e ricontrolla tutte le ROM") || continue
            if ! ms_run_gauge "Verifica integrita' ROM" ms_verify_existing "$vm" && [ -s "$MS_WORK/bad.lst" ]; then
               ms_ui_text "ROM da riscaricare" "$MS_WORK/bad.lst"
               if ms_ui_yesno "$MS_TITLE" "Riscaricare le $(wc -l < "$MS_WORK/bad.lst" | tr -d ' ') ROM non valide?\nIl file attuale viene sostituito solo se il nuovo e' corretto."; then
                  ms_run_gauge "Nuovo download ROM non valide" ms_redownload_bad
                  ms_show_output "Esito nuovo download"
               fi
            else
               ms_show_output "Esito verifica"
            fi ;;
         4) if ms_run_gauge "Analisi duplicati in corso" ms_dup_scan; then
               ms_ui_text "Duplicati" "$MS_WORK/dup_report.txt"
               if ms_ui_yesno "$MS_TITLE" "Eliminare i $(wc -l < "$MS_WORK/dup_delete.lst" | tr -d ' ') file elencati?\n(Vengono tenute le copie nella cartella usata da MiSTer.)"; then
                  ms_dup_delete > "$MS_WORK/last_run.txt" 2>&1
                  ms_ui_msg "$MS_TITLE" "$(ms_strip_ansi "$MS_WORK/last_run.txt")"
               fi
            else
               ms_ui_text "Duplicati" "$MS_WORK/dup_report.txt"
            fi ;;
         5) ms_menu_migrate ;;
         6) ms_menu_unused ;;
         7) ms_run_gauge "Verifica file MRA" ms_check_mra
            ms_ui_text "Verifica MRA" "$MS_WORK/mra_report.txt" ;;
         8) ms_menu_settings ;;
         9) ms_menu_history ;;
         0) break ;;
      esac
   done
   clear 2>/dev/null
}

# =============================================================================
#  Entry point
# =============================================================================
ms_main() {
   ms_config_load
   ms_ic_recover
   rm -f -- "$MS_WORK"/.ui_failed.* 2>/dev/null
   case "${1:-}" in
      "")               ms_crt_check_pending; ms_main_menu ;;
      --download)       ms_download_all ;;
      --verify)         if [ "${2:-}" = "--full" ]; then ms_verify_existing full; else ms_verify_existing quick; fi; local rc=$?; [ -s "$MS_WORK/bad.lst" ] && cat "$MS_WORK/bad.lst"; return $rc ;;
      --duplicates)     ms_dup_scan; cat "$MS_WORK/dup_report.txt"; [ "${2:-}" = "--yes" ] && ms_dup_delete; return 0 ;;
      --check-mra)      ms_check_mra; local rc=$?; cat "$MS_WORK/mra_report.txt"; return $rc ;;
      --insertcoin)     exec 3>&1; ms_menu_insertcoin ;;
      --ic-update)      ms_ic_update ;;
      --ic-install)     ms_ic_install ;;
      --crt)            exec 3>&1; ms_menu_crt ;;
      --files)          ms_menu_files ;;
      --edit)           ms_edit_file "${2:-}" ;;
      --crt-off)        rm -f -- "$MS_WORK/crt_pending"; ms_crt_write off && echo "Impostazioni CRT tolte da $MS_MISTER_INI" ;;
      --neogeo)         MS_PACK_COPY_OK=0; [ "${2:-}" = "--copy" ] && MS_PACK_COPY_OK=1; ms_pack_job neo ;;
      --gnw)            MS_PACK_COPY_OK=0; [ "${2:-}" = "--copy" ] && MS_PACK_COPY_OK=1; ms_pack_job gnw ;;
      --history)        echo "== Storico operazioni =="; ms_hist_summary; echo; echo "== Errori =="; ms_hist_errors ;;
      --db-status)      ms_romdb_stats "$(ms_dest_dir)" ;;
      --print-mame-dir) ms_mister_mame_dir ;;
      --print-dest)     ms_dest_dir ;;
      --status)         ms_status_text ;;
      -h|--help)        sed -n '3,/^# =====/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' ;;
      *)                echo "Opzione sconosciuta: $1 (usa --help)"; return 2 ;;
   esac
}

if [ -z "${MS_LIB_ONLY:-}" ]; then
   ms_main "$@"
   exit $?
fi
