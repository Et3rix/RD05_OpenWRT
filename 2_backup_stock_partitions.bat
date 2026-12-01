@echo off
chcp 65001 >nul
setlocal EnableExtensions

title Xiaomi RD05 - Бэкап заводских разделов по SSH

set "BASE_DIR=%~dp0"
set "ASKPASS_CMD=%TEMP%\rd05_askpass_%RANDOM%_%RANDOM%.cmd"

echo ===========================================================================
echo   Xiaomi Mi Router 4A Gigabit (RD05) - Бэкап разделов SPI NOR по SSH
echo   (boot, nvram, bdata, factory, crash)
echo ===========================================================================
echo.

where ssh >nul 2>&1
if errorlevel 1 (
    echo [ОШИБКА] Не найден встроенный OpenSSH ^(ssh.exe^).
    goto :fail
)

set "ROUTER_IP="
set /p "ROUTER_IP=Введите IP роутера [Enter = 192.168.31.1 (сток) или 192.168.1.1 (OpenWrt)]: "
if "%ROUTER_IP%"=="" set "ROUTER_IP=192.168.31.1"

set "RD05_SSH_PASS="
set /p "RD05_SSH_PASS=Введите пароль SSH для root@%ROUTER_IP% (Enter если без пароля): "

>"%ASKPASS_CMD%" echo @powershell -NoProfile -Command "[Console]::Out.WriteLine($env:RD05_SSH_PASS)"
set "SSH_ASKPASS=%ASKPASS_CMD%"
set "SSH_ASKPASS_REQUIRE=force"
set "DISPLAY=1"
set "SSH_OPTS=-o LogLevel=ERROR -o ConnectTimeout=8 -o NumberOfPasswordPrompts=1 -o StrictHostKeyChecking=no -o UserKnownHostsFile=NUL -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa -o KexAlgorithms=+diffie-hellman-group14-sha1,diffie-hellman-group1-sha1"

echo.
echo Проверка связи и таблицы /proc/mtd...
ssh %SSH_OPTS% root@%ROUTER_IP% "cat /proc/mtd"
if errorlevel 1 (
    echo [ОШИБКА] Не удалось подключиться к root@%ROUTER_IP%.
    goto :fail
)

for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "Get-Date -Format 'yyyyMMdd_HHmmss'"`) do set "BK_STAMP=%%T"
set "BK_DIR=%BASE_DIR%backup\RD05_%BK_STAMP%"
mkdir "%BK_DIR%" >nul 2>&1

echo.
for %%P in (boot nvram bdata factory crash) do (
    echo   Считывание %%P...
    ssh %SSH_OPTS% root@%ROUTER_IP% "for M in $(awk -F: '/\042%%P\042/{print $1; exit}' /proc/mtd); do dd if=/dev/$M bs=65536 2>/dev/null; done" > "%BK_DIR%\%%P.bin"
    if errorlevel 1 (
        echo [ОШИБКА] Не удалось считать %%P!
        goto :fail
    )
)

powershell -NoProfile -Command "Get-ChildItem '%BK_DIR%\*.bin' | ForEach-Object { $h=(Get-FileHash -Algorithm MD5 $_.FullName).Hash.ToLower(); '{0}  {1,8} B  {2}' -f $h, $_.Length, $_.Name } | Set-Content -Encoding UTF8 '%BK_DIR%\md5sums.txt'; Get-Content '%BK_DIR%\md5sums.txt'"

echo.
echo [ГОТОВО] Все заводские разделы сохранены в: %BK_DIR%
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
