#!/bin/bash
# AI kill switch для macOS.
#
# Трафик к AI-сервисам (Claude, ChatGPT, Codex — список в domains.txt) выпускается
# только через VPN-туннель. Если VPN упал, соединения к этим хостам режутся
# фаерволом pf сразу, на уровне пакетов. Остальной интернет работает как обычно.
#
# Работает с любым VPN: проверяется только одно — уходит ли трафик через туннельный
# интерфейс (utun*, ipsec*, ppp*, tun*, tap*, wg*). Названия VPN-клиента нигде нет.
#
# Команды:
#   ai-killswitch status          — что сейчас происходит
#   ai-killswitch test            — проверить, что без VPN к Claude не пробиться
#   ai-killswitch stats [дней]    — сколько раз падал VPN (по умолчанию за 10 дней)
#   sudo ai-killswitch pause [мин] — временно выключить (по умолчанию 15 минут)
#   sudo ai-killswitch resume     — включить обратно
#   sudo ai-killswitch refresh    — заново получить адреса из domains.txt
#   ai-killswitch daemon          — фоновый процесс, его запускает launchd

VERSION="1.0"
ANCHOR="com.apple/ai-killswitch"   # дочерний якорь com.apple/* подхватывается системным pf.conf
ETC_DIR="${AIKS_ETC:-/usr/local/etc/ai-killswitch}"
STATE_DIR="${AIKS_STATE:-/var/db/ai-killswitch}"
LOG="${AIKS_LOG:-/var/log/ai-killswitch.log}"
DOMAINS="$ETC_DIR/domains.txt"
IPS="$STATE_DIR/ips.txt"
IPDB="$STATE_DIR/ips.db"
RULES="$STATE_DIR/rules.conf"
PAUSE_FILE="$STATE_DIR/paused_until"
TUNNEL_RE='^(utun|ipsec|ppp|tun|tap|wg)[0-9]+$'

# Настройки по умолчанию, переопределяются в $ETC_DIR/config
INTERVAL=2            # как часто проверять состояние, секунд
REFRESH_EVERY=300     # как часто переразрешать домены, секунд
KEEP_DAYS=3           # сколько дней помнить адреса, которые перестали резолвиться
NOTIFY=1              # уведомления macOS при падении и возврате VPN
PROBE_HOST="api.anthropic.com"
PROBE_FALLBACK="160.79.104.10"
# shellcheck source=/dev/null
[ -f "$ETC_DIR/config" ] && . "$ETC_DIR/config"

export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

now() { date +%s; }
is_root() { [ "$(id -u)" = 0 ]; }
need_root() { is_root || { echo "Нужен sudo: sudo ai-killswitch $*"; exit 1; }; }

log() {
  printf '%s ts=%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$(now)" "$*" >> "$LOG"
}

notify_user() { # notify_user "Заголовок" "Текст"
  [ "$NOTIFY" = 1 ] || return 0
  local u uid t m
  u=$(stat -f %Su /dev/console 2>/dev/null)
  [ -n "$u" ] && [ "$u" != root ] || return 0
  uid=$(id -u "$u" 2>/dev/null) || return 0
  t=$(printf '%s' "$1" | sed 's/["\\]/\\&/g'); m=$(printf '%s' "$2" | sed 's/["\\]/\\&/g')
  launchctl asuser "$uid" sudo -u "$u" osascript -e "display notification \"$m\" with title \"$t\"" >/dev/null 2>&1 &
}

# ── Сеть ──────────────────────────────────────────────────────────

tunnels() { # все туннельные интерфейсы одной строкой
  ifconfig -l 2>/dev/null | tr ' ' '\n' | grep -E "$TUNNEL_RE" | sort | tr '\n' ' ' | sed 's/ $//'
}

route_iface() { # интерфейс, через который ушёл бы пакет на адрес
  route -n get "$1" 2>/dev/null | awk '/interface:/ { print $2; exit }'
}

probe_ip() {
  local ip
  ip=$(cat "$STATE_DIR/probe_ip" 2>/dev/null)
  printf '%s' "${ip:-$PROBE_FALLBACK}"
}

