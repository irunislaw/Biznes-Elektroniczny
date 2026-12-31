#!/bin/bash
# make test-init: sprawdza automatyczną inicjalizację (deploy/docker/sklep/init.php) na lokalnym MySQL,
# w tej samej wersji co na klastrze, zwykłym użytkownikiem i z hasłami w /run/secrets/.
#  1. pusta baza, złe archiwum zdjęć, kontener zabity w trakcie wczytywania zrzutu, pobierania zdjęć i miniatur,
#     a na koniec zawieszony, jak po awarii węzła,
#  2. dwa kontenery naraz kończą przerwaną inicjalizację,
#  3. drugie uruchomienie nic nie zmienia, a nowa wersja konfiguracji nie rusza danych, także gdy padnie w połowie,
#  4. baza z danymi bez stanu inicjalizacji, odtworzenie kopii w trakcie, cudza baza i brak połączenia: nic nie ginie.
# Potrzebuje deploy/dane/zdjecia.tar w wersji z zdjecia.sha256 albo zmiennej ZDJECIA_URL.
# Ma własne kontenery, sieć i wolumeny, więc nie rusza sklepu z make up. Na koniec je usuwa.
# Gotowy obraz sklepu zamiast budowania: SKLEP_IMAGE=<obraz> make test-init
set -euo pipefail
export MSYS_NO_PATHCONV=1

MYSQL_IMAGE=${MYSQL_IMAGE:-mysql:5.7.41}
P=be-test-init
# Numer i hasło są zmyślone
BAZA=BE_000000
HASLO=haslo-testowe
DOMENA=localhost:8443
sekrety=$(mktemp -d)

