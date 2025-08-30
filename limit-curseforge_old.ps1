#requires -version 5.1
# limit-curseforge.ps1 — Limite giornaliero + log CSV + toast 10/5 min

# =============== CONFIG =================
$limitMinutes = 60   # cambia qui il limite giornaliero
$targets = @(
    "CurseForge",          # CurseForge
    "Overwolf",            # piattaforma usata da CurseForge
    "MinecraftLauncher",   # launcher ufficiale
    "javaw"                # Minecraft Java
)
$pollSeconds = 5
$store = "C:\ProgramData\AppUsageLimiter"
$data  = Join-Path $store "curseforge-usage.json"
$logDir = Join-Path $store "logs"
$taskMutexName = "Global\AppUsageLimiter_CurseForge"
# ========================================

# Single-instance
Add-Type -AssemblyName System.Core | Out-Null
$mutex = New-Object System.Threading.Mutex($false, $taskMutexName)
if (-not $mutex.WaitOne(0, $false)) { exit }

# Dir stato & log
New-Item -ItemType Directory -Force -Path $store | Out-Null
New-Item -ItemType Directory -Force -Path $logDir | Out-Null

function Get-State {
    if (Test-Path $data) {
        try { return (Get-Content $data -Raw | ConvertFrom-Json) } catch { }
    }
    # stato iniziale
    return [pscustomobject]@{
        date          = (Get-Date).ToString("yyyy-MM-dd")
        seconds       = 0
        lastLogMinute = -1
        toast10Shown  = $false
        toast5Shown   = $false
        toastZeroShown= $false
        limitMinutes  = $limitMinutes
    }
}

function Save-State([object]$state) {
    # Assicuriamoci di scrivere anche il limite (utile per il widget)
    $state.limitMinutes = $limitMinutes
    $state | ConvertTo-Json | Set-Content -Path $data -Encoding UTF8
}

function Ensure-ToastTypes {
    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime -ErrorAction Stop
        # “Touch” WinRT types
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom, ContentType = WindowsRuntime]
        return $true
    } catch { return $false }
}

$toastReady = Ensure-ToastTypes

function Show-Toast([string]$title,[string]$message) {
    if ($toastReady) {
        try {
            $xml = @"
<toast activationType="foreground">
  <visual>
    <binding template="ToastGeneric">
      <text>$title</text>
      <text>$message</text>
    </binding>
  </visual>
</toast>
"@
            $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
            $doc.LoadXml($xml)
            $toast = New-Object Windows.UI.Notifications.ToastNotification $doc
            $notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('AppUsageLimiter')
            $notifier.Show($toast)
            return
        } catch { }
    }
    # Fallback: balloon tip
    try {
        Add-Type -AssemblyName System.Windows.Forms,System.Drawing -ErrorAction Stop
        $ni = New-Object System.Windows.Forms.NotifyIcon
        $ni.Icon = [System.Drawing.SystemIcons]::Information
        $ni.Visible = $true
        $ni.ShowBalloonTip(6000,$title,$message,[System.Windows.Forms.ToolTipIcon]::Info)
        Start-Sleep -Seconds 6
        $ni.Dispose()
    } catch { }
}

function Write-UsageLog([int]$usedMin,[int]$leftMin,[bool]$isRunning,[string[]]$procNames) {
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $logPath = Join-Path $logDir "usage-$today.csv"
    if (-not (Test-Path $logPath)) {
        "timestamp,used_min,left_min,is_running,processes" | Out-File -FilePath $logPath -Encoding UTF8
    }
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $procs = if ($procNames) { ($procNames -join '+') } else { "" }
    "$ts,$usedMin,$leftMin,$isRunning,$procs" | Add-Content -Path $logPath -Encoding UTF8
}

$limitSeconds = $limitMinutes * 60

# Loop continuo
while ($true) {
    $state = Get-State
    $today = (Get-Date).ToString("yyyy-MM-dd")

    # Reset a mezzanotte
    if ($state.date -ne $today) {
        $state.date          = $today
        $state.seconds       = 0
        $state.lastLogMinute = -1
        $state.toast10Shown  = $false
        $state.toast5Shown   = $false
        $state.toastZeroShown= $false
        Save-State $state
    }

    # Processi target attivi?
    $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object { $targets -contains $_.ProcessName }
    $isRunning = $procs.Count -gt 0

    # Conteggio tempo
    if ($isRunning -and $state.seconds -lt $limitSeconds) {
        $state.seconds += $pollSeconds
    }

    # Calcoli minuti
    $usedMin = [int][math]::Floor([double]$state.seconds / 60)
    $leftMin = [math]::Max(0, $limitMinutes - $usedMin)

    # Log: una riga ogni nuovo minuto di uso
    if ($state.lastLogMinute -ne $usedMin) {
        $state.lastLogMinute = $usedMin
        $procNames = @()
        if ($isRunning) { $procNames = $procs.ProcessName }
        Write-UsageLog -usedMin $usedMin -leftMin $leftMin -isRunning $isRunning -procNames $procNames
    }

    # Toast avvisi (una sola volta al giorno)
    if (-not $state.toast10Shown -and $leftMin -le 10 -and $leftMin -gt 5) {
        Show-Toast "Ti restano 10 minuti, salva il gioco!" "Hai usato $usedMin/$limitMinutes min. Salva e chiudi con calma."
        $state.toast10Shown = $true
    }
    if (-not $state.toast5Shown -and $leftMin -le 5 -and $leftMin -gt 0) {
        Show-Toast "Ultimi 5 minuti, salva il gioco!" "Sei a $usedMin/$limitMinutes min. Ultima partita!"
        $state.toast5Shown = $true
    }
    if (-not $state.toastZeroShown -and $leftMin -le 0) {
        Show-Toast "Tempo esaurito" "Limite giornaliero raggiunto ($limitMinutes min). Il gioco verrà chiuso."
        $state.toastZeroShown = $true
    }

    # Se oltre il limite, chiudi tutto
    if ($state.seconds -ge $limitSeconds -and $isRunning) {
        foreach ($p in $procs) {
            try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { }
        }
    }

    Save-State $state
    Start-Sleep -Seconds $pollSeconds
}

