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
- obraz końcowy: 811 MB
- pierwsze budowanie: 45 s

Skrypt startowy przy każdym uruchomieniu tworzy `parameters.php` ze zmiennych i `/run/secrets/`, czeka na bazę, ustawia domenę, generuje `.htaccess` i uruchamia Apache. Nie wczytuje zrzutu bazy. Klucze sklepu (`cookie_key`, `cookie_iv`, `new_cookie_key`, `secret`) są w secrets, bo ich zmiana wylogowałaby klientów.

## Konsekwencje

- zyskujemy: ten sam sklep przy każdym starcie, start bez instalatora, powrót do poprzedniej wersji przez zmianę tagu obrazu
- na co uważać: moduły i pliki dodane w panelu znikają razem z kontenerem, więc zmiany robimy w repozytorium i budujemy nowy obraz, zrzut bazy i obraz muszą pochodzić z tej samej wersji PrestaShop, PHP 8.1 nie ma już wsparcia, więc skan obrazu może zgłaszać podatności
- co trzeba zrobić dalej:
  - wolumen na zdjęcia tylko dla `img/p` i `img/m`, żeby nie zasłonić logo i grafik z obrazu (BE-53, BE-54)
  - publikacja w GHCR (BE-57) i automatyczna inicjalizacja bazy (BE-60)
