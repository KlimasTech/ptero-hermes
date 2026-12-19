#!/bin/bash
set -u

cd /home/container || exit 1

export HOME=/home/container
export HERMES_HOME=/home/container/.hermes
export HERMES_RUNTIME_DIR=/opt/hermes-dist/tools
export XDG_CONFIG_HOME=/home/container/.config
export XDG_DATA_HOME=/home/container/.local/share
export XDG_CACHE_HOME=/home/container/.cache
export PATH="/home/container/.local/bin:/opt/hermes-dist/local/bin:/opt/hermes-dist/tools/bin:/usr/local/bin:$PATH"

# Porty z szablonu Pterodactyl w kolejności: 1) Hermes dashboard, 2) Obsidian, 3) SSH.
# Domyslnie: glowna alokacja (SERVER_PORT) = dashboard, +1 = Obsidian, +2 = SSH.
# OBSIDIAN_PORT / SSH_PORT (opcjonalne) nadpisuja wyliczone wartosci.
BASE_PORT="${SERVER_PORT:-5016}"
DASHBOARD_PORT="${DASHBOARD_PORT:-$BASE_PORT}"
OBSIDIAN_PORT="${OBSIDIAN_PORT:-${HERMES_PORT:-$((BASE_PORT + 1))}}"
SSH_PORT="${SSH_PORT:-$((BASE_PORT + 2))}"
DISPLAY_NUM=":99"
SCREEN_RES="${SCREEN_RES:-1920x1080x24}"
VNC_INTERNAL_PORT=5900

mkdir -p "$HERMES_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_CACHE_HOME" /home/container/vault /home/container/logs

# SSH on the third port (SSH_PORT). Wings starts every server as uid 988 (system.user.uid),
# so sshd runs unprivileged: host key + authorized_keys under /home/container/.ssh,
# key-only login (password auth needs root). Public key comes from SSH_PUBLIC_KEY.
start_ssh() {
  mkdir -p /home/container/.ssh /home/container/logs
  chmod 700 /home/container/.ssh
  [ -f /home/container/.ssh/ssh_host_ed25519_key ] || ssh-keygen -q -t ed25519 -N '' -f /home/container/.ssh/ssh_host_ed25519_key
  if [ -n "${SSH_PUBLIC_KEY:-}" ]; then
    printf '%s
' "$SSH_PUBLIC_KEY" > /home/container/.ssh/authorized_keys
    chmod 600 /home/container/.ssh/authorized_keys
  fi
  # Sesje SSH nie dziedzicza zmiennych z entrypointu - bez nich hermes zglasza "install out of sync".
  cat > /home/container/.ssh/environment <<SSHENV
HERMES_HOME=/home/container/.hermes
HERMES_RUNTIME_DIR=/opt/hermes-dist/tools
XDG_CONFIG_HOME=/home/container/.config
XDG_DATA_HOME=/home/container/.local/share
XDG_CACHE_HOME=/home/container/.cache
PATH=/home/container/.local/bin:/opt/hermes-dist/local/bin:/opt/hermes-dist/tools/bin:/usr/local/bin:/usr/bin:/bin
SSHENV
  cat > /home/container/.ssh/sshd_config <<SSHCFG
Port ${SSH_PORT}
ListenAddress 0.0.0.0
HostKey /home/container/.ssh/ssh_host_ed25519_key
PidFile /home/container/.ssh/sshd.pid
AuthorizedKeysFile /home/container/.ssh/authorized_keys
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
UsePAM no
StrictModes no
PermitRootLogin no
PermitUserEnvironment yes
Subsystem sftp internal-sftp
SSHCFG
  /usr/sbin/sshd -f /home/container/.ssh/sshd_config -E /home/container/logs/sshd.log
  echo "[ENTRYPOINT] SSH on 0.0.0.0:${SSH_PORT} (key login, user $(id -un 2>/dev/null || id -u))"
  [ -n "${SSH_PUBLIC_KEY:-}" ] || echo "[ENTRYPOINT] WARNING: SSH_PUBLIC_KEY is empty - nobody can log in via SSH"
}
start_ssh

# Set up HERMES_HOME/installs as real writable files in /home/container
# (Pterodactyl mounts rootfs read-only, and Hermes PM rejects symlinks pointing outside HERMES_HOME)
if [ -L "$HERMES_HOME/installs" ]; then
  rm -f "$HERMES_HOME/installs"
fi
if [ -d "$HERMES_HOME/installs" ] && find "$HERMES_HOME/installs" -maxdepth 4 -name venv -type l | grep -q .; then
  rm -rf "$HERMES_HOME/installs"
fi
if [ -d /opt/hermes-dist/hermes-seed/installs ] && [ ! -d "$HERMES_HOME/installs" ]; then
  echo "[ENTRYPOINT] First boot: copying Hermes Python environment into /home/container/.hermes/installs..."
  cp -a /opt/hermes-dist/hermes-seed/installs "$HERMES_HOME/installs"