krok() { printf '\n== %s (%s s)\n' "$1" "$SECONDS"; }
blad() {
    echo "BLAD: $1" >&2
    docker logs --tail 30 "$P-sklep1" >&2 2>/dev/null || true
    exit 1
}
sprzataj() {
    docker rm -f -v "$P-mysql" "$P-pliki" "$P-sklep1" "$P-sklep2" "$P-zawieszony" "$P-zlehaslo" >/dev/null 2>&1 || true
    docker volume rm "$P-p" "$P-m" >/dev/null 2>&1 || true
    docker network rm "$P" >/dev/null 2>&1 || true
}
koniec() { sprzataj; rm -f "$sekrety"/*; rmdir "$sekrety"; }

# uruchom NAZWA [OPCJE DOCKERA...]
uruchom() {
    local nazwa=$1
    shift
    docker rm -f -v "$P-$nazwa" >/dev/null 2>&1 || true
    docker run -d --platform linux/amd64 --name "$P-$nazwa" --network "$P" \
        -v "$sekrety:/run/secrets:ro" -v "$P-p:/var/www/html/img/p" -v "$P-m:/var/www/html/img/m" \
        -e DB_SERVER="$P-mysql" -e DB_NAME="$BAZA" -e DB_USER="$BAZA" -e PS_DOMAIN="$DOMENA" -e PS_ENABLE_SSL=1 \
        -e ADMIN_MAIL=admin-test@example.com -e ZDJECIA_URL="$ZDJECIA_URL" -e ZDJECIA_PROCESY="$(nproc)" \
        "$@" "$SKLEP_IMAGE" >/dev/null
}
zapytaj() { docker exec -e MYSQL_PWD="$HASLO" "$P-mysql" mysql -N --default-character-set=utf8mb4 -u"$BAZA" "$BAZA" -e "$1"; }
dziennik() { docker logs "$P-$1" 2>&1; }
# czekaj_na_log NAZWA TEKST
czekaj_na_log() {
    for _ in $(seq 600); do
        if [ "$(dziennik "$1" | grep -cF "$2" || true)" != 0 ]; then return; fi
        [ "$(docker inspect -f '{{.State.Running}}' "$P-$1")" = true ] || blad "kontener $1 się zatrzymał, a miał napisać: $2"
        sleep 0.2
    done
    blad "kontener $1 nie napisał: $2"
}
czekaj_na_sklep() {
    for _ in $(seq 1200); do
        if docker exec "$P-$1" curl -fsS -o /dev/null http://127.0.0.1/zdrowie.php 2>/dev/null; then return; fi
        [ "$(docker inspect -f '{{.State.Running}}' "$P-$1")" = true ] || blad "kontener $1 się zatrzymał"
        sleep 1
    done
    blad "sklep $1 nie wstał w 20 minut"
}
# odmowa NAZWA TEKST: kontener ma się zatrzymać z błędem i z tym powodem
odmowa() {
    local kod
    kod=$(timeout 200 docker wait "$P-$1") || blad "kontener $1 działa, a miał odmówić"
    [ "$kod" != 0 ] || blad "kontener $1 skończył bez błędu"
    [ "$(dziennik "$1" | grep -cF "$2" || true)" != 0 ] || { dziennik "$1" >&2; blad "zły powód odmowy, miało być: $2"; }
    echo "OK, odmowa: $2"
}
liczniki() {
    zapytaj "SELECT (SELECT COUNT(*) FROM ps_product), (SELECT COUNT(*) FROM ps_image), (SELECT COUNT(*) FROM ps_customer),
        (SELECT COUNT(*) FROM ps_orders), (SELECT COUNT(*) FROM ps_homeslider_slides), (SELECT COUNT(*) FROM ps_carrier),
        (SELECT MD5(passwd) FROM ps_employee LIMIT 1)"
    docker run --rm -v "$P-p:/p:ro" -v "$P-m:/m:ro" --entrypoint sh "$SKLEP_IMAGE" -c 'find /p /m -name "*.jpg" | wc -l'
}
miniatury() { docker run --rm -v "$P-p:/p:ro" --entrypoint sh "$SKLEP_IMAGE" -c 'find /p -name "*-*.jpg" | wc -l'; }
bez_zmian() { [ "$(liczniki)" = "$przed" ] || blad "$1: dane się zmieniły. Było: $przed, jest: $(liczniki)"; echo "OK, dane bez zmian: $1"; }
na_strone() { zapytaj "SELECT value FROM ps_configuration WHERE name = 'PS_PRODUCTS_PER_PAGE'"; }
stan() { zapytaj "SELECT stan FROM inicjalizacja_sklepu"; }

sprzataj
trap koniec EXIT
trap 'exit 130' INT TERM

krok "Obraz, serwer $MYSQL_IMAGE i sekrety"
if [ -z "${SKLEP_IMAGE:-}" ]; then
    SKLEP_IMAGE=$P-sklep
    docker build -q --platform linux/amd64 -f deploy/docker/sklep/Dockerfile -t "$SKLEP_IMAGE" .
fi
docker network create "$P" >/dev/null
docker volume create "$P-p" >/dev/null
docker volume create "$P-m" >/dev/null
docker run -d --platform linux/amd64 --name "$P-mysql" --network "$P" --tmpfs /var/lib/mysql \
    -e MYSQL_ROOT_PASSWORD="$HASLO" -e MYSQL_DATABASE="$BAZA" -e MYSQL_USER="$BAZA" -e MYSQL_PASSWORD="$HASLO" \
    "$MYSQL_IMAGE" >/dev/null
if [ -z "${ZDJECIA_URL:-}" ]; then
    [ "$(sha256sum < deploy/dane/zdjecia.tar | cut -d' ' -f1)" = "$(cut -d' ' -f1 deploy/dane/zdjecia.sha256)" ] \
        || blad "deploy/dane/zdjecia.tar ma inną wersję niż zdjecia.sha256. Podaj ZDJECIA_URL"
    # Wolniej niż bez limitu, żeby zdążyć zabić kontener w trakcie
    printf 'server { listen 80; location / { root /pliki; limit_rate 80m; } }\n' > "$sekrety/nginx.conf"
    docker create --name "$P-pliki" --network "$P" -v "$PWD/deploy/dane/zdjecia.tar:/pliki/zdjecia.tar:ro" \
        nginx:1.27-alpine >/dev/null
    docker cp -q "$sekrety/nginx.conf" "$P-pliki:/etc/nginx/conf.d/default.conf"
    docker start "$P-pliki" >/dev/null
    rm -f "$sekrety/nginx.conf"
    ZDJECIA_URL=http://$P-pliki/zdjecia.tar
fi
printf %s "$HASLO" > "$sekrety/db_password"
printf %s "haslo-panelu-testowe" > "$sekrety/admin_password"
for nazwa in cookie_key secret; do openssl rand -hex 28 > "$sekrety/$nazwa"; done
openssl rand -hex 16 > "$sekrety/cookie_iv"
docker run --rm --entrypoint php "$SKLEP_IMAGE" -r 'require "/var/www/html/vendor/autoload.php";
    echo Defuse\Crypto\Key::createNewRandomKey()->saveToAsciiSafeString();' > "$sekrety/new_cookie_key"
# Odmowa trwa 2 minuty (czekanie na bazę), więc sprawdzamy ją na końcu
uruchom zlehaslo -e DB_USER=nie_ma_takiego

krok "1/4 Pusta baza i przerwana inicjalizacja"
uruchom sklep1
czekaj_na_log sklep1 "wczytuję zrzut"
for _ in $(seq 100); do
    [ "$(zapytaj "SHOW TABLES LIKE 'ps\_c%'" | wc -l)" -lt 10 ] || break
    sleep 0.1
done
docker kill "$P-sklep1" >/dev/null
[ "$(stan)" = "w toku" ] || blad "po zabiciu kontenera stan to nie: w toku"
[ "$(zapytaj "SHOW TABLES LIKE 'przerwane_odtwarzanie'" | wc -l)" = 1 ] || blad "zrzut zdążył się wczytać, test niczego nie sprawdza"
echo "OK, zabity w trakcie wczytywania zrzutu, tabel: $(zapytaj "SHOW TABLES" | wc -l)"

# Archiwum z innej wersji danych. Swarm uruchamia kontener w kółko, więc drugi raz nie może go pobierać.
tar -cf "$sekrety/zle.tar" -C deploy/dane zdjecia.sha256
uruchom sklep1 -e ZDJECIA_URL=file:///run/secrets/zle.tar
odmowa sklep1 "nie pasuje do zrzutu bazy"
uruchom sklep1 -e ZDJECIA_URL=file:///run/secrets/zle.tar
odmowa sklep1 "było już sprawdzone"
[ "$(dziennik sklep1 | grep -cF "Pobieram i rozpakowuję" || true)" = 0 ] || blad "złe archiwum pobrało się drugi raz"

uruchom sklep1
czekaj_na_log sklep1 "Pobieram i rozpakowuję"
sleep 3
docker kill "$P-sklep1" >/dev/null
[ "$(stan)" = "w toku" ] || blad "po zabiciu kontenera stan to nie: w toku"
[ "$(dziennik sklep1 | grep -cF "Zdjęcia z archiwum: OK" || true)" = 0 ] || blad "zdjęcia zdążyły się rozpakować, test niczego nie sprawdza"
echo "OK, zabity w trakcie pobierania zdjęć"

uruchom sklep1
# Bez czekania: archiwum może mieć już wszystkie miniatury i ten etap trwa wtedy chwilę
czekaj_na_log sklep1 "Uzupełniam brakujące"
docker kill "$P-sklep1" >/dev/null
[ "$(stan)" = "w toku" ] || blad "po zabiciu kontenera stan to nie: w toku"
echo "OK, zabity w trakcie miniatur, gotowych: $(miniatury)"

# Po awarii węzła baza nie wie, że kontener zniknął, a jego połączenie nadal trzyma blokadę
uruchom zawieszony
czekaj_na_log zawieszony "Uzupełniam brakujące"
docker pause "$P-zawieszony" >/dev/null
gotowe=$(miniatury)
echo "OK, zawieszony w trakcie miniatur, gotowych: $gotowe"

krok "2/4 Dwa kontenery naraz kończą inicjalizację"
uruchom sklep1
uruchom sklep2
czekaj_na_sklep sklep1
czekaj_na_sklep sklep2
[ "$(stan)" = gotowe ] || blad "stan po inicjalizacji: $(stan)"
[ "$({ dziennik sklep1; dziennik sklep2; } | grep -cF "Przerwana inicjalizacja")" = 1 ] || blad "inicjalizację robił nie dokładnie jeden kontener"
[ "$({ dziennik sklep1; dziennik sklep2; } | grep -cF "Archiwum zdjęć jest już rozpakowane")" = 1 ] || blad "archiwum pobrało się drugi raz"
[ "$({ dziennik sklep1; dziennik sklep2; } | sed -n 's/.*nowe miniatury \([0-9]*\),.*/\1/p' | awk '{ s += $1 } END { print s }')" \
    = "$(($(miniatury) - gotowe))" ] || blad "gotowe miniatury powstały drugi raz"
[ "$(docker exec "$P-sklep1" find /var/www/html/img/p -name '*.tmp' | wc -l)" = 0 ] || blad "zostały niedokończone miniatury"
docker unpause "$P-zawieszony" >/dev/null
odmowa zawieszony "w trakcie inicjalizacji"
# Kończy się w połowie zapisu, więc może zostawić pliki .tmp, ale tylko obok gotowych miniatur
[ "$(docker exec "$P-sklep1" find /var/www/html/img/p -name '*.tmp' -exec sh -c '[ -s "${1%.tmp}" ] || echo "$1"' _ {} \; | wc -l)" = 0 ] \
    || blad "wznowiony kontener zostawił miniaturę bez gotowego pliku"
docker exec -i -e MYSQL_PWD="$HASLO" "$P-mysql" mysql -t --default-character-set=utf8mb4 -u"$BAZA" "$BAZA" \
    < deploy/sprawdz/metryki.sql > "$sekrety/metryki"
cat "$sekrety/metryki"
grep -qF "| OK" "$sekrety/metryki" || blad "brak metryk"
if grep -qF "BŁĄD" "$sekrety/metryki"; then blad "metryki danych się nie zgadzają"; fi
for sklep in sklep1 sklep2; do
    docker exec "$P-$sklep" curl -fsS -H "Host: $DOMENA" -H "X-Forwarded-Proto: https" http://127.0.0.1/ > "$sekrety/strona"
    grep -qF 'lang="pl' "$sekrety/strona" || blad "$sklep: strona główna nie jest po polsku"
    grep -qF 'themes/gitara' "$sekrety/strona" || blad "$sklep: strona główna bez motywu gitara"
    grep -qF 'slide_dunlop' "$sekrety/strona" || blad "$sklep: strona główna bez naszych slajdów"
done
[ "$(docker exec -u www-data "$P-sklep1" bash /opt/dane/zdjecia.sh uzupelnij | grep -vcE "nowe oryginały 0, nowe miniatury 0, brak pliku 0$")" = 1 ] \
    || blad "po inicjalizacji brakowało zdjęć albo miniatur"
docker rm -f -v "$P-sklep2" >/dev/null

krok "3/4 Kolejne uruchomienia"
zapytaj "INSERT INTO ps_customer (id_shop_group, id_shop, id_gender, id_default_group, firstname, lastname,
    email, passwd, secure_key, date_add, date_upd)
    VALUES (1, 1, 1, 3, 'Test', 'Zażółć', 'test-init@example.com', '-', '-', NOW(), NOW());
    SET sql_mode = ''; INSERT INTO ps_orders (reference) VALUES ('TESTOWE');
    UPDATE ps_employee SET passwd = 'zmienione-w-panelu';
    UPDATE ps_configuration SET value = '12' WHERE name = 'PS_PRODUCTS_PER_PAGE'"
