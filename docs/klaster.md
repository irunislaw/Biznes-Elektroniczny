# Klaster: ustalenia i ściąga (BE-50)

Stan z 2026-12-28, sprawdzony poleceniami, które niczego nie zmieniają. Jak wdrożyć sklep: [stack.md](stack.md). Kopia bazy: [backup.md](backup.md).

**Haseł, kont i adresu serwera pośredniczącego tu nie ma.** Są w instrukcji klastra na eNauczaniu. Nie wpisujemy ich do repozytorium ani do narzędzi AI.

## Dane naszego zespołu

| Co | Wartość |
|---|---|
| Stack, baza, folder, prefiks sekretów | `BE_197729` (najniższy numer albumu) |
| Port | `19772` (numer bez ostatniej cyfry), wolny |
| Folder zespołu | `/opt/storage/actina15-20/block-storage/students/projects/students-swarm-services/BE_197729`, jeszcze nie istnieje |
| Serwer MySQL | `10.40.71.115`, port `3306`, wersja **5.7.41** |
| Użytkownik i hasło MySQL | **brak, musi je podać prowadzący** |
| Adres sklepu (`PS_DOMAIN`) | `localhost:19772` przez tunel SSH, do potwierdzenia z prowadzącym |
| Obrazy | `ghcr.io/irunislaw/biznes-elektroniczny/` + `sklep`, `nginx`, `mailpit` |

Port nie jest zarezerwowany, dopóki nie wdrożymy stacku. Ten sam numer wychodzi zespołowi `BE_197725`, ale jego folder ostatnio zmienił się w styczniu 2026, więc to raczej poprzedni rocznik. Jeśli port będzie zajęty, bierzemy numer albumu kolejnej osoby z zespołu, a gdy zajęte są wszystkie, zaczynamy od najniższego i dodajemy 1.

Wartości do `.env.stack` (wzór: [`stack.env.example`](../deploy/stack.env.example)):

```bash
STACK=BE_197729
SKLEP_PORT=19772
PS_DOMAIN=localhost:19772
DB_SERVER=10.40.71.115
DB_NAME=BE_197729
DB_USER=<od prowadzącego>
DANE_DIR=/opt/storage/actina15-20/block-storage/students/projects/students-swarm-services/BE_197729
```

## Połączenie

1. Włącz wydziałowy VPN.
2. Zaloguj się na klaster przez serwer pośredniczący (dwa różne hasła):
   ```bash
   ssh -J <konto>@<serwer pośredniczący> <konto na klastrze>@student-swarm01.maas
   ```
3. Sklep w przeglądarce: w osobnym terminalu uruchom tunel, zostaw go otwartego i wejdź na https://localhost:19772.
   ```bash
   ssh -L 19772:student-swarm01.maas:19772 <konto>@<serwer pośredniczący>
   ```

**Tunel jest konieczny.** Przez sam VPN widać tylko serwer pośredniczący. Port 9099, który klaster wystawia, z laptopa nie odpowiadał na dwóch sprawdzonych węzłach. Port po lewej stronie tunelu musi być taki sam jak w `PS_DOMAIN`, bo pod innym adresem PrestaShop przekierowuje. Testy E2E z laptopa też idą przez tunel.

## Klaster

| Węzeł | IP | Rola | Zajęty dysk lokalny |
|---|---|---|---|
| `student-swarm01` | 10.40.71.115 | manager (leader) | 11% |
| `student-swarm02` | 10.40.71.117 | manager | 25% |
| `student-swarm03` | 10.40.71.51 | manager | 32% |
| `student-swarm04` | 10.40.71.116 | worker | 32% |

- Każdy węzeł: 24 vCPU, 16 GB RAM (wolne 13-14 GB), dysk 458 GB, `linux/amd64`, Docker 24.0.5. W chwili sprawdzania klaster był prawie bezczynny.
- Polecenia `docker stack` i `docker service` działają tylko na managerach (01, 02, 03).
- Port usługi działa na każdym z 4 węzłów, niezależnie od tego, gdzie stoi kontener.
- `student-swarm01` ma dostęp do `ghcr.io`, `github.com` i `api.github.com`, więc może pobrać obrazy i zdjęcia z Releases. Pozostałych węzłów nie sprawdzaliśmy.
- Na `student-swarm01` są `git`, `curl`, `openssl`, `make` i `tar`. Zegar jest w UTC.
- Zajęte porty: 888, 3306, 5432, 8081, 9080, 9099, 27017, 27018.
- Panele: Adminer dla MySQL na porcie 9099, Swarmpit (podgląd klastra) na 888.

