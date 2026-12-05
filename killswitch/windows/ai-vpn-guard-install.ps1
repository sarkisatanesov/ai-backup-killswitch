<#
=============================================================================
 AI VPN Guard для Windows — установка

 Что делает:
   1. Claude, ChatGPT и Codex (приложения, CLI и сайты claude.ai / chatgpt.com)
      работают ТОЛЬКО через VPN. Без VPN — «нет соединения».
      Остальной интернет без VPN работает как обычно.
      Подходит любой VPN, который создаёт в системе сетевой адаптер-туннель:
      WireGuard, AmneziaVPN, OpenVPN, Outline, встроенные IKEv2/L2TP/PPTP,
      коммерческие VPN-приложения в режиме TUN. Режим «только прокси» не считается VPN.
   2. По желанию (спросит при установке):
      - язык English (US) первым в списке языков и регион страны выхода VPN;
      - часовой пояс страны выхода VPN.
      Так сайты не видят расхождения «IP из одной страны, время и язык из другой».

 Как устроено (ничего не скачивается, всё в этом файле):
   - задача планировщика «AI VPN Guard» запускается при старте Windows от SYSTEM
     и выполняет копию этого файла (C:\ProgramData\AIVpnGuard\ai-vpn-guard.ps1)
     с командой «daemon»;
   - раз в 2 секунды она смотрит, через какой адаптер Windows отправляет трафик
     к серверам AI. Если через VPN-адаптер или VPN-подключение — VPN включён;
   - правило брандмауэра Windows «AI VPN Guard» блокирует адреса Anthropic и OpenAI
     на всех сетевых адаптерах, кроме этого туннеля. Если туннель упал, Wi-Fi
     и кабель уже в правиле — блок срабатывает сразу;
   - пока VPN выключен, имена AI-сервисов в файле hosts указывают на 0.0.0.0 —
     на случай, если DNS выдаст новый адрес Cloudflare, которого ещё нет в списке.

 Запуск — PowerShell от имени администратора, в папке с этим файлом:
   powershell -ExecutionPolicy Bypass -File .\ai-vpn-guard-install.ps1          установить
   powershell -ExecutionPolicy Bypass -File .\ai-vpn-guard-install.ps1 status   проверить
   powershell -ExecutionPolicy Bypass -File .\ai-vpn-guard-install.ps1 test     живой тест (попросит выключить и включить VPN)
   powershell -ExecutionPolicy Bypass -File .\ai-vpn-guard-uninstall.ps1        удалить

 Журнал: C:\ProgramData\AIVpnGuard\ai-vpn-guard.log
=============================================================================
#>
param([string]$Command = "install")

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

$Dir          = "$env:ProgramData\AIVpnGuard"
$Bin          = Join-Path $Dir "ai-vpn-guard.ps1"
$ConfFile     = Join-Path $Dir "config.json"
$KnownFile    = Join-Path $Dir "known.txt"
$LocaleBackup = Join-Path $Dir "locale-backup.json"
$LogFile      = Join-Path $Dir "ai-vpn-guard.log"
$TaskName     = "AI VPN Guard"
$RuleName     = "AI VPN Guard"
$HostsFile    = "$env:SystemRoot\System32\drivers\etc\hosts"
$MarkBegin    = "# >>> ai-vpn-guard: AI blocked without VPN"
$MarkEnd      = "# <<< ai-vpn-guard"
$CheckEvery   = 2      # секунд между проверками VPN
$ResolveEvery = 300    # проверок между обновлениями адресов (~10 минут)

# Собственные сети Anthropic (claude.ai, api.anthropic.com).
$StaticNets = @("160.79.104.0/21", "2607:6bc0::/48")

# По маршруту к этому адресу (claude.ai) служба понимает, включён ли VPN.
$ProbeIp = "160.79.104.10"

