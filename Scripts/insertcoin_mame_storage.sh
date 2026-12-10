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
#   insertcoin_mame_storage.sh --db-status   ROM database summary
#   insertcoin_mame_storage.sh --duplicates [--yes]  report (and remove) duplicates
#   insertcoin_mame_storage.sh --check-mra   check .mra -> ROM resolution
#   insertcoin_mame_storage.sh --print-mame-dir   folder MiSTer actually uses
#   insertcoin_mame_storage.sh --print-dest       configured destination folder
#   MS_LIB_ONLY=1 source insertcoin_mame_storage.sh   load functions only
# =============================================================================

MS_VERSION="1.4.1"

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
   local e esize emt emd5 est
   e="${MS_RDB_E[$1]:-}"
   [ -n "$e" ] || return 1
   IFS=$'\t' read -r esize emt emd5 est _ <<< "$e"
   [ "$est" = ok ] && [ "$esize" = "$2" ] && [ "$emt" = "$3" ] || return 1
   [ -z "$4" ] || [ "$MS_CFG_VERIFY_MD5" != 1 ] || [ "$emd5" = "$4" ]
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
      if ! ms_fetch "$MS_ARCHIVE_URL/$(ms_urlencode "$name")" "$tmp"; then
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
   local size mt f p want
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
         { [ -z "${MS_META_SIZE[$name]:-}" ] || [ "${MS_META_SIZE[$name]}" = "$size" ]; }; then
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
         bad=$(( bad + 1 ))
         printf '%s\t%s\n' "$name" "$MS_LAST_MSG" >> "$MS_WORK/bad.lst"
         ms_romdb_put "$p" bad "$MS_LAST_MSG" VERIFICA "$MS_LAST_MD5" "$size" "$mt"
         ms_hist VERIFICA ERRORE "$p" "$MS_LAST_MSG"
      fi
   done
   ms_progress 100 "Fatto"; ms_progress_end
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
#  User interface (dialog when available, plain text otherwise)
# =============================================================================
MS_TITLE="Insert-Coin - ROM MAME"

ms_have_dialog() { [ -z "$MS_NO_DIALOG" ] && command -v dialog >/dev/null 2>&1; }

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
   if ms_have_dialog; then dialog --title "$1" --textbox "$2" 22 76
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
   sed 's/\x1b\[[0-9;]*m//g' "$f" | tail -n 400 > "$f.view"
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
         dup "Elimina duplicati dopo il download: $(ms_onoff "$MS_CFG_DUP_AFTER_DOWNLOAD")") || return 0
      case "$c" in
         md5) MS_CFG_VERIFY_MD5=$(( 1 - MS_CFG_VERIFY_MD5 )) ;;
         zip) MS_CFG_VERIFY_ZIP=$(( 1 - MS_CFG_VERIFY_ZIP )) ;;
         rb)  MS_CFG_VERIFY_READBACK=$(( 1 - MS_CFG_VERIFY_READBACK )) ;;
         ret) MS_CFG_RETRIES=$(( MS_CFG_RETRIES % 5 + 1 )) ;;
         ic)  MS_CFG_USE_IN_INSERTCOIN=$(( 1 - MS_CFG_USE_IN_INSERTCOIN )) ;;
         dup) MS_CFG_DUP_AFTER_DOWNLOAD=$(( 1 - MS_CFG_DUP_AFTER_DOWNLOAD )) ;;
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
                  ms_ui_msg "$MS_TITLE" "$(sed 's/\x1b\[[0-9;]*m//g' "$MS_WORK/last_run.txt")"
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
   case "${1:-}" in
      "")               ms_main_menu ;;
      --download)       ms_download_all ;;
      --verify)         if [ "${2:-}" = "--full" ]; then ms_verify_existing full; else ms_verify_existing quick; fi; local rc=$?; [ -s "$MS_WORK/bad.lst" ] && cat "$MS_WORK/bad.lst"; return $rc ;;
      --duplicates)     ms_dup_scan; cat "$MS_WORK/dup_report.txt"; [ "${2:-}" = "--yes" ] && ms_dup_delete; return 0 ;;
      --check-mra)      ms_check_mra; local rc=$?; cat "$MS_WORK/mra_report.txt"; return $rc ;;
      --history)        echo "== Storico operazioni =="; ms_hist_summary; echo; echo "== Errori =="; ms_hist_errors ;;
      --db-status)      ms_romdb_stats "$(ms_dest_dir)" ;;
      --print-mame-dir) ms_mister_mame_dir ;;
      --print-dest)     ms_dest_dir ;;
      --status)         ms_status_text ;;
      -h|--help)        sed -n '2,42p' "$0" | sed 's/^# \{0,1\}//' ;;
      *)                echo "Opzione sconosciuta: $1 (usa --help)"; return 2 ;;
   esac
}

if [ -z "${MS_LIB_ONLY:-}" ]; then
   ms_main "$@"
   exit $?
fi
