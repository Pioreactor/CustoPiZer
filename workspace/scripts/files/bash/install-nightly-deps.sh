#!/bin/bash
# Trial only. Install a matched CLI/library pair and broker/client set without
# adding a rolling Debian suite or a third-party signing key to the image.
set -euo pipefail

arch=$(dpkg --print-architecture)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
chmod 755 "$tmp"

while read -r digest file; do
    [[ $file == *"_$arch.deb" ]] || continue
    case "$file" in
        *sqlite3*) base=https://snapshot.debian.org/archive/debian/20261215T000000Z/pool/main/s/sqlite3 ;;
        *mosquitto*) base=https://repo.mosquitto.org/debian/pool/main/m/mosquitto ;;
        *) exit 1 ;;
    esac
    curl -fsS --retry 3 -LO "$base/$file"
    echo "$digest  $file" | sha256sum -c -
done < /files/nightly-deps.sha256

packages=("$tmp"/*.deb)
[[ ${#packages[@]} == 5 ]]
apt-get install -y --no-remove "${packages[@]}"
# Python and the CLI must load the same SQLite build.
python3 -c 'import sqlite3, sys; assert sqlite3.sqlite_version == sys.argv[1]' "$(sqlite3 :memory: 'select sqlite_version()')"
