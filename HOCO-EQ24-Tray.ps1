# HOCO — значок в области уведомлений для быстрого подключения/отключения наушников.
# Универсально для устройств HOCO (или любого другого бренда при настройке шаблона).
# Запускать с правами администратора (нужно для включения/отключения устройств).
# Рекомендуемый запуск: powershell.exe -Sta -WindowStyle Hidden -ExecutionPolicy Bypass -File "...\HOCO-EQ24-Tray.ps1"

param(
    [switch]$ToggleOnly
)

$ErrorActionPreference = 'Stop'

# --- Настройка ---
# Режим выбора устройства:
# - $script:DeviceMac пустой ('') => авто-поиск первого устройства по шаблону DeviceNamePattern.
# - $script:DeviceMac задан (12 hex-символов без двоеточий) => привязка к конкретному устройству.
$script:DeviceMac         = ''        # Пример: '0C7C24FE4738'
$script:DeviceName        = ''        # Необязательно. Пусто = имя найденного устройства.
$script:DeviceNamePattern = 'HOCO*'   # Шаблон авто-поиска (когда DeviceMac пустой)

$script:AppId = 'HOCO-Headphones-Tray'

# Горячая клавиша (глобальная). По умолчанию: Ctrl+Alt+H.
$script:HotKeyEnabled   = $true
$script:HotKeyModifiers = 3      # MOD_ALT(1) + MOD_CONTROL(2). Добавьте MOD_SHIFT(4) при желании.
$script:HotKeyVk        = 0x48   # Клавиша H. Примеры: 0x42=B, 0x48=H, 0x4A=J.
$script:HotKeyLabel     = 'Ctrl+Alt+H'

# --- Лог ---
$script:LogPath = if ($PSScriptRoot) { Join-Path $PSScriptRoot 'hoco-tray.log' } else { Join-Path $env:TEMP 'hoco-tray.log' }

function Write-Log([string]$message) {
    try {
        $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        Add-Content -LiteralPath $script:LogPath -Value "[$ts] $message" -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch {}
}

# --- Проверка прав администратора ---
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-IsAdmin)) {
    if ($ToggleOnly) {
        Write-Error "Нужны права администратора."
        exit 1
    }
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show(
            "Запустите от имени администратора (или через задачу планировщика HOCO-EQ24-Tray).",
            "HOCO Headphones",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
    } catch {}
    exit 1
}

# --- Одиночный запуск (мьютекс) только для режима трея ---
$mutex = $null
$gotMutex = $false
if (-not $ToggleOnly) {
    $createdNew = $false
    try {
        $mutex = New-Object System.Threading.Mutex($false, $script:AppId, [ref]$createdNew)
        try {
            $gotMutex = $mutex.WaitOne(0, $false)
        } catch [System.Threading.AbandonedMutexException] {
            # Предыдущий экземпляр завершился аварийно — мьютекс захвачен нами.
            $gotMutex = $true
        }
    } catch {
        # Если мьютекс не создался — продолжаем без защиты от двойного запуска.
        $gotMutex = $true
    }
    if (-not $gotMutex) {
        try { $mutex.Dispose() } catch {}
        exit 0
    }
}

# --- Разрешение целевого устройства ---
$script:ResolvedMac  = $null
$script:ResolvedName = $null

function Get-HocoDeviceMacFromInstanceId([string]$instanceId) {
    if ($instanceId -match 'DEV_([0-9A-F]{12})') { return $Matches[1].ToUpperInvariant() }
    return $null
}

