@echo off
chcp 65001 >nul
setlocal EnableExtensions

title Xiaomi RD05 - Обновление уже установленной OpenWrt (sysupgrade.bin)

set "BASE_DIR=%~dp0"
set "IMG_SYSUP=%BASE_DIR%images\openwrt-rd05-sysupgrade.bin"
set "ASKPASS_CMD=%TEMP%\rd05_askpass_%RANDOM%_%RANDOM%.cmd"

echo ===========================================================================
echo   Xiaomi RD05 - Нативное обновление OpenWrt через sysupgrade.bin по SSH
echo   (подходит для роутеров с уже установленной релизной OpenWrt, где mtd6/7=0xc00)
echo ===========================================================================
echo.

if not exist "%IMG_SYSUP%" (
    echo [ОШИБКА] Не найден файл: %IMG_SYSUP%
    goto :fail
)

for /f "usebackq tokens=1,2 delims==" %%A in (`powershell -NoProfile -Command "$d=[IO.File]::ReadAllBytes('%IMG_SYSUP%'); if([Text.Encoding]::ASCII.GetString($d,0,4) -ne 'cs6c'){exit 2}; if([Text.Encoding]::ASCII.GetString($d,0x2f0000,4) -ne 'hsqs'){exit 3}; Write-Output ('S_MD5='+(Get-FileHash -Algorithm MD5 '%IMG_SYSUP%').Hash.ToLower()); Write-Output ('S_SZ='+$d.Length)"`) do set "%%A=%%B"
if errorlevel 1 (
    echo [ОШИБКА] Повреждён sysupgrade.bin!
    goto :fail
)
echo   sysupgrade.bin : %S_SZ% Б  MD5=%S_MD5%  ^(cs6c + hsqs@0x2f0000 OK^)
echo.

set "ROUTER_IP="
set /p "ROUTER_IP=Введите IP роутера OpenWrt [Enter = 192.168.1.1]: "
if "%ROUTER_IP%"=="" set "ROUTER_IP=192.168.1.1"

set "RD05_SSH_PASS="
set /p "RD05_SSH_PASS=Введите пароль SSH для root@%ROUTER_IP% (Enter если без пароля / по ключу): "

>"%ASKPASS_CMD%" echo @powershell -NoProfile -Command "[Console]::Out.WriteLine($env:RD05_SSH_PASS)"
set "SSH_ASKPASS=%ASKPASS_CMD%"
set "SSH_ASKPASS_REQUIRE=force"
set "DISPLAY=1"
set "SSH_OPTS=-o LogLevel=ERROR -o ConnectTimeout=8 -o NumberOfPasswordPrompts=1 -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL"

echo.
echo [1/3] Проверка прав записи kernel/rootfs на роутере...
ssh %SSH_OPTS% root@%ROUTER_IP% "F6=$(cat /sys/class/mtd/mtd6/flags 2>/dev/null); F7=$(cat /sys/class/mtd/mtd7/flags 2>/dev/null); echo mtd6=$F6 mtd7=$F7; test x$F6 = x0xc00 && test x$F7 = x0xc00"
if errorlevel 1 (
    echo [ОШИБКА] Разделы mtd6/mtd7 закрыты на запись ^(старая сборка OpenWrt^) или нет связи с роутером.
    goto :fail
)

echo.
echo [2/3] Загрузка sysupgrade.bin в /tmp/sysupgrade.bin и проверка MD5...
ssh %SSH_OPTS% root@%ROUTER_IP% "cat > /tmp/sysupgrade.bin && md5sum /tmp/sysupgrade.bin" < "%IMG_SYSUP%"
if errorlevel 1 goto :fail

set "KEEP="
set /p "KEEP=Сохранить текущие настройки OpenWrt? [Y = сохранить / N = сбросить] (Enter=Y): "
if /i "%KEEP%"=="N" (
    set "SYSUP_FLAGS=-n -v"
    echo   Режим: ЧИСТАЯ перепрошивка со сбросом настроек ^(sysupgrade -n -v^)
) else (
    set "SYSUP_FLAGS=-v"
    echo   Режим: Обновление с СОХРАНЕНИЕМ настроек ^(sysupgrade -v^)
)

set "CONFIRM="
set /p "CONFIRM=Введите YES для запуска sysupgrade: "
if /i not "%CONFIRM%"=="YES" (
    ssh %SSH_OPTS% root@%ROUTER_IP% "rm -f /tmp/sysupgrade.bin" >nul 2>&1
    echo Отменено пользователем.
    goto :cleanup_ok
)

echo.
echo [3/3] Запуск sysupgrade %SYSUP_FLAGS% /tmp/sysupgrade.bin ...
ssh %SSH_OPTS% root@%ROUTER_IP% "GOT=$(md5sum /tmp/sysupgrade.bin | awk '{print $1}'); test x$GOT = x%S_MD5% || { echo MD5_MISMATCH; exit 1; }; sysupgrade %SYSUP_FLAGS% /tmp/sysupgrade.bin"

echo.
echo Команда sysupgrade передана роутеру. Подождите ~2 минуты до перезагрузки.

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
