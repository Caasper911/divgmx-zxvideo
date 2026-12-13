; mc8demo - Pentagon hardware multicolour 8x1 demo (test for the DivGMX ZX video card)
;
; Mode: OUT (#EFF7),#20 switches multicolour 8x1 on, #00 off (only bit 5 is used).
; Layout as Timex hicolour: pixels at #4000-#57FF (usual ZX layout), the attribute
; of every pixel byte at the same offset + #2000 (#6000-#77FF).
;
; Pages (ENTER or a key of A-G / W-T / P-Y / H-L = next page, Q = mode off and back
; to BASIC):
;   1 dashes with a per-line INK rainbow
;   2 raster bars: PAPER changes every scan line
;   3 text with a colour gradient across the scan lines of the letters
;   4 the raster bars of page 2 scrolling every frame behind black text
; After page 4 the demo starts again from page 1.
;
; Keys: only the half rows #FD (A S D F G), #FB (Q W E R T), #DF (P O I U Y) and #BF
; (ENTER L K J H) are read, one row per IN. The DivGMX ZX video card takes its OSD keys
; from the host's reads of single rows (CS + SS + M opens its menu, 5..8 / ENTER work in
; it): the rows of CS, SS, M and 5..8 are never read, so the menu cannot open while the
; demo runs. For the same reason the ROM IM1 handler (KEY-SCAN reads every row) never runs:
; IM2 with a bare RET handler for the whole run, IM1 again only on the return to BASIC.
;
; Build: sjasmplus --sym=mc8demo.sym mc8demo.asm
;   -> mc8demo.tap (BASIC loader + CODE), mc8demo.sna (48K), mc8demo.bin (code only)

        DEVICE ZXSPECTRUM48, #7FFF

PORT_MC   equ #EFF7             ; multicolour control port (bit 5)
MC_ON     equ #20
ATTR_OFS  equ #2000             ; attribute = pixel address + #2000
FONT      equ #3D00-#100        ; ROM font, char code * 8 (codes from #20)
BRIGHT    equ #40
IM2_TAB   equ #BE00             ; IM2 vector table (257 x #BF) -> handler at #BFBF (RET)
IM2_HND   equ #BFBF

        ORG #8000

;----------------------------------------------------------------------------
; entry from BASIC: RANDOMIZE USR 32768
start:
        di                      ; no ROM IM1 handler (KEY-SCAN) from here on
        exx
        push hl                 ; H'L' must survive for the BASIC return
        exx
        ld (saved_sp),sp
        jr main

; entry of the .sna (no BASIC behind it: Q resets the machine)
sna_start:
        di
        ld sp,#7FF0
        ld iy,#5C3A
        ld a,1
        ld (from_sna),a