function Update-ResolvedDevice([switch]$Force) {
    $explicitMac = ($script:DeviceMac -replace '[^0-9A-Fa-f]', '').ToUpperInvariant()
    $pattern = $script:DeviceNamePattern
    if (-not $pattern) { $pattern = 'HOCO*' }

    if (-not $Force -and $script:ResolvedMac) {
        $current = Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue | Where-Object {
            $_.InstanceId -like "BTHENUM\DEV_$($script:ResolvedMac)*" -and $_.Status -ne 'Unknown'
        } | Select-Object -First 1
        if ($current) {
            if (-not $script:DeviceName -and $current.FriendlyName) { $script:ResolvedName = $current.FriendlyName }
            return $current
        }
        Write-Log "Текущее устройство $($script:ResolvedName) ($($script:ResolvedMac)) не найдено, выполняю повторный поиск."
    }

    $candidates = @(Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue | Where-Object {
        $_.InstanceId -like 'BTHENUM\DEV_*'
    })

    if ($explicitMac) {
        $candidates = @($candidates | Where-Object { $_.InstanceId -match $explicitMac })
    } else {
        $named = @($candidates | Where-Object { $_.FriendlyName -like $pattern -and $_.Status -ne 'Unknown' })
        if ($named.Count -gt 0) {
            $candidates = $named
        } else {
            $candidates = @($candidates | Where-Object { $_.FriendlyName -like $pattern })
        }
    }

    if ($candidates.Count -eq 0) {
        $script:ResolvedMac = $explicitMac
        if (-not $script:ResolvedName) {
            if ($script:DeviceName) { $script:ResolvedName = $script:DeviceName }
            elseif ($explicitMac) { $script:ResolvedName = "HOCO ($explicitMac)" }
            else { $script:ResolvedName = 'HOCO' }
        }
        return $null
    }

    $picked = $candidates | Sort-Object `
        @{ Expression = { if ($_.Status -eq 'OK') { 0 } elseif ($_.Status -ne 'Unknown') { 1 } else { 2 } } }, `
        @{ Expression = { if ($_.Present) { 0 } else { 1 } } } | Select-Object -First 1

    $mac = Get-HocoDeviceMacFromInstanceId $picked.InstanceId
    if (-not $mac) { $mac = $explicitMac }

    $oldMac = $script:ResolvedMac
    $script:ResolvedMac = $mac
    if ($script:DeviceName) {
        $script:ResolvedName = $script:DeviceName
    } else {
        $script:ResolvedName = $picked.FriendlyName
    }
    if (-not $script:ResolvedName) { $script:ResolvedName = 'HOCO' }

    if ($mac -and $mac -ne $oldMac) {
        Write-Log "Выбрано устройство: $($script:ResolvedName) (MAC=$mac, кандидатов=$($candidates.Count))"
    }

    return $picked
}

function Get-HocoParent {
    Update-ResolvedDevice
    $mac = $script:ResolvedMac
    if (-not $mac) { return $null }
    $d = Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like "BTHENUM\DEV_$mac*" -and $_.Status -ne 'Unknown' } |
        Select-Object -First 1
    return $d
}

function Get-HocoDevices {
    Update-ResolvedDevice
    $mac = $script:ResolvedMac
    $name = $script:ResolvedName
    if (-not $mac -and -not $name) { return @() }

    $filter = {
        $_.Status -ne 'Unknown' -and
        $_.Class -ne 'AudioEndpoint' -and
        (
            ($mac -and $_.InstanceId -match $mac) -or
            (-not $mac -and $name -and $_.FriendlyName -like "*$name*")
        )
    }

    $all = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object $filter)
    if ($all.Count -eq 0) {
        $all = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object $filter)
    }
    return $all
}

function Get-HocoAudioEndpoints {
    $name = $script:ResolvedName
    $pattern = $script:DeviceNamePattern
    $patternCore = if ($pattern) { ($pattern -replace '[\*\?]', '').Trim() } else { '' }

    return @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
        if ($_.Status -ne 'OK') { return $false }
        if ($name -and $_.FriendlyName -like "*$name*") { return $true }
        if ($patternCore -and $_.FriendlyName -like "*$patternCore*") { return $true }
        return $false
    })
}

function Is-HocoConnected {
    $parent = Get-HocoParent
    if (-not $parent) { return $false }
    if ($parent.Status -ne 'OK') { return $false }
    # Родительский PnP-узел может быть OK даже без реальной аудиосвязи.
    # Считаем подключённым только при наличии активного аудиоэндпоинта устройства.
    $eps = Get-HocoAudioEndpoints
    return ($eps.Count -gt 0)
}

function Connect-Hoco {
    Update-ResolvedDevice -Force
    $mac = $script:ResolvedMac
    $name = $script:ResolvedName
    if (-not $mac) { throw "Устройство HOCO не найдено. Проверьте, что наушники сопряжены и Bluetooth включён." }

    $devices = Get-HocoDevices
    $parent = @($devices | Where-Object { $_.InstanceId -like "BTHENUM\DEV_$mac*" })
    $others = @($devices | Where-Object { $_.InstanceId -notlike "BTHENUM\DEV_$mac*" })

    if ($parent.Count -eq 0 -and $others.Count -eq 0) {
        throw "Устройство '$name' ($mac) не найдено. Проверьте, что наушники сопряжены."
    }

    Write-Log "Connect: $name ($mac), parent=$($parent.Count), others=$($others.Count)"
    $errors = @()

    foreach ($d in $parent) {
        if ($d.Status -ne 'OK') {
            try {
                Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop | Out-Null
                Write-Log "  Enabled parent: $($d.FriendlyName)"
            } catch {
                $msg = "Не удалось включить $($d.FriendlyName): $($_.Exception.Message)"
                Write-Log "  ERROR: $msg"
                $errors += $msg
            }
        }
    }
    Start-Sleep -Milliseconds 200

    $devices2 = Get-HocoDevices
    $others2 = @($devices2 | Where-Object { $_.InstanceId -notlike "BTHENUM\DEV_$mac*" })
    foreach ($d in $others2) {
        if ($d.Status -ne 'OK') {
            try {
                Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop | Out-Null
                Write-Log "  Enabled: $($d.FriendlyName) [$($d.Status)]"
            } catch {
                $msg = "Не удалось включить $($d.FriendlyName): $($_.Exception.Message)"
                Write-Log "  WARN: $msg"
            }
        }
    }

    if ($parent.Count -gt 0 -and $errors.Count -gt 0) {
        throw ($errors -join '; ')
    }
}

