# ADR-0004: Obraz sklepu

- **Status:** proponowana
- **Data:** 2026-12-27
- **Autor:** Tymon Dera
- **Zadanie:** BE-52

## Kontekst

W etapie 1 sklep instaluje się przy pierwszym `make up`, a `make init` dogrywa motyw, moduły i konfigurację. Na klastrze tak się nie da, ponieważ instalator PrestaShop domyślnie kasuje istniejące tabele, a baza stoi na wspólnym serwerze. Potrzebny jest własny obraz, który startuje na gotowej bazie.

Ograniczenia:
- Obraz ≤1,2 GB, `linux/amd64`, budowany wieloetapowo.
- Bez haseł, katalogu `install`, `parameters.php` i zdjęć produktów.
- Każdy start daje ten sam sklep: po polsku, z motywem `gitara`.

Oficjalny obraz `prestashop/prestashop:8.2.8-8.1-apache` zajmuje 2,13 GB (`docker image ls`), bo zawiera dwie kopie sklepu i kompilatory. Ma też domyślne hasła w `ENV`, widoczne w `docker history`. Może więc posłużyć do budowania, ale nie jako obraz końcowy.

## Rozważane opcje

### Opcja 1: zamrożony zainstalowany sklep (wariant A)

W etapie budowania startuje tymczasowa MariaDB, działa instalator i skrypty z `deploy/config/`. Do obrazu końcowego trafia gotowy `/var/www/html`.

- plusy:
  - pliki tworzy ten sam instalator i te same skrypty co w etapie 1, więc nic nie zostanie pominięte
  - polska paczka językowa jest pobierana przy budowaniu, a nie przy starcie na klastrze
  - błąd instalacji zatrzymuje budowanie, a nie wdrożenie
- minusy:
  - dłuższe budowanie
  - na czas budowania trzeba uruchomić bazę danych
  - trzeba usunąć pliki, które zostawia instalacja (`parameters.php`, cache)

### Opcja 2: pliki z archiwum PrestaShop (wariant B)

Rozpakowujemy archiwum PrestaShop i dokładamy motyw, moduły i konfigurację, bez instalatora i bazy.

- plusy:
  - szybsze i prostsze budowanie
  - nie powstaje `parameters.php` z danymi z instalacji
- minusy:
  - trzeba samemu odtworzyć to, co robi instalator: paczkę językową, szablony e-maili, `.htaccess`, `config/themes`
  - skrypty z `deploy/config/` wymagają bazy, a zapisują też pliki (logo, slajdy, loga przewoźników), które trzeba by skopiować osobno
  - pominięty plik widać dopiero w działającym sklepie

## Decyzja

Wybieramy opcję 1: zamrożony zainstalowany sklep, ponieważ:
- korzysta z instalatora i skryptów, które już działają w etapie 1
- dłuższe budowanie jest mniejszym problemem niż brakujący plik na klastrze
- start kontenera nie wymaga instalatora ani pobierania plików

Obraz końcowy powstaje z `php:8.1.34-apache-bookworm`. To ta sama wersja PHP co w oficjalnym obrazie, więc rozszerzenia można skopiować z etapu budowania. Kompilatory z tego obrazu usuwamy, a wynik kopiujemy do pustego obrazu (`FROM scratch`), bo samo usunięcie plików w kolejnej warstwie nie zmniejsza rozmiaru. Dlatego `Dockerfile` ma etap pośredni oprócz budowania i obrazu końcowego.

Pomiary (`docker image ls`, Linux, obrazy bazowe już pobrane):
- obraz z kompilatorami: 1,14 GB, bardzo blisko limitu
- obraz końcowy: 910 MB (811 MB bez klienta bazy)
- pierwsze budowanie: 45 s

Skrypt startowy przy każdym uruchomieniu tworzy `parameters.php` ze zmiennych i `/run/secrets/`, czeka na bazę, ustawia domenę, generuje `.htaccess` i uruchamia Apache. Zrzut wczytuje tylko do pustej bazy ([ADR-0005](0005-automatyczna-inicjalizacja.md)). Klucze sklepu (`cookie_key`, `cookie_iv`, `new_cookie_key`, `secret`) są w secrets, bo ich zmiana wylogowałaby klientów. Skrypt podmienia też domenę w szablonach e-maili, bo przy budowaniu wpisuje się do nich `https://localhost`.

Apache ma limit 10 procesów na kontener (`mpm-prefork.conf`), ponieważ każdy proces może zająć połączenie do wspólnej bazy.

Healthcheck (`zdrowie.php`) korzysta z tych samych 10 procesów co klienci, więc pod obciążeniem czeka w kolejce. Lokalnie, przy limicie 1 CPU i 40 klientach naraz, odpowiadał ok. 2 s, a w innym pomiarze do 4 s. W pliku stacku ustawiamy więc zapas, np. `timeout: 15s` i `retries: 5`, żeby Swarm nie restartował działającego sklepu.

Obraz zawiera klienta bazy (`mariadb-client`), bo `deploy/dane/baza.sh` ma działać w kontenerze sklepu (BE-55).

