#!/bin/sh
# Skrót plików w katalogu. Ten sam skrypt liczy go na komputerze i na serwerze.
set -eu

katalog=${1:-}
if [ -z "$katalog" ] || [ ! -d "$katalog" ]; then
  printf '%s\n' BRAK
  exit 0
fi

cd "$katalog"

if ! find . -type f -print | grep -q .; then
  printf '%s\n' PUSTY
  exit 0
fi

skrot_strumienia() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum
  else
    shasum -a 256
  fi | awk '{print $1}'
}

find . -type f -print | LC_ALL=C sort | while IFS= read -r plik; do
  if command -v sha256sum >/dev/null 2>&1; then
    h=$(sha256sum "$plik")
  else
    h=$(shasum -a 256 "$plik")
  fi
  printf '%s %s\n' "${h%% *}" "$plik"
done | skrot_strumienia