function Disconnect-Hoco {
    Update-ResolvedDevice -Force
    $mac = $script:ResolvedMac
    $name = $script:ResolvedName
    if (-not $mac) { throw "Устройство HOCO не найдено." }

    $devices = Get-HocoDevices
    if (-not $devices -or $devices.Count -eq 0) {
        throw "Устройство '$name' ($mac) не найдено."
    }

    $parent = @($devices | Where-Object { $_.InstanceId -like "BTHENUM\DEV_$mac*" })
    $others = @($devices | Where-Object { $_.InstanceId -notlike "BTHENUM\DEV_$mac*" })
    Write-Log "Disconnect: $name ($mac), parent=$($parent.Count), others=$($others.Count)"
    $errors = @()

    # Сначала дочерние профили, потом родительский узел.
    foreach ($d in $others) {
        if ($d.Status -eq 'OK') {
            try {
                Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop | Out-Null
                Write-Log "  Disabled: $($d.FriendlyName)"
            } catch {
                $msg = "Не удалось отключить $($d.FriendlyName): $($_.Exception.Message)"
                Write-Log "  WARN: $msg"
            }
        }
    }
    foreach ($d in $parent) {
        if ($d.Status -eq 'OK') {
            try {
                Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop | Out-Null
                Write-Log "  Disabled parent: $($d.FriendlyName)"
            } catch {
                $msg = "Не удалось отключить $($d.FriendlyName): $($_.Exception.Message)"
                Write-Log "  ERROR: $msg"
                $errors += $msg
            }
        }
    }

    if ($errors.Count -gt 0) {
        throw ($errors -join '; ')
    }
}

function Toggle-Hoco {
    Update-ResolvedDevice -Force
    if (Is-HocoConnected) {
        Disconnect-Hoco
        Start-Sleep -Milliseconds 300
        return 'DISCONNECTED'
    } else {
        Connect-Hoco
        Start-Sleep -Milliseconds 1200
        return 'CONNECTED'
    }
}

# --- Режим командной строки (без трея) ---
if ($ToggleOnly) {
    try {
        Update-ResolvedDevice -Force
        $result = Toggle-Hoco
        Write-Output $result
        exit 0
    } catch {
        Write-Log "ToggleOnly error: $($_.Exception.Message)"
        Write-Error $_.Exception.Message
        exit 1
    }
}

# --- Режим значка в трее ---
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ("HocoNative" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class HocoNative {
    [DllImport("user32.dll", SetLastError=true)]
    public static extern bool DestroyIcon(IntPtr hIcon);
}
"@
}

function New-StatusIcon([bool]$connected) {
    $size = 32
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    if ($connected) {
        $bg = [System.Drawing.Color]::FromArgb(255, 40, 167, 69)   # зелёный
        $fg = [System.Drawing.Color]::White
    } else {
        $bg = [System.Drawing.Color]::FromArgb(255, 120, 120, 120) # серый
        $fg = [System.Drawing.Color]::White
    }

    $brushBg = New-Object System.Drawing.SolidBrush($bg)
    $brushFg = New-Object System.Drawing.SolidBrush($fg)

    # Круг
    $g.FillEllipse($brushBg, 2, 2, 28, 28)

    # Буква B (Bluetooth)
    $font = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $rect = New-Object System.Drawing.RectangleF(0, 1, 32, 32)
    $g.DrawString('B', $font, $brushFg, $rect, $sf)

    $g.Dispose()
    $brushBg.Dispose()
    $brushFg.Dispose()
    $font.Dispose()
    $sf.Dispose()

    $hIcon = $bmp.GetHicon()
    $tmp = [System.Drawing.Icon]::FromHandle($hIcon)
    $icon = [System.Drawing.Icon]$tmp.Clone()
    $tmp.Dispose()
    [void][HocoNative]::DestroyIcon($hIcon)
    return @{ Icon = $icon; Bitmap = $bmp }
}

