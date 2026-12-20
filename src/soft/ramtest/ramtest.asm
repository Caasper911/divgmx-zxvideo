; ramtest - does a host program survive a reconfiguration of the DivGMX card's FPGA?
;
; During configuration the card's FPGA pins float with weak pull-ups: on board rev A this blocks the
; host ROM (/ROMOE) and ports (/IORQGE), maybe turns the bus buffers too. A program that runs from RAM
; with interrupts off and touches neither the ROM nor the ports may still survive it: this program is
; such a loop. Load the card's .sof over JTAG while it runs (build/reconfig_test/load_test.bat).
;
; The loop redraws the whole screen every pass (~40 ms): stripes moving with a pass counter, attributes in
; diagonal colour bands, border = counter. The card shows the host screen from the writes it sniffs, so
; after the reload its picture is back within one pass if the program survived; a stopped picture (or a
; crash, the "matras") = it did not.
;
; Keys (only after the reload, the reads give #FF while the FPGA loads): SPACE = back to BASIC (from the
; .sna: JP 0). The OSD of the card (CS + SS + M) is not affected: only the half row #7F is read.
;
; Build: sjasmplus --sym=ramtest.sym ramtest.asm
;   -> ramtest.tap (BASIC loader + CODE), ramtest.sna (48K), ramtest.bin (code only)

        DEVICE ZXSPECTRUM48, #7FFF

        ORG #8000

;----------------------------------------------------------------------------
; entry from BASIC: RANDOMIZE USR 32768
start:
        di                      ; no ROM IM1 handler from here on
        ld (saved_sp),sp
        jr main

sna_start:                      ; entry from the .sna (no BASIC to return to)
        di
        ld sp,#7FFE
        ld a,1
        ld (from_sna),a

main:
        ld hl,(count)
        inc hl
        ld (count),hl

        ; pixels: byte = count.low + scan line number (the line number from the ZX address bits)
        ld hl,#4000
.pix:   ld a,h                  ; y bits: H = 010T TSSS, L = RRRC CCCC -> line = TT RRR SSS
        and 7                   ; scan line in the cell
        ld c,a
        ld a,l
        rrca
        rrca
        and #38                 ; cell row in the third * 8
        or c
        ld c,a
        ld a,h
        and #18
        rlca
        rlca
        rlca                    ; third * 64
        or c
        ld c,a
        ld a,(count)
        add a,c
        ld b,32
.row:   ld (hl),a
        inc l
        djnz .row
        dec l                   ; back to the row start + 31, step to the next row
        ld a,l
        and #E0
        ld l,a
        ld a,h                  ; next line of the ZX screen layout
        inc h
        and 7
        cp 7
        jr nz,.nxt
        ld a,h                  ; was the 8th scan line of a cell row
        sub 8
        ld h,a
        ld a,l
        add a,32
        ld l,a
        jr nc,.nxt
        ld a,h                  ; was the last cell row of a third
        add a,8
        ld h,a
.nxt:   ld a,h
        cp #58
        jr c,.pix

        ; attributes #5800-#5AFF: PAPER = (x + y + count/4) & 7, INK = 7 - PAPER, bright
        ld hl,#5800
        ld a,(count)
        rrca
        rrca
        ld e,a                  ; band offset
        ld d,0                  ; y
.ay:    ld b,0                  ; x
.ax:    ld a,b
        add a,d
        add a,e
        and 7
        ld c,a
        rlca
        rlca
        rlca
        ld (hl),a               ; PAPER in bits 5..3
        ld a,7
        sub c
        or (hl)
        or #40
        ld (hl),a
        inc hl
        inc b
        ld a,b
        cp 32
        jr nz,.ax
        inc d
        ld a,d
        cp 24
        jr nz,.ay

        ld a,(count)            ; border: blocked while the FPGA loads, harmless
        and 7
        out (#FE),a

        ld a,#7F                ; SPACE (reads #FF while the FPGA loads)
        in a,(#FE)
        rra
        jp c,main

        ; back
        ld a,7
        out (#FE),a
        ld a,(from_sna)
        or a
        jp nz,0
        ld sp,(saved_sp)
        im 1
        ei
        ret

;----------------------------------------------------------------------------
; variables
count:     dw 0
saved_sp:  dw 0
from_sna:  db 0

code_end:
CODE_LEN   equ code_end - start

;----------------------------------------------------------------------------
; BASIC loader: 10 CLEAR 32767: LOAD ""CODE : RANDOMIZE USR 32768
        ORG #C000
basic:
        db 0, 10                ; line number (big endian)
        dw .end - .txt          ; line length
.txt:   db #FD                  ; CLEAR
        db "32767", #0E, 0, 0, low 32767, high 32767, 0
        db ":", #EF, '""', #AF  ; LOAD ""CODE
        db ":", #F9, #C0        ; RANDOMIZE USR
        db "32768", #0E, 0, 0, low 32768, high 32768, 0
        db #0D
.end:
BASIC_LEN  equ $ - basic

        EMPTYTAP "ramtest.tap"
        SAVETAP  "ramtest.tap", BASIC, "ramtest", basic, BASIC_LEN, 10
        SAVETAP  "ramtest.tap", CODE, "ramtest", start, CODE_LEN
        SAVESNA  "ramtest.sna", sna_start
        SAVEBIN  "ramtest.bin", start, CODE_LEN
