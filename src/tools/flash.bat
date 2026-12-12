@echo off
rem divgmx-zxvideo: program the DivGMX board over JTAG (USB Blaster + openocd), Windows.
rem The files sit next to this script (the kit of "make kit", see README.txt).
rem
rem   flash.bat          write the flash (the card starts with it after every power-on)
rem   flash.bat load     load the FPGA only (until power-off), fast, flash untouched
rem
rem openocd: %OPENOCD% if set, else openocd\bin\openocd.exe next to this script, else openocd from PATH.

setlocal
cd /d "%~dp0"

set "OCD=%OPENOCD%"
if not defined OCD if exist "openocd\bin\openocd.exe" set "OCD=openocd\bin\openocd.exe"
if not defined OCD (
	where openocd >nul 2>&1 || (
		echo openocd not found: put it into PATH, into openocd\ next to this script, or set OPENOCD=path\openocd.exe
		goto fail
	)
	set "OCD=openocd"
)

if "%~1"=="" (set "SVF=divgmx_zxvideo_flash.svf"
) else if /i "%~1"=="load" (set "SVF=divgmx_zxvideo_load.svf"
) else (
	echo usage: flash.bat [load]
	goto fail
)

echo %SVF%
"%OCD%" -f ocd.cfg -c "init; svf -tap ep4ce10.tap -progress %SVF%; exit"
if errorlevel 1 (
	echo.
	echo FAILED: see the openocd messages above
	goto fail
)
echo.
if /i "%~1"=="load" (echo Done: the FPGA runs the new bitstream until power-off) else (echo Done: power-cycle the board to start from the flash)
pause
exit /b 0

:fail
pause
exit /b 1