# Описания сетевых адаптеров, которые создают VPN-программы.
$VpnAdapterPattern = "WireGuard|Wintun|Amnezia|TAP-Windows|OpenVPN|TAP-|TUN|VPN|Outline|NordLynx|Proton|Mullvad|" +
  "Windscribe|Surfshark|ExpressVPN|Hotspot Shield|Tailscale|ZeroTier|Fortinet|AnyConnect|GlobalProtect|PANGP|" +
  "Juniper|Pulse|SonicWall|Check Point|WAN Miniport"


# Имена, которые блокируются без VPN.
$AiHosts = @(
  "claude.ai", "api.anthropic.com", "anthropic.com", "console.anthropic.com",
  "statsig.anthropic.com", "a-api.anthropic.com", "mcp-proxy.anthropic.com",
  "chatgpt.com", "www.chatgpt.com", "chat.openai.com", "ab.chatgpt.com", "ws.chatgpt.com",
  "openai.com", "api.openai.com", "auth.openai.com", "auth0.openai.com",
  "platform.openai.com", "android.chat.openai.com", "ios.chat.openai.com"
)

# OpenAI работает через Cloudflare: разные DNS отдают разные адреса, поэтому
# спрашиваем несколько. Пустая строка — системный DNS.
$Resolvers = @("", "1.1.1.1", "8.8.8.8", "77.88.8.8", "9.9.9.9")

# Часовые пояса: в Windows свои названия, а сервис IP отдаёт стандартные (IANA).
$TimeZoneMap = @{
  "Europe/Amsterdam" = "W. Europe Standard Time"; "Europe/Berlin" = "W. Europe Standard Time"
  "Europe/Rome" = "W. Europe Standard Time"; "Europe/Stockholm" = "W. Europe Standard Time"
  "Europe/Vienna" = "W. Europe Standard Time"; "Europe/Zurich" = "W. Europe Standard Time"
  "Europe/Oslo" = "W. Europe Standard Time"; "Europe/Luxembourg" = "W. Europe Standard Time"
  "Europe/Paris" = "Romance Standard Time"; "Europe/Brussels" = "Romance Standard Time"
  "Europe/Madrid" = "Romance Standard Time"; "Europe/Copenhagen" = "Romance Standard Time"
  "Europe/Prague" = "Central Europe Standard Time"; "Europe/Budapest" = "Central Europe Standard Time"
  "Europe/Belgrade" = "Central Europe Standard Time"; "Europe/Bratislava" = "Central Europe Standard Time"
  "Europe/Warsaw" = "Central European Standard Time"; "Europe/Zagreb" = "Central European Standard Time"
  "Europe/London" = "GMT Standard Time"; "Europe/Dublin" = "GMT Standard Time"; "Europe/Lisbon" = "GMT Standard Time"
  "Europe/Helsinki" = "FLE Standard Time"; "Europe/Kyiv" = "FLE Standard Time"; "Europe/Kiev" = "FLE Standard Time"
  "Europe/Riga" = "FLE Standard Time"; "Europe/Tallinn" = "FLE Standard Time"; "Europe/Vilnius" = "FLE Standard Time"
  "Europe/Sofia" = "FLE Standard Time"; "Europe/Athens" = "GTB Standard Time"; "Europe/Bucharest" = "GTB Standard Time"
  "Europe/Istanbul" = "Turkey Standard Time"; "Europe/Moscow" = "Russian Standard Time"
  "Asia/Tbilisi" = "Georgian Standard Time"; "Asia/Yerevan" = "Caucasus Standard Time"
  "Asia/Dubai" = "Arabian Standard Time"; "Asia/Jerusalem" = "Israel Standard Time"
  "Asia/Kolkata" = "India Standard Time"; "Asia/Singapore" = "Singapore Standard Time"
  "Asia/Hong_Kong" = "China Standard Time"; "Asia/Tokyo" = "Tokyo Standard Time"; "Asia/Seoul" = "Korea Standard Time"
  "America/New_York" = "Eastern Standard Time"; "America/Toronto" = "Eastern Standard Time"
  "America/Chicago" = "Central Standard Time"; "America/Denver" = "Mountain Standard Time"
  "America/Phoenix" = "US Mountain Standard Time"; "America/Los_Angeles" = "Pacific Standard Time"
  "America/Vancouver" = "Pacific Standard Time"; "America/Sao_Paulo" = "E. South America Standard Time"
  "Australia/Sydney" = "AUS Eastern Standard Time"; "Atlantic/Reykjavik" = "Greenwich Standard Time"; "UTC" = "UTC"
}

