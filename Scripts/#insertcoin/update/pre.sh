#!/bin/bash

function macross {
# mame folder really used by MiSTer (micro SD or USB, see insertcoin_manager.sh)
MAME_DIR=$(for s in insertcoin_manager insertcoin_mame_storage; do [ ! -f "/media/fat/Scripts/$s.sh" ] || { bash "/media/fat/Scripts/$s.sh" --print-mame-dir 2>/dev/null; break; }; done); [ -n "$MAME_DIR" ] || MAME_DIR=/media/fat/games/mame
COINOPKEY="$MAME_DIR/coinopkey.zip"

if [ ! -f $COINOPKEY ]; then
   find /media/fat/_Arcade/ -maxdepth 1 -type f -name "Super Dimension Fortress Macross*" -delete
   find /media/fat/_Arcade/cores -maxdepth 1 -type f -name "macross_mister*" -delete
fi
}

file="/media/fat/_Arcade/Cabal PGM.mra"
if [ -f "$file" ]; then
   rm -r "$file"
fi
dir="/media/fat/_Arcade/_alternatives/_Cabal PGM"
if [ -d "$dir" ]
then
   rm -r "$dir"
fi

macross
