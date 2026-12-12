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
             │                          2 точки (4 в 512) -> строковый буфер (4 бита на точку, 720 точек)
             v
   line_buffer (2-3 строки, двухпортовая M9K) ──> video_out (clk_pix): 720x576, каждая строка хоста дважды,
                                                   палитра, DVI/TMDS
   genlock: video_timing подстраивает длину строки в гашении к фазе host_timer
```

Вывод отстаёт от луча хоста на одну строку (64 мкс), кадровый буфер не нужен.

## Ф0 (сейчас)

`rtl/divgmx_zxvideo.v` — топ: пассивная шина, PLL, `zxbus_probe`, `video_timing` (864 x 640 при наличии INT,
иначе 864 x 625), `test_pattern` (рамка, полосы палитры, строки диагностики), `dvi_out` (3 кодера TMDS + DDIO).

`zxbus_probe` (Ф0б) считает фронты CLK между началами кадра тремя способами: сырой (2 триггера), CLK и INT через
фильтр (новый уровень после 4 одинаковых выборок 108 МГц) с проверкой INT по подъёму CLK, то же по спаду CLK
(середина такта). Для каждого — min / max за 64 кадра; плюс длина INT в тактах. На экране 7 строк по 20
квадратов (двоичное число, старший бит слева), расшифровка — `src/tools/check_f0.txt` (CHECK.txt комплекта).

## Файлы

| Файл | Что |
|---|---|
| `src/rtl/divgmx_zxvideo.v` | топ, пины платы |
| `src/rtl/clock/pll.v` | altpll 50 -> 27 / 135 / 108 |
| `src/rtl/hdmi/tmds_encoder.v`, `dvi_out.v` | DVI |
| `src/rtl/video/video_timing.v` | 720x576, 640 / 625 строк |
| `src/rtl/video/test_pattern.v` | заставка Ф0 |
| `src/rtl/bus/zxbus_probe.v` | диагностика шины Ф0 |
| `src/sim/tb_f0.v`, `run_sim.sh` | тесты iverilog |
| `src/divgmx_zxvideo.qsf/.sdc/.cof`, `Makefile` | проект Quartus |
