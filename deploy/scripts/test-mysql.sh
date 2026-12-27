#!/bin/sh
# make test-mysql: sprawdza deploy/dane/baza.sh na MySQL tak, jak będzie działać na klastrze:
# z kontenera sklepu, przez sieć, zwykłym użytkownikiem i z hasłem w /run/secrets/.
#  1. uruchamia pusty serwer MySQL,
#  2. wczytuje zrzut deploy/dane/sklep.sql.gz do pustej bazy,
#  3. wczytuje drugi raz i sprawdza, że baza się nie zmieniła, także po przerwanym wczytywaniu,
#  4. sprawdza metryki danych (te same zapytania co make sprawdz),
#  5. robi kopię bazy i ją odtwarza, a wcześniej sprawdza, że złe pliki, brak praw, drugie wczytywanie
#     w tym samym czasie i przerwane odtwarzanie nie kasują danych ani nie udają pełnej bazy.
# Ma własne kontenery i sieć, więc nie rusza sklepu z make up. Na koniec wszystko po sobie usuwa.
# Inna wersja serwera albo nasz obraz sklepu: MYSQL_IMAGE=mysql:8.0 SKLEP_IMAGE=<obraz> make test-mysql
set -eu
export MSYS_NO_PATHCONV=1

# Ta sama wersja co na klastrze
MYSQL_IMAGE=${MYSQL_IMAGE:-mysql:5.7.41}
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
root() { docker exec -i -e MYSQL_PWD="$HASLO" "$SERWER" mysql -uroot; }
kodowanie() { zapytaj "SELECT @@collation_database"; }
dane_sa() {
    [ "$(zapytaj "SELECT (SELECT COUNT(*) FROM ps_customer WHERE email = 'test-mysql@example.com' AND lastname = 'Zażółć')
        + (SELECT COUNT(*) FROM ps_orders WHERE reference = 'TESTOWE')")" = 2 ]
}
# odmowa POWOD POLECENIE...: polecenie ma się nie udać i to z tego powodu, a nie np. z braku połączenia
odmowa() {
    powod=$1
    shift
    if wynik=$("$@" 2>&1); then
        blad "udało się, a miało się nie udać ($powod): $wynik"
    fi
    echo "$wynik" | grep -qF "$powod" || blad "miało się nie udać z powodu: $powod, a jest: $wynik"
    echo "OK, odmowa: $powod"
}

sprzataj
trap sprzataj EXIT
trap 'exit 130' INT TERM

krok "1/5 Pusty serwer $MYSQL_IMAGE"
docker network create "$SIEC" >/dev/null
# Dane w pamięci, bo na dysku wczytywanie trwa kilka razy dłużej.
# amd64 jak na klastrze, MySQL 5.7 nie ma obrazu na ARM (nowsze Maki)
docker run -d --platform linux/amd64 --name "$SERWER" --network "$SIEC" --tmpfs /var/lib/mysql -e MYSQL_ROOT_PASSWORD="$HASLO" \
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
# Nowa baza na MySQL ma inne domyślne kodowanie niż nasza: 5.7 latin1, a 8.0 utf8mb4_0900_ai_ci
[ "$(kodowanie)" = utf8mb4_general_ci ] || blad "po wczytaniu baza ma złe kodowanie"

krok "3/5 Drugie wczytanie"
# Klient i zamówienie zniknęłyby, gdyby zrzut wczytał się jeszcze raz
zapytaj "INSERT INTO ps_customer (id_shop_group, id_shop, id_gender, id_default_group, firstname, lastname,
    email, passwd, secure_key, date_add, date_upd)
    VALUES (1, 1, 1, 3, 'Test', 'Zażółć', 'test-mysql@example.com', '-', '-', NOW(), NOW())"
zapytaj "SET sql_mode = ''; INSERT INTO ps_orders (reference) VALUES ('TESTOWE')"
baza wczytaj
dane_sa || blad "drugie wczytanie zmieniło bazę"
# Baza bez wersji zrzutu wygląda jak cudzy sklep
zapytaj "DELETE FROM ps_configuration WHERE name = 'PROJEKT_ZRZUT_SHA256'"
odmowa "nie ma w niej wersji zrzutu" baza wczytaj
# Nowy obraz sklepu z nowszym zrzutem nie może skasować zamówień
zapytaj "INSERT INTO ps_configuration (name, value, date_add, date_upd)
    VALUES ('PROJEKT_ZRZUT_SHA256', 'starsza-wersja', NOW(), NOW())"
baza wczytaj
dane_sa || blad "nowsza wersja zrzutu zastąpiła bazę"
baza oznacz
odmowa "tylko z lokalnego sklepu" baza zrzut

krok "4/5 Metryki danych"
wynik=$(baza sql -t < deploy/sprawdz/metryki.sql)
echo "$wynik"
if echo "$wynik" | grep -q "BŁĄD" || ! echo "$wynik" | grep -q "| OK"; then
    blad "metryki danych się nie zgadzają"
fi

krok "5/5 Kopia i odtworzenie"
baza kopia
plik=$(docker exec "$SKLEP" find /tmp -name "$BAZA-*.sql.gz")
echo "$plik" | grep -qE "^/tmp/$BAZA-[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{6}\.sql\.gz$" || blad "zła nazwa kopii: $plik"
[ "$(docker exec "$SKLEP" stat -c %a "$plik")" = 600 ] || blad "kopię z danymi klientów może czytać nie tylko właściciel"
wypisz_kopie() { docker exec "$SKLEP" cat "$plik"; }

