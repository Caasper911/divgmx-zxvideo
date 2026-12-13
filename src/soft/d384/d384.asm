; d384 - Pentagon-1024SL / Pentagon-4096 384x304 mode demo (test for the DivGMX ZX video card)
;
; Mode: OUT (#EFF7),#40 switches 384x304 on, #00 off (only bit 6 is used; #60 would add
; multicolour, not used here). There is no border: 48 x 38 cells of 8x8, normal ZX colours.
;   raster line v: paper lines 0..191, below the paper 192..239, above it 256..319 (shown first)
;   columns: 8 cells left, 32 paper cells, 8 cells right
;   hcol: paper 0..31 (A13 = 1), right #08..#0F (A13 = 0), left #18..#1F (A13 = 0)
;   pixel  = A13 | ZX screen address of line v | hcol
;   attr   = A13 | #1000 | (v < 192 ? #800 : 0) | (v >> 3 & 31) << 5 | hcol
;   page 5 (#4000) for v < 192, page 4 (#C000 with #7FFD = #14) for the other lines
; cell_addr below turns a cell (col 0..47, row 0..37) into its addresses; rows 0..7 = top
; lines, 8..31 = paper rows, 32..37 = bottom lines.
;
; Pages (ENTER or a key of A-G / W-T / P-Y / H-L = next page, Q = mode off and back
; to BASIC):
;   1 frame: coloured ring of cells, corners, 8-point grid, row / column numbers,
;     yellow marks where the card's 360x288 window cuts (12 points left / right, 16 lines top)
;   2 text in every area: "384x304" big in the middle, TOP / BOTTOM / LEFT / RIGHT labels
;   3 colour test: all 128 INK / PAPER / BRIGHT attributes over all cells, checker + stripes,
;     FLASH on the last row
;   4 page 2 with a vertical and a horizontal bar of attributes moving over the whole screen
; After page 4 the demo starts again from page 1.
;
; Keys: only the half rows #FD (A S D F G), #FB (Q W E R T), #DF (P O I U Y) and #BF
; (ENTER L K J H) are read, one row per IN. The DivGMX ZX video card takes its OSD keys
; from the host's reads of single rows (CS + SS + M opens its menu, 5..8 / ENTER work in
; it): the rows of CS, SS, M and 5..8 are never read, so the menu cannot open while the
; demo runs. For the same reason the ROM IM1 handler (KEY-SCAN reads every row) never runs:
; IM2 with a bare RET handler for the whole run, IM1 again only on the return to BASIC.
;
; Page 4 of the 128K memory holds the top and bottom lines: #7FFD = #14 (48 ROM, RAM page 4
; at #C000, screen in page 5) for the whole run, #10 again on exit. Code and stack below #C000.
;
; Build: sjasmplus --sym=d384.sym d384.asm
;   -> d384.tap (BASIC loader + CODE), d384.sna (48K), d384.bin (code only)

        DEVICE ZXSPECTRUM48, #7FFF

