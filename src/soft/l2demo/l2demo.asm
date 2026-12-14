; l2demo - Next Layer 2 demo for the DivGMX ZX video card (OSD item "Layer 2" on, 720x576)
;
; The host is a plain Pentagon 128 (Z80, no Z80N opcodes, no MMU / DMA / copper / sprites).
; The card listens to the bus and shows Layer 2 (256x192, a byte a pixel) over the ULA:
;   #123B (OUT only) D4 = 0: D0 write mapping (writes into #0000-#3FFF go to Layer 2), D1 visible,
;         D3 the mapping writes the shadow bank (NextReg #13) instead of #12, D7..D6 the 16 KB third
;         mapped at #0000 (never 3 here: that maps #4000-#BFFF too and those writes hit the host RAM)
;         D4 = 1: D2..D0 bank offset of the mapping (always 0 here)
;   NextReg: OUT (#243B),reg : OUT (#253B),value. #12 shown bank, #13 shadow bank, #14 transparent
;         colour, #16 / #17 scroll X / Y, #18 clip window (x1 x2 y1 y2), #1C D0 clip index 0, #40 palette
;         index, #41 colour RRRGGGBB, #44 9-bit colour (2 writes), #43 palette control, #69 D7 visible,
;         #70 palette offset (added to the high nibble of every pixel byte)
;   pixel (x, y) = byte y * 256 + x of the layer: third y / 64 = bank #12 + y / 64, at #0000 + (y & 63) * 256
;         + x while that third is mapped. A pixel is transparent (the ULA shows) if its palette colour
;         is #14 (default #E3) or it is outside the clip window.
; Nothing of the card can be read back (reads of #0000-#3FFF read the host ROM): the program keeps its
; own copies of everything. The card shows a change from the next host line: registers that change the
; picture are written in the top border (right after INT, before host line 80 = T 17920, where the card
; fetches layer line 0), pixel writes go only to banks that are not shown.
;
; Screens (ENTER or a key of A-G / W-T / P-Y / H-L = next screen, Q = Layer 2 off and back to BASIC):
;   1 default palette: 16 x 16 squares of the 256 colours (16 x 12 points each, colour = row * 16 +
;     column = RRRGGGBB), square #E3 transparent, clip window 8..247 x 8..183: the ULA (text pattern,
;     title in character row 0, keys in row 23) shows through square #E3 and around the clip window
;   2 transparency: gradient layer with five holes (#E3) with white rims over a colourful ULA picture
;   3 own palette: pixels 0..111 (top half) and 128..239 (bottom half) in diagonal bands; entries
;     0..111 = 9-bit colours written by #44, 128..239 = the same colours by #41 (8 bits); the palette
;     is rotated every frame (palette cycling, no pixel writes), #70 = 0 / 8 every 2 s swaps the halves
;   4 hardware scroll: a tiled picture with text scrolled by #16 / #17 one point a frame diagonally,
;     clip window y 16..183 keeps the ULA title (character rows 0, 1) and keys (row 23) still
;   5 double buffer: background in banks 8..10 and 11..13; four balls are drawn into the shadow bank
;     (#123B D3, NextReg #13) while the other is shown, #12 / #13 swapped every frame; the clip window
;     breathes (ULA outside it)
; After screen 5 the demo starts again from screen 1.
;
; Keys: only the half rows #FD (A S D F G), #FB (Q W E R T), #DF (P O I U Y) and #BF
; (ENTER L K J H) are read, one row per IN. The card takes its OSD keys from the host's reads of
; single rows (CS + SS + M opens its menu, 5..8 / ENTER work in it): the rows of CS, SS, M and 5..8
; are never read. For the same reason the ROM IM1 handler (KEY-SCAN reads every row) never runs:
; IM2 with a bare RET handler for the whole run, IM1 again only on the return to BASIC.
; No 128K paging is used (#7FFD untouched): runs on a Pentagon from 128 BASIC or 48 BASIC.
;
; Build: sjasmplus --sym=l2demo.sym l2demo.asm
;   -> l2demo.tap (BASIC loader + CODE), l2demo.sna (48K), l2demo.bin (code only)

        DEVICE ZXSPECTRUM48, #7FFF

P_L2      equ #123B             ; Layer 2 access port
P_SEL     equ #243B             ; NextReg select (+#100 = #253B NextReg value)
L2_MAP    equ #01               ; #123B D0: write mapping
L2_VIS    equ #02               ; #123B D1: visible
L2_SHD    equ #08               ; #123B D3: the mapping writes the shadow bank (#13)
TRANSP    equ #E3               ; transparent colour (#14 default)
FONT      equ #3D00-#100        ; ROM font, char code * 8 (codes from #20)
BRIGHT    equ #40
A_TITLE   equ BRIGHT|(1<<3)|7   ; bright white on blue
A_INFO    equ BRIGHT|(5<<3)     ; black on bright cyan
BALLS     equ 4                 ; screen 5 balls
IM2_TAB   equ #BE00             ; IM2 vector table (257 x #BF) -> handler at #BFBF (RET)
IM2_HND   equ #BFBF
; buffers made at run time (not in the .tap / .sna code)
BUF       equ #A800
SQ        equ #A800             ; squares 0..255 (words)
CYC9      equ #AA00             ; screen 3: 9-bit palette twice (224 x 2 bytes)
CYC8      equ #AC00             ; 8-bit palette twice (224 bytes)
PAT0      equ #AD00             ; pixel row pattern (k >> 1) mod 112, k 0..447
PAT1      equ #AF00             ; the same + 128
SPR       equ #B100             ; BALLS sprites of 16 x 16 (0 = transparent)
BUF_END   equ SPR+BALLS*256
        ASSERT BUF_END <= IM2_TAB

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
        call make_tables

pages:
        call scr1
        jp c,exit
        call scr2
        jp c,exit
        call scr3
        jp c,exit
        call scr4
        jp c,exit
        call scr5
        jp c,exit
        jp pages

;--- exit: Layer 2 off, clean screen, back to BASIC -------------------------------------
exit:
        call l2_defaults        ; #123B = 0 (hidden, no mapping), #69 = 0, registers + palette reset
        ld a,(from_sna)
        or a
        jr z,.basic
        di
        jp 0                    ; .sna: nothing to return to, reset
.basic:
        ld a,#38                ; pixels 0, attributes = BASIC default (#38)
        call ula_cls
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
; screens: each returns CF = 1 if Q was pressed
; scr_begin: Layer 2 hidden with all defaults, ULA = white on black + the text pattern
scr_begin:
        call l2_defaults
        ld a,7
        call ula_cls
        jp ula_busy

;--- screen 1: default palette, square #E3 transparent, clip window --------------------
scr1:
        call scr_begin
        ld hl,u_text1
        call ula_print
        ld a,L2_MAP
        call l2_set
        ld hl,r1
        call l2_rows
        ld hl,clip1
        call set_clip
        ld a,L2_VIS             ; visible, mapping off
        call l2_set
        jp wait_key

;--- screen 2: holes (#E3) in a gradient over the ULA ----------------------------------
scr2:
        call scr_begin
        ld a,L2_MAP
        call l2_set
        ld hl,r2
        call l2_rows
        ld hl,discs2
        call disc_list
        xor a
        ld b,10
        ld e,0
        call l2_bar             ; title bar
        ld a,182
        ld b,10
        ld e,0
        call l2_bar             ; keys bar
        ld hl,t2
        call l2_text
        ld a,L2_VIS
        call l2_set
        jp wait_key

;--- screen 3: own palette (#44 9-bit, #41 8-bit), cycling, #70 offset -----------------
scr3:
        call scr_begin
        ld a,L2_MAP
        call l2_set
        ld hl,r3
        call l2_rows
        xor a
        ld b,10
        ld e,112
        call l2_bar
        ld a,86
        ld b,20
        ld e,112
        call l2_bar
        ld a,182
        ld b,10
        ld e,112
        call l2_bar
        ld hl,t3
        call l2_text
        ld hl,pal3_fix          ; fixed entries (text, bars, #70 indicators)
        call pal_list
        xor a
        ld (ph),a
        ld (p3_cnt),a
        ld (p3_off),a
        call pal_frame          ; the first palette before the layer is shown
        ld a,L2_VIS
        call l2_set
        call wait_release
s3_loop:
        ei
        halt                    ; the IM2 handler returns with interrupts off
        call pal_frame          ; ~8.7 K T, all in the top border
        ld hl,p3_cnt
        inc (hl)
        ld a,(hl)
        cp 100
        jr c,.k
        ld (hl),0
        ld a,(p3_off)
        xor 8
        ld (p3_off),a
        ld e,a
        ld a,#70
        call nreg
.k:     ld a,(ph)
        inc a
        cp 112
        jr c,.p
        xor a
.p:     ld (ph),a
        call poll_key
        jr z,s3_loop
        ret

;--- screen 4: hardware scroll ---------------------------------------------------------
scr4:
        call scr_begin
        ld hl,u_text4
        call ula_print
        ld a,L2_MAP
        call l2_set
        ld hl,r4
        call l2_rows
        ld hl,t4
        call l2_text
        ld hl,clip4
        call set_clip
        xor a
        ld (sc_x),a
        ld (sc_y),a
        ld a,L2_VIS
        call l2_set
        call wait_release
s4_loop:
        ei
        halt
        ld a,(sc_x)
        ld e,a
        ld a,#16
        call nreg
        ld a,(sc_y)
        ld e,a
        ld a,#17
        call nreg
        ld hl,sc_x
        inc (hl)
        ld a,(sc_y)
        inc a
        cp 192
        jr c,.y
        xor a
.y:     ld (sc_y),a
        call poll_key
        jr z,s4_loop
        ret

;--- screen 5: double buffer + animated clip window ------------------------------------
scr5:
        call scr_begin
        ld hl,u_text5
        call ula_print
        ld a,L2_MAP             ; background into banks 8..10 (#12)
        call l2_set
        ld hl,r5
        call l2_rows
        ld a,L2_MAP|L2_SHD      ; and into banks 11..13 (#13)
        call l2_set
        ld hl,r5
        call l2_rows
        call make_sprites
        ld hl,b5_init
        ld de,balls
        ld bc,BALLS*4
        ldir
        xor a
        ld (b5_buf),a           ; buffer 0 (bank 8) shown
        ld (old0),a             ; no balls in either buffer yet
        ld (old1),a
        ld (ck),a
        inc a
        ld (ck_d),a
        ld a,L2_VIS|L2_MAP|L2_SHD   ; shown, writes into the shadow bank
        call l2_set
        call wait_release
s5_loop:
        ei
        halt
        call b5_frame
        call poll_key
        jr z,s5_loop
        ret

; b5_frame: show the buffer drawn in the last frame, draw the balls into the other one
b5_frame:
        ld a,(b5_buf)
        xor 1
        ld (b5_buf),a           ; buffer shown from now on
        ld e,8
        ld d,11
        jr z,.s
        ld e,11
        ld d,8
.s:     push de
        ld a,#12                ; shown bank
        call nreg
        pop de
        ld e,d
        ld a,#13                ; drawing (shadow) bank
        call nreg
        call clip_step          ; all registers written by ~T 700
        ld a,(b5_buf)
        or a
        ld hl,old1              ; back buffer = the other one
        jr z,.o
        ld hl,old0
.o:     ld (b5_old),hl
        ld a,(hl)
        or a
        jr z,.draw
        inc hl                  ; erase the balls drawn there two frames ago
        ld b,BALLS
.e:     push bc
        ld c,(hl)
        inc hl
        ld b,(hl)
        inc hl
        push hl
        call erase_spr
        pop hl
        pop bc
        djnz .e
.draw:  ld hl,(b5_old)
        ld (hl),1
        inc hl
        ex de,hl                ; DE = positions of this buffer
        ld hl,balls
        ld a,high SPR
        ld (b5_spr),a
        ld b,BALLS
.d:     push bc
        ld c,(hl)               ; x
        inc hl
        ld b,(hl)               ; y
        inc hl
        inc hl
        inc hl
        ld a,c
        ld (de),a
        inc de
        ld a,b
        ld (de),a
        inc de
        push hl
        push de
        ld a,(b5_spr)
        ld d,a
        call draw_spr
        ld hl,b5_spr
        inc (hl)
        pop de
        pop hl
        pop bc
        djnz .d
        ld hl,balls             ; move: x 0..240, y 0..176, bounce
        ld b,BALLS
.m:     ld a,241
        call bounce_c
        inc hl
        ld a,177
        call bounce_c
        inc hl
        inc hl
        inc hl
        djnz .m
        ret

; bounce_c: (HL) = coordinate, (HL + 2) = its step, A = limit + 1: coordinate + step, the step
; reversed at the limits. HL, B kept.
bounce_c:
        ld c,a
        inc hl
        inc hl
        ld a,(hl)
        dec hl
        dec hl
        add a,(hl)
        cp c
        jr c,.ok
        inc hl
        inc hl
        ld a,(hl)
        neg
        ld (hl),a
        dec hl
        dec hl
        add a,(hl)
.ok:    ld (hl),a
        ret

; clip_step: clip window x k..255-k, y 8+k/2..183-k/2, k = 0..48..0
clip_step:
        ld a,#1C
        ld e,1
        call nreg               ; clip index 0
        ld a,(ck)
        ld e,a
        ld a,#18
        call nreg               ; x1
        ld a,(ck)
        cpl
        ld e,a
        ld a,#18
        call nreg               ; x2 = 255 - k
        ld a,(ck)
        srl a
        add a,8
        ld e,a
        ld a,#18
        call nreg               ; y1
        ld a,(ck)
        srl a
        ld e,a
        ld a,183
        sub e
        ld e,a
        ld a,#18
        call nreg               ; y2
        ld a,(ck_d)
        ld b,a
        ld a,(ck)
        add a,b
        cp 49
        jr c,.ok
        ld a,b
        neg
        ld (ck_d),a
        ld b,a
        ld a,(ck)
        add a,b
.ok:    ld (ck),a
        ret

; draw_spr: B = y, C = x, D = sprite page (256 bytes, 0 = transparent) into the mapped layer
draw_spr:
        ld e,0
        ld a,b
        call l2_row
.r:     ld l,c
        REPT 16
        ld a,(de)
        inc e
        or a
        jr z,$+3
        ld (hl),a
        inc l
        ENDR
        ld a,e
        or a
        ret z
        inc b
        inc h
        ld a,b
        and 63
        jp nz,.r
        ld a,b                  ; next third
        call l2_row
        jp .r

; erase_spr: B = y, C = x: 16 x 16 points back to the background (colour of the line)
erase_spr:
        ld d,16
        ld a,b
        call l2_row
.r:     push hl
        ld h,high bgt
        ld l,b
        ld a,(hl)
        pop hl
        ld l,c
        REPT 16
        ld (hl),a
        inc l
        ENDR
        dec d
        ret z
        inc b
        inc h
        ld a,b
        and 63
        jr nz,.r
        ld a,b
        call l2_row
        jr .r

; make_sprites: SPR + n * 256 = shade map with the 3 colours of ball n
make_sprites:
        ld hl,bcols
        ld d,high SPR
        ld b,BALLS
.n:     push bc
        ld e,0
.i:     ld b,high shade
        ld c,e
        ld a,(bc)
        or a
        jr z,.z
        push hl
        dec a
        add a,l
        ld l,a
        jr nc,.c
        inc h
.c:     ld a,(hl)
        pop hl
.z:     ld (de),a
        inc e
        jr nz,.i
        inc hl
        inc hl
        inc hl
        inc d
        pop bc
        djnz .n
        ret

;----------------------------------------------------------------------------
; Layer 2 ports
; l2_set: A -> l2_flags and #123B (third 0)
l2_set:
        ld (l2_flags),a
l2out:  ld bc,P_L2
        out (c),a
        ret

; nreg: NextReg A = E (BC changed)
nreg:
        ld bc,P_SEL
        out (c),a
        inc b                   ; #253B
        out (c),e
        ret

; l2_defaults: Layer 2 hidden, mapping off, bank offset 0, registers and palette as after reset
l2_defaults:
        xor a
        ld (l2_flags),a
        call l2out
        ld a,#10                ; D4 = 1: bank offset 0
        call l2out
        ld hl,def_regs
.r:     ld a,(hl)
        cp #FF
        jr z,.pal
        inc hl
        ld e,(hl)
        inc hl
        call nreg
        jr .r
.pal:   ld a,#40                ; first Layer 2 palette = identity (#43 = #10 from the list)
        ld e,0
        call nreg
        ld a,#41
        ld bc,P_SEL
        out (c),a
        inc b
        xor a
.p:     out (c),a
        inc a
        jr nz,.p
        ret

; l2_row: A = layer line 0..191 -> that third mapped at #0000 (#123B = l2_flags + third),
; H = line & 63, L = 0. BC, DE kept.
l2_row:
        push bc
        ld h,a
        and #C0
        ld c,a
        ld a,(l2_flags)
        or c
        ld bc,P_L2
        out (c),a
        ld a,h
        and 63
        ld h,a
        ld l,0
        pop bc
        ret

; l2_rows: HL = row routine, called for lines 0..191 with HL = line start (third mapped),
; C = line; it may change every register
l2_rows:
        ld (rows_fn),hl
        xor a
.y:     ld (rows_y),a
        call l2_row
        ld a,(rows_y)
        ld c,a
        call .go
        ld a,(rows_y)
        inc a
        cp 192
        jr nz,.y
        ret
.go:    push hl
        ld hl,(rows_fn)
        ex (sp),hl
        ret                     ; jump to the routine, HL = line start

; l2_bar: A = first line, B = lines, E = colour: whole lines
l2_bar:
        push af
        push bc
        call l2_row
        ld b,0
.p:     ld (hl),e
        inc l
        djnz .p
        pop bc
        pop af
        inc a
        djnz l2_bar
        ret

; set_clip: HL = x1, x2, y1, y2
set_clip:
        ld a,#1C
        ld e,1
        call nreg
        ld a,#18
        ld bc,P_SEL
        out (c),a
        inc b
        ld d,4
.c:     ld a,(hl)
        out (c),a
        inc hl
        dec d
        jr nz,.c
        ret

; pal_list: HL = count, then (index, colour RRRGGGBB) pairs, by #40 / #41
pal_list:
        ld b,(hl)
        inc hl
.l:     push bc
        ld a,#40
        ld e,(hl)
        call nreg
        inc hl
        ld a,#41
        ld e,(hl)
        call nreg
        inc hl
        pop bc
        djnz .l
        ret

; pal_frame: entries 0..111 = 9-bit colours (ph..) by #44, 128..239 = 8-bit colours by #41
pal_frame:
        ld bc,P_SEL
        ld a,#40
        out (c),a
        inc b
        xor a
        out (c),a
        dec b
        ld a,#44
        out (c),a
        inc b
        ld a,(ph)
        ld l,a
        ld h,0
        add hl,hl
        ld de,CYC9
        add hl,de
        ld d,28                 ; 224 writes
.a:     REPT 8
        ld a,(hl)
        out (c),a
        inc hl
        ENDR
        dec d
        jr nz,.a
        dec b
        ld a,#40
        out (c),a
        inc b
        ld a,128
        out (c),a
        dec b
        ld a,#41
        out (c),a
        inc b
        ld a,(ph)
        ld l,a
        ld h,0
        ld de,CYC8
        add hl,de
        ld d,14                 ; 112 writes
.b:     REPT 8
        ld a,(hl)
        out (c),a
        inc hl
        ENDR
        dec d
        jr nz,.b
        ret

;----------------------------------------------------------------------------
; Layer 2 drawing (into the mapped bank)
; l2_text: HL = list of (y, x, ink, paper, flags, "text", 0), y = #FF ends; flags: bit 0 =
; double size, bit 1 = paper written (else the paper points are left as they are)
l2_text:
        ld a,(hl)
        cp #FF
        ret z
        ld de,tx_y
        ld bc,5
        ldir
.c:     ld a,(hl)
        inc hl
        or a
        jr z,l2_text
        push hl
        call l2_char
        pop hl
        ld a,(tx_f)
        and 1
        inc a
        rlca
        rlca
        rlca                    ; 8 / 16 points
        ld b,a
        ld a,(tx_x)
        add a,b
        ld (tx_x),a
        jr .c

; l2_char: A = character at (tx_x, tx_y)
l2_char:
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,FONT
        add hl,de
        ld (tc_font),hl
        ld a,(tx_y)
        ld (tc_y),a
        ld b,8
.row:   push bc
        ld hl,(tc_font)
        ld a,(hl)
        inc hl
        ld (tc_font),hl
        ld (tc_bits),a
        call tc_line
        ld a,(tx_f)
        rra
        call c,tc_line          ; double size: every font row twice
        pop bc
        djnz .row
        ret

; tc_line: font byte tc_bits at line tc_y (then tc_y + 1)
tc_line:
        ld a,(tc_y)
        ld c,a
        inc a
        ld (tc_y),a
        ld a,c
        call l2_row
        ld a,(tx_x)
        ld l,a
        ld a,(tc_bits)
        ld c,a
        ld a,(tx_ink)
        ld d,a
        ld a,(tx_pap)
        ld e,a
        ld b,8
.b:     sla c
        jr c,.ink
        ld a,(tx_f)
        and 2
        jr z,.skip
        ld a,e
        jr .put
.ink:   ld a,d
.put:   ld (hl),a
        inc l
        push af
        ld a,(tx_f)
        rra
        jr nc,.p1
        pop af
        ld (hl),a
        inc l
        jr .nx
.p1:    pop af
        jr .nx
.skip:  inc l
        ld a,(tx_f)
        rra
        jr nc,.nx
        inc l
.nx:    djnz .b
        ret

; disc_list: HL = list of (cx, cy, r, colour), cx = #FF ends
disc_list:
        ld a,(hl)
        cp #FF
        ret z
        ld de,dc_cx
        ld bc,4
        ldir
        push hl
        call l2_disc
        pop hl
        jr disc_list

; l2_disc: filled circle (dc_cx, dc_cy), radius dc_r, colour dc_col; lines clipped to 0..191,
; points to 0..255. Half width w of line d = the largest w with w^2 + d^2 <= r^2.
l2_disc:
        ld a,(dc_r)
        ld (dc_w),a
        call sq_a
        ld (dc_r2),hl
        xor a
        ld (dc_d),a
.d:
.w:     ld a,(dc_w)
        call sq_a
        ex de,hl
        ld a,(dc_d)
        call sq_a
        add hl,de
        ex de,hl                ; DE = w^2 + d^2
        ld hl,(dc_r2)
        or a
        sbc hl,de
        jr nc,.ok
        ld hl,dc_w
        dec (hl)
        jr .w
.ok:    ld a,(dc_cy)            ; line cy - d
        ld hl,dc_d
        sub (hl)
        call nc,dspan
        ld a,(dc_d)
        or a
        jr z,.n2
        ld hl,dc_cy             ; line cy + d
        add a,(hl)
        jr c,.n2
        cp 192
        call c,dspan
.n2:    ld hl,dc_d
        ld a,(dc_r)
        cp (hl)
        ret z
        inc (hl)
        jr .d

; dspan: A = line: points cx - w .. cx + w (clipped to 0..255) = dc_col
dspan:
        call l2_row
        ld a,(dc_cx)
        ld e,a
        ld a,(dc_w)
        ld d,a
        ld a,e
        sub d
        jr nc,.l0
        xor a
.l0:    ld l,a
        ld a,e
        add a,d
        jr nc,.r0
        ld a,255
.r0:    sub l
        ld b,a
        inc b
        ld a,(dc_col)
.p:     ld (hl),a
        inc l
        djnz .p
        ret

; sq_a: HL = A * A (from the table SQ). DE, BC kept.
sq_a:
        add a,a
        ld l,a
        ld a,high SQ
        adc a,0
        ld h,a
        ld a,(hl)
        inc l
        ld h,(hl)
        ld l,a
        ret

;----------------------------------------------------------------------------
; Layer 2 rows (HL = line start, C = line)
; r1: colour = (y / 12) * 16 + x / 16
r1:
        ld a,c
        ld b,0
.d:     sub 12
        jr c,.q
        inc b
        jr .d
.q:     ld a,b
        add a,a
        add a,a
        add a,a
        add a,a
        ld d,16
.s:     ld e,16
.p:     ld (hl),a
        inc l
        dec e
        jr nz,.p
        inc a
        dec d
        jr nz,.s
        ret

; r2: gradient R = y / 32 (0..5), G = x / 32, B = 2 (never #E3)
r2:
        ld a,c
        and #E0
        or 2
        ld d,8
.s:     ld e,32
.p:     ld (hl),a
        inc l
        dec e
        jr nz,.p
        add a,4
        dec d
        jr nz,.s
        ret

; r3: pixel = ((x + y) >> 1) mod 112, + 128 in the bottom half
r3:
        ex de,hl
        ld hl,PAT0
        ld a,c
        cp 96
        jr c,.t
        ld hl,PAT1
.t:     ld a,c
        add a,l
        ld l,a
        jr nc,.n
        inc h
.n:     ld bc,256
        ldir
        ret

; r4: tiles of 32 x 32: colour by (tx + ty) & 7, darker when tx ^ ty is odd; black grid lines
r4:
        ld a,c
        and 31
        jr nz,.t
        ld b,0                  ; grid line
.g:     ld (hl),a
        inc l
        djnz .g
        ret
.t:     ld a,c
        rlca
        rlca
        rlca
        and 7
        ld (r4_ty),a
        ld d,0
.s:     ld a,(r4_ty)
        add a,d
        and 7
        ld e,a
        ld a,(r4_ty)
        xor d
        rra
        push hl
        ld hl,tile_a
        jr nc,.a
        ld hl,tile_b
.a:     ld a,e
        add a,l
        ld l,a
        ld a,(hl)
        pop hl
        ld (hl),0               ; grid column
        inc l
        ld b,31
.p:     ld (hl),a
        inc l
        djnz .p
        inc d
        ld a,d
        cp 8
        jr nz,.s
        ret

; r5: background colour of the line (bgt)
r5:
        ld e,c
        ld d,high bgt
        ld a,(de)
        ld b,0
.p:     ld (hl),a
        inc l
        djnz .p
        ret

;----------------------------------------------------------------------------
; ULA screen
; ula_cls: pixels 0, attributes A
ula_cls:
        ld hl,#5800
        ld de,#5801
        ld bc,767
        ld (hl),a
        ldir
        ld hl,#4000
        ld de,#4001
        ld bc,#17FF
        ld (hl),0
        ldir
        ret

; ula_busy: character rows 1..22 = busy_txt (shifted 3 a row), attributes in diagonal bands
ula_busy:
        ld a,1
.r:     ld (u_row),a
        ld b,a
        add a,a
        add a,b
        and 31
        ld (ub_off),a
        xor a
        ld (u_col),a
.c:     ld a,(ub_off)
        ld hl,busy_txt
        add a,l
        ld l,a
        jr nc,$+3
        inc h
        ld a,(hl)
        call ula_char
        ld a,(u_row)
        ld b,a
        ld a,(u_col)
        add a,b
        rra
        rra
        and 7
        ld hl,busy_attr
        add a,l
        ld l,a
        ld a,(hl)
        push af
        call attr_addr
        pop af
        ld (hl),a
        ld a,(ub_off)
        inc a
        and 31
        ld (ub_off),a
        ld a,(u_col)
        inc a
        ld (u_col),a
        cp 32
        jr nz,.c
        ld a,(u_row)
        inc a
        cp 23
        jr nz,.r
        ret

; ula_print: HL = list of (row, column, attribute, "text", 0), #FF ends
ula_print:
        ld a,(hl)
        cp #FF
        ret z
        ld (u_row),a
        inc hl
        ld a,(hl)
        ld (u_col),a
        inc hl
        ld a,(hl)
        ld (u_attr),a
        inc hl
.c:     ld a,(hl)
        inc hl
        or a
        jr z,ula_print
        push hl
        call ula_char
        call attr_addr
        ld a,(u_attr)
        ld (hl),a
        ld hl,u_col
        inc (hl)
        pop hl
        jr .c

; ula_char: A = character at (u_row, u_col)
ula_char:
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,FONT
        add hl,de
        ex de,hl
        ld a,(u_row)
        ld b,a
        and #18
        or #40
        ld h,a
        ld a,b
        and 7
        rrca
        rrca
        rrca
        ld l,a
        ld a,(u_col)
        or l
        ld l,a
        ld b,8
.l:     ld a,(de)
        ld (hl),a
        inc de
        inc h
        djnz .l
        ret

; attr_addr: HL = attribute address of (u_row, u_col)
attr_addr:
        ld a,(u_row)
        rrca
        rrca
        rrca
        ld l,a
        and 3
        add a,#58
        ld h,a
        ld a,l
        and #E0
        ld l,a
        ld a,(u_col)
        or l
        ld l,a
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
; make_tables: squares, screen 3 palettes twice, pixel row patterns
make_tables:
        ld hl,0
        ld de,1
        ld bc,SQ
.sq:    ld a,l
        ld (bc),a
        inc bc
        ld a,h
        ld (bc),a
        inc bc
        add hl,de
        inc de
        inc de
        ld a,b
        cp high (SQ+512)
        jr nz,.sq
        ld hl,pal9
        ld de,CYC9
        ld bc,224
        ldir
        ld hl,pal9
        ld bc,224
        ldir
        ld hl,pal8
        ld de,CYC8
        ld bc,112
        ldir
        ld hl,pal8
        ld bc,112
        ldir
        ld hl,PAT0
        ld de,PAT1
        ld b,224
        xor a
.pt:    ld (hl),a
        inc hl
        ld (hl),a
        inc hl
        ld c,a
        add a,128
        ld (de),a
        inc de
        ld (de),a
        inc de
        ld a,c
        inc a
        cp 112
        jr c,.n
        xor a
.n:     djnz .pt
        ret

;----------------------------------------------------------------------------
; data
; NextReg defaults (pairs reg, value; #FF ends)
def_regs:
        db #69, 0, #12, 8, #13, 11, #14, TRANSP, #16, 0, #17, 0
        db #1C, 1, #18, 0, #18, 255, #18, 0, #18, 191, #70, 0
        db #43, #10             ; palette writes go to the first Layer 2 palette, it is shown
        db #FF

FOOT    MACRO
        db 23, 0, A_TITLE, " ENTER = NEXT SCREEN, Q = EXIT  ", 0
        ENDM

; screen 1
u_text1:
        db 0, 0, A_TITLE, "1: DEFAULT PALETTE + CLIP WINDOW", 0
        FOOT
        db #FF
clip1:  db 8, 247, 8, 183

; screen 2: rims (#FF) and holes (#E3)
discs2:
        db 56, 64, 34, #FF, 56, 64, 30, TRANSP
        db 150, 100, 44, #FF, 150, 100, 40, TRANSP
        db 226, 48, 24, #FF, 226, 48, 20, TRANSP
        db 92, 148, 24, #FF, 92, 148, 20, TRANSP
        db 214, 150, 20, #FF, 214, 150, 16, TRANSP
        db #FF
t2:     db 1, 4, #FF, 0, 2, "2: TRANSPARENT COLOUR #14 = #E3", 0
        db 12, 4, #FF, 0, 0, "PIXELS #E3: THE ULA SHOWS BELOW", 0
        db 183, 12, #FF, 0, 2, "ENTER = NEXT SCREEN, Q = EXIT", 0
        db #FF

; screen 3: ink 127 = white, paper 112 = black; 116 / 117 = indicators of #70 = 0 / 8
t3:     db 1, 0, 127, 112, 2, "3: PALETTE #44 9-BIT / #41 8-BIT", 0
        db 87, 8, 116, 112, 2, "#70=0: TOP 9-BIT, BOTTOM 8-BIT", 0
        db 96, 8, 117, 112, 2, "#70=8: TOP 8-BIT, BOTTOM 9-BIT", 0
        db 183, 12, 127, 112, 2, "ENTER = NEXT SCREEN, Q = EXIT", 0
        db #FF
pal3_fix:
        db 8
        db 112, #00, 127, #FF, 116, #FC, 117, #49
        db 240, #00, 255, #FF, 244, #49, 245, #FC
; triangle waves: R = tri(i), G = tri(i + 37), B = tri(i + 74), tri(k) = k / 7 rising over
; 0..55, (111 - k) / 7 falling over 56..111; 9-bit: RRRGGGBB, B0 (for #44); 8-bit: RRRGGGBB
pal9:
        db #16, #01, #16, #01, #16, #01, #16, #00, #16, #00, #1A, #00, #1A, #00, #3A, #00
        db #3A, #00, #3A, #00, #39, #01, #39, #01, #3D, #01, #3D, #01, #5D, #01, #5D, #01
        db #5D, #01, #5D, #00, #5D, #00, #5D, #00, #5D, #00, #7D, #00, #7D, #00, #7D, #00
        db #7C, #01, #7C, #01, #78, #01, #78, #01, #98, #01, #98, #01, #98, #01, #98, #00
        db #98, #00, #94, #00, #94, #00, #B4, #00, #B4, #00, #B4, #00, #B4, #00, #B4, #00
        db #B0, #00, #B0, #00, #D0, #00, #D0, #00, #D0, #00, #D0, #01, #D0, #01, #CC, #01
        db #CC, #01, #EC, #01, #EC, #01, #EC, #01, #ED, #00, #ED, #00, #E9, #00, #E9, #00
        db #E9, #00, #E9, #00, #E9, #00, #E9, #01, #E9, #01, #E5, #01, #E5, #01, #C5, #01
        db #C5, #01, #C5, #01, #C6, #00, #C6, #00, #C2, #00, #C2, #00, #A2, #00, #A2, #00
        db #A2, #00, #A2, #01, #A2, #01, #A2, #01, #A2, #01, #82, #01, #82, #01, #82, #01
        db #83, #00, #83, #00, #87, #00, #87, #00, #67, #00, #67, #00, #67, #00, #67, #01
        db #67, #01, #6B, #01, #6B, #01, #4B, #01, #4B, #01, #4B, #01, #4B, #01, #4B, #01
        db #4F, #01, #4F, #01, #2F, #01, #2F, #01, #2F, #01, #2F, #00, #2F, #00, #33, #00
        db #33, #00, #13, #00, #13, #00, #13, #00, #12, #01, #12, #01, #16, #01, #16, #01
pal8:
        db #16, #16, #16, #16, #16, #1A, #1A, #3A, #3A, #3A, #39, #39, #3D, #3D, #5D, #5D
        db #5D, #5D, #5D, #5D, #5D, #7D, #7D, #7D, #7C, #7C, #78, #78, #98, #98, #98, #98
        db #98, #94, #94, #B4, #B4, #B4, #B4, #B4, #B0, #B0, #D0, #D0, #D0, #D0, #D0, #CC
        db #CC, #EC, #EC, #EC, #ED, #ED, #E9, #E9, #E9, #E9, #E9, #E9, #E9, #E5, #E5, #C5
        db #C5, #C5, #C6, #C6, #C2, #C2, #A2, #A2, #A2, #A2, #A2, #A2, #A2, #82, #82, #82
        db #83, #83, #87, #87, #67, #67, #67, #67, #67, #6B, #6B, #4B, #4B, #4B, #4B, #4B
        db #4F, #4F, #2F, #2F, #2F, #2F, #2F, #33, #33, #13, #13, #13, #12, #12, #16, #16

; screen 4
u_text4:
        db 0, 0, A_TITLE, "4: HARDWARE SCROLL #16 / #17    ", 0
        db 1, 0, A_INFO, "CLIP Y 16..183: ULA ROWS 0,1,23 ", 0
        FOOT
        db #FF
clip4:  db 0, 255, 16, 183
t4:     db 40, 72, #FF, 0, 3, "LAYER 2", 0
        db 64, 80, #FF, 0, 3, "SCROLL", 0
        db 100, 24, #FF, 0, 2, "256 x 192, WRAPS IN X AND Y", 0
        db 150, 216, #FF, 0, 3, "WRAPS", 0
        db #FF

; screen 5
u_text5:
        db 0, 0, A_TITLE, "5: DOUBLE BUFFER #12/#13 + CLIP ", 0
        FOOT
        db #FF
b5_init:                        ; x, y, dx, dy
        db 20, 30, 2, 1
        db 200, 40, -3, 2
        db 100, 120, 1, -2
        db 60, 150, 3, -1
        ASSERT $ - b5_init == BALLS*4
bcols:                          ; dark, middle, light
        db #60, #E0, #F2        ; red
        db #08, #1C, #9E        ; green
        db #01, #03, #4F        ; blue
        db #6C, #FC, #FE        ; yellow

busy_txt:
        db "ULA SCREEN UNDER THE LAYER 2 -- "
        ASSERT $ - busy_txt == 32

;----------------------------------------------------------------------------
; aligned tables
        ALIGN 256
; ball shade map 16 x 16: 0 transparent, 1 dark, 2 middle, 3 light (circle r 7.3, light
; from the upper left)
shade:
        db #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00
        db #00, #00, #00, #00, #00, #02, #02, #02, #02, #01, #01, #00, #00, #00, #00, #00
        db #00, #00, #00, #02, #02, #02, #02, #02, #02, #02, #01, #01, #01, #00, #00, #00
        db #00, #00, #02, #02, #03, #03, #03, #02, #02, #02, #02, #01, #01, #01, #00, #00
        db #00, #00, #02, #03, #03, #03, #03, #03, #02, #02, #02, #01, #01, #01, #00, #00
        db #00, #02, #02, #03, #03, #03, #03, #03, #02, #02, #02, #01, #01, #01, #01, #00
        db #00, #02, #02, #03, #03, #03, #03, #03, #02, #02, #02, #01, #01, #01, #01, #00
        db #00, #02, #02, #02, #03, #03, #03, #02, #02, #02, #02, #01, #01, #01, #01, #00
        db #00, #02, #02, #02, #02, #02, #02, #02, #02, #02, #01, #01, #01, #01, #01, #00
        db #00, #01, #02, #02, #02, #02, #02, #02, #02, #01, #01, #01, #01, #01, #01, #00
        db #00, #01, #01, #02, #02, #02, #02, #02, #01, #01, #01, #01, #01, #01, #01, #00
        db #00, #00, #01, #01, #01, #01, #01, #01, #01, #01, #01, #01, #01, #01, #00, #00
        db #00, #00, #01, #01, #01, #01, #01, #01, #01, #01, #01, #01, #01, #01, #00, #00
        db #00, #00, #00, #01, #01, #01, #01, #01, #01, #01, #01, #01, #01, #00, #00, #00
        db #00, #00, #00, #00, #00, #01, #01, #01, #01, #01, #01, #00, #00, #00, #00, #00
        db #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00, #00
        ALIGN 256
; screen 5 background colour of every line: R = y / 24, B = 3 - y / 48, green line every 16
bgt:
        db #03, #03, #03, #03, #03, #03, #03, #03, #03, #03, #03, #03, #03, #03, #03, #1C
        db #03, #03, #03, #03, #03, #03, #03, #03, #23, #23, #23, #23, #23, #23, #23, #1C
        db #23, #23, #23, #23, #23, #23, #23, #23, #23, #23, #23, #23, #23, #23, #23, #1C
        db #42, #42, #42, #42, #42, #42, #42, #42, #42, #42, #42, #42, #42, #42, #42, #1C
        db #42, #42, #42, #42, #42, #42, #42, #42, #62, #62, #62, #62, #62, #62, #62, #1C
        db #62, #62, #62, #62, #62, #62, #62, #62, #62, #62, #62, #62, #62, #62, #62, #1C
        db #81, #81, #81, #81, #81, #81, #81, #81, #81, #81, #81, #81, #81, #81, #81, #1C
        db #81, #81, #81, #81, #81, #81, #81, #81, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #1C
        db #A1, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #A1, #1C
        db #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #1C
        db #C0, #C0, #C0, #C0, #C0, #C0, #C0, #C0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #1C
        db #E0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #E0, #1C
tile_a: db #E0, #F0, #FC, #1C, #1F, #03, #83, #C3
tile_b: db #60, #68, #6C, #0C, #0D, #01, #41, #61
busy_attr:                      ; bright papers 1..7, contrasting ink
        db BRIGHT|(1<<3)|7, BRIGHT|(2<<3)|7, BRIGHT|(3<<3)|7, BRIGHT|(4<<3)
        db BRIGHT|(5<<3), BRIGHT|(6<<3), BRIGHT|(7<<3), BRIGHT|(3<<3)|7
        ASSERT high bgt == high ($-1)

;----------------------------------------------------------------------------
; variables
vars:
saved_sp:  dw 0
from_sna:  db 0
l2_flags:  db 0                 ; #123B bits kept by l2_row (map, visible, shadow)
rows_fn:   dw 0
rows_y:    db 0
u_row:     db 0
u_col:     db 0
u_attr:    db 0
ub_off:    db 0
tx_y:      db 0                 ; l2_text (copied 5 in this order)
tx_x:      db 0
tx_ink:    db 0
tx_pap:    db 0
tx_f:      db 0
tc_font:   dw 0
tc_y:      db 0
tc_bits:   db 0
dc_cx:     db 0                 ; l2_disc (disc_list copies 4)
dc_cy:     db 0
dc_r:      db 0
dc_col:    db 0
dc_w:      db 0
dc_d:      db 0
dc_r2:     dw 0
r4_ty:     db 0
ph:        db 0                 ; screen 3: palette phase 0..111
p3_cnt:    db 0
p3_off:    db 0
sc_x:      db 0                 ; screen 4 scroll
sc_y:      db 0
b5_buf:    db 0                 ; screen 5: buffer shown (0 = bank 8, 1 = bank 11)
b5_old:    dw 0
b5_spr:    db 0
ck:        db 0                 ; clip k
ck_d:      db 0
balls:     ds BALLS*4           ; x, y, dx, dy
old0:      ds 1+BALLS*2         ; buffer 0 (bank 8): valid, then x, y of each ball drawn
old1:      ds 1+BALLS*2         ; buffer 1 (bank 11)

code_end:
CODE_LEN   equ code_end - start
        ASSERT code_end <= BUF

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

        EMPTYTAP "l2demo.tap"
        SAVETAP  "l2demo.tap", BASIC, "l2demo", basic, BASIC_LEN, 10
        SAVETAP  "l2demo.tap", CODE, "l2demo", start, CODE_LEN
        SAVESNA  "l2demo.sna", sna_start
        SAVEBIN  "l2demo.bin", start, CODE_LEN
