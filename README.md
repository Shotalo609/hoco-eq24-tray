# HOCO EQ24 — быстрое подключение/отключение (значок в трее)

Небольшая утилита для Windows 10/11: значок в области уведомлений, который одним щелчком (или горячей клавишей) подключает и отключает Bluetooth-наушники **HOCO EQ24**.

Работает без сторонних программ — только PowerShell и встроенные компоненты Windows.

## Возможности

- Значок в трее: зелёный — подключено, серый — отключено.
- Левый щелчок по значку — переключить подключение/отключение.
- Глобальная горячая клавиша: `Ctrl+Alt+H`.
- Контекстное меню (правый щелчок): переключить, обновить статус, выход.
- Всплывающие уведомления о результате.
- Автозапуск при входе в Windows (через задачу планировщика).
- Одиночный экземпляр (повторный запуск не создаёт второй значок).

## Как это работает

Скрипт находит Bluetooth-устройство `HOCO EQ24` по MAC-адресу (`0C7C24FE4738`) и переключает состояние его PnP-устройств (родительский узел и профили A2DP/HFP/AVRCP):

- **Отключить** — отключает дочерние профили, затем родительский узел.
- **Подключить** — включает родительский узел, затем дочерние профили.

Для этого нужны права администратора.

## Требования

- Windows 10/11
- PowerShell 5.1 (встроен в Windows)
- Сопряжённые Bluetooth-наушники HOCO EQ24
- Права администратора (для включения/отключения устройств)

## Установка

1. Скопируйте папку в удобное место, например:

   ```text
   C:\Users\<Имя>\Tools\HOCO-EQ24\
   ```

2. Создайте задачу планировщика (запуск от имени администратора, без UAC):

   ```powershell
   $script = "C:\Users\<Имя>\Tools\HOCO-EQ24\HOCO-EQ24-Tray.ps1"
   $action = New-ScheduledTaskAction -Execute "powershell.exe" `
     -Argument "-NoProfile -ExecutionPolicy Bypass -Sta -WindowStyle Hidden -File `"$script`""
   $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
   $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Highest
   $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
     -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
   Register-ScheduledTask -TaskName "HOCO-EQ24-Tray" -Action $action -Trigger $trigger `
     -Principal $principal -Settings $settings -Force
   ```

3. (Необязательно) Создайте ярлык на рабочем столе для ручного запуска:

   ```powershell
   $desktop = [Environment]::GetFolderPath('Desktop')
   $wsh = New-Object -ComObject WScript.Shell
   $lnk = $wsh.CreateShortcut((Join-Path $desktop 'HOCO EQ24.lnk'))
   $lnk.TargetPath = 'C:\Windows\System32\schtasks.exe'
   $lnk.Arguments = '/Run /TN "HOCO-EQ24-Tray"'
   $lnk.IconLocation = 'C:\Windows\System32\fsquirt.exe,0'
   $lnk.Save()
   ```

4. Запустите задачу:

   ```powershell
   Start-ScheduledTask -TaskName "HOCO-EQ24-Tray"
   ```

## Использование

- **Левый щелчок** по значку в трее — подключить/отключить.
- **Правый щелчок** — меню.
- **`Ctrl+Alt+H`** — глобальная горячая клавиша (работает из любого приложения).

### Ручной запуск из командной строки

Переключить без запуска трея:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Users\<Имя>\Tools\HOCO-EQ24\HOCO-EQ24-Tray.ps1" -ToggleOnly
```

## Настройка

В начале файла `HOCO-EQ24-Tray.ps1`:

| Переменная | Назначение | Значение по умолчанию |
|---|---|---|
| `$script:DeviceMac` | MAC-адрес наушников | `0C7C24FE4738` |
| `$script:DeviceName` | Имя устройства | `HOCO EQ24` |
| `$script:HotKeyModifiers` | Модификаторы горячей клавиши (Alt=1, Ctrl=2, Shift=4, Win=8) | `3` (Ctrl+Alt) |
| `$script:HotKeyVk` | Код клавиши | `0x48` (H) |
| `$script:HotKeyLabel` | Подпись клавиши в меню | `Ctrl+Alt+H` |

Если у вас другая модель наушников — замените `DeviceMac` и `DeviceName` на свои (MAC можно посмотреть в свойствах Bluetooth-устройства или через `Get-PnpDevice -Class Bluetooth`).

## Удаление

```powershell
Stop-ScheduledTask -TaskName "HOCO-EQ24-Tray" -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName "HOCO-EQ24-Tray" -Confirm:$false
Remove-Item "C:\Users\<Имя>\Tools\HOCO-EQ24" -Recurse -Force
# Удалите ярлык HOCO EQ24.lnk с рабочего стола, если создавали
```

## Ограничения

- Скрипт рассчитан на Windows 10/11 и PowerShell 5.1.
- Нужны права администратора (переключение PnP-устройств).
- Переключение выполняется через отключение/включение PnP-устройств, а не через «мягкий» Bluetooth-disconnect API Windows; на практике это надёжнее, но занимает 1–4 секунды.
- Для подключения наушники должны быть включены и находиться в зоне действия адаптера.

## Лицензия

MIT
