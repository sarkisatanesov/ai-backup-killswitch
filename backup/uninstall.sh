#!/bin/bash
# Удаляет задачи launchd и скрипты. Конфиг и сами копии в облаке не трогает.
for l in local.ai-backup.run local.ai-backup.verify local.ai-backup.remind; do
  launchctl bootout "gui/$(id -u)/$l" 2>/dev/null
  rm -f "$HOME/Library/LaunchAgents/$l.plist"
done
rm -rf "$HOME/.local/share/ai-backup"
echo "Бэкап отключён. Конфиг остался в ~/.config/ai-backup, копии — в облачных папках."
