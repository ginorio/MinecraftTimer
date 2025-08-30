Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$store     = "C:\ProgramData\AppUsageLimiter"
$data      = Join-Path $store "curseforge-usage.json"
$limScript = Join-Path $store "limit-curseforge.ps1"

# Scopri il limite (prima dal JSON -> poi dal file limiter -> default 60)
$limit = $null
try {
    if (Test-Path $data) {
        $js = Get-Content $data -Raw | ConvertFrom-Json
        if ($js.PSObject.Properties.Name -contains "limitMinutes") { $limit = [int]$js.limitMinutes }
    }
} catch {}
if (-not $limit) {
    try {
        if (Test-Path $limScript) {
            $m = Select-String -Path $limScript -Pattern '^\s*\$limitMinutes\s*=\s*(\d+)' -ErrorAction SilentlyContinue
            if ($m) { $limit = [int]$m.Matches[0].Groups[1].Value }
        }
    } catch {}
}
if (-not $limit) { $limit = 60 }

function Get-UsedMinutes {
    param([string]$path)
    try {
        if (-not (Test-Path $path)) { return 0 }
        $s = Get-Content $path -Raw | ConvertFrom-Json
        $today = (Get-Date).ToString('yyyy-MM-dd')
        if ($s.date -ne $today) { return 0 }
        return [int][math]::Floor([double]$s.seconds/60)
    } catch { return 0 }
}

# UI
$form = New-Object Windows.Forms.Form
$form.Text = "CurseForge Timer"
$form.FormBorderStyle = 'FixedToolWindow'
$form.TopMost = $true
$form.StartPosition = 'Manual'
$form.Location = New-Object Drawing.Point(20,20)
$form.Size = New-Object Drawing.Size(240,110)
$form.ShowInTaskbar = $false

$label = New-Object Windows.Forms.Label
$label.Dock = 'Top'
$label.Height = 55
$label.Font = New-Object Drawing.Font('Segoe UI', 12, [Drawing.FontStyle]::Bold)
$label.TextAlign = 'MiddleCenter'
$form.Controls.Add($label)

$bar = New-Object Windows.Forms.ProgressBar
$bar.Dock = 'Top'
$bar.Height = 22
$bar.Minimum = 0
$bar.Maximum = $limit
$form.Controls.Add($bar)

$btn = New-Object Windows.Forms.Button
$btn.Text = "Chiudi"
$btn.Width = 60
$btn.Height = 24
$btn.Top = 82
$btn.Left = 170
$btn.Add_Click({ $form.Close() })
$form.Controls.Add($btn)

# Trascinabile cliccando ovunque
$mouseDown = $false
$offset = New-Object Drawing.Point
$form.Add_MouseDown({
    $global:mouseDown = $true
    $global:offset = New-Object Drawing.Point([System.Windows.Forms.Cursor]::Position.X - $form.Left, [System.Windows.Forms.Cursor]::Position.Y - $form.Top)
})
$form.Add_MouseUp({ $global:mouseDown = $false })
$form.Add_MouseMove({
    if ($global:mouseDown) {
        $p = [System.Windows.Forms.Cursor]::Position
        $form.Location = New-Object Drawing.Point($p.X - $global:offset.X, $p.Y - $global:offset.Y)
    }
})

# Menu tasto destro
$cm = New-Object Windows.Forms.ContextMenuStrip
$miTop = $cm.Items.Add('Sempre in primo piano')
$miTop.Checked = $true
$miTop.add_Click({ $form.TopMost = -not $form.TopMost; $miTop.Checked = $form.TopMost })
$cm.Items.Add('Esci').add_Click({ $form.Close() })
$form.ContextMenuStrip = $cm

# Update ogni secondo
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    $used = Get-UsedMinutes -path $data
    $left = [math]::Max(0, $limit - $used)
    $bar.Maximum = $limit
    $bar.Value   = [math]::Min($used, $limit)
    $label.Text  = "Usati: $used min / Limite: $limit`nResidui: $left min"

    # feedback colore
    if ($left -le 0) {
        $form.BackColor = [Drawing.Color]::FromArgb(255,220,220)  # rosso tenue
    } elseif ($left -le 10) {
        $form.BackColor = [Drawing.Color]::FromArgb(255,245,200)  # arancio tenue
    } else {
        $form.BackColor = [Drawing.SystemColors]::Control
    }
})
$timer.Start()

[void]$form.ShowDialog()
