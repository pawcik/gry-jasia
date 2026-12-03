#!/bin/sh
# Sprawdza wdrożenie bez domowego serwera: suchy przebieg, udawany docker i cofanie.
# Nie czyta serwer.local.env ani mise.local.toml dewelopera (tylko WDROZ_KONFIG).
set -eu

KATALOG=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
KORZEN=$(CDPATH='' cd -- "$KATALOG/.." && pwd)
SKRYPT=$KATALOG/wdroz.sh

nie() {
  printf '%s\n' "NIE: $1" >&2
  exit 1
}

zawiera() {
  plik=$1
  tekst=$2
  grep -F -q -- "$tekst" "$plik" || nie "brakuje: $tekst"
}

nie_zawiera() {
  plik=$1
  tekst=$2
  if grep -F -q -- "$tekst" "$plik"; then
    nie "nie powinno być: $tekst"
  fi
}

TMP=$(mktemp -d)
LICZBA_KOPII=0

przywroc_pliki_konfig() {
  i=1
  while [ "$i" -le "${LICZBA_KOPII:-0}" ]; do
    cel=$(cat "$TMP/kopia-$i.sciezka")
    if [ -f "$TMP/kopia-$i.brak" ]; then
      rm -f "$cel"
    else
      cp "$TMP/kopia-$i" "$cel"
    fi
    i=$((i + 1))
  done
  LICZBA_KOPII=0
}

posprzataj() {
  przywroc_pliki_konfig
  rm -rf "$TMP"
}
trap posprzataj EXIT

zachowaj_plik() {
  cel=$1
  LICZBA_KOPII=$((LICZBA_KOPII + 1))
  nr=$LICZBA_KOPII
  printf '%s\n' "$cel" > "$TMP/kopia-$nr.sciezka"
  if [ -f "$cel" ]; then
    cp "$cel" "$TMP/kopia-$nr"
  else
    : > "$TMP/kopia-$nr.brak"
  fi
}
BIN=$TMP/bin
mkdir -p "$BIN"

# Jak OpenSSH: wszystko po nazwie hosta skleja się spacją i oddaje powłoce.
cat > "$BIN/ssh" <<'EOF'
#!/bin/sh
set -eu
while [ $# -gt 0 ]; do
  case $1 in
    -o) shift 2 ;;
    -*) shift ;;
    *) break ;;
  esac
done
host=$1
shift
stary_ifs=$IFS
IFS=' '
zlaczone="$*"
IFS=$stary_ifs
printf '%s\n' "HOST $host" >> "$WDROZ_LOG/ssh"
printf '%s\n' "ARGV $zlaczone" >> "$WDROZ_LOG/ssh"
case $zlaczone in
  'sh -s '*|"'sh' '-s' "*)
    cat > "$WDROZ_LOG/ostatni-skrypt"
    cat "$WDROZ_LOG/ostatni-skrypt" >> "$WDROZ_LOG/skrypty"
    PATH="$WDROZ_BIN:$PATH" /bin/sh -c "$zlaczone" < "$WDROZ_LOG/ostatni-skrypt"
    ;;
  *)
    PATH="$WDROZ_BIN:$PATH" /bin/sh -c "$zlaczone"
    ;;
esac
exit $?
EOF

cat > "$BIN/docker" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$WDROZ_LOG/docker"
cmd=$1
shift
case $cmd in
  network)
    exit 0
    ;;
  inspect)
    format=
    name=
    while [ $# -gt 0 ]; do
      case $1 in
        -f) format=$2; shift 2 ;;
        *) name=$1; shift ;;
      esac
    done
    if [ ! -f "$WDROZ_STAN/$name" ]; then
      exit 1
    fi
    case $format in
      *HostConfig.Binds*)
        if [ -f "$WDROZ_STAN/$name.ksztalt" ]; then
          cat "$WDROZ_STAN/$name.ksztalt"
        else
          printf '%s\n' 'B /srv/caddy/Caddyfile:/etc/caddy/Caddyfile:ro'
          printf '%s\n' 'P 80/tcp'
          printf '%s\n' 'L'
        fi
        exit 0
        ;;
    esac
    cat "$WDROZ_STAN/$name"
    exit 0
    ;;
  run)
    name= pamiec= swap= hash= pliki=
    while [ $# -gt 0 ]; do
      case $1 in
        -d|--read-only) shift ;;
        --name|--memory|--memory-swap|--network|--restart|--tmpfs|--security-opt|-u|-e|-v|-w|-p)
          case $1 in
            --name) name=$2 ;;
            --memory) pamiec=$2 ;;
            --memory-swap) swap=$2 ;;
          esac
          shift 2
          ;;
        --label)
          case $2 in
            gry.uruchomienie=*) hash=${2#gry.uruchomienie=} ;;
            gry.pliki=*) pliki=${2#gry.pliki=} ;;
          esac
          shift 2
          ;;
        --cap-drop=ALL) shift ;;
        *) shift ;;
      esac
    done
    if [ -z "$name" ] || [ -z "$pamiec" ] || [ -z "$swap" ]; then
      printf '%s\n' "zly docker run" >> "$WDROZ_LOG/docker"
      exit 1
    fi
    nb=${pamiec%m}
    sb=${swap%m}
    bajty=$((nb * 1024 * 1024))
    bajty_swap=$((sb * 1024 * 1024))
    if [ "${FAKE_ZLA_PAMIEC:-0}" = 1 ]; then
      bajty=1
      bajty_swap=1
    fi
    if [ "${FAKE_DOCKER_CHORY:-0}" = 1 ]; then
      printf '%s\n' "false|false|exited|$bajty|$bajty_swap|$hash|$pliki" > "$WDROZ_STAN/$name"
      exit 0
    fi
    printf '%s\n' "true|false|running|$bajty|$bajty_swap|$hash|$pliki" > "$WDROZ_STAN/$name"
    exit 0
    ;;
  stop)
    name=
    while [ $# -gt 0 ]; do
      case $1 in
        -t) shift 2 ;;
        *) name=$1; shift ;;
      esac
    done
    rest=$(cut -d'|' -f4- "$WDROZ_STAN/$name")
    printf '%s\n' "false|false|exited|$rest" > "$WDROZ_STAN/$name"
    ;;
  rename)
    mv "$WDROZ_STAN/$1" "$WDROZ_STAN/$2"
    ;;
  start)
    rest=$(cut -d'|' -f4- "$WDROZ_STAN/$1")
    printf '%s\n' "true|false|running|$rest" > "$WDROZ_STAN/$1"
    ;;
  rm)
    while [ $# -gt 0 ]; do
      case $1 in
        -f) shift ;;
        *)
          rm -f "$WDROZ_STAN/$1"
          shift
          ;;
      esac
    done
    ;;
  exec)
    if [ "${FAKE_RELOAD_FAIL:-0}" = 1 ]; then
      exit 1
    fi
    exit 0
    ;;
  *)
    printf '%s\n' "nieznane docker $cmd" >> "$WDROZ_LOG/docker"
    exit 1
    ;;
