@echo off
chcp 65001 >nul
setlocal EnableExtensions

title Xiaomi Mi Router 4A Gigabit (RD05) - Установка OpenWrt 24.10 со стока по SSH

set "BASE_DIR=%~dp0"
set "IMG_KERNEL=%BASE_DIR%images\openwrt-rd05-kernel-cs6c.bin"
set "IMG_ROOTFS=%BASE_DIR%images\openwrt-rd05-rootfs.bin"
set "SH_UNLOCK=%BASE_DIR%scripts\rd05_unlock_mtd.sh"
set "SH_FLASH=%BASE_DIR%scripts\rd05_flash_openwrt.sh"
set "ASKPASS_CMD=%TEMP%\rd05_askpass_%RANDOM%_%RANDOM%.cmd"

echo ===========================================================================
echo   Xiaomi Mi Router 4A Gigabit Edition (RD05) - Установка OpenWrt 24.10
echo   (ядро 6.6.114, HW-NAT 0%% sirq, Wi-Fi 2.4/5 ГГц, нативный sysupgrade)
echo ===========================================================================
echo.

where ssh >nul 2>&1
if errorlevel 1 (
    echo [ОШИБКА] Не найден встроенный OpenSSH ^(ssh.exe^).
    echo Включите "Клиент OpenSSH" в Параметрах Windows -^> Дополнительные компоненты.
    goto :fail
)

for %%F in ("%IMG_KERNEL%" "%IMG_ROOTFS%" "%SH_UNLOCK%" "%SH_FLASH%") do (
    if not exist "%%~F" (
        echo [ОШИБКА] Отсутствует файл: %%~F
        goto :fail
    )
)

echo [Проверка образов на ПК...]
for /f "usebackq tokens=1,2 delims==" %%A in (`powershell -NoProfile -Command "$k=[IO.File]::ReadAllBytes('%IMG_KERNEL%'); $r=[IO.File]::ReadAllBytes('%IMG_ROOTFS%'); if([Text.Encoding]::ASCII.GetString($k,0,4) -ne 'cs6c'){exit 2}; if([Text.Encoding]::ASCII.GetString($r,0,4) -ne 'hsqs'){exit 3}; $hl=([uint32]$k[12] -shl 24) -bor ([uint32]$k[13] -shl 16) -bor ([uint32]$k[14] -shl 8) -bor [uint32]$k[15]; $sum=0; for($i=0;$i -lt $hl;$i+=2){$hi=[int]$k[16+$i]; $lo=if($i+1 -lt $hl){[int]$k[16+$i+1]}else{0}; $sum=($sum + (($hi -shl 8) -bor $lo)) -band 0xFFFF}; if($sum -ne 0){exit 4}; Write-Output ('K_MD5='+(Get-FileHash -Algorithm MD5 '%IMG_KERNEL%').Hash.ToLower()); Write-Output ('R_MD5='+(Get-FileHash -Algorithm MD5 '%IMG_ROOTFS%').Hash.ToLower()); Write-Output ('K_SZ='+$k.Length); Write-Output ('R_SZ='+$r.Length)"`) do set "%%A=%%B"

if errorlevel 1 (
    echo [ОШИБКА] Повреждён локальный образ ^(неверная сигнатура cs6c/hsqs или контрольная сумма^)!
    goto :fail
)

echo   kernel-cs6c.bin : %K_SZ% Б  MD5=%K_MD5%  ^(cs6c OK, sum=0x0000^)
echo   rootfs.bin      : %R_SZ% Б  MD5=%R_MD5%  ^(hsqs OK^)
echo.

set "ROUTER_IP="
set /p "ROUTER_IP=Введите IP роутера [Enter = 192.168.31.1]: "
if "%ROUTER_IP%"=="" set "ROUTER_IP=192.168.31.1"

set "RD05_SSH_PASS="
set /p "RD05_SSH_PASS=Введите пароль SSH для root@%ROUTER_IP% (Enter если без пароля): "

>"%ASKPASS_CMD%" echo @powershell -NoProfile -Command "[Console]::Out.WriteLine($env:RD05_SSH_PASS)"
set "SSH_ASKPASS=%ASKPASS_CMD%"
set "SSH_ASKPASS_REQUIRE=force"
set "DISPLAY=1"
set "SSH_OPTS=-o LogLevel=ERROR -o ConnectTimeout=8 -o NumberOfPasswordPrompts=1 -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa -o KexAlgorithms=+diffie-hellman-group14-sha1,diffie-hellman-group1-sha1"

echo.
echo [Шаг 1/6] Проверка подключения SSH к root@%ROUTER_IP%...
ssh %SSH_OPTS% root@%ROUTER_IP% "echo SSH_CONN_OK && uname -a"
if errorlevel 1 (
    echo.
    echo [ОШИБКА] Не удалось подключиться по SSH к root@%ROUTER_IP%.
    echo Проверьте кабель LAN, IP-адрес, включённый SSH на стоке и правильность пароля.
    goto :fail
)

