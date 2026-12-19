@echo off
cd /d "%~dp0"
echo OsmoLink - automatischer Test
echo Kamera einschalten, Mimo am Handy schliessen.
echo Wenn die Kamera einen Code zeigt: auf der Kamera bestaetigen.
echo.
".venv\Scripts\python.exe" auto_test.py
echo.
echo Fertig. Fenster mit einer Taste schliessen.
pause >nul
