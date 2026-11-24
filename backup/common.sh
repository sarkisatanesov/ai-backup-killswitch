#!/bin/bash
# shellcheck disable=SC2034  # переменные используются в скриптах, которые подключают этот файл
# Общие функции для скриптов бэкапа. Подключается через `source`.
# Совместимо с bash 3.2, который идёт в macOS.

AI_BACKUP_CONFIG="${AI_BACKUP_CONFIG:-$HOME/.config/ai-backup/config.sh}"
AI_BACKUP_STATE="${AI_BACKUP_STATE:-$HOME/.local/state/ai-backup}"
AI_BACKUP_LOG="${AI_BACKUP_LOG:-$HOME/Library/Logs/ai-backup.log}"

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

HOST_TAG="$(scutil --get LocalHostName 2>/dev/null || hostname -s 2>/dev/null || echo mac)"

load_config() {
  if [ ! -f "$AI_BACKUP_CONFIG" ]; then
    echo "Нет конфига: $AI_BACKUP_CONFIG. Запусти backup/install.sh" >&2
    exit 1
  fi
  # Значения по умолчанию на случай, если в конфиге чего-то нет
  DEST_1=""; DEST_2=""; SOURCES=(); EXCLUDES=()
  KEEP_HISTORY_DAYS=30; MAX_AGE_HOURS=6; VERIFY_SAMPLE=25
  EXPORT_REMIND_DAYS=14; EXPORT_URL="https://claude.ai/settings"; NOTIFY=1
  # shellcheck source=/dev/null
  . "$AI_BACKUP_CONFIG"
  mkdir -p "$AI_BACKUP_STATE" "$(dirname "$AI_BACKUP_LOG")"
}

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$AI_BACKUP_LOG"
  [ -t 1 ] && printf '%s\n' "$*"
  return 0
}

notify() { # notify "Заголовок" "Текст"
  [ "${NOTIFY:-1}" = "1" ] || return 0
  command -v osascript >/dev/null 2>&1 || return 0
  local t m
  t=$(printf '%s' "$1" | sed 's/["\\]/\\&/g')
  m=$(printf '%s' "$2" | sed 's/["\\]/\\&/g')
  osascript -e "display notification \"$m\" with title \"$t\"" >/dev/null 2>&1 || true
}

now() { date +%s; }

if [ "$(uname)" = "Darwin" ]; then
  file_mtime() { stat -f %m "$1" 2>/dev/null; }
else
  file_mtime() { stat -c %Y "$1" 2>/dev/null; }
fi

fmt_ts() { date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$1" '+%Y-%m-%d %H:%M'; }

# Список назначений, которые включены в конфиге
destinations() {
  [ -n "$DEST_1" ] && printf '%s\n' "$DEST_1"
  [ -n "$DEST_2" ] && printf '%s\n' "$DEST_2"
  return 0
}

# Путь источника внутри копии: всё, что в $HOME, кладём относительно $HOME
rel_path() {
  case "$1" in
    "$HOME"/*) printf '%s' "${1#"$HOME"/}" ;;
    *) printf 'ROOT%s' "$1" ;;
  esac
}

# rsync поновее, если стоит из Homebrew: у системного в новых macOS урезан набор опций
pick_rsync() {
  local r
  for r in /opt/homebrew/bin/rsync /usr/local/bin/rsync /usr/bin/rsync rsync; do
    if command -v "$r" >/dev/null 2>&1; then printf '%s' "$r"; return 0; fi
  done
  return 1
}

rsync_supports() { # rsync_supports <rsync> <option>
  "$1" --help 2>&1 | grep -q -- "$2"
}