esac
EOF

cat > "$BIN/curl" <<'EOF'
#!/bin/sh
printf '%s' "${FAKE_HTTP:-200}"
EOF

cat > "$BIN/chown" <<'EOF'
#!/bin/sh
if [ "${FAKE_BEZ_REFERENCE:-0}" = 1 ]; then
  for a in "$@"; do
    case $a in
      --reference|--reference=*) exit 1 ;;
    esac
  done
fi
exec /bin/chown "$@"
EOF
chmod +x "$BIN/ssh" "$BIN/docker" "$BIN/curl" "$BIN/chown"

nowy_log() {
  SWIAT=$TMP/swiat-$$-$1
  rm -rf "$SWIAT"
  mkdir -p "$SWIAT/log" "$SWIAT/stan" "$SWIAT/wdroz-test/srv"
  export WDROZ_LOG="$SWIAT/log"
  export WDROZ_STAN="$SWIAT/stan"
  export WDROZ_BIN="$BIN"
  export WDROZ_SRV="$SWIAT/wdroz-test/srv"
  : > "$WDROZ_LOG/ssh"
  : > "$WDROZ_LOG/docker"
  : > "$WDROZ_LOG/skrypty"
}

wspolne() {
  export PATH="$BIN:$PATH"
  export SERWER=ssh-test-host
  export LAN_IP=192.0.2.10
  export PORT_PUBLICZNY=18081
  export PORT_STATKI=18081
  export PORT_SUDOKU=18082
  export PORT_START=18080
  export PORT_PODGLAD=18090
  export WDROZ_PAUZA=0
  export WDROZ_PROBY=4
  export WDROZ_HTTP_PROBY=1
  unset DOMENA || true
  unset FAKE_DOCKER_CHORY || true
  unset FAKE_HTTP || true
  unset FAKE_ZLA_PAMIEC || true
  unset FAKE_BEZ_REFERENCE || true
  unset PORT_OWNTRACKS || true
  unset FAKE_RELOAD_FAIL || true
  KONFIG=$TMP/konfig.toml
  cat > "$KONFIG" <<'EOF'
# test
DOMENA = "z-pliku.example"
SERWER = "nie-nadpisuj"
HASLO = "tajne-haslo"
EOF
  export WDROZ_KONFIG="$KONFIG"
  unset WDROZ_DODATKOWY_KONFIG || true
}

cicho() {
  out=$1
  nie_zawiera "$out" "z-pliku.example"
  nie_zawiera "$out" "192.0.2.10"
  nie_zawiera "$out" "ssh-test-host"
  nie_zawiera "$out" "tajne-haslo"
  nie_zawiera "$out" "18081"
  nie_zawiera "$out" "nie-nadpisuj"
}

printf '%s\n' "1. limity"
[ "$(sh "$SKRYPT" --limity statki)" = "96m 192m" ] || nie "limit statki"
[ "$(sh "$SKRYPT" --limity caddy)" = "128m 256m" ] || nie "limit caddy"
[ "$(sh "$SKRYPT" --limity podglad-statki)" = "64m 128m" ] || nie "limit podglad"
[ "$(sh "$SKRYPT" --limity nowa-gra)" = "64m 128m" ] || nie "limit domyslny"

printf '%s\n' "2. brak konfiguracji"
wspolne
unset SERWER || true
if sh "$SKRYPT" statki >"$TMP/brak.out" 2>"$TMP/brak.err"; then
  nie "bez SERWER miało się nie udać"
fi
nie_zawiera "$TMP/brak.out" "sekret"
nie_zawiera "$TMP/brak.err" "z-pliku.example"
export SERWER=ssh-test-host

printf '%s\n' "3. suchy przebieg"
nowy_log suchy
wspolne
sh "$SKRYPT" --suchy wszystko >"$TMP/suchy.out" 2>"$TMP/suchy.err"
cicho "$TMP/suchy.out"
zawiera "$TMP/suchy.out" "Suchy przebieg"
zawiera "$TMP/suchy.out" "96m/192m"
nie_zawiera "$TMP/suchy.out" "128m/256m"
zawiera "$TMP/suchy.out" "64m/128m"
zawiera "$TMP/suchy.out" "nie odtwarzam"
zawiera "$TMP/suchy.out" "nie importuje"
nie_zawiera "$WDROZ_LOG/skrypty" "docker run"
zawiera "$TMP/suchy.out" "nie jest jednym cięciem"
zawiera "$TMP/suchy.out" "nie ruszam"
[ ! -d "$WDROZ_SRV/statki" ] || nie "suchy przebieg ruszył pliki"
[ ! -e "$WDROZ_SRV/podglad" ] || nie "suchy przebieg ruszył podgląd"
zawiera "$WDROZ_LOG/ssh" "HOST ssh-test-host"
nie_zawiera "$WDROZ_LOG/ssh" "nie-nadpisuj"

