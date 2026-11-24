#!/bin/bash
# Проверка утечек при работе через VPN (macOS). sudo не нужен.
#   bash leakcheck/leak-check.sh
#
# Что проверяет:
#   1. Внешний IP: какой адрес и страну видит интернет.
#   2. Маршрут к Claude: идёт ли трафик через VPN-туннель.
#   3. Какой IP видит ChatGPT (через Cloudflare trace на chatgpt.com).
#   4. IPv6: не уходит ли трафик по IPv6 мимо VPN — частая утечка.
#   5. DNS: какие DNS-серверы на самом деле получают твои запросы.
#   6. Kill switch: установлен ли и работает ли.
# Что проверить в браузере руками: WebRTC — https://browserleaks.com/webrtc

TUNNEL_RE='^(utun|ipsec|ppp|tun|tap|wg)[0-9]+$'
CLAUDE_IP="160.79.104.10"
CLAUDE_IP6="2607:6bc0::10"
WARN=0; FAIL=0

ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; WARN=$((WARN + 1)); }
bad()  { printf '  \033[31m✗\033[0m %s\n' "$*"; FAIL=$((FAIL + 1)); }
hdr()  { printf '\n\033[1m%s\033[0m\n' "$*"; }

json_get() { # json_get <ключ> — из pretty-printed JSON на stdin
  sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" | head -n1
}
iface_for() { route -n get "$@" 2>/dev/null | awk '/interface:/ { print $2; exit }'; }
is_tunnel() { printf '%s' "$1" | grep -Eq "$TUNNEL_RE"; }

hdr "1. Внешний IP"
INFO=$(curl -s -m 8 https://ipinfo.io/json)
if [ -n "$INFO" ]; then
  IP=$(printf '%s' "$INFO" | json_get ip)
  CC=$(printf '%s' "$INFO" | json_get country)
  CITY=$(printf '%s' "$INFO" | json_get city)
  ORG=$(printf '%s' "$INFO" | json_get org)
  ok "$IP — $CC, $CITY ($ORG)"
else
  bad "не удалось узнать внешний IP (нет сети?)"
fi

hdr "2. Маршрут к Claude"
I4=$(iface_for "$CLAUDE_IP")
if [ -z "$I4" ]; then bad "маршрута нет"
elif is_tunnel "$I4"; then ok "IPv4: через $I4 (VPN)"
else bad "IPv4: через $I4 — мимо VPN. Claude увидит твой настоящий IP"
fi

hdr "3. Какой IP видит ChatGPT"
TRACE=$(curl -s -m 8 https://chatgpt.com/cdn-cgi/trace)
if [ -n "$TRACE" ]; then
  TIP=$(printf '%s\n' "$TRACE" | sed -n 's/^ip=//p'); TLOC=$(printf '%s\n' "$TRACE" | sed -n 's/^loc=//p')
  ok "$TIP — $TLOC"
  if [ -n "$IP" ] && [ "$TIP" != "$IP" ]; then
    warn "отличается от общего внешнего IP ($IP): похоже на раздельное туннелирование. Это нормально, если так и задумано"
  fi
else
  warn "chatgpt.com не ответил (если стоит kill switch и VPN выключен — так и должно быть)"
fi

hdr "4. IPv6"
IP6=$(curl -6 -s -m 6 https://api64.ipify.org 2>/dev/null)
if [ -z "$IP6" ]; then
  ok "IPv6 наружу не работает — утечки по IPv6 нет"
else
  I6=$(iface_for -inet6 "$CLAUDE_IP6")
  CC6=$(curl -s -m 6 "https://ipinfo.io/$IP6/json" | json_get country)
  if [ -n "$I6" ] && ! is_tunnel "$I6"; then
    bad "IPv6 $IP6 ($CC6) идёт через $I6 — мимо VPN. Выключи IPv6 или включи его поддержку в VPN:"
    printf '      networksetup -setv6off Wi-Fi\n'
  else
    ok "IPv6 $IP6 ($CC6), трафик к Claude по IPv6 идёт через ${I6:-туннель}"
  fi
fi

hdr "5. DNS"
NS=$(scutil --dns 2>/dev/null | awk '/nameserver\[[0-9]+\]/ { print $3 }' | sort -u)
for n in $NS; do
  i=$(iface_for "$n")
  if is_tunnel "$i"; then ok "$n — через $i (VPN)"
  else
    case "$n" in
      127.*|::1|fe80*) ok "$n — локальный резолвер (обычно его ставит сам VPN-клиент)" ;;
      *) warn "$n — через ${i:-?}, мимо VPN. Запросы могут видеть провайдер или роутер" ;;
    esac
  fi
done
# Внешняя проверка: какие DNS-серверы реально приходят к авторитетному серверу.
# Используется открытый сервис bash.ws (как в известном dnsleaktest.sh).
ID=$(curl -s -m 6 https://bash.ws/id)
if [ -n "$ID" ] && [ "${#ID}" -lt 64 ]; then
  for k in 1 2 3 4 5 6 7 8 9 10; do ping -c 1 -t 1 "$k.$ID.bash.ws" >/dev/null 2>&1 & done
  wait
  RES=$(curl -s -m 8 "https://bash.ws/dnsleak/test/$ID?txt=2")
  # Формат строк: ip|?|страна|ASN|тип|город|регион
  SERVERS=$(printf '%s\n' "$RES" | awk -F'|' '$5 == "dns" { printf "%s (%s, %s); ", $1, $3, $4 }')
  if [ -n "$SERVERS" ]; then
    echo "  Твои DNS-запросы фактически приходят с: $SERVERS"
    echo "  Если среди них есть твой провайдер или страна не та, что у VPN, — DNS течёт."
  else
    warn "внешняя проверка DNS не дала ответа, проверь в браузере: https://browserleaks.com/dns"
  fi
else
  warn "сервис проверки DNS недоступен, проверь в браузере: https://browserleaks.com/dns"
fi

hdr "6. Kill switch"
if command -v ai-killswitch >/dev/null 2>&1; then
  ai-killswitch status | sed 's/^/  /'
else
  warn "не установлен: sudo bash killswitch/install.sh"
fi

hdr "В браузере проверь руками"
echo "  WebRTC: https://browserleaks.com/webrtc — в строке Public IP не должно быть твоего настоящего адреса"

echo
if [ "$FAIL" -gt 0 ]; then printf '\033[31mНайдены утечки: %d. Предупреждений: %d\033[0m\n' "$FAIL" "$WARN"; exit 1
elif [ "$WARN" -gt 0 ]; then printf '\033[33mУтечек нет, предупреждений: %d\033[0m\n' "$WARN"
else printf '\033[32mУтечек не найдено\033[0m\n'; fi
