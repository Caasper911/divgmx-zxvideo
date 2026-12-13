divgmx-zxvideo: прошивка платы DivGMX на другом компьютере (Windows), Quartus Programmer

Нужно:
- USB Blaster, подключённый к JTAG платы (X3); плата на шине ZX (или с отдельным питанием 5 В);
- Quartus Programmer: полный Quartus II / Prime или отдельный «Quartus Programmer and Tools» (бесплатно).
  quartus_pgm должен быть в PATH, или задан QUARTUS_ROOTDIR (ставит установщик), или
  set QUARTUS_PGM=C:\путь\quartus_pgm.exe;
- драйвер USB Blaster от Altera / Intel (из папки drivers Quartus). Если бластер был переведён на WinUSB
  для openocd (Zadig) — вернуть драйвер Altera через диспетчер устройств.
- Кабель по умолчанию "USB-Blaster"; другое имя (например "USB-Blaster [USB-0]"): set CABLE=...
  Список кабелей: quartus_pgm -l

Запуск (двойной щелчок или из cmd):
  flash.bat          записать флэш (divgmx_zxvideo.jic; плата стартует с неё при каждом включении)
  flash.bat load     только загрузить FPGA (divgmx_zxvideo.sof, до выключения питания), флэш не трогает

После записи флэш выключить и включить питание.
Битстрим собран для EP4CE10 (на плате бывают EP3C10 / EP4CE6 — с ними не заработает).

Что проверять — см. CHECK.txt.

soft\ — тестовые программы для хоста (.tap / .sna, загружать через esxDOS): mc8demo — мультиколор 8x1
(4 страницы, любая клавиша — дальше, SPACE — выход в BASIC).
d384 — 384x304 (страница 4 через #7FFD; любая клавиша — дальше, SPACE — выход).
m512demo — мультиколор 512 (в меню 512x192 = Colour; 5 экранов, любая клавиша — дальше, SPACE — выход).
d512x384 — 512x384 (в меню 512x384 = On, 512x192 = Colour; в 720x576 и в 1024x768; 5 экранов; занимает страницы 4, 6, 7 —
RAM-диск 128 теряется).