printf '%s\n' "4. wdrożenie na udawanym serwerze"
nowy_log pelne
wspolne
mkdir -p "$WDROZ_SRV/podglad/statki/obrazki" "$WDROZ_SRV/statki"
printf '%s\n' 'zostaw-plik' > "$WDROZ_SRV/podglad/statki/zostaw.js"
printf '%s\n' 'zostaw-obrazek' > "$WDROZ_SRV/podglad/statki/obrazki/zostaw.svg"
printf '%s\n' stary > "$WDROZ_SRV/statki/serwer.js"
mkdir -p "$WDROZ_SRV/caddy/sites"
printf '%s\n' 'stary-caddy' > "$WDROZ_SRV/caddy/Caddyfile"
cp "$WDROZ_SRV/caddy/Caddyfile" "$TMP/glowny-przed"
printf '%s\n' 'OWN' > "$WDROZ_SRV/caddy/sites/90-owntracks.caddy"
printf '%s\n' 'OBCY-BAK' > "$WDROZ_SRV/caddy/sites/90-owntracks.caddy.bak-wdroz-19990101000000"
printf '%s\n' 'INNY' > "$WDROZ_SRV/caddy/sites/15-cos.caddy"
printf '%s\n' 'RECZNY' > "$WDROZ_SRV/caddy/sites/10-statki.caddy.bak-reczny"
i=1
while [ "$i" -le 4 ]; do
  mkdir -p "$WDROZ_SRV/statki.bak-wdroz-20200101000000-$i"
  mkdir -p "$WDROZ_SRV/caddy.bak-wdroz-20200101000000-$i"
  printf '%s\n' "stara-$i" > "$WDROZ_SRV/caddy/sites/10-statki.caddy.bak-wdroz-20200101000000-$i"
  i=$((i + 1))
done
mkdir -p "$WDROZ_SRV/statki.bak-reczny"
mkdir -p "$WDROZ_SRV/caddy.bak-reczny"
sh "$SKRYPT" wszystko >"$TMP/pelne.out" 2>"$TMP/pelne.err"
cicho "$TMP/pelne.out"
zawiera "$TMP/pelne.out" "Gotowe."
zawiera "$TMP/pelne.out" "statki: HTTP 200"
zawiera "$TMP/pelne.out" "sudoku: HTTP 200"
zawiera "$TMP/pelne.out" "start: HTTP 200"
zawiera "$TMP/pelne.out" "podglad-statki: HTTP 200"
zawiera "$TMP/pelne.out" "statki: pamięć 96m/192m"
nie_zawiera "$TMP/pelne.out" "caddy: pamięć"
zawiera "$TMP/pelne.out" "podglad-statki: pamięć 64m/128m"
zawiera "$TMP/pelne.out" "caddy: ustawienia przeładowane"
zawiera "$TMP/pelne.out" "nie ma kontenera"
zawiera "$TMP/pelne.out" "kontenera nie odtwarzam"
zawiera "$TMP/pelne.out" "Pomijam sprawdzenie portu"
zawiera "$TMP/pelne.out" "nie importuje"
nie_zawiera "$TMP/pelne.out" "caddy: kontener odtworzony"
[ -f "$WDROZ_SRV/statki/serwer.js" ] || nie "brak serwer.js"
[ ! -f "$WDROZ_SRV/statki/test.js" ] || nie "test.js pojechał na serwer"
[ ! -f "$WDROZ_SRV/statki/testy.js" ] || nie "testy.js pojechał na serwer"
[ ! -d "$WDROZ_SRV/sudoku/wdrozenie" ] || nie "wdrozenie pojechało na serwer"
grep -q 'var WERSJA_GRY = "dev"' "$KORZEN/sudoku/wersja.js" || nie "git sudoku stracił dev"
grep -q 'var WERSJA_GRY = "dev"' "$WDROZ_SRV/sudoku/wersja.js" && nie "na serwerze została wersja dev"
grep -q '18081' "$WDROZ_SRV/start/porty.js" || nie "porty.js bez statków"
grep -q '18082' "$WDROZ_SRV/start/porty.js" || nie "porty.js bez sudoku"
cmp -s "$TMP/glowny-przed" "$WDROZ_SRV/caddy/Caddyfile" || nie "główny Caddyfile się zmienił"
[ "$(cat "$WDROZ_SRV/caddy/sites/90-owntracks.caddy")" = OWN ] || nie "owntracks się zmienił"
[ "$(cat "$WDROZ_SRV/caddy/sites/90-owntracks.caddy.bak-wdroz-19990101000000")" = OBCY-BAK ] || nie "kopia owntracks zniknęła"
[ "$(cat "$WDROZ_SRV/caddy/sites/15-cos.caddy")" = INNY ] || nie "obcy plik stron zniknął"
[ "$(cat "$WDROZ_SRV/caddy/sites/10-statki.caddy.bak-reczny")" = RECZNY ] || nie "ręczna kopia strony zniknęła"
zawiera "$WDROZ_SRV/caddy/sites/10-statki.caddy" "reverse_proxy statki:8081"
nie_zawiera "$WDROZ_SRV/caddy/sites/10-statki.caddy" "auto_https"
nie_zawiera "$WDROZ_SRV/caddy/sites/10-statki.caddy" "disable_redirects"
if grep -qx '{' "$WDROZ_SRV/caddy/sites/10-statki.caddy"; then
  nie "blok globalny w pliku strony statków"
