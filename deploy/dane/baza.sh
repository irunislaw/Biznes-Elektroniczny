#!/bin/bash
# Baza sklepu. Uruchamiane przez skrypty z deploy/scripts/ w kontenerze db albo w kontenerze sklepu:
#   wczytaj  wczytuje /opt/dane/sklep.sql.gz, jeśli w bazie nie ma jeszcze tej wersji zrzutu (make init);
#            na serwerze z DB_SERVER tylko do pustej bazy
#   zrzut    zapisuje bazę bez sekretów i danych osobowych do /tmp/sklep.sql.gz (make zrzut)
#   oznacz   zapisuje w bazie, że jest w niej wersja danych z /opt/dane/sklep.sql.gz
#   kopia    zapisuje pełną bazę, z klientami i zamówieniami, do /tmp/kopia.sql.gz (make backup),
#            a na serwerze z DB_SERVER do /tmp/<baza>-<data>.sql.gz. Inna ścieżka: zmienna KOPIA
#   odtworz  zastępuje bazę kopią ze standardowego wejścia (make restore)
#   sql      wykonuje zapytania ze standardowego wejścia, opcje idą do klienta bazy, np. sql -t (make sprawdz)
#
# Z którą bazą się łączy:
#   bez DB_SERVER  baza w tym samym kontenerze, jako root (kontener db z deploy/compose.yaml)
#   z DB_SERVER    dowolny serwer MySQL lub MariaDB, zwykłym użytkownikiem: DB_SERVER, DB_PORT (domyślnie 3306),
#                  DB_NAME, DB_USER, hasło z /run/secrets/db_password, a gdy nie ma tego pliku, z DB_PASSWD
set -euo pipefail

ZRZUT=/opt/dane/sklep.sql.gz
HASLO=${DB_PASSWORD_FILE:-/run/secrets/db_password}
# Suma SHA-256 wczytanego zrzutu. Dzięki niej drugie make init nie nadpisuje bazy (np. kont z testów),
# a po zmianie sklep.sql.gz w repozytorium wczytuje nową wersję.
ZNACZNIK=PROJEKT_ZRZUT_SHA256
# Ta tabela istnieje tylko w trakcie wczytywania zrzutu albo kopii. Gdy została, baza jest niepełna.
PRZERWANE=przerwane_odtwarzanie
# Stan automatycznej inicjalizacji na klastrze (deploy/docker/sklep/init.php). Wpis „w toku” powstaje tylko w pustej
# bazie i znika, zanim sklep zacznie działać, więc przy nim w bazie na pewno nie ma zamówień ani klientów.
INICJALIZACJA=inicjalizacja_sklepu
# Ten adres zrzut wpisuje zamiast e-maila administratora, a make init (dopasuj.php) zamienia go na ADMIN_MAIL
ZASLEPKA_EMAIL=admin@example.com

# Tabele zapisywane bez danych (zostaje sama struktura):
BEZ_DANYCH="
    webservice_account webservice_account_shop webservice_permission
    employee_session customer_session
    customer_message customer_message_sync_imap customer_thread guest
    emailsubscription mailalert_customer_oos psgdpr_log
    wishlist wishlist_product wishlist_product_cart
    product_comment product_comment_grade product_comment_report product_comment_usefulness
    cart cart_product cart_cart_rule customization customized_data
    orders order_detail order_detail_tax order_history order_carrier order_cart_rule
    order_invoice order_invoice_payment order_invoice_tax order_payment
    order_return order_return_detail order_slip order_slip_detail
    message message_readed stock_mvt
    log mail connections connections_page connections_source pagenotfound referrer_cache
    page_viewed date_range statssearch
    smarty_cache smarty_lazy_cache smarty_last_flush layered_filter_block
"
# Pierwsza grupa to klucze Webservice. Klucz API w repozytorium to 0 pkt za W1.
# Potem sesje, dane klientów, koszyki, zamówienia, logi, statystyki odwiedzin i pamięć podręczna.
# Klientów, adresy i administratora czyści SQL w zrzut(), bo części wierszy trzeba w nich zostawić.

if [ -n "${DB_SERVER:-}" ]; then
    BAZA=${DB_NAME:?brak zmiennej DB_NAME}
    KOPIA=${KOPIA:-/tmp/$BAZA-$(date +%Y-%m-%d_%H%M%S).sql.gz}
    POLACZENIE=(-h "$DB_SERVER" -P "${DB_PORT:-3306}" -u "${DB_USER:?brak zmiennej DB_USER}")
    if [ -f "$HASLO" ]; then
        MYSQL_PWD=$(tr -d '\r\n' < "$HASLO")
    else
        MYSQL_PWD=${DB_PASSWD:?brak pliku $HASLO i zmiennej DB_PASSWD}
    fi