function Write-Log([string]$Message) {
  "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message" | Add-Content -Path $LogFile -Encoding UTF8
}

function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Ask-YesNo([string]$Question) {
  $answer = Read-Host "$Question [y/N]"
  return $answer -match '^(y|yes|д|да)$'
}


# --- VPN ----------------------------------------------------------------------

# Печатает имя VPN-адаптера или VPN-подключения, если трафик к AI идёт через VPN.
# Смотрим на систему, а не на конкретное приложение: так подходит любой VPN-клиент.
function Get-VpnInterface {
  $route = Find-NetRoute -RemoteIPAddress $ProbeIp -ErrorAction SilentlyContinue |
    Where-Object { $_.InterfaceAlias } | Select-Object -First 1
  if (-not $route) { return "" }
  $alias = $route.InterfaceAlias
  # Встроенные VPN Windows (IKEv2, L2TP, PPTP) — это подключения, а не адаптеры.
  $rasNames = @(Get-VpnConnection -ErrorAction SilentlyContinue) + @(Get-VpnConnection -AllUserConnection -ErrorAction SilentlyContinue) |
    ForEach-Object { $_.Name }
  if ($rasNames -contains $alias) { return $alias }
  $adapter = Get-NetAdapter -Name $alias -IncludeHidden -ErrorAction SilentlyContinue
  if ($adapter -and $adapter.InterfaceDescription -match $VpnAdapterPattern) { return $alias }
  return ""
}

# --- Адреса AI-сервисов -------------------------------------------------------

function Resolve-AiHosts {
  $found = @()
  foreach ($h in $AiHosts) {
    foreach ($r in $Resolvers) {
      foreach ($type in "A", "AAAA") {
        $params = @{ Name = $h; Type = $type; DnsOnly = $true; QuickTimeout = $true; ErrorAction = "Stop" }
        if ($r) { $params.Server = $r }
        try {
          $found += Resolve-DnsName @params | Where-Object { $_.Type -eq $type } | ForEach-Object { $_.IPAddress }
        } catch { }
      }
    }
  }
  $found | Where-Object { $_ -and $_ -ne "0.0.0.0" -and $_ -ne "::" } | Sort-Object -Unique
}

# Все известные адреса AI только копятся (у приложений могут быть закэшированы старые)
# и хранятся на диске, чтобы пережить перезагрузку.
function Get-KnownAddresses {
  $known = @($StaticNets)
  if (Test-Path $KnownFile) { $known += Get-Content $KnownFile }
  $known | Where-Object { $_ } | Sort-Object -Unique
}

# Запускается отдельным процессом: опрос DNS долгий (~20 с) и не должен задерживать проверку VPN.
function Update-KnownAddresses {
  $all = @(Get-KnownAddresses) + @(Resolve-AiHosts) | Sort-Object -Unique
  $tmp = "$KnownFile.tmp"
  Set-Content -Path $tmp -Value $all -Encoding ASCII
  Move-Item -Path $tmp -Destination $KnownFile -Force
  # Правило обновляется на месте, без момента, когда его нет.
  Set-NetFirewallRule -DisplayName $RuleName -RemoteAddress $all -ErrorAction SilentlyContinue
}

function Start-Refresh {
  Start-Process -FilePath "powershell.exe" -WindowStyle Hidden `
    -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Bin`" refresh"
}