fi
zawiera "$WDROZ_SRV/caddy/sites/20-sudoku.caddy" "PORT_SUDOKU"
nie_zawiera "$WDROZ_SRV/caddy/sites/20-sudoku.caddy" "reverse_proxy statki:8081"
zawiera "$WDROZ_SRV/caddy/sites/30-start.caddy" "PORT_START"
zawiera "$WDROZ_SRV/caddy/sites/40-podglad-statki.caddy" "reverse_proxy podglad-statki:8090"
[ ! -f "$WDROZ_SRV/caddy/sites/10-statki.caddy.bak-wdroz-20200101000000-1" ] || nie "najstarsza kopia strony została"
[ -f "$WDROZ_SRV/caddy/sites/10-statki.caddy.bak-wdroz-20200101000000-4" ] || nie "nowsza kopia strony zniknęła"
ile_stron=$(find "$WDROZ_SRV/caddy/sites" -mindepth 1 -maxdepth 1 -type f -name '10-statki.caddy.bak-wdroz-*' | wc -l | tr -d ' ')
[ "$ile_stron" -eq 3 ] || nie "kopii strony statków nie jest 3"
zawiera "$WDROZ_STAN/statki" "true|false|running|100663296|201326592|"
[ ! -f "$WDROZ_STAN/caddy" ] || nie "powstał kontener caddy"
zawiera "$WDROZ_STAN/podglad-statki" "true|false|running|67108864|134217728|"
zawiera "$WDROZ_LOG/ssh" "'--memory' '96m'"
zawiera "$WDROZ_LOG/ssh" "'--memory-swap' '192m'"
nie_zawiera "$WDROZ_LOG/ssh" "'--memory' '128m'"
nie_zawiera "$WDROZ_LOG/ssh" "'--memory-swap' '256m'"
zawiera "$WDROZ_LOG/ssh" "'--memory' '64m'"
zawiera "$WDROZ_LOG/ssh" "'--memory-swap' '128m'"
nie_zawiera "$WDROZ_LOG/ssh" "'-p' '80:80'"
nie_zawiera "$WDROZ_LOG/ssh" "sh -c mkdir"
zawiera "$WDROZ_LOG/ssh" "node:22-alpine"
nie_zawiera "$WDROZ_LOG/ssh" "caddy:2-alpine"
nie_zawiera "$WDROZ_LOG/ssh" "'--name' 'caddy'"
nie_zawiera "$WDROZ_LOG/docker" "--name caddy"
zawiera "$WDROZ_LOG/docker" "exec caddy caddy reload"
zawiera "$WDROZ_LOG/ssh" "PUBLICZNY_ADRES=https://z-pliku.example:18081"
zawiera "$WDROZ_LOG/ssh" "--read-only"
zawiera "$WDROZ_LOG/ssh" "'--network' 'gry'"
zawiera "$WDROZ_LOG/ssh" "podglad/statki:/app:ro"
nie_zawiera "$WDROZ_LOG/ssh" "podglad-statki:/app"
zawiera "$WDROZ_LOG/skrypty" "--no-same-owner"
zawiera "$WDROZ_LOG/skrypty" "chown -R --reference"
zawiera "$WDROZ_LOG/skrypty" "stat -c '%u:%g'"
zawiera "$WDROZ_LOG/skrypty" "chmod -R u=rwX,go=rX"
nie_zawiera "$WDROZ_LOG/skrypty" "chown -R root:root"
[ "$(stat -c '%u:%g' "$WDROZ_SRV/statki")" = "$(stat -c '%u:%g' "$WDROZ_SRV/statki/serwer.js")" ] || nie "właściciel plików się zmienił"
[ "$(stat -c '%a' "$WDROZ_SRV/statki/serwer.js")" = 644 ] || nie "zły tryb pliku"
[ "$(cat "$WDROZ_SRV/podglad/statki/zostaw.js")" = zostaw-plik ] || nie "plik podglądu się zmienił"
[ "$(cat "$WDROZ_SRV/podglad/statki/obrazki/zostaw.svg")" = zostaw-obrazek ] || nie "obrazek podglądu się zmienił"
[ ! -e "$WDROZ_SRV/podglad-statki" ] || nie "powstał zły katalog podglądu"
[ ! -d "$WDROZ_SRV/statki.bak-wdroz-20200101000000-1" ] || nie "najstarsza kopia statków została"
[ ! -d "$WDROZ_SRV/statki.bak-wdroz-20200101000000-2" ] || nie "druga kopia statków została"
[ -d "$WDROZ_SRV/statki.bak-wdroz-20200101000000-3" ] || nie "trzecia kopia statków zniknęła"
[ -d "$WDROZ_SRV/statki.bak-wdroz-20200101000000-4" ] || nie "czwarta kopia statków zniknęła"
[ -d "$WDROZ_SRV/statki.bak-reczny" ] || nie "obca kopia statków zniknęła"
[ ! -d "$WDROZ_SRV/caddy.bak-wdroz-20200101000000-1" ] || nie "najstarsza kopia caddy została"
[ -d "$WDROZ_SRV/caddy.bak-wdroz-20200101000000-4" ] || nie "nowsza kopia caddy zniknęła"
[ -d "$WDROZ_SRV/caddy.bak-reczny" ] || nie "obca kopia caddy zniknęła"
ile_kopii=$(find "$WDROZ_SRV" -mindepth 1 -maxdepth 1 -type d -name 'statki.bak-wdroz-*' | wc -l | tr -d ' ')
[ "$ile_kopii" -eq 3 ] || nie "kopii statków nie jest 3"
ile_caddy=$(find "$WDROZ_SRV" -mindepth 1 -maxdepth 1 -type d -name 'caddy.bak-wdroz-*' | wc -l | tr -d ' ')
[ "$ile_caddy" -eq 3 ] || nie "kopii caddy nie jest 3"
nie_zawiera "$WDROZ_LOG/docker" "openhab"
nie_zawiera "$WDROZ_LOG/docker" "influx"
nie_zawiera "$WDROZ_LOG/ssh" "openhab"
nie_zawiera "$TMP/pelne.out" "z-pliku.example"

printf '%s\n' "5. drugi raz nic nie odtwarza"
: > "$WDROZ_LOG/ssh"
: > "$WDROZ_LOG/skrypty"
: > "$WDROZ_LOG/docker"
sh "$SKRYPT" wszystko >"$TMP/drugi.out" 2>"$TMP/drugi.err"
cicho "$TMP/drugi.out"
zawiera "$TMP/drugi.out" "statki: pliki bez zmian"
zawiera "$TMP/drugi.out" "statki: kontener bez zmian"
zawiera "$TMP/drugi.out" "plik strony bez zmian"
zawiera "$TMP/drugi.out" "kontenera nie odtwarzam"
zawiera "$TMP/drugi.out" "Gotowe."
nie_zawiera "$WDROZ_LOG/skrypty" "docker run"
nie_zawiera "$WDROZ_LOG/skrypty" "tar -xzf"
nie_zawiera "$WDROZ_LOG/docker" "exec"
nie_zawiera "$WDROZ_LOG/docker" "--name caddy"