else
    BAZA=$MARIADB_DATABASE
    KOPIA=${KOPIA:-/tmp/kopia.sql.gz}
    POLACZENIE=(-u root)
    MYSQL_PWD=$MARIADB_ROOT_PASSWORD
fi
export MYSQL_PWD

# Obraz MariaDB i Debian mają programy mariadb i mariadb-dump, a obraz MySQL ma mysql i mysqldump.
# --no-tablespaces: bez tego zrzut wymaga uprawnienia PROCESS, którego zwykły użytkownik nie ma.
if command -v mariadb >/dev/null; then
    KLIENT=(mariadb)
    ZRZUCANIE=(mariadb-dump --no-tablespaces)
elif command -v mysql >/dev/null; then
    KLIENT=(mysql)
    ZRZUCANIE=(mysqldump --no-tablespaces --set-gtid-purged=OFF --column-statistics=0)
else
    echo "BLAD: w kontenerze nie ma klienta bazy (mariadb albo mysql)" >&2
    exit 1
fi

sql() { "${KLIENT[@]}" "${POLACZENIE[@]}" --default-character-set=utf8mb4 "$@"; }
zrzuc() { "${ZRZUCANIE[@]}" "${POLACZENIE[@]}" --default-character-set=utf8mb4 --single-transaction "$@"; }

# Baza na serwerze (DB_SERVER) może mieć zamówienia i klientów, więc nie wolno jej zastąpić zrzutem
na_serwerze() { [ -n "${DB_SERVER:-}" ]; }

liczba_tabel() {
    sql -N -e "SELECT COUNT(*) FROM information_schema.TABLES
        WHERE TABLE_SCHEMA = '$BAZA' AND TABLE_NAME NOT IN ('$PRZERWANE', '$INICJALIZACJA')"
}

# 1, gdy trwa automatyczna inicjalizacja albo została przerwana
inicjalizacja_w_toku() {
    local jest
    jest=$(sql -N -e "SELECT COUNT(*) FROM information_schema.TABLES
        WHERE TABLE_SCHEMA = '$BAZA' AND TABLE_NAME = '$INICJALIZACJA'")
    if [ "$jest" = 0 ]; then
        echo 0
    else
        sql -N "$BAZA" -e "SELECT COUNT(*) FROM $INICJALIZACJA WHERE stan = 'w toku'"
    fi
}

# 1, gdy wczytywanie albo odtwarzanie nie doszło do końca
slad_przerwania() {
    sql -N -e "SELECT COUNT(*) FROM information_schema.TABLES
        WHERE TABLE_SCHEMA = '$BAZA' AND TABLE_NAME = '$PRZERWANE'"
}

# Niepełnej bazy nie wolno zapisać jako kopii, oznaczyć jako wczytanej ani uznać za nową
wymagaj_pelnej() {
    local slad
    slad=$(slad_przerwania)
    if [ "$slad" != 0 ]; then
        echo "BLAD: baza $BAZA jest niepełna, bo wczytywanie albo odtwarzanie nie doszło do końca. Nic nie zmieniam." >&2
        echo "Odtwórz ją z dobrej kopii (odtworz). Gdy to było pierwsze wczytywanie i kopii nie ma: docs/backup.md." >&2
        exit 1
    fi
}

suma_zrzutu() {
    sha256sum "$ZRZUT" | cut -d' ' -f1
}

# Suma zrzutu z repozytorium, z którego pochodzą dane w bazie (pusta, gdy bazy jeszcze nie ma albo jest niepełna)
wczytany_zrzut() {
    sql -N "$BAZA" -e "SELECT value FROM ps_configuration WHERE name = '$ZNACZNIK' AND NOT EXISTS (
        SELECT 1 FROM information_schema.TABLES
        WHERE TABLE_SCHEMA = '$BAZA' AND TABLE_NAME = '$PRZERWANE')" 2>/dev/null || true
}

# Ostatni wiersz, który mariadb-dump pisze po udanym zrzucie. Bez niego przerwany zrzut
# (np. brak miejsca na dysku) wyglądałby na poprawny, bo gzip zamyka plik także po błędzie.
kompletny() {
    gunzip -t "$1" && [ "$(gunzip -c "$1" | tail -n 1)" = "-- Dump completed" ]
}

