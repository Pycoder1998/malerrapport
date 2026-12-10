@echo off
REM Startet den Malerrapport-Sync unsichtbar im Hintergrund.
REM Verknuepfung davon in shell:startup legen -> startet bei jeder Anmeldung.
cd /d "%~dp0"
start "" pythonw pc_sync.py
