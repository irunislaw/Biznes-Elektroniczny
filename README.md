# Sklep z instrumentami muzycznymi na PrestaShop
Projekt zespołowy z przedmiotu Biznes Elektroniczny na Politechnice Gdańskiej. Sklep odwzorowuje asortyment sklepu [gitara-sklep.pl](https://gitara-sklep.pl): kategorie, produkty, zdjęcia, ceny i promocje pobrane scraperem i wgrane do sklepu importem. Zamówienia nie są realizowane, a dane sprzedawcy są fikcyjne.

- PrestaShop 8.2.8 (obraz `prestashop/prestashop:8.2.8-8.1-apache`, PHP 8.1), baza MariaDB 10.11
- kontenery (Docker Compose, [`deploy/compose.yaml`](deploy/compose.yaml)): `prestashop`, `db`, `nginx` (HTTPS), `mailpit` (poczta testowa), `playwright` (testy E2E)

# Skład zespołu
Tymon Dera, Maria Rek, Seweryn Grabowski, Aleksandra Wiśniewska, Michał Irek

# Uruchomienie
Wymagania: Docker z Docker Compose v2 (na Windowsie Docker Desktop), `make`, git. Na Windowsie polecenia wpisujemy w Git Bash. Porty 8080, 8443, 8025 i 9323 muszą być wolne.

1. Sklonuj repozytorium i wejdź do jego katalogu.
2. `cp .env.example .env` (opcjonalnie zmień hasła w `.env`). Jeśli repozytorium jest prywatne, wpisz też `GITHUB_TOKEN` (zobacz [Prywatne repozytorium](#prywatne-repozytorium)).
3. `make up` uruchamia kontenery. Przy pierwszym starcie instalator PrestaShop zakłada sklep. Postęp widać w `make logs`.
4. `make init` czeka na koniec instalacji i wgrywa dane sklepu: kategorie, produkty, zdjęcia i stany magazynowe. Potem włącza motyw i konfiguruje język, walutę, podatki, płatności, przewoźników, pocztę, informację o cookies, Omnibus, strony informacyjne i stronę główną. Można go uruchomić od razu po `make up`.
5. Adresy:
   - sklep: https://localhost:8443 (http://localhost:8080 przekierowuje na HTTPS)
   - panel administracyjny: https://localhost:8443/admin-panel (login `ADMIN_MAIL` / `ADMIN_PASSWORD` z `.env`)
   - Mailpit: http://localhost:8025

   Przeglądarka ostrzeże o niezaufanym certyfikacie. To normalne: `make up` tworzy certyfikat self-signed dla localhost w `deploy/certs/` (ważny 365 dni, nie trafia do repozytorium).

`make down` zatrzymuje kontenery, dane zostają w wolumenach. `make reset` usuwa kontenery razem z wolumenami (baza i pliki sklepu), więc następne `make up` instaluje sklep od zera. Klientów i zamówienia można przed tym zachować w kopii zapasowej ([`make backup`](#kopia-zapasowa)).

## Czas uruchomienia
Pomiar od `git clone` do działającego sklepu z pełnymi danymi: `git clone`, `cp .env.example .env`, `make up`, `make init`. Limit: 15 min, cel: ≤10 min.

| Osoba | System | Łącze | Obrazy Dockera pobrane wcześniej? | Czas |
|---|---|---|---|---|
| Michał Irek | Windows 11, Docker Desktop | około 700 mb/s | tak | 173 s (2 min 53 s) |
| _do uzupełnienia_ | Linux albo macOS | | | |

# Dane sklepu
Produkty nie są importowane na każdym komputerze. Osoba, która zrobiła import, zapisuje zrzut sklepu (`make zrzut`), a `make init` odtwarza go u innych. Uzasadnienie i rozważane opcje są w [ADR-0002](docs/adr/0002-inicjalizacja-danych.md). Pliki z danymi:

| Co | Gdzie | Rozmiar |
|---|---|---|
| zrzut bazy | [`deploy/dane/sklep.sql.gz`](deploy/dane/) w repozytorium | do kilku MB |
| zdjęcia produktów (`img/p`) i loga marek (`img/m`) | archiwum `zdjecia.tar` w [GitHub Releases](https://github.com/irunislaw/Biznes-Elektroniczny/releases), tag z `ZDJECIA_URL` w `.env.example` (teraz `dane-v6`) | ok. 300 MB |
| suma SHA-256 archiwum | [`deploy/dane/zdjecia.sha256`](deploy/dane/) w repozytorium | |

Releases to zakładka GitHuba z plikami do pobrania przypiętymi do tagu. Adres archiwum jest w `ZDJECIA_URL` w `.env`.

## Co robi `make init`
Skrypt [`deploy/scripts/init.sh`](deploy/scripts/init.sh):
1. czeka, aż instalator PrestaShop skończy pracę, i kopiuje do sklepu moduł [`shop/modules/becookiebanner`](shop/modules/becookiebanner/) (pasek z informacją o cookies) i motyw [`shop/themes/gitara`](shop/themes/gitara/). Robi to przed wczytaniem zrzutu, bo PrestaShop nie uruchamia się, gdy baza ma włączony motyw, którego plików nie ma,
2. wczytuje zrzut bazy ([`baza.sh wczytaj`](deploy/dane/baza.sh)),
3. pobiera archiwum zdjęć spod `ZDJECIA_URL`, sprawdza jego sumę SHA-256 i rozpakowuje je do `img/p`, a loga marek do `img/m` ([`zdjecia.sh`](deploy/dane/zdjecia.sh)). Potem tworzy brakujące miniatury w tylu procesach, ile rdzeni ma Docker ([`zdjecia.php`](deploy/dane/zdjecia.php)),
4. ustawia z `.env` domenę i SSL (`PS_SHOP_DOMAIN`, `PS_SHOP_DOMAIN_SSL`, tabela `ps_shop_url`), bo zrzut ma adres z komputera, na którym powstał. Ustawia też e-mail i hasło administratora (`ADMIN_MAIL`, `ADMIN_PASSWORD`) ([`dopasuj.php`](deploy/dane/dopasuj.php)),
5. kopiuje moduły [`shop/modules/becookiebanner`](shop/modules/becookiebanner/) (pasek z informacją o cookies), [`shop/modules/beomnibus`](shop/modules/beomnibus/) (najniższa cena z 30 dni, [Omnibus](#omnibus-najniższa-cena-z-30-dni)) i [`shop/modules/beanalityka`](shop/modules/beanalityka/) ([własne zdarzenia GA4](#własne-zdarzenia)) oraz motyw [`shop/themes/gitara`](shop/themes/gitara/) do sklepu, uruchamia skrypty z [`deploy/config/`](deploy/config/) (w tym instalację modułów i włączenie motywu), generuje polskie szablony e-maili, konfiguruje Webservice i czyści cache sklepu.

**Drugie uruchomienie niczego nie psuje.** Zrzut i zdjęcia wczytują się tylko wtedy, gdy w sklepie jest inna wersja danych (suma SHA-256 zrzutu jest zapisana w `ps_configuration`, a suma archiwum w `img/p/.zdjecia`). Konta i zamówienia z testów zostają, a hasło administratora nie jest haszowane od nowa. Po zmianie `sklep.sql.gz` w repozytorium (`git pull`) `make init` wczytuje nową wersję i zastępuje nią bazę. Żeby wrócić do czystych danych, wystarczy `make reset`, `make up` i `make init`.

**Gdy archiwum jest niedostępne** (brak sieci do GitHuba, plik usunięty, prywatne repozytorium bez tokenu), `make init` pobiera zdjęcia z adresów zapisanych przez scraper w `scraper-results/results.json`. Robi to tym samym kodem co scraper (`download_images.py --bez-zapisu` w kontenerze Pythona), więc z tym samym User-Agentem, `robots.txt`, limitem 2 zapytań/s i skalowaniem. Pełny zbiór to ok. 6700 zdjęć, czyli ok. 1 h. Zdjęcia, które już są w `scraper-results/images/`, nie są pobierane. Tą ścieżką nie wracają loga marek (`img/m`): marki są w bazie, ale bez obrazków, dopóki nie uruchomisz importu, który wgra brakujące loga. Import wysyła zdjęcia produktu w kolejności `image_files`, więc zdjęcie na pozycji N w sklepie to N-ty plik z `image_files` produktu o `reference` równym id ze sklepu źródłowego.

**Archiwum ma mniej niż 1 GB**, a całe `img/` w sklepie ok. 330 MB (2 zdjęcia na produkt, dłuższy bok do 1000 px, JPEG 80). Gdyby przekroczyło limit, `make zrzut` pominie w nim największe typy miniatur, a `make init` utworzy je z oryginałów. Oryginały są w archiwum zawsze.

**Strony informacyjne, stopkę i opis na stronie głównej** ustawia [`deploy/config/cms.php`](deploy/config/cms.php): strony O sklepie, Regulamin, Polityka prywatności, Dostawa i Formy płatności (przy pierwszym uruchomieniu przerabia strony demo instalatora, a stronę `legal-notice` wyłącza), linki w stopce, nazwę i fikcyjny adres sklepu oraz opis na stronie głównej. Treści są w plikach [`deploy/config/cms/`](deploy/config/cms/), np. `regulamin.html` (UTF-8 bez BOM). Po zmianie pliku wystarczy `make init`.

## Prywatne repozytorium
Plik z Releases prywatnego repozytorium nie pobierze się bez logowania. Wtedy w `.env` trzeba wpisać token:
1. GitHub → Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token.
2. Resource owner: właściciel repozytorium (`irunislaw`). Repository access: Only select repositories → to repozytorium. Permissions → Repository permissions → Contents: Read-only.
3. Token wpisać w `.env` jako `GITHUB_TOKEN=...`, potem `make up` i `make init`.

Jeśli repozytorium nie ma na liście (token fine-grained obejmuje tylko repozytoria wybranego właściciela), token może wygenerować właściciel repozytorium. Można też użyć tokenu classic z zakresem `repo`, ale on daje dostęp do wszystkich Twoich repozytoriów.

Sprawdzenie tokenu (w Git Bash, token nie trafia do historii poleceń):
```bash
read -rs T && curl -s -H "Authorization: Bearer $T" \
  https://api.github.com/repos/irunislaw/Biznes-Elektroniczny/releases/tags/dane-v6 | grep '"name"'
```
Na liście powinno być `"name": "zdjecia.tar"`.

Z tokenem archiwum jest pobierane przez API GitHuba (`/repos/.../releases/assets/<id>`), bo adres ze strony wymaga zalogowania w przeglądarce. Token jest tylko w `.env`, który nie trafia do repozytorium.

## Odświeżenie danych (`make zrzut`)
Po zmianie wyników scrapera albo importu:
1. Pobierz zdjęcia (`python download_images.py` w `scraper/`).
2. `make reset`, `make up`, `make init DANE=0`. `DANE=0` pomija wczytanie starego zrzutu, więc sklep ma tylko dane demo instalatora. Import usuwa je sam, a istniejących produktów nie aktualizuje.
3. Import (`deploy/import/`).
4. Od razu po imporcie, przed testami w sklepie (zamówienia zmieniają stany magazynowe) i przed kolejnym `make init` (wczytałby stary zrzut), uruchom `make zrzut`. Skrypt [`deploy/scripts/zrzut.sh`](deploy/scripts/zrzut.sh) zapisuje `deploy/dane/sklep.sql.gz`, `deploy/dane/zdjecia.tar` i `deploy/dane/zdjecia.sha256`.
5. Commit `sklep.sql.gz` i `zdjecia.sha256`. `zdjecia.tar` jest w `.gitignore`.
6. Na GitHubie: Releases → Create a new release → nowy tag (`dane-v2`, `dane-v3`…) → załącz `zdjecia.tar` → Publish release.
7. Zmień tag w `ZDJECIA_URL` w `.env.example`. Każdy, kto ma już `.env`, musi zmienić go też u siebie. Jeśli zapomni, `make init` zatrzyma się z komunikatem, że archiwum nie pasuje do zrzutu.

Co zrzut pomija ([`baza.sh`](deploy/dane/baza.sh), lista `BEZ_DANYCH`):
- klucze Webservice (`ps_webservice_account` i powiązane tabele), bo klucz API w repozytorium to 0 pkt za W1,
- klientów, adresy klientów, koszyki, zamówienia, wiadomości, listy życzeń, sesje, logi i statystyki odwiedzin. Zostaje tylko klient „Anonymous” modułu psgdpr,
- e-mail, hasło i imię administratora (w zrzucie jest `admin@example.com` i puste hasło) oraz pozostałe e-maile sklepu i sekrety modułu newslettera. `make init` ustawia je od nowa.

Na koniec skrypt sprawdza, czy w zrzucie nie ma żadnego klucza Webservice ani e-maila pracownika lub klienta ze sklepu. Jeśli jest, usuwa zrzut i kończy się błędem.

# Kopia zapasowa
`make backup` zapisuje kopię działającego sklepu do `backups/sklep-<data>_<godzina>.tar`: pełny zrzut bazy (z klientami i zamówieniami), zdjęcia z `img/` i pliki konfiguracyjne sklepu. `make restore PLIK=backups/...` odtwarza z niej sklep na czystym środowisku po `make up`: wczytuje bazę i zdjęcia, ustawia domenę z `.env` i czyści cache. `make init` nie jest wtedy potrzebny.

```bash
make backup
make reset
make up
make restore PLIK=backups/sklep-2026-11-19_231958.tar
```

**Kopia nigdy nie trafia do repozytorium**, bo ma dane osobowe klientów, hasła i klucze sklepu. `backups/` jest w `.gitignore`. Zawartość kopii, sposób odtwarzania, kopia bazy z serwera MySQL i różnica między kopią a eksportem ustawień w [`deploy/config/`](deploy/config/) są w [docs/backup.md](docs/backup.md).

## Czas odtworzenia
Pomiar od `make reset` do działającego sklepu z kopii: `make reset`, `make up`, `make restore`. Kopia z pełnymi danymi i jednym zamówieniem, 1,3 GB.

| Osoba | System | Obrazy Dockera pobrane wcześniej? | `make reset` | `make up` | `make restore` | Razem |
|---|---|---|---|---|---|---|
| Michał Irek | Windows 11, Docker Desktop | tak | 7 s | 23 s | 134 s | 164 s (2 min 44 s) |

# Klaster (etap 2)
Na klastrze Docker Swarm sklep działa z pliku [`deploy/stack.yaml`](deploy/stack.yaml). Zmienne, sekrety, wdrożenie i test na lokalnym Swarmie: [docs/stack.md](docs/stack.md).

# Wygląd sklepu
Sklep używa motywu potomnego [`shop/themes/gitara`](shop/themes/gitara/) (`parent: classic` w `config/theme.yml`). Szablony, JS i CSS dziedziczy po Classic, a własne style są w [`assets/css/custom.css`](shop/themes/gitara/assets/css/custom.css), ładowanym po CSS Classic. `make init` kopiuje motyw do sklepu i włącza go skryptem [`deploy/config/theme.php`](deploy/config/theme.php), więc nie trzeba niczego klikać w panelu. Po zmianie CSS wystarczy `make init`. Plików motywu w kontenerze nie warto edytować, bo następne `make init` je nadpisze.

`theme.yml` ma celowo tylko typy miniatur (identyczne jak w Classic) i układy stron. Włączenie motywu w PrestaShop zastępuje typy miniatur listą z motywu, a sekcja `hooks` przepięłaby moduły według swojej listy i odpięła np. `becookiebanner`.

`make wyglad` robi zrzuty całych stron sklepu źródłowego i naszego (strona główna, kategoria, karta produktu, koszyk, a w naszym sklepie także strona składania zamówienia) na szerokości 1440 i 360 px do [`docs/wyglad/`](docs/wyglad/). Skrypt: [`tests/zrzuty/wyglad.spec.ts`](tests/zrzuty/wyglad.spec.ts). Różnice w układzie i propozycja zakresu zmian: [`docs/wyglad/roznice.md`](docs/wyglad/roznice.md).

## Omnibus: najniższa cena z 30 dni
Przy każdym produkcie w promocji sklep pokazuje „Najniższa cena z 30 dni przed obniżką: …” (dyrektywa Omnibus): na karcie produktu pod ceną, na listach produktów i w koszyku. Robi to własny moduł [`shop/modules/beomnibus`](shop/modules/beomnibus/beomnibus.php), który `make init` instaluje skryptem [`deploy/config/omnibus.php`](deploy/config/omnibus.php). PrestaShop 8.2 nie ma tego w standardzie, a gotowe moduły są płatne albo spoza repozytorium.

- **Historia cen**: tabela `ps_beomnibus_price` (produkt, cena końcowa brutto z promocją, data). Pierwszy wpis to cena w chwili instalacji modułu. Kolejne dopisują hooki `actionObjectProduct…After` i `actionObjectSpecificPrice…After`, czyli każda zmiana produktu albo promocji w panelu, w imporcie i w innym kodzie, ale tylko gdy cena się zmieniła. Historia jest w bazie, więc trafia do zrzutu (`make zrzut`).
- **Wyliczenie**: początek obecnej obniżki to chwila, od której w historii obowiązuje obecna cena. Wynik to najniższa cena z 30 dni przed tą chwilą (także cena, która obowiązywała na początku tych 30 dni). Gdy sprzed obniżki nie ma żadnego wpisu, wynikiem jest cena regularna. Tak jest dziś przy wszystkich promocjach, bo promocje powstały razem z produktami przy imporcie.
- **Ograniczenia**: historia jest dla produktu (domyślnego wariantu), bo warianty nie zmieniają ceny. Promocja z datą początku w przyszłości zostanie zapisana dopiero przy następnej zmianie produktu albo promocji (moduł nie ma zadania cron), a ceny dla grup klientów nie są brane pod uwagę.

# Google Analytics 4
Zdarzenia (m.in. `view_item`, `add_to_cart`, `begin_checkout`, `purchase`) wysyła oficjalny moduł `ps_googleanalytics` 6.1.0. `make init` i budowanie obrazu pobierają go z GitHuba ze sprawdzeniem sumy SHA-256 ([`modul-ga4.sh`](deploy/config/modul-ga4.sh)), a ustawia go [`analityka.php`](deploy/config/analityka.php).

- **Włączenie lokalnie**: wpisz identyfikator strumienia (`G-...`) jako `GA_ACCOUNT_ID` w `.env`, potem `make up` i `make init`. Pusty wyłącza analitykę. Lokalnie używamy właściwości testowej, żeby nie zaśmiecać danych sklepu z klastra.
- **Na klastrze**: `GA_ACCOUNT_ID` w `.env.stack` ([docs/stack.md](docs/stack.md)).
- **DebugView**: motyw nadpisuje [szablon modułu](shop/themes/gitara/modules/ps_googleanalytics/views/templates/hook/ps_googleanalytics.tpl), bo oryginał ma `'debug_mode': false`, a tego parametru nie może być wcale. Tryb debugowania włącza Tag Assistant.
- **Zgoda na cookies**: przy ręcznym ruchu i na pokazie najpierw kliknij „Akceptuję”. Bez zgody zakupy mogą nie pojawić się w raportach. Po kilku zamówieniach sprawdź raport standardowy, nie tylko DebugView.

## Własne zdarzenia
Wysyła je nasz moduł [`shop/modules/beanalityka`](shop/modules/beanalityka/), który instaluje [`deploy/config/zdarzenia.php`](deploy/config/zdarzenia.php). W GA4 oba są oznaczone jako kluczowe, osobno w usłudze testowej i klastrowej.

| Zdarzenie | Kiedy | Parametry | Gdzie w kodzie |
|---|---|---|---|
| `rejestracja_zakonczona` | po założeniu konta, także w trakcie zamówienia i przez gościa (sam zakup bez konta się nie liczy) | brak | [`registration.tpl`](shop/modules/beanalityka/views/templates/hook/registration.tpl) |
| `klik_promocja` | po kliknięciu slajdu na stronie głównej | `nazwa_slajdu`, `pozycja`, `adres_docelowy` | [`beanalityka.js`](shop/modules/beanalityka/views/js/beanalityka.js) |

Nowy parametr:
1. dopisz go w `gtag('event', ...)` w pliku z ostatniej kolumny,
2. podnieś wersję w [`beanalityka.php`](shop/modules/beanalityka/beanalityka.php), żeby przeglądarki pobrały nowy skrypt, i uruchom `make init`. Na klastrze potrzebny jest nowy obraz sklepu,
3. w obu usługach GA4 dodaj wymiar niestandardowy o tej samej nazwie i zakresie „Zdarzenie” (Administracja → Wyświetlanie danych → Definicje niestandardowe). Bez tego parametr widać tylko w DebugView, a nie w raportach.

# Scraper
Scraper zbierający produkty z oryginalnego sklepu znajduje się w katalogu [`scraper/`](scraper/) i działa niezależnie od kontenerów (wymaga Pythona).

- instalacja, konfiguracja i uruchomienie: [scraper/README.md](scraper/README.md)
- wyniki: katalog `scraper-results/`
- uzasadnienie wyboru bibliotek: [ADR-0001](docs/adr/0001-biblioteka-scrapera.md)

# Import
Skrypt [`deploy/import/import.py`](deploy/import/import.py) wgrywa do sklepu kategorie, produkty, zdjęcia, promocje i stany magazynowe z wyników scrapera oraz warianty produktów z [`deploy/import/config.py`](deploy/import/config.py) (`VARIANTS`) przez Web Service API. Wymaga uruchomionego sklepu po `make init` oraz klucza `PS_WEBSERVICE_KEY` w `.env`. Do zwykłego uruchomienia sklepu import nie jest potrzebny, bo dane wgrywa `make init` ze zrzutu. Po imporcie zrzut odświeża się przez `make zrzut` ([Dane sklepu](#dane-sklepu)).

- uruchomienie i szczegóły działania: [deploy/import/README.md](deploy/import/README.md)

# Testowanie

W pliku `.env` sprawdź adres sklepu w `BASE_URL`, np. `BASE_URL=https://localhost:8443` dla lokalnego środowiska z [`.env.example`](.env.example).
Po `make up` i `make init` (testy potrzebują produktów i promocji ze zrzutu) wykonaj w katalogu głównym repozytorium:

```sh
make test
```

Playwright uruchamia w kontenerze Chromium, Firefoksa i WebKit po kolei, w trybie headless. Komenda kończy się po zapisaniu wyników. Testy:

- [`tests/tests/e2eTests.spec.ts`](tests/tests/e2eTests.spec.ts) - pełny zakup: koszyk, wyszukiwanie, rejestracja, zamówienie z płatnością przy odbiorze, historia zamówień i faktura VAT,
- [`tests/tests/omnibus.spec.ts`](tests/tests/omnibus.spec.ts) - informacja o najniższej cenie z 30 dni: jest przy każdym produkcie na liście „Promocje” i na karcie produktu w promocji, a nie ma jej przy produkcie bez promocji.

- Raport HTML znajdzie się w `tests/playwright-report/index.html`.
  - Aby go obejrzeć, uruchom `make raport` i wejdź na [http://localhost:9323](http://localhost:9323).
  - Serwer raportu zatrzymasz przez `Ctrl+C`.
- Raport JUnit znajdzie się w `tests/playwright-report/junit-report.xml`.
- Zrzuty ekranu przy błędach znajdą się w `tests/test-results/`.

`make test-mysql` - sprawdza wczytywanie, kopię i odtwarzanie bazy na tymczasowym serwerze MySQL 5.7.41, czyli w wersji z klastra. Nie wymaga `make up` i nie rusza sklepu.

`make test-init` - sprawdza automatyczną inicjalizację sklepu na klastrze ([ADR-0005](docs/adr/0005-automatyczna-inicjalizacja.md)) na tymczasowym MySQL 5.7.41, ok. 3 min i budowanie obrazu. Nie wymaga `make up` i nie rusza sklepu.

`make sprawdz` - sprawdza metryki danych sklepu i przy każdej pokazuje wynik oraz `OK` albo `BŁĄD`, gdy dane nie spełniają wymagania.

# CI
Każdy PR (i każdy push na master) uruchamia [`.github/workflows/ci.yml`](.github/workflows/ci.yml) w GitHub Actions:

| Zadanie | Co sprawdza |
|---|---|
| Python (ruff, pytest) | ruff check na kodzie Pythona w scraper/ i deploy/ oraz testy jednostkowe scrapera z scraper/tests/ |
| gitleaks (cała historia) | sekrety we wszystkich commitach ze wszystkich gałęzi; wyjątki z uzasadnieniem w [`.gitleaks.toml`](.gitleaks.toml) |
| ESLint (tests/) | kod testów E2E w tests/ |

**Nie scalamy PR z czerwonym pipeline.** Prowadzący sprawdza to na liście PR. Jeśli CI nie przechodzi, poprawiamy kod w tym samym PR, a nie wyłączamy sprawdzenia.

Jeśli gitleaks znajdzie prawdziwy sekret, nie wystarczy go usunąć kolejnym commitem, bo zostaje w historii. Hasło lub klucz trzeba unieważnić i wygenerować nowy.

Te same sprawdzenia lokalnie, przed pushem:
```bash
pip install -r scraper/requirements-dev.txt   # najlepiej w venv
ruff check scraper deploy
python -m pytest
cd tests && npm ci && npm run lint
```

# Problemy
## `Cannot download language pack "pl"`
Instalator pobiera polską paczkę językową z `https://i18n.prestashop-project.org`. Jeśli antywirus (Norton, Avast, AVG, ESET…) skanuje ruch HTTPS, podmienia certyfikat i kontener odrzuca połączenie. Instalacja zatrzymuje się w połowie, a sklep zostaje zepsuty: po restarcie w logach widać `PrestaShop Core already installed`, ale nie ma języków ani konta admina.

Sprawdzenie (przy uruchomionym kontenerze):
```
docker compose --env-file .env -f deploy/compose.yaml exec prestashop curl -sS -o /dev/null -w "%{http_code}\n" https://i18n.prestashop-project.org/
```
`SSL certificate problem` oznacza, że winny jest antywirus. Kod HTTP (np. `400`) oznacza, że połączenie działa.

Naprawa:
1. Wyłącz skanowanie HTTPS w antywirusie albo dodaj `i18n.prestashop-project.org` do wykluczeń. W Nortonie: Zabezpieczenia → Zaawansowane → Safe Web → HTTPS Scanning / zakładka Wykluczenia. Samo wyłączenie blokowania elementów śledzących nie pomaga.
2. `make reset`, a potem `make up`.

## `make init`: „połączenie HTTPS odrzucone przez certyfikat” albo `CERTIFICATE_VERIFY_FAILED`
Ta sama przyczyna co wyżej: antywirus podmienia certyfikat, a kontener go odrzuca. `make init` łączy się z kontenerów z tymi adresami:
- archiwum zdjęć: `github.com`, `api.github.com` (tylko z `GITHUB_TOKEN`), `objects.githubusercontent.com`, `release-assets.githubusercontent.com`,
- zapasowe pobieranie zdjęć: `pypi.org`, `files.pythonhosted.org`, `gitara-sklep.pl`.

Sprawdzenie, kto wystawił certyfikat, który widzi kontener (`Norton Web/Mail Shield Root` oznacza antywirus):
```
docker run --rm alpine/openssl:3.5.8 s_client -connect github.com:443 -servername github.com </dev/null 2>/dev/null | grep issuer=
```
Naprawa: wyłącz skanowanie HTTPS albo dodaj te adresy do wykluczeń, potem `make init` jeszcze raz.

