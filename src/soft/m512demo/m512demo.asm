; m512demo - Pentagon 4096 "512 multicolour" demo (test for the DivGMX ZX video card)
;
; Mode: OUT (#EFF7),#22 = 512x192 (D1) + multicolour (D5); #02 = 512x192 with 8x8
; colour (attributes #5800 / #7800), #00 = off. The card shows it with its OSD item
; "512x192" = Colour.
;   pixels: every 16-point cell of a pixel row = byte #4000+addr (left 8 points), then
;           byte #6000+addr (right 8 points); addr = usual ZX pixel offset (0..#17FF)
;   attributes 8x1: RAM page 4, same offset: left byte -> page 4 #0000+addr (#C000+addr
;           with #7FFD = #14), right byte -> page 4 #2000+addr (#E000+addr)
; So from a left pixel byte at HL (H = #40..#57): right byte H | #20, its attribute
; H | #80, the right attribute H | #A0 (SET 5,H / SET 7,H).
;
; Screens (ENTER or a key of A-G / W-T / P-Y / H-L = next screen, Q = mode off and back
; to BASIC):
;   1 1-point patterns and dashes, INK rainbow changing in every pixel row of every byte
;   2 raster bars: PAPER every pixel row, left / right byte of each cell in other bars
;   3 64-column text (ROM font, one byte a character) with colour gradients per pixel
;     row, wide titles (font doubled across the 16 points of a cell), FLASH
;   4 comparison: one picture, #EFF7 toggles #22 / #02 every second, the label says which
;   5 animation: bars in the left and right bytes moving in opposite directions behind
;     white text, page 4 rewritten each frame ahead of the beam
; After screen 5 the demo starts again from screen 1.
;
; Keys: only the half rows #FD (A S D F G), #FB (Q W E R T), #DF (P O I U Y) and #BF
; (ENTER L K J H) are read, one row per IN. The DivGMX ZX video card takes its OSD keys
; from the host's reads of single rows (CS + SS + M opens its menu, 5..8 / ENTER work in
; it): the rows of CS, SS, M and 5..8 are never read, so the menu cannot open while the
; demo runs. For the same reason the ROM IM1 handler (KEY-SCAN reads every row) never runs:
; IM2 with a bare RET handler for the whole run, IM1 again only on the return to BASIC.
;
; Page 4 is paged in at #C000 (#7FFD = #14: 48 ROM + RAM page 4, screen 5) for the whole
; run, #10 again on exit. Code, stack and the IM2 table stay below #C000.
;
; Build: sjasmplus --sym=m512demo.sym m512demo.asm
;   -> m512demo.tap (BASIC loader + CODE), m512demo.sna (48K), m512demo.bin (code only)

        DEVICE ZXSPECTRUM48, #7FFF

PORT_MODE equ #EFF7
MODE_MC   equ #22               ; 512x192 + multicolour 8x1
MODE_8X8  equ #02               ; 512x192, 8x8 attributes
PORT_PAGE equ #7FFD
PAGE_4    equ #14               ; 48 ROM + RAM page 4 at #C000
PAGE_0    equ #10               ; 48 ROM + RAM page 0 (as BASIC had it)
FONT      equ #3D00-#100        ; ROM font, char code * 8 (codes from #20)
BRIGHT    equ #40
FLASH     equ #80
NEUTRAL   equ #07               ; white on black: #5800 / #7800 and cleared page 4
IM2_TAB   equ #BE00             ; IM2 vector table (257 x #BF) -> handler at #BFBF (RET)
IM2_HND   equ #BFBF
ANIM_R0   equ 3                 ; animated band: char rows 3..14 = lines 24..119
ANIM_R1   equ 15
F_WIDE    equ 1                 ; print flags: font doubled across a 16-point cell
F_TALL    equ 2                 ;   every font row twice (16 lines)
F_PIX     equ 4                 ;   pixels only, attributes kept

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
        ; IM2 for the whole run, every vector -> a bare RET (interrupts stay off after
        ; it: every HALT is EI + HALT). The ROM IM1 handler would scan all keyboard rows.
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
        ; page 4 in and check that the paging works (a 48K-locked #7FFD would not)
        ld hl,#C000
        ld bc,PORT_PAGE
        ld a,PAGE_0
        out (c),a
        ld d,(hl)               ; byte of page 0, put back below
        ld a,PAGE_4
        out (c),a
        ld (hl),#A5
        ld a,PAGE_0
        out (c),a
        ld (hl),#5A
        ld a,PAGE_4
        out (c),a
        ld a,(hl)
        cp #A5
        jr z,.paged
        ld (hl),d               ; no paging: restore the byte, red screen, exit
        ld hl,#5800
        ld de,#5801
        ld bc,767
        ld (hl),#10
        ldir
        ld a,2
        out (#FE),a
        call wait_key
        jp exit
.paged:
        ld a,PAGE_0
        out (c),a
        ld (hl),d               ; page 0 byte back
        ld a,PAGE_4
        out (c),a

        call neutral8           ; fallback: plain 8x8 attributes white on black
        call clear_all
        ld a,MODE_MC
        call set_mode           ; 512 multicolour on

pages:
;--- screen 1: patterns, INK rainbow on every pixel row ---------------------------
        call clear_all
        ld de,8*256+184
        ld hl,line_dashes
        call for_lines
        ld hl,text1
        call print_list
        call wait_key
        jp c,exit
;--- screen 2: raster bars, left / right bytes in different bars ------------------
        call clear_all
        ld de,8*256+184
        ld hl,line_bars
        call for_lines
        ld hl,text2
        call print_list
        call wait_key
        jp c,exit
;--- screen 3: 64-column text ------------------------------------------------------
        call clear_all
        ld hl,text3
        call print_list
        call wait_key
        jp c,exit
;--- screen 4: multicolour vs 8x8 --------------------------------------------------
        call clear_all
        ld de,16*256+184
        ld hl,line_cmp
        call for_lines
        ld hl,text4
        call print_list
        call draw_label         ; (its attributes go into the 8x8 copy too)
        call make_attr8         ; the best an 8x8 mode can do: line 2 of every cell
        call wait_release
cmp_show:
        call draw_label
        ld b,50                 ; ~1 s
.w:     ei
        halt
        call poll_key
        jr nz,.key
        djnz .w
        ld a,(mode)
        xor MODE_MC^MODE_8X8
        call set_mode
        jr cmp_show
.key:   push af
        ld a,MODE_MC
        call set_mode
        call neutral8
        pop af
        jp c,exit
;--- screen 5: bars moving in opposite directions, page 4 rewritten every frame ---
; The IM2 handler is a bare RET (interrupts stay off after it): the work starts
; ~35 T after INT and runs with DI (SP walks the attribute lines). anim_frame writes the
; band in raster order, ahead of the beam (pixel line y is shown from T 224 * (80 + y)).
        call clear_all
        ld hl,text5
        call print_list
        call wait_release
        xor a
        ld (phase),a
anim:
        ei
        halt                    ; the IM2 handler returns with interrupts off
        call anim_frame
        ld a,(phase)
        inc a
        cp 48
        jr c,.ph
        xor a
.ph:    ld (phase),a
        call poll_key
        jr z,anim
        jp nc,pages             ; other key: start again from screen 1

;--- exit: mode off, page 0, clean screen, back to BASIC --------------------------
exit:
        xor a
        call set_mode           ; 512 off
        ld bc,PORT_PAGE
        ld a,PAGE_0
        out (c),a               ; page 0 at #C000 again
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

; set_mode: A -> #EFF7 and (mode)
set_mode:
        ld (mode),a
        ld bc,PORT_MODE
        out (c),a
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
; screen memory
; fill: HL = start, A = value, #1800 bytes
fill:
        ld (hl),a
        ld d,h
        ld e,l
        inc de
        ld bc,#17FF
        ldir
        ret

; clear_all: both pixel halves 0, both attribute halves in page 4 NEUTRAL
clear_all:
        xor a
        ld hl,#4000
        call fill
        xor a
        ld hl,#6000
        call fill
        ld a,NEUTRAL
        ld hl,#C000
        call fill
        ld a,NEUTRAL
        ld hl,#E000
        jr fill

; neutral8: 8x8 attributes of both halves (#5800, #7800) NEUTRAL
neutral8:
        ld hl,#5800
        ld de,#5801
        ld bc,767
        ld (hl),NEUTRAL
        ldir
        ld hl,#7800
        ld de,#7801
        ld bc,767
        ld (hl),NEUTRAL
        ldir
        ret

; line_addr: A = pixel row 0..191 -> HL = its first left pixel byte (#4000 + offset)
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

; for_lines: HL = routine, D = first line, E = end line (excluded); the routine is
; called with A = (cur_y) = line, HL = first left pixel byte; it may clobber all
for_lines:
        ld (.cb+1),hl
        ld a,e
        ld (y_end),a
        ld a,d
.loop:  ld (cur_y),a
        call line_addr
        ld a,(cur_y)
.cb:    call 0
        ld a,(y_end)
        ld b,a
        ld a,(cur_y)
        inc a
        cp b
        jr c,.loop
        ret

; screen 1 line: pixel patterns pat[y mod 16] (left byte, right byte), PAPER black,
; bright INK 1..7 stepping by one from byte to byte (left, right, left, ...), starting
; at 1 + y mod 7: a rainbow that changes in every pixel row of every byte
line_dashes:
        ld c,a
        and 15
        add a,a
        add a,low pat
        ld e,a
        ld d,high pat
        ld a,(de)
        ld b,a
        inc e
        ld a,(de)
        ld d,a                  ; D = right pattern
        ld e,b                  ; E = left pattern
        ld a,c
.mod:   sub 7
        jr nc,.mod
        add a,7+BRIGHT+1        ; attribute: BRIGHT, PAPER 0, INK 1..7
        ld b,32
.x:     ld (hl),e               ; left pixels
        set 7,h
        ld (hl),a               ; left attribute (page 4 #C000+)
        inc a
        cp BRIGHT+8
        jr c,.n1
        ld a,BRIGHT+1
.n1:    set 5,h
        ld (hl),a               ; right attribute (page 4 #E000+)
        res 7,h
        ld (hl),d               ; right pixels (#6000+)
        res 5,h
        inc a
        cp BRIGHT+8
        jr c,.n2
        ld a,BRIGHT+1
.n2:    inc l
        djnz .x
        ret

; screen 2 line: no pixels, left attributes barsA[y], right attributes barsB[y]
line_bars:
        ld e,a
        ld d,high barsA
        ld a,(de)
        ld c,a
        inc d                   ; barsB = barsA + 256
        ld a,(de)
        set 7,h
        ld b,32
.x:     ld (hl),c
        set 5,h
        ld (hl),a
        res 5,h
        inc l
        djnz .x
        ret

; screen 4 line: patterns of screen 1 in lines 16..95, bars of screen 2 below
line_cmp:
        cp 96
        jr c,line_dashes
        jr line_bars

; make_attr8: #5800 / #7800 = page 4 attribute of line 2 of every cell (left / right)
make_attr8:
        ld c,0                  ; C = char row
.r:     ld a,c
        add a,a
        add a,a
        add a,a
        add a,2
        call line_addr
        set 7,h                 ; HL = left attributes of line 8 * row + 2
        ld a,c
        rrca
        rrca
        rrca
        ld b,a
        and #E0
        ld e,a
        ld a,b
        and 3
        add a,#58
        ld d,a                  ; DE = #5800 + 32 * row
        push bc
        push hl
        push de
        ld bc,32
        ldir
        pop de
        pop hl
        set 5,h                 ; page 4 #E000+ -> #7800+
        set 5,d
        ld bc,32
        ldir
        pop bc
        inc c
        ld a,c
        cp 24
        jr c,.r
        ret

; draw_label: row 0 text for the current mode
draw_label:
        ld hl,label_mc
        ld a,(mode)
        cp MODE_MC
        jr z,.p
        ld hl,label_8x8
.p:     jp print_list

;----------------------------------------------------------------------------
; anim_frame: band rows ANIM_R0..ANIM_R1-1, line y: left attributes barsA[y + phase],
; right attributes barsB[y + 47 - phase] (left bars move up, right bars down).
; Per line: SP = end of the left attribute line (page 4 #C000+), 16 PUSHes, the same
; at #E000+ with the value from B'C'. ~430 T a line (beam: 224 T a line, but 17920 T
; behind at line 0): the last band line 119 is written by ~42800 T, shown from 44612 T.
anim_frame:
        ld (.sp+1),sp
        ld a,(phase)
        cpl                     ; -phase - 1
        add a,ANIM_R0*8+48      ; first line + 47 - phase
        exx
        ld c,a
        ld b,high barsB
        exx
        ld a,(phase)
        add a,ANIM_R0*8
        ld c,a
        ld b,high barsA         ; BC -> barsA[first line + phase]
        ld a,ANIM_R0
.row:   ld (cur_y),a            ; char row
        and #18                 ; H = 110 R4 R3 000, L = R2 R1 R0 00000, + 32
        or #C0
        ld h,a
        ld a,(cur_y)
        rrca
        rrca
        rrca
        and #E0
        add a,32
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
        set 5,h                 ; right attributes (#E000+)
        exx
        ld a,(bc)
        inc c
        exx
        ld d,a
        ld e,a
        ld sp,hl
        REPT 16
        push de
        ENDR
        res 5,h
        inc h                   ; next pixel row of the char row
        ENDR
        ld a,(cur_y)
        inc a
        cp ANIM_R1
        jp c,.row
.sp:    ld sp,0
        ret

;----------------------------------------------------------------------------
; text
; print_list: HL = list of (row 0..23, column, flags, low byte of the gradient,
; "text", 0) entries, ended by #FF. Column: 0..63 (8-point characters), with F_WIDE
; 0..31 (16-point characters). Gradient: one attribute per pixel row of the character
; (8 entries, 16 with F_TALL), tables in the page of grads.
print_list:
        ld a,(hl)
        cp #FF
        ret z
        ld (pr_row),a
        inc hl
        ld a,(hl)
        ld (pr_col),a
        inc hl
        ld a,(hl)
        ld (pr_flags),a
        inc hl
        ld a,(hl)
        ld (pr_grad),a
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

; draw_char: A = character at (pr_row), (pr_col) with (pr_flags), (pr_grad)
draw_char:
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,FONT
        add hl,de
        ld (dc_font),hl
        ld a,(pr_row)
        add a,a
        add a,a
        add a,a
        ld (dc_y),a             ; first pixel row
        xor a
        ld (dc_k),a             ; pixel row in the character 0..7 / 0..15
.line:  ld a,(dc_y)
        call line_addr          ; HL = row start (left byte of column 0)
        ld a,(pr_flags)
        and F_TALL
        ld a,(dc_k)
        jr z,.nt
        srl a                   ; tall: font row = k / 2
.nt:    ld de,(dc_font)
        add a,e                 ; (the 8 font bytes never cross a 256 boundary)
        ld e,a
        ld a,(de)
        ld c,a                  ; C = font byte
        ld a,(pr_grad)
        ld e,a
        ld a,(dc_k)
        add a,e
        ld e,a
        ld d,high grads
        ld a,(de)
        ld b,a                  ; B = attribute of this pixel row
        ld a,(pr_flags)
        rra
        jr c,.wide
        ld a,(pr_col)           ; narrow: byte column = col / 2, odd = right byte
        srl a
        jr nc,.l
        set 5,h
.l:     or l
        ld l,a
        ld (hl),c
        set 7,h
        call .attr
        jr .next
.wide:  ld a,(pr_col)
        or l
        ld l,a
        ld d,high expand
        ld a,c
        rrca
        rrca
        rrca
        rrca
        and 15
        add a,low expand
        ld e,a
        ld a,(de)
        ld (hl),a               ; left byte: high nibble doubled
        set 7,h
        call .attr
        set 5,h
        call .attr
        res 7,h
        ld a,c
        and 15
        add a,low expand
        ld e,a
        ld a,(de)
        ld (hl),a               ; right byte: low nibble doubled
.next:  ld hl,dc_y
        inc (hl)
        ld hl,dc_k
        inc (hl)
        ld a,(pr_flags)
        and F_TALL
        ld a,8
        jr z,.h8
        ld a,16
.h8:    cp (hl)
        jr nz,.line
        ret
.attr:  ld a,(pr_flags)
        and F_PIX
        ret nz
        ld (hl),b
        ret

;----------------------------------------------------------------------------
; texts: row, column, flags, gradient, "text", 0
FOOT    MACRO
        db 23, 1, 0, low g_white, "ENTER, A-G, W-T, P-Y, H-L = NEXT SCREEN      Q = EXIT TO BASIC", 0
        ENDM

text1:
        db 0, 0, 0, low g_title, "SCREEN 1: 512 POINTS, 1-POINT PATTERNS, INK OF EVERY 8x1 BYTE  ", 0
        FOOT
        db #FF

text2:
        db 0, 0, 0, low g_title, "SCREEN 2: PAPER EVERY PIXEL ROW, LEFT / RIGHT BYTE: OTHER BARS ", 0
        FOOT
        db #FF

text3:
        db 0, 0, 0, low g_title, "SCREEN 3: 64-COLUMN TEXT, A COLOUR GRADIENT ON EVERY PIXEL ROW ", 0
        db 2, 8, F_WIDE|F_TALL, low g_rain16, "512 MULTICOLOUR", 0
        db 5, 0, 0, low g_fire, "Pentagon 4096: OUT (#EFF7),#22 = 512x192 (D1) + multicolour (D5)", 0
        db 7, 0, 0, low g_sea, "Pixels: cell of 16 points = #4000+a (left 8), #6000+a (right 8)", 0
        db 8, 0, 0, low g_sea, "Attributes 8x1, page 4: left #C000+a, right #E000+a (#7FFD=#14)", 0
        db 10, 0, 0, low g_green, "Every 8x1 byte has its own INK, PAPER, BRIGHT and FLASH, so this", 0
        db 11, 0, 0, low g_green, "text gets a new colour on each of its pixel rows: 64 columns of", 0
        db 12, 0, 0, low g_green, "the ROM font, one byte a character, 24 lines, 1536 characters.", 0
        db 14, 6, F_WIDE, low g_gold, "WIDE: FONT x2 ACROSS", 0
        db 16, 0, 0, low g_rain8, " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_", 0
        db 17, 16, 0, low g_rain8, "`abcdefghijklmnopqrstuvwxyz{|}~", 127, 0
        db 19, 2, 0, low g_sea, "FLASH per byte: ", 0
        db 19, 18, 0, low g_flash, "THIS FLASHES", 0
        db 19, 31, 0, low g_sea, "   this does not   ", 0
        db 19, 50, 0, low g_flash2, "AND THIS", 0
        db 21, 6, 0, low g_inv, "  paper gradient: the PAPER changes on every pixel row  ", 0
        FOOT
        db #FF

text4:
        db 1, 1, 0, low g_sea, "Lines 16-95: INK steps every byte and row; 96-183: PAPER bars", 0
        db 23, 1, 0, low g_white, "TOGGLES EVERY SECOND   ENTER/A-G/W-T/P-Y/H-L = NEXT   Q = EXIT", 0
        db #FF

label_mc:
        db 0, 0, 0, low g_title, "#EFF7 = #22: 512 MULTICOLOUR 8x1, page 4 attributes             ", 0
        db #FF
label_8x8:
        db 0, 0, 0, low g_title, "#EFF7 = #02: 512 COLOUR 8x8, attributes #5800 / #7800           ", 0
        db #FF

text5:
        db 0, 0, 0, low g_title, "SCREEN 5: LEFT BYTES' BARS MOVE UP, RIGHT BYTES' BARS MOVE DOWN", 0
        db 1, 2, 0, low g_sea, "page 4 attributes of lines 24-119 rewritten each frame, ahead", 0
        db 2, 2, 0, low g_sea, "of the beam: 6144 bytes by PUSH right after INT (IM2)", 0
        db 5, 9, F_WIDE|F_TALL|F_PIX, 0, "PENTAGON  4096", 0
        db 9, 11, F_WIDE|F_TALL|F_PIX, 0, "512 x 192", 0
        db 13, 8, F_WIDE|F_PIX, 0, "MULTICOLOUR 8x1", 0
        db 17, 2, 0, low g_fire, "In 8x8 colour mode this would need a 16x8 cell of one colour;", 0
        db 18, 2, 0, low g_fire, "here every 8x1 byte (left / right half of a cell) has its own.", 0
        FOOT
        db #FF

;----------------------------------------------------------------------------
; tables
        ALIGN 256
; raster bars: PAPER per pixel row, INK white (text of screen 5). barsA: 6 bars of 8
; rows (black, hue, bright hue x4, hue, black), hues 1..6; barsB the same with hues
; 6..1, shifted by 4 rows. 48 rows repeated 5 times (index up to 239).
barsA:
        DUP 5
hue = 1
        DUP 6
        db 7, (hue<<3)|7, BRIGHT|(hue<<3)|7, BRIGHT|(hue<<3)|7, BRIGHT|(hue<<3)|7, BRIGHT|(hue<<3)|7, (hue<<3)|7, 7
hue = hue + 1
        EDUP
        EDUP
        ALIGN 256
barsB:
        DUP 5
hue = 6
        DUP 6
        db BRIGHT|(hue<<3)|7, BRIGHT|(hue<<3)|7, (hue<<3)|7, 7, 7, (hue<<3)|7, BRIGHT|(hue<<3)|7, BRIGHT|(hue<<3)|7
hue = hue - 1
        EDUP
        EDUP
        ALIGN 256
grads:  ; attribute per pixel row of a character (all in this page)
g_white: db BRIGHT|7, BRIGHT|7, BRIGHT|7, BRIGHT|7, BRIGHT|7, BRIGHT|7, BRIGHT|7, BRIGHT|7
g_title: db BRIGHT|(1<<3)|7, BRIGHT|(1<<3)|7, BRIGHT|(1<<3)|5, BRIGHT|(1<<3)|5
         db BRIGHT|(1<<3)|4, BRIGHT|(1<<3)|4, BRIGHT|(1<<3)|6, BRIGHT|(1<<3)|6
g_fire:  db BRIGHT|7, BRIGHT|6, BRIGHT|6, 6, BRIGHT|2, BRIGHT|2, 2, BRIGHT|3
g_sea:   db BRIGHT|7, BRIGHT|5, BRIGHT|5, 5, BRIGHT|1, BRIGHT|1, BRIGHT|3, 3
g_green: db BRIGHT|6, BRIGHT|4, BRIGHT|4, 4, BRIGHT|4, BRIGHT|5, 5, 4
g_gold:  db BRIGHT|7, BRIGHT|7, BRIGHT|6, BRIGHT|6, 6, 6, BRIGHT|2, 2
g_rain8: db BRIGHT|2, BRIGHT|6, BRIGHT|4, BRIGHT|5, BRIGHT|1, BRIGHT|3, BRIGHT|7, BRIGHT|6
g_flash: db FLASH|BRIGHT|(2<<3)|7, FLASH|BRIGHT|(2<<3)|7, FLASH|BRIGHT|(2<<3)|6, FLASH|BRIGHT|(2<<3)|6
         db FLASH|BRIGHT|(2<<3)|6, FLASH|BRIGHT|(2<<3)|7, FLASH|BRIGHT|(2<<3)|7, FLASH|(2<<3)|7
g_flash2: db FLASH|BRIGHT|(4<<3), FLASH|BRIGHT|(5<<3), FLASH|BRIGHT|(6<<3), FLASH|BRIGHT|(7<<3)
         db FLASH|BRIGHT|(6<<3), FLASH|BRIGHT|(5<<3), FLASH|BRIGHT|(4<<3), FLASH|(4<<3)
g_inv:   db BRIGHT|(1<<3), BRIGHT|(5<<3), BRIGHT|(4<<3), BRIGHT|(6<<3)
         db BRIGHT|(7<<3), BRIGHT|(6<<3), BRIGHT|(2<<3), BRIGHT|(3<<3)
g_rain16: db BRIGHT|2, BRIGHT|2, BRIGHT|6, BRIGHT|6, BRIGHT|4, BRIGHT|4, BRIGHT|5, BRIGHT|5
         db BRIGHT|1, BRIGHT|1, BRIGHT|3, BRIGHT|3, BRIGHT|7, BRIGHT|7, BRIGHT|6, 6
; pixel patterns of screen 1 (left byte, right byte) per pixel row mod 16
pat:    db #AA, #AA             ; 1 point on, 1 off
        db #55, #55             ; the same shifted by 1 point
        db #CC, #CC             ; 2 / 2
        db #33, #33
        db #EE, #EE             ; dashes 3 / 1
        db #77, #77
        db #F0, #F0             ; 4 / 4
        db #0F, #0F
        db #FF, #00             ; left byte only
        db #00, #FF             ; right byte only
        db #80, #01             ; cell edges
        db #18, #18             ; byte middles
        db #FE, #FE             ; long dashes 7 / 1
        db #92, #49             ; 1 / 2 across the cell
        db #FF, #FF             ; solid
        db #00, #00             ; empty (PAPER)
; nibble -> byte with every bit doubled (wide characters)
expand: db #00, #03, #0C, #0F, #30, #33, #3C, #3F
        db #C0, #C3, #CC, #CF, #F0, #F3, #FC, #FF
        ASSERT high expand == high ($-1) && high pat == high expand && high grads == high g_rain16

;----------------------------------------------------------------------------
; variables
saved_sp:  dw 0
from_sna:  db 0
mode:      db 0
cur_y:     db 0
y_end:     db 0
phase:     db 0
pr_row:    db 0
pr_col:    db 0
pr_flags:  db 0
pr_grad:   db 0
dc_font:   dw 0
dc_y:      db 0
dc_k:      db 0

code_end:
CODE_LEN   equ code_end - start
        ASSERT code_end <= IM2_TAB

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

        EMPTYTAP "m512demo.tap"
        SAVETAP  "m512demo.tap", BASIC, "m512demo", basic, BASIC_LEN, 10
        SAVETAP  "m512demo.tap", CODE, "m512demo", start, CODE_LEN
        SAVESNA  "m512demo.sna", sna_start
        SAVEBIN  "m512demo.bin", start, CODE_LEN