# --- Брандмауэр ---------------------------------------------------------------

# Новое правило создаётся раньше, чем удаляется старое, — без окна, когда защиты нет.
function Update-FirewallRule([string]$VpnAlias) {
  $params = @{
    Name = "AIVpnGuard-$([DateTime]::UtcNow.Ticks)"; DisplayName = $RuleName
    Direction = "Outbound"; Action = "Block"; Profile = "Any"
    RemoteAddress = @(Get-KnownAddresses)
    Description = "AI VPN Guard: Anthropic и OpenAI только через VPN"
  }
  if ($VpnAlias) {
    $others = @(Get-NetAdapter -IncludeHidden | Where-Object { $_.Name -ne $VpnAlias } | ForEach-Object { $_.Name })
    if ($others.Count -gt 0) { $params.InterfaceAlias = $others }
  }
  $new = New-NetFirewallRule @params
  Get-NetFirewallRule -DisplayName $RuleName | Where-Object { $_.Name -ne $new.Name } | Remove-NetFirewallRule
}

# --- Файл hosts ---------------------------------------------------------------

function Set-HostsBlock([bool]$On) {
  $lines = @(Get-Content $HostsFile -Encoding Default)
  $keep = @(); $skip = $false
  foreach ($l in $lines) {
    if ($l -eq $MarkBegin) { $skip = $true; continue }
    if ($l -eq $MarkEnd) { $skip = $false; continue }
    if (-not $skip) { $keep += $l }
  }
  if ($On) {
    $keep += $MarkBegin
    foreach ($h in $AiHosts) { $keep += "0.0.0.0 $h"; $keep += ":: $h" }
    $keep += $MarkEnd
  }
  Set-Content -Path $HostsFile -Value $keep -Encoding Default
  Clear-DnsClientCache
}

# --- Служба (запускается планировщиком) ---------------------------------------

function Start-Daemon {
  $state = "__none__"; $wasUp = $null; $tick = 0
  Update-FirewallRule ""
  Set-HostsBlock $true
  Write-Log "старт: трафик к AI закрыт до проверки VPN"
  Start-Refresh

  while ($true) {
    try {
      $vpn = Get-VpnInterface
      $up = [bool]$vpn
      $adapters = (Get-NetAdapter -IncludeHidden | ForEach-Object { $_.Name } | Sort-Object) -join ","
      $newState = "$vpn|$adapters"
      if ($newState -ne $state) {
        # Список адаптеров тоже следим: новый адаптер (например, USB-модем) должен попасть в правило.
        Update-FirewallRule $vpn
        if ($up -ne $wasUp) {
          if ($up) {
            Set-HostsBlock $false
            Write-Log "VPN включён ($vpn): AI только через туннель"
          } else {
            Set-HostsBlock $true
            Write-Log "VPN не обнаружен: AI заблокирован"
            Start-Refresh
          }
          $wasUp = $up
        }
        $state = $newState
      }
      $tick++
      if ($tick % $ResolveEvery -eq 0) { Start-Refresh }
    } catch {
      Write-Log "ошибка: $($_.Exception.Message)"
    }
    Start-Sleep -Seconds $CheckEvery
  }
}

# --- Язык, регион, часовой пояс ----------------------------------------------

function Get-VpnExitInfo {
  $info = Invoke-RestMethod -Uri "https://ipinfo.io/json" -TimeoutSec 8
  [pscustomobject]@{ Country = $info.country; TimeZone = $info.timezone }
}

function Save-LocaleBackup {
  if (Test-Path $LocaleBackup) { return }
  $auto = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\tzautoupdate" -ErrorAction SilentlyContinue).Start
  [pscustomobject]@{
    Languages    = @(Get-WinUserLanguageList | ForEach-Object { $_.LanguageTag })
    Culture      = (Get-Culture).Name
    HomeGeoId    = (Get-WinHomeLocation).GeoId
    TimeZone     = (Get-TimeZone).Id
    AutoTzStart  = $auto
  } | ConvertTo-Json | Set-Content -Path $LocaleBackup -Encoding UTF8
}

