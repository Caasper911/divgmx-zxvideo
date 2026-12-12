divgmx-zxvideo: прошивка платы DivGMX на другом компьютере (Windows)

Нужно:
- USB Blaster, подключённый к JTAG платы (X3); плата на шине ZX (или с отдельным питанием 5 В);
- openocd 0.12 или новее (например xPack: https://github.com/xpack-dev-tools/openocd-xpack/releases).
  Положить в папку openocd\ рядом с flash.bat (openocd\bin\openocd.exe), или в PATH,
  или указать: set OPENOCD=C:\путь\openocd.exe;
- драйвер USB Blaster для openocd — WinUSB (Zadig), как для MegaBuzz.

Запуск (двойной щелчок или из cmd):
  flash.bat          записать флэш (плата стартует с неё при каждом включении). Около 2-4 минут,
                     из них ~100 с стирание флэш без вывода — не прерывать
  flash.bat load     только загрузить FPGA (до выключения питания), флэш не трогает. Несколько секунд

После записи флэш выключить и включить питание.
Битстрим собран для EP4CE10 (на плате бывают EP3C10 / EP4CE6 — с ними не заработает).

Для Quartus Programmer в комплекте те же файлы: divgmx_zxvideo.sof (JTAG) и divgmx_zxvideo.jic (флэш).

Что проверять (Ф0) — см. CHECK.txt.
