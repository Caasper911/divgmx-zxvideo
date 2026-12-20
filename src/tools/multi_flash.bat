@echo off
rem divgmx multi: program the DivGMX board over JTAG with the Quartus Programmer (quartus_pgm), Windows.
rem The files sit next to this script (the kit of "make multi-kit", see README.txt).
rem
rem   flash.bat          write the flash (.jic; the card starts with it after every power-on)
rem
rem quartus_pgm: %QUARTUS_PGM% if set, else from PATH, else %QUARTUS_ROOTDIR%\bin64 or \bin.
rem Cable: %CABLE% if set, else "USB-Blaster" (list the cables: quartus_pgm -l).

setlocal
cd /d "%~dp0"

set "PGM=%QUARTUS_PGM%"
if not defined PGM (
	where quartus_pgm >nul 2>&1 && set "PGM=quartus_pgm"
)
if not defined PGM if defined QUARTUS_ROOTDIR (
	if exist "%QUARTUS_ROOTDIR%\bin64\quartus_pgm.exe" (set "PGM=%QUARTUS_ROOTDIR%\bin64\quartus_pgm.exe"
	) else if exist "%QUARTUS_ROOTDIR%\bin\quartus_pgm.exe" set "PGM=%QUARTUS_ROOTDIR%\bin\quartus_pgm.exe"
)
if not defined PGM (
	echo quartus_pgm not found: put its folder into PATH or set QUARTUS_PGM=path\quartus_pgm.exe
	goto fail
)
if not defined CABLE set "CABLE=USB-Blaster"

set "OP=pvi;divgmx_multi.jic"

"%PGM%" -c "%CABLE%" -m JTAG -o "%OP%"
if errorlevel 1 (
	echo.
	echo FAILED: see the messages above
	goto fail
)
echo.
echo Done: power-cycle the board to start from the flash
pause
exit /b 0

:fail
pause
exit /b 1