PORT_MODE equ #EFF7
MODE_ON   equ #40
PORT_PAGE equ #7FFD
PAGE_4    equ #14               ; 48 ROM + RAM page 4 at #C000
PAGE_0    equ #10               ; 48 ROM + RAM page 0 (as BASIC had it)
FONT      equ #3D00-#100        ; ROM font, char code * 8 (codes from #20)
BRIGHT    equ #40
VBAR      equ #78               ; bright white paper, black ink
HBAR      equ #70               ; bright yellow paper, black ink
ATAB      equ #A000             ; attribute address of every cell: row r at ATAB + 128 * r,
                                ; column c at + 2 * c (built at the start, 4864 bytes)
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
        out (#FE),a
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

        ld bc,PORT_MODE
        ld a,MODE_ON
        out (c),a               ; 384x304 on
        ld hl,cb_atab
        call for_cells          ; attribute address table for page 4

pages:
;--- page 1: frame, grid, numbers, cut marks ----------------------------------
        call draw_p1
        call wait_key
        jp c,exit
;--- page 2: text in all areas -------------------------------------------------
        call draw_p2
        call wait_key
        jp c,exit
;--- page 3: colour test ---------------------------------------------------------
        xor a
        ld (cidx),a
        ld hl,cb_colour
        call for_cells
        call wait_key
        jr c,exit
;--- page 4: moving bars over page 2 ----------------------------------------------
; Interrupts in IM2 with a handler that is a bare RET (interrupts stay off after it): the
; work starts ~35 T after INT, and runs with DI (it uses SP to read the address table). bars_frame updates the screen in raster order, ahead of
; the beam (row r is shown from T 3584 + 1792 * r).
        call draw_p2
        ld bc,0                 ; vbuf = column 0 as it is (first "restore" puts it back)
        ld hl,vbuf
.pr:    push hl
        call cell_addr
        pop hl
        ld a,(de)
        ld (hl),a
        inc hl
        inc c
        ld a,c
        cp 38
        jr c,.pr
        xor a
        ld (v_old),a
        ld (v_new),a
        ld (h_new),a
        dec a
        ld (h_old),a            ; no old horizontal bar yet
        call wait_release
anim:
        ei
        halt                    ; the IM2 handler returns with interrupts off
        call bars_frame
        ld a,(v_new)            ; next positions
        ld (v_old),a
        inc a
        cp 48
        jr c,.v
        xor a
.v:     ld (v_new),a
        ld a,(h_new)
        ld (h_old),a
        inc a
        cp 38
        jr c,.h
        xor a
.h:     ld (h_new),a
        call poll_key
        jr z,anim
        jp nc,pages             ; other key: start again from page 1

;--- exit: mode off, page 0, clean screen, back to BASIC --------------------------
exit:
        ld bc,PORT_MODE
        xor a
        out (c),a               ; 384x304 off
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
; cell_addr: B = column 0..47, C = row 0..37 ->
;   HL = pixel byte of the first line of the cell (next line = H + 1),
;   DE = attribute byte. BC kept. Page 4 must be at #C000.
cell_addr:
        push bc
        ld a,b                  ; column -> E = hcol, D = A13 (#20 or 0)
        sub 8
        jr c,.left
        cp 32
        jr c,.paper
        sub 24                  ; right: col - 32 = #08..#0F
        ld e,a
        ld d,0
        jr .row
.left:  add a,8+#18             ; left: col + #18
        ld e,a
        ld d,0
        jr .row
.paper: ld e,a                  ; paper: col - 8
        ld d,#20
.row:   ld a,c                  ; row -> A = v >> 3 (5 bits), L = page base | P
        ld l,#C0                ; top / bottom: page 4 (#C000), P = 0
        sub 8
        jr nc,.nottop
        ld a,c                  ; top: v = 256 + 8 * row, v >> 3 & 31 = row
        jr .go
.nottop:
        cp 24                   ; paper rows and bottom: v = 8 * (row - 8)
        jr nc,.go
        ld l,#48                ; paper: page 5 (#4000), P = 1 (attribute #800)
.go:    rrca                    ; A = (v>>3 & 7) << 5 | v >> 6
        rrca
        rrca
        ld h,a
        and #E0
        or e
        ld e,a                  ; E = low byte of both addresses
        ld a,h
        and 3
        ld h,a                  ; H = v >> 6 (bits v7 v6)
        ld a,l
        and #C0
        or d
        ld c,a                  ; C = page base | A13
        ld a,h
        rlca
        rlca
        rlca
        or c
        ld c,a                  ; C = pixel high byte (v7 v6 at bits 4 3, v2..v0 = 0)
        ld a,l
        or d
        or h
        or #10
        ld d,a                  ; D = attribute high byte
        ld h,c
        ld l,e
        pop bc
        ret

; for_cells: HL = routine, called for every cell (row by row) with
;   B = column, C = row, HL = pixel byte (first line), DE = attribute; it may clobber all
for_cells:
        ld (.cb+1),hl
        ld c,0
.r:     ld b,0
.c:     call cell_addr
        push bc
.cb:    call 0
        pop bc
        inc b
        ld a,b
        cp 48
        jr c,.c
        inc c
        ld a,c
        cp 38
        jr c,.r
        ret

; fill_attr: B = column, C = row, D = width, E = height, A = attribute
fill_attr:
        ld (cur_attr),a
.row:   push bc
        push de
.col:   push de
        call cell_addr
        ld a,(cur_attr)
        ld (de),a
        pop de
        inc b
        dec d
        jr nz,.col
        pop de
        pop bc
        inc c
        dec e
        jr nz,.row
        ret

; cb_clear: pixels 0, attribute (cur_attr)
cb_clear:
        ld a,(cur_attr)
        ld (de),a
        xor a
fill8:                          ; A -> 8 lines of the cell at HL
        ld b,8
.l:     ld (hl),a
        inc h
        djnz .l
        ret

; grid: line 0 = #FF, lines 1..7 = #80 (8-point grid), HL and BC kept
grid:
        push hl
        push bc
        ld (hl),#FF
        ld b,7
.l:     inc h
        ld (hl),#80
        djnz .l
        pop bc
        pop hl
        ret

;----------------------------------------------------------------------------
; text
; put_char: A = character, B = column, C = row, attribute (cur_attr); BC kept
put_char:
        push bc
        push af
        call cell_addr
        ld a,(cur_attr)
        ld (de),a
        pop af
        push hl
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,FONT
        add hl,de
        ex de,hl                ; DE = font bytes
        pop hl
        ld b,8
.l:     ld a,(de)
        ld (hl),a
        inc de
        inc h
        djnz .l
        pop bc
        ret

; print_str: HL = text (0 ended), B = column, C = row; HL ends on the 0
print_str:
        ld a,(hl)
        or a
        ret z
        push hl
        call put_char
        pop hl
        inc hl
        inc b
        jr print_str

; print_list: HL = list of (column, row, attribute, "text", 0), ended by #FF
print_list:
        ld a,(hl)
        cp #FF
        ret z
        ld b,a
        inc hl
        ld c,(hl)
        inc hl
        ld a,(hl)
        ld (cur_attr),a
        inc hl
        call print_str
        inc hl
        jr print_list

; big_char: A = character, B = column, C = row: the font scaled x4 (4 x 4 cells)
big_char:
        push bc
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,FONT
        add hl,de
        ld (big_font),hl
        xor a
.fr:    ld (big_r),a            ; font row 0..7
        ld hl,(big_font)
        ld a,(hl)
        inc hl
        ld (big_font),hl
        ld (big_bits),a
        ld a,(big_r)
        and #FE                 ; row of cells = C + r / 2
        rrca
        add a,c
        push bc
        ld c,a
        ld e,4                  ; 4 cells of 2 font bits
.k:     push de
        ld a,(big_bits)         ; top 2 bits -> #F0 / #0F
        add a,a
        ld d,a
        sbc a,a
        and #F0
        ld e,a
        ld a,d
        add a,a
        ld (big_bits),a
        sbc a,a
        and #0F
        or e
        ld (big_byte),a
        call cell_addr
        ld a,(big_r)
        and 1
        jr z,.top
        ld a,h                  ; odd font row: lines 4..7 of the cell
        add a,4
        ld h,a
.top:   ld a,(big_byte)
        ld (hl),a
        inc h
        ld (hl),a
        inc h
        ld (hl),a
        inc h
        ld (hl),a
        pop de
        inc b
        dec e
        jr nz,.k
        pop bc                  ; B, C of the character again
        ld a,(big_r)
        inc a
        cp 8
        jr c,.fr
        pop bc
        ret

; big_str: HL = text (0 ended), B = column, C = row
big_str:
        ld a,(hl)
        or a
        ret z
        push hl
        call big_char
        pop hl
        inc hl
        ld a,b
        add a,4
        ld b,a
        jr big_str

; div10: A = 0..99 -> D = tens, A = ones
div10:
        ld d,0
.l:     cp 10
        ret c
        sub 10
        inc d
        jr .l

;----------------------------------------------------------------------------
; page 1
draw_p1:
        ld hl,cb_frame
        call for_cells
        ; row numbers in columns 2-3 and 44-45 of rows 2..35
        ld a,BRIGHT|(1<<3)|7
        ld (cur_attr),a
        ld c,2
.rows:  ld a,c
        call div10
        ld (tmp),a
        ld a,d
        add a,'0'
        ld (tmp+1),a
        ld b,2
        call put_char
        ld a,(tmp+1)
        ld b,44
        call put_char
        ld a,(tmp)
        add a,'0'
        ld b,3
        call put_char
        ld a,(tmp)
        add a,'0'
        ld b,45
        call put_char
        inc c
        ld a,c
        cp 36
        jr c,.rows
        ; column numbers (ones) in rows 1 and 36 of columns 2..45, cyan / white by tens
        ld b,2
.cols:  ld a,b
        call div10
        add a,'0'
        ld (tmp),a
        ld a,d
        and 1
        ld a,BRIGHT|(1<<3)|7
        jr z,.ev
        ld a,BRIGHT|(1<<3)|5
.ev:    ld (cur_attr),a
        ld a,(tmp)
        ld c,1
        call put_char
        ld a,(tmp)
        ld c,36
        call put_char
        inc b
        ld a,b
        cp 46
        jr c,.cols
        ld hl,text1
        jp print_list

; cb_frame: ring of cells (red top, green bottom, magenta left, cyan right, white X
; corners), grid inside (white on blue outside the paper, white on black on it),
; yellow cut marks: row 2 (lines 16, 17), column 1 (x 12, 13), column 46 (x 370, 371)
cb_frame:
        ld a,c
        or a
        ld a,BRIGHT|(2<<3)      ; top: red
        jr z,.ringrow
        ld a,c
        cp 37
        ld a,BRIGHT|(4<<3)      ; bottom: green
        jr z,.ringrow
        ld a,b
        or a
        ld a,BRIGHT|(3<<3)      ; left: magenta
        jr z,.ring
        ld a,b
        cp 47
        ld a,BRIGHT|(5<<3)      ; right: cyan
        jr z,.ring
        ; inside: paper area?
        ld a,b
        sub 8
        cp 32
        jr nc,.out
        ld a,c
        sub 8
        cp 24
        jr nc,.out
        ld a,7                  ; paper area: white on black
        ld (de),a
        jp grid
.out:   ld a,c
        cp 2
        jr z,.cut
        ld a,b
        cp 1
        jr z,.cut
        cp 46
        jr z,.cut
        ld a,(1<<3)|7           ; outside the paper: white on blue
        ld (de),a
        jp grid
.cut:   ld a,BRIGHT|(1<<3)|6    ; bright yellow on blue
        ld (de),a
        call grid
        ld a,c
        cp 2
        jr nz,.c1
        inc h                   ; row 2: line 1 solid too (line 0 is)
        ld (hl),#FF
        dec h
.c1:    ld a,b
        cp 1
        ld a,#0C                ; column 1: x 12, 13
        jr z,.or
        ld a,b
        cp 46
        ret nz
        ld a,#30                ; column 46: x 370, 371
.or:    ld e,a
        ld b,8
.ol:    ld a,(hl)
        or e
        ld (hl),a
        inc h
        djnz .ol
        ret
.ringrow:
        push af
        ld a,b
        or a
        jr z,.corner
        cp 47
        jr z,.corner
        pop af
.ring:  ld (de),a
        jp grid
.corner:
        pop af
        ld a,BRIGHT|(7<<3)      ; white, black X
        ld (de),a
        ld de,xpat
        ld b,8
.xl:    ld a,(de)
        ld (hl),a
        inc de
        inc h
        djnz .xl
        ret

xpat:   db #81, #42, #24, #18, #18, #24, #42, #81

text1:
        db 11, 10, BRIGHT|7, "PAGE 1: FRAME 48x38 CELLS", 0
        db 13, 13, 7, "RING: TOP    RED", 0
        db 13, 14, 7, "      BOTTOM GREEN", 0
        db 13, 15, 7, "      LEFT   MAGENTA", 0
        db 13, 16, 7, "      RIGHT  CYAN", 0
        db 13, 17, 7, "CORNERS: WHITE X", 0
        db 13, 18, 7, "GRID = 8 POINTS", 0
        db 10, 21, BRIGHT|6, "YELLOW = FIRST VISIBLE", 0
        db 10, 22, BRIGHT|6, "POINTS ON THE CARD:", 0
        db 10, 23, BRIGHT|6, "X 12 AND 371, LINE 16", 0
        db 10, 24, BRIGHT|6, "(360x288 OF 384x304)", 0
        db 9, 28, 7, "ENTER = NEXT          Q = EXIT", 0
        db 9, 29, 7, "ALSO A-G, W-T, P-Y, H-L = NEXT", 0
        db #FF

;----------------------------------------------------------------------------
; page 2
draw_p2:
        xor a
        ld (cur_attr),a
        ld hl,cb_clear
        call for_cells
        ld bc,#0000             ; top: yellow on blue
        ld de,#3008
        ld a,BRIGHT|(1<<3)|6
        call fill_attr
        ld bc,#0020             ; bottom: white on red
        ld de,#3006
        ld a,BRIGHT|(2<<3)|7
        call fill_attr
        ld bc,#0008             ; left: black on green
        ld de,#0818
        ld a,BRIGHT|(4<<3)
        call fill_attr
        ld bc,#2808             ; right: white on magenta
        ld de,#0818
        ld a,BRIGHT|(3<<3)|7
        call fill_attr
        ld bc,#0A12             ; big text: cyan on black
        ld de,#1C04
        ld a,BRIGHT|5
        call fill_attr
        ld hl,big_text
        ld bc,#0A12
        call big_str
        ld hl,text2
        jp print_list

big_text:
        db "384x304", 0

text2:
        db 13, 0, BRIGHT|(1<<3)|6, "ROW 0: HIDDEN ON CARD", 0
        db 13, 1, BRIGHT|(1<<3)|6, "ROW 1: HIDDEN ON CARD", 0
        db 22, 4, BRIGHT|(1<<3)|7, "TOP", 0
        db 9, 6, BRIGHT|(1<<3)|6, "LINES 256-319 ABOVE THE PAPER", 0
        db 21, 33, BRIGHT|(2<<3)|7, "BOTTOM", 0
        db 9, 35, BRIGHT|(2<<3)|7, "LINES 192-239 BELOW THE PAPER", 0
        db 0, 37, BRIGHT|(2<<3)|6, "L", 0
        db 47, 37, BRIGHT|(2<<3)|6, "R", 0
        db 2, 18, BRIGHT|(4<<3), "LEFT", 0
        db 0, 20, BRIGHT|(4<<3), "COL 0-7", 0
        db 41, 18, BRIGHT|(3<<3)|7, "RIGHT", 0
        db 40, 20, BRIGHT|(3<<3)|7, "COL40-47", 0
        db 13, 10, BRIGHT|7, "PENTAGON-1024SL/4096", 0
        db 16, 12, 7, "OUT (#EFF7),#40", 0
        db 12, 25, BRIGHT|4, "NO BORDER: ALL GRAPHICS", 0
        db 9, 29, 7, "ENTER = NEXT          Q = EXIT", 0
        db 9, 30, 7, "ALSO A-G, W-T, P-Y, H-L = NEXT", 0
        db #FF

;----------------------------------------------------------------------------
; page 3: attribute = cell number mod 128 (all INK / PAPER / BRIGHT), FLASH on row 37;
; lines 0..3 checker, lines 4..7 left half INK, right half PAPER
cb_colour:
        ld a,(cidx)
        and #7F
        ld (de),a
        ld a,c
        cp 37
        jr nz,.nf
        ld a,(de)
        or #80
        ld (de),a
.nf:    ld a,(cidx)
        inc a
        ld (cidx),a
        ld a,#AA
        ld (hl),a
        inc h
        cpl
        ld (hl),a
        inc h
        cpl
        ld (hl),a
        inc h
        cpl
        ld (hl),a
        inc h
        ld a,#F0
        ld (hl),a
        inc h
        ld (hl),a
        inc h
        ld (hl),a
        inc h
        ld (hl),a
        ret

;----------------------------------------------------------------------------
; page 4: bars of attributes over page 2. Row by row (raster order) r = 0..37:
;   r = h_old: the whole row back from hbuf, else the old vertical cell back from vbuf[r];
;   r = h_new: the whole row saved to hbuf and set to HBAR, else the new vertical cell
;   saved to vbuf[r] and set to VBAR.
; A row is restored before it is saved, so the saved values are never a bar colour. With
; interrupts off (SP walks the row of ATAB). Time: ~120 T a row, + ~1450 T for the old
; horizontal row, + ~1980 T for the new one: worst row 1 (old row 0, new row 1) ends at
; ~3700 T, its beam comes at 5376 T; row 0 (new = 0) ends at ~2200 T, beam at 3584 T.
bars_frame:
        ld (.sp+1),sp
        ld hl,ATAB
        ld (rowptr),hl
        ld hl,vbuf
        ld (vptr),hl
        ld b,0                  ; B = row
.row:   ld a,(h_old)
        cp b
        jp nz,.rv
        ld hl,(rowptr)          ; restore the whole old horizontal row
        ld sp,hl
        ld hl,hbuf
        REPT 48
        pop de
        ld a,(hl)
        ld (de),a
        inc l
        ENDR
        jr .new
.rv:    ld hl,(rowptr)          ; restore the old vertical cell
        ld a,(v_old)
        add a,a
        add a,l
        ld l,a
        ld e,(hl)
        inc l
        ld d,(hl)
        ld hl,(vptr)
        ld a,(hl)
        ld (de),a
.new:   ld a,(h_new)
        cp b
        jp nz,.sv
        ld hl,(rowptr)          ; save and set the whole new horizontal row
        ld sp,hl
        ld hl,hbuf
        ld c,HBAR
        REPT 48
        pop de
        ld a,(de)
        ld (hl),a
        inc l
        ld a,c
        ld (de),a
        ENDR
        jr .next
.sv:    ld hl,(rowptr)          ; save and set the new vertical cell
        ld a,(v_new)
        add a,a
        add a,l
        ld l,a
        ld e,(hl)
        inc l
        ld d,(hl)
        ld hl,(vptr)
        ld a,(de)
        ld (hl),a
        ld a,VBAR
        ld (de),a
.next:  ld hl,(vptr)
        inc hl
        ld (vptr),hl
        ld hl,(rowptr)
        ld de,128
        add hl,de
        ld (rowptr),hl
        inc b
        ld a,b
        cp 38
        jp c,.row
.sp:    ld sp,0
        ret

; cb_atab (for_cells): attribute address DE of cell B, C -> ATAB + 128 * C + 2 * B
cb_atab:
        ld a,c
        and 1
        rrca
        ld l,a
        ld a,b
        add a,a
        or l
        ld l,a
        ld a,c
        and #FE
        rrca
        add a,high ATAB
        ld h,a
        ld (hl),e
        inc l
        ld (hl),d
        ret

;----------------------------------------------------------------------------
; variables
saved_sp:  dw 0
from_sna:  db 0
cur_attr:  db 0
tmp:       db 0, 0
cidx:      db 0
v_old:     db 0
v_new:     db 0
h_old:     db 0
h_new:     db 0
rowptr:    dw 0
vptr:      dw 0
big_font:  dw 0
big_r:     db 0
big_bits:  db 0
big_byte:  db 0
vbuf:      ds 38
        ALIGN 256
hbuf:      ds 48                ; in one 256-byte page (INC L)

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

        EMPTYTAP "d384.tap"
        SAVETAP  "d384.tap", BASIC, "d384", basic, BASIC_LEN, 10
        SAVETAP  "d384.tap", CODE, "d384", start, CODE_LEN
        SAVESNA  "d384.sna", sna_start
        SAVEBIN  "d384.bin", start, CODE_LEN
