#!/bin/bash
# Установка kill switch. Запускать: sudo bash killswitch/install.sh
#
# Что делает:
#   /usr/local/lib/ai-killswitch/ai-killswitch.sh   — сам скрипт (владелец root, чтобы его нельзя было подменить без пароля)
#   /usr/local/bin/ai-killswitch                    — команда для терминала
#   /usr/local/etc/ai-killswitch/domains.txt        — список хостов, можно править
#   /Library/LaunchDaemons/local.ai-killswitch.plist — запуск при старте мака
#   /var/log/ai-killswitch.log                      — лог обрывов VPN и смен сети

set -e
[ "$(uname)" = "Darwin" ] || { echo "Скрипт рассчитан на macOS"; exit 1; }
[ "$(id -u)" = 0 ] || { echo "Запусти через sudo: sudo bash $0"; exit 1; }

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB=/usr/local/lib/ai-killswitch
ETC=/usr/local/etc/ai-killswitch
PLIST=/Library/LaunchDaemons/local.ai-killswitch.plist

echo "→ Копирую файлы"
mkdir -p "$LIB" "$ETC" /usr/local/bin /var/db/ai-killswitch
install -o root -g wheel -m 755 "$SRC_DIR/ai-killswitch.sh" "$LIB/ai-killswitch.sh"
if [ -f "$ETC/domains.txt" ]; then
  echo "   domains.txt уже есть, не трогаю (новый список рядом: $ETC/domains.txt.new)"
  install -o root -g wheel -m 644 "$SRC_DIR/domains.txt" "$ETC/domains.txt.new"
else
  install -o root -g wheel -m 644 "$SRC_DIR/domains.txt" "$ETC/domains.txt"
fi
ln -sf "$LIB/ai-killswitch.sh" /usr/local/bin/ai-killswitch
touch /var/log/ai-killswitch.log && chmod 644 /var/log/ai-killswitch.log

echo "→ Создаю службу launchd"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>local.ai-killswitch</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/bash</string>
    <string>$LIB/ai-killswitch.sh</string>
    <string>daemon</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardErrorPath</key><string>/var/log/ai-killswitch.err</string>
</dict>
</plist>
EOF
chown root:wheel "$PLIST"; chmod 644 "$PLIST"
launchctl bootout system/local.ai-killswitch 2>/dev/null || true
launchctl bootstrap system "$PLIST"

echo "→ Жду первый запуск"
sleep 5
"$LIB/ai-killswitch.sh" status
echo
"$LIB/ai-killswitch.sh" test || true

cat <<'EOF'

Готово. Kill switch работает в фоне и переживает перезагрузку.

  ai-killswitch status        — что сейчас
  ai-killswitch test          — проверить блокировку
  ai-killswitch stats         — статистика обрывов VPN за 10 дней
  sudo ai-killswitch pause 15 — выключить на 15 минут
  sudo ai-killswitch resume   — включить обратно
  sudo bash killswitch/uninstall.sh — удалить совсем

Важно: VPN должен работать в режиме TUN / «VPN-режим», а не «системный прокси».
В режиме прокси приложения, которые прокси не уважают (например, Claude Code
в терминале), без VPN просто не подключатся — так и задумано.
EOF