fi

if [ -L "$HERMES_HOME/runtime" ]; then
  rm -f "$HERMES_HOME/runtime"
fi
if [ -d /opt/hermes-dist/hermes-seed/runtime ] && [ ! -e "$HERMES_HOME/runtime" ]; then
  cp -a /opt/hermes-dist/hermes-seed/runtime "$HERMES_HOME/runtime"
fi

# Seed small user-editable Hermes config/skills/plugins on first boot (~5 MB total)
for item in config.yaml .env SOUL.md skills plugins; do
  if [ -e "/opt/hermes-dist/hermes-seed/$item" ] && [ ! -e "$HERMES_HOME/$item" ]; then
    cp -a "/opt/hermes-dist/hermes-seed/$item" "$HERMES_HOME/$item"
  fi
done

# Ensure Hermes symlink/runtime exists inside persistent /home/container/.hermes
if [ -d /opt/hermes-dist/hermes-agent ] && [ ! -e "$HERMES_HOME/hermes-agent" ]; then
  ln -s /opt/hermes-dist/hermes-agent "$HERMES_HOME/hermes-agent"
fi

# Graceful shutdown handler for Pterodactyl Stop button
PIDS=()
cleanup() {
  echo "[ENTRYPOINT] Stopping services..."
  for pid in "${PIDS[@]}"; do
    kill "$pid" 2>/dev/null || true
  done
  pkill -TERM -P $$ 2>/dev/null || true; sleep 3; pkill -KILL -P $$ 2>/dev/null || true
  exit 0
}
trap cleanup SIGTERM SIGINT

echo "[ENTRYPOINT] Starting Xvfb (${SCREEN_RES}) on ${DISPLAY_NUM}..."
export DISPLAY="$DISPLAY_NUM"
Xvfb "$DISPLAY_NUM" -screen 0 "$SCREEN_RES" -ac +extension GLX +render -noreset >/home/container/logs/xvfb.log 2>&1 &
PIDS+=($!)
sleep 1

echo "[ENTRYPOINT] Starting Openbox window manager..."
openbox >/home/container/logs/openbox.log 2>&1 &
PIDS+=($!)
sleep 1

# Puste hasla (np. serwer kupiony w sklepie bez uzupelnienia zmiennych) NIE moga zostawic dashboardu/VNC bez ochrony:
# Hermes Dashboard odmawia startu na 0.0.0.0 bez hasla (kontener sie wtedy zamykal), a noVNC bylby otwarty dla calego internetu.
# Generujemy losowe haslo, zapisujemy je w pliku (stale przy kolejnych startach) i wypisujemy w konsoli.
CRED_FILE="/home/container/CREDENTIALS.txt"
ensure_secret() {
  local name="$1" cur="${!1:-}" saved
  [ -n "$cur" ] && return 0
  saved="$(grep -s "^${name}=" "$CRED_FILE" | head -n1 | cut -d= -f2- || true)"
  if [ -z "$saved" ]; then
    saved="$(head -c 48 /dev/urandom | od -An -tx1 | tr -d ' \n' | head -c 16)"
    if [ ! -s "$CRED_FILE" ]; then
      printf '%s\n' "# Hasla wygenerowane automatycznie, bo odpowiednie zmienne serwera byly puste." \
        "# VNC_PASSWORD = haslo do Obsidiana (noVNC), HERMES_DASHBOARD_PASS = haslo do Hermes Dashboard (login: HERMES_DASHBOARD_USER, domyslnie admin)." \
        "# Aby ustawic wlasne, wpisz je w zmiennych serwera (zakladka Startup) - wtedy ten plik przestaje byc uzywany." "" > "$CRED_FILE"
    fi
    echo "${name}=${saved}" >> "$CRED_FILE"; chmod 600 "$CRED_FILE" 2>/dev/null || true
  fi
  export "${name}=${saved}"
  echo "[ENTRYPOINT] ${name} nie bylo ustawione - wygenerowano haslo: ${saved} (zapisane w ${CRED_FILE}; zmienisz je w zmiennych serwera)"
}
ensure_secret VNC_PASSWORD
ensure_secret HERMES_DASHBOARD_PASS

echo "[ENTRYPOINT] Starting x11vnc on localhost:${VNC_INTERNAL_PORT}..."
VNC_AUTH_ARGS=("-nopw")
if [ -n "${VNC_PASSWORD:-}" ]; then
  mkdir -p /home/container/.vnc
  x11vnc -storepasswd "$VNC_PASSWORD" /home/container/.vnc/passwd >/dev/null 2>&1
  VNC_AUTH_ARGS=("-rfbauth" "/home/container/.vnc/passwd")
