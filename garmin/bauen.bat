@echo off
rem ==========================================================================
rem bauen.bat - baut das Datenfeld OsmoLink fuer ein Geraet.
rem Aufruf:   bauen.bat fenix847mm      (Geraete-ID aus datenfeld\manifest.xml)
rem           bauen.bat edge1050
rem Ergebnis: bin\<Geraet>\OSMOLINK.PRG  (kurzer Name ist Pflicht, sonst
rem           loescht das Geraet die Datei ohne Meldung)
rem Braucht:  Connect IQ SDK (ueber den SDK Manager installiert) und den
rem           Schluessel %USERPROFILE%\.osmolink\garmin_developer_key.der
rem ACHTUNG:  Dieses Skript wurde geschrieben, bevor das SDK installiert war.
rem           Es ist noch nicht ausprobiert.
rem ==========================================================================
setlocal
set "HIER=%~dp0"
set "GERAET=%~1"
if "%GERAET%"=="" (
    echo Bitte eine Geraete-ID angeben, z. B.:  bauen.bat fenix847mm
    exit /b 1
)
set "KEY=%USERPROFILE%\.osmolink\garmin_developer_key.der"
if not exist "%KEY%" (
    echo Schluessel fehlt: %KEY%
    exit /b 1
)
set "CFG=%APPDATA%\Garmin\ConnectIQ\current-sdk.cfg"
if not exist "%CFG%" (
    echo Connect IQ SDK nicht gefunden. Bitte zuerst den SDK Manager einrichten ^(siehe README.md^).
    exit /b 1
)
set /p SDK=<"%CFG%"
if not exist "%HIER%bin\%GERAET%" mkdir "%HIER%bin\%GERAET%"
call "%SDK%\bin\monkeyc.bat" -f "%HIER%datenfeld\monkey.jungle" -o "%HIER%bin\%GERAET%\OSMOLINK.PRG" -y "%KEY%" -d %GERAET% -r -w
if errorlevel 1 (
    echo.
    echo FEHLER beim Bauen.
    exit /b 1
)
echo.
echo Fertig: %HIER%bin\%GERAET%\OSMOLINK.PRG
