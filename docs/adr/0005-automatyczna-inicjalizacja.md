# ADR-0005: Automatyczna inicjalizacja sklepu na klastrze

- **Status:** proponowana
- **Data:** 2026-12-28
- **Autor:** Tymon Dera
- **Zadanie:** BE-60

## Kontekst

Pusty stack ma dać kompletny sklep w ≤20 min, bez klikania w panelu. Ten sam skrypt działa jednak przy każdym starcie kontenera, a baza na klastrze ma zamówienia, których nie wolno stracić. Skrypt musi więc odróżnić pustą bazę od przerwanej inicjalizacji i od bazy z danymi.

## Decyzja

`start.sh` przed Apache uruchamia `deploy/docker/sklep/init.php`. Kroki wykonują istniejące skrypty (`baza.sh`, `zdjecia.sh`, `dopasuj.php`, `deploy/config/`).

Stan jest w tabeli `inicjalizacja_sklepu`. Wpis `w toku` powstaje tylko w pustej bazie i zmienia się na `gotowe`, zanim ruszy Apache. Przy `w toku` w bazie na pewno nie ma więc zamówień.

| Stan bazy | Działanie |
|---|---|
| Brak tabel | `w toku`, zrzut, zdjęcia, administrator, domena, konfiguracja, `gotowe` |
| `w toku` | dokończenie. Niepełny zrzut wczytuje się od nowa, gotowe kroki są pomijane |
| `gotowe` | domena, a konfiguracja tylko po zmianie jej wersji |
| Tabele sklepu bez stanu | jak `gotowe`. Zrzutu nie wczytujemy |
| Przerwane `odtworz`, tabele innej aplikacji, błąd bazy | kontener kończy się błędem, dane zostają |

- **Blokada:** jedno połączenie trzyma `GET_LOCK` przez całą inicjalizację. Stan czytamy dopiero po jej zdobyciu, a przed każdym krokiem i co 10 s w jego trakcie sprawdzamy, czy nadal ją mamy. Drugi kontener czeka. Gdy węzeł padnie, serwer zamyka jego połączenie po 60 s bez zapytań (`wait_timeout`) i blokada się zwalnia.
- **Odtworzenie kopii w trakcie inicjalizacji:** razem z blokadą sprawdzamy, czy stan to nadal `w toku`. `odtworz` usuwa go na początku, więc kontener kończy się błędem i nie zmienia odtworzonych danych.
- **Osobny stan, a nie `przerwane_odtwarzanie` z `baza.sh`:** ta tabela zostaje także po przerwanym odtwarzaniu kopii z zamówieniami, więc nie wolno na jej podstawie wczytać zrzutu.
- **Konfiguracja:** obraz zawiera sumę plików z `deploy/config/` i `shop/modules/`. Skrypty działają na istniejącej bazie tylko wtedy, gdy ta suma się zmieniła. Zwykły restart nie nadpisuje więc zmian z panelu, a nowy moduł instaluje się sam. Sama zmiana motywu nie uruchamia konfiguracji. Na czas konfiguracji poprzednia suma dostaje dopisek `!`. Gdy nowy obraz padnie w połowie i Swarm wróci do poprzedniego, ten ustawi swoją konfigurację od nowa. Jeśli i jemu się nie uda (np. przez zmianę w panelu), sklep mimo to startuje, z ostrzeżeniem w logach.
- **Hasło administratora:** ustawiane tylko w trakcie inicjalizacji. W istniejącej bazie zostaje to z panelu.
- **Zdjęcia:** archiwum rozpakowuje się w trakcie pobierania i nie trafia na dysk węzła. Suma SHA-256 jest sprawdzana na końcu, a adres archiwum ze złą sumą zapisujemy w `.zdjecia-zle`, żeby kontener restartowany w kółko nie pobierał go za każdym razem. Gdy brakuje pojedynczych zdjęć, sklep startuje bez nich, z ostrzeżeniem i listą w logach.
- **Przerwanie w trakcie miniatur:** rozpakowane archiwum ma własny znacznik, a miniatura dostaje nazwę dopiero w całości, także gdy zabraknie miejsca na dysku. Następny kontener dorabia więc tylko brakujące, bez ponownego pobierania. Bez tego kontener ubity po `start_period` zaczynałby w kółko od początku.
- **Miniatury:** domyślnie 2 procesy (`ZDJECIA_PROCESY`), bo `nproc` w kontenerze podaje rdzenie całego węzła, a każdy proces zajmuje pamięć i połączenie z bazą.

### Dodatkowe ustawienia

Oprócz zmiennych i sekretów z [ADR-0004](0004-obraz-sklepu.md#zmienne-i-sekrety):

| Nazwa | Rodzaj | Znaczenie |
|---|---|---|
| `ZDJECIA_URL` | zmienna | archiwum zdjęć z Releases, w tej samej wersji co `deploy/dane/zdjecia.sha256` |
| `ADMIN_MAIL` | zmienna | e-mail administratora |
| `admin_password` | sekret | hasło administratora |
| `ZDJECIA_PROCESY` | zmienna, opcjonalna | liczba procesów tworzących miniatury |

## Konsekwencje

- zyskujemy: wdrożenie bez ręcznych kroków, a kontener zabity w dowolnej chwili sam kończy pracę po restarcie
- na co uważać:
  - gdy baza ma stan `gotowe`, a folder ze zdjęciami jest pusty, zdjęcia nie pobierają się same, bo skrypt mógłby usunąć zdjęcia dodane w panelu
  - baza wczytana ręcznie dostaje domenę i konfigurację, ale nie konto administratora ([ADR-0004](0004-obraz-sklepu.md#jednorazowa-konfiguracja-po-wczytaniu-zrzutu))
  - nowy skrypt w `deploy/config/` trzeba dopisać do `configure.sh` i `deploy/scripts/init.sh`
- `make test-init` sprawdza wszystkie stany na MySQL 5.7.41, razem z zabiciem i zawieszeniem kontenera, dwoma kontenerami naraz i nieudaną konfiguracją. Nigdy nie uruchamiamy go na klastrze
- pomiar na lokalnym Swarmie, ze `stack.yaml`, limitem 1 CPU i 1 GB, MySQL 5.7.41 i archiwum `dane-v5` z GitHuba: pusty stack gotowy po 7 min 54 s, z czego miniatury ok. 7 min, najwyższe zmierzone użycie pamięci 254 MB. Na klastrze czas może być inny, bo zdjęcia są na dysku NFS
