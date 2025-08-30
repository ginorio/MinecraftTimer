#requires -version 5.1
# cf-widget-watcher.ps1 — apre/chiude il widget solo con il gioco + SNOOZE
# In più: AUTO-SNOOZE se il widget viene chiuso mentre il gioco è attivo.

Add-Type -AssemblyName System.Core | Out-Null

# Single-instance
$mutex = New-Object System.Threading.Mutex($false,"Global\CF_Widget_Watcher")
if (-not $mutex.WaitOne(0,$false)) { exit }

$store       = "C:\ProgramData\AppUsageLimiter"
$widgetPath  = Join-Path $store "cf-desktop-timer-wpf.ps1"
$snoozeFile  = Join-Path $store "widget-snooze.json"

# SOLO gioco (niente CurseForge/Overwolf)
$targetsExe  = @('javaw.exe','Minecraft.Windows.exe','Minecraft.exe')
$targetNames = $targetsExe | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }

$script:widgetPID = $null
$script:widgetWasRunning = $false

function TargetsRunning {
  $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object { $targetNames -contains $_.ProcessName }
  return ($procs.Count -gt 0)
}

function Get-Snooze {
  try {
    if (Test-Path $snoozeFile) {
      $o = Get-Content $snoozeFile -Raw | ConvertFrom-Json
      return ($o.snooze -eq $true)
    }
  } catch {}
  return $false
}
function Set-Snooze([bool]$on){
  try {
    if ($on) { @{ snooze=$true; at=(Get-Date).ToString("yyyy-MM-dd HH:mm:ss") } | ConvertTo-Json | Set-Content -Path $snoozeFile -Encoding UTF8 }
    else     { if (Test-Path $snoozeFile) { Remove-Item $snoozeFile -Force -ErrorAction SilentlyContinue } }
  } catch {}
}
function Clear-Snooze { Set-Snooze $false }

function Is-WidgetRunning {
  if ($script:widgetPID -and (Get-Process -Id $script:widgetPID -ErrorAction SilentlyContinue)) { return $true }
  $p = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
       Where-Object { $_.CommandLine -match [Regex]::Escape($widgetPath) }
  if ($p) { $script:widgetPID = $p[0].ProcessId; return $true }
  return $false
}

function Start-Widget {
  if (-not (Test-Path $widgetPath)) { return }
  if (Get-Snooze) { return }                         # non aprire se l’utente ha chiuso a mano
  if (Is-WidgetRunning) { return }                   # già su
  $p = Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
         -ArgumentList "-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File `"$widgetPath`"" `
         -PassThru
  $script:widgetPID = $p.Id
}

function Stop-Widget {
  if (Is-WidgetRunning) {
    Stop-Process -Id $script:widgetPID -ErrorAction SilentlyContinue
    $script:widgetPID = $null
  }
}

# Stato iniziale
if (TargetsRunning) { Start-Widget }

try {
  $where = ($targetsExe | ForEach-Object { "ProcessName='$_'" }) -join " OR "
  Register-WmiEvent -Query "SELECT * FROM Win32_ProcessStartTrace WHERE $where" -SourceIdentifier 'CF.Start' | Out-Null
  Register-WmiEvent -Query "SELECT * FROM Win32_ProcessStopTrace  WHERE $where" -SourceIdentifier 'CF.Stop'  | Out-Null

  while ($true) {
    # Eventi processo gioco
    $e = Wait-Event -SourceIdentifier 'CF.Start','CF.Stop' -Timeout 2
    if ($e) {
      if ($e.SourceIdentifier -eq 'CF.Start') {
        # Gioco partito → pulisci vecchio snooze e apri il widget
        Clear-Snooze
        Start-Widget
      } else {
        # Uno dei processi è uscito → se non ne restano, chiudi widget e pulisci snooze
        if (-not (TargetsRunning)) { Stop-Widget; Clear-Snooze }
      }
      Remove-Event -EventIdentifier $e.EventIdentifier
    }

    # AUTO-SNOOZE: se il widget era in esecuzione e ora non lo è più, mentre il gioco è ancora attivo,
    # significa che l'utente l'ha chiuso → imposta snooze così NON si riapre finché non chiudi il gioco.
    $runningNow = Is-WidgetRunning
    if ($script:widgetWasRunning -and -not $runningNow -and (TargetsRunning)) {
      Set-Snooze $true
    }
    $script:widgetWasRunning = $runningNow

    # Se il gioco è attivo e non siamo in snooze, assicura che il widget sia avviato
    if (TargetsRunning -and -not (Get-Snooze)) {
      if (-not (Is-WidgetRunning)) { Start-Widget }
    }

    Start-Sleep -Milliseconds 300
  }
}
catch {
  # Fallback a polling
  while ($true) {
    if (TargetsRunning) {
      # auto-snooze su close manuale
      $runningNow = Is-WidgetRunning
      if ($script:widgetWasRunning -and -not $runningNow) { Set-Snooze $true }
      $script:widgetWasRunning = $runningNow

      if (-not (Get-Snooze)) { Start-Widget }
    } else {
      Stop-Widget; Clear-Snooze
    }
    Start-Sleep -Seconds 3
  }
}
