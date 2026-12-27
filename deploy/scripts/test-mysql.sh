#!/bin/sh
# make test-mysql: sprawdza deploy/dane/baza.sh na MySQL tak, jak będzie działać na klastrze:
# z kontenera sklepu, przez sieć, zwykłym użytkownikiem i z hasłem w /run/secrets/.
#  1. uruchamia pusty serwer MySQL,
#  2. wczytuje zrzut deploy/dane/sklep.sql.gz do pustej bazy,
#  3. wczytuje drugi raz i sprawdza, że baza się nie zmieniła, także po przerwanym wczytywaniu,
#  4. sprawdza metryki danych (te same zapytania co make sprawdz),
#  5. robi kopię bazy, kasuje klienta testowego i odtwarza go z kopii, także po nieudanej kopii i odtworzeniu.
# Ma własne kontenery i sieć, więc nie rusza sklepu z make up. Na koniec wszystko po sobie usuwa.
# Inna wersja serwera albo nasz obraz sklepu: MYSQL_IMAGE=mysql:8.4 SKLEP_IMAGE=<obraz> make test-mysql
set -eu
export MSYS_NO_PATHCONV=1

MYSQL_IMAGE=${MYSQL_IMAGE:-mysql:8.0}
SKLEP_IMAGE=${SKLEP_IMAGE:-prestashop/prestashop:8.2.8-8.1-apache}
SERWER=be-test-mysql
SKLEP=be-test-mysql-sklep
SIEC=be-test-mysql
# Baza i użytkownik o tej samej nazwie, jak na klastrze (BE_<numer zespołu>). Numer i hasło są zmyślone.
BAZA=BE_000000
HASLO=haslo-testowe

# Git Bash: Docker potrzebuje ścieżki C:/..., a nie /c/...
katalog=$(pwd -W 2>/dev/null || pwd)

krok() { printf '\n== %s\n' "$1"; }
blad() { echo "BLAD: $1" >&2; exit 1; }
sprzataj() {
    docker rm -f -v "$SERWER" "$SKLEP" >/dev/null 2>&1 || true
    docker network rm "$SIEC" >/dev/null 2>&1 || true
}
baza() { docker exec -i "$SKLEP" bash /opt/dane/baza.sh "$@"; }
zapytaj() { baza sql -N -e "$1"; }

sprzataj
trap sprzataj EXIT

krok "1/5 Pusty serwer $MYSQL_IMAGE"
docker network create "$SIEC" >/dev/null
docker run -d --name "$SERWER" --network "$SIEC" -e MYSQL_RANDOM_ROOT_PASSWORD=yes \
    -e MYSQL_DATABASE="$BAZA" -e MYSQL_USER="$BAZA" -e MYSQL_PASSWORD="$HASLO" "$MYSQL_IMAGE" >/dev/null
docker run -d --name "$SKLEP" --network "$SIEC" -v "$katalog/deploy/dane:/opt/dane:ro" \
    -e DB_SERVER="$SERWER" -e DB_NAME="$BAZA" -e DB_USER="$BAZA" \
    --entrypoint sleep "$SKLEP_IMAGE" infinity >/dev/null
printf '%s' "$HASLO" | docker exec -i "$SKLEP" sh -c 'mkdir -p /run/secrets && cat > /run/secrets/db_password'

proba=0
until zapytaj "SELECT 1" >/dev/null 2>&1; do
    proba=$((proba + 1))
    if [ "$proba" -ge 60 ]; then
        zapytaj "SELECT 1" || true
        blad "serwer nie odpowiada po 2 minutach"
    fi
    sleep 2
done
echo "Wersja serwera: $(zapytaj "SELECT VERSION()"), użytkownik: $(zapytaj "SELECT CURRENT_USER()")"

krok "2/5 Pierwsze wczytanie zrzutu"
baza wczytaj

krok "3/5 Drugie wczytanie"
# Klient testowy zniknąłby, gdyby zrzut wczytał się jeszcze raz
zapytaj "INSERT INTO ps_customer (id_shop_group, id_shop, id_gender, id_default_group, firstname, lastname,
    email, passwd, secure_key, date_add, date_upd)
    VALUES (1, 1, 1, 3, 'Test', 'Zażółć', 'test-mysql@example.com', '-', '-', NOW(), NOW())"
