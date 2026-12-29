# Sklep na klastrze (Docker Swarm)

Plik [`deploy/stack.yaml`](../deploy/stack.yaml) opisuje trzy usługi: `prestashop`, `nginx` i `mailpit`. Baza jest na wspólnym serwerze MySQL, a testy E2E uruchamiamy z laptopa. Do pracy lokalnej zostaje [`deploy/compose.yaml`](../deploy/compose.yaml).

| Co | Jak działa |
|---|---|
| Port | Jeden na zespół (`SKLEP_PORT`). `http://` na tym porcie przekierowuje na `https://` |
| Sklep | `https://<PS_DOMAIN>/`. Pod innym adresem PrestaShop przekierowuje na `PS_DOMAIN` |
| Mailpit | `https://<PS_DOMAIN>/poczta/`, użytkownik `zespol`, hasło z sekretu `poczta_htpasswd` |
| Pliki | `img/p`, `img/m`, `upload` i `download` są w folderze zespołu na dysku NFS, widocznym z każdego węzła. Inne pliki wgrane w panelu, np. zdjęcia kategorii (`img/c`), znikają przy wymianie kontenera |
| Aktualizacja | Nowy kontener sklepu startuje obok starego. Gdy nie przejdzie healthchecku, Swarm wraca do poprzedniej wersji |

## Zmienne

Skopiuj [`deploy/stack.env.example`](../deploy/stack.env.example) do `.env.stack` i uzupełnij. `docker stack` nie czyta plików `.env`, więc przed każdym `docker stack` w nowym terminalu trzeba je wczytać:

```bash
set -a; . ./.env.stack; set +a
```

`GA_ACCOUNT_ID` to identyfikator strumienia Google Analytics 4 (`G-...`) sklepu na klastrze. Pusty wyłącza analitykę. Po zmianie wystarczy wdrożyć stack ponownie, bez nowego obrazu.

## Sekrety

Tworzymy je raz, przed pierwszym wdrożeniem, na węźle zarządzającym i po wczytaniu zmiennych. Hasła wpisujemy z klawiatury, żeby nie zostały w historii poleceń.

```bash
sekret() { docker secret create "${STACK}_$1_v1" -; }

read -rsp "Hasło bazy: " H; echo; printf %s "$H" | sekret db_password
read -rsp "Hasło administratora sklepu: " H; echo; printf %s "$H" | sekret admin_password
read -rsp "Hasło do poczty: " H; echo; echo "zespol:$(printf %s "$H" | openssl passwd -6 -stdin)" | sekret poczta_htpasswd
unset H

openssl rand -hex 28 | sekret cookie_key
openssl rand -hex 16 | sekret cookie_iv
openssl rand -hex 28 | sekret secret
```

`new_cookie_key` generujemy na laptopie poleceniem z [ADR-0004](adr/0004-obraz-sklepu.md#zmienne-i-sekrety), a na klastrze wklejamy: `read -rs H; printf %s "$H" | sekret new_cookie_key; unset H`.

Certyfikat self-signed. W `subjectAltName` wpisz adres z `PS_DOMAIN`, bez portu:

```bash
k=$(mktemp -d)
openssl req -x509 -nodes -newkey rsa:2048 -days 365 -keyout "$k/tls.key" -out "$k/tls.crt" \
  -subj "/CN=$STACK" -addext "subjectAltName=DNS:localhost,DNS:student-swarm01.maas"
sekret tls_cert < "$k/tls.crt"; sekret tls_key < "$k/tls.key"
rm -r "$k"
```

**Zmiana sekretu.** Sekretu nie da się nadpisać. Utwórz nowy z końcówką `_v2`, zmień jego nazwę w sekcji `secrets` w `stack.yaml` i wdróż stack ponownie. Czterech kluczy sklepu nie zmieniamy, bo wylogowałoby to klientów.

## Wdrożenie

**Nie wdrażaj na klaster przed BE-53.** Kontener sam wgrywa zdjęcia na wspólny dysk, a te z `dane-v5` zajmują z miniaturami 1276 MB przy limicie 500 MB na zespół ([klaster.md](klaster.md)). Dlatego `ZDJECIA_URL` w `stack.env.example` jest pusty i `docker stack deploy` kończy się błędem.

Przed pierwszym wdrożeniem muszą istnieć foldery `img-p`, `img-m`, `upload` i `download` w `DANE_DIR`, a baza musi być pusta. Kontener sklepu sam wczytuje do niej zrzut, pobiera zdjęcia i konfiguruje sklep ([ADR-0005](adr/0005-automatyczna-inicjalizacja.md)). Do bazy, w której są już tabele, niczego nie wczytuje.

```bash
docker stack config -c deploy/stack.yaml > /dev/null   # sprawdza plik i zmienne
docker stack deploy -c deploy/stack.yaml "$STACK"
docker stack services "$STACK"                         # wszystkie usługi 1/1
docker stack ps "$STACK" --no-trunc                    # powód, gdy usługa nie wstaje
docker service logs --tail 50 <ID>                     # numer kroku i czas inicjalizacji
```

W trakcie inicjalizacji usługa `prestashop` ma stan 0/1, a nginx zwraca błąd 502. `<ID>` to identyfikator zadania sklepu z `docker stack ps`. Dopóki sklep nie przejdzie healthchecku, `docker service logs` z nazwą usługi nic nie pokazuje. Gdy zrzut wczytano ręcznie, potrzebna jest jeszcze jednorazowa konfiguracja z [ADR-0004](adr/0004-obraz-sklepu.md#jednorazowa-konfiguracja-po-wczytaniu-zrzutu). `ADMIN_MAIL` jest już w kontenerze, a zamiast wpisywać hasło można użyć sekretu: `export ADMIN_PASSWD="$(cat /run/secrets/admin_password)"`.

Obraz Mailpita kopiujemy do GHCR bez zmian: `docker buildx imagetools create -t ghcr.io/irunislaw/biznes-elektroniczny/mailpit:v1.31 axllent/mailpit:v1.31`.

## Test lokalny

1. `docker swarm init`
2. Zbuduj obrazy w katalogu głównym, z nazwami ze `stack.yaml` i dowolnym tagiem, np. `test1`:
   ```bash
   R=ghcr.io/irunislaw/biznes-elektroniczny
   docker build --platform linux/amd64 -f deploy/docker/sklep/Dockerfile -t $R/sklep:test1 .
   docker build --platform linux/amd64 -t $R/nginx:test1 deploy/docker/nginx
   docker pull axllent/mailpit:v1.31 && docker tag axllent/mailpit:v1.31 $R/mailpit:v1.31
   ```
3. Uruchom MySQL 5.7.41 poza stackiem, z portem 3306 na hoście. W `.env.stack` ustaw `DB_SERVER=host.docker.internal` (Docker Desktop), `DANE_DIR=/opt/be-test`, tag `test1` i `ZDJECIA_URL` z `.env.example`.
4. Utwórz foldery w maszynie Dockera. W Git Bash najpierw `export MSYS_NO_PATHCONV=1`:
   ```bash
   docker run --rm -v /opt/be-test:/d alpine:3 sh -c 'cd /d && mkdir -p img-p img-m upload download'
   ```
5. Utwórz sekrety. Zrzut wczyta się sam przy pierwszym starcie.
6. `docker stack deploy --resolve-image never -c deploy/stack.yaml "$STACK"`. Bez `--resolve-image never` Swarm szuka obrazów w GHCR.
7. Sprzątanie: `docker stack rm "$STACK"`, a potem `docker swarm leave --force`, które usuwa też sekrety. **Tylko lokalnie, nigdy na klastrze.**