przed=$(liczniki)
uruchom sklep1
czekaj_na_sklep sklep1
bez_zmian "drugie uruchomienie"
[ "$(na_strone)" = 12 ] || blad "zwykły restart nadpisał ustawienie z panelu"

# Nowy obraz ma inną wersję konfiguracji. Zły identyfikator GA4 nie może jej przerwać.
zapytaj "UPDATE inicjalizacja_sklepu SET konfiguracja = 'starsza'"
uruchom sklep1 -e GA_ACCOUNT_ID=g-zly
czekaj_na_sklep sklep1
[ "$(dziennik sklep1 | grep -cF "UWAGA: ustawienie Google Analytics" || true)" = 1 ] || blad "brak ostrzeżenia o złym GA_ACCOUNT_ID"
bez_zmian "nowa wersja konfiguracji"
[ "$(na_strone)" = 16 ] || blad "nowa wersja konfiguracji się nie wczytała"

# Konfiguracja nowego obrazu pada w połowie, a Swarm wraca do poprzedniego obrazu
echo nowa > "$sekrety/config-version"
cat > "$sekrety/configure.sh" <<'SH'
php -r 'require "/var/www/html/config/config.inc.php"; Configuration::updateValue("PS_PRODUCTS_PER_PAGE", 99);'
exit 1
SH
uruchom sklep1 -v "$sekrety/config-version:/opt/start/config-version:ro" -v "$sekrety/configure.sh:/opt/start/configure.sh:ro"
odmowa sklep1 "/opt/start/configure.sh"
[ "$(na_strone)" = 99 ] || blad "konfiguracja nic nie zmieniła, test niczego nie sprawdza"
# Poprzedni obraz już działał na tej bazie, więc musi wstać, nawet gdy dane z panelu nie pasują też do jego konfiguracji
uruchom sklep1 -v "$sekrety/configure.sh:/opt/start/configure.sh:ro"
czekaj_na_sklep sklep1
[ "$(dziennik sklep1 | grep -cF "UWAGA: konfiguracja" || true)" = 1 ] || blad "brak ostrzeżenia o nieudanej konfiguracji"
echo "OK, poprzedni obraz działa mimo nieudanej konfiguracji"
uruchom sklep1
czekaj_na_sklep sklep1
bez_zmian "powrót do poprzedniego obrazu"
[ "$(na_strone)" = 16 ] || blad "po powrocie do poprzedniego obrazu zostały ustawienia z nieudanego"

