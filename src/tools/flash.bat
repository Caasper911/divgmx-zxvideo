@echo off
rem divgmx-zxvideo: program the DivGMX board over JTAG with the Quartus Programmer (quartus_pgm), Windows.
rem The files sit next to this script (the kit of "make kit", see README.txt).
rem
rem   flash.bat          write the flash (.jic; the card starts with it after every power-on)
rem   flash.bat load     load the FPGA only (.sof, until power-off), flash untouched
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

if "%~1"=="" (set "OP=pvi;divgmx_zxvideo.jic"
) else if /i "%~1"=="load" (set "OP=p;divgmx_zxvideo.sof"
) else (
	echo usage: flash.bat [load]
	goto fail
)

"%PGM%" -c "%CABLE%" -m JTAG -o "%OP%"
if errorlevel 1 (
	echo.
	echo FAILED: see the messages above
	goto fail
)
echo.
if /i "%~1"=="load" (echo Done: the FPGA runs the new bitstream until power-off) else (echo Done: power-cycle the board to start from the flash)
pause
exit /b 0

:fail
pause
exit /b 1