# English (US) ставится первым; остальные языки остаются, чтобы не пропали раскладки клавиатуры.
function Set-LanguageRegion([string]$Country) {
  $list = Get-WinUserLanguageList
  $en = $list | Where-Object { $_.LanguageTag -eq "en-US" }
  if ($en) { [void]$list.Remove($en); $list.Insert(0, $en) } else { $list.Insert(0, "en-US") }
  Set-WinUserLanguageList $list -Force
  $culture = "en-$Country"
  $exists = [Globalization.CultureInfo]::GetCultures([Globalization.CultureTypes]::SpecificCultures) |
    Where-Object { $_.Name -eq $culture }
  if (-not $exists) { $culture = "en-US" }
  Set-Culture $culture
  Set-WinHomeLocation -GeoId ([Globalization.RegionInfo]::new($Country)).GeoId
  Write-Host "  Язык: English (US) первым, формат: $culture, регион: $Country"
}

function Set-VpnTimeZone([string]$IanaZone) {
  $winZone = $TimeZoneMap[$IanaZone]
  if (-not $winZone) {
    Write-Host "  Пояс $IanaZone нет в списке скрипта — поставьте вручную: Параметры → Время и язык."
    return
  }
  # Автоопределение выключаем, иначе Windows вернёт пояс по геолокации.
  Set-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\tzautoupdate" -Name Start -Value 4 -ErrorAction SilentlyContinue
  Set-TimeZone -Id $winZone
  Write-Host "  Часовой пояс: $winZone ($IanaZone)"
}

# --- Установка ----------------------------------------------------------------

function Install-All {
  if (-not (Test-Admin)) { throw "Запустите PowerShell от имени администратора." }
  Write-Host "== AI VPN Guard: установка"
  $vpn = Get-VpnInterface
  if ($vpn) { Write-Host "Сейчас VPN включён ($vpn)." } else { Write-Host "Сейчас VPN не обнаружен." }

  New-Item -ItemType Directory -Path $Dir -Force | Out-Null
  # Папку может менять только администратор и SYSTEM: служба запускает отсюда скрипт.
  icacls $Dir /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-32-545:(OI)(CI)RX" | Out-Null

  $wantLang = Ask-YesNo "Поменять язык на English (US) и регион — на страну выхода VPN?"
  $wantTz = Ask-YesNo "Поменять часовой пояс — на пояс страны выхода VPN?"
  if ($wantLang -or $wantTz) {
    if (-not $vpn) {
      Write-Host "VPN сейчас не включён — не могу узнать страну выхода."
      Write-Host "Язык и пояс пропускаю. Подключите VPN и запустите установку ещё раз."
    } else {
      try {
        $exit = Get-VpnExitInfo
        Write-Host "Выход VPN: страна $($exit.Country), пояс $($exit.TimeZone)"
        Save-LocaleBackup
        if ($wantLang) { Set-LanguageRegion $exit.Country }
        if ($wantTz) { Set-VpnTimeZone $exit.TimeZone }
      } catch {
        Write-Host "Не удалось узнать страну выхода VPN — язык и пояс пропускаю."
      }
    }
  }

  Write-Host "Устанавливаю службу..."
  Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false
  Copy-Item -Path $PSCommandPath -Destination $Bin -Force
  [pscustomobject]@{ InstalledAt = (Get-Date).ToString("s") } | ConvertTo-Json | Set-Content -Path $ConfFile -Encoding UTF8

  $action = New-ScheduledTaskAction -Execute "powershell.exe" `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Bin`" daemon"
  $trigger = New-ScheduledTaskTrigger -AtStartup
  $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
  $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 `
    -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable
  Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal `
    -Settings $settings -Force | Out-Null
  Start-ScheduledTask -TaskName $TaskName

  Start-Sleep -Seconds 6
  Write-Host ""
  Show-Status
  Write-Host ""
  if ($wantLang -or $wantTz) { Write-Host "Чтобы язык и пояс применились во всех приложениях — выйдите из системы и зайдите снова." }
  Write-Host "Языки сайтов в браузерах (Chrome, Edge, Яндекс и др.) меняются в настройках самого браузера."
}

