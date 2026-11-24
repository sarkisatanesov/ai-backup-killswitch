#!/bin/bash
# Ежедневная проверка, что обе копии живые:
#   1) последний успешный бэкап свежий (не старше MAX_AGE_HOURS);
#   2) в копии не меньше 95% файлов из источников;
#   3) случайная выборка файлов совпадает с оригиналом по контрольной сумме.
# Если что-то не так — уведомление macOS и запись в лог.
# Руками: bash ai-backup-verify.sh   (выведет отчёт в терминал)

DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
. "$DIR/common.sh"
load_config

PRUNE=()
for e in "${EXCLUDES[@]}"; do
  case "$e" in
    */*) PRUNE+=(-path "*/$e" -o) ;;
    *) PRUNE+=(-name "$e" -o) ;;
  esac
done

count_files() { # count_files <путь>
  if [ -d "$1" ]; then
    if [ ${#PRUNE[@]} -gt 0 ]; then
      find "$1" \( "${PRUNE[@]}" -false \) -prune -o -type f -print 2>/dev/null | wc -l | tr -d ' '
    else
      find "$1" -type f 2>/dev/null | wc -l | tr -d ' '
    fi
  elif [ -f "$1" ]; then echo 1
  else echo 0
  fi
}

PROBLEMS=()
report() { log "$*"; }

check_dest() { # check_dest <папка назначения>
  local dest="$1" root cur last age src rel n_src n_dst pct sample checked=0 bad=0 f srcf
  root="$dest/$HOST_TAG"; cur="$root/current"
  report "── $dest"
  if [ ! -f "$root/LAST_BACKUP" ]; then
    PROBLEMS+=("нет копии в $dest"); report "  ✗ копии нет"; return
  fi
  last=$(head -n1 "$root/LAST_BACKUP")
  age=$(( ( $(now) - last ) / 3600 ))
  if [ "$age" -ge "$MAX_AGE_HOURS" ]; then
    PROBLEMS+=("копия в $dest не обновлялась ${age} ч"); report "  ✗ последний бэкап $(fmt_ts "$last"), это ${age} ч назад"
  else
    report "  ✓ последний бэкап $(fmt_ts "$last")"
  fi

  for src in "${SOURCES[@]}"; do
    [ -e "$src" ] || continue
    rel="$(rel_path "$src")"
    n_src=$(count_files "$src"); n_dst=$(count_files "$cur/$rel")
    [ "$n_src" -gt 0 ] || continue
    pct=$(( n_dst * 100 / n_src ))
    if [ "$pct" -lt 95 ]; then
      PROBLEMS+=("в $dest не хватает файлов из $src ($n_dst из $n_src)")
      report "  ✗ $rel: $n_dst из $n_src файлов"
    else
      report "  ✓ $rel: $n_dst из $n_src файлов"
    fi
  done

  # Выборочная сверка содержимого: берём файлы, которые не менялись после последнего бэкапа
  sample=$(find "$cur" -type f -size -20M 2>/dev/null \
    | awk -v s="$RANDOM" 'BEGIN { srand(s) } { printf "%f\t%s\n", rand(), $0 }' \
    | sort -n | cut -f2- | head -n $((VERIFY_SAMPLE * 4)))
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ "$checked" -ge "$VERIFY_SAMPLE" ] && break
    srcf="${f#"$cur"/}"
    case "$srcf" in ROOT/*) srcf="${srcf#ROOT}" ;; *) srcf="$HOME/$srcf" ;; esac
    [ -f "$srcf" ] || continue
    [ "$(file_mtime "$srcf")" -lt "$last" ] || continue
    checked=$((checked + 1))
    if [ "$(shasum -a 256 < "$srcf" | cut -d' ' -f1)" != "$(shasum -a 256 < "$f" | cut -d' ' -f1)" ]; then
      bad=$((bad + 1)); report "  ✗ не совпадает: $srcf"
    fi
  done <<EOF
$sample
EOF
  if [ "$bad" -gt 0 ]; then
    PROBLEMS+=("в $dest $bad из $checked файлов отличаются от оригинала")
  else
    report "  ✓ сверено по SHA-256: $checked файлов, расхождений нет"
  fi
}

while IFS= read -r d; do check_dest "$d"; done < <(destinations)

if [ ${#PROBLEMS[@]} -gt 0 ]; then
  msg="$(printf '%s; ' "${PROBLEMS[@]}")"
  log "ПРОВЕРКА: проблемы — $msg"
  notify "Бэкап AI: проверь копии" "$msg"
  exit 1
fi
log "ПРОВЕРКА: обе копии в порядке"
exit 0