printf '%s\n' "6. jedna gra zapisuje tylko swój plik strony"
cp "$WDROZ_SRV/caddy/Caddyfile" "$TMP/glowny-6"
cp "$WDROZ_SRV/caddy/sites/90-owntracks.caddy" "$TMP/own-6"
cp "$WDROZ_SRV/caddy/sites/10-statki.caddy" "$TMP/s10-6"
cp "$WDROZ_SRV/caddy/sites/20-sudoku.caddy" "$TMP/s20-6"
cp "$WDROZ_SRV/caddy/sites/40-podglad-statki.caddy" "$TMP/s40-6"
printf '\n%s\n' "# reczna zmiana" >> "$WDROZ_SRV/caddy/Caddyfile"
printf '%s\n' 'ZLE' > "$WDROZ_SRV/caddy/sites/30-start.caddy"
: > "$WDROZ_LOG/ssh"
: > "$WDROZ_LOG/skrypty"
: > "$WDROZ_LOG/docker"
sh "$SKRYPT" start >"$TMP/reload.out" 2>"$TMP/reload.err"
cicho "$TMP/reload.out"
zawiera "$TMP/reload.out" "caddy: ustawienia przeładowane"
zawiera "$TMP/reload.out" "start: plik strony zapisany"
zawiera "$WDROZ_LOG/docker" "exec caddy caddy reload"
nie_zawiera "$WDROZ_LOG/docker" "--name caddy"
nie_zawiera "$WDROZ_LOG/docker" "rm -f caddy"
nie_zawiera "$WDROZ_LOG/ssh" "caddy:2-alpine"
nie_zawiera "$WDROZ_LOG/skrypty" "docker run"
cmp -s "$TMP/s10-6" "$WDROZ_SRV/caddy/sites/10-statki.caddy" || nie "start zmienił plik statków"
cmp -s "$TMP/s20-6" "$WDROZ_SRV/caddy/sites/20-sudoku.caddy" || nie "start zmienił plik sudoku"
cmp -s "$TMP/s40-6" "$WDROZ_SRV/caddy/sites/40-podglad-statki.caddy" || nie "start zmienił plik podglądu"
cmp -s "$TMP/own-6" "$WDROZ_SRV/caddy/sites/90-owntracks.caddy" || nie "start zmienił owntracks"
zawiera "$WDROZ_SRV/caddy/Caddyfile" "reczna zmiana"
zawiera "$WDROZ_SRV/caddy/sites/30-start.caddy" "PORT_START"
nie_zawiera "$WDROZ_SRV/caddy/sites/30-start.caddy" "ZLE"
if grep -qx '{' "$WDROZ_SRV/caddy/sites/30-start.caddy"; then
  nie "blok globalny w pliku strony startu"
fi
: > "$WDROZ_LOG/docker"
sh "$SKRYPT" caddy >"$TMP/cel-caddy.out" 2>"$TMP/cel-caddy.err"
zawiera "$TMP/cel-caddy.out" "głównego pliku nie zapisuję"
zawiera "$TMP/cel-caddy.out" "kontenera nie odtwarzam"
zawiera "$WDROZ_LOG/docker" "inspect caddy"
nie_zawiera "$WDROZ_LOG/docker" "exec"
nie_zawiera "$WDROZ_LOG/docker" "--name caddy"
nie_zawiera "$WDROZ_LOG/docker" "rm "
cmp -s "$TMP/s10-6" "$WDROZ_SRV/caddy/sites/10-statki.caddy" || nie "cel caddy zmienił plik statków"
zawiera "$WDROZ_SRV/caddy/Caddyfile" "reczna zmiana"

printf '%s\n' "7. cofanie, gdy kontener nie wstaje"
nowy_log chory
wspolne
export FAKE_DOCKER_CHORY=1
mkdir -p "$WDROZ_SRV/statki"
printf '%s\n' STARY > "$WDROZ_SRV/statki/serwer.js"
printf '%s\n' STARY > "$WDROZ_SRV/statki/zasady.js"
printf '%s\n' 'true|false|running|1|1|stary|stary' > "$WDROZ_STAN/statki"
if sh "$SKRYPT" statki >"$TMP/chory.out" 2>"$TMP/chory.err"; then
  nie "chory kontener miał przerwać wdrożenie"
fi
zawiera "$TMP/chory.err" "Przywracam"
[ "$(cat "$WDROZ_SRV/statki/serwer.js")" = STARY ] || nie "pliki nie wróciły"
[ "$(cat "$WDROZ_SRV/statki/zasady.js")" = STARY ] || nie "zasady nie wróciły"
zawiera "$WDROZ_STAN/statki" "true|false|running|1|1|stary|stary"
[ ! -f "$WDROZ_STAN/statki.gry-poprzedni" ] || nie "został stary kontener obok"
zawiera "$WDROZ_LOG/docker" "rename"
unset FAKE_DOCKER_CHORY || true

printf '%s\n' "8. cofanie, gdy HTTP nie jest 200"
nowy_log http
wspolne
export FAKE_HTTP=500
mkdir -p "$WDROZ_SRV/statki"
printf '%s\n' STARY > "$WDROZ_SRV/statki/serwer.js"
printf '%s\n' STARY > "$WDROZ_SRV/statki/zasady.js"
printf '%s\n' 'true|false|running|1|1|stary|stary' > "$WDROZ_STAN/statki"
if sh "$SKRYPT" statki >"$TMP/http.out" 2>"$TMP/http.err"; then
  nie "złe HTTP miało przerwać wdrożenie"
fi
zawiera "$TMP/http.err" "HTTP nie jest 200"
zawiera "$TMP/http.out" "statki: HTTP 500"
[ "$(cat "$WDROZ_SRV/statki/serwer.js")" = STARY ] || nie "po HTTP pliki nie wróciły"
[ "$(cat "$WDROZ_SRV/statki/zasady.js")" = STARY ] || nie "po HTTP zasady nie wróciły"
zawiera "$WDROZ_STAN/statki" "true|false|running|1|1|stary|stary"
[ ! -f "$WDROZ_STAN/statki.gry-poprzedni" ] || nie "po HTTP został stary kontener obok"
[ ! -f "$WDROZ_STAN/caddy" ] || nie "nowy caddy został po złym HTTP"
unset FAKE_HTTP || true

printf '%s\n' "9. cofanie, gdy pamięć się nie zgadza"
nowy_log pamiec
wspolne
export FAKE_ZLA_PAMIEC=1
mkdir -p "$WDROZ_SRV/statki"
printf '%s\n' STARY > "$WDROZ_SRV/statki/serwer.js"
printf '%s\n' STARY > "$WDROZ_SRV/statki/zasady.js"
printf '%s\n' 'true|false|running|1|1|stary|stary' > "$WDROZ_STAN/statki"
if sh "$SKRYPT" statki >"$TMP/pamiec.out" 2>"$TMP/pamiec.err"; then
  nie "zła pamięć miała przerwać wdrożenie"
