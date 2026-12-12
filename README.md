# DivGMX ZX video

Прошивка платы [DivGMX](https://github.com/mvvproject/DivGMX) (Cyclone IV EP4CE10) как видеокарты ZX Spectrum:
карта стоит на шине ZX-BUS / NemoBus, ничего на шину не выдаёт, только слушает записи в видеопамять и порты и
выводит экран через HDMI синхронно с INT хоста (720x576, кадр в кадр с Pentagon, бордюрные эффекты и мультиколор
как на ULA).

Режимы (план): Pentagon 256x192, Timex (экран 1, hicolor, hires 512x192), Pentagon 16C; список пополняется.
Состояние и план — [docs/PLAN.md](docs/PLAN.md), устройство — [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Сборка

Quartus II 13.0sp1 (`quartus_sh` в PATH), из Git Bash:

```sh
cd src
make          # output_files/divgmx_zxvideo.sof и .jic
make prog     # загрузить .sof по JTAG (до выключения питания)
make flash    # записать .jic во флэш по JTAG
make sim      # тесты iverilog (msys2 ucrt64)
make kit      # build/divgmx_zxvideo.zip — комплект для прошивки через Quartus Programmer (quartus_pgm) на другом ПК
```

## Состояние

Ф0 / Ф0б проверены на плате (монитор принимает 640 строк, CLK и INT читаются точно).
Ф1 — экран Pentagon 256x192 и бордюр в такт хосту, HDMI подстроен под кадр хоста: тайминги на плате совпали.
Ф2 — Timex: экран 1, hicolor, hires 512x192: на плате работает.
Ф3 — Pentagon 16 цветов, SDRAM (копия памяти хоста): на плате работает.
Ф3б — палитра 16 x 12 бит как Pentagon 4096 (запись `#xxFF` вне TR-DOS, без `#FF37`): по умолчанию включена,
Timex по умолчанию выключен (тот же порт): на плате работает.
Ф4 — ОСД-меню по клавиатуре хоста (CS + SS + M): порт `#FF` (палитра / Timex), 16C, сдвиг картинки,
scanlines, сохранение во флэш; Noflic — Gigascreen без мерцания (среднее экранов 5 и 7 при частом переключении): на плате работает.
Ф4в — ULA+ (палитра 64 цвета, порты `#BF3B` / `#FF3B`; на чтение `#FF3B` карта отвечает — единственный её выход
на шину, при ULA+ Off в ОСД карта полностью пассивна): на плате работает.
Ф4г — 512×192 Pentagon (`#EFF7` D1): цветной (атрибут на знакоместо) или чёрно-белый, пункт ОСД: на плате работает.
