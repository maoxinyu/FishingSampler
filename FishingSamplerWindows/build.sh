#!/bin/sh
set -eu
cd "$(dirname "$0")"
[ "$#" -eq 0 ] || { echo "Usage: $0" >&2; exit 2; }
mkdir -p dist
# Zig 0.13 includes MinGW headers, import libraries, and a cross-linker.
"${ZIG:-zig}" cc -target x86-windows-gnu -std=c11 -O2 -Wall -Wextra -Wl,--subsystem,windows -s main.c \
    -lole32 -luuid -lshell32 -luser32 -lgdi32 -o dist/FishingSampler.exe
