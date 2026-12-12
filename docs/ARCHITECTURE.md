# Архитектура

## Плата DivGMX rev.A

EP4CE10E22C8 (10320 LE, 46 M9K = 414 Кбит, 2 PLL), кварц 50 МГц, SDRAM MT48LC32M8A2 (32 МБ x 8),
флэш W25Q64 (конфигурация, EPCS64-совместимая), HDMI (псевдодифференциальные TMDS через 270 Ом), разъём ZX-BUS
через два 74ALVC164245 (U3: A12..A15, A0..A3, D0..D7 — направление `BUF_DIR(0)` для адреса / `BUF_DIR(1)` для
данных; U4: CLK, /MREQ, /IORQ, /RD, /WR, A4..A11, /BUSACK, /M1, /RFSH — `BUF_DIR(0)`). /INT и /NMI шины — только
вход (74LVC2G34). /INT, /BUSRQ, /WAIT, /RESET на шину — открытый сток (74LVC2G07). /ROMOE, /IORQGE — через
транзисторы BC846 (1 на выходе FPGA = блокировать ПЗУ / порты хоста). Кнопка NMI (S1) замыкает /NMI шины.
Схема: `DivGMX/divgmx_board/manuals/divgmx_sch_rev_a.pdf` в https://github.com/mvvproject/DivGMX.

Пины — `src/divgmx_zxvideo.qsf` (из divgmx_basic; `BUS_CLK` PIN_49 и `BUS_NBUSACK` PIN_64 — из оригинального
репо, в divgmx_basic не были назначены).

## Клоки

| Клок | Частота | Назначение |
|---|---|---|
| `clk_pix` | 27 МГц | HDMI 720x576, вывод из строкового буфера |
| `clk_tmds` | 135 МГц | сериализация TMDS: 10 бит = 5 шагов DDR (`altddio_out`) |
| `clk_sys` | 108 МГц | выборка шины Z80 (CLK до 14 МГц — 7+ выборок на период), рисовальщик, видеопамять |
| `clk_sdr` | 54 МГц | SDRAM (DRAM_CLK через DDIO) |

Все три — из одного PLL (VCO 1080 МГц), фазово связаны; переходы `clk_sys` -> `clk_pix` — через синхронизаторы
или двухпортовую память строкового буфера.

## Поток данных (цель, Ф1+)

```
ZX-BUS ──> bus_sniffer (clk_sys) ──┬─ запись памяти (страница, смещение, байт) ──> vmem (BRAM / SDRAM)
  CLK, /INT ─> host_timer          ├─ запись портов #FE #7FFD #FF #EFF7 ──> регистры режима
   (такт кадра, строка, турбо)     └─ чтение #FE (клавиатура) ──> матрица 8x5 ──> горячие клавиши
             │
             v
   zx_render (clk_sys, в такт хосту): на каждый такт хоста — выборка vmem как у ULA, бордюр,
             │                          2 точки (4 в 512) -> палитра -> строковый буфер (12 бит на точку)
             v
   line_buffer (2-3 строки, двухпортовая M9K) ──> video_out (clk_pix): 720x576, каждая строка хоста дважды,
                                                   палитра, DVI/TMDS
   genlock: video_timing подстраивает длину строки в гашении к фазе host_timer
```

Вывод отстаёт от луча хоста на одну строку (64 мкс), кадровый буфер не нужен.

## Ф1-Ф4 (сейчас)

`rtl/divgmx_zxvideo.v` — топ (пины, PLL, `dvi_out`), всё остальное в `rtl/zx_core.v` (его же симулирует
`sim/tb_f1.v`):

- `zx_host` (clk_sys): CLK и /INT через фильтр 4 выборки; /INT смотрится на спадах CLK; счётчик t (0..71679),
  hpos (0..223), line (0..319) бежит сам; начало кадра в пределах ±8 тактов — дрожание; `t_tick` на каждый такт.
- `zx_sniff` (clk_sys): записи в память страниц 5 / 7 -> `zx_vram` ({страница 7, смещение}), порты `#FE`, `#7FFD`,
  `#EFF7`, яркость бордюра ~A3 (`#F6`, только с палитрой), `#xxFF` (вне TR-DOS: запись палитры всегда, Timex — если `opt_timex`); признак TR-DOS по выборкам M1
  (вкл `#3Dxx` при ПЗУ 48, выкл `#4000`+).