# Kopia ze stanem „w toku” po odtworzeniu pozwoliłaby wczytać zrzut do bazy z zamówieniami
zapytaj "UPDATE inicjalizacja_sklepu SET stan = 'w toku'"
if docker exec "$P-sklep1" bash /opt/dane/baza.sh kopia >/dev/null 2>&1; then blad "kopia powstała w trakcie inicjalizacji"; fi
zapytaj "UPDATE inicjalizacja_sklepu SET stan = 'gotowe'"
docker exec "$P-sklep1" bash /opt/dane/baza.sh kopia >/dev/null || blad "kopia gotowego sklepu się nie udała"
echo "OK, kopia tylko z gotowego sklepu"

krok "4/4 Bazy, których nie wolno ruszyć"
for zmiana in "DROP TABLE inicjalizacja_sklepu" "DELETE FROM inicjalizacja_sklepu"; do
    zapytaj "$zmiana"
    uruchom sklep1
    czekaj_na_sklep sklep1
    bez_zmian "dane bez stanu inicjalizacji ($zmiana)"
    [ "$(stan)" = gotowe ] || blad "stan się nie zapisał"
done

zapytaj "CREATE TABLE przerwane_odtwarzanie (id INT)"
uruchom sklep1
odmowa sklep1 "baza jest niepelna"
bez_zmian "przerwane odtwarzanie kopii"
zapytaj "DROP TABLE przerwane_odtwarzanie"