Obrazy bazowe są przypięte przez `@sha256:...`, bo ten sam tag może z czasem wskazywać inną zawartość. Nowsze wersje, także z poprawkami bezpieczeństwa, wymagają ręcznej zmiany digestu.

### Zmienne i sekrety

| Zmienna | Znaczenie |
|---|---|
| `DB_SERVER` | host bazy |
| `DB_PORT` | port bazy, opcjonalny, domyślnie `3306` |
| `DB_NAME`, `DB_USER` | nazwa bazy i użytkownik |
| `PS_DOMAIN` | domena sklepu, z portem, jeśli jest inny niż 443 |
| `PS_ENABLE_SSL` | `1` włącza HTTPS |
| `GA_ACCOUNT_ID` | identyfikator strumienia GA4, opcjonalny, stosowany przy każdym starcie |

Oprócz `GA_ACCOUNT_ID` nie ma ich w `.env.example`, bo ten plik dotyczy lokalnego `deploy/compose.yaml`.

Sekrety kontener czyta z `/run/secrets/<nazwa>`. Nazwy w kontenerze są stałe, a sekret z prefiksem stacku i numerem wersji wskazuje się w pliku stacku (`source` i `target`).

| Sekret | Jak powstaje |
|---|---|
| `db_password` | hasło użytkownika bazy |
| `cookie_key` | `openssl rand -hex 28` |
| `cookie_iv` | `openssl rand -hex 16` |
| `secret` | `openssl rand -hex 28` |
| `new_cookie_key` | klucz biblioteki Defuse, losowy ciąg nie zadziała |

Komenda do `new_cookie_key`, uruchamiana na własnym komputerze, nie na klastrze. Wypisuje klucz na ekran:

```bash
docker run --rm --entrypoint php <obraz sklepu> -r 'require "/var/www/html/vendor/autoload.php"; echo Defuse\Crypto\Key::createNewRandomKey()->saveToAsciiSafeString();'
```

Czterech kluczy sklepu nie zmieniamy po uruchomieniu, bo wylogowałoby to klientów.

### Jednorazowa konfiguracja po wczytaniu zrzutu

**Potrzebna tylko po ręcznym wczytaniu zrzutu.** Do pustej bazy kontener sam wczytuje zrzut i ją konfiguruje ([ADR-0005](0005-automatyczna-inicjalizacja.md)).

Skrypty z `deploy/config/` przy budowaniu zmieniają tylko tymczasową bazę, a zrzut jest od nich starszy. Po wczytaniu zrzutu trzeba więc raz uruchomić je w kontenerze sklepu, razem z pełnym `dopasuj.php`. Bez tego sklep ma slajdy demo i stary układ menu, do panelu nie da się zalogować, a sekrety newslettera są puste.

W powłoce kontenera, z hasłem wpisanym z klawiatury, żeby nie zostało w historii:

```bash
read -rs ADMIN_PASSWD; export ADMIN_PASSWD ADMIN_MAIL=<adres>
runuser -g www-data -u www-data -- bash -euc 'php /opt/dane/dopasuj.php
for s in theme locale taxes payments carriers mail cookies omnibus analityka zdarzenia cms uklad slides; do php /opt/prestashop-config/$s.php; done'
```

Potem trzeba wymienić **wszystkie** kontenery sklepu na nowe, także ten, w którym działały skrypty. Każdy ma własny `var/cache`, więc pozostałe repliki nadal pokazywałyby stare menu i slajdy demo. Nowy kontener startuje z pustym cache. Na klastrze robi to człowiek. Klaster jest wspólny, więc wpisujemy pełną nazwę naszej usługi, bez zmiennej, i sprawdzamy ją przed uruchomieniem (`<NR>` to numer z przydzielonej nazwy stacku):

```bash
docker service update --force "BE_<NR>_prestashop"
```

Konfiguracji nie uruchamiamy przy każdym starcie, bo skrypty nadpisałyby zmiany z panelu. Kontener robi to sam tylko wtedy, gdy w obrazie zmieniła się jej wersja.

## Konsekwencje

- zyskujemy: ten sam sklep przy każdym starcie, start bez instalatora, powrót do poprzedniej wersji przez zmianę tagu obrazu
- na co uważać: moduły i pliki dodane w panelu znikają razem z kontenerem, więc zmiany robimy w repozytorium i budujemy nowy obraz, zrzut bazy i obraz muszą pochodzić z tej samej wersji PrestaShop, PHP 8.1 nie ma już wsparcia, więc skan obrazu może zgłaszać podatności
- co trzeba zrobić dalej:
  - wolumen na zdjęcia tylko dla `img/p` i `img/m`, żeby nie zasłonić logo i grafik z obrazu (BE-53, BE-54)
  - jednorazowa konfiguracja po wczytaniu zrzutu: ręcznie w BE-58, automatycznie w BE-60
  - ostateczny limit procesów Apache (BE-69)
  - na klastrze jest MySQL 5.7.41. Lokalnie import zrzutu, start i jednorazowa konfiguracja działają na MySQL 5.7.41 i 8.0 oraz MariaDB 10.11
  - publikacja w GHCR (BE-57)