## Baza MySQL

- Usługa `admin-mysql_db`, obraz `mysql:5.7.41`, limit 2 vCPU i 4 GB RAM **na wszystkie zespoły**.
- **Łączymy się przez port 3306 węzła**, jak w instrukcji. Sieć `admin-mysql_default` należy do stacku administratora, więc jej nie używamy.
- **W `DB_SERVER` wpisujemy IP, a nie `student-swarm01.maas`.** Na samym `student-swarm01` ta nazwa wskazuje na `127.0.1.1`, czyli w kontenerze mogłaby wskazać na niego samego.
- Usługa uruchomiła się ponownie po awarii 27.12, a wcześniej ok. 3 miesiące temu. Sklep musi więc przetrwać chwilowy brak bazy, a my potrzebujemy własnych kopii ([backup.md](backup.md)).
- Tworzenie własnego serwera bazy jest zabronione.

**Od prowadzącego potrzebujemy:** pustej bazy `BE_197729`, użytkownika z hasłem i wszystkimi prawami tylko do tej bazy, z możliwością połączenia z dowolnego adresu (`%`). Hasło trafia wyłącznie do sekretu `BE_197729_db_password_v1`.

## Zdjęcia i pliki

- `/opt/storage` to ten sam dysk NFS (`10.40.64.10`, 2,1 TB, zajęte 3%) na **wszystkich 4 węzłach**. Zdjęcia mogą więc leżeć w folderze zespołu i zostaną po przeniesieniu kontenera na inny węzeł.
- Konto na klastrze może tworzyć tam foldery.
- Na dysku są już pliki `33:33`, czyli użytkownika `www-data`. To dobry znak, że sklep będzie mógł tam zapisywać, ale potwierdzi to dopiero pierwsze wdrożenie.
- **Limit: 500 MB na zespół**, razem z wolumenami. Nasze zdjęcia z miniaturami mają 1276 MB, a same oryginały 617 MB. Trzeba uzyskać zgodę prowadzącego albo zmniejszyć zdjęcia.

Foldery przed pierwszym wdrożeniem (**to polecenie zmienia klaster**, robimy je w BE-58):

```bash
mkdir -p "$DANE_DIR"/{img-p,img-m,upload,download}
```

## Zasady na klastrze

- Uszkodzenie klastra to ocena 2,0 dla zespołu. Nie ruszamy cudzych stacków, usług, kontenerów, plików ani baz.
- Wszystko nazywamy od `BE_197729`. W poleceniach, które coś zmieniają, wpisujemy pełną nazwę.
- Konto na klastrze jest wspólne dla ok. 200 osób i ma pełny dostęp do Dockera. **Nie zapisujemy haseł w plikach na klastrze**, także w `.env.stack`.
- Nie uruchamiamy `docker system prune`, `docker volume prune` ani `docker swarm leave`.
- Nie instalujemy pakietów, nie budujemy obrazów na węzłach i nie przypinamy usług do węzła.
- Najczęstsza awaria klastra to pełny dysk. Sprawdzamy `df -h` i usuwamy swoje stare obrazy.

## Ściąga: podgląd

```bash
docker stack services BE_197729                      # czy wszystko jest 1/1
docker stack ps BE_197729 --no-trunc                 # na którym węźle i z jakim błędem
docker service logs --tail 100 BE_197729_prestashop  # logi
docker service inspect --pretty BE_197729_prestashop # obraz, limity, stan aktualizacji
docker service ls | grep 19772                       # kto ma nasz port
```

`docker exec` i `docker stats` działają tylko na węźle, na którym jest kontener. Najpierw sprawdź go w `docker stack ps`, a potem zaloguj się na ten węzeł.

## Ściąga: scenariusz awarii (15 minut)

