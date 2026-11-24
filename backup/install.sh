#!/bin/bash
# Установка бэкапа: копирует скрипты в ~/.local/share/ai-backup,
# создаёт конфиг ~/.config/ai-backup/config.sh и три задачи launchd:
#   local.ai-backup.run     — бэкап каждые 2 часа (и сразу после установки)
#   local.ai-backup.verify  — проверка копий каждый день в 21:07
#   local.ai-backup.remind  — проверка, не пора ли напомнить про экспорт чатов, каждый день в 11:03
# sudo не нужен.

set -e
SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
INSTALL_DIR="$HOME/.local/share/ai-backup"
CONFIG_DIR="$HOME/.config/ai-backup"
CONFIG="$CONFIG_DIR/config.sh"
AGENTS="$HOME/Library/LaunchAgents"
LOG="$HOME/Library/Logs/ai-backup.log"

[ "$(uname)" = "Darwin" ] || { echo "Скрипт рассчитан на macOS"; exit 1; }

echo "→ Копирую скрипты в $INSTALL_DIR"
mkdir -p "$INSTALL_DIR" "$CONFIG_DIR" "$AGENTS" "$(dirname "$LOG")"
cp "$SRC_DIR"/common.sh "$SRC_DIR"/ai-backup.sh "$SRC_DIR"/ai-backup-verify.sh "$SRC_DIR"/ai-export-reminder.sh "$INSTALL_DIR/"
chmod +x "$INSTALL_DIR"/*.sh

if [ ! -x /opt/homebrew/bin/rsync ] && [ ! -x /usr/local/bin/rsync ]; then
  echo "→ Системный rsync в macOS урезанный, для истории версий нужен свежий"
  if command -v brew >/dev/null 2>&1; then
    printf '   Поставить rsync через Homebrew? [Y/n] '
    read -r ans
    case "$ans" in n|N|н|Н) echo "   Пропускаю. Позже: brew install rsync" ;; *) brew install rsync ;; esac
  else
    echo "   Homebrew не найден. Поставь его (https://brew.sh), потом: brew install rsync"
  fi
fi

if [ -f "$CONFIG" ]; then
  echo "→ Конфиг уже есть, не трогаю: $CONFIG"
else
  echo "→ Создаю конфиг $CONFIG"
  cp "$SRC_DIR/config.example.sh" "$CONFIG"
  ICLOUD="$HOME/Library/Mobile Documents/com~apple~CloudDocs"
  GDRIVE=""
  for d in "$HOME"/Library/CloudStorage/GoogleDrive-*/"My Drive" "$HOME"/Library/CloudStorage/GoogleDrive-*/"Мой диск"; do
    [ -d "$d" ] && { GDRIVE="$d"; break; }
  done
  tmp="$CONFIG.tmp"
  if [ -d "$ICLOUD" ]; then
    echo "   iCloud Drive: найден"
  else
    echo "   iCloud Drive: не найден, первая копия выключена (включи iCloud Drive или поправь DEST_1)"
    sed 's|^DEST_1=.*|DEST_1=""|' "$CONFIG" > "$tmp" && mv "$tmp" "$CONFIG"
  fi
  if [ -n "$GDRIVE" ]; then
    echo "   Google Drive: $GDRIVE"
    esc=$(printf '%s' "$GDRIVE/AI-Backup" | sed 's/[|&\\]/\\&/g')
    sed "s|^DEST_2=.*|DEST_2=\"$esc\"|" "$CONFIG" > "$tmp" && mv "$tmp" "$CONFIG"
  else
    echo "   Google Drive: не найден. Поставь Google Drive for desktop и пропиши DEST_2 в конфиге"
  fi
fi

plist() { # plist <label> <script> <расписание-xml>
  cat > "$AGENTS/$1.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$1</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$INSTALL_DIR/$2</string>
  </array>
$3
  <key>LowPriorityIO</key><true/>
  <key>Nice</key><integer>10</integer>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
EOF
}

echo "→ Создаю задачи launchd"
plist local.ai-backup.run ai-backup.sh '  <key>StartInterval</key><integer>7200</integer>
  <key>RunAtLoad</key><true/>'
plist local.ai-backup.verify ai-backup-verify.sh '  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>21</integer><key>Minute</key><integer>7</integer></dict>'
plist local.ai-backup.remind ai-export-reminder.sh '  <key>StartCalendarInterval</key><dict><key>Hour</key><integer>11</integer><key>Minute</key><integer>3</integer></dict>'

for l in local.ai-backup.run local.ai-backup.verify local.ai-backup.remind; do
  launchctl bootout "gui/$(id -u)/$l" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$AGENTS/$l.plist"
done

cat <<EOF

Готово. Первый бэкап уже запущен в фоне, лог: $LOG
  tail -f "$LOG"

Что проверить:
  1. Конфиг: open -e "$CONFIG"
     Впиши папки с проектами в SOURCES, проверь DEST_1 и DEST_2.
  2. Если проекты лежат в Desktop, Documents или Downloads, macOS не пустит туда
     фоновый скрипт. Либо держи проекты в другой папке (например ~/dev),
     либо дай /bin/bash полный доступ к диску:
     Системные настройки → Конфиденциальность и безопасность → Полный доступ к диску → + → /bin/bash

Руками:
  bash "$INSTALL_DIR/ai-backup.sh"            — бэкап сейчас
  bash "$INSTALL_DIR/ai-backup-verify.sh"     — проверить копии
  bash "$INSTALL_DIR/ai-export-reminder.sh" done  — отметить, что выгрузил чаты
EOF
