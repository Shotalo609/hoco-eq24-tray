# HOCO — быстрое подключение/отключение Bluetooth-наушников (значок в трее)

Небольшая утилита для Windows 10/11: значок в области уведомлений, который одним щелчком (или горячей клавишей) подключает и отключает Bluetooth-наушники **HOCO**.

По умолчанию скрипт автоматически находит первое сопряжённое устройство, имя которого начинается с `HOCO` (подходит для HOCO EQ24, W35 и других моделей HOCO). Можно привязать к конкретному устройству по MAC-адресу.

Работает без сторонних программ — только PowerShell и встроенные компоненты Windows.

## Возможности

- Значок в трее: зелёный — подключено (есть активный аудиоэндпоинт), серый — отключено/не найдено.
- Левый щелчок по значку — переключить подключение/отключение.
- Глобальная горячая клавиша: `Ctrl+Alt+H`.
- Контекстное меню (правый щелчок): переключить, обновить статус, выход.
- Всплывающие уведомления о результате.
- Автозапуск при входе в Windows (через задачу планировщика).
- Одиночный экземпляр (повторный запуск не создаёт второй значок).
- Автоопределение устройства HOCO по имени; ручная привязка по MAC при необходимости.
- Лог действий рядом со скриптом: `hoco-tray.log`.

## Как это работает

Скрипт находит целевое Bluetooth-устройство (авто-поиск по шаблону имени `HOCO*` или по заданному MAC) и переключает состояние его PnP-устройств (родительский узел и профили A2DP/HFP/AVRCP):

- **Отключить** — отключает дочерние профили, затем родительский узел.
- **Подключить** — включает родительский узел, затем дочерние профили, ждёт появления аудиоэндпоинта.

Для этого нужны права администратора.

Статус «подключено» определяется по наличию активного аудиоэндпоинта устройства (а не только по состоянию PnP-узла), чтобы не показывать ложное подключение.

## Требования

- Windows 10/11
- PowerShell 5.1 (встроен в Windows)
- Сопряжённые Bluetooth-наушники HOCO (или другое устройство при ручной настройке)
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
   $lnk = $wsh.CreateShortcut((Join-Path $desktop 'HOCO.lnk'))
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
| `$script:DeviceMac` | MAC-адрес конкретного устройства (12 hex без двоеточий). Пусто = авто-поиск | `''` |
| `$script:DeviceName` | Отображаемое имя. Пусто = имя найденного устройства | `''` |
| `$script:DeviceNamePattern` | Шаблон авто-поиска по имени Bluetooth-устройства | `HOCO*` |
| `$script:HotKeyModifiers` | Модификаторы горячей клавиши (Alt=1, Ctrl=2, Shift=4, Win=8) | `3` (Ctrl+Alt) |
| `$script:HotKeyVk` | Код клавиши | `0x48` (H) |
| `$script:HotKeyLabel` | Подпись клавиши в меню | `Ctrl+Alt+H` |

### Как сделать привязку к конкретной модели

- **Авто-режим (по умолчанию):** оставьте `$script:DeviceMac = ''`. Скрипт найдёт первое устройство, имя которого подходит под `HOCO*`.
- **Конкретное устройство:** укажите MAC, например `$script:DeviceMac = '0C7C24FE4738'`. MAC можно посмотреть в свойствах Bluetooth-устройства или командой:

  ```powershell
  Get-PnpDevice -Class Bluetooth | Where-Object { $_.FriendlyName -like '*HOCO*' } | Select-Object FriendlyName, InstanceId
  ```

- **Не HOCO:** можно задать свой шаблон имени (`$script:DeviceNamePattern = 'Sony*'`) или конкретный MAC. Скрипт рассчитан в первую очередь на HOCO, но механизм переключения PnP одинаковый для большинства Bluetooth-наушников.

## Удаление

```powershell
Stop-ScheduledTask -TaskName "HOCO-EQ24-Tray" -ErrorAction SilentlyContinue
Unregister-ScheduledTask -TaskName "HOCO-EQ24-Tray" -Confirm:$false
Remove-Item "C:\Users\<Имя>\Tools\HOCO-EQ24" -Recurse -Force
# Удалите ярлык HOCO.lnk с рабочего стола, если создавали
```

## Ограничения

- Скрипт рассчитан на Windows 10/11 и PowerShell 5.1.
- Нужны права администратора (переключение PnP-устройств).
- Переключение выполняется через отключение/включение PnP-устройств, а не через «мягкий» Bluetooth-connect API Windows. Это обычно надёжнее для «зависших» подключений, но не гарантирует установку радиосоединения, если наушники выключены/вне радиуса/подключены к другому устройству.
- После команды подключения скрипт ждёт появления аудиоэндпоинта до ~6 секунд; если его нет, показывает предупреждение.
- При нескольких сопряжённых устройствах HOCO в авто-режиме выбирается подключённое/присутствующее; для однозначности лучше задать `DeviceMac`.
- Лог пишется в `hoco-tray.log` рядом со скриптом.

## Лицензия

MIT