- `zx_render` (clk_sys): видимое окно — строки 32..319, такты 42..221; бумага со строки 80, такта 68
  (T 17988). Выборка двух байтов группы (A, B — по режиму: обычный, экран 1, hicolor, hires) за FETCH_LEAD
  тактов, 4 точки HDMI на такт в `line_buf` (адрес {line[0], x}); в hires — 4 точки hires на такт без сдвоения.
- `zx_palette` (clk_sys): 16 x 12 бит, сброс — стандартные цвета (10 / 15); запись — в элемент `idx_out`
  рисовальщика (цвет первой точки текущего такта); цвет подставляется при записи `line_buf` (12 бит {R, G, B}),
  выход — уровень x 17. `opt_pal` = 0 — стандартные цвета. `opt_pal` / `opt_timex` — входы `zx_core`
  (заглушки будущего ОСД, в топе 1 / 0).
- Событие genlock — строка 33, такт 0 (строка 32 уже в буфере) -> clk_pix через синхронизатор ->
  `video_timing` (цель h = 3, v = 0). Строка HDMI v показывает строку хоста 32 + v/2 (чётность v[1]).
- `zx_sniff` выдаёт ещё теневые записи всего ОЗУ ({страница, смещение}) -> `sdram_port` (clk_sys, FIFO 16) ->
  `sdram_ctrl` (54 МГц, CL2, DRAM_CLK = clk_sdr через DDIO в топе). Рисовальщик в 16C читает через тот же порт
  страницы 4 / 6 (2 байта на группу), страницы 5 / 7 — из BRAM.
- Без захвата (нет INT) — заставка Ф0, 625 строк.
- ОСД (Ф4): `zx_sniff` -> чтения клавиатуры {A15..A8, D4..D0} -> `osd_menu` (clk_sys: матрица, события, пункты,
  настройки `set[14:0]`) <-> `osd_flash` (SPI по пинам AS в топе: чтение при старте, Save). Настройки
  управляют `opt_pal` / `opt_timex` / 16C, событием genlock (Shift Y); в clk_pix через двойной регистр —
  чтение `line_buf` (Shift X, чётность Shift Y), scanlines, `osd_draw` (окно поверх картинки, `osd_rom`:
  текст + шрифт).

`bus/zxbus_probe.v` (диагностика Ф0б) в сборку не входит, остаётся для тестов `tb_f0`.

## Файлы

| Файл | Что |
|---|---|
| `src/rtl/divgmx_zxvideo.v` | топ, пины платы |
| `src/rtl/clock/pll.v` | altpll 50 -> 27 / 135 / 108 |
| `src/rtl/hdmi/tmds_encoder.v`, `dvi_out.v` | DVI |
| `src/rtl/video/video_timing.v` | 720x576, 640 / 625 строк |
| `src/rtl/video/test_pattern.v` | заставка Ф0 |
| `src/rtl/zx_core.v` | карта без платы: всё, кроме PLL и TMDS |
| `src/rtl/bus/zx_host.v`, `zx_sniff.v` | время хоста; перехват шины, порты |
| `src/rtl/video/zx_vram.v`, `zx_render.v`, `line_buf.v` | видеопамять, рисовальщик, строковый буфер |
| `src/rtl/video/zx_palette.v` | палитра 16 x 12 бит |
| `src/rtl/osd/osd_menu.v`, `osd_flash.v`, `osd_draw.v`, `osd_rom.v` | ОСД: меню, флэш, окно, ПЗУ (генерирует `src/tools/mkosd.py`) |
| `src/rtl/sdram/sdram_ctrl.v`, `sdram_port.v` | SDRAM: контроллер 54 МГц, порт clk_sys |
| `src/rtl/bus/zxbus_probe.v` | диагностика шины Ф0б (только тесты) |
| `src/sim/spi_flash_model.v`, `osd_font.hex`, `osd_text.hex` | модель флэш, шрифт и текст для проверки ОСД |
| `src/sim/tb_f0.v`, `tb_f1.v`, `run_sim.sh`, `ppm2png.ps1` | тесты iverilog (f0 блоки, f1 система с моделью хоста) |
| `src/divgmx_zxvideo.qsf/.sdc/.cof`, `Makefile` | проект Quartus |
