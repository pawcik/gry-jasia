#!/bin/sh
# Jedno wdrożenie gier na domowy serwer.
# Uruchamiaj z komputera, na którym jest repozytorium. Na serwer idzie tylko sh.
# Limity pamięci: wdrozenie/limity.conf
# Serwer, domena, porty i adres w sieci: mise.local.toml albo wdrozenie/serwer.local.env
# Nie drukuje tych wartości.

set -eu

KATALOG_SKRYPTU=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
KORZEN=$(CDPATH='' cd -- "$KATALOG_SKRYPTU/.." && pwd)
PLIK_LIMITOW=$KATALOG_SKRYPTU/limity.conf

SRV=${WDROZ_SRV:-/srv}
PAUZA=${WDROZ_PAUZA:-1}
PROBY=${WDROZ_PROBY:-8}
HTTP_PROBY=${WDROZ_HTTP_PROBY:-4}
TAR_EXTRA=

SERWER=${SERWER-}
DOMENA=${DOMENA-}
LAN_IP=${LAN_IP-}
ADRES_LAN=${ADRES_LAN-}
PORT_PUBLICZNY=${PORT_PUBLICZNY-}
PORT_STATKI=${PORT_STATKI-}
PORT_SUDOKU=${PORT_SUDOKU-}
PORT_START=${PORT_START-}
PORT_PODGLAD=${PORT_PODGLAD-}

SUCHY=0
CEL=
TRYB_LIMITOW=
PRACA=
TS=
OSTATNI_CEL=
OSTATNI_BAK=
OSTATNI_MIAL=0

blad() {
  printf '%s\n' "$1" >&2
  exit 1
}

pomoc() {
  cat <<'EOF'
Użycie:
  wdroz.sh [--suchy] <gra>
  wdroz.sh --limity <nazwa>

Gry: statki, sudoku, start, podglad-statki, caddy, wszystko.
--suchy (albo --dry-run) pokazuje plan i nic nie zmienia na serwerze.
Limity pamięci są w wdrozenie/limity.conf.
Serwer, domena, adres w sieci i porty: mise.local.toml albo wdrozenie/serwer.local.env.
Przykład ma tylko adres dokumentacyjny. Prawdziwych wartości skrypt nie wypisuje.

wszystko nie jest jednym cięciem: każda gra wchodzi po kolei.
Jak któraś nie wstanie wcześniej, dalsze gry zostają po staremu.
Jak HTTP nie jest 200 albo pamięć się nie zgadza, wracają pliki i kontenery z tego przebiegu.

Podgląd: plików w /srv/podglad/statki skrypt nie rusza.
Pilnuje tylko kontenera (limity i uruchomienie).

Pierwszy raz na serwerze puść jedną grę, na przykład start.
Odtworzenie Caddy na chwilę przerywa strony.
EOF
}

# Jedno słowo w apostrofach. Apostrof w środku staje się '\'' ,
# żeby spacja i apostrof w ścieżce doszły na serwer w całości.
zacytuj() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

# Skleja kawałki w jedno polecenie. ssh dostaje tylko ten jeden tekst.
zloz_polecenie() {
  polecenie=
  sep=
  for arg in "$@"; do
    polecenie=$polecenie$sep$(zacytuj "$arg")
    sep=' '
  done
  printf '%s\n' "$polecenie"
}

na_bajty() {
  w=$1
  n=${w%m}
  if [ "$n" = "$w" ] || [ -z "$n" ]; then
    blad "Limit pamięci ma wyglądać jak 96m."
  fi
  case $n in
    *[!0-9]*) blad "Limit pamięci ma wyglądać jak 96m." ;;
  esac
  if [ "$n" -lt 1 ]; then
    blad "Limit pamięci ma być większy od zera."
  fi
  printf '%s\n' $((n * 1024 * 1024))
}

linia_limitu() {
  szukana=$1
  znalazlem=0
  while IFS= read -r linia || [ -n "$linia" ]; do
    case $linia in
      ''|\#*) continue ;;
    esac
    set -f
    # shellcheck disable=SC2086
    set -- $linia
    set +f
    if [ $# -ne 3 ]; then
      blad "Każda linia limitów ma mieć: nazwa pamięć swap."
    fi
    if [ "$1" = "$szukana" ]; then
      if [ "$znalazlem" -eq 1 ]; then
        blad "Limit jest wpisany dwa razy."
      fi
      znalazlem=1
      printf '%s %s\n' "$2" "$3"
    fi
  done < "$PLIK_LIMITOW"
  if [ "$znalazlem" -eq 1 ]; then
    return 0
  fi
  if [ "$szukana" != DOMYSLNY ]; then
    linia_limitu DOMYSLNY
    return
  fi
  blad "W limitach brakuje linii DOMYSLNY."
}

limit_pamieci() {
  linia=$(linia_limitu "$1") || exit 1
  set -f
  # shellcheck disable=SC2086
  set -- $linia
  set +f
  printf '%s\n' "$1"
}

limit_swapu() {
  linia=$(linia_limitu "$1") || exit 1
  set -f
  # shellcheck disable=SC2086
  set -- $linia
  set +f
  printf '%s\n' "$2"
}

sprawdz_pare_limitow() {
  nazwa=$1
  pam=$(limit_pamieci "$nazwa")
  swap=$(limit_swapu "$nazwa")
  bp=$(na_bajty "$pam")
  bs=$(na_bajty "$swap")
  if [ "$bs" -lt "$bp" ]; then
    blad "Swap w limitach jest mniejszy niż pamięć."
  fi
}

uzupelnij_z_pliku() {
  plik=$1
  if [ ! -f "$plik" ]; then
    return 0
  fi
  while IFS= read -r linia || [ -n "$linia" ]; do
    case $linia in
      ''|\#*|\[*) continue ;;
    esac
    linia=${linia#export }
    klucz=${linia%%[= ]*}
    case $klucz in
      SERWER|DOMENA|LAN_IP|ADRES_LAN|PORT_PUBLICZNY|PORT_STATKI|PORT_SUDOKU|PORT_START|PORT_PODGLAD) ;;
      *) continue ;;
    esac
    case $klucz in
      SERWER) [ -n "$SERWER" ] && continue ;;
      DOMENA) [ -n "$DOMENA" ] && continue ;;
      LAN_IP) [ -n "$LAN_IP" ] && continue ;;
      ADRES_LAN) [ -n "$ADRES_LAN" ] && continue ;;
      PORT_PUBLICZNY) [ -n "$PORT_PUBLICZNY" ] && continue ;;
      PORT_STATKI) [ -n "$PORT_STATKI" ] && continue ;;
      PORT_SUDOKU) [ -n "$PORT_SUDOKU" ] && continue ;;
      PORT_START) [ -n "$PORT_START" ] && continue ;;
      PORT_PODGLAD) [ -n "$PORT_PODGLAD" ] && continue ;;
    esac
    reszta=${linia#*=}
    wartosc=$(printf '%s' "$reszta" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/[[:space:]]*#.*$//')
    case $wartosc in
      \"*\") wartosc=${wartosc#\"}; wartosc=${wartosc%\"} ;;
      \'*\') wartosc=${wartosc#\'}; wartosc=${wartosc%\'} ;;
    esac
    case $klucz in
      SERWER) SERWER=$wartosc ;;
      DOMENA) DOMENA=$wartosc ;;
      LAN_IP) LAN_IP=$wartosc ;;
      ADRES_LAN) ADRES_LAN=$wartosc ;;
      PORT_PUBLICZNY) PORT_PUBLICZNY=$wartosc ;;
      PORT_STATKI) PORT_STATKI=$wartosc ;;
      PORT_SUDOKU) PORT_SUDOKU=$wartosc ;;
      PORT_START) PORT_START=$wartosc ;;
      PORT_PODGLAD) PORT_PODGLAD=$wartosc ;;
    esac
  done < "$plik"
}