# Nieudana kopia nie może zastąpić dobrej
suma=$(docker exec "$SKLEP" sha256sum "$plik")
root <<SQL
CREATE DATABASE pusta;
GRANT ALL ON pusta.* TO $BAZA;
SQL
kopia() { docker exec -e KOPIA="$1" -e DB_NAME="$2" "$SKLEP" bash /opt/dane/baza.sh kopia; }
odmowa "kopia jest niepełna" kopia "$plik" nie_ma_takiej
odmowa "kopia jest niepełna" kopia "$plik" pusta
odmowa "to katalog" kopia /tmp "$BAZA"
[ "$(docker exec "$SKLEP" sha256sum "$plik")" = "$suma" ] || blad "nieudana kopia zepsuła poprzednią"

# Złe pliki: żaden nie może nic usunąć z bazy
odtworz() { docker exec -i -e ZASTAP_BAZE="$BAZA" "$@" "$SKLEP" bash /opt/dane/baza.sh odtworz; }
wypisz_kopie | odmowa "Najpierw zrób kopię obecnej bazy" baza odtworz
wypisz_kopie | gunzip | sed '$d' | gzip | odmowa "uszkodzony albo niepełny" odtworz
printf 'CREATE TABLE `inna` (id INT);\n-- Dump completed\n' | gzip | odmowa "nie jest pełna kopia bazy sklepu" odtworz
for wiersz in 'USE `inna`;' 'CREATE DATABASE `inna`;' 'CREATE TABLE `przerwane_odtwarzanie` ('; do
    { echo "$wiersz"; wypisz_kopie | gunzip; } | gzip | odmowa "nie jest pełna kopia bazy sklepu" odtworz
done

# Konto bez jednego z potrzebnych praw
for prawo in ALTER DROP "LOCK TABLES"; do
    prawa=$(echo "SELECT, INSERT, CREATE, ALTER, DROP, LOCK TABLES" | sed "s/, $prawo//")
    root <<SQL
DROP USER IF EXISTS ograniczony;
CREATE USER ograniczony IDENTIFIED BY '$HASLO';
GRANT $prawa ON $BAZA.* TO ograniczony;
SQL
    wypisz_kopie | odmowa "nie ma wszystkich praw" odtworz -e DB_USER=ograniczony
done

# Inne wczytywanie w toku: udaje je połączenie, które trzyma blokadę przez 12 sekund
docker exec -d "$SKLEP" bash /opt/dane/baza.sh sql -e "SELECT GET_LOCK('baza.sh $BAZA', 0), SLEEP(12)"
czekaj_na_blokade() {
    proba=0
    while [ "$(zapytaj "SELECT IS_FREE_LOCK('baza.sh $BAZA')")" != "$1" ]; do
        proba=$((proba + 1))
        [ "$proba" -lt 30 ] || blad "blokada nie zmieniła się w 30 sekund"
        sleep 1
    done
}
czekaj_na_blokade 0
wypisz_kopie | odmowa "inne wczytywanie tej bazy jeszcze trwa" odtworz
czekaj_na_blokade 1

dane_sa || blad "odrzucone odtworzenie skasowało dane"
baza oznacz || blad "odrzucone odtworzenie zostawiło ślad przerwania"

# Błąd zaraz po usunięciu tabel i błąd w połowie, gdy ps_configuration z wersją zrzutu już jest, a klientów jeszcze nie ma
zepsuj() { wypisz_kopie | gunzip | sed "$1" | gzip; }
for miejsce in '3i TO NIE JEST SQL;' 's/^-- Table structure for table `ps_customer`$/TO NIE JEST SQL;/'; do
    zepsuj "$miejsce" | odmowa "TO NIE JEST SQL" odtworz
    for polecenie in wczytaj oznacz kopia; do
        odmowa "nie doszło do końca" baza "$polecenie"
    done
done
[ "$(zapytaj "SELECT COUNT(*) FROM ps_configuration WHERE name = 'PROJEKT_ZRZUT_SHA256'")" = 1 ] \
    || blad "zepsuta kopia nie doszła do wersji zrzutu, więc test niczego nie sprawdza"

# Dobra kopia. Tabela i widok powstały już po niej, więc mają zniknąć
zapytaj "ALTER DATABASE $BAZA CHARACTER SET latin1"
zapytaj "CREATE TABLE po_kopii (id INT); CREATE VIEW po_kopii_widok AS SELECT id FROM po_kopii"
wypisz_kopie | odtworz
dane_sa || blad "po odtworzeniu nie ma klienta albo zamówienia"
[ "$(kodowanie)" = utf8mb4_general_ci ] || blad "po odtworzeniu baza ma złe kodowanie"
zostalo=$(zapytaj "SHOW TABLES WHERE Tables_in_$BAZA NOT LIKE 'ps\_%'")
[ -z "$zostalo" ] || blad "po odtworzeniu zostały tabele spoza kopii: $zostalo"
baza wczytaj
zostalo=$(docker exec "$SKLEP" find /tmp \( -name "tmp.*" -o -name "*.tmp" \))
[ -z "$zostalo" ] || blad "w kontenerze zostały pliki robocze z danymi klientów: $zostalo"

printf '\nWszystko OK na %s\n' "$MYSQL_IMAGE"