fi
zawiera "$TMP/pamiec.err" "Pamięć się nie zgadza"
[ "$(cat "$WDROZ_SRV/statki/serwer.js")" = STARY ] || nie "po pamięci pliki nie wróciły"
[ "$(cat "$WDROZ_SRV/statki/zasady.js")" = STARY ] || nie "po pamięci zasady nie wróciły"
zawiera "$WDROZ_STAN/statki" "true|false|running|1|1|stary|stary"
[ ! -f "$WDROZ_STAN/statki.gry-poprzedni" ] || nie "po pamięci został stary kontener obok"
[ ! -f "$WDROZ_STAN/caddy" ] || nie "nowy caddy został po złej pamięci"
unset FAKE_ZLA_PAMIEC || true

printf '%s\n' "10. właściciel przez stat, gdy nie ma --reference"
nowy_log statref
wspolne
export FAKE_BEZ_REFERENCE=1
mkdir -p "$WDROZ_SRV/statki"
printf '%s\n' stary > "$WDROZ_SRV/statki/serwer.js"
wlasciciel=$(stat -c '%u:%g' "$WDROZ_SRV/statki")
sh "$SKRYPT" statki >"$TMP/statref.out" 2>"$TMP/statref.err"
[ "$(stat -c '%u:%g' "$WDROZ_SRV/statki/serwer.js")" = "$wlasciciel" ] || nie "stat nie zachował właściciela"
zawiera "$WDROZ_LOG/skrypty" "stat -c '%u:%g'"
unset FAKE_BEZ_REFERENCE || true

printf '%s\n' "11. ścieżka ze spacją i apostrofem"
nowy_log cyt
wspolne
export WDROZ_SRV="$SWIAT/a b'c/wdroz-test/srv"
mkdir -p "$WDROZ_SRV"
sh "$SKRYPT" start >"$TMP/cyt.out" 2>"$TMP/cyt.err"
cicho "$TMP/cyt.out"
zawiera "$TMP/cyt.out" "Gotowe."
zawiera "$TMP/cyt.out" "start: HTTP 200"
[ -d "$WDROZ_SRV/.wdroz-praca" ] || nie "mkdir nie utworzył katalogu ze spacją i apostrofem"
[ -f "$WDROZ_SRV/start/index.html" ] || nie "pliki startu nie doszły na ścieżkę ze spacją"
[ ! -e "$WDROZ_SRV/caddy/Caddyfile" ] || nie "powstał główny Caddyfile"
[ -f "$WDROZ_SRV/caddy/sites/30-start.caddy" ] || nie "plik strony nie doszedł na ścieżkę z apostrofem"
# W logu ssh apostrof jest zapisany tak, żeby zdalna powłoka go nie połknęła.
fragment="a b'\\''c"
zawiera "$WDROZ_LOG/ssh" "$fragment/wdroz-test/srv/.wdroz-praca"
zawiera "$WDROZ_LOG/ssh" "$fragment/wdroz-test/srv/caddy/sites/30-start.caddy"
nie_zawiera "$WDROZ_LOG/ssh" "sh -c mkdir"
[ ! -d "$SWIAT/a" ] || nie "ścieżka rozcięła się na spacji"

printf '%s\n' "12. lokalny plik nie zmienia adresu"
nowy_log izolacja-bez
wspolne
sh "$SKRYPT" statki >"$TMP/bez-local.out" 2>"$TMP/bez-local.err"
zawiera "$TMP/bez-local.out" "Gotowe."
zawiera "$WDROZ_LOG/ssh" "PUBLICZNY_ADRES=https://z-pliku.example:18081"
cp "$WDROZ_LOG/ssh" "$TMP/ssh-bez"

zachowaj_plik "$KATALOG/serwer.local.env"
zachowaj_plik "$KORZEN/mise.local.toml"
zachowaj_plik "$KORZEN/statki/mise.local.toml"
zachowaj_plik "$KORZEN/sudoku/mise.local.toml"
zachowaj_plik "$KORZEN/start/mise.local.toml"
cat > "$KATALOG/serwer.local.env" <<'EOF'
SERWER=z-env-host
DOMENA=z-env.example
LAN_IP=192.0.2.55
PORT_PUBLICZNY=19081
PORT_STATKI=19081
PORT_SUDOKU=19082
PORT_START=19080
PORT_PODGLAD=19090
PORT_OWNTRACKS=19991
EOF
cat > "$KORZEN/mise.local.toml" <<'EOF'
DOMENA = "z-mise.example"
SERWER = "z-mise-host"
LAN_IP = "192.0.2.66"
PORT_PUBLICZNY = "17081"
PORT_STATKI = "17081"
PORT_SUDOKU = "17082"
PORT_START = "17080"
PORT_PODGLAD = "17090"
EOF
printf '%s\n' 'DOMENA = "z-statki.example"' > "$KORZEN/statki/mise.local.toml"
printf '%s\n' 'DOMENA = "z-sudoku.example"' > "$KORZEN/sudoku/mise.local.toml"
printf '%s\n' 'DOMENA = "z-start.example"' > "$KORZEN/start/mise.local.toml"

nowy_log izolacja-z
wspolne
sh "$SKRYPT" statki >"$TMP/z-local.out" 2>"$TMP/z-local.err"
cicho "$TMP/z-local.out"
zawiera "$TMP/z-local.out" "Gotowe."
zawiera "$WDROZ_LOG/ssh" "PUBLICZNY_ADRES=https://z-pliku.example:18081"
zawiera "$TMP/z-local.out" "Pomijam sprawdzenie portu"
for zly in z-env.example z-mise.example z-statki.example z-sudoku.example z-start.example z-env-host z-mise-host 192.0.2.55 192.0.2.66 19081 17081 19991; do
  nie_zawiera "$WDROZ_LOG/ssh" "$zly"
  nie_zawiera "$TMP/z-local.out" "$zly"
  nie_zawiera "$TMP/z-local.err" "$zly"
done
tr ' ' '\n' < "$TMP/ssh-bez" | grep -F 'PUBLICZNY_ADRES=' > "$TMP/adres-bez"
tr ' ' '\n' < "$WDROZ_LOG/ssh" | grep -F 'PUBLICZNY_ADRES=' > "$TMP/adres-z"
cmp -s "$TMP/adres-bez" "$TMP/adres-z" || nie "adres zmienił się przez lokalny plik"
przywroc_pliki_konfig
if [ -f "$KATALOG/serwer.local.env" ]; then
  nie_zawiera "$KATALOG/serwer.local.env" "z-env.example"
fi
if [ -f "$KORZEN/mise.local.toml" ]; then
  nie_zawiera "$KORZEN/mise.local.toml" "z-mise.example"
