# HOCO EQ24 — значок в области уведомлений для быстрого подключения/отключения.
# Запускать с правами администратора (нужно для включения/отключения устройства).
# Рекомендуемый запуск: powershell.exe -Sta -WindowStyle Hidden -ExecutionPolicy Bypass -File "...\HOCO-EQ24-Tray.ps1"

param(
    [switch]$ToggleOnly
)

$ErrorActionPreference = 'Stop'

$script:DevicePattern = 'BTHENUM\DEV_0C7C24FE4738*'
$script:DeviceMac     = '0C7C24FE4738'
$script:DeviceName    = 'HOCO EQ24'
$script:AppId         = 'HOCO-EQ24-Tray-Artem'

# Горячая клавиша (глобальная). По умолчанию: Ctrl+Alt+H.
$script:HotKeyEnabled   = $true
$script:HotKeyModifiers = 3      # MOD_ALT(1) + MOD_CONTROL(2). Добавьте MOD_SHIFT(4) при желании.
$script:HotKeyVk        = 0x48   # Клавиша H. Примеры: 0x42=B, 0x48=H, 0x4A=J.
$script:HotKeyLabel     = 'Ctrl+Alt+H'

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
            "Запустите ярлык от имени администратора (или через задачу планировщика HOCO-EQ24-Tray).",
            "HOCO EQ24",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        ) | Out-Null
    } catch {}
    exit 1
}

# --- Одиночный запуск (мьютекс) ---
$createdNew = $false
$mutex = $null
$gotMutex = $false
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
    # Уже запущен другой экземпляр.
    try { $mutex.Dispose() } catch {}
    exit 0
}

function Get-HocoDevices {
    # Только реальные устройства наушников (BTHENUM/BTHHFENUM) по MAC/имени.
    # AudioEndpoint (SWD\MMDEVAPI) не трогаем — они следуют за профилями сами.
    # Призрачные дубликаты ("Unknown") пропускаем.
    $all = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object {
        $_.Status -ne 'Unknown' -and
        $_.Class -ne 'AudioEndpoint' -and
        ($_.InstanceId -match $script:DeviceMac -or $_.FriendlyName -like "*$($script:DeviceName)*")
    })
    if ($all.Count -eq 0) {
        # Запасной вариант: ищем без PresentOnly (устройство может быть скрыто после отключения).
        $all = @(Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object {
            $_.Status -ne 'Unknown' -and
            $_.Class -ne 'AudioEndpoint' -and
            ($_.InstanceId -match $script:DeviceMac -or $_.FriendlyName -like "*$($script:DeviceName)*")
        })
    }
    return $all
}

function Get-HocoParent {
    $d = Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like $script:DevicePattern -and $_.Status -ne 'Unknown' } |
        Select-Object -First 1
    return $d
}

function Is-HocoConnected {
    $parent = Get-HocoParent
    if (-not $parent) { return $false }
    return ($parent.Status -eq 'OK')
}

function Connect-Hoco {
    $devices = Get-HocoDevices
    $parent = @($devices | Where-Object { $_.InstanceId -like $script:DevicePattern })
    $others = @($devices | Where-Object { $_.InstanceId -notlike $script:DevicePattern })

    if ($parent.Count -eq 0 -and $others.Count -eq 0) {
        throw "Устройство '$($script:DeviceName)' не найдено."
    }

    # Сначала родительский узел.
    foreach ($d in $parent) {
        if ($d.Status -ne 'OK') {
            try { Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop | Out-Null } catch {}
        }
    }
    Start-Sleep -Milliseconds 200

    # Перечитываем дочерние и включаем.
    $devices2 = Get-HocoDevices
    $others2 = @($devices2 | Where-Object { $_.InstanceId -notlike $script:DevicePattern })
    foreach ($d in $others2) {
        if ($d.Status -ne 'OK') {
            try { Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop | Out-Null } catch {}
        }
    }
}

function Disconnect-Hoco {
    $devices = Get-HocoDevices
    if (-not $devices -or $devices.Count -eq 0) {
        throw "Устройство '$($script:DeviceName)' не найдено."
    }

    $parent = @($devices | Where-Object { $_.InstanceId -like $script:DevicePattern })
    $others = @($devices | Where-Object { $_.InstanceId -notlike $script:DevicePattern })

    # Сначала дочерние профили, потом родительский узел.
    foreach ($d in $others) {
        if ($d.Status -eq 'OK') {
            try { Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop | Out-Null } catch {}
        }
    }
    foreach ($d in $parent) {
        if ($d.Status -eq 'OK') {
            try { Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop | Out-Null } catch {}
        }
    }
}

