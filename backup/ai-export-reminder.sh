#!/bin/bash
# Напоминание выгрузить чаты claude.ai вручную.
# Автоматически их забирать нельзя, поэтому только официальный экспорт:
# claude.ai → Settings → Privacy → Export data. Архив придёт на почту.
# launchd запускает скрипт каждый день, уведомление приходит раз в EXPORT_REMIND_DAYS дней.
#
#   bash ai-export-reminder.sh          — проверить, пора ли напомнить
#   bash ai-export-reminder.sh done     — отметить, что выгрузил (отсчёт начнётся заново)
#   bash ai-export-reminder.sh now      — напомнить прямо сейчас

DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
. "$DIR/common.sh"
load_config

STATE_FILE="$AI_BACKUP_STATE/last_export_reminder"

remind() { # remind [open]
  notify "Пора выгрузить чаты Claude" "claude.ai → Settings → Privacy → Export data. Заодно ChatGPT: Settings → Data controls → Export."
  if [ "$1" = open ] && [ -n "$EXPORT_URL" ] && command -v open >/dev/null 2>&1; then open "$EXPORT_URL"; fi
  now > "$STATE_FILE"
  log "Напоминание про экспорт чатов отправлено"
}

case "${1:-check}" in
  done) now > "$STATE_FILE"; log "Экспорт чатов отмечен как сделанный"; echo "Отметил. Следующее напоминание через $EXPORT_REMIND_DAYS дн." ;;
  now) remind open ;;
  check)
    if [ ! -f "$STATE_FILE" ]; then
      # Первый запуск: начинаем отсчёт, не дёргаем сразу
      now > "$STATE_FILE"; exit 0
    fi
    last=$(cat "$STATE_FILE")
    if [ $(( ($(now) - last) / 86400 )) -ge "$EXPORT_REMIND_DAYS" ]; then remind; fi
    ;;
  *) echo "Использование: $0 [check|done|now]"; exit 1 ;;
esac
