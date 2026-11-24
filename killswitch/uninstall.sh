#!/bin/bash
# Удаление kill switch: sudo bash killswitch/uninstall.sh
[ "$(id -u)" = 0 ] || { echo "Запусти через sudo: sudo bash $0"; exit 1; }

launchctl bootout system/local.ai-killswitch 2>/dev/null
rm -f /Library/LaunchDaemons/local.ai-killswitch.plist

# Снимаем правила и возвращаем pf в прежнее состояние
pfctl -a com.apple/ai-killswitch -F all >/dev/null 2>&1
if [ -s /var/db/ai-killswitch/token ]; then
  pfctl -X "$(cat /var/db/ai-killswitch/token)" >/dev/null 2>&1
fi

rm -rf /usr/local/lib/ai-killswitch /var/db/ai-killswitch
rm -f /usr/local/bin/ai-killswitch
echo "Kill switch удалён. Список хостов остался в /usr/local/etc/ai-killswitch, лог — /var/log/ai-killswitch.log"
