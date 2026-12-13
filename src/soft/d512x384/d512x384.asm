; d512x384 - "512x384" demo for the DivGMX ZX video card (OSD "512x384" = On)
;
; The host runs plain Pentagon 512x192: OUT (#EFF7),#02 (colour 8x8; mono with the card's
; OSD "512x192" = Mono) or #22 (512 multicolour, attributes 8x1), #00 off. The card set to
; "512x384" shows 384 lines: final line Y (0..383) = 512x192 line Y >> 1 of screen 5 when Y
; is even, of screen 7 when Y is odd. The host never switches screens (#7FFD D3 = 0).
;   pixels of a screen: every 16-point cell of a row = byte +#0000+a (left 8 points), then
;           byte +#2000+a (right 8 points), a = usual ZX pixel offset (0..#17FF)
;   colour 8x8: attribute of a left byte +#1800 + attribute offset, right byte +#3800 + it
;   multicolour: screen 5 attributes page 4 #0000+a / #2000+a, screen 7 page 6 the same
; Screen 5 is page 5 at #4000, screen 7 is page 7 at #C000 (#7FFD = #17: 48 ROM, page 7,
; screen 5 shown). So in this program the final line Y has its left bytes at
; yaddr(Y) = (Y odd ? #C000 : #4000) + ZX line address of Y >> 1, right bytes at +#2000.
; Page 7 stays paged in while drawing; pages 4 / 6 only for the multicolour attributes.
;
; Screens (ENTER or a key of A-G / W-T / P-Y / H-L = next screen, Q = mode off and back
; to BASIC):
;   1 resolution test: grid every 16 / 8 points over 512x384, frame, 1-point patches (checker,
;     odd lines only, even lines only, columns), circles and a fan of lines
;   2 text: 64 columns x 48 rows of the ROM font, each character 8 final lines high
;   3 colour 8x8: even and odd lines have their own attributes (screen 5 / screen 7): an 8x8
;     matrix of ink pairs, striped text, warm / cool mixes
;   4 multicolour (#EFF7 = #22): 8x1 attributes in pages 4 and 6, a colour for each of the
;     384 lines: copper bars in 1-line steps, rainbows
;   5 animation: two horizontal 1-point lines (1 and 3 lines a frame) and one vertical (3
;     points a frame) moving by XOR, written in raster order ahead of the card's reading
; After screen 5 the demo starts again from screen 1.
;
; Keys: only the half rows #FD (A S D F G), #FB (Q W E R T), #DF (P O I U Y) and #BF
; (ENTER L K J H) are read, one row per IN. The DivGMX ZX video card takes its OSD keys
; from the host's reads of single rows (CS + SS + M opens its menu, 5..8 / ENTER work in
; it): the rows of CS, SS, M and 5..8 are never read, so the menu cannot open while the
; demo runs. For the same reason the ROM IM1 handler (KEY-SCAN reads every row) never runs:
; IM2 with a bare RET handler for the whole run, IM1 again only on the return to BASIC.
;
; Page 7 #EC00-#FFFF (128 BASIC editor workspace) is saved at #A000 and put back on exit.
;
; Build: sjasmplus --sym=d512x384.sym d512x384.asm
;   -> d512x384.tap (BASIC loader + CODE), d512x384.sna (48K), d512x384.bin (code only)

        DEVICE ZXSPECTRUM48, #7FFF

PORT_MODE equ #EFF7
MODE_8X8  equ #02               ; 512x192, 8x8 attributes
MODE_MC   equ #22               ; 512x192 + multicolour 8x1
PORT_PAGE equ #7FFD
PAGE_0    equ #10               ; 48 ROM + RAM page 0 (as BASIC had it)
PAGE_4    equ #14               ; 48 ROM + page 4 (multicolour attributes of screen 5)
PAGE_6    equ #16               ; 48 ROM + page 6 (multicolour attributes of screen 7)
PAGE_7    equ #17               ; 48 ROM + page 7 (screen 7), screen 5 shown
FONT      equ #3D00-#100        ; ROM font, char code * 8 (codes from #20)
BRIGHT    equ #40
A_TEXT    equ BRIGHT|7          ; bright white on black
A_TITLE   equ BRIGHT|(1<<3)|7   ; bright white on blue
SAVE7     equ #A000             ; copy of page 7 #EC00-#FFFF
SAVE7_LEN equ #1400
IM2_TAB   equ #BE00             ; IM2 vector table (257 x #BF) -> handler at #BFBF (RET)
IM2_HND   equ #BFBF
F_WIDE    equ 1                 ; print flags: font doubled across a 16-point cell
F_TALL    equ 2                 ;   every font row twice (16 final lines)
AY0       equ 18                ; animation: moving lines inside final lines AY0..AY1
AY1       equ 365
LY0       equ AY0/2             ; = 512x192 lines LY0..LY1 of both screens
LY1       equ AY1/2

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
        call check_pages
        jr z,.paged
        ld hl,#5800             ; no 128K paging: red screen, any key = exit
        ld de,#5801
        ld bc,767
        ld (hl),#10
        ldir
        ld a,2
        out (#FE),a
        call wait_key
        jp exit
.paged:
        ld a,1
        ld (paged_ok),a
        ld hl,#EC00             ; page 7 is in: save the 128 BASIC editor area
        ld de,SAVE7
        ld bc,SAVE7_LEN
        ldir
        ld a,A_TEXT             ; neutral attributes on both screens before the mode
        call clear_all
        ld a,MODE_8X8
        call set_mode

pages:
;--- screen 1: resolution test --------------------------------------------------------
        ld a,A_TEXT
        call clear_all
        call draw_grid
        ld hl,boxes1
        call box_list
        ld hl,circles1
        call circle_list
        ld hl,lines1
        call line_list
        ld hl,attrs1
        call attr_list
        ld hl,text1
        call print_list
        call wait_key
        jp c,exit
;--- screen 2: 64 x 48 characters ------------------------------------------------------
        ld a,A_TEXT
        call clear_all
        ld hl,attrs2
        call attr_list
        call text_page
        ld hl,text2
        call print_list
        call wait_key
        jp c,exit
;--- screen 3: colour 8x8, own attributes for even and odd lines -----------------------
        ld a,A_TEXT
        call clear_all
        call colour_page
        ld hl,text3
        call print_list
        call wait_key
        jp c,exit
;--- screen 4: multicolour 8x1 on 384 lines --------------------------------------------
        ld a,A_TEXT
        call clear_all
        call mc_fill
        ld hl,text4
        call print_list
        ld a,MODE_MC
        call set_mode
        call wait_key
        push af
        ld a,MODE_8X8
        call set_mode
        pop af
        jp c,exit
;--- screen 5: moving lines -------------------------------------------------------------
; The IM2 handler is a bare RET (interrupts stay off after it): the work starts
; ~35 T after INT and runs with DI. anim_frame XORs the old and new lines in raster order
; (512x192 line by line, screen 5 then screen 7 of each), always ahead of the card, which
; fetches final line Y at about host line 30 + (Y - 1) * 0.74 (T 224 * that).
        ld a,A_TEXT
        call clear_all
        ld hl,attrs5
        call attr_list
        ld de,AY0-2
        ld bc,#FFFF
        call grid_row           ; frame lines above and below the moving lines
        ld de,AY1+2
        ld bc,#FFFF
        call grid_row
        ld hl,text5
        call print_list
        ld hl,an_init           ; start positions
        ld de,an_h1
        ld bc,an_init_len
        ldir
        ld a,1
        ld (an_first),a
        call wait_release
anim:
        ei
        halt                    ; the IM2 handler returns with interrupts off
        call anim_frame
        call anim_step
        call poll_key
        jr z,anim
        jp nc,pages             ; other key: start again from screen 1

;--- exit: mode off, page 7 back, page 0, clean screen, back to BASIC -----------------
exit:
        xor a
        call set_mode           ; 512x192 off
        ld a,(paged_ok)
        or a
        jr z,.nopg
        ld a,PAGE_7
        call set_page
        xor a                   ; screen 7 cleared up to the editor area
        ld hl,#C000
        ld bc,#2C00
        call fill_mem
        ld hl,SAVE7             ; 128 BASIC editor area back
        ld de,#EC00
        ld bc,SAVE7_LEN
        ldir
.nopg:  ld a,PAGE_0
        call set_page           ; page 0 at #C000 again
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

; set_mode: A -> #EFF7
set_mode:
        push bc
        ld bc,PORT_MODE
        out (c),a
        pop bc
        ret

; set_page: A -> #7FFD
set_page:
        push bc
        ld bc,PORT_PAGE
        out (c),a
        pop bc
        ret

; check_pages: ZF = 1 if pages 0, 4, 6, 7 are different RAM at #C000; page 7 left in
check_pages:
        ld hl,pg_list
        ld de,pg_save
        ld b,4
.s:     ld a,(hl)
        call set_page
        ld a,(#C000)
        ld (de),a
        inc hl
        inc de
        djnz .s
        ld hl,pg_list
        ld b,4
.w:     ld a,(hl)
        call set_page
        ld a,b
        add a,#A0
        ld (#C000),a
        inc hl
        djnz .w
        ld hl,pg_list
        ld bc,#0400             ; B = 4 pages, C = errors
.r:     ld a,(hl)
        call set_page
        ld a,(#C000)
        sub #A0
        cp b
        jr z,.ok
        inc c
.ok:    inc hl
        djnz .r
        ld hl,pg_list           ; bytes back (in the same order: right also without paging)
        ld de,pg_save
        ld b,4
.x:     ld a,(hl)
        call set_page
        ld a,(de)
        ld (#C000),a
        inc hl
        inc de
        djnz .x
        ld a,c
        or a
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
; fill_mem: HL = start, BC = length (>= 1), A = value
fill_mem:
        ld (hl),a
        dec bc
        ld a,b
        or c
        ret z
        ld d,h
        ld e,l
        inc de
        ldir
        ret

; clear_all: pixels of both screens 0, 8x8 attributes of both screens A (page 7 in)
clear_all:
        push af
        ld hl,#4000
        call .pix
        ld hl,#6000
        call .pix
        ld hl,#C000
        call .pix
        ld hl,#E000
        call .pix
        pop af
        ld hl,#5800
        call .att
        ld hl,#7800
        call .att
        ld hl,#D800
        call .att
        ld hl,#F800
.att:   push af
        ld bc,768
        call fill_mem
        pop af
        ret
.pix:   xor a
        ld bc,#1800
        jr fill_mem

; line_addr: A = 512x192 line 0..191 -> HL = its first left pixel byte in screen 5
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

; yaddr: DE = final line Y 0..383 -> HL = first left pixel byte of that line
; (screen 5 #4000+ for even Y, screen 7 #C000+ for odd Y). BC, DE kept.
yaddr:
        ld a,d
        rra
        ld a,e
        rra                     ; A = Y >> 1, CF = Y odd
        ld l,a
        ld a,0
        rra                     ; A = #80 if odd
        or #40
        ld h,a
        ld a,l
        and 7
        or h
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

; plot: BC = x 0..511, DE = Y 0..383: set the point. BC, DE kept.
plot:
        call yaddr
        ld a,c
        and 8
        jr z,.l
        set 5,h                 ; right byte of the cell
.l:     ld a,c
        and #F0
        or b
        rrca
        rrca
        rrca
        rrca                    ; A = x >> 4 (B = 0 / 1)
        or l
        ld l,a
        push de
        ld a,c
        and 7
        add a,low bitmask
        ld e,a
        ld d,high bitmask
        ld a,(de)
        or (hl)
        ld (hl),a
        pop de
        ret

; grid_row: DE = Y, B = left byte, C = right byte of every cell; then point x = 511 set
grid_row:
        call yaddr
        ld e,32
.x:     ld (hl),b
        set 5,h
        ld (hl),c
        res 5,h
        inc l
        dec e
        jr nz,.x
        dec l
        set 5,h
        set 0,(hl)
        ret

; draw_grid: 1-point grid over 512x384: vertical lines x = 16k solid, x = 16k + 8 dotted
; (even Y), horizontal Y = 16k solid, Y = 16k + 8 dotted (even x), frame x = 511, Y = 383
draw_grid:
        ld de,0
.y:     push de
        ld a,e
        and 15
        jr nz,.n0
        ld bc,#FFFF
        jr .go
.n0:    cp 8
        jr nz,.n8
        ld bc,#AAAA
        jr .go
.n8:    ld bc,#8000
        bit 0,e
        jr nz,.go
        ld c,#80
.go:    call grid_row
        pop de
        inc de
        ld hl,383
        or a
        sbc hl,de
        jr nz,.y
        ld bc,#FFFF             ; bottom line Y = 383 (screen 7 line 191)
        jp grid_row

;----------------------------------------------------------------------------
; fill_box: rectangle x8 (fb_x, 8-point units 0..63), width fb_w units, lines fb_y..
; fb_y + fb_h - 1; bytes fb_pe on even lines, fb_po on odd lines
fill_box:
        ld hl,(fb_h)
.y:     push hl
        ld de,(fb_y)
        call yaddr
        ld a,(fb_po)
        bit 0,e
        jr nz,.o
        ld a,(fb_pe)
.o:     ld c,a
        ld a,(fb_x)
        ld e,a
        ld a,(fb_w)
        ld b,a
.x:     push hl
        ld a,e
        srl a
        jr nc,.l
        set 5,h
.l:     or l
        ld l,a
        ld (hl),c
        pop hl
        inc e
        djnz .x
        ld hl,(fb_y)
        inc hl
        ld (fb_y),hl
        pop hl
        dec hl
        ld a,h
        or l
        jr nz,.y
        ret

; box_list: HL = list of (x8, w8, Y (word), h (word), even byte, odd byte), #FF ends
box_list:
        ld a,(hl)
        cp #FF
        ret z
        ld de,fb_x
        ld bc,8
        ldir
        push hl
        call fill_box
        pop hl
        jr box_list

; attr_box: 8x8 attributes: x8 ab_x, width ab_w units, attribute rows ab_r.. (ab_n rows);
; ab_a5 into screen 5 (#5800 / #7800), ab_a7 into screen 7 (#D800 / #F800)
attr_box:
        ld a,(ab_r)
        ld c,a
        ld a,(ab_n)
        ld b,a
.row:   push bc
        ld a,c                  ; HL = #5800 + 32 * row
        and 7
        rrca
        rrca
        rrca
        ld l,a
        ld a,c
        rrca
        rrca
        rrca
        and 3
        add a,#58
        ld h,a
        ld a,(ab_x)
        ld e,a
        ld a,(ab_w)
        ld b,a
.col:   push hl
        ld a,e
        srl a
        jr nc,.l
        set 5,h
.l:     or l
        ld l,a
        ld a,(ab_a5)
        ld (hl),a
        set 7,h
        ld a,(ab_a7)
        ld (hl),a
        pop hl
        inc e
        djnz .col
        pop bc
        inc c
        djnz .row
        ret

; attr_list: HL = list of (x8, w8, row, rows, attr 5, attr 7), #FF ends
attr_list:
        ld a,(hl)
        cp #FF
        ret z
        ld de,ab_x
        ld bc,6
        ldir
        push hl
        call attr_box
        pop hl
        jr attr_list

;----------------------------------------------------------------------------
; draw_line: (lx0, ly0) -> (lx1, ly1), Bresenham, all words
draw_line:
        ld hl,(lx1)
        ld de,(lx0)
        ld bc,1
        or a
        sbc hl,de
        jr nc,.dx
        call neg_hl
        ld bc,-1
.dx:    ld (ldx),hl
        ld (lsx),bc
        ld hl,(ly1)
        ld de,(ly0)
        ld bc,1
        or a
        sbc hl,de
        jr nc,.dy
        call neg_hl
        ld bc,-1
.dy:    ld (lsy),bc
        call neg_hl             ; dy = -|y1 - y0|
        ld (ldy),hl
        ld de,(ldx)
        add hl,de
        ld (lerr),hl            ; err = dx + dy
.loop:  ld bc,(lx0)
        ld de,(ly0)
        call plot
        ld hl,(lx0)
        ld de,(lx1)
        or a
        sbc hl,de
        jr nz,.go
        ld hl,(ly0)
        ld de,(ly1)
        or a
        sbc hl,de
        ret z
.go:    ld hl,(lerr)
        add hl,hl
        ld (le2),hl             ; e2 = 2 * err
        ld de,(ldy)
        or a
        sbc hl,de
        jp m,.nx                ; e2 < dy
        ld hl,(lerr)
        ld de,(ldy)
        add hl,de
        ld (lerr),hl
        ld hl,(lx0)
        ld de,(lsx)
        add hl,de
        ld (lx0),hl
.nx:    ld hl,(ldx)
        ld de,(le2)
        or a
        sbc hl,de
        jp m,.loop              ; e2 > dx
        ld hl,(lerr)
        ld de,(ldx)
        add hl,de
        ld (lerr),hl
        ld hl,(ly0)
        ld de,(lsy)
        add hl,de
        ld (ly0),hl
        jr .loop

neg_hl:
        ex de,hl
        ld hl,0
        or a
        sbc hl,de
        ret

; line_list: HL = list of (x0, y0, x1, y1) words, x0 = #FFFF ends
line_list:
        ld a,(hl)
        inc hl
        and (hl)
        dec hl
        inc a
        ret z
        ld de,lx0
        ld bc,8
        ldir
        push hl
        call draw_line
        pop hl
        jr line_list

; draw_circle: centre (ccx, ccy) words, radius (crad) 1..127, midpoint algorithm
draw_circle:
        ld a,(crad)
        ld (c_x),a
        xor a
        ld (c_y),a
        ld a,(crad)             ; d = 1 - r
        ld e,a
        ld d,0
        ld hl,1
        or a
        sbc hl,de
        ld (c_d),hl
.loop:  ld a,(c_x)
        ld b,a
        ld a,(c_y)
        cp b
        jr z,.pts
        ret nc                  ; y > x: done
.pts:   call circle8
        ld hl,c_y
        inc (hl)                ; y + 1
        ld hl,(c_d)
        bit 7,h
        jr z,.dpos
        ld a,(c_y)              ; d < 0: d += 2y + 1
        ld e,a
        ld d,0
        add hl,de
        add hl,de
        inc hl
        ld (c_d),hl
        jr .loop
.dpos:  ld a,(c_x)              ; else x - 1, d += 2 (y - x) + 1
        dec a
        ld (c_x),a
        ld e,a
        ld a,(c_y)
        sub e                   ; y - x (small, may be negative)
        ld e,a
        add a,a
        sbc a,a
        ld d,a
        add hl,de
        add hl,de
        inc hl
        ld (c_d),hl
        jr .loop

; circle8: the 8 points (ccx +- c_x, ccy +- c_y), (ccx +- c_y, ccy +- c_x)
circle8:
        ld hl,(ccx)
        ld a,(c_x)
        call .pm
        ld (cxpx),hl
        ld (cxmx),de
        ld hl,(ccx)
        ld a,(c_y)
        call .pm
        ld (cxpy),hl
        ld (cxmy),de
        ld hl,(ccy)
        ld a,(c_x)
        call .pm
        ld (cypx),hl
        ld (cymx),de
        ld hl,(ccy)
        ld a,(c_y)
        call .pm
        ld (cypy),hl
        ld (cymy),de
        ld hl,c8_tab
        ld b,8
.p:     push bc
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ex de,hl
        ld c,(hl)
        inc hl
        ld b,(hl)               ; BC = x
        ex de,hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        push hl
        ex de,hl
        ld e,(hl)
        inc hl
        ld d,(hl)               ; DE = Y
        call plot
        pop hl
        pop bc
        djnz .p
        ret
.pm:    ld e,a                  ; HL = HL + A, DE = HL - A
        ld d,0
        push hl
        add hl,de
        ex (sp),hl
        or a
        sbc hl,de
        ex de,hl
        pop hl
        ret

; circle_list: HL = list of (cx, cy words, r byte), cx = #FFFF ends
circle_list:
        ld a,(hl)
        inc hl
        and (hl)
        dec hl
        inc a
        ret z
        ld de,ccx
        ld bc,5
        ldir
        push hl
        call draw_circle
        pop hl
        jr circle_list

;----------------------------------------------------------------------------
; text
; print_list: HL = list of (row 0..47, column, flags, "text", 0), #FF ends. Row: 8 final
; lines (16 with F_TALL). Column 0..63 (8-point characters), with F_WIDE 0..31.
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
        call print_str
        jr print_list

; print_str: HL = text, 0 ends; at (pr_row), (pr_col) on; HL after the 0
print_str:
        ld a,(hl)
        inc hl
        or a
        ret z
        push hl
        call draw_char
        ld hl,pr_col
        inc (hl)
        pop hl
        jr print_str

; draw_char: A = character at (pr_row), (pr_col) with (pr_flags); opaque (whole bytes)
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
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld (dc_y),hl            ; first final line
        xor a
        ld (dc_k),a             ; line in the character 0..7 / 0..15
.line:  ld de,(dc_y)
        call yaddr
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
        set 5,h
        ld a,c
        and 15
        add a,low expand
        ld e,a
        ld a,(de)
        ld (hl),a               ; right byte: low nibble doubled
.next:  ld hl,(dc_y)
        inc hl
        ld (dc_y),hl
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

; print_num: A = 0..99 as two digits at (pr_row), (pr_col) on
print_num:
        ld b,'0'-1
.t:     inc b
        sub 10
        jr nc,.t
        add a,'0'+10
        push af
        ld a,b
        call .ch
        pop af
.ch:    call draw_char
        ld hl,pr_col
        inc (hl)
        ret

;----------------------------------------------------------------------------
; screen 2: rows 2..45 = number + one of 8 lines
text_page:
        xor a
        ld (pr_flags),a
        ld a,2
.r:     ld (pr_row),a
        xor a
        ld (pr_col),a
        ld a,(pr_row)
        call print_num
        ld a,3
        ld (pr_col),a
        ld a,(pr_row)
        and 7
        add a,a
        ld e,a
        ld d,0
        ld hl,tp_lines
        add hl,de
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        call print_str
        ld a,(pr_row)
        inc a
        cp 46
        jr c,.r
        ret

;----------------------------------------------------------------------------
; screen 3: matrix of 8 x 8 swatches (attribute rows 2 + 2i, 3 + 2i, x8 8 + 7j): ink of
; the even lines (screen 5) = i, of the odd lines (screen 7) = j; labels; warm / cool rows
colour_page:
        ld hl,attrs3
        call attr_list
        xor a
        ld (sw_i),a
.i:     xor a
        ld (sw_j),a
.j:     ld a,(sw_j)             ; x8 = 8 + 7j
        ld b,a
        add a,a
        add a,a
        add a,a
        sub b
        add a,8
        ld (ab_x),a
        ld (fb_x),a
        ld a,7
        ld (ab_w),a
        ld (fb_w),a
        ld a,(sw_i)             ; attribute row 2 + 2i, lines 32 + 32i + 2.. (28 lines)
        add a,a
        add a,2
        ld (ab_r),a
        ld a,2
        ld (ab_n),a
        ld a,(sw_i)
        or BRIGHT
        ld (ab_a5),a
        ld a,(sw_j)
        or BRIGHT
        ld (ab_a7),a
        call attr_box
        ld a,#FF
        call .box
        ld a,1                  ; edges: 2 points of PAPER left and right
        ld (fb_w),a
        ld a,#3F
        call .box
        ld a,(fb_x)
        add a,6
        ld (fb_x),a
        ld a,#FC
        call .box
        ld hl,sw_j
        inc (hl)
        ld a,(hl)
        cp 8
        jr c,.j
        ld hl,sw_i
        inc (hl)
        ld a,(hl)
        cp 8
        jr c,.i
        ; column digits (row 3, col 11 + 7j) and row labels (row 5 + 4i: "INK i")
        xor a
        ld (pr_flags),a
        ld a,3
        ld (pr_row),a
        ld c,0
.cj:    ld a,c
        ld b,a
        add a,a
        add a,a
        add a,a
        sub b
        add a,11
        ld (pr_col),a
        ld a,c
        add a,'0'
        push bc
        call draw_char
        pop bc
        inc c
        ld a,c
        cp 8
        jr c,.cj
        ld c,0
.ci:    ld a,c
        add a,a
        add a,a
        add a,5
        ld (pr_row),a
        ld a,1
        ld (pr_col),a
        push bc
        ld hl,s_ink
        call print_str
        pop bc
        ld a,c
        add a,'0'
        push bc
        call draw_char
        pop bc
        inc c
        ld a,c
        cp 8
        jr c,.ci
        ; attribute row 21: warm inks on screen 5, cool on screen 7, per wide character
        ; attribute row 22: no points, paper pairs per 64 points
        ld a,1
        ld (ab_w),a
        ld (ab_n),a
        xor a
        ld (ab_x),a
.k:     ld a,21
        ld (ab_r),a
        ld a,(ab_x)
        rra
        and 3
        ld e,a
        ld d,0
        ld hl,warm4
        add hl,de
        ld a,(hl)
        ld (ab_a5),a
        ld hl,cool4
        add hl,de
        ld a,(hl)
        ld (ab_a7),a
        call attr_box
        ld a,22
        ld (ab_r),a
        ld a,(ab_x)
        rrca
        rrca
        rrca
        and 7
        ld e,a
        ld d,0
        ld hl,warm8
        add hl,de
        ld a,(hl)
        ld (ab_a5),a
        ld hl,cool8
        add hl,de
        ld a,(hl)
        ld (ab_a7),a
        call attr_box
        ld hl,ab_x
        inc (hl)
        ld a,(hl)
        cp 64
        jr c,.k
        ret
.box:   ld (fb_pe),a            ; fill the swatch lines with A
        ld (fb_po),a
        ld a,(sw_i)             ; Y = 32 + 32i + 2
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,34
        add hl,de
        ld (fb_y),hl
        ld hl,28
        ld (fb_h),hl
        jp fill_box

;----------------------------------------------------------------------------
; screen 4: multicolour attributes of all 384 lines (page 4: even lines, page 6: odd)
; lines 0..15 title (white on blue), 368..383 white on black; 16..367: cells 0..15 copper
; bars (both bytes), cells 16..31 rainbows (left bytes down, right bytes up)
mc_fill:
        xor a
        ld (cp_p),a
        ld (rb_l),a
        ld a,1
        ld (cp_h),a
        ld a,13
        ld (rb_r),a
        ld de,0
.y:     push de
        ld a,d
        or a
        jr nz,.hi
        ld a,e
        cp 16
        jr nc,.mid
        ld bc,A_TITLE*257
        ld a,b
        jr .set
.hi:    ld a,e
        cp 368-256
        jr c,.mid
        ld bc,A_TEXT*257
        ld a,b
        jr .set
.mid:   call mc_attrs
.set:   ld (mc_ar),a
        pop de
        push de
        ld a,e
        rra
        ld a,PAGE_4
        jr nc,.ev
        ld a,PAGE_6
.ev:    call set_page
        call yaddr
        set 7,h                 ; #C000+ in page 4 / 6
        ld e,16
.za:    ld (hl),b
        set 5,h
        ld (hl),b
        res 5,h
        inc l
        dec e
        jr nz,.za
        ld a,(mc_ar)
        ld e,16
.zb:    ld (hl),c
        set 5,h
        ld (hl),a
        res 5,h
        inc l
        dec e
        jr nz,.zb
        pop de
        inc de
        ld hl,384
        or a
        sbc hl,de
        jr nz,.y
        ld a,PAGE_7
        jp set_page

; mc_attrs: next middle line -> B = copper, C = rainbow (left bytes), A = rainbow (right)
mc_attrs:
        ld a,(cp_p)
        ld e,a
        ld d,0
        ld hl,cp_prof
        add hl,de
        ld a,(hl)               ; level 0..3
        ld b,0
        or a
        jr z,.cb
        ld b,BRIGHT|(7<<3)
        cp 3
        jr z,.cb
        ld c,a
        ld a,(cp_h)
        rlca
        rlca
        rlca
        ld b,a
        ld a,c
        cp 2
        jr nz,.cb
        set 6,b                 ; level 2: bright hue
.cb:    ld a,(cp_p)
        inc a
        cp 24
        jr c,.p
        ld a,(cp_h)
        inc a
        cp 8
        jr c,.h
        ld a,1
.h:     ld (cp_h),a
        xor a
.p:     ld (cp_p),a
        ld a,(rb_l)
        ld e,a
        ld hl,rbtab
        add hl,de
        ld c,(hl)
        inc a
        cp 14
        jr c,.l
        xor a
.l:     ld (rb_l),a
        ld a,(rb_r)
        ld e,a
        ld hl,rbtab
        add hl,de
        dec a
        jp p,.r
        ld a,13
.r:     ld (rb_r),a
        ld a,(hl)
        ret

;----------------------------------------------------------------------------
; screen 5 animation
; anim_frame: XOR the old and new horizontal lines (rows flagged in ev_flag: bit 0 =
; even final line 2 ly, bit 1 = odd 2 ly + 1) and the old and new vertical line (two
; patched entries) while walking 512x192 lines LY0..LY1 in order. Per line (both
; screens) ~250 T, a flagged row + ~1550 T; the card needs ~332 T for the two final lines.
anim_frame:
        ld a,(an_first)
        or a
        jr nz,.nf
        ld de,(an_h1o)
        call mark
        ld de,(an_h2o)
        call mark
.nf:    ld de,(an_h1)
        call mark
        ld de,(an_h2)
        call mark
        ld de,(an_vo)
        call vpatch
        ld e,a
        ld a,(an_first)
        or a
        jr z,.m1
        ld e,0                  ; first frame: nothing old to remove
.m1:    ld a,e
        ld (.e1m+1),a
        ld (.e1n+1),a
        ld a,b
        ld (.e1c+1),a
        ld a,c
        ld (.e1h+1),a
        ld de,(an_v)
        call vpatch
        ld (.e2m+1),a
        ld (.e2n+1),a
        ld a,b
        ld (.e2c+1),a
        ld a,c
        ld (.e2h+1),a
        xor a
        ld (an_first),a
        ld a,LY0
        call line_addr          ; HL = screen 5 line LY0, column 0
        ld b,high ev_flag
        ld c,LY0
.ly:    ld a,(bc)
        or a
        call nz,do_events
.e1:    ld a,l                  ; old vertical point
.e1c:   or 0
        ld e,a
        ld a,h
.e1h:   or 0
        ld d,a
        ld a,(de)
.e1m:   xor 0
        ld (de),a
        set 7,d
        ld a,(de)
.e1n:   xor 0
        ld (de),a
        ld a,l                  ; new vertical point
.e2c:   or 0
        ld e,a
        ld a,h
.e2h:   or 0
        ld d,a
        ld a,(de)
.e2m:   xor 0
        ld (de),a
        set 7,d
        ld a,(de)
.e2n:   xor 0
        ld (de),a
        inc h                   ; next 512x192 line
        ld a,h
        and 7
        jr nz,.dn
        ld a,l
        add a,32
        ld l,a
        jr c,.dn
        ld a,h
        sub 8
        ld h,a
.dn:    inc c
        ld a,c
        cp LY1+1
        jp c,.ly
        ret

; do_events: A = flags of line C, HL = its screen 5 address; XOR the flagged rows
do_events:
        push hl
        push bc
        rra
        push af
        call c,xor_row          ; even final line: screen 5
        pop af
        rra
        jr nc,.n
        set 7,h                 ; odd final line: screen 7
        call xor_row
.n:     pop bc
        xor a
        ld (bc),a
        pop hl
        ret

; xor_row: invert the 64 bytes of the line at HL (left half, then +#2000); HL kept
xor_row:
        push hl
        REPT 32
        ld a,(hl)
        cpl
        ld (hl),a
        inc l
        ENDR
        pop hl
        push hl
        set 5,h
        REPT 32
        ld a,(hl)
        cpl
        ld (hl),a
        inc l
        ENDR
        pop hl
        ret

; mark: DE = final line Y: toggle its flag (two toggles of one row = no change, as XOR)
mark:
        srl d
        ld a,e
        rra                     ; A = Y >> 1, CF = Y odd
        ld l,a
        ld h,high ev_flag
        ld a,1
        jr nc,.e
        ld a,2
.e:     xor (hl)
        ld (hl),a
        ret

; vpatch: DE = x 0..511 -> B = byte column, C = #20 for a right byte, A = point mask
vpatch:
        ld a,e
        and #F0
        or d
        rrca
        rrca
        rrca
        rrca
        ld b,a
        ld a,e
        and 8
        add a,a
        add a,a
        ld c,a
        ld a,e
        and 7
        add a,low bitmask
        ld e,a
        ld d,high bitmask
        ld a,(de)
        ret

; anim_step: new positions become old, next positions by bouncing
anim_step:
        ld hl,(an_h1)
        ld (an_h1o),hl
        ld hl,(an_h2)
        ld (an_h2o),hl
        ld hl,(an_v)
        ld (an_vo),hl
        ld hl,an_h1
        call bounce
        ld hl,an_h2
        call bounce
        ld hl,an_v
        ; fall through
; bounce: HL -> (position word, step byte, low word, high word): position + step, the
; step reversed at the limits
bounce:
        ld (bn_ptr),hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ld (bn_pos),de
        ld a,(hl)
        inc hl
        ld (bn_st),a
        ld c,(hl)
        inc hl
        ld b,(hl)
        inc hl
        ld (bn_lo),bc
        ld c,(hl)
        inc hl
        ld b,(hl)
        ld (bn_hi),bc
        call .try
        jr nc,.ok
        ld a,(bn_st)
        neg
        ld (bn_st),a
        call .try
.ok:    ex de,hl
        ld hl,(bn_ptr)
        ld (hl),e
        inc hl
        ld (hl),d
        inc hl
        ld a,(bn_st)
        ld (hl),a
        ret
.try:   ld a,(bn_st)            ; HL = position + step, CF = 1 if outside the limits
        ld e,a
        add a,a
        sbc a,a
        ld d,a
        ld hl,(bn_pos)
        add hl,de
        push hl
        ld de,(bn_lo)
        or a
        sbc hl,de
        jp m,.out
        pop hl
        push hl
        ex de,hl
        ld hl,(bn_hi)
        or a
        sbc hl,de
        jp m,.out
        pop hl
        or a
        ret
.out:   pop hl
        scf
        ret

;----------------------------------------------------------------------------
; screen data
FOOT    MACRO
        db 47, 4, 0, "ENTER/A-G/W-T/P-Y/H-L = NEXT SCREEN      Q = EXIT TO BASIC", 0
        ENDM

; screen 1: patches x8 3, 17, 31, 45 (96 points), lines 32..95
boxes1:
        db 3, 12
        dw 32, 64
        db #AA, #55             ; checkerboard 1x1
        db 17, 12
        dw 32, 64
        db 0, #FF               ; odd lines only (screen 7)
        db 31, 12
        dw 32, 64
        db #FF, 0               ; even lines only (screen 5)
        db 45, 12
        dw 32, 64
        db #AA, #AA             ; columns 1:1
        db #FF

circles1:
        dw 128, 240
        db 16
        dw 128, 240
        db 40
        dw 128, 240
        db 64
        dw 128, 240
        db 88
        dw 128, 240
        db 104
        dw #FFFF

lines1:
        dw 264, 344, 504, 344
        dw 264, 344, 504, 296
        dw 264, 344, 504, 248
        dw 264, 344, 504, 200
        dw 264, 344, 504, 152
        dw 264, 344, 456, 136
        dw 264, 344, 392, 136
        dw 264, 344, 328, 136
        dw 264, 344, 280, 136
        dw 504, 136, 280, 344
        dw #FFFF

attrs1:
        db 0, 64, 0, 1, A_TITLE, A_TITLE
        db #FF

text1:
        db 1, 1, 0, "SCREEN 1: 512x384 RESOLUTION TEST - 1-POINT GRID 16 / 8", 0
        db 3, 3, 0, "CHECKER 1x1", 0
        db 3, 17, 0, "ODD LINES", 0
        db 3, 31, 0, "EVEN LINES", 0
        db 3, 45, 0, "COLUMNS 1:1", 0
        db 13, 3, 0, "ODD LINES = SCREEN 7 ONLY, EVEN LINES = SCREEN 5 ONLY", 0
        db 44, 1, 0, "OSD 512x384 OFF: ONLY SCREEN 5 (EVEN LINES) IS SHOWN", 0
        db 46, 4, 0, "ENTER/A-G/W-T/P-Y/H-L = NEXT SCREEN      Q = EXIT TO BASIC", 0
        db #FF

; screen 2: attribute row 0 title, rows 1..22 inks cycling, 23 white
attrs2:
        db 0, 64, 0, 1, A_TITLE, A_TITLE
        db 0, 64, 1, 1, BRIGHT|5, BRIGHT|5
        db 0, 64, 2, 1, BRIGHT|4, BRIGHT|4
        db 0, 64, 3, 1, BRIGHT|6, BRIGHT|6
        db 0, 64, 4, 1, BRIGHT|7, BRIGHT|7
        db 0, 64, 5, 1, BRIGHT|3, BRIGHT|3
        db 0, 64, 6, 1, BRIGHT|5, BRIGHT|5
        db 0, 64, 7, 1, BRIGHT|4, BRIGHT|4
        db 0, 64, 8, 1, BRIGHT|6, BRIGHT|6
        db 0, 64, 9, 1, BRIGHT|7, BRIGHT|7
        db 0, 64, 10, 1, BRIGHT|3, BRIGHT|3
        db 0, 64, 11, 1, BRIGHT|5, BRIGHT|5
        db 0, 64, 12, 1, BRIGHT|4, BRIGHT|4
        db 0, 64, 13, 1, BRIGHT|6, BRIGHT|6
        db 0, 64, 14, 1, BRIGHT|7, BRIGHT|7
        db 0, 64, 15, 1, BRIGHT|3, BRIGHT|3
        db 0, 64, 16, 1, BRIGHT|5, BRIGHT|5
        db 0, 64, 17, 1, BRIGHT|4, BRIGHT|4
        db 0, 64, 18, 1, BRIGHT|6, BRIGHT|6
        db 0, 64, 19, 1, BRIGHT|7, BRIGHT|7
        db 0, 64, 20, 1, BRIGHT|3, BRIGHT|3
        db 0, 64, 21, 1, BRIGHT|5, BRIGHT|5
        db 0, 64, 22, 1, BRIGHT|4, BRIGHT|4
        db #FF

text2:
        db 0, 0, 0, "SCREEN 2: 64 x 48 CHARACTERS, ROM FONT, 8 FINAL LINES EACH", 0
        db 1, 0, 0, "0123456789012345678901234567890123456789012345678901234567890123", 0
        db 46, 0, 0, "CARD AT 720x576: ONLY EVEN LINES (SCREEN 5) - TEXT HALF HEIGHT", 0
        FOOT
        db #FF

tp_lines:
        dw tp0, tp1, tp2, tp3, tp4, tp5, tp6, tp7
tp0:    db "THE QUICK BROWN FOX JUMPS OVER THE LAZY DOG. 0123456789 +-*/=", 0
tp1:    db "the quick brown fox jumps over the lazy dog: (c) [x] {y} <z>", 0
tp2:    db "512x384: EVEN LINES FROM SCREEN 5, ODD LINES FROM SCREEN 7.", 0
tp3:    db "Each character is 8 lines high: 4 in screen 5, 4 in screen 7.", 0
tp4:    db " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\", 0
tp5:    db "]^_`abcdefghijklmnopqrstuvwxyz{|}~", 127, " 64 x 48 = 3072 characters", 0
tp6:    db "Pentagon 512x192 (#EFF7 = #02) twice: card output 1024x768.", 0
tp7:    db "Lines 2..45: numbers on the left, 61 characters of text each.", 0

; screen 3
attrs3:
        db 0, 64, 0, 1, A_TITLE, A_TITLE
        db 0, 64, 20, 1, BRIGHT|6, BRIGHT|5    ; tall text: yellow even, cyan odd lines
        db #FF

text3:
        db 0, 0, 0, "SCREEN 3: COLOUR 8x8 - EVEN AND ODD LINES HAVE OWN ATTRIBUTES", 0
        db 1, 0, 0, "#EFF7=#02  SCREEN 5: #5800/#7800  SCREEN 7 (PAGE 7): #D800/#F800", 0
        db 2, 0, 0, "EVEN", 0
        db 3, 0, 0, "LINES", 0
        db 2, 8, 0, "ODD LINES (SCREEN 7): INK BY COLUMN", 0
        db 37, 0, 0, "MATRIX: ROW = INK OF THE EVEN LINES, COLUMN = INK OF ODD LINES", 0
        db 38, 0, 0, "(AN ATTRIBUTE = 8 POINTS x 8 LINES OF ONE SCREEN); DIAGONAL PURE", 0
        db 40, 0, F_TALL, "TALL TEXT: EVEN LINES YELLOW, ODD LINES CYAN, BY ATTRIBUTES", 0
        db 42, 0, F_TALL|F_WIDE, "WARM EVEN LINES + COOL ODD LINES", 0
        FOOT
        db #FF
s_ink:  db "INK ", 0
warm4:  db BRIGHT|2, BRIGHT|6, BRIGHT|3, BRIGHT|6
cool4:  db BRIGHT|1, BRIGHT|5, BRIGHT|4, BRIGHT|5
warm8:  db BRIGHT|(2<<3), BRIGHT|(6<<3), BRIGHT|(3<<3), BRIGHT|(2<<3)
        db BRIGHT|(6<<3), BRIGHT|(3<<3), BRIGHT|(7<<3), 0
cool8:  db BRIGHT|(1<<3), BRIGHT|(5<<3), BRIGHT|(4<<3), BRIGHT|(5<<3)
        db BRIGHT|(1<<3), BRIGHT|(4<<3), 0, BRIGHT|(7<<3)

; screen 4
text4:
        db 0, 0, 0, "SCREEN 4: MULTICOLOUR 8x1 (#EFF7=#22) - A COLOUR FOR EVERY LINE", 0
        db 1, 0, 0, "ATTRIBUTES: EVEN LINES PAGE 4, ODD LINES PAGE 6, #0000/#2000 + A", 0
        db 46, 0, 0, "LEFT: COPPER BARS IN 1-LINE STEPS   RIGHT: NEW COLOUR EVERY LINE", 0
        FOOT
        db #FF
; copper bar profile (levels: 0 black, 1 hue, 2 bright hue, 3 bright white), 24 lines
cp_prof: db 0, 1, 0, 1, 1, 2, 1, 2, 2, 3, 2, 3, 3, 2, 3, 2, 2, 1, 2, 1, 1, 0, 1, 0
; rainbow: PAPER 1..7, then bright 1..7 (INK black)
rbtab:  db 1<<3, 2<<3, 3<<3, 4<<3, 5<<3, 6<<3, 7<<3
        db BRIGHT|(1<<3), BRIGHT|(2<<3), BRIGHT|(3<<3), BRIGHT|(4<<3)
        db BRIGHT|(5<<3), BRIGHT|(6<<3), BRIGHT|(7<<3)

; screen 5: even lines white, odd lines cyan (attribute rows 1..22)
attrs5:
        db 0, 64, 0, 1, A_TITLE, A_TITLE
        db 0, 64, 1, 22, BRIGHT|7, BRIGHT|5
        db #FF

text5:
        db 0, 0, 0, "SCREEN 5: 1-POINT LINES MOVING OVER 384 LINES, XOR, NO TEARING", 0
        db 1, 0, 0, "2 HORIZONTAL (1 AND 3 LINES A FRAME), 1 VERTICAL (3 POINTS)", 0
        db 8, 11, F_WIDE|F_TALL, "512 x 384", 0
        db 14, 6, F_WIDE|F_TALL, "PENTAGON 512x192 x 2", 0
        db 20, 9, F_WIDE|F_TALL, "SCREENS 5 + 7", 0
        db 30, 2, 0, "EVEN LINES: SCREEN 5 (WHITE), ODD LINES: SCREEN 7 (CYAN)", 0
        db 46, 0, 0, "THE LINE MOVING 1 LINE A FRAME CHANGES COLOUR WITH EVERY STEP", 0
        FOOT
        db #FF

an_init:
        dw AY0                  ; an_h1: horizontal line, 1 line a frame
        db 1
        dw AY0, AY1
        dw 200                  ; an_h2: 3 lines a frame
        db -3
        dw AY0, AY1
        dw 0                    ; an_v: vertical line, 3 points a frame
        db 3
        dw 0, 510
an_init_len equ $ - an_init

pg_list: db PAGE_0, PAGE_4, PAGE_6, PAGE_7

;----------------------------------------------------------------------------
; aligned tables
        ALIGN 256
ev_flag: ds 192                 ; animation: row flags per 512x192 line
bitmask: db #80, #40, #20, #10, #08, #04, #02, #01
; nibble -> byte with every bit doubled (wide characters)
expand: db #00, #03, #0C, #0F, #30, #33, #3C, #3F
        db #C0, #C3, #CC, #CF, #F0, #F3, #FC, #FF
        ASSERT high ev_flag == high ($-1)   ; bitmask and expand in the page of ev_flag

; circle8: pairs of (x variable, Y variable)
c8_tab: dw cxpx, cypy, cxmx, cypy, cxpx, cymy, cxmx, cymy
        dw cxpy, cypx, cxmy, cypx, cxpy, cymx, cxmy, cymx

;----------------------------------------------------------------------------
; variables
vars:
saved_sp:  dw 0
from_sna:  db 0
paged_ok:  db 0
pg_save:   ds 4
pr_row:    db 0
pr_col:    db 0
pr_flags:  db 0
dc_font:   dw 0
dc_y:      dw 0
dc_k:      db 0
fb_x:      db 0                 ; fill_box parameters (in this order: box_list copies 8)
fb_w:      db 0
fb_y:      dw 0
fb_h:      dw 0
fb_pe:     db 0
fb_po:     db 0
ab_x:      db 0                 ; attr_box parameters (attr_list copies 6)
ab_w:      db 0
ab_r:      db 0
ab_n:      db 0
ab_a5:     db 0
ab_a7:     db 0
lx0:       dw 0                 ; draw_line (line_list copies 8)
ly0:       dw 0
lx1:       dw 0
ly1:       dw 0
ldx:       dw 0
ldy:       dw 0
lsx:       dw 0
lsy:       dw 0
lerr:      dw 0
le2:       dw 0
ccx:       dw 0                 ; draw_circle (circle_list copies 5)
ccy:       dw 0
crad:      db 0
c_x:       db 0
c_y:       db 0
c_d:       dw 0
cxpx:      dw 0
cxmx:      dw 0
cxpy:      dw 0
cxmy:      dw 0
cypx:      dw 0
cymx:      dw 0
cypy:      dw 0
cymy:      dw 0
sw_i:      db 0
sw_j:      db 0
mc_ar:     db 0
cp_p:      db 0
cp_h:      db 0
rb_l:      db 0
rb_r:      db 0
an_first:  db 0
an_h1:     dw 0                 ; (position, step, low, high) x 3, from an_init
           db 0
           dw 0, 0
an_h2:     dw 0
           db 0
           dw 0, 0
an_v:      dw 0
           db 0
           dw 0, 0
an_h1o:    dw 0
an_h2o:    dw 0
an_vo:     dw 0
bn_ptr:    dw 0
bn_pos:    dw 0
bn_st:     db 0
bn_lo:     dw 0
bn_hi:     dw 0

code_end:
CODE_LEN   equ code_end - start
        ASSERT code_end <= SAVE7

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

        EMPTYTAP "d512x384.tap"
        SAVETAP  "d512x384.tap", BASIC, "d512x384", basic, BASIC_LEN, 10
        SAVETAP  "d512x384.tap", CODE, "d512x384", start, CODE_LEN
        SAVESNA  "d512x384.sna", sna_start
        SAVEBIN  "d512x384.bin", start, CODE_LEN