fi
x11vnc -display "$DISPLAY_NUM" -localhost -rfbport "$VNC_INTERNAL_PORT" -forever -shared -xkb "${VNC_AUTH_ARGS[@]}" >/home/container/logs/x11vnc.log 2>&1 &
PIDS+=($!)
sleep 1

echo "[ENTRYPOINT] Starting noVNC (Obsidian Web UI) on 0.0.0.0:${OBSIDIAN_PORT}..."
websockify --web=/usr/share/novnc/ "0.0.0.0:${OBSIDIAN_PORT}" "127.0.0.1:${VNC_INTERNAL_PORT}" >/home/container/logs/novnc.log 2>&1 &
PIDS+=($!)

echo "[ENTRYPOINT] Launching Obsidian (vault: /home/container/vault)..."
/opt/obsidian/obsidian --no-sandbox --disable-gpu --disable-dev-shm-usage >/home/container/logs/obsidian.log 2>&1 &
PIDS+=($!)

# Configure Hermes Dashboard authentication (required for 0.0.0.0 bind)
if command -v hermes >/dev/null 2>&1; then
  DASH_USER="${HERMES_DASHBOARD_USER:-admin}"
  DASH_PASS="${HERMES_DASHBOARD_PASS:-}"
  if [ -n "$DASH_PASS" ]; then
    echo "[ENTRYPOINT] Setting Hermes Dashboard password for user '${DASH_USER}'..."
    printf '%s\n' "$DASH_PASS" | hermes dashboard password --username "$DASH_USER" --password-stdin >/home/container/logs/hermes-auth.log 2>&1 || true
  fi

  echo "[ENTRYPOINT] Starting Hermes Dashboard on 0.0.0.0:${DASHBOARD_PORT}..."
  hermes dashboard --host 0.0.0.0 --port "$DASHBOARD_PORT" --no-open --skip-build >/home/container/logs/hermes-dashboard.log 2>&1 &
  PIDS+=($!)

  if [ "${START_HERMES_GATEWAY:-0}" = "1" ]; then
    echo "[ENTRYPOINT] Starting Hermes Gateway (background; non-fatal if unconfigured)..."
    (hermes gateway run >/home/container/logs/hermes-gateway.log 2>&1 || echo "[ENTRYPOINT] Hermes Gateway exited (configure messaging platform in Hermes Dashboard / .env and restart).") &
  fi
else
  echo "[ENTRYPOINT] WARNING: 'hermes' binary not found in PATH. Install it inside the container or rebuild the Docker image."
fi


# (web terminal removed: third port is SSH)
sleep 2
PUBLIC_HOST="${PUBLIC_HOST:-localhost}"
echo "========================================================"
echo "HERMES+OBSIDIAN READY"
echo "Adresy (publiczne):"
echo "  Hermes Dashboard:   http://${PUBLIC_HOST}:${DASHBOARD_PORT}"
echo "  Obsidian (noVNC):   http://${PUBLIC_HOST}:${OBSIDIAN_PORT}"
echo "  SSH:                ${PUBLIC_HOST}:${SSH_PORT} (klucz publiczny)"
echo ""
echo "Zmienne:"
echo "  Vault directory: /home/container/vault"
echo "  Hermes home:     ${HERMES_HOME}"
echo "========================================================"

# Keep container alive and handle commands typed in the Pterodactyl console (stdin).
# Exit only if one of the core services dies, or on 'exit'/'stop'/'quit'.
echo "[ENTRYPOINT] Console ready: type any shell command (e.g. 'hermes status', 'hermes --help'); output appears here."
while true; do
  for pid in "${PIDS[@]}"; do
    kill -0 "$pid" 2>/dev/null || { echo "[ENTRYPOINT] core service $pid exited"; cleanup; }
  done
  if IFS= read -r -t 2 line; then
    line="${line%$'\r'}"
    case "$line" in
      "") ;;
      exit|stop|quit) echo "[ENTRYPOINT] stopping..."; cleanup ;;
      "hermes model"*|"hermes setup"*|"hermes auth"*|"hermes login"*|"hermes logout"*|"hermes config edit"*|"!"*)
         c="${line#!}"; echo "$ $c   [menu tekstowe: wpisz numer i Enter]"
         stty rows 50 cols 160 2>/dev/null
         ( cd /home/container && TERM=dumb timeout --foreground 1800 bash -c "$c" 2>&1 ) <&0 &
         wait $! || true
         echo "[ENTRYPOINT] komenda interaktywna zakonczona"
         ;;
      *) echo "\$ $line"
         ( cd /home/container && timeout 900 bash -c "$line" </dev/null 2>&1 ) &
         ;;
    esac
  else
    rc=$?
    [ "$rc" -gt 128 ] || sleep 2   # >128 = read timeout; otherwise stdin closed
  fi
done