klient() { zapytaj "SELECT COUNT(*) FROM ps_customer WHERE email = 'test-mysql@example.com' AND lastname = 'Zażółć'"; }
wynik=$(baza wczytaj)
echo "$wynik"
echo "$wynik" | grep -q "ma już dane" || blad "drugie wczytanie nie rozpoznało, że baza ma dane"
[ "$(klient)" = 1 ] || blad "drugie wczytanie zmieniło bazę"
# Bez znacznika baza wygląda jak po przerwanym wczytywaniu albo jak cudzy sklep
zapytaj "DELETE FROM ps_configuration WHERE name = 'PROJEKT_ZRZUT_SHA256'"
if baza wczytaj; then
    blad "zrzut wczytał się do bazy, w której są już tabele"
fi
[ "$(klient)" = 1 ] || blad "odmowa wczytania zmieniła bazę"
baza oznacz

krok "4/5 Metryki danych"
wynik=$(baza sql -t < deploy/sprawdz/metryki.sql)
echo "$wynik"
if echo "$wynik" | grep -q "BŁĄD"; then
    blad "metryki danych się nie zgadzają"
fi

krok "5/5 Kopia i odtworzenie"
baza kopia
plik=$(docker exec "$SKLEP" find /tmp -name "$BAZA-*.sql.gz")
echo "$plik" | grep -qE "^/tmp/$BAZA-[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{6}\.sql\.gz$" || blad "zła nazwa kopii: $plik"
[ "$(docker exec "$SKLEP" stat -c %a "$plik")" = 600 ] || blad "kopię z danymi klientów może czytać nie tylko właściciel"
if docker exec "$SKLEP" cat "$plik" | baza odtworz; then
    blad "kopia zastąpiła bazę bez potwierdzenia ZASTAP_BAZE"
fi
suma=$(docker exec "$SKLEP" sha256sum "$plik")
if docker exec -e KOPIA="$plik" -e DB_NAME=nie_ma_takiej "$SKLEP" bash /opt/dane/baza.sh kopia; then
    blad "kopia nieistniejącej bazy się udała"
fi
[ "$(docker exec "$SKLEP" sha256sum "$plik")" = "$suma" ] || blad "nieudana kopia zepsuła poprzednią"
zapytaj "DELETE FROM ps_customer WHERE email = 'test-mysql@example.com'"
[ "$(klient)" = 0 ] || blad "nie udało się skasować klienta testowego"
odtworz() { docker exec -i -e ZASTAP_BAZE="$BAZA" "$SKLEP" bash /opt/dane/baza.sh odtworz; }
# Błąd w połowie kopii: ps_configuration ze znacznikiem wersji już jest, a klientów i zamówień jeszcze nie ma
if docker exec "$SKLEP" cat "$plik" | gunzip \
    | sed 's/^-- Table structure for table `ps_customer`$/TO NIE JEST SQL;/' | gzip | odtworz; then
    blad "zepsuta kopia wczytała się bez błędu"
fi
[ "$(zapytaj "SELECT COUNT(*) FROM ps_configuration WHERE name = 'PROJEKT_ZRZUT_SHA256'")" = 1 ] \
    || blad "zepsuta kopia nie doszła do znacznika wersji, więc test niczego nie sprawdza"
if baza wczytaj; then
    blad "baza po przerwanym odtwarzaniu uchodzi za pełną"
fi
# Nowa baza na MySQL 8 ma inne domyślne kodowanie niż nasza
zapytaj "ALTER DATABASE $BAZA COLLATE utf8mb4_0900_ai_ci"
docker exec "$SKLEP" cat "$plik" | odtworz
[ "$(klient)" = 1 ] || blad "po odtworzeniu z kopii nie ma klienta testowego"
[ "$(zapytaj "SELECT @@collation_database")" = utf8mb4_general_ci ] || blad "po odtworzeniu baza ma złe kodowanie"
zostalo=$(docker exec "$SKLEP" find /tmp -name "tmp.*" -o -name "*.tmp")
[ -z "$zostalo" ] || blad "w kontenerze zostały pliki robocze z danymi klientów: $zostalo"

printf '\nWszystko OK na %s\n' "$MYSQL_IMAGE"
