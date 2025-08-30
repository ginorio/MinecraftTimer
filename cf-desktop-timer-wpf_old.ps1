#requires -version 5.1
# cf-desktop-timer-wpf.ps1 — widget WPF moderno per il timer CurseForge/Minecraft

# Rilancio in STA se serve
if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
  Start-Process -FilePath powershell -ArgumentList "-STA -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -WindowStyle Hidden
  exit
}

Add-Type -AssemblyName PresentationCore,PresentationFramework,WindowsBase,System.Drawing

$store        = "C:\ProgramData\AppUsageLimiter"
$dataPath     = Join-Path $store "curseforge-usage.json"
$limScript    = Join-Path $store "limit-curseforge.ps1"
$DefaultLimit = 60

function Get-WindowsThemeIsLight {
  try {
    $k="HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
    $v=(Get-ItemProperty -Path $k -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme
    return ($v -eq 1)
  } catch { return $true }
}

function Get-LimitMinutes {
  # 1) dal JSON (se il limiter salva limitMinutes)
  try {
    if (Test-Path $dataPath) {
      $js = Get-Content $dataPath -Raw | ConvertFrom-Json
      if ($js.PSObject.Properties.Name -contains "limitMinutes") { return [int]$js.limitMinutes }
    }
  } catch {}
  # 2) dal file limiter
  try {
    if (Test-Path $limScript) {
      $m = Select-String -Path $limScript -Pattern '^\s*\$limitMinutes\s*=\s*(\d+)' -ErrorAction SilentlyContinue
      if ($m) { return [int]$m.Matches[0].Groups[1].Value }
    }
  } catch {}
  # 3) default
  return $DefaultLimit
}

function Get-Usage {
  # Ritorna [pscustomobject]@{UsedMin=..; LeftMin=..; Limit=..; Pct=0..1}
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

# ---------- Colori: interpolazione a tappe (niente HSV) ----------
function LerpByte([byte]$a,[byte]$b,[double]$t) { [byte]([math]::Round($a + ($b - $a) * $t)) }
function ColorLerp([Windows.Media.Color]$c1,[Windows.Media.Color]$c2,[double]$t) {
  [Windows.Media.Color]::FromRgb(
    (LerpByte $c1.R $c2.R $t),
    (LerpByte $c1.G $c2.G $t),
    (LerpByte $c1.B $c2.B $t)
  )
}

# Gradiente piecewise: 0..50% verde→ambra, 50..80% ambra→arancio, 80..100% arancio→rosso
function Get-HeatColor([double]$pct){
  $p=[math]::Min(1,[math]::Max(0,$pct))
  $c0=[Windows.Media.Color]::FromRgb( 76,175, 80)   # #4CAF50  verde
  $c1=[Windows.Media.Color]::FromRgb(255,193,  7)   # #FFC107  ambra
  $c2=[Windows.Media.Color]::FromRgb(255,152,  0)   # #FF9800  arancio
  $c3=[Windows.Media.Color]::FromRgb(244, 67, 54)   # #F44336  rosso

  if     ($p -le 0.5) { return ColorLerp $c0 $c1 ($p / 0.5) }
  elseif ($p -le 0.8) { return ColorLerp $c1 $c2 (($p - 0.5) / 0.3) }
  else                { return ColorLerp $c2 $c3 (($p - 0.8) / 0.2) }
}

# Stop più scuro per dare profondità al fill
function Scale-Color([Windows.Media.Color]$c,[double]$f){
  $r=[byte]([math]::Min(255,[math]::Round($c.R*$f)))
  $g=[byte]([math]::Min(255,[math]::Round($c.G*$f)))
  $b=[byte]([math]::Min(255,[math]::Round($c.B*$f)))
  [Windows.Media.Color]::FromRgb($r,$g,$b)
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
        Height="150" Width="340" ResizeMode="NoResize" WindowStyle="None"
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

      <!-- Header con icone MDL2 (no emoji) -->
      <Grid Grid.Row="0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <TextBlock Text="CurseForge Timer by Alberto" Foreground="$fgSub" FontFamily="Segoe UI"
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
                 Foreground="$fgText" FontFamily="Segoe UI" FontWeight="Bold" FontSize="28" />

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
$miTop   = New-Object System.Windows.Controls.MenuItem
$miTop.Header = "Sempre in primo piano"
$miTop.IsCheckable = $true
$miTop.IsChecked  = $true
$miTop.Add_Click({ $window.Topmost = -not $window.Topmost; $miTop.IsChecked = $window.Topmost }) | Out-Null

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
$miExit.Add_Click({ $window.Close() }) | Out-Null

$cm.Items.Add($miTop)    | Out-Null
$cm.Items.Add($miStartup)| Out-Null
$cm.Items.Add($miExit)   | Out-Null
$root.ContextMenu = $cm

# Pin & Close
$btnPin.Add_Click({ $window.Topmost = -not $window.Topmost; $miTop.IsChecked = $window.Topmost }) | Out-Null
$btnClose.Add_Click({ $window.Close() }) | Out-Null

# Aggiornamento UI
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(1)

$update = {
  $u = Get-Usage
  $lblMain.Text  = "{0}/{1} min" -f $u.UsedMin, $u.Limit
  $lblUsed.Text  = "Usati: {0} min" -f $u.UsedMin
  $lblLeft.Text  = "Residui: {0} min" -f $u.LeftMin
  $lblLimit.Text = "Limite: {0} min" -f $u.Limit

  # Barra (dimensione dinamica)
  $width = $progHost.ActualWidth
  if ($width -le 0) { $width = 1 }
  $progFill.Width = [Math]::Round($width * $u.Pct, 0)

  # Gradiente controllato: verde → ambra → arancio → rosso vicino al limite
  $base = Get-HeatColor $u.Pct         # colore principale
  $dark = Scale-Color $base 0.85       # stop più scuro per profondità
  $gs1.Color = $base
  $gs2.Color = $dark
}

# Primo update quando la UI è pronta + ogni tick
$window.Add_ContentRendered({ & $update }) | Out-Null
$timer.Add_Tick({ & $update }) | Out-Null
$timer.Start()

# ESC per chiudere
$window.Add_PreviewKeyDown({ if ($_.Key -eq 'Escape') { $window.Close() } }) | Out-Null

# Mostra
[void]$window.ShowDialog()