# --- Проверка -----------------------------------------------------------------

function Test-Url([string]$Url) {
  try {
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 8 -MaximumRedirection 0 -ErrorAction Stop
    Write-Host "    ${Url}: открывается (HTTP $($r.StatusCode))"
  } catch {
    if ($_.Exception.Response) {
      Write-Host "    ${Url}: открывается (HTTP $([int]$_.Exception.Response.StatusCode))"
    } else {
      Write-Host "    ${Url}: НЕТ СОЕДИНЕНИЯ"
    }
  }
}

function Show-AiProbes {
  Write-Host "AI-сервисы:"
  Test-Url "https://claude.ai"; Test-Url "https://chatgpt.com"; Test-Url "https://api.openai.com"
  Write-Host "Обычный интернет:"; Test-Url "https://www.microsoft.com"
}

function Show-Status {
  if (-not (Test-Path $ConfFile)) { Write-Host "AI VPN Guard не установлен."; return }
  $vpn = Get-VpnInterface
  Write-Host "VPN: $(if ($vpn) { "включён ($vpn)" } else { 'не обнаружен' })"
  $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
  Write-Host "Служба: $(if ($task -and $task.State -eq 'Running') { 'работает' } else { 'НЕ РАБОТАЕТ' })"
  Write-Host "Журнал:"; Get-Content $LogFile -Tail 3 -Encoding UTF8 -ErrorAction SilentlyContinue | ForEach-Object { "    $_" }
  Show-AiProbes
  Write-Host "Что видят сайты:"
  try { Write-Host "    IP: страна $((Invoke-RestMethod -Uri 'https://ipinfo.io/json' -TimeoutSec 6).country)" } catch { Write-Host "    IP: ?" }
  Write-Host "    Пояс: $((Get-TimeZone).Id), формат: $((Get-Culture).Name), языки: $((Get-WinUserLanguageList | ForEach-Object { $_.LanguageTag }) -join ', ')"
}

# Просит выключить и включить VPN и проверяет доступ в обоих состояниях.
# VPN выключаете вы сами: скрипт не знает, каким приложением он управляется.
function Start-LiveTest {
  if (-not (Test-Path $ConfFile)) { throw "AI VPN Guard не установлен." }
  Write-Host "Пока VPN выключен, приложения Claude и ChatGPT будут без связи — это нормально."
  Write-Host ""; Write-Host "== Шаг 1. VPN включён"
  Write-Host "VPN: $(Get-VpnInterface)"; Show-AiProbes
  Read-Host "Выключите VPN в своём VPN-приложении и нажмите Enter" | Out-Null
  Start-Sleep -Seconds 4
  Write-Host "== Шаг 2. VPN выключен"
  Write-Host "  (claude.ai, chatgpt.com и api.openai.com должны быть «НЕТ СОЕДИНЕНИЯ», microsoft.com — открываться)"
  Show-AiProbes
  Read-Host "Включите VPN обратно и нажмите Enter" | Out-Null
  Start-Sleep -Seconds 4
  Write-Host "== Шаг 3. VPN снова включён"
  Write-Host "VPN: $(Get-VpnInterface)"; Show-AiProbes
}

switch ($Command) {
  "install" { Install-All }
  "status"  { Show-Status }
  "test"    { Start-LiveTest }
  "daemon"  { Start-Daemon }
  "refresh" { Update-KnownAddresses }
  default   { Write-Host "Команды: install (по умолчанию), status, test. Удаление: ai-vpn-guard-uninstall.ps1" }
}