wczytaj_konfiguracje() {
  if [ -n "${WDROZ_KONFIG:-}" ]; then
    # Test podaje jeden plik. serwer.local.env i mise.local.toml zostają na dysku.
    uzupelnij_z_pliku "$WDROZ_KONFIG"
  else
    uzupelnij_z_pliku "$KATALOG_SKRYPTU/serwer.local.env"
    uzupelnij_z_pliku "$KORZEN/mise.local.toml"
    uzupelnij_z_pliku "$KORZEN/statki/mise.local.toml"
    uzupelnij_z_pliku "$KORZEN/sudoku/mise.local.toml"
    uzupelnij_z_pliku "$KORZEN/start/mise.local.toml"
    if [ -n "${WDROZ_DODATKOWY_KONFIG:-}" ]; then
      uzupelnij_z_pliku "$WDROZ_DODATKOWY_KONFIG"
    fi
  fi
  if [ -z "$PORT_PUBLICZNY" ] && [ -n "$PORT_STATKI" ]; then
    PORT_PUBLICZNY=$PORT_STATKI
  fi
  if [ -z "$PORT_STATKI" ] && [ -n "$PORT_PUBLICZNY" ]; then
    PORT_STATKI=$PORT_PUBLICZNY
  fi
  if [ -z "$LAN_IP" ] && [ -n "$ADRES_LAN" ]; then
    LAN_IP=$ADRES_LAN
  fi
}

sprawdz_port() {
  p=$1
  case $p in
    ''|*[!0-9]*|0*) return 1 ;;
  esac
  if [ "$p" -lt 1 ] || [ "$p" -gt 65535 ]; then
    return 1
  fi
  return 0
}

sprawdz_konfiguracje() {
  if [ -z "$SERWER" ] || [ -z "$DOMENA" ] || [ -z "$LAN_IP" ] || [ -z "$PORT_PUBLICZNY" ] || [ -z "$PORT_SUDOKU" ] || [ -z "$PORT_START" ] || [ -z "$PORT_PODGLAD" ]; then
    blad "Brak SERWER, DOMENA, LAN_IP albo portu gry w mise.local.toml albo serwer.local.env."
  fi
  case $SERWER in
    *[!A-Za-z0-9._@-]*) blad "SERWER ma być nazwą z ssh, bez spacji." ;;
  esac
  case $DOMENA in
    *[!A-Za-z0-9.-]*|.*|*.|*-) blad "DOMENA ma niedozwolone znaki." ;;
  esac
  if ! sprawdz_port "$PORT_PUBLICZNY" || ! sprawdz_port "$PORT_SUDOKU" || ! sprawdz_port "$PORT_START" || ! sprawdz_port "$PORT_PODGLAD"; then
    blad "Port gry ma być liczbą od 1 do 65535."
  fi
  if [ "$PORT_PUBLICZNY" = "$PORT_STATKI" ]; then
    :
  else
    blad "PORT_STATKI i PORT_PUBLICZNY mają być tą samą liczbą."
  fi
  if [ "$PORT_PUBLICZNY" = "$PORT_SUDOKU" ] || [ "$PORT_PUBLICZNY" = "$PORT_START" ] || [ "$PORT_PUBLICZNY" = "$PORT_PODGLAD" ] || [ "$PORT_SUDOKU" = "$PORT_START" ] || [ "$PORT_SUDOKU" = "$PORT_PODGLAD" ] || [ "$PORT_START" = "$PORT_PODGLAD" ]; then
    blad "Porty gier mają być różne."
  fi
  if [ "$PORT_PUBLICZNY" = 80 ] || [ "$PORT_SUDOKU" = 80 ] || [ "$PORT_START" = 80 ] || [ "$PORT_PODGLAD" = 80 ]; then
    blad "Port gry nie może być 80."
  fi
  stary_ifs=$IFS
  IFS=.
  # shellcheck disable=SC2086
  set -- $LAN_IP
  IFS=$stary_ifs
  if [ $# -ne 4 ]; then
    blad "LAN_IP ma być adresem IPv4."
  fi
  for oktet in "$@"; do
    case $oktet in
      ''|*[!0-9]*|0?*) blad "LAN_IP ma być adresem IPv4." ;;
    esac
    if [ "$oktet" -gt 255 ]; then
      blad "LAN_IP ma być adresem IPv4."
    fi
  done
  case $PAUZA in *[!0-9]*) blad "Zła pauza." ;; esac
  case $PROBY in *[!0-9]*) blad "Zła liczba prób." ;; esac
  case $SRV in
    /srv|*wdroz-test/srv) ;;
    *) blad "Zły katalog na serwerze." ;;
  esac
}