# Sprawdza na pustej tabeli prawa potrzebne do wczytania, zanim cokolwiek usuniemy.
# Kodowanie bazy takie jak w MariaDB z etapu 1, bo MySQL ma inne domyślne (5.7: latin1, 8.0: utf8mb4_0900_ai_ci).
przygotuj_serwer() {
    local proba=proba_praw_$RANDOM
    if ! sql "$BAZA" -e "
        ALTER DATABASE \`$BAZA\` CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
        DROP TABLE IF EXISTS $proba;
        CREATE TABLE $proba (id INT);
        LOCK TABLES $proba WRITE;
        ALTER TABLE $proba DISABLE KEYS;
        INSERT INTO $proba VALUES (1);
        UNLOCK TABLES;
        DROP TABLE $proba"; then
        sql "$BAZA" -e "DROP TABLE IF EXISTS $proba" 2>/dev/null || true
        echo "BLAD: użytkownik $DB_USER nie ma wszystkich praw do bazy $BAZA. Dane się nie zmieniły." >&2
        exit 1
    fi
}

# SQL, który przerywa połączenie błędem z podanym tekstem, gdy warunek nie jest spełniony
warunek() { echo "SET @w = IF($1, 'DO 0', 'BLAD: $2'); PREPARE w FROM @w;"; }

# wczytaj_plik PLIK SQL_PRZED SQL_PO: wszystko w jednym połączeniu z blokadą, więc dwa wczytania się nie pomieszają.
# Blokada znika razem z połączeniem, a tabela $PRZERWANE zostaje, gdy praca nie dojdzie do końca.
wczytaj_plik() {
    if ! kompletny "$1"; then
        echo "BLAD: $(basename "$1") jest uszkodzony albo niepełny" >&2
        exit 1
    fi
    # Klient mysql nie zna pierwszego wiersza zrzutu z MariaDB ("enable the sandbox mode") i zgłasza błąd.
    # Klient mariadb blokuje dzięki niemu polecenia systemowe w zrzucie, więc tam wiersz zostaje.
    local filtr=(cat)
    if [ "${KLIENT[0]}" = mysql ]; then
        filtr=(sed '1{/enable the sandbox mode/d}')
    fi
    {
        # Po awarii węzła serwer sam zamknie to połączenie i zwolni blokadę, zamiast czekać godzinami
        echo "SET SESSION wait_timeout = 60;"
        warunek "GET_LOCK('baza.sh $BAZA', 0) = 1" "inne wczytywanie tej bazy jeszcze trwa"
        printf '%s\n' "$2" "CREATE TABLE IF NOT EXISTS $PRZERWANE (id INT);"
        gunzip -c "$1" | "${filtr[@]}" && printf '%s\n' "$3" "DROP TABLE $PRZERWANE;"
    } | sql "$BAZA"
}

sql_wersji() {
    echo "DELETE FROM ps_configuration WHERE name = '$ZNACZNIK';
        INSERT INTO ps_configuration (name, value, date_add, date_upd) VALUES ('$ZNACZNIK', '$1', NOW(), NOW());"
}

oznacz() {
    local suma
    suma=$(suma_zrzutu)
    wymagaj_pelnej
    sql "$BAZA" -e "$(sql_wersji "$suma")"
}

wczytaj() {
    local suma stara tabele pusta='' w_toku=0
    suma=$(suma_zrzutu)
    if na_serwerze; then
        w_toku=$(inicjalizacja_w_toku)
        if [ "$w_toku" = 0 ]; then
            wymagaj_pelnej
        fi
    fi
    stara=$(wczytany_zrzut)

    if [ "$stara" = "$suma" ]; then
        echo "Baza: ma już dane, ta wersja zrzutu jest wczytana. Nic nie zmieniam."
        return
    fi

    if [ "$w_toku" != 0 ]; then
        przygotuj_serwer
        # Usuwa resztki przerwanego wczytywania. Stan sprawdzamy jeszcze raz, już z blokadą.
        pusta="$(warunek "(SELECT COUNT(*) FROM $INICJALIZACJA WHERE stan = 'w toku') = 1" \
            "inicjalizacja nie jest już w toku")
$(sql_usuwania "$INICJALIZACJA")"
    elif na_serwerze; then
        tabele=$(liczba_tabel)
        if [ "$tabele" != 0 ] && [ -n "$stara" ]; then
            echo "Baza: ma już dane z innej wersji zrzutu ($tabele tabel). Nic nie zmieniam, żeby nie skasować zamówień i klientów."
            return
        fi
        if [ "$tabele" != 0 ]; then
            echo "BLAD: w bazie $BAZA jest $tabele tabel, ale nie ma w niej wersji zrzutu. Nic nie zmieniam." >&2
            echo "To może być inny sklep. Zrzut wczytuje się tylko do pustej bazy. Jeśli to nasza baza, uruchom: oznacz." >&2
            exit 1
        fi
        przygotuj_serwer
        # Jeszcze raz, już z blokadą: inne wczytywanie mogło się skończyć przed chwilą
        pusta=$(warunek "(SELECT COUNT(*) FROM information_schema.TABLES
            WHERE TABLE_SCHEMA = '$BAZA' AND TABLE_NAME <> '$INICJALIZACJA') = 0" \
            "baza nie jest już pusta")
    fi

    echo "Baza: wczytuję zrzut $(basename "$ZRZUT") ($(du -h "$ZRZUT" | cut -f1))..."
    wczytaj_plik "$ZRZUT" "$pusta" "$(sql_wersji "$suma")"
    echo "Baza: OK"
}

zrzut() {
    local zrodlo=$BAZA tymczasowa=zrzut_tmp wyjscie=/tmp/sklep.sql.gz wzorce=/tmp/zrzut_wzorce
    local pomin=() tabela

    if na_serwerze; then
        echo "BLAD: zrzut do repozytorium robimy tylko z lokalnego sklepu (make zrzut). Kopię bazy z serwera zapisuje: kopia" >&2
        exit 1
    fi

    wymagaj_pelnej

    for tabela in $BEZ_DANYCH; do
        pomin+=("--ignore-table-data=$zrodlo.ps_$tabela")
    done

    # Kopia w osobnej bazie, żeby wyczyścić dane bez ruszania działającego sklepu
    echo "Zrzut bazy: kopiuję $zrodlo do tymczasowej bazy $tymczasowa..."
    sql -e "DROP DATABASE IF EXISTS $tymczasowa; CREATE DATABASE $tymczasowa"
    zrzuc "${pomin[@]}" "$zrodlo" | sql "$tymczasowa"

    sql "$tymczasowa" <<SQL
-- Administrator: zostaje pierwszy superadministrator, bez e-maila, hasła i imienia autora zrzutu.
-- make init (deploy/dane/dopasuj.php) ustawia e-mail i hasło z ADMIN_MAIL i ADMIN_PASSWORD.
SET @admin = (SELECT MIN(id_employee) FROM ps_employee WHERE id_profile = 1);
DELETE FROM ps_employee WHERE id_employee <> @admin;
DELETE FROM ps_employee_shop WHERE id_employee <> @admin;
UPDATE ps_employee SET
    email = '$ZASLEPKA_EMAIL', passwd = '', firstname = 'Admin', lastname = 'Sklepu',
    last_connection_date = NULL, reset_password_token = NULL, reset_password_validity = NULL,
    id_last_order = 0, id_last_customer_message = 0, id_last_customer = 0, optin = 0
WHERE id_employee = @admin;

-- Klienci i ich adresy. Zostaje tylko klient "Anonymous" modułu psgdpr, któremu moduł przypisuje
-- zamówienia usuniętych klientów. Adresy producentów i dostawców (id_customer = 0) nie są danymi osobowymi.
SET @anonim = IFNULL((SELECT value FROM ps_configuration WHERE name = 'PSGDPR_ANONYMOUS_CUSTOMER'), 0);
SET @anonim_adres = IFNULL((SELECT value FROM ps_configuration WHERE name = 'PSGDPR_ANONYMOUS_ADDRESS'), 0);
DELETE FROM ps_customer WHERE id_customer <> @anonim;
DELETE FROM ps_customer_group WHERE id_customer <> @anonim;
DELETE FROM ps_address WHERE id_customer <> 0 AND id_address <> @anonim_adres;

-- Instalator wpisuje e-mail administratora także tu. make init ustawia je z ADMIN_MAIL.
UPDATE ps_configuration SET value = '$ZASLEPKA_EMAIL'
WHERE name IN ('PS_SHOP_EMAIL', 'PS_LOGS_EMAIL_RECEIVERS', 'MA_MERCHANT_MAILS');
UPDATE ps_contact SET email = '$ZASLEPKA_EMAIL';

-- Sól tokenów i losowa część nazwy eksportu modułu newslettera. make init losuje nowe.
UPDATE ps_configuration SET value = '' WHERE name IN ('NW_SALT', 'PS_NEWSLETTER_RAND');
DELETE FROM ps_configuration WHERE name = '$ZNACZNIK';

-- Jest w kopii z klastra. W zrzucie zmieniłaby stan na gotowe w połowie inicjalizacji.
DROP TABLE IF EXISTS $INICJALIZACJA;
SQL

    echo "Zrzut bazy: zapisuję $wyjscie..."
    zrzuc --skip-dump-date "$tymczasowa" | gzip -9n > "$wyjscie"
    sql -e "DROP DATABASE $tymczasowa"

    # Kontrola: w zrzucie nie może być żadnego klucza Webservice ani e-maila pracownika lub klienta ze sklepu.
    # Pomijamy zaślepkę i adresy z danych demo PrestaShop (@prestashop.com, @psgdpr.com).
    sql -N "$zrodlo" -e "
        SELECT \`key\` FROM ps_webservice_account
        UNION SELECT email FROM ps_employee
        UNION SELECT email FROM ps_customer
            WHERE email NOT LIKE '%@prestashop.com' AND email NOT LIKE '%@psgdpr.com'" \
        | grep -vx -e '' -e "$ZASLEPKA_EMAIL" > "$wzorce" || true

    # grep -c czyta całe wejście (-q kończy wcześniej, a wtedy pipefail zgłasza błąd gunzip zamiast trafienia)
    local trafienia
    trafienia=$(gunzip -c "$wyjscie" | grep -ciF -f "$wzorce" || true)
    if [ "$trafienia" != 0 ]; then
        rm -f "$wyjscie" "$wzorce"
        echo "BLAD: w zrzucie został klucz Webservice albo e-mail ze sklepu. Zrzut usunięty." >&2
        exit 1
    fi
    echo "Zrzut bazy: OK (sprawdzono $(wc -l < "$wzorce") kluczy i e-maili, żadnego nie ma w zrzucie)"
    rm -f "$wzorce"
}

# Plik roboczy ma dane klientów, więc usuwamy go także po błędzie
ROBOCZY=
sprzataj() { rm -f "$ROBOCZY"; }

# Cała baza, bez pomijania tabel z BEZ_DANYCH. Plik trafia tylko do backups/, nigdy do repozytorium.
kopia() {
    if [ -d "$KOPIA" ]; then
        echo "BLAD: $KOPIA to katalog, a zmienna KOPIA ma być ścieżką pliku" >&2
        exit 1
    fi
    wymagaj_pelnej
    # Po odtworzeniu takiej kopii następny start sklepu mógłby zastąpić bazę zrzutem, razem z nowymi zamówieniami
    if [ "$(inicjalizacja_w_toku)" != 0 ]; then
        echo "BLAD: trwa inicjalizacja sklepu, w bazie nie ma jeszcze zamówień. Zrób kopię, gdy sklep wystartuje." >&2
        exit 1
    fi
    umask 077
    ROBOCZY=$KOPIA.tmp
    trap sprzataj EXIT
    echo "Kopia bazy: zapisuję $BAZA..."
    if ! zrzuc --skip-dump-date "$BAZA" | gzip > "$ROBOCZY" || ! kompletny "$ROBOCZY" || ! zrzut_sklepu "$ROBOCZY"; then
        echo "BLAD: kopia jest niepełna albo $BAZA to nie jest baza sklepu. Poprzednia kopia zostaje." >&2
        exit 1
    fi
    # Dopiero sprawdzona kopia zastępuje poprzednią
    mv "$ROBOCZY" "$KOPIA"
    echo "Kopia bazy: OK, $KOPIA ($(du -h "$KOPIA" | cut -f1))"
}

# Na serwerze nie mamy prawa usunąć i założyć bazy, więc usuwamy z niej tabele i widoki, oprócz tabeli $1
sql_usuwania() {
    echo "CREATE TABLE IF NOT EXISTS $PRZERWANE (id INT); SET FOREIGN_KEY_CHECKS = 0;"
    sql -N -e "SELECT CONCAT('DROP ', IF(TABLE_TYPE = 'VIEW', 'VIEW', 'TABLE'), ' IF EXISTS \`', TABLE_NAME, '\`;')
        FROM information_schema.TABLES
        WHERE TABLE_SCHEMA = '$BAZA' AND TABLE_NAME NOT IN ('$PRZERWANE', '${1:-}')"
}

# Zrzut innej, pustej albo niepełnej bazy też kończy się "-- Dump completed",
# a USE i CREATE DATABASE zapisałyby dane poza $BAZA.
# grep -c, a nie -q, z tego samego powodu co w zrzut()
zrzut_sklepu() {
    local nasze obce
    nasze=$(gunzip -c "$1" | grep -cE '^CREATE TABLE `ps_(configuration|orders)` ' || true)
    obce=$(gunzip -c "$1" | grep -ciE "^[[:space:]]*(USE|CREATE DATABASE)[[:space:]\`]|^CREATE TABLE \`$PRZERWANE\`" || true)
    [ "$nasze" = 2 ] && [ "$obce" = 0 ]
}

odtworz() {
    local kodowanie przed slad tabele
    ROBOCZY=$(mktemp)
    trap sprzataj EXIT
    cat > "$ROBOCZY"
    if ! kompletny "$ROBOCZY"; then
        echo "BLAD: zrzut bazy w kopii jest uszkodzony albo niepełny. Baza sklepu się nie zmieniła." >&2
        exit 1
    fi
    if ! zrzut_sklepu "$ROBOCZY"; then
        echo "BLAD: to nie jest pełna kopia bazy sklepu: brakuje tabel ps_configuration i ps_orders, plik wybiera inną bazę" >&2
        echo "(USE, CREATE DATABASE) albo powstał z niepełnej bazy. Baza sklepu się nie zmieniła." >&2
        exit 1
    fi

    # Baza od nowa, a nie tylko tabele z kopii: inaczej zostałyby tabele, których w kopii nie ma
    # (np. modułu zainstalowanego po jej zrobieniu). Kodowanie znaków zostaje takie jak było.
    if na_serwerze; then
        tabele=$(liczba_tabel)
        if [ "$tabele" != 0 ] && [ "${ZASTAP_BAZE:-}" != "$BAZA" ]; then
            echo "BLAD: baza $BAZA na $DB_SERVER ma już $tabele tabel. Odtworzenie kopii je usunie. Nic nie zmieniam." >&2
            slad=$(slad_przerwania)
            if [ "$slad" = 0 ]; then
                echo "Najpierw zrób kopię obecnej bazy. Potem potwierdź zmienną ZASTAP_BAZE=$BAZA." >&2
            else
                echo "Baza jest niepełna po przerwanym wczytywaniu. Jeśli jest nasza, potwierdź zmienną ZASTAP_BAZE=$BAZA." >&2
            fi
            exit 1
        fi
        echo "Baza: zastępuję $BAZA na $DB_SERVER kopią ($(du -h "$ROBOCZY" | cut -f1))..."
        przygotuj_serwer
        # Najpierw stan inicjalizacji: przerwane odtwarzanie nie może wyglądać jak przerwana inicjalizacja
        przed="DROP TABLE IF EXISTS $INICJALIZACJA;
$(sql_usuwania)"
    else
        echo "Baza: zastępuję $BAZA kopią ($(du -h "$ROBOCZY" | cut -f1))..."
        kodowanie=$(sql -N -e "SELECT CONCAT('CHARACTER SET ', DEFAULT_CHARACTER_SET_NAME, ' COLLATE ', DEFAULT_COLLATION_NAME)
            FROM information_schema.SCHEMATA WHERE SCHEMA_NAME = '$BAZA'")
        przed="DROP DATABASE \`$BAZA\`; CREATE DATABASE \`$BAZA\` $kodowanie;
USE \`$BAZA\`;"
    fi
    wczytaj_plik "$ROBOCZY" "$przed" ""
    echo "Baza: OK"

    # make init wczytuje zrzut z repozytorium, gdy w bazie jest inna wersja danych, i zastępuje nim całą bazę.
    # Na serwerze wczytaj tego nie robi.
    if ! na_serwerze && [ "$(wczytany_zrzut)" != "$(suma_zrzutu)" ]; then
        echo "UWAGA: kopia jest z innej wersji danych niż deploy/dane/sklep.sql.gz. Nie uruchamiaj make init," >&2
        echo "bo zastąpi bazę zrzutem z repozytorium i klienci oraz zamówienia z kopii znikną (docs/backup.md)." >&2
    fi
}

case "${1:-}" in
    wczytaj) wczytaj ;;
    zrzut) zrzut ;;
    oznacz) oznacz ;;
    kopia) kopia ;;
    odtworz) odtworz ;;
    sql) shift; sql "$BAZA" "$@" ;;
    *) echo "Użycie: $0 wczytaj|zrzut|oznacz|kopia|odtworz|sql" >&2; exit 2 ;;
esac