echo.
echo [Шаг 2/6] Автоматический бэкап заводских разделов (boot, nvram, bdata, factory, crash)...
for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "Get-Date -Format 'yyyyMMdd_HHmmss'"`) do set "BK_STAMP=%%T"
set "BK_DIR=%BASE_DIR%backup\RD05_%BK_STAMP%"
mkdir "%BK_DIR%" >nul 2>&1

for %%P in (boot nvram bdata factory crash) do (
    echo   Сохранение %%P...
    ssh %SSH_OPTS% root@%ROUTER_IP% "for M in $(awk -F: '/\042%%P\042/{print $1; exit}' /proc/mtd); do dd if=/dev/$M bs=65536 2>/dev/null; done" > "%BK_DIR%\%%P.bin"
    if errorlevel 1 (
        echo [ОШИБКА] Не удалось снять бэкап раздела %%P! Прошивка отменена.
        goto :fail
    )
    for %%S in ("%BK_DIR%\%%P.bin") do if %%~zS LSS 65536 (
        echo [ОШИБКА] Раздел %%P сохранился не полностью ^(%%~zS Б^)! Прошивка отменена.
        goto :fail
    )
)
echo   Бэкап сохранён в: %BK_DIR%

echo.
echo [Шаг 3/6] Загрузка и запуск скрипта разблокировки разделов записи на роутере...
ssh %SSH_OPTS% root@%ROUTER_IP% "tr -d '\r' > /tmp/rd05_unlock_mtd.sh && chmod +x /tmp/rd05_unlock_mtd.sh" < "%SH_UNLOCK%"
if errorlevel 1 (
    echo [ОШИБКА] Не удалось загрузить скрипт разблокировки!
    goto :fail
)
ssh %SSH_OPTS% root@%ROUTER_IP% "sh /tmp/rd05_unlock_mtd.sh"
if errorlevel 1 (
    echo [ОШИБКА] Разблокировка или проверка модели RD05 не пройдена! Флеш-память НЕ затронута.
    goto :fail
)

echo.
echo [Шаг 4/6] Загрузка скрипта прошивки и образов OpenWrt в ОЗУ роутера (/tmp)...
ssh %SSH_OPTS% root@%ROUTER_IP% "tr -d '\r' > /tmp/rd05_flash_openwrt.sh && chmod +x /tmp/rd05_flash_openwrt.sh" < "%SH_FLASH%"
if errorlevel 1 goto :upload_err

echo   Загрузка kernel-cs6c.bin (%K_SZ% Б)...
ssh %SSH_OPTS% root@%ROUTER_IP% "cat > /tmp/kernel.bin" < "%IMG_KERNEL%"
if errorlevel 1 goto :upload_err

echo   Загрузка rootfs.bin (%R_SZ% Б)...
ssh %SSH_OPTS% root@%ROUTER_IP% "cat > /tmp/rootfs.bin" < "%IMG_ROOTFS%"
if errorlevel 1 goto :upload_err

echo   Образы загружены в /tmp роутера.

echo.
echo ===========================================================================
echo   [Шаг 5/6] ВНИМАНИЕ! ПОДТВЕРЖДЕНИЕ ЗАПИСИ ВО ФЛЕШ-ПАМЯТЬ
echo ===========================================================================
echo   Роутер : root@%ROUTER_IP% (Xiaomi RD05 подтверждён)
echo   Бэкап  : %BK_DIR%
echo   Ядро   : openwrt-rd05-kernel-cs6c.bin  (MD5 %K_MD5%)
echo   Rootfs : openwrt-rd05-rootfs.bin       (MD5 %R_MD5%)
echo.
echo   НЕ ОТКЛЮЧАЙТЕ ПИТАНИЕ РОУТЕРА во время записи (займёт ~1.5-2 минуты)!
echo ===========================================================================
set "CONFIRM="
set /p "CONFIRM=Введите YES для начала прошивки (Enter для отмены): "
if /i not "%CONFIRM%"=="YES" (
    echo Прошивка отменена пользователем. Очищаю /tmp на роутере...
    ssh %SSH_OPTS% root@%ROUTER_IP% "rm -f /tmp/kernel.bin /tmp/rootfs.bin /tmp/rd05_unlock_mtd.sh /tmp/rd05_flash_openwrt.sh" >nul 2>&1
    goto :cleanup_ok
)

echo.
echo [Шаг 6/6] Прошивка и побайтовая проверка (mtd verify) kernel + rootfs...
echo   Пожалуйста, подождите (1.5 - 2 минуты)...
echo.
ssh %SSH_OPTS% root@%ROUTER_IP% "sh /tmp/rd05_flash_openwrt.sh %K_MD5% %R_MD5%"
if errorlevel 1 (
    echo.
    echo [ОШИБКА] Во время прошивки или верификации возникла ошибка!
    echo НЕ ПЕРЕЗАГРУЖАЙТЕ роутер по питанию, пока не проверите вывод выше!
    goto :fail
)

echo.
echo ===========================================================================
echo   ГОТОВО! OpenWrt 24.10 успешно прошит и верифицирован (mtd verify OK)!
echo ===========================================================================
echo   Роутер сейчас перезагружается в OpenWrt. Подождите 60-90 секунд.
echo   После загрузки:
echo     - Веб-интерфейс LuCI : http://192.168.1.1  (логин root, без пароля)
echo     - SSH                : ssh root@192.168.1.1
echo     - Бэкап стока        : %BK_DIR%
echo ===========================================================================
goto :cleanup_ok

:upload_err
echo [ОШИБКА] Сбой при загрузке файлов в /tmp роутера. Флеш-память НЕ затронута.
goto :fail

:cleanup_ok
if exist "%ASKPASS_CMD%" del /f /q "%ASKPASS_CMD%" >nul 2>&1
set "RD05_SSH_PASS="
echo.
pause
exit /b 0

:fail
if exist "%ASKPASS_CMD%" del /f /q "%ASKPASS_CMD%" >nul 2>&1
set "RD05_SSH_PASS="
echo.
pause
exit /b 1
