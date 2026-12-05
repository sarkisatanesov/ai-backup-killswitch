#!/bin/bash
# Язык, регион и часовой пояс мака — под страну выхода VPN.
#
# Зачем: сайт видит IP из Нидерландов, а часовой пояс и язык системы московские.
# Такое расхождение — частый признак VPN. Скрипт выравнивает систему под страну VPN.
#
# Команды:
#   sudo bash killswitch/locale.sh                      — узнать страну по IP выхода VPN и поменять
#   sudo bash killswitch/locale.sh NL Europe/Amsterdam  — поменять на указанные страну и пояс (VPN не нужен)
#   sudo bash killswitch/locale.sh restore              — вернуть как было до первого запуска
#   bash killswitch/locale.sh status                    — показать текущие настройки
#
# Что меняет:
#   язык системы    → English (US)
#   регион          → страна VPN (формат как у System Settings: en_US@rg=nlzzzz)
#   часовой пояс    → пояс страны VPN, автоопределение пояса выключается
# Перед первым изменением сохраняет старые настройки в /var/db/ai-locale.backup.
# Ничего не скачивает. Единственный запрос в сеть — ipinfo.io, чтобы узнать страну выхода VPN.

set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
BACKUP=/var/db/ai-locale.backup

die() { echo "Ошибка: $*" >&2; exit 1; }

ask_yes_no() { # $1 — вопрос; по умолчанию «нет»
  local answer
  read -r -p "$1 [y/N] " answer </dev/tty
  case "$answer" in y|Y|yes|д|Д|да) return 0 ;; *) return 1 ;; esac
}

need_root() {
  [ "$(id -u)" -eq 0 ] || die "запусти через sudo: sudo bash $0 ${1:-}"
  [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] || die "запусти через sudo из своей учётной записи"
}

as_user() { sudo -u "$SUDO_USER" "$@"; }

show_status() {
  echo "Язык:          $(defaults read -g AppleLanguages 2>/dev/null | tr -d '\n ()"')"
  echo "Регион:        $(defaults read -g AppleLocale 2>/dev/null)"
  echo "Часовой пояс:  $(readlink /etc/localtime | sed 's#.*/zoneinfo/##')"
  echo "Пояс авто:     $( [ "$(defaults read /Library/Preferences/com.apple.timezone.auto Active 2>/dev/null)" = 0 ] && echo выключен || echo включён)"
  echo "IP выхода:     $(curl -s -m 6 https://ipinfo.io/country 2>/dev/null || echo '?')"
}

backup_once() {
  [ -f "$BACKUP" ] && return 0
  {
    printf 'OLD_LANGUAGES=%q\n' "$(as_user defaults read -g AppleLanguages 2>/dev/null | tr -d '\n ()' | tr ',' ' ' | tr -d '"')"
    printf 'OLD_LOCALE=%q\n' "$(as_user defaults read -g AppleLocale 2>/dev/null)"
    printf 'OLD_TZ=%q\n' "$(readlink /etc/localtime | sed 's#.*/zoneinfo/##')"
    printf 'OLD_AUTO_TZ=%q\n' "$(defaults read /Library/Preferences/com.apple.timezone.auto Active 2>/dev/null || echo 1)"
    printf 'LOCALE_USER=%q\n' "$SUDO_USER"
  } > "$BACKUP"
  echo "Старые настройки сохранены: $BACKUP"
}

set_region() { # $1 — код страны, например NL
  local cc
  cc="$(echo "$1" | tr '[:upper:]' '[:lower:]')"
  as_user defaults write -g AppleLanguages -array "en-US"
  as_user defaults write -g AppleLocale "en_US@rg=${cc}zzzz"
  echo "  Язык: English (US), регион: $1"
}

set_tz() { # $1 — пояс, например Europe/Amsterdam
  [ -f "/usr/share/zoneinfo/$1" ] || { echo "  Неизвестный пояс «$1», пропускаю"; return; }
  # Автоопределение выключаем, иначе по геолокации пояс вернётся назад.
  defaults write /Library/Preferences/com.apple.timezone.auto Active -bool false
  systemsetup -settimezone "$1" >/dev/null 2>&1
  echo "  Часовой пояс: $1"
}

apply() { # $1, $2 — страна и пояс (необязательно)
  need_root
  local country="${1:-}" tz="${2:-}" json
  if [ -z "$country" ]; then
    echo "Узнаю страну выхода VPN через ipinfo.io..."
    json="$(curl -s -m 8 https://ipinfo.io/json)" || die "нет ответа от ipinfo.io"
    country="$(plutil -extract country raw -o - - <<< "$json" 2>/dev/null)" || die "не удалось узнать страну"
    tz="$(plutil -extract timezone raw -o - - <<< "$json" 2>/dev/null)"
    echo "Сейчас сайты видят страну $country, пояс $tz."
    echo "Если это не страна VPN — выйди (Ctrl+C), включи VPN и запусти снова."
  fi
  case "$country" in [A-Za-z][A-Za-z]) ;; *) die "страна должна быть двухбуквенным кодом, например NL" ;; esac

  local want_region=0 want_tz=0
  ask_yes_no "Поменять язык на English (US) и регион на $country?" && want_region=1
  [ -n "$tz" ] && ask_yes_no "Поменять часовой пояс на $tz?" && want_tz=1
  [ $want_region -eq 1 ] || [ $want_tz -eq 1 ] || { echo "Ничего не менял."; exit 0; }

  backup_once
  [ $want_region -eq 1 ] && set_region "$country"
  [ $want_tz -eq 1 ] && set_tz "$tz"
  echo
  echo "Готово. Выйди из системы и зайди снова, чтобы язык и регион применились во всех приложениях."
}

restore() {
  need_root restore
  [ -f "$BACKUP" ] || die "нет сохранённых настроек ($BACKUP), возвращать нечего"
  # shellcheck disable=SC1090
  . "$BACKUP"
  echo "Было до изменений: язык ${OLD_LANGUAGES:-?}, регион ${OLD_LOCALE:-?}, пояс ${OLD_TZ:-?}"
  ask_yes_no "Вернуть?" || { echo "Оставил как есть."; exit 0; }
  # shellcheck disable=SC2086
  [ -n "${OLD_LANGUAGES:-}" ] && sudo -u "$LOCALE_USER" defaults write -g AppleLanguages -array $OLD_LANGUAGES
  [ -n "${OLD_LOCALE:-}" ] && sudo -u "$LOCALE_USER" defaults write -g AppleLocale "$OLD_LOCALE"
  [ -n "${OLD_TZ:-}" ] && systemsetup -settimezone "$OLD_TZ" >/dev/null 2>&1
  [ "${OLD_AUTO_TZ:-1}" = "1" ] && defaults write /Library/Preferences/com.apple.timezone.auto Active -bool true
  rm -f "$BACKUP"
  echo "Вернул. Выйди из системы и зайди снова."
}

case "${1:-}" in
  status)          show_status ;;
  restore)         restore ;;
  -h|--help|help)  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' ;;
  *)               apply "${1:-}" "${2:-}" ;;
esac