function Toggle-Hoco {
    if (Is-HocoConnected) {
        Disconnect-Hoco
        Start-Sleep -Milliseconds 200
        return 'DISCONNECTED'
    } else {
        Connect-Hoco
        Start-Sleep -Milliseconds 800
        return 'CONNECTED'
    }
}

if ($ToggleOnly) {
    try {
        $result = Toggle-Hoco
        Write-Output $result
        try { $mutex.ReleaseMutex() } catch {}
        $mutex.Dispose()
        exit 0
    } catch {
        Write-Error $_.Exception.Message
        try { $mutex.ReleaseMutex() } catch {}
        $mutex.Dispose()
        exit 1
    }
}

# --- Режим значка в трее ---
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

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

    # Буква B
    $font = New-Object System.Drawing.Font('Segoe UI', 14, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
    $rect = New-Object System.Drawing.RectangleF(0, 1, 32, 32)
    $g.DrawString('B', $font, $brushFg, $rect, $sf)

    $g.Dispose()
    $icon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
    return @{ Icon = $icon; Bitmap = $bmp }
}

$script:iconConnected    = New-StatusIcon -connected $true
$script:iconDisconnected = New-StatusIcon -connected $false

$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Visible = $true

function Update-TrayState {
    try {
        $connected = Is-HocoConnected
    } catch {
        $connected = $false
    }
    if ($connected) {
        $notify.Icon = $script:iconConnected.Icon
        $notify.Text = "$($script:DeviceName): подключено"
        $script:menuToggle.Text = "Отключить $($script:DeviceName)"
    } else {
        $notify.Icon = $script:iconDisconnected.Icon
        $parent = Get-HocoParent
        if (-not $parent) {
            $notify.Text = "$($script:DeviceName): не найдено"
        } else {
            $notify.Text = "$($script:DeviceName): отключено"
        }
        $script:menuToggle.Text = "Подключить $($script:DeviceName)"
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
        $wasConnected = Is-HocoConnected

        # Сразу показываем, что идёт переключение.
        $notify.Icon = $script:iconDisconnected.Icon
        if ($wasConnected) {
            $notify.Text = "$($script:DeviceName): отключаю..."
        } else {
            $notify.Text = "$($script:DeviceName): подключаю..."
        }
        [System.Windows.Forms.Application]::DoEvents()

        if ($wasConnected) {
            Disconnect-Hoco
            Update-TrayState
            Show-Balloon $script:DeviceName "Отключено." ([System.Windows.Forms.ToolTipIcon]::Info)
        } else {
            Connect-Hoco
            Update-TrayState
            if (Is-HocoConnected) {
                Show-Balloon $script:DeviceName "Подключено." ([System.Windows.Forms.ToolTipIcon]::Info)
            } else {
                Show-Balloon $script:DeviceName "Команда отправлена. Если звука нет — включите наушники и подождите пару секунд." ([System.Windows.Forms.ToolTipIcon]::Warning)
            }
        }
    } catch {
        Show-Balloon $script:DeviceName ("Ошибка: " + $_.Exception.Message) ([System.Windows.Forms.ToolTipIcon]::Error)
    } finally {
        $script:menuToggle.Enabled = $true
        $script:busy = $false
        Update-TrayState
    }
}

# Контекстное меню
$menu = New-Object System.Windows.Forms.ContextMenuStrip

$script:menuToggle = New-Object System.Windows.Forms.ToolStripMenuItem
$script:menuToggle.Text = "Переключить $($script:DeviceName) ($($script:HotKeyLabel))"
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
    $script:iconConnected.Bitmap.Dispose()
    $script:iconDisconnected.Bitmap.Dispose()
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
Update-TrayState
Show-Balloon $script:DeviceName "Значок запущен. Левый щелчок или $($script:HotKeyLabel) — подключить/отключить." ([System.Windows.Forms.ToolTipIcon]::Info)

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
            MessageBox.Show("Не удалось зарегистрировать горячую клавишу " + HotKeyLabel + ". Возможно, она уже занята другой программой.", "HOCO EQ24", MessageBoxButtons.OK, MessageBoxIcon.Warning);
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
        Show-Balloon $script:DeviceName ("Горячая клавиша не зарегистрирована: " + $_.Exception.Message) ([System.Windows.Forms.ToolTipIcon]::Warning)
    }
}

# Контекст приложения (без формы)
$appContext = New-Object System.Windows.Forms.ApplicationContext
[System.Windows.Forms.Application]::Run($appContext)

# Очистка после выхода
try { $mutex.ReleaseMutex() } catch {}
try { $mutex.Dispose() } catch {}
