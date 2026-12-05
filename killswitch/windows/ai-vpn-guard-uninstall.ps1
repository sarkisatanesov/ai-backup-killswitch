<#
=============================================================================
 AI VPN Guard для Windows — отключение и удаление

 Что делает:
   1. Останавливает и удаляет задачу «AI VPN Guard», правило брандмауэра
      и блок AI-сервисов из файла hosts. После этого Claude и ChatGPT
      работают и без VPN.
   2. Если при установке меняли язык, регион или часовой пояс — спросит,
      вернуть ли их как было до установки.

 Запуск — PowerShell от имени администратора, в папке с этим файлом:
   powershell -ExecutionPolicy Bypass -File .\ai-vpn-guard-uninstall.ps1
=============================================================================
#>
$ErrorActionPreference = "Stop"

$Dir          = "$env:ProgramData\AIVpnGuard"
$LocaleBackup = Join-Path $Dir "locale-backup.json"
$TaskName     = "AI VPN Guard"
$RuleName     = "AI VPN Guard"
$HostsFile    = "$env:SystemRoot\System32\drivers\etc\hosts"
$MarkBegin    = "# >>> ai-vpn-guard: AI blocked without VPN"
$MarkEnd      = "# <<< ai-vpn-guard"

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw "Запустите PowerShell от имени администратора."
}

Write-Host "== AI VPN Guard: удаление"

# Задача и её процесс PowerShell.
Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue | ForEach-Object {
  Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
  Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
}
Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
  Where-Object { $_.CommandLine -like "*AIVpnGuard*ai-vpn-guard.ps1*" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

Get-NetFirewallRule -DisplayName $RuleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
Write-Host "Служба и правило брандмауэра удалены."

# Блок в hosts, если служба оставила его включённым.
$keep = @(); $skip = $false
foreach ($l in @(Get-Content $HostsFile -Encoding Default)) {
  if ($l -eq $MarkBegin) { $skip = $true; continue }
  if ($l -eq $MarkEnd) { $skip = $false; continue }
  if (-not $skip) { $keep += $l }
}
Set-Content -Path $HostsFile -Value $keep -Encoding Default
Clear-DnsClientCache
Write-Host "Блок AI-сервисов в hosts снят."

if (Test-Path $LocaleBackup) {
  $old = Get-Content $LocaleBackup -Raw -Encoding UTF8 | ConvertFrom-Json
  Write-Host ""
  Write-Host "При установке меняли язык и/или часовой пояс. До установки было:"
  Write-Host "  языки: $($old.Languages -join ', '), формат: $($old.Culture), пояс: $($old.TimeZone)"
  $answer = Read-Host "Вернуть как было? [y/N]"
  if ($answer -match '^(y|yes|д|да)$') {
    # Порядок языков восстанавливается из тех, что сейчас в системе, — раскладки не пропадают.
    $current = Get-WinUserLanguageList
    $restored = New-WinUserLanguageList $old.Languages[0]
    $restored.Clear()
    foreach ($tag in $old.Languages) {
      $match = $current | Where-Object { $_.LanguageTag -eq $tag }
      if ($match) { $restored.Add($match) } else { $restored.Add($tag) }
    }
    Set-WinUserLanguageList $restored -Force
    if ($old.Culture) { Set-Culture $old.Culture }
    if ($old.HomeGeoId) { Set-WinHomeLocation -GeoId $old.HomeGeoId }
    if ($old.TimeZone) { Set-TimeZone -Id $old.TimeZone }
    if ($null -ne $old.AutoTzStart) {
      Set-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\tzautoupdate" -Name Start -Value $old.AutoTzStart
    }
    Write-Host "Вернул. Выйдите из системы и зайдите снова, чтобы язык применился во всех приложениях."
  } else {
    Write-Host "Язык и пояс оставил как есть."
    Write-Host "Папку $Dir не удаляю: там резервная копия настроек языка."
    return
  }
}

Remove-Item -Path $Dir -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ""
Write-Host "Готово."