# vpn — трафик к AI идёт через туннель; direct — мимо туннеля (заблокирован); offline — маршрута нет
route_state() {
  local i
  i=$(route_iface "$(probe_ip)")
  if [ -z "$i" ]; then echo offline
  elif printf '%s' "$i" | grep -Eq "$TUNNEL_RE"; then echo vpn
  else echo direct
  fi
}

net_id() { # физическая сеть: интерфейс, адрес, шлюз
  local i a g
  for i in $(ifconfig -l 2>/dev/null); do
    case "$i" in en*|bridge*) ;; *) continue ;; esac
    a=$(ipconfig getifaddr "$i" 2>/dev/null) || continue
    [ -n "$a" ] || continue
    g=$(ipconfig getoption "$i" router 2>/dev/null)
    printf '%s/%s/%s' "$i" "$a" "${g:-nogw}"
    return
  done
  printf 'none'
}

# ── Адреса ────────────────────────────────────────────────────────

entries() { grep -Ev '^[[:space:]]*(#|$)' "$DOMAINS" 2>/dev/null | awk '{ print $1 }'; }

resolve_all() { # все адреса и подсети из domains.txt
  local e
  for e in $(entries); do
    case "$e" in
      */*|*:*) echo "$e" ;;                                  # подсеть или IPv6
      *[!0-9.]*)                                             # домен
        dig +short +time=2 +tries=1 A "$e" 2>/dev/null
        dig +short +time=2 +tries=1 AAAA "$e" 2>/dev/null ;;
      *) echo "$e" ;;                                        # IPv4
    esac
  done | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$|:' | sort -u
}

refresh_ips() {
  mkdir -p "$STATE_DIR"
  local fresh n p
  fresh=$(resolve_all)
  n=$(now)
  [ -f "$IPDB" ] || : > "$IPDB"
  # Сливаем: свежие адреса получают текущее время, старые живут KEEP_DAYS
  { printf '%s\n' "$fresh" | awk -v n="$n" 'NF { print $1, n }'; cat "$IPDB"; } \
    | awk -v cut=$(( n - KEEP_DAYS * 86400 )) '
        { if (!($1 in t) || $2 > t[$1]) t[$1] = $2 }
        END { for (a in t) if (t[a] >= cut) print a, t[a] }' | sort > "$IPDB.tmp" && mv "$IPDB.tmp" "$IPDB"
  awk '{ print $1 }' "$IPDB" > "$IPS"
  p=$(dig +short +time=2 +tries=1 A "$PROBE_HOST" 2>/dev/null | grep -E '^[0-9.]+$' | head -n1)
  [ -n "$p" ] && printf '%s' "$p" > "$STATE_DIR/probe_ip"
  if is_root && [ -s "$IPS" ]; then
    pfctl -a "$ANCHOR" -t ai_hosts -T replace -f "$IPS" >/dev/null 2>&1
  fi
}

# ── pf ────────────────────────────────────────────────────────────

write_rules() { # write_rules "<туннельные интерфейсы>"
  {
    echo "# Сгенерировано ai-killswitch $VERSION. Не править руками."
    echo "table <ai_hosts> persist file \"$IPS\""
    [ -n "$1" ] && echo "pass out quick on { $1 } to <ai_hosts>"
    echo "block return out quick to <ai_hosts>"
  } > "$RULES"
}

ensure_pf() {
  if ! pfctl -s info 2>/dev/null | grep -q 'Status: Enabled'; then
    pfctl -E 2>&1 | awk '/Token/ { print $3 }' > "$STATE_DIR/token"
    log "PF enabled"
  fi
}

load_rules() {
  local out
  if ! out=$(pfctl -a "$ANCHOR" -f "$RULES" 2>&1); then
    log "ERROR pfctl: $(printf '%s' "$out" | tr '\n' ' ')"
    return 1
  fi
  return 0
}

rules_loaded() { pfctl -a "$ANCHOR" -s rules 2>/dev/null | grep -q 'ai_hosts'; }
flush_rules() { pfctl -a "$ANCHOR" -F all >/dev/null 2>&1; }

paused() {
  local u
  [ -f "$PAUSE_FILE" ] || return 1
  u=$(cat "$PAUSE_FILE" 2>/dev/null)
  [ -n "$u" ] && [ "$u" -gt "$(now)" ]
}

# ── Фоновый процесс ───────────────────────────────────────────────

daemon() {
  need_root daemon
  mkdir -p "$STATE_DIR"; touch "$LOG"; chmod 644 "$LOG"
  log "START v$VERSION"
  refresh_ips
  ensure_pf
  local active=0 prev_t="__none__" prev_s="" prev_net="" since last_refresh last_check n t s ni
  since=$(now); last_refresh=$(now); last_check=0

  while true; do
    n=$(now)
    if paused; then
      if [ "$active" = 1 ]; then
        flush_rules; active=0
        log "PAUSE until=$(cat "$PAUSE_FILE")"
      fi
    else
      if [ -f "$PAUSE_FILE" ]; then rm -f "$PAUSE_FILE"; log "RESUME"; fi
      t=$(tunnels)
      if [ "$active" = 0 ] || [ "$t" != "$prev_t" ]; then
        write_rules "$t"
        if load_rules; then active=1; prev_t="$t"; fi
      fi
      if [ $(( n - last_check )) -ge 10 ]; then
        ensure_pf
        if ! rules_loaded; then log "WARN правила пропали (VPN-клиент перезагрузил pf?), загружаю снова"; load_rules; fi
        last_check=$n
      fi
      if [ $(( n - last_refresh )) -ge "$REFRESH_EVERY" ]; then
        refresh_ips; last_refresh=$n
      fi
    fi

    s=$(route_state)
    if [ "$s" != "$prev_s" ]; then
      if [ -n "$prev_s" ]; then
        log "STATE $prev_s->$s iface=$(route_iface "$(probe_ip)") dur=$(( n - since ))"
        if [ "$prev_s" = vpn ] && [ "$s" = direct ]; then
          notify_user "VPN отвалился" "Claude и ChatGPT заблокированы, пока VPN не вернётся"
        elif [ "$s" = vpn ] && [ "$prev_s" = direct ]; then
          notify_user "VPN вернулся" "AI-сервисы снова доступны (без VPN было $(( n - since )) с)"
        fi
      else
        log "STATE init->$s iface=$(route_iface "$(probe_ip)")"
      fi
      prev_s=$s; since=$n
    fi

    ni=$(net_id)
    if [ "$ni" != "$prev_net" ]; then
      [ -n "$prev_net" ] && log "NET $prev_net->$ni"
      prev_net=$ni
    fi
    sleep "$INTERVAL"
  done
}

# ── Команды для человека ──────────────────────────────────────────

cmd_status() {
  local s i t
  s=$(route_state); i=$(route_iface "$(probe_ip)"); t=$(tunnels)
  echo "Туннели:          ${t:-нет}"
  case "$s" in
    vpn) echo "Трафик к Claude:  через $i (VPN) — работает" ;;
    direct) echo "Трафик к Claude:  через $i, мимо VPN — ЗАБЛОКИРОВАН" ;;
    offline) echo "Трафик к Claude:  нет сети" ;;
  esac
  if pgrep -f "ai-killswitch.sh daemon" >/dev/null 2>&1; then echo "Фоновый процесс:  работает"
  else echo "Фоновый процесс:  НЕ ЗАПУЩЕН (sudo launchctl kickstart -k system/local.ai-killswitch)"; fi
  if paused; then echo "Пауза до:         $(date -r "$(cat "$PAUSE_FILE")" '+%H:%M')"; fi
  if is_root; then
    if pfctl -s info 2>/dev/null | grep -q 'Status: Enabled'; then echo "pf:               включён"; else echo "pf:               ВЫКЛЮЧЕН"; fi
    if rules_loaded; then echo "Правила:          загружены, адресов в списке: $(pfctl -a "$ANCHOR" -t ai_hosts -T show 2>/dev/null | wc -l | tr -d ' ')"
    else echo "Правила:          НЕ загружены"; fi
  else
    echo "(sudo ai-killswitch status покажет ещё состояние фаервола)"
  fi
}

cmd_test() {
  # Пробуем достучаться до Claude напрямую через физический интерфейс, мимо VPN.
  # Если kill switch работает, соединение будет сброшено.
  local phys host="api.anthropic.com"
  phys=$(net_id | cut -d/ -f1)
  if [ "$phys" = none ]; then echo "Нет активной сети"; return 1; fi
  echo "Пробую $host напрямую через $phys, мимо VPN…"
  if curl -sS -o /dev/null -m 8 --interface "$phys" "https://$host" 2>/dev/null; then
    echo "✗ Соединение прошло. Kill switch НЕ работает: проверь sudo ai-killswitch status"
    return 1
  fi
  echo "✓ Соединение не прошло: без VPN Claude недоступен"
  local s; s=$(route_state)
  if [ "$s" = vpn ]; then
    echo "Пробую $host обычным путём, через VPN…"
    if curl -sS -o /dev/null -m 8 "https://$host" 2>/dev/null; then echo "✓ Через VPN работает"
    else echo "✗ Через VPN тоже не открывается: проблема в самом VPN или сети"; fi
  else
    echo "Сейчас VPN не держит трафик к Claude, поэтому вторую проверку пропускаю"
  fi
}

cmd_stats() { # cmd_stats [дней]
  local days="${1:-10}"
  [ -r "$LOG" ] || { echo "Нет лога $LOG"; return 1; }
  awk -v since=$(( $(now) - days * 86400 )) -v days="$days" '
    { ts = 0; for (i = 1; i <= NF; i++) if ($i ~ /^ts=/) ts = substr($i, 4) + 0 }
    ts < since { next }
    { if (!first) first = ts; last = ts }
    $3 == "STATE" {
      split($4, a, "->")
      if (a[1] == "vpn" && a[2] != "vpn") { drops++; down = ts }
      if (a[2] == "vpn" && down) {
        d = ts - down; n++; total += d; down = 0
        if (d <= 60) blips++
        if (d > max) max = d
        if (min == "" || d < min) min = d
      }
    }
    $3 == "NET" { nets++ }
    $3 == "PAUSE" && $4 == "manual" { pauses++ }
    END {
      if (!first) { print "За " days " дн. записей нет"; exit }
      printf "За %d дн. (первая запись в этом окне: @%d):\n", days, first
      printf "  Падений VPN:              %d\n", drops
      if (n) {
        printf "  из них короткие (до 1 мин): %d\n", blips
        printf "  Без VPN:                  от %d с до %d с, всего %d с\n", min, max, total
      }
      if (down) printf "  Сейчас VPN не работает\n"
      printf "  Смен сети:                %d\n", nets
      if (pauses) printf "  Ручных пауз kill switch:  %d\n", pauses
    }' "$LOG" | while IFS= read -r line; do
      case "$line" in
        *@[0-9]*) e=${line##*@}; e=${e%%)*}; printf '%s\n' "${line%%@*}$(date -r "$e" '+%d.%m %H:%M' 2>/dev/null || date -d "@$e" '+%d.%m %H:%M'))" ;;
        *) printf '%s\n' "$line" ;;
      esac
    done
}

cmd_pause() {
  need_root pause
  local m="${1:-15}"
  case "$m" in *[!0-9]*|"") echo "Минуты числом: sudo ai-killswitch pause 15"; exit 1 ;; esac
  mkdir -p "$STATE_DIR"
  echo $(( $(now) + m * 60 )) > "$PAUSE_FILE"
  flush_rules
  log "PAUSE manual minutes=$m"
  echo "Kill switch выключен на $m мин. Включить раньше: sudo ai-killswitch resume"
}

cmd_resume() {
  need_root resume
  rm -f "$PAUSE_FILE"
  log "RESUME manual"
  write_rules "$(tunnels)"; load_rules && echo "Kill switch снова включён"
}

case "${1:-status}" in
  daemon) daemon ;;
  status) cmd_status ;;
  test) cmd_test ;;
  stats) cmd_stats "$2" ;;
  pause) cmd_pause "$2" ;;
  resume) cmd_resume ;;
  refresh) need_root refresh; refresh_ips; echo "Адресов в списке: $(wc -l < "$IPS" | tr -d ' ')" ;;
  version) echo "$VERSION" ;;
  *) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