main:
        ; IM2, every vector -> a bare RET (interrupts stay off after it: every HALT
        ; below is EI + HALT). The ROM IM1 handler would scan all keyboard rows.
        ld hl,IM2_TAB
        ld de,IM2_TAB+1
        ld bc,256
        ld (hl),high IM2_HND
        ldir
        ld a,#C9                ; RET
        ld (IM2_HND),a
        ld a,high IM2_TAB
        ld i,a
        im 2
        xor a
        out (#FE),a             ; black border
        call clear_all
        ld hl,#5800             ; standard attributes: white ink on black, so a
        ld de,#5801             ; card without the mode shows the bare pixels
        ld bc,767
        ld (hl),#07
        ldir
        ld bc,PORT_MC
        ld a,MC_ON
        out (c),a               ; multicolour 8x1 on

pages:
;--- page 1: dashes, INK rainbow changing every line ------------------------
        call clear_all
        ld hl,line_dashes
        call for_lines
        call wait_key
        jr c,exit
;--- page 2: raster bars, PAPER changing every line --------------------------
        call clear_all
        ld hl,line_bars
        call for_lines
        call wait_key
        jr c,exit
;--- page 3: gradient text ---------------------------------------------------
        call clear_all
        ld hl,line_grad
        call for_lines
        ld hl,text3
        call print_list
        call wait_key
        jr c,exit
;--- page 4: scrolling raster bars behind text --------------------------------
        call clear_all
        ld hl,text4
        call print_list
        call wait_release
anim:
        ei
        halt                    ; the IM2 handler returns with interrupts off
        call fill_bars
        ld a,(phase)            ; bars move up one line a frame
        inc a
        cp 48
        jr c,.ph
        xor a
.ph:    ld (phase),a
        call poll_key
        jr z,anim
        jr nc,pages             ; other key: start again from page 1

;--- exit: mode off, clean screen, back to BASIC ------------------------------
exit:
        ld bc,PORT_MC
        xor a
        out (c),a               ; multicolour off
        ld a,(from_sna)
        or a
        jr z,.basic
        di
        jp 0                    ; .sna: nothing to return to, reset
.basic:
        ld hl,#4000             ; pixels 0, attributes = BASIC default (#38)
        ld de,#4001
        ld bc,#1800
        ld (hl),0
        ldir
        ld bc,767
        ld (hl),#38
        ldir
        ld a,7
        out (#FE),a             ; white border
        call wait_release       ; do not leave Q pressed for BASIC
        di
        ld a,#3F                ; IM1 and I as BASIC has them
        ld i,a
        im 1
        ld sp,(saved_sp)
        exx
        pop hl
        exx
        ld bc,0
        ei
        ret

;----------------------------------------------------------------------------
; keyboard: only the half rows #FD (A S D F G), #FB (Q W E R T), #DF (P O I U Y) and
; #BF (ENTER L K J H), one row per IN; never the rows of CS / SS / M / 5..8 (the card's
; OSD keys) and never several rows in one IN.
; wait_key: wait until these keys are up, then for one of them; CF = 1 if Q
wait_key:
        call wait_release
.w:     ei
        halt
        call poll_key
        jr z,.w
        ret

wait_release:
        ei
        halt
        call poll_key
        jr nz,wait_release
        ret

; poll_key: ZF = 0 if a key of the four rows is down; then CF = 1 if Q is down (A only)
poll_key:
        push bc
        ld a,#FB
        in a,(#FE)              ; Q W E R T (Q = bit 0)
        ld c,a
        ld a,#FD
        in a,(#FE)              ; A S D F G
        and c
        ld b,a
        ld a,#DF
        in a,(#FE)              ; P O I U Y
        and b
        ld b,a
        ld a,#BF
        in a,(#FE)              ; ENTER L K J H
        and b
        cpl
        and #1F
        jr z,.none              ; ZF = 1, CF = 0: no key
        ld a,c
        cpl
        and 1                   ; A = 1 if Q
        rra                     ; CF = Q, A = 0
        inc a                   ; ZF = 0 (a key is down), CF kept
.none:  pop bc
        ret

;----------------------------------------------------------------------------
; clear_all: pixels and multicolour attributes to 0
clear_all:
        ld hl,#4000
        ld de,#4001
        ld bc,#17FF
        ld (hl),0
        ldir
        ld hl,#4000+ATTR_OFS
        ld de,#4001+ATTR_OFS
        ld bc,#17FF
        ld (hl),0
        ldir
        ret

; line_addr: A = scan line 0..191 -> HL = address of its first pixel byte
; H = 010 Y7 Y6 Y2 Y1 Y0, L = Y5 Y4 Y3 00000
line_addr:
        ld l,a
        and 7
        or #40
        ld h,a
        ld a,l
        rra
        rra
        rra
        and #18
        or h
        ld h,a
        ld a,l
        rla
        rla
        and #E0
        ld l,a
        ret

; for_lines: HL = routine, called for every scan line with
;   A = (cur_y) = line, HL = first pixel byte, DE = its attribute byte
for_lines:
        ld (.cb+1),hl
        xor a
.loop:  ld (cur_y),a
        call line_addr
        ld d,h
        ld e,l
        ld a,d
        add a,high ATTR_OFS
        ld d,a
        ld a,(cur_y)
.cb:    call 0
        ld a,(cur_y)
        inc a
        cp 192
        jr c,.loop
        ret

; page 1 line: dashes #7E / #3C on alternating lines, INK = 1 + (y + x) mod 7
line_dashes:
        ld c,#7E
        rra
        jr nc,.even
        ld c,#3C
.even:  ld a,(cur_y)
.mod:   sub 7                   ; A = y mod 7
        jr nc,.mod
        add a,7+BRIGHT+1        ; attribute: BRIGHT, PAPER 0, INK 1..7
        ld b,32
.x:     ld (hl),c
        inc l
        ld (de),a
        inc e
        inc a
        cp BRIGHT+8
        jr c,.nw
        ld a,BRIGHT+1
.nw:    djnz .x
        ret

; page 2 line: no pixels, attribute = bars[y mod 48]
line_bars:
.mod:   sub 48
        jr nc,.mod
        add a,48
        ld l,a
        ld h,high bars
        ld a,(hl)
        ex de,hl
        ld b,32
.x:     ld (hl),a
        inc l
        djnz .x
        ret

; page 3 line: no pixels, INK = grad[y mod 16], PAPER 0
line_grad:
        and 15
        add a,low grad
        ld l,a
        ld h,high grad
        ld a,(hl)
        ex de,hl
        ld b,32
.x:     ld (hl),a
        inc l
        djnz .x
        ret

;----------------------------------------------------------------------------
; fill_bars: rewrite all 6144 multicolour attributes, line y = bars[y + phase]
; (the table repeats the 48-line pattern 5 times, so no wrap is needed).
; By char rows: SP = row address + 32 + 256 * line, 16 PUSHes a line, ~205 T a
; line, ~42000 T in all. Runs right after HALT under DI and keeps ahead of the
; beam (screen line 0 starts ~17900 T after INT on Pentagon, then 224 T a line).
fill_bars:
        di
        ld (.sp+1),sp
        ld a,(phase)
        ld c,a
        ld b,high bars          ; BC -> bars[phase]
        xor a
.row:   ld (cur_y),a            ; A = first line of the char row (8 * row)
        and #C0                 ; H = 011 Y7 Y6 000 (attribute third)
        rrca
        rrca
        rrca
        or high (#4000+ATTR_OFS)
        ld h,a
        ld a,(cur_y)
        rla
        rla
        and #E0                 ; L = Y5 Y4 Y3 00000
        add a,32                ; + 32 = end of the first line (SP fills down)
        ld l,a
        jr nc,.nc
        inc h
.nc:
        REPT 8
        ld a,(bc)
        inc c
        ld d,a
        ld e,a
        ld sp,hl
        REPT 16
        push de
        ENDR
        inc h                   ; next scan line of the row
        ENDR
        ld a,(cur_y)
        add a,8
        cp 192
        jp c,.row
.sp:    ld sp,0
        ei
        ret


;----------------------------------------------------------------------------
; text
; print_list: HL = list of (y, col, height, "text", 0) entries, ended by #FF
print_list:
        ld a,(hl)
        cp #FF
        ret z
        ld (pr_y),a
        inc hl
        ld a,(hl)
        ld (pr_col),a
        inc hl
        ld a,(hl)
        ld (pr_h),a
        inc hl
.ch:    ld a,(hl)
        inc hl
        or a
        jr z,print_list
        push hl
        call draw_char
        ld hl,pr_col
        inc (hl)
        pop hl
        jr .ch

; draw_char: A = character, at line (pr_y), column (pr_col), each font row
; repeated (pr_h) times (1 = normal, 2 = double height)
draw_char:
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,FONT
        add hl,de
        ex de,hl                ; DE = font bytes
        ld a,(pr_y)
        ld c,a                  ; C = current line
        ld b,8
.row:   push bc
        ld a,(pr_h)
        ld b,a
.rep:   push bc
        ld a,c
        call line_addr
        ld a,(pr_col)
        or l
        ld l,a
        ld a,(de)
        ld (hl),a
        pop bc
        inc c
        djnz .rep
        pop af                  ; old B (row counter) -> A
        ld b,a
        inc de
        djnz .row
        ret

text3:
        db 16, 9, 2, "MULTICOLOR 8x1", 0
        db 48, 3, 1, "PENTAGON  OUT (#EFF7),#20", 0
        db 64, 5, 1, "AN ATTRIBUTE FOR EVERY", 0
        db 72, 5, 1, "8x1 CELL OF THE SCREEN", 0
        db 96, 2, 1, "EVERY SCAN LINE HAS ITS OWN", 0
        db 104, 2, 1, "INK: NOT POSSIBLE IN 8x8 MODE", 0
        db 128, 10, 2, "ZX SPECTRUM", 0
        db 176, 3, 1, "ENTER = NEXT        Q = EXIT", 0
        db 184, 1, 1, "ALSO A-G, W-T, P-Y, H-L = NEXT", 0
        db #FF

text4:
        db 32, 9, 2, "MULTICOLOR 8x1", 0
        db 80, 6, 2, "RASTER  BARS", 0
        db 128, 4, 2, "PER LINE PAPER", 0
        db 176, 3, 1, "ENTER = NEXT        Q = EXIT", 0
        db 184, 1, 1, "ALSO A-G, W-T, P-Y, H-L = NEXT", 0
        db #FF

;----------------------------------------------------------------------------
; tables (page aligned: bars[i] at low byte i, grad right after it)
        ALIGN 256
; raster bars: PAPER colour per scan line, 6 bars of 8 lines (black, hue,
; bright hue, bright white x2, bright hue, hue, black); the 48 lines repeated
; 5 times (phase 0..47 + line 0..191 < 240)
bars:
        DUP 5
hue = 1
        DUP 6
        db 0, hue<<3, BRIGHT|(hue<<3), BRIGHT|(7<<3), BRIGHT|(7<<3), BRIGHT|(hue<<3), hue<<3, 0
hue = hue + 1
        EDUP
        EDUP
grad:   ; INK per scan line (mod 16), PAPER black
        db BRIGHT|7, BRIGHT|7, BRIGHT|6, BRIGHT|6, 6, BRIGHT|5, BRIGHT|5, 5
        db BRIGHT|4, 4, BRIGHT|2, BRIGHT|2, BRIGHT|3, BRIGHT|3, BRIGHT|1, BRIGHT|1

;----------------------------------------------------------------------------
; variables
saved_sp:  dw 0
from_sna:  db 0
cur_y:     db 0
phase:     db 0
pr_y:      db 0
pr_col:    db 0
pr_h:      db 0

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

        EMPTYTAP "mc8demo.tap"
        SAVETAP  "mc8demo.tap", BASIC, "mc8demo", basic, BASIC_LEN, 10
        SAVETAP  "mc8demo.tap", CODE, "mc8demo", start, CODE_LEN
        SAVESNA  "mc8demo.sna", sna_start
        SAVEBIN  "mc8demo.bin", start, CODE_LEN
