#requires -version 5.1
# cf-desktop-timer-wpf.ps1 — widget WPF con: Apri log, Pausa con password (PBKDF2), Snooze alla chiusura

# Rilancio in STA se serve
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
  Start-Process -FilePath powershell -ArgumentList "-STA -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -WindowStyle Hidden
  exit
}

Add-Type -AssemblyName PresentationCore,PresentationFramework,WindowsBase,System.Drawing
Add-Type -AssemblyName System.Windows.Forms

$store        = "C:\ProgramData\AppUsageLimiter"
$dataPath     = Join-Path $store "curseforge-usage.json"
$limScript    = Join-Path $store "limit-curseforge.ps1"
$configPath   = Join-Path $store "config.json"     # password admin
$pausePath    = Join-Path $store "pause.json"      # flag pausa
$logDir       = Join-Path $store "logs"
$snoozePath   = Join-Path $store "widget-snooze.json"
$DefaultLimit = 60

# ---------- Util ----------
function Get-WindowsThemeIsLight {
  try {
    $k="HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
    $v=(Get-ItemProperty -Path $k -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme
    return ($v -eq 1)
  } catch { return $true }
}
function Get-LimitMinutes {
  try {
    if (Test-Path $dataPath) {
      $js = Get-Content $dataPath -Raw | ConvertFrom-Json
      if ($js.PSObject.Properties.Name -contains "limitMinutes") { return [int]$js.limitMinutes }
    }
  } catch {}
  try {
    if (Test-Path $limScript) {
      $m = Select-String -Path $limScript -Pattern '^\s*\$limitMinutes\s*=\s*(\d+)' -ErrorAction SilentlyContinue
      if ($m) { return [int]$m.Matches[0].Groups[1].Value }
    }
  } catch {}
  return $DefaultLimit
}
function Get-Usage {
  $limit = Get-LimitMinutes
  $used = 0
  try {
    if (Test-Path $dataPath) {
      $s = Get-Content $dataPath -Raw | ConvertFrom-Json
      $today = (Get-Date).ToString('yyyy-MM-dd')
      if ($s.date -eq $today) { $used = [int][math]::Floor([double]$s.seconds / 60) }
    }
  } catch {}
  $left = [Math]::Max(0, $limit - $used)
  $pct  = if ($limit -gt 0) { [Math]::Min(1.0, $used / $limit) } else { 0.0 }
  [pscustomobject]@{ UsedMin=$used; LeftMin=$left; Limit=$limit; Pct=$pct }
}
function Get-Paused {
  try {
    if (Test-Path $pausePath) {
      $p = Get-Content $pausePath -Raw | ConvertFrom-Json
      return ($p.paused -eq $true)
    }
  } catch {}
  return $false
}

# ---------- Password admin (PBKDF2) ----------
function New-RandomBytes([int]$n){ $b=New-Object byte[] $n; (New-Object System.Security.Cryptography.RNGCryptoServiceProvider).GetBytes($b); $b }
function To-B64([byte[]]$b){ [Convert]::ToBase64String($b) }
function From-B64([string]$s){ [Convert]::FromBase64String($s) }
function Derive-Hash([string]$password,[byte[]]$salt,[int]$iter=100000,[int]$len=32){
  $pbk = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($password,$salt,$iter,[System.Security.Cryptography.HashAlgorithmName]::SHA256)
  $pbk.GetBytes($len)
}
function Load-Config {
  if (Test-Path $configPath) {
    try { return (Get-Content $configPath -Raw | ConvertFrom-Json) } catch {}
  }
  return $null
}
function Save-Config($cfg){ $cfg | ConvertTo-Json | Set-Content -Path $configPath -Encoding UTF8 }
function Prompt-Password([string]$title,[string]$msg){
  $f = New-Object System.Windows.Forms.Form
  $f.Text = $title; $f.Width = 380; $f.Height = 160; $f.StartPosition='CenterScreen'
  $l = New-Object System.Windows.Forms.Label; $l.Text=$msg; $l.Left=12; $l.Top=12; $l.Width=340
  $t = New-Object System.Windows.Forms.TextBox; $t.UseSystemPasswordChar=$true; $t.Left=12; $t.Top=40; $t.Width=340
  $ok = New-Object System.Windows.Forms.Button; $ok.Text='OK'; $ok.Left=196; $ok.Top=80; $ok.Width=70
  $cx = New-Object System.Windows.Forms.Button; $cx.Text='Annulla'; $cx.Left=282; $cx.Top=80; $cx.Width=70
  $ok.Add_Click({ $f.Tag=$t.Text; $f.DialogResult='OK'; $f.Close() })
  $cx.Add_Click({ $f.Tag=$null;   $f.DialogResult='Cancel'; $f.Close() })
  $f.Controls.AddRange(@($l,$t,$ok,$cx))
  $f.TopMost = $true
  [void]$f.ShowDialog()
  return $f.Tag
}
function Ensure-AdminPassword {
  $cfg = Load-Config
  if ($cfg -and $cfg.passwordHash -and $cfg.salt) { return $true }
  $p1 = Prompt-Password "Imposta password admin" "Crea una password per la pausa (ricordala!)."
  if (-not $p1) { return $false }
  $p2 = Prompt-Password "Conferma password" "Ripeti la password."
  if (-not $p2 -or $p1 -ne $p2) { [System.Windows.MessageBox]::Show("Le password non coincidono.","CF Timer"); return $false }
  $salt = New-RandomBytes 16
  $hash = Derive-Hash $p1 $salt
  $cfg = [pscustomobject]@{ salt= (To-B64 $salt); passwordHash=(To-B64 $hash); iter=100000; len=32 }
  Save-Config $cfg
  [System.Windows.MessageBox]::Show("Password admin impostata.","CF Timer")
  return $true
}
function Verify-AdminPassword {
  $cfg = Load-Config
  if (-not $cfg) { if (-not (Ensure-AdminPassword)) { return $false } else { $cfg = Load-Config } }
  $pwd = Prompt-Password "Password admin" "Inserisci la password per procedere."
  if (-not $pwd) { return $false }
  $salt = From-B64 $cfg.salt
  $calc = Derive-Hash $pwd $salt $cfg.iter $cfg.len
  $ok = (To-B64 $calc) -eq $cfg.passwordHash
  if (-not $ok) { [System.Windows.MessageBox]::Show("Password errata.","CF Timer") }
  return $ok
}

function Set-Pause([bool]$paused){
  try {
    if ($paused) {
      @{ paused=$true; at=(Get-Date).ToString("yyyy-MM-dd HH:mm:ss") } | ConvertTo-Json | Set-Content -Path $pausePath -Encoding UTF8
    } else {
      if (Test-Path $pausePath) { Remove-Item $pausePath -Force }
    }
  } catch {
    [System.Windows.MessageBox]::Show("Impossibile scrivere in $pausePath.`nAvvia il widget come amministratore oppure concedi permessi alla cartella.","CF Timer")
  }
}

# SNOOZE per non riaprire il widget finché il gioco non si chiude
function Set-Snooze([bool]$on){
  try {
    if ($on) { @{ snooze=$true; at=(Get-Date).ToString("yyyy-MM-dd HH:mm:ss") } | ConvertTo-Json | Set-Content -Path $snoozePath -Encoding UTF8 }
    else     { if (Test-Path $snoozePath) { Remove-Item $snoozePath -Force } }
  } catch {}
}

# ---------- Colori: gradiente piecewise ----------
function LerpByte([byte]$a,[byte]$b,[double]$t) { [byte]([math]::Round($a + ($b - $a) * $t)) }
function ColorLerp([Windows.Media.Color]$c1,[Windows.Media.Color]$c2,[double]$t) {
  [Windows.Media.Color]::FromRgb((LerpByte $c1.R $c2.R $t),(LerpByte $c1.G $c2.G $t),(LerpByte $c1.B $c2.B $t))
}
function Get-HeatColor([double]$pct){
  $p=[math]::Min(1,[math]::Max(0,$pct))
  $c0=[Windows.Media.Color]::FromRgb( 76,175, 80)   # verde
  $c1=[Windows.Media.Color]::FromRgb(255,193,  7)   # ambra
  $c2=[Windows.Media.Color]::FromRgb(255,152,  0)   # arancio
  $c3=[Windows.Media.Color]::FromRgb(244, 67, 54)   # rosso
  if     ($p -le 0.5) { return ColorLerp $c0 $c1 ($p / 0.5) }
  elseif ($p -le 0.8) { return ColorLerp $c1 $c2 (($p - 0.5) / 0.3) }
  else                { return ColorLerp $c2 $c3 (($p - 0.8) / 0.2) }
}
function Scale-Color([Windows.Media.Color]$c,[double]$f){
  [Windows.Media.Color]::FromRgb(
    [byte]([math]::Min(255,[math]::Round($c.R*$f))),
    [byte]([math]::Min(255,[math]::Round($c.G*$f))),
    [byte]([math]::Min(255,[math]::Round($c.B*$f)))
  )
}

# ---------- UI XAML ----------
$light = Get-WindowsThemeIsLight
$bgCard  = if($light) {'#F6F7F9'} else {'#1F1F1F'}
$fgText  = if($light) {'#1A1A1A'} else {'#F3F3F3'}
$fgSub   = if($light) {'#6B6F76'} else {'#B3B7BD'}
$track   = if($light) {'#22000000'} else {'#33FFFFFF'}
$chipBg  = if($light) {'#EDEFF3'} else {'#2A2D31'}
$chipFg  = if($light) {'#2C2F34'} else {'#E5E9EF'}

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Height="160" Width="360" ResizeMode="NoResize" WindowStyle="None"
        AllowsTransparency="True" Background="Transparent" Topmost="True" ShowInTaskbar="False">
  <Border x:Name="Root" CornerRadius="16" Background="$bgCard" Padding="16" SnapsToDevicePixels="True">
    <Border.Effect>
      <DropShadowEffect ShadowDepth="0" BlurRadius="20" Opacity="0.30"/>
    </Border.Effect>
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <!-- Header con icone MDL2 -->
      <Grid Grid.Row="0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <TextBlock x:Name="LblHeader" Text="CurseForge Timer" Foreground="$fgSub" FontFamily="Segoe UI"
                   FontWeight="SemiBold" FontSize="12" VerticalAlignment="Center"/>
        <Button x:Name="BtnPin" Grid.Column="1" ToolTip="Sempre in primo piano"
                Margin="0,0,6,0" Padding="6,2" Background="Transparent" BorderBrush="{x:Null}">
          <TextBlock Text="&#xE718;" FontFamily="Segoe MDL2 Assets" Foreground="$fgSub" FontSize="14"/>
        </Button>
        <Button x:Name="BtnClose" Grid.Column="2" ToolTip="Chiudi"
                Padding="6,2" Background="Transparent" BorderBrush="{x:Null}">
          <TextBlock Text="&#xE711;" FontFamily="Segoe MDL2 Assets" Foreground="$fgSub" FontSize="14"/>
        </Button>
      </Grid>

      <!-- Numero grande -->
      <TextBlock x:Name="LblMain" Grid.Row="1" Text="0/60 min" HorizontalAlignment="Center"
                 Foreground="$fgText" FontFamily="Segoe UI" FontWeight="Bold" FontSize="30" />

      <!-- Progress -->
      <Border Grid.Row="2" Height="12" CornerRadius="8" Background="$track" Margin="0,10,0,6">
        <Grid x:Name="ProgHost">
          <Border x:Name="ProgFill" CornerRadius="8" Width="0">
            <Border.Background>
              <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                <GradientStop x:Name="GS1" Color="#6AA9FF" Offset="0.0"/>
                <GradientStop x:Name="GS2" Color="#3BD1C8" Offset="1.0"/>
              </LinearGradientBrush>
            </Border.Background>
          </Border>
        </Grid>
      </Border>

      <!-- Chips -->
      <StackPanel Grid.Row="3" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,4,0,0">
        <Border Background="$chipBg" CornerRadius="10" Padding="8,4" Margin="4,0">
          <TextBlock x:Name="LblUsed" Text="Usati: 0 min" Foreground="$chipFg" FontFamily="Segoe UI" FontSize="12"/>
        </Border>
        <Border Background="$chipBg" CornerRadius="10" Padding="8,4" Margin="4,0">
          <TextBlock x:Name="LblLeft" Text="Residui: 60 min" Foreground="$chipFg" FontFamily="Segoe UI" FontSize="12"/>
        </Border>
        <Border Background="$chipBg" CornerRadius="10" Padding="8,4" Margin="4,0">
          <TextBlock x:Name="LblLimit" Text="Limite: 60 min" Foreground="$chipFg" FontFamily="Segoe UI" FontSize="12"/>
        </Border>
      </StackPanel>
    </Grid>
  </Border>
</Window>
"@

# Costruzione finestra
$reader = (New-Object System.Xml.XmlNodeReader $xaml)
$window = [Windows.Markup.XamlReader]::Load($reader)

# Riferimenti UI
$root     = $window.FindName('Root')
$btnPin   = $window.FindName('BtnPin')
$btnClose = $window.FindName('BtnClose')
$lblHeader= $window.FindName('LblHeader')
$lblMain  = $window.FindName('LblMain')
$lblUsed  = $window.FindName('LblUsed')
$lblLeft  = $window.FindName('LblLeft')
$lblLimit = $window.FindName('LblLimit')
$progHost = $window.FindName('ProgHost')
$progFill = $window.FindName('ProgFill')
$gs1      = $window.FindName('GS1')
$gs2      = $window.FindName('GS2')

# Apri sempre in alto a destra dello schermo principale
$window.WindowStartupLocation = 'Manual'
$window.Add_ContentRendered({
  $wa = [System.Windows.SystemParameters]::WorkArea
  $margin = 20
  $window.Left = $wa.Right - $window.Width - $margin
  $window.Top  = $wa.Top + $margin
})

# Drag window
$window.Add_MouseLeftButtonDown({ $this.DragMove() }) | Out-Null

# Context menu (tasto destro)
$cm = New-Object System.Windows.Controls.ContextMenu

$miTop      = New-Object System.Windows.Controls.MenuItem
$miTop.Header = "Sempre in primo piano"
$miTop.IsCheckable = $true
$miTop.IsChecked  = $true
$miTop.Add_Click({ $window.Topmost = -not $window.Topmost; $miTop.IsChecked = $window.Topmost }) | Out-Null

$miOpenLog  = New-Object System.Windows.Controls.MenuItem
$miOpenLog.Header = "Apri log di oggi"
$miOpenLog.Add_Click({
  try {
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $log   = Join-Path $logDir "usage-$today.csv"
    if (Test-Path $log) { Start-Process $log }
    else { [System.Windows.MessageBox]::Show("Nessun log per oggi ancora.","CF Timer") }
  } catch {
    [System.Windows.MessageBox]::Show("Errore apertura log: $($_.Exception.Message)","CF Timer")
  }
}) | Out-Null

$miOpenLogFolder = New-Object System.Windows.Controls.MenuItem
$miOpenLogFolder.Header = "Apri cartella log"
$miOpenLogFolder.Add_Click({ if (Test-Path $logDir){ Start-Process $logDir } }) | Out-Null

$miPause = New-Object System.Windows.Controls.MenuItem  # testo cambia dinamicamente

$miStartup = New-Object System.Windows.Controls.MenuItem
$miStartup.Header = "Avvio automatico (crea collegamento)"
$miStartup.Add_Click({
  try {
    $lnkPath = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs\Startup\CF-Timer.lnk"
    $w = New-Object -ComObject WScript.Shell
    $lnk = $w.CreateShortcut($lnkPath)
    $lnk.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $lnk.Arguments  = "-WindowStyle Hidden -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    $lnk.IconLocation = "$env:SystemRoot\system32\shell32.dll,44"
    $lnk.Save()
    [System.Windows.MessageBox]::Show("Collegamento creato in Esecuzione automatica.","CF Timer")
  } catch {
    [System.Windows.MessageBox]::Show("Errore durante la creazione dell'avvio automatico.`n$($_.Exception.Message)","CF Timer")
  }
}) | Out-Null

$miExit  = New-Object System.Windows.Controls.MenuItem
$miExit.Header = "Esci"
$miExit.Add_Click({ Set-Snooze $true; $window.Close() }) | Out-Null

$cm.Items.Add($miTop)            | Out-Null
$cm.Items.Add($miOpenLog)        | Out-Null
$cm.Items.Add($miOpenLogFolder)  | Out-Null
$cm.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
$cm.Items.Add($miPause)          | Out-Null
$cm.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
$cm.Items.Add($miStartup)        | Out-Null
$cm.Items.Add($miExit)           | Out-Null
$root.ContextMenu = $cm

# Pin & Close
$btnPin.Add_Click({ $window.Topmost = -not $window.Topmost; $miTop.IsChecked = $window.Topmost }) | Out-Null
$btnClose.Add_Click({ Set-Snooze $true; $window.Close() }) | Out-Null

# Snooze anche se chiudi in altri modi
$window.Add_Closing({ Set-Snooze $true }) | Out-Null

# Aggiornamento UI
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(1)

$update = {
  $u = Get-Usage
  $paused = Get-Paused

  $lblMain.Text  = "{0}/{1} min" -f $u.UsedMin, $u.Limit
  $lblUsed.Text  = "Usati: {0} min" -f $u.UsedMin
  $lblLeft.Text  = "Residui: {0} min" -f $u.LeftMin
  $lblLimit.Text = "Limite: {0} min" -f $u.Limit

  # Header badge pausa
  if ($paused) { $lblHeader.Text = "CurseForge Timer  —  ⏸ Pausa attiva" }
  else         { $lblHeader.Text = "CurseForge Timer" }

  # Barra (dimensione dinamica)
  $width = $progHost.ActualWidth
  if ($width -le 0) { $width = 1 }
  $progFill.Width = [Math]::Round($width * $u.Pct, 0)

  # Colori progress
  $base = Get-HeatColor $u.Pct
  $dark = Scale-Color $base 0.85
  $gs1.Color = $base
  $gs2.Color = $dark

  # Menu Pausa: etichetta e click handler
  $miPause.Header = if ($paused) { "Riprendi tempo…" } else { "Pausa tempo…" }
  $miPause.Remove_Click($null)
  $null = $miPause.Add_Click({
    if (-not (Verify-AdminPassword)) { return }
    $curPaused = Get-Paused
    if ($curPaused) {
      Set-Pause $false
      [System.Windows.MessageBox]::Show("Tempo ripreso.","CF Timer")
    } else {
      Set-Pause $true
      [System.Windows.MessageBox]::Show("Tempo in pausa. Il limiter non conterà minuti né chiuderà i processi.","CF Timer")
    }
  })
}

# Primo update quando la UI è pronta + ogni tick
$window.Add_ContentRendered({ & $update }) | Out-Null
$timer.Add_Tick({ & $update }) | Out-Null
$timer.Start()

# ESC per chiudere
$window.Add_PreviewKeyDown({ if ($_.Key -eq 'Escape') { Set-Snooze $true; $window.Close() } }) | Out-Null

# Mostra
[void]$window.ShowDialog()