fi

printf '%s\n' "13. cofanie przywraca tylko zmieniony plik strony"
nowy_log cofanie-strony
wspolne
export FAKE_HTTP=500
mkdir -p "$WDROZ_SRV/caddy/sites" "$WDROZ_SRV/sudoku"
printf '%s\n' 'GLOWNY-STALY' > "$WDROZ_SRV/caddy/Caddyfile"
printf '%s\n' 'OWN-STALY' > "$WDROZ_SRV/caddy/sites/90-owntracks.caddy"
printf '%s\n' 'STATKI-STALY' > "$WDROZ_SRV/caddy/sites/10-statki.caddy"
printf '%s\n' 'START-STALY' > "$WDROZ_SRV/caddy/sites/30-start.caddy"
printf '%s\n' 'PODGLAD-STALY' > "$WDROZ_SRV/caddy/sites/40-podglad-statki.caddy"
printf '%s\n' 'SUDOKU-STARY' > "$WDROZ_SRV/caddy/sites/20-sudoku.caddy"
printf '%s\n' 'OBCY' > "$WDROZ_SRV/caddy/sites/90-owntracks.caddy.bak-wdroz-stary"
printf '%s\n' 'RECZNY' > "$WDROZ_SRV/caddy/sites/20-sudoku.caddy.bak-reczny"
printf '%s\n' 'INNY' > "$WDROZ_SRV/caddy/sites/15-cos.caddy"
printf '%s\n' 'STARY-HTML' > "$WDROZ_SRV/sudoku/index.html"
cp "$WDROZ_SRV/caddy/Caddyfile" "$TMP/glowny-13"
if sh "$SKRYPT" sudoku >"$TMP/cof.out" 2>"$TMP/cof.err"; then
  nie "złe HTTP miało cofnąć plik strony"
fi
zawiera "$TMP/cof.err" "HTTP nie jest 200"
cmp -s "$TMP/glowny-13" "$WDROZ_SRV/caddy/Caddyfile" || nie "cofanie ruszyło główny Caddyfile"
[ "$(cat "$WDROZ_SRV/caddy/sites/20-sudoku.caddy")" = SUDOKU-STARY ] || nie "plik sudoku nie wrócił"
[ "$(cat "$WDROZ_SRV/caddy/sites/10-statki.caddy")" = STATKI-STALY ] || nie "cofanie ruszyło statki"
[ "$(cat "$WDROZ_SRV/caddy/sites/30-start.caddy")" = START-STALY ] || nie "cofanie ruszyło start"
[ "$(cat "$WDROZ_SRV/caddy/sites/40-podglad-statki.caddy")" = PODGLAD-STALY ] || nie "cofanie ruszyło podgląd"
[ "$(cat "$WDROZ_SRV/caddy/sites/90-owntracks.caddy")" = OWN-STALY ] || nie "cofanie ruszyło owntracks"
[ "$(cat "$WDROZ_SRV/caddy/sites/15-cos.caddy")" = INNY ] || nie "cofanie ruszyło obcy plik"
[ "$(cat "$WDROZ_SRV/caddy/sites/90-owntracks.caddy.bak-wdroz-stary")" = OBCY ] || nie "cofanie ruszyło obcą kopię"
[ "$(cat "$WDROZ_SRV/caddy/sites/20-sudoku.caddy.bak-reczny")" = RECZNY ] || nie "cofanie ruszyło ręczną kopię"
[ "$(cat "$WDROZ_SRV/sudoku/index.html")" = STARY-HTML ] || nie "pliki sudoku nie wróciły"
nie_zawiera "$WDROZ_LOG/docker" "--name caddy"
nie_zawiera "$WDROZ_LOG/docker" "rm -f caddy"
nie_zawiera "$WDROZ_LOG/ssh" "caddy:2-alpine"
zawiera "$WDROZ_LOG/docker" "exec caddy caddy reload"
[ ! -f "$WDROZ_STAN/caddy" ] || nie "cofanie utworzyło caddy"
unset FAKE_HTTP || true

printf '%s\n' "14. brak montowania i portu tylko zgłasza"
nowy_log ksztalt-brak
wspolne
export PORT_OWNTRACKS=18083
printf '%s\n' 'true|false|running|134217728|268435456|stary|-' > "$WDROZ_STAN/caddy"
mkdir -p "$WDROZ_SRV/caddy/sites"
printf '%s\n' 'GLOWNY' > "$WDROZ_SRV/caddy/Caddyfile"
printf '%s\n' 'OWN' > "$WDROZ_SRV/caddy/sites/90-owntracks.caddy"
cp "$WDROZ_SRV/caddy/Caddyfile" "$TMP/glowny-14"
sh "$SKRYPT" sudoku >"$TMP/ksztalt.out" 2>"$TMP/ksztalt.err"
cicho "$TMP/ksztalt.out"
zawiera "$TMP/ksztalt.out" "Gotowe."
zawiera "$TMP/ksztalt.out" "nie montuje katalogu sites"
zawiera "$TMP/ksztalt.out" "nie publikuje portu OwnTracks"
zawiera "$TMP/ksztalt.out" "skrót uruchomienia różni się"
zawiera "$TMP/ksztalt.out" "kontenera nie odtwarzam"
zawiera "$TMP/ksztalt.out" "nie importuje"
nie_zawiera "$TMP/ksztalt.out" "18083"
nie_zawiera "$TMP/ksztalt.err" "18083"
nie_zawiera "$WDROZ_LOG/ssh" "18083"
nie_zawiera "$WDROZ_LOG/docker" "--name caddy"
nie_zawiera "$WDROZ_LOG/ssh" "caddy:2-alpine"
cmp -s "$TMP/glowny-14" "$WDROZ_SRV/caddy/Caddyfile" || nie "sprawdzenie kształtu ruszyło główny plik"
[ "$(cat "$WDROZ_SRV/caddy/sites/90-owntracks.caddy")" = OWN ] || nie "sprawdzenie kształtu ruszyło owntracks"
zawiera "$WDROZ_STAN/caddy" "stary"
if grep -qx '{' "$WDROZ_SRV/caddy/sites/20-sudoku.caddy"; then
  nie "blok globalny w pliku strony sudoku"
fi

