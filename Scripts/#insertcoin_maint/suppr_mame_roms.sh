#!/bin/bash

BLACK='\033[0;30m'
RED='\033[0;31m'
GREEN='\033[0;32m'
ORANGE='\033[0;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
LIGHTGRAY='\033[0;37m'
DARKGRAY='\033[1;30m'     
LIGHTRED='\033[1;31m'          
LIGHTGREEN='\033[1;32m'        
YELLOW='\033[1;33m'       
LIGHTBLUE='\033[1;34m'         
LIGHTPURPLE='\033[1;35m'       
LIGHTCYAN='\033[1;36m'        
WHITE='\033[1;37m'
NC='\033[0m' # No Color
CHECK="*"
TAB="  "


# mame folder really used by MiSTer (micro SD or USB, see insertcoin_manager.sh)
MAME_DIR=$(for s in insertcoin_manager insertcoin_mame_storage; do [ ! -f "/media/fat/Scripts/$s.sh" ] || { bash "/media/fat/Scripts/$s.sh" --print-mame-dir 2>/dev/null; break; }; done); [ -n "$MAME_DIR" ] || MAME_DIR=/media/fat/games/mame
echo "   Suppress mame rom folder content, excluding jtbeta and coinopkey"
find "$MAME_DIR" -maxdepth 1 -type f -name "*.zip" ! -name "jtbeta.zip" ! -name "coinopkey.zip" -delete
echo -e "   ${GREEN}${CHECK}${NC} Completed"