$script:iconConnected    = New-StatusIcon -connected $true
$script:iconDisconnected = New-StatusIcon -connected $false

$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Visible = $true

function Update-TrayState {
    try {
        Update-ResolvedDevice
        $name = $script:ResolvedName
        $connected = Is-HocoConnected
    } catch {
        $connected = $false
        $name = $script:ResolvedName
        Write-Log "Update-TrayState error: $($_.Exception.Message)"
    }
    if (-not $name) { $name = 'HOCO' }
    if ($connected) {
        $notify.Icon = $script:iconConnected.Icon
        $notify.Text = "${name}: подключено"
        $script:menuToggle.Text = "Отключить $name ($($script:HotKeyLabel))"
    } else {
        $notify.Icon = $script:iconDisconnected.Icon
        $parent = Get-HocoParent
        if (-not $parent) {
            $notify.Text = "${name}: не найдено"
        } else {
            $notify.Text = "${name}: отключено"
        }
        $script:menuToggle.Text = "Подключить $name ($($script:HotKeyLabel))"
    }
}

function Show-Balloon([string]$title, [string]$text, [System.Windows.Forms.ToolTipIcon]$iconType) {
    $notify.BalloonTipTitle = $title
    $notify.BalloonTipText  = $text
    $notify.BalloonTipIcon  = $iconType
    $notify.ShowBalloonTip(3000)
}

$script:busy = $false

function Do-Toggle {
    if ($script:busy) { return }
    $script:busy = $true
    try {
        $script:menuToggle.Enabled = $false
        Update-ResolvedDevice -Force
        $name = $script:ResolvedName
        if (-not $name) { $name = 'HOCO' }
        $wasConnected = Is-HocoConnected

        # Сразу показываем, что идёт переключение.
        $notify.Icon = $script:iconDisconnected.Icon
        if ($wasConnected) {
            $notify.Text = "${name}: отключаю..."
        } else {
            $notify.Text = "${name}: подключаю..."
        }
        [System.Windows.Forms.Application]::DoEvents()

        if ($wasConnected) {
            Disconnect-Hoco
            Start-Sleep -Milliseconds 300
            Update-TrayState
            Show-Balloon $name "Отключено." ([System.Windows.Forms.ToolTipIcon]::Info)
            Write-Log "Toggle: disconnected $name"
        } else {
            Connect-Hoco
            # Ждём появления аудиоэндпоинта (Windows может подключать устройство несколько секунд).
            $deadline = (Get-Date).AddSeconds(6)
            $connected = $false
            do {
                Start-Sleep -Milliseconds 500
                [System.Windows.Forms.Application]::DoEvents()
                $connected = Is-HocoConnected
            } while (-not $connected -and (Get-Date) -lt $deadline)
            Update-TrayState
            if ($connected) {
                Show-Balloon $name "Подключено." ([System.Windows.Forms.ToolTipIcon]::Info)
                Write-Log "Toggle: connected $name"
            } else {
                $parent = Get-HocoParent
                if ($parent -and $parent.Status -eq 'OK') {
                    Show-Balloon $name "PnP-устройства включены, но аудиосвязь не появилась. Проверьте, что наушники включены и рядом." ([System.Windows.Forms.ToolTipIcon]::Warning)
                    Write-Log "Toggle: PnP enabled but no audio endpoint for $name ($($script:ResolvedMac))"
                } else {
                    Show-Balloon $name "Не удалось подключить. Проверьте, что наушники включены и рядом." ([System.Windows.Forms.ToolTipIcon]::Warning)
                    Write-Log "Toggle: connect failed for $name ($($script:ResolvedMac))"
                }
            }
        }
    } catch {
        $name = $script:ResolvedName
        if (-not $name) { $name = 'HOCO' }
        Show-Balloon $name ("Ошибка: " + $_.Exception.Message) ([System.Windows.Forms.ToolTipIcon]::Error)
        Write-Log "Toggle error: $($_.Exception.Message)"
    } finally {
        $script:menuToggle.Enabled = $true
        $script:busy = $false
        try { Update-TrayState } catch {}
    }
}

# Контекстное меню
$menu = New-Object System.Windows.Forms.ContextMenuStrip

$script:menuToggle = New-Object System.Windows.Forms.ToolStripMenuItem
$script:menuToggle.Text = "Переключить ($($script:HotKeyLabel))"
$script:menuToggle.add_Click({ Do-Toggle })
$menu.Items.Add($script:menuToggle) | Out-Null