opis=$TMP/opis-caddy-test
{
  printf '%s\n' "nazwa=caddy"
  printf '%s\n' "obraz=caddy:2-alpine"
  printf '%s\n' "siec=gry"
  printf '%s\n' "restart=unless-stopped"
  printf '%s\n' "pamiec=128m"
  printf '%s\n' "swap=256m"
  printf '%s\n' "port=80:80"
  printf '%s\n' "port=$PORT_START:$PORT_START"
  printf '%s\n' "port=$PORT_PUBLICZNY:$PORT_PUBLICZNY"
  printf '%s\n' "port=$PORT_SUDOKU:$PORT_SUDOKU"
  printf '%s\n' "port=$PORT_PODGLAD:$PORT_PODGLAD"
  printf '%s\n' "port=$PORT_OWNTRACKS:$PORT_OWNTRACKS"
  printf '%s\n' "env=DOMENA=z-pliku.example"
  printf '%s\n' "env=PORT_START=$PORT_START"
  printf '%s\n' "env=PORT_PUBLICZNY=$PORT_PUBLICZNY"
  printf '%s\n' "env=PORT_SUDOKU=$PORT_SUDOKU"
  printf '%s\n' "env=PORT_PODGLAD=$PORT_PODGLAD"
  printf '%s\n' "montowanie=$WDROZ_SRV/caddy/Caddyfile:/etc/caddy/Caddyfile:ro"
  printf '%s\n' "montowanie=$WDROZ_SRV/caddy/sites:/etc/caddy/sites:ro"
  printf '%s\n' "montowanie=caddy_data:/data"
  printf '%s\n' "montowanie=caddy_config:/config"
  printf '%s\n' "montowanie=$WDROZ_SRV/sudoku:/srv/sudoku:ro"
  printf '%s\n' "montowanie=$WDROZ_SRV/start:/srv/start:ro"
} > "$opis"
skrot=$(sha256sum "$opis" | awk '{print $1}')
{
  printf '%s\n' "B $WDROZ_SRV/caddy/Caddyfile:/etc/caddy/Caddyfile:ro"
  printf '%s\n' "B $WDROZ_SRV/caddy/sites:/etc/caddy/sites:ro"
  printf '%s\n' "P 80/tcp"
  printf '%s\n' "P ${PORT_OWNTRACKS}/tcp"
  printf '%s\n' "L $skrot"
} > "$WDROZ_STAN/caddy.ksztalt"
printf '%s\n' 'import /etc/caddy/sites/*.caddy' > "$WDROZ_SRV/caddy/Caddyfile"
cp "$WDROZ_SRV/caddy/Caddyfile" "$TMP/glowny-14b"
printf '%s\n' 'ZLE' > "$WDROZ_SRV/caddy/sites/20-sudoku.caddy"
: > "$WDROZ_LOG/docker"
: > "$WDROZ_LOG/ssh"
sh "$SKRYPT" sudoku >"$TMP/zgodny.out" 2>"$TMP/zgodny.err"
cicho "$TMP/zgodny.out"
zawiera "$TMP/zgodny.out" "skrót uruchomienia zgodny"
zawiera "$TMP/zgodny.out" "ustawienia przeładowane"
nie_zawiera "$TMP/zgodny.out" "nie montuje"
nie_zawiera "$TMP/zgodny.out" "nie publikuje"
nie_zawiera "$TMP/zgodny.out" "nie importuje"
nie_zawiera "$TMP/zgodny.out" "różni się"
nie_zawiera "$TMP/zgodny.out" "18083"
nie_zawiera "$WDROZ_LOG/docker" "--name caddy"
nie_zawiera "$WDROZ_LOG/ssh" "caddy:2-alpine"
zawiera "$WDROZ_LOG/docker" "exec caddy caddy reload"
cmp -s "$TMP/glowny-14b" "$WDROZ_SRV/caddy/Caddyfile" || nie "zgodny kształt ruszył główny plik"
zawiera "$WDROZ_SRV/caddy/sites/20-sudoku.caddy" "PORT_SUDOKU"
nie_zawiera "$WDROZ_SRV/caddy/sites/20-sudoku.caddy" "ZLE"
[ "$(cat "$WDROZ_SRV/caddy/sites/90-owntracks.caddy")" = OWN ] || nie "zgodny kształt ruszył owntracks"
unset PORT_OWNTRACKS || true

printf '%s\n' "15. nieudane przeładowanie wraca tylko plik strony"
nowy_log reload-fail
wspolne
export FAKE_RELOAD_FAIL=1
mkdir -p "$WDROZ_SRV/caddy/sites" "$WDROZ_SRV/sudoku"
printf '%s\n' 'GLOWNY' > "$WDROZ_SRV/caddy/Caddyfile"
printf '%s\n' 'OWN' > "$WDROZ_SRV/caddy/sites/90-owntracks.caddy"
printf '%s\n' 'SUDOKU-STARY' > "$WDROZ_SRV/caddy/sites/20-sudoku.caddy"
printf '%s\n' 'STATKI-STALY' > "$WDROZ_SRV/caddy/sites/10-statki.caddy"
if sh "$SKRYPT" sudoku >"$TMP/reload-fail.out" 2>"$TMP/reload-fail.err"; then
  nie "złe przeładowanie miało przerwać wdrożenie"
fi
zawiera "$TMP/reload-fail.err" "Przywracam pliki stron"
[ "$(cat "$WDROZ_SRV/caddy/Caddyfile")" = GLOWNY ] || nie "przeładowanie ruszyło główny plik"
[ "$(cat "$WDROZ_SRV/caddy/sites/20-sudoku.caddy")" = SUDOKU-STARY ] || nie "plik strony nie wrócił po przeładowaniu"
[ "$(cat "$WDROZ_SRV/caddy/sites/10-statki.caddy")" = STATKI-STALY ] || nie "przeładowanie ruszyło inny plik strony"
[ "$(cat "$WDROZ_SRV/caddy/sites/90-owntracks.caddy")" = OWN ] || nie "przeładowanie ruszyło owntracks"
nie_zawiera "$WDROZ_LOG/docker" "--name caddy"
nie_zawiera "$WDROZ_LOG/ssh" "caddy:2-alpine"
[ ! -f "$WDROZ_STAN/caddy" ] || nie "przeładowanie utworzyło caddy"
unset FAKE_RELOAD_FAIL || true

printf '%s\n' "OK"