# Ktoś odtwarza kopię z zamówieniami, gdy inicjalizacja jest przy zdjęciach. Udaje to podmieniony zdjecia.sh.
echo "bash /opt/dane/baza.sh sql -e \"UPDATE inicjalizacja_sklepu SET stan = 'gotowe'\"" > "$sekrety/zdjecia.sh"
zapytaj "UPDATE inicjalizacja_sklepu SET stan = 'w toku'"
uruchom sklep1 -v "$sekrety/zdjecia.sh:/opt/dane/zdjecia.sh:ro"
odmowa sklep1 "w trakcie inicjalizacji"
bez_zmian "odtworzenie kopii w trakcie inicjalizacji"

docker exec -i -e MYSQL_PWD="$HASLO" "$P-mysql" mysql -uroot <<SQL
CREATE DATABASE inna;
CREATE TABLE inna.cudza (id INT);
GRANT ALL ON inna.* TO $BAZA;
SQL
uruchom sklep1 -e DB_NAME=inna
odmowa sklep1 "nie ma tabel sklepu"
[ "$(zapytaj "SELECT GROUP_CONCAT(TABLE_NAME) FROM information_schema.TABLES WHERE TABLE_SCHEMA = 'inna'")" = cudza ] \
    || blad "cudza baza się zmieniła"

# Jedno zdjęcie zginęło po rozpakowaniu. Sklep bez niego jest lepszy niż kontener, który nigdy nie wstanie.
# Zdjęcia produktów mają w nazwie numer. Pliki takie jak pl.jpg to obrazki zastępcze PrestaShop.
docker run --rm -v "$P-p:/p" --entrypoint sh "$SKLEP_IMAGE" -c 'mv /p/.zdjecia /p/.zdjecia-archiwum
    mv "$(find /p -name "[0-9]*.jpg" ! -name "*-*" | head -n 1)" /p/zgubione'
zapytaj "UPDATE inicjalizacja_sklepu SET stan = 'w toku'"
uruchom sklep1
czekaj_na_sklep sklep1
[ "$(stan)" = gotowe ] || blad "brak jednego zdjęcia zatrzymał inicjalizację"
[ "$(dziennik sklep1 | grep -cF "UWAGA: brakuje" || true)" = 1 ] || blad "brak ostrzeżenia o zgubionym zdjęciu"
echo "OK, sklep działa bez jednego zdjęcia"

odmowa zlehaslo "brak polaczenia z baza"

printf '\nWszystko OK na %s (%s s)\n' "$MYSQL_IMAGE" "$SECONDS"