$menuStatus = New-Object System.Windows.Forms.ToolStripMenuItem
$menuStatus.Text = "Обновить статус"
$menuStatus.add_Click({ Update-TrayState })
$menu.Items.Add($menuStatus) | Out-Null

$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null

$menuExit = New-Object System.Windows.Forms.ToolStripMenuItem
$menuExit.Text = "Выход"
$menuExit.add_Click({
    $timer.Stop()
    $notify.Visible = $false
    $notify.Dispose()
    $menu.Dispose()
    try { $script:iconConnected.Icon.Dispose() } catch {}
    try { $script:iconDisconnected.Icon.Dispose() } catch {}
    try { $script:iconConnected.Bitmap.Dispose() } catch {}
    try { $script:iconDisconnected.Bitmap.Dispose() } catch {}
    if ($script:hotKeyForm -ne $null) {
        try { $script:hotKeyForm.Close() } catch {}
        try { $script:hotKeyForm.Dispose() } catch {}
    }
    $appContext.ExitThread()
})
$menu.Items.Add($menuExit) | Out-Null

$notify.ContextMenuStrip = $menu

# Левый щелчок — переключение
$notify.add_MouseClick({
    param($sender, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        Do-Toggle
    }
})

# Таймер обновления статуса (на случай внешних изменений)
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.add_Tick({ Update-TrayState })
$timer.Start()

# Инициализация
Update-ResolvedDevice -Force
Update-TrayState
$resolvedName = $script:ResolvedName
if (-not $resolvedName) { $resolvedName = 'HOCO' }
$resolvedMac = $script:ResolvedMac
if ($resolvedMac) {
    Write-Log "Tray started for $resolvedName ($resolvedMac)"
    Show-Balloon $resolvedName "Значок запущен ($resolvedName). Левый щелчок или $($script:HotKeyLabel) — подключить/отключить." ([System.Windows.Forms.ToolTipIcon]::Info)
} else {
    Write-Log "Tray started, no HOCO device found"
    Show-Balloon "HOCO" "Значок запущен, но устройство HOCO не найдено. Проверьте сопряжение Bluetooth." ([System.Windows.Forms.ToolTipIcon]::Warning)
}

# --- Глобальная горячая клавиша ---
$script:hotKeyForm = $null
if ($script:HotKeyEnabled) {
    try {
        if (-not ("HocoHotKeyForm" -as [type])) {
            Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;
public class HocoHotKeyForm : Form {
    [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    public Action OnHotKey;
    public int HotKeyId = 1;
    public uint Modifiers = 0;
    public uint Vk = 0;
    public string HotKeyLabel = "";
    protected override void OnLoad(EventArgs e) {
        base.OnLoad(e);
        this.ShowInTaskbar = false;
        this.Visible = false;
        this.Opacity = 0;
        this.FormBorderStyle = FormBorderStyle.None;
        this.Width = 0;
        this.Height = 0;
        bool ok = RegisterHotKey(this.Handle, HotKeyId, Modifiers, Vk);
        if (!ok) {
            MessageBox.Show("Не удалось зарегистрировать горячую клавишу " + HotKeyLabel + ". Возможно, она уже занята другой программой.", "HOCO", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }
    protected override void WndProc(ref Message m) {
        const int WM_HOTKEY = 0x0312;
        if (m.Msg == WM_HOTKEY && m.WParam.ToInt32() == HotKeyId) {
            if (OnHotKey != null) OnHotKey();
        }
        base.WndProc(ref m);
    }
    protected override void OnFormClosing(FormClosingEventArgs e) {
        try { UnregisterHotKey(this.Handle, HotKeyId); } catch {}
        base.OnFormClosing(e);
    }
}
"@
        }
        $hk = New-Object HocoHotKeyForm
        $hk.HotKeyId = 1
        $hk.Modifiers = [uint32]$script:HotKeyModifiers
        $hk.Vk = [uint32]$script:HotKeyVk
        $hk.HotKeyLabel = $script:HotKeyLabel
        $hk.OnHotKey = { Do-Toggle }
        $hk.Show()
        $hk.Hide()
        $script:hotKeyForm = $hk
    } catch {
        Show-Balloon $resolvedName ("Горячая клавиша не зарегистрирована: " + $_.Exception.Message) ([System.Windows.Forms.ToolTipIcon]::Warning)
        Write-Log "Hotkey registration error: $($_.Exception.Message)"
    }
}

# Контекст приложения (без формы)
$appContext = New-Object System.Windows.Forms.ApplicationContext
[System.Windows.Forms.Application]::Run($appContext)

# Очистка после выхода
if ($mutex) {
    try { $mutex.ReleaseMutex() } catch {}
    try { $mutex.Dispose() } catch {}
}
