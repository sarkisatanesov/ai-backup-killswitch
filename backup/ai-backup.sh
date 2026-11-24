#!/bin/bash
# Бэкап Claude Code, Claude Desktop, Codex и проектов в две облачные папки.
# Запускается launchd раз в 2 часа, можно и руками: bash ai-backup.sh
#
# Как устроено:
#   <папка назначения>/<имя мака>/current/   — актуальная копия
#   <папка назначения>/<имя мака>/history/   — старые версии изменённых и удалённых
#                                              файлов, по папке на каждый прогон
#   <папка назначения>/<имя мака>/LAST_BACKUP — время последнего успешного прогона

DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
. "$DIR/common.sh"
load_config

# Не запускаемся дважды одновременно
LOCK="$AI_BACKUP_STATE/run.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  age=$(( $(now) - $(file_mtime "$LOCK") ))
  if [ "$age" -gt 21600 ]; then
    rmdir "$LOCK" 2>/dev/null; mkdir "$LOCK" 2>/dev/null || exit 0
  else
    log "Пропуск: предыдущий бэкап ещё идёт"
    exit 0
  fi
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT

RSYNC="$(pick_rsync)" || { log "ОШИБКА: rsync не найден"; notify "Бэкап AI" "rsync не найден"; exit 1; }

STAMP="$(date '+%Y-%m-%d_%H%M%S')"
START=$(now)

BASE_ARGS=(-rlt --timeout=600 --delete)
if rsync_supports "$RSYNC" "--delete-excluded"; then BASE_ARGS+=(--delete-excluded); fi
if rsync_supports "$RSYNC" "--modify-window"; then BASE_ARGS+=(--modify-window=2); fi
if ! rsync_supports "$RSYNC" "--relative"; then
  log "ОШИБКА: $RSYNC не умеет --relative. Поставь свежий rsync: brew install rsync"
  notify "Бэкап AI" "Нужен свежий rsync: brew install rsync"
  exit 1
fi
HISTORY=0
rsync_supports "$RSYNC" "--backup-dir" && HISTORY=1
[ "$HISTORY" = 1 ] || log "Внимание: этот rsync не умеет --backup-dir, история версий выключена. Поставь: brew install rsync"

EX_ARGS=()
for e in "${EXCLUDES[@]}"; do EX_ARGS+=(--exclude "$e"); done

backup_to() { # backup_to <папка назначения>
  local dest="$1" root cur hist src rel spec target bdir rc errs=0 copied=0
  if ! mkdir -p "$dest" 2>/dev/null || ! touch "$dest/.write-test" 2>/dev/null; then
    log "ОШИБКА: нет доступа на запись в $dest"
    return 1
  fi
  rm -f "$dest/.write-test"
  root="$dest/$HOST_TAG"; cur="$root/current"; hist="$root/history/$STAMP"
  mkdir -p "$cur"

  for src in "${SOURCES[@]}"; do
    [ -e "$src" ] || continue
    if [ -d "$src" ] && [ -z "$(ls -A "$src" 2>/dev/null)" ]; then
      # Пустая папка вместо данных — подозрительно. Не даём --delete стереть копию.
      log "Пропуск: $src пустая, копию не трогаю"
      continue
    fi
    # Копируем с --relative: внутри копии сохраняется путь от домашней папки
    # (.claude/projects/...), и шаблоны исключений вида ".claude/debug" срабатывают.
    rel="$(rel_path "$src")"
    case "$rel" in
      ROOT/*) spec="/.$src"; target="$cur/ROOT/"; bdir="$hist/ROOT" ;;
      *) spec="$HOME/./$rel"; target="$cur/"; bdir="$hist" ;;
    esac
    local args=("${BASE_ARGS[@]}" --relative)
    [ "$HISTORY" = 1 ] && args+=(--backup "--backup-dir=$bdir")
    mkdir -p "$target"
    "$RSYNC" "${args[@]}" "${EX_ARGS[@]}" "$spec" "$target" 2>>"$AI_BACKUP_STATE/rsync.err"
    rc=$?
    case $rc in
      0) copied=$((copied + 1)) ;;
      24) copied=$((copied + 1)) ;;  # файлы исчезли во время копирования — нормально для живых сессий
      23) copied=$((copied + 1)); log "Частично: $src (часть файлов не скопировалась, см. $AI_BACKUP_STATE/rsync.err)" ;;
      *) errs=$((errs + 1)); log "ОШИБКА rsync $rc: $src → $dest" ;;
    esac
  done

  # Чистим историю старше KEEP_HISTORY_DAYS и пустые папки
  if [ -d "$root/history" ]; then
    find "$root/history" -mindepth 1 -maxdepth 1 -type d -mtime +"$KEEP_HISTORY_DAYS" -exec rm -rf {} + 2>/dev/null
    find "$root/history" -mindepth 1 -type d -empty -delete 2>/dev/null
  fi

  if [ "$errs" -eq 0 ] && [ "$copied" -gt 0 ]; then
    printf '%s\n%s\n%s источников\n' "$(now)" "$(date '+%Y-%m-%d %H:%M:%S')" "$copied" > "$root/LAST_BACKUP"
    return 0
  fi
  return 1
}

FAILED=""
OK=0
while IFS= read -r d; do
  if backup_to "$d"; then
    OK=$((OK + 1)); log "OK → $d"
  else
    FAILED="$FAILED $d"
  fi
done < <(destinations)

# Обрезаем лог ошибок rsync, чтобы не рос бесконечно
if [ -f "$AI_BACKUP_STATE/rsync.err" ]; then
  tail -n 500 "$AI_BACKUP_STATE/rsync.err" > "$AI_BACKUP_STATE/rsync.err.tmp" && mv "$AI_BACKUP_STATE/rsync.err.tmp" "$AI_BACKUP_STATE/rsync.err"
fi

log "Готово за $(( $(now) - START )) с, копий обновлено: $OK"
if [ -n "$FAILED" ]; then
  notify "Бэкап AI: ошибка" "Не обновилась копия:$FAILED"
  exit 1
fi
[ "$OK" -gt 0 ] || { notify "Бэкап AI" "Не задано ни одной папки назначения"; exit 1; }
exit 0