| Objaw w `docker stack ps` | Prawdopodobna przyczyna |
|---|---|
| Brakuje usługi | usunięta usługa |
| `No such image`, `Rejected` | nieistniejący tag obrazu |
| `non-zero exit (137)`, OOM | za mały limit pamięci |
| `no suitable node` | za duże wymagania albo niedostępne węzły |
| Usługi działają, a sklep zwraca 502 | sklep jeszcze startuje albo nie ma połączenia z bazą, sprawdź logi |

Pierwsze trzy naprawia ponowne wdrożenie tego samego pliku, bez utraty danych. Zdjęcia są na NFS, a dane w MySQL:

```bash
set -a; . ./.env.stack; set +a
docker stack deploy -c deploy/stack.yaml "$STACK"
docker stack ps "$STACK" --no-trunc
```

Najpierw pokażcie przyczynę w logach i stanie usług, bo diagnoza też jest częścią zadania. Dlatego `stack.yaml` i `.env.stack` (bez haseł) warto mieć w folderze zespołu.

## Wymagania etapu 2 w skrócie

Obowiązkowe są W1-W4 (20 pkt), dodatkowe D1-D6 (20 pkt). Niespełniony warunek [K] daje 0 pkt za całe wymaganie. Z każdego W potrzeba co najmniej połowy punktów.

| Wymaganie | Pkt | Najważniejsze progi |
|---|---|---|
| W1 obrazy i kompozycja | 6 | wszystkie obrazy publiczne w GHCR, `amd64`, tag inny niż `latest`, sklep ≤1,2 GB, 0 sekretów, jeden stack, wdrożenie ≤10 min |
| W2 sklep na klastrze | 5 | wymagania etapu 1, wspólna baza, trwałe zdjęcia, działające e-maile, 0 błędów 4xx/5xx na ≥200 stronach, Lighthouse ≥60 |
| W3 Google Analytics 4 | 5 | dostęp prowadzącego, dane sprzed ≥48 h, ≥20 zakupów, ≥50 sesji, Consent Mode v2, DebugView |
| W4 testy E2E na klastrze | 4 | ≤5 min, 3 z 3 udane, ruch testowy odfiltrowany w GA4 |
| D1 automatyczna baza | 4 | ≤20 min, ponowny start nie nadpisuje danych |
| D2 pipeline | 5 | ≤15 min, testy, Trivy bez krytycznych podatności z dostępną poprawką, publikacja i aktualizacja klastra |
| D3 zasoby i awarie | 3 | szczyt pamięci ≤80% limitu, przerwa przy aktualizacji ≤30 s |
| D4 wydajność i cache | 3 | 20 użytkowników przez 2 min: p95 ≤1,5 s (główna) i ≤2 s (kategoria), błędy <1%, cache skraca p95 o ≥30% |
| D5 zdarzenia GA4 | 3 | rejestracja, własne zdarzenie, lejek |
| D6 bezpieczeństwo albo monitoring | 2 | raport ZAP albo dashboard |

- **Co najmniej 48 h przed odbiorem:** tag `etap2` i release na głównej gałęzi, na klastrze stack z tej wersji, GA4 zbiera dane.
- GA4 warto podłączyć co najmniej tydzień wcześniej, bo raporty mają do 48 h opóźnienia.
- Runnery GitHuba nie widzą klastra za VPN. Wdrożenie robi self-hosted runner, jeśli wolno, albo skrypt uruchamiany przez zespół.
- Każda osoba: co najmniej 2 nowe wpisy w [AI_LOG.md](AI_LOG.md) i działające u siebie VPN oraz SSH.

**Po ocenie sprzątamy klaster:** stack, wolumeny (na każdym węźle), sekrety, bazę, folder zespołu i ewentualny runner.

## Czego jeszcze nie wiemy

| Sprawa | Kto to rozstrzyga |
|---|---|
| Użytkownik i hasło MySQL | prowadzący, potrzebne przed BE-58 |
| Zgoda na ponad 500 MB zdjęć | prowadzący |
| Czy prowadzący otworzy sklep przez tunel na `localhost:19772` | prowadzący |
| Termin odbioru, konto Google do GA4, gałąź `master` zamiast `main` | prowadzący |
| Połączenie z bazą i zapis na NFS z naszego kontenera | pierwsze wdrożenie (BE-58) |