sprawdz_sciezke() {
  sciezka=$1
  # Zwykła spacja jest dozwolona: polecenie ssh jest jednym tekstem.
  # Nowa linia rozcięłaby listę argumentów, dwie kropki wychodzą z katalogu.
  case $sciezka in
    *..*|*'
'*) return 1 ;;
  esac
  case $sciezka in
    /srv|/srv/*|*wdroz-test/srv|*wdroz-test/srv/*) return 0 ;;
  esac
  return 1
}

# $1 odczyt|zmiana  $2 opis  dalej argumenty zdalne. Skrypt przychodzi na stdin.
# OpenSSH skleja argumenty spacją, a powłoka na serwerze czyta je od nowa.
# Dlatego ssh dostaje dokładnie jedno polecenie, każdy kawałek w apostrofach.
na_serwerze() {
  rodzaj=$1
  opis=$2
  shift 2
  if [ "$SUCHY" = 1 ] && [ "$rodzaj" = zmiana ]; then
    printf '%s\n' "suchy: $opis"
    cat >/dev/null
    return 0
  fi
  ssh -T "$SERWER" "$(zloz_polecenie sh -s -- "$@")"
}

na_serwerze_c() {
  rodzaj=$1
  opis=$2
  skrypt=$3
  shift 3
  if [ "$SUCHY" = 1 ] && [ "$rodzaj" = zmiana ]; then
    printf '%s\n' "suchy: $opis"
    cat >/dev/null
    return 0
  fi
  ssh -T "$SERWER" "$(zloz_polecenie sh -c "$skrypt" "$@")"
}

skrot_katalogu() {
  sh "$KATALOG_SKRYPTU/skrot.sh" "$1"
}

skrot_pliku() {
  if [ ! -f "$1" ]; then
    printf '%s\n' BRAK
    return 0
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

skrot_zdalnego_katalogu() {
  if ! sprawdz_sciezke "$1"; then
    blad "Zła ścieżka na serwerze."
  fi
  na_serwerze odczyt "skrót plików" "$1" < "$KATALOG_SKRYPTU/skrot.sh"
}

skrot_zdalnego_pliku() {
  if ! sprawdz_sciezke "$1"; then
    blad "Zła ścieżka na serwerze."
  fi
  na_serwerze odczyt "skrót pliku" "$1" <<'EOF'
set -eu
plik=$1
if [ ! -f "$plik" ]; then
  printf '%s\n' BRAK
  exit 0
fi
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "$plik" | awk '{print $1}'
else
  shasum -a 256 "$plik" | awk '{print $1}'
fi
EOF
}

wykryj_tar() {
  proba=$(mktemp -d)
  if COPYFILE_DISABLE=1 tar --no-mac-metadata -cf "$proba/p.tar" -C "$proba" . >/dev/null 2>&1; then
    TAR_EXTRA=--no-mac-metadata
  fi
  rm -rf "$proba"
}

tar_wykonaj() {
  if [ -n "$TAR_EXTRA" ]; then
    COPYFILE_DISABLE=1 tar "$TAR_EXTRA" "$@"
  else
    COPYFILE_DISABLE=1 tar "$@"
  fi
}

zrodlo_gry() {
  case $1 in
    statki) printf '%s\n' "$KORZEN/statki" ;;
    sudoku) printf '%s\n' "$KORZEN/sudoku" ;;
    start) printf '%s\n' "$KORZEN/start" ;;
    *) return 1 ;;
  esac
}

katalog_gry() {
  case $1 in
    statki) printf '%s\n' "$SRV/statki" ;;
    podglad-statki) printf '%s\n' "$SRV/podglad/statki" ;;
    sudoku) printf '%s\n' "$SRV/sudoku" ;;
    start) printf '%s\n' "$SRV/start" ;;
    *) return 1 ;;
  esac
}

rodzaj_gry() {
  case $1 in
    statki|podglad-statki) printf '%s\n' node ;;
    sudoku|start) printf '%s\n' pliki ;;
    *) return 1 ;;
  esac
}

port_wewnetrzny() {
  case $1 in
    statki) printf '%s\n' 8081 ;;
    podglad-statki) printf '%s\n' 8090 ;;
    *) return 1 ;;
  esac
}

port_publiczny_gry() {
  case $1 in
    statki) printf '%s\n' "$PORT_PUBLICZNY" ;;
    podglad-statki) printf '%s\n' "$PORT_PODGLAD" ;;
    sudoku) printf '%s\n' "$PORT_SUDOKU" ;;
    start) printf '%s\n' "$PORT_START" ;;
    *) return 1 ;;
  esac
}

przygotuj_ladunek() {
  gra=$1
  zrodlo=$(zrodlo_gry "$gra")
  ladunek=$PRACA/ladunek-$gra
  rm -rf "$ladunek"
  mkdir -p "$ladunek"
  tar_wykonaj \
    --exclude=.git \
    --exclude=.DS_Store \
    --exclude=.claude \
    --exclude=wdrozenie \
    --exclude=CLAUDE.local.md \
    --exclude=mise.local.toml \
    --exclude='*.local.md' \
    --exclude='*.local.toml' \
    --exclude='*.pem' \
    --exclude='*.key' \
    --exclude=.env \
    --exclude=test.js \
    --exclude=testy.js \
    --exclude=porty.js \
    -cf "$PRACA/zrodlo-$gra.tar" -C "$zrodlo" .
  tar -xf "$PRACA/zrodlo-$gra.tar" -C "$ladunek"
  if [ -f "$ladunek/test.js" ] || [ -f "$ladunek/testy.js" ] || [ -d "$ladunek/.git" ] || [ -d "$ladunek/wdrozenie" ] || [ -f "$ladunek/mise.local.toml" ]; then
    blad "Paczka zawiera pliki, które miały zostać w domu."
  fi
  if [ "$gra" = sudoku ]; then
    (cd "$KORZEN/sudoku" && node wstaw-wersje.js "$ladunek") >&2
  fi
  if [ "$gra" = start ]; then
    printf '%s\n' "var PORTY = { statki: ${PORT_STATKI}, sudoku: ${PORT_SUDOKU} };" > "$ladunek/porty.js"
  fi
  if [ ! -f "$ladunek/index.html" ] && [ ! -f "$ladunek/serwer.js" ]; then
    blad "Paczka gry jest pusta."
  fi
  printf '%s\n' "$ladunek"
}

skrot_plikow_serwera() {
  katalog=$1
  {
    for nazwa_pliku in serwer.js zasady.js; do
      if [ -f "$katalog/$nazwa_pliku" ]; then
        printf '%s\n' "PLIK $nazwa_pliku"
        cat "$katalog/$nazwa_pliku"
      else
        printf '%s\n' "BRAK $nazwa_pliku"
      fi
    done
  } | skrot_pliku_ze_strumienia
}

skrot_pliku_ze_strumienia() {
  tym=$PRACA/strumien
  cat > "$tym"
  skrot_pliku "$tym"
}

wyslij_pliki() {
  gra=$1
  ladunek=$2
  cel=$(katalog_gry "$gra")
  bak=$SRV/$gra.bak-wdroz-$TS
  arch=$PRACA/$gra.tar.gz
  zdalny=$SRV/.wdroz-praca/ladunek-$gra-$TS.tar.gz
  etap=$SRV/.wdroz-praca/nowe-$gra-$TS
  if ! sprawdz_sciezke "$cel" || ! sprawdz_sciezke "$bak" || ! sprawdz_sciezke "$zdalny" || ! sprawdz_sciezke "$etap"; then
    blad "Zła ścieżka na serwerze."
  fi
  lokalny=$(skrot_katalogu "$ladunek")
  zdalny_skrot=$(skrot_zdalnego_katalogu "$cel")
  if [ "$lokalny" = "$zdalny_skrot" ]; then
    printf '%s\n' "$gra: pliki bez zmian"
    OSTATNI_CEL=
    return 0
  fi
  if [ "$SUCHY" = 1 ]; then
    printf '%s\n' "suchy: $gra — wysłałbym pliki i zrobił kopię"
    OSTATNI_CEL=
    return 0
  fi
  tar_wykonaj -czf "$arch" -C "$ladunek" .
  # Ścieżka idzie jako $1 w jednym poleceniu ssh. Cudzysłów w skrypcie jest celowy.
  # shellcheck disable=SC2016
  na_serwerze_c zmiana "katalog roboczy" \
    'mkdir -p -- "$1"' \
    sh "$SRV/.wdroz-praca" </dev/null
  # shellcheck disable=SC2016
  na_serwerze_c zmiana "paczka plików" \
    'cat > "$1"' \
    sh "$zdalny" < "$arch"
  wynik=$(na_serwerze zmiana "rozpakowuję $gra" "$cel" "$bak" "$zdalny" "$etap" <<'EOF'
set -eu
cel=$1
bak=$2
arch=$3
etap=$4
case $cel in
  /srv/statki|/srv/sudoku|/srv/start) ;;
  *wdroz-test/srv/statki|*wdroz-test/srv/sudoku|*wdroz-test/srv/start) ;;
  *) printf '%s\n' "Zła ścieżka." >&2; exit 1 ;;
esac
rm -rf "$etap"
mkdir -p "$etap"
if ! tar -xzf "$arch" -C "$etap" --no-same-owner; then
  rm -rf "$etap"
  exit 1
fi
chmod -R u=rwX,go=rX "$etap"
if [ -d "$cel" ]; then
  if ! chown -R --reference="$cel" "$etap" 2>/dev/null; then
    wlasciciel=$(stat -c '%u:%g' "$cel")
    chown -R "$wlasciciel" "$etap"
  fi
else
  chown -R "$(id -u):$(id -g)" "$etap"
fi
mkdir -p "$cel"
mial=0
if [ -n "$(ls -A "$cel" 2>/dev/null || true)" ]; then
  mial=1
  rm -rf "$bak"
  mkdir -p "$bak"
  cp -a "$cel"/. "$bak"/
fi
cp -a "$etap"/. "$cel"/
( cd "$cel" && find . ! -type d -print | LC_ALL=C sort ) > "${etap}.lista-cel"
( cd "$etap" && find . ! -type d -print | LC_ALL=C sort ) > "${etap}.lista-nowa"
while IFS= read -r plik || [ -n "$plik" ]; do
  [ -n "$plik" ] || continue
  if ! grep -Fxq "$plik" "${etap}.lista-nowa"; then
    rm -f "$cel/$plik"
  fi
done < "${etap}.lista-cel"
rm -rf "$etap" "${etap}.lista-cel" "${etap}.lista-nowa" "$arch"
printf '%s\n' "OK $mial"
EOF
)
  case $wynik in
    "OK 0"|"OK 1") ;;
    *) blad "$gra: nie udało się wysłać plików." ;;
  esac
  OSTATNI_CEL=$cel
  OSTATNI_BAK=$bak
  OSTATNI_MIAL=${wynik#OK }
  printf '%s|%s|%s|%s\n' "$gra" "$cel" "$bak" "$OSTATNI_MIAL" >> "$PRACA/wyslane"
  printf '%s\n' "$gra: pliki wysłane, kopia ${gra}.bak-wdroz-$TS"
}

przywroc_pliki() {
  cel=$1
  bak=$2
  mial=$3
  if [ "$SUCHY" = 1 ] || [ -z "$cel" ]; then
    return 0
  fi
  na_serwerze zmiana "przywracam pliki" "$cel" "$bak" "$mial" <<'EOF'
set -eu
cel=$1
bak=$2
mial=$3
case $cel in
  /srv/statki|/srv/sudoku|/srv/start) ;;
  *wdroz-test/srv/statki|*wdroz-test/srv/sudoku|*wdroz-test/srv/start) ;;
  *) printf '%s\n' "Zła ścieżka." >&2; exit 1 ;;
esac
if [ "$mial" = 1 ] && [ -d "$bak" ]; then
  cp -a "$bak"/. "$cel"/
  ( cd "$cel" && find . ! -type d -print | LC_ALL=C sort ) > "${bak}.lista-cel"
  ( cd "$bak" && find . ! -type d -print | LC_ALL=C sort ) > "${bak}.lista-bak"
  while IFS= read -r plik || [ -n "$plik" ]; do
    [ -n "$plik" ] || continue
    if ! grep -Fxq "$plik" "${bak}.lista-bak"; then
      rm -f "$cel/$plik"
    fi
  done < "${bak}.lista-cel"
  rm -f "${bak}.lista-cel" "${bak}.lista-bak"
else
  find "$cel" -mindepth 1 -delete
fi
printf '%s\n' OK
EOF
}

odczyt_kontenera() {
  nazwa=$1
  case $nazwa in
    statki|caddy|podglad-statki) ;;
    *) blad "Zła nazwa kontenera." ;;
  esac
  na_serwerze odczyt "stan kontenera" "$nazwa" <<'EOF'
set -eu
nazwa=$1
case $nazwa in
  statki|caddy|podglad-statki) ;;
  *) printf '%s\n' "Zła nazwa." >&2; exit 1 ;;
esac
if ! linia=$(docker inspect -f '{{.State.Running}}|{{.State.Restarting}}|{{.State.Status}}|{{.HostConfig.Memory}}|{{.HostConfig.MemorySwap}}|{{index .Config.Labels "gry.uruchomienie"}}|{{index .Config.Labels "gry.pliki"}}' "$nazwa" 2>/dev/null); then
  printf '%s\n' BRAK
  exit 0
fi
printf '%s\n' "$linia"
EOF
}

zapisz_argument() {
  printf '%s\n' "$1" >> "$2"
}

lista_argumentow_node() {
  nazwa=$1
  port_wew=$2
  adres=$3
  katalog_host=$4
  pam=$5
  swap=$6
  hash_run=$7
  hash_pliki=$8
  lista=$9
  : > "$lista"
  zapisz_argument -d "$lista"
  zapisz_argument --name "$lista"
  zapisz_argument "$nazwa" "$lista"
  zapisz_argument --network "$lista"
  zapisz_argument gry "$lista"
  zapisz_argument --restart "$lista"
  zapisz_argument unless-stopped "$lista"
  zapisz_argument --memory "$lista"
  zapisz_argument "$pam" "$lista"
  zapisz_argument --memory-swap "$lista"
  zapisz_argument "$swap" "$lista"
  zapisz_argument --read-only "$lista"
  zapisz_argument --tmpfs "$lista"
  zapisz_argument /tmp "$lista"
  zapisz_argument --cap-drop=ALL "$lista"
  zapisz_argument --security-opt "$lista"
  zapisz_argument no-new-privileges "$lista"
  zapisz_argument -u "$lista"
  zapisz_argument node "$lista"
  zapisz_argument -e "$lista"
  zapisz_argument "PORT=$port_wew" "$lista"
  zapisz_argument -e "$lista"
  zapisz_argument "PUBLICZNY_ADRES=$adres" "$lista"
  zapisz_argument -v "$lista"
  zapisz_argument "$katalog_host:/app:ro" "$lista"
  zapisz_argument -w "$lista"
  zapisz_argument /app "$lista"
  zapisz_argument --label "$lista"
  zapisz_argument "gry.nazwa=$nazwa" "$lista"
  zapisz_argument --label "$lista"
  zapisz_argument "gry.uruchomienie=$hash_run" "$lista"
  zapisz_argument --label "$lista"
  zapisz_argument "gry.pliki=$hash_pliki" "$lista"
  zapisz_argument --label "$lista"
  zapisz_argument "gry.probuje=$hash_run" "$lista"
}

lista_argumentow_caddy() {
  pam=$1
  swap=$2
  hash_run=$3
  lista=$4
  : > "$lista"
  zapisz_argument -d "$lista"
  zapisz_argument --name "$lista"
  zapisz_argument caddy "$lista"
  zapisz_argument --network "$lista"
  zapisz_argument gry "$lista"
  zapisz_argument --restart "$lista"
  zapisz_argument unless-stopped "$lista"
  zapisz_argument --memory "$lista"
  zapisz_argument "$pam" "$lista"
  zapisz_argument --memory-swap "$lista"
  zapisz_argument "$swap" "$lista"
  zapisz_argument -p "$lista"
  zapisz_argument 80:80 "$lista"
  zapisz_argument -p "$lista"
  zapisz_argument "$PORT_START:$PORT_START" "$lista"
  zapisz_argument -p "$lista"
  zapisz_argument "$PORT_PUBLICZNY:$PORT_PUBLICZNY" "$lista"
  zapisz_argument -p "$lista"
  zapisz_argument "$PORT_SUDOKU:$PORT_SUDOKU" "$lista"
  zapisz_argument -p "$lista"
  zapisz_argument "$PORT_PODGLAD:$PORT_PODGLAD" "$lista"
  zapisz_argument -e "$lista"
  zapisz_argument "DOMENA=$DOMENA" "$lista"
  zapisz_argument -e "$lista"
  zapisz_argument "PORT_START=$PORT_START" "$lista"
  zapisz_argument -e "$lista"
  zapisz_argument "PORT_PUBLICZNY=$PORT_PUBLICZNY" "$lista"
  zapisz_argument -e "$lista"
  zapisz_argument "PORT_SUDOKU=$PORT_SUDOKU" "$lista"
  zapisz_argument -e "$lista"
  zapisz_argument "PORT_PODGLAD=$PORT_PODGLAD" "$lista"
  zapisz_argument -v "$lista"
  zapisz_argument "$SRV/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" "$lista"
  zapisz_argument -v "$lista"
  zapisz_argument caddy_data:/data "$lista"
  zapisz_argument -v "$lista"
  zapisz_argument caddy_config:/config "$lista"
  zapisz_argument -v "$lista"
  zapisz_argument "$SRV/sudoku:/srv/sudoku:ro" "$lista"
  zapisz_argument -v "$lista"
  zapisz_argument "$SRV/start:/srv/start:ro" "$lista"
  zapisz_argument --label "$lista"
  zapisz_argument gry.nazwa=caddy "$lista"
  zapisz_argument --label "$lista"
  zapisz_argument "gry.uruchomienie=$hash_run" "$lista"
  zapisz_argument --label "$lista"
  zapisz_argument gry.pliki=- "$lista"
  zapisz_argument --label "$lista"
  zapisz_argument "gry.probuje=$hash_run" "$lista"
}

tekst_node() {
  {
    printf '%s\n' "nazwa=$1"
    printf '%s\n' "obraz=node:22-alpine"
    printf '%s\n' "polecenie=node serwer.js"
    printf '%s\n' "siec=gry"
    printf '%s\n' "restart=unless-stopped"
    printf '%s\n' "pamiec=$2"
    printf '%s\n' "swap=$3"
    printf '%s\n' "tylko-odczyt=1"
    printf '%s\n' "tmpfs=/tmp"
    printf '%s\n' "cap-drop=ALL"
    printf '%s\n' "no-new-privileges=1"
    printf '%s\n' "uzytkownik=node"
    printf '%s\n' "port-wew=$4"
    printf '%s\n' "adres=$5"
    printf '%s\n' "montowanie=$6:/app:ro"
    printf '%s\n' "katalog=/app"
  } | skrot_pliku_ze_strumienia
}

tekst_caddy() {
  {
    printf '%s\n' "nazwa=caddy"
    printf '%s\n' "obraz=caddy:2-alpine"
    printf '%s\n' "siec=gry"
    printf '%s\n' "restart=unless-stopped"
    printf '%s\n' "pamiec=$1"
    printf '%s\n' "swap=$2"
    printf '%s\n' "port=80:80"
    printf '%s\n' "port=$PORT_START:$PORT_START"
    printf '%s\n' "port=$PORT_PUBLICZNY:$PORT_PUBLICZNY"
    printf '%s\n' "port=$PORT_SUDOKU:$PORT_SUDOKU"
    printf '%s\n' "port=$PORT_PODGLAD:$PORT_PODGLAD"
    printf '%s\n' "env=DOMENA=$DOMENA"
    printf '%s\n' "env=PORT_START=$PORT_START"
    printf '%s\n' "env=PORT_PUBLICZNY=$PORT_PUBLICZNY"
    printf '%s\n' "env=PORT_SUDOKU=$PORT_SUDOKU"
    printf '%s\n' "env=PORT_PODGLAD=$PORT_PODGLAD"
    printf '%s\n' "montowanie=$SRV/caddy/Caddyfile:/etc/caddy/Caddyfile:ro"
    printf '%s\n' "montowanie=caddy_data:/data"
    printf '%s\n' "montowanie=caddy_config:/config"
    printf '%s\n' "montowanie=$SRV/sudoku:/srv/sudoku:ro"
    printf '%s\n' "montowanie=$SRV/start:/srv/start:ro"
  } | skrot_pliku_ze_strumienia
}

uruchom_kontener() {
  nazwa=$1
  obraz=$2
  lista=$3
  set --
  while IFS= read -r arg || [ -n "$arg" ]; do
    [ -n "$arg" ] || continue
    set -- "$@" "$arg"
  done < "$lista"
  wynik=$(na_serwerze zmiana "odtwarzam kontener" "$nazwa" "$obraz" "$PAUZA" "$PROBY" "$HASH_RUN" -- "$@" <<'EOF' || true
set -eu
nazwa=$1
obraz=$2
pauza=$3
proby=$4
hash_run=$5
shift 5
if [ "$1" != "--" ]; then
  printf '%s\n' "Złe polecenie." >&2
  exit 1
fi
shift
case $nazwa in
  statki|caddy|podglad-statki) ;;
  *) printf '%s\n' "Zła nazwa." >&2; exit 1 ;;
esac
case $obraz in
  node:22-alpine|caddy:2-alpine) ;;
  *) printf '%s\n' "Zły obraz." >&2; exit 1 ;;
esac
case $pauza in *[!0-9]*) exit 1 ;; esac
case $proby in *[!0-9]*) exit 1 ;; esac
zgodna=0
poprzedni_arg=
for arg in "$@"; do
  if [ "$poprzedni_arg" = "--name" ] && [ "$arg" = "$nazwa" ]; then
    zgodna=1
  fi
  poprzedni_arg=$arg
done
if [ "$zgodna" -ne 1 ]; then
  printf '%s\n' "Nazwa kontenera się nie zgadza." >&2
  exit 1
fi
docker network inspect gry >/dev/null 2>&1 || docker network create gry >/dev/null
if docker inspect "${nazwa}.gry-poprzedni" >/dev/null 2>&1; then
  if docker inspect "$nazwa" >/dev/null 2>&1; then
    docker rm -f "${nazwa}.gry-poprzedni" >/dev/null 2>&1 || true
  else
    docker rename "${nazwa}.gry-poprzedni" "$nazwa"
    docker start "$nazwa" >/dev/null 2>&1 || true
  fi
fi
byl=0
if docker inspect "$nazwa" >/dev/null 2>&1; then
  byl=1
  docker stop -t 5 "$nazwa" >/dev/null 2>&1 || true
  docker rename "$nazwa" "${nazwa}.gry-poprzedni"
fi
if [ "$obraz" = "node:22-alpine" ]; then
  if ! docker run "$@" "$obraz" node serwer.js >/dev/null; then
    if [ "$byl" -eq 1 ]; then
      docker rename "${nazwa}.gry-poprzedni" "$nazwa" >/dev/null 2>&1 || true
      docker start "$nazwa" >/dev/null 2>&1 || true
    fi
    printf '%s\n' CHORY
    exit 1
  fi
else
  if ! docker run "$@" "$obraz" >/dev/null; then
    if [ "$byl" -eq 1 ]; then
      docker rename "${nazwa}.gry-poprzedni" "$nazwa" >/dev/null 2>&1 || true
      docker start "$nazwa" >/dev/null 2>&1 || true
    fi
    printf '%s\n' CHORY
    exit 1
  fi
fi
ok=0
i=0
while [ "$i" -lt "$proby" ]; do
  if ! linia=$(docker inspect -f '{{.State.Running}}|{{.State.Restarting}}|{{.State.Status}}|{{.HostConfig.Memory}}|{{.HostConfig.MemorySwap}}|{{index .Config.Labels "gry.uruchomienie"}}|{{index .Config.Labels "gry.pliki"}}' "$nazwa" 2>/dev/null); then
    linia=BRAK
  fi
  running=$(printf '%s\n' "$linia" | cut -d'|' -f1)
  restarting=$(printf '%s\n' "$linia" | cut -d'|' -f2)
  status=$(printf '%s\n' "$linia" | cut -d'|' -f3)
  if [ "$running" = true ] && [ "$restarting" = false ] && [ "$status" = running ]; then
    ok=$((ok + 1))
  else
    ok=0
  fi
  if [ "$ok" -ge 2 ]; then
    break
  fi
  i=$((i + 1))
  if [ "$pauza" -gt 0 ]; then
    sleep "$pauza"
  fi
done
hash_teraz=$(printf '%s\n' "$linia" | cut -d'|' -f6)
if [ "$ok" -lt 2 ] || [ "$hash_teraz" != "$hash_run" ]; then
  docker rm -f "$nazwa" >/dev/null 2>&1 || true
  if [ "$byl" -eq 1 ]; then
    docker rename "${nazwa}.gry-poprzedni" "$nazwa"
    docker start "$nazwa" >/dev/null 2>&1 || true
  fi
  printf '%s\n' CHORY
  exit 1
fi
printf '%s\n' ZDROWY
EOF
)
  if [ -z "$wynik" ]; then
    wynik=CHORY
  fi
  printf '%s\n' "$wynik"
}

trzeba_odtworzyc() {
  nazwa=$1
  hash_run=$2
  hash_pliki=$3
  stan=$(odczyt_kontenera "$nazwa")
  if [ "$stan" = BRAK ]; then
    return 0
  fi
  running=$(printf '%s\n' "$stan" | cut -d'|' -f1)
  hash_z=$(printf '%s\n' "$stan" | cut -d'|' -f6)
  pliki_z=$(printf '%s\n' "$stan" | cut -d'|' -f7)
  if [ "$running" != true ] || [ "$hash_z" != "$hash_run" ] || [ "$pliki_z" != "$hash_pliki" ]; then
    return 0
  fi
  return 1
}

uzgodnij_node() {
  gra=$1
  ladunek=$2
  pam=$(limit_pamieci "$gra")
  swap=$(limit_swapu "$gra")
  port_wew=$(port_wewnetrzny "$gra")
  port_pub=$(port_publiczny_gry "$gra")
  katalog_host=$(katalog_gry "$gra")
  adres="https://${DOMENA}:${port_pub}"
  HASH_RUN=$(tekst_node "$gra" "$pam" "$swap" "$port_wew" "$adres" "$katalog_host")
  HASH_PLIKI=$(skrot_plikow_serwera "$ladunek")
  if trzeba_odtworzyc "$gra" "$HASH_RUN" "$HASH_PLIKI"; then
    if [ "$SUCHY" = 1 ]; then
      printf '%s\n' "suchy: $gra — odtworzyłbym kontener, pamięć ${pam}/${swap}"
      return 0
    fi
    lista=$PRACA/args-$gra
    lista_argumentow_node "$gra" "$port_wew" "$adres" "$katalog_host" "$pam" "$swap" "$HASH_RUN" "$HASH_PLIKI" "$lista"
    wynik_kontenera=$(uruchom_kontener "$gra" node:22-alpine "$lista")
    if [ "$wynik_kontenera" != ZDROWY ]; then
      printf '%s\n' "$gra: kontener nie wstał. Przywracam poprzedni kontener i pliki." >&2
      przywroc_pliki "$OSTATNI_CEL" "$OSTATNI_BAK" "$OSTATNI_MIAL"
      exit 1
    fi
    printf '%s\n' "$gra" >> "$PRACA/odtworzone"
    printf '%s\n' "$gra: kontener odtworzony, pamięć ${pam}/${swap}"
  else
    printf '%s\n' "$gra: kontener bez zmian, pamięć ${pam}/${swap}"
  fi
}

uzgodnij_podglad() {
  gra=podglad-statki
  OSTATNI_CEL=
  OSTATNI_BAK=
  OSTATNI_MIAL=0
  printf '%s\n' "podglad-statki: plików w /srv/podglad/statki nie ruszam"
  pam=$(limit_pamieci "$gra")
  swap=$(limit_swapu "$gra")
  port_wew=$(port_wewnetrzny "$gra")
  port_pub=$(port_publiczny_gry "$gra")
  katalog_host=$(katalog_gry "$gra")
  adres="https://${DOMENA}:${port_pub}"
  HASH_RUN=$(tekst_node "$gra" "$pam" "$swap" "$port_wew" "$adres" "$katalog_host")
  HASH_PLIKI=-
  if trzeba_odtworzyc "$gra" "$HASH_RUN" "$HASH_PLIKI"; then
    if [ "$SUCHY" = 1 ]; then
      printf '%s\n' "suchy: $gra — odtworzyłbym kontener, pamięć ${pam}/${swap}"
      return 0
    fi
    lista=$PRACA/args-$gra
    lista_argumentow_node "$gra" "$port_wew" "$adres" "$katalog_host" "$pam" "$swap" "$HASH_RUN" "$HASH_PLIKI" "$lista"
    wynik_kontenera=$(uruchom_kontener "$gra" node:22-alpine "$lista")
    if [ "$wynik_kontenera" != ZDROWY ]; then
      printf '%s\n' "$gra: kontener nie wstał. Przywracam poprzedni kontener." >&2
      exit 1
    fi
    printf '%s\n' "$gra" >> "$PRACA/odtworzone"
    printf '%s\n' "$gra: kontener odtworzony, pamięć ${pam}/${swap}"
  else
    printf '%s\n' "$gra: kontener bez zmian, pamięć ${pam}/${swap}"
  fi
}

bez_opcji_globalnych() {
  awk '
    BEGIN { pomijaj = 0; po = 0 }
    po { print; next }
    pomijaj && $0 == "}" { pomijaj = 0; po = 1; next }
    pomijaj { next }
    $0 == "{" { pomijaj = 1; next }
    { print }
  ' "$1"
}

opcje_globalne() {
  awk '
    $0 == "{" { p = 1 }
    p { print }
    p && $0 == "}" { exit }
  ' "$1"
}

zloz_caddyfile() {
  cel=$PRACA/Caddyfile
  statki_plik=$KORZEN/statki/wdrozenie/Caddyfile
  {
    printf '%s\n' "# Złożone przez wdrozenie/wdroz.sh. Następne wdrożenie nadpisze ten plik."
    opcje_globalne "$statki_plik"
    printf '\n'
    for blok in statki sudoku start podglad; do
      case $blok in
        statki) zrodlo=$KORZEN/statki/wdrozenie/Caddyfile; znacznik=statki ;;
        sudoku) zrodlo=$KORZEN/sudoku/wdrozenie/Caddyfile; znacznik=sudoku ;;
        start) zrodlo=$KORZEN/start/wdrozenie/Caddyfile; znacznik=start ;;
        podglad) zrodlo=$KORZEN/statki/wdrozenie/Caddyfile.podglad; znacznik=podglad-statki ;;
      esac
      printf '%s\n' "# BEGIN $znacznik"
      bez_opcji_globalnych "$zrodlo"
      printf '%s\n' "# END $znacznik"
      printf '\n'
    done
  } > "$cel"
  printf '%s\n' "$cel"
}

zapisz_caddyfile() {
  lokalny=$1
  cel=$SRV/caddy/Caddyfile
  bak=$SRV/caddy.bak-wdroz-$TS
  if ! sprawdz_sciezke "$cel" || ! sprawdz_sciezke "$bak"; then
    blad "Zła ścieżka na serwerze."
  fi
  skrot_l=$(skrot_pliku "$lokalny")
  skrot_z=$(skrot_zdalnego_pliku "$cel")
  if [ "$skrot_l" = "$skrot_z" ]; then
    printf '%s\n' "caddy: ustawienia bez zmian"
    CADDY_ZMIENIONY=0
    return 0
  fi
  if [ "$SUCHY" = 1 ]; then
    printf '%s\n' "suchy: caddy — zapisałbym ustawienia (z kopią)"
    CADDY_ZMIENIONY=1
    return 0
  fi
  {
    cat <<EOF
set -eu
cel=$(zacytuj "$cel")
bak=$(zacytuj "$bak")
mkdir -p "\$(dirname "\$cel")" "\$bak"
if [ -f "\$cel" ]; then
  cp -a "\$cel" "\$bak/Caddyfile"
fi
cat > "\$cel.tmp" << 'WDROZ_KONIEC_CADDYFILE_8f3a'
EOF
    cat "$lokalny"
    cat <<'EOF'
WDROZ_KONIEC_CADDYFILE_8f3a
if [ -f "$cel" ]; then
  cat "$cel.tmp" > "$cel"
else
  mv "$cel.tmp" "$cel"
fi
rm -f "$cel.tmp"
printf '%s\n' OK
EOF
  } > "$PRACA/zapis-caddy.sh"
  wynik=$(na_serwerze zmiana "zapisuję ustawienia caddy" < "$PRACA/zapis-caddy.sh")
  if [ "$wynik" != OK ]; then
    blad "Nie udało się zapisać ustawień caddy."
  fi
  CADDY_ZMIENIONY=1
  CADDY_BAK=$bak
  printf '%s\n' "caddy: ustawienia zapisane, kopia caddy.bak-wdroz-$TS"
}

przywroc_caddyfile() {
  if [ "$SUCHY" = 1 ] || [ -z "${CADDY_BAK:-}" ]; then
    return 0
  fi
  na_serwerze zmiana "przywracam ustawienia caddy" "$SRV/caddy/Caddyfile" "$CADDY_BAK" <<'EOF'
set -eu
cel=$1
bak=$2
if [ -f "$bak/Caddyfile" ]; then
  cat "$bak/Caddyfile" > "$cel"
elif [ -f "$cel" ]; then
  rm -f "$cel"
fi
printf '%s\n' OK
EOF
}

przeladuj_caddy() {
  if [ "$SUCHY" = 1 ]; then
    printf '%s\n' "suchy: caddy — przeładowałbym ustawienia"
    return 0
  fi
  if na_serwerze zmiana "przeładowuję caddy" <<'EOF'
set -eu
docker exec caddy caddy reload --config /etc/caddy/Caddyfile >/dev/null
EOF
  then
    printf '%s\n' "caddy: ustawienia przeładowane"
    return 0
  fi
  printf '%s\n' "caddy: przeładowanie nie wyszło. Przywracam poprzednie ustawienia." >&2
  przywroc_caddyfile
  na_serwerze zmiana "wracam do starych ustawień caddy" <<'EOF' || true
set -eu
docker exec caddy caddy reload --config /etc/caddy/Caddyfile >/dev/null
EOF
  exit 1
}

uzgodnij_caddy() {
  pam=$(limit_pamieci caddy)
  swap=$(limit_swapu caddy)
  HASH_RUN=$(tekst_caddy "$pam" "$swap")
  HASH_PLIKI=-
  if trzeba_odtworzyc caddy "$HASH_RUN" "$HASH_PLIKI"; then
    if [ "$SUCHY" = 1 ]; then
      printf '%s\n' "suchy: caddy — odtworzyłbym kontener, pamięć ${pam}/${swap}"
      return 0
    fi
    lista=$PRACA/args-caddy
    lista_argumentow_caddy "$pam" "$swap" "$HASH_RUN" "$lista"
    wynik_kontenera=$(uruchom_kontener caddy caddy:2-alpine "$lista" || true)
    if [ "$wynik_kontenera" != ZDROWY ]; then
      printf '%s\n' "caddy: kontener nie wstał. Przywracam poprzedni kontener i ustawienia." >&2
      przywroc_caddyfile
      exit 1
    fi
    printf '%s\n' caddy >> "$PRACA/odtworzone"
    printf '%s\n' "caddy: kontener odtworzony, pamięć ${pam}/${swap}"
  elif [ "$CADDY_ZMIENIONY" -eq 1 ]; then
    przeladuj_caddy
  else
    printf '%s\n' "caddy: kontener bez zmian, pamięć ${pam}/${swap}"
  fi
}

sprawdz_http() {
  gra=$1
  port=$(port_publiczny_gry "$gra")
  if [ "$SUCHY" = 1 ]; then
    printf '%s\n' "suchy: $gra — sprawdziłbym HTTP"
    return 0
  fi
  i=0
  kod=000
  while [ "$i" -lt "$HTTP_PROBY" ]; do
    kod=$(na_serwerze odczyt "sprawdzam http" "$DOMENA" "$port" "$LAN_IP" <<'EOF'
set -eu
domena=$1
port=$2
ip=$3
url="https://${domena}:${port}/"
if command -v curl >/dev/null 2>&1; then
  kod=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 --resolve "${domena}:${port}:${ip}" "$url" 2>/dev/null) || kod=000
  printf '%s\n' "$kod"
  exit 0
fi
if ! command -v openssl >/dev/null 2>&1; then
  printf '%s\n' 000
  exit 0
fi
zapytanie=$(printf 'GET / HTTP/1.1\r\nHost: %s:%s\r\nConnection: close\r\n\r\n' "$domena" "$port")
linia=$(printf '%s' "$zapytanie" | openssl s_client -connect "${ip}:${port}" -servername "$domena" -quiet 2>/dev/null | head -n 1 || true)
kod=$(printf '%s\n' "$linia" | awk '{print $2}')
case $kod in
  ''|*[!0-9]*) kod=000 ;;
esac
printf '%s\n' "$kod"
EOF
)
    if [ "$kod" = 200 ]; then
      break
    fi
    i=$((i + 1))
    if [ "$PAUZA" -gt 0 ]; then
      sleep "$PAUZA"
    fi
  done
  if [ "$kod" != 200 ]; then
    printf '%s\n' "$gra: HTTP $kod"
    return 1
  fi
  printf '%s\n' "$gra: HTTP 200"
}

sprawdz_pamiec() {
  nazwa=$1
  pam=$(limit_pamieci "$nazwa")
  swap=$(limit_swapu "$nazwa")
  oczekiwane=$(na_bajty "$pam")
  oczekiwane_swap=$(na_bajty "$swap")
  if [ "$SUCHY" = 1 ]; then
    printf '%s\n' "suchy: $nazwa — sprawdziłbym pamięć ${pam}/${swap}"
    return 0
  fi
  stan=$(odczyt_kontenera "$nazwa")
  if [ "$stan" = BRAK ]; then
    printf '%s\n' "$nazwa: kontenera nie ma"
    return 1
  fi
  mam=$(printf '%s\n' "$stan" | cut -d'|' -f4)
  mam_swap=$(printf '%s\n' "$stan" | cut -d'|' -f5)
  if [ "$mam" != "$oczekiwane" ] || [ "$mam_swap" != "$oczekiwane_swap" ]; then
    printf '%s\n' "$nazwa: pamięć $mam/$mam_swap, oczekiwane ${pam}/${swap}"
    return 1
  fi
  printf '%s\n' "$nazwa: pamięć ${pam}/${swap}"
}

gra_w_liscie() {
  case " $LISTA " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

przywroc_kontener() {
  nazwa=$1
  case $nazwa in
    statki|caddy|podglad-statki) ;;
    *) blad "Zła nazwa kontenera." ;;
  esac
  na_serwerze zmiana "przywracam kontener" "$nazwa" <<'EOF'
set -eu
nazwa=$1
case $nazwa in
  statki|caddy|podglad-statki) ;;
  *) printf '%s\n' "Zła nazwa." >&2; exit 1 ;;
esac
if docker inspect "${nazwa}.gry-poprzedni" >/dev/null 2>&1; then
  docker rm -f "$nazwa" >/dev/null 2>&1 || true
  docker rename "${nazwa}.gry-poprzedni" "$nazwa"
  docker start "$nazwa" >/dev/null 2>&1 || true
else
  docker rm -f "$nazwa" >/dev/null 2>&1 || true
fi
printf '%s\n' OK
EOF
}

cofnij_wdrozenie() {
  printf '%s\n' "$1" >&2
  if [ -f "$PRACA/wyslane" ]; then
    while IFS='|' read -r gra cel bak mial || [ -n "$gra" ]; do
      [ -n "$gra" ] || continue
      przywroc_pliki "$cel" "$bak" "$mial"
    done < "$PRACA/wyslane"
  fi
  if [ "$CADDY_ZMIENIONY" = 1 ]; then
    przywroc_caddyfile
  fi
  if [ -f "$PRACA/odtworzone" ]; then
    while IFS= read -r nazwa || [ -n "$nazwa" ]; do
      [ -n "$nazwa" ] || continue
      przywroc_kontener "$nazwa"
    done < "$PRACA/odtworzone"
  fi
  if [ "$CADDY_ZMIENIONY" = 1 ] && ! grep -qx caddy "$PRACA/odtworzone" 2>/dev/null; then
    na_serwerze zmiana "wracam do starych ustawień caddy" <<'EOF' || true
set -eu
docker exec caddy caddy reload --config /etc/caddy/Caddyfile >/dev/null
EOF
  fi
  exit 1
}

posprzataj_poprzednie() {
  if [ "$SUCHY" = 1 ] || [ ! -f "$PRACA/odtworzone" ]; then
    return 0
  fi
  while IFS= read -r nazwa || [ -n "$nazwa" ]; do
    [ -n "$nazwa" ] || continue
    na_serwerze zmiana "kasuję poprzedni kontener" "$nazwa" <<'EOF'
set -eu
nazwa=$1
case $nazwa in
  statki|caddy|podglad-statki) ;;
  *) exit 1 ;;
esac
docker rm -f "${nazwa}.gry-poprzedni" >/dev/null 2>&1 || true
printf '%s\n' OK
EOF
  done < "$PRACA/odtworzone"
}

przytnij_kopie() {
  if [ "$SUCHY" = 1 ]; then
    printf '%s\n' "suchy: zostawiłbym 3 ostatnie kopie tego skryptu"
    return 0
  fi
  na_serwerze zmiana "przycinam kopie" "$SRV" <<'EOF'
set -eu
srv=$1
case $srv in
  /srv|*wdroz-test/srv) ;;
  *) printf '%s\n' "Zła ścieżka." >&2; exit 1 ;;
esac
mkdir -p "$srv/.wdroz-praca"
przytnij() {
  wzor=$1
  find "$srv" -mindepth 1 -maxdepth 1 -type d -name "$wzor" | LC_ALL=C sort > "$srv/.wdroz-praca/kopie"
  ile=$(wc -l < "$srv/.wdroz-praca/kopie" | tr -d ' ')
  if [ "$ile" -le 3 ]; then
    return 0
  fi
  skasuj=$((ile - 3))
  i=0
  while IFS= read -r kopia || [ -n "$kopia" ]; do
    [ -n "$kopia" ] || continue
    if [ "$i" -ge "$skasuj" ]; then
      break
    fi
    case $kopia in
      "$srv"/*.bak-wdroz-*) rm -rf "$kopia" ;;
      *) printf '%s\n' "Zła kopia." >&2; exit 1 ;;
    esac
    i=$((i + 1))
  done < "$srv/.wdroz-praca/kopie"
}
przytnij 'statki.bak-wdroz-*'
przytnij 'sudoku.bak-wdroz-*'
przytnij 'start.bak-wdroz-*'
przytnij 'caddy.bak-wdroz-*'
rm -f "$srv/.wdroz-praca/kopie"
printf '%s\n' OK
EOF
}

main() {
  while [ $# -gt 0 ]; do
    case $1 in
      --suchy|--dry-run) SUCHY=1; shift ;;
      --limity)
        shift
        [ $# -ge 1 ] || blad "Użycie: wdroz.sh --limity <nazwa>"
        TRYB_LIMITOW=$1
        shift
        ;;
      --pomoc|-h) pomoc; exit 0 ;;
      wszystko|all) CEL=wszystko; shift ;;
      statki|sudoku|start|caddy|podglad-statki) CEL=$1; shift ;;
      *) blad "Nie znam tej gry. Użyj: statki, sudoku, start, podglad-statki, caddy, wszystko." ;;
    esac
  done

  if [ ! -f "$PLIK_LIMITOW" ]; then
    blad "Brak pliku z limitami."
  fi
  sprawdz_pare_limitow statki
  sprawdz_pare_limitow caddy
  sprawdz_pare_limitow podglad-statki
  sprawdz_pare_limitow DOMYSLNY

  if [ -n "$TRYB_LIMITOW" ]; then
    printf '%s %s\n' "$(limit_pamieci "$TRYB_LIMITOW")" "$(limit_swapu "$TRYB_LIMITOW")"
    exit 0
  fi
  if [ -z "$CEL" ]; then
    pomoc >&2
    blad "Podaj grę albo wszystko."
  fi

  wczytaj_konfiguracje
  sprawdz_konfiguracje
  wykryj_tar

  case $CEL in
    wszystko) LISTA="statki sudoku start" ;;
    caddy|podglad-statki) LISTA="" ;;
    *) LISTA=$CEL ;;
  esac

  PRACA=$(mktemp -d)
  TS=$(date +%Y%m%d%H%M%S)-$$
  trap 'rm -rf "$PRACA"' EXIT
  : > "$PRACA/wyslane"
  : > "$PRACA/odtworzone"
  CADDY_ZMIENIONY=0
  CADDY_BAK=

  if [ "$SUCHY" = 1 ]; then
    printf '%s\n' "Suchy przebieg. Nic nie zmieniam."
    if [ "$CEL" = wszystko ]; then
      printf '%s\n' "wszystko nie jest jednym cięciem: każda gra wchodzi po kolei."
    fi
  fi

  for gra in statki sudoku start; do
    gra_w_liscie "$gra" || continue
    OSTATNI_CEL=
    OSTATNI_BAK=
    OSTATNI_MIAL=0
    ladunek=$(przygotuj_ladunek "$gra")
    wyslij_pliki "$gra" "$ladunek"
    if [ "$(rodzaj_gry "$gra")" = node ]; then
      uzgodnij_node "$gra" "$ladunek"
    fi
  done

  case $CEL in
    wszystko|podglad-statki) uzgodnij_podglad ;;
  esac

  plik_caddy=$(zloz_caddyfile)
  zapisz_caddyfile "$plik_caddy"
  uzgodnij_caddy

  for gra in statki podglad-statki sudoku start; do
    case $CEL in
      wszystko|caddy) ;;
      podglad-statki) [ "$gra" = podglad-statki ] || continue ;;
      *) gra_w_liscie "$gra" || continue ;;
    esac
    if ! sprawdz_http "$gra"; then
      cofnij_wdrozenie "HTTP nie jest 200. Przywracam kontenery i pliki z tego wdrożenia."
    fi
  done
  for nazwa in statki podglad-statki caddy; do
    case $CEL in
      wszystko) ;;
      caddy)
        [ "$nazwa" = caddy ] || continue
        ;;
      podglad-statki)
        [ "$nazwa" = podglad-statki ] || [ "$nazwa" = caddy ] || continue
        ;;
      *)
        if [ "$nazwa" != caddy ] && ! gra_w_liscie "$nazwa"; then
          continue
        fi
        ;;
    esac
    if ! sprawdz_pamiec "$nazwa"; then
      cofnij_wdrozenie "Pamięć się nie zgadza. Przywracam kontenery i pliki z tego wdrożenia."
    fi
  done
  posprzataj_poprzednie
  przytnij_kopie
  if [ "$SUCHY" = 1 ]; then
    printf '%s\n' "Koniec suchego przebiegu."
  else
    printf '%s\n' "Gotowe."
  fi
}

main "$@"
