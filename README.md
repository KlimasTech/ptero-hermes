# ptero-hermes

Egg Pterodactyla „Hermes + Obsidian": Ubuntu 24.04 z [Hermes Agentem](https://github.com/NousResearch/hermes-agent) (dashboard WWW), Obsidianem dostępnym w przeglądarce (noVNC) i serwerem SSH (logowanie kluczem). Obraz działa jako uid 988 z systemem plików root tylko do odczytu, tak jak wymaga tego Wings.

## Szybki start

1. W panelu zaimportuj `egg-hermes.json` (Admin → Eggs → Import). Obraz `ghcr.io/klimastech/ptero-hermes:latest` pobierze Wings przy starcie serwera.
2. Utwórz serwer z tym eggiem i wybierz **3 kolejne alokacje**: główna = Hermes Dashboard, +1 = Obsidian (noVNC), +2 = SSH.
3. Ustaw `HERMES_DASHBOARD_PASS`, `SSH_PUBLIC_KEY` (opcjonalnie `VNC_PASSWORD`) i `PUBLIC_HOST` (domena/alias serwera).
4. Po starcie w konsoli pojawi się `HERMES+OBSIDIAN READY` z adresami.

## Aktualizacje obrazu

Workflow `.github/workflows/build.yml` przebudowuje obraz co poniedziałek (bez cache, z `--pull`): świeże pakiety Ubuntu, Node 22, Hermes Agent z gałęzi `main`. Wersja Obsidiana jest w `ARG OBSIDIAN_VERSION` w `Dockerfile`. Tagi: `latest` i `RRRRMMDD`. Nowa wersja trafia do serwera po jego restarcie.

Budowanie lokalne (kilka GB, kilkanaście minut): `docker build -t ptero-hermes .`

## Zmienne

| Zmienna | Opis |
|---|---|
| `HERMES_DASHBOARD_USER` / `HERMES_DASHBOARD_PASS` | login do dashboardu Hermesa |
| `SSH_PUBLIC_KEY` | klucz publiczny do logowania SSH (użytkownik `container`) |
| `VNC_PASSWORD` | hasło noVNC (puste = bez hasła) |
| `SCREEN_RES` | rozdzielczość ekranu Obsidiana |
| `START_HERMES_GATEWAY` | `1` = uruchom Hermes Gateway w tle |
| `PUBLIC_HOST` | host w adresach wypisywanych w konsoli |

## Licencja

MIT.
