; switch - choose the bitstream of the DivGMX card (several bitstreams in its configuration flash, loader in bank 0)
;
; Port: ZX-UNO style register #E0: OUT (#FC3B),#E0 selects it, OUT (#FD3B),v writes it, v = %101N SSSS:
; SSSS = slot 1..13, N = 1: the card reconfigures into the slot at once, N = 0: from the next power-on (the slot is
; saved in the flash either way). The card only listens: nothing to read back.
;
; Keys: 1..9 = slot 1..9 now; SYMBOL SHIFT + 1..9 = slot 1..9 from the next power-on; SPACE = back to BASIC.
;
; "Now": while the FPGA of the card loads (~0.2 s) its pins float with pull-ups; on board rev A this blocks the host
; ROM and ports. So the program waits ~2 s with interrupts off in RAM (no ROM, no ports), then restarts the host
; (JP 0): the new bitstream sees the ROM clear the screen and set the ports up.
;
; Build: sjasmplus --sym=switch.sym switch.asm -> switch.tap (BASIC loader + CODE; no .sna: the program prints through the ROM)

        DEVICE ZXSPECTRUM48, #7FFF

        ORG #8000

start:
        ld (saved_sp),sp
        jr main
main:
        ld a,2                  ; upper screen
        call #1601
        ld hl,txt_menu
        call print

.wait_free:                     ; all keys up first
        xor a
        in a,(#FE)
        cpl
        and #1F
        jr nz,.wait_free

.loop:
        ld a,#7F                ; SPACE: back
        in a,(#FE)
        rra
        jp nc,leave
        ld a,#F7                ; 1..5 = bits 0..4
        in a,(#FE)
        cpl
        and #1F
        ld b,0
        jr nz,.found
        ld a,#EF                ; 0 9 8 7 6 = bits 0..4: 9 8 7 6 -> 9 - (bit - 1)
        in a,(#FE)
        cpl
        and #1E
        jr z,.loop
        ld b,10                 ; slot = 10 - bit number (bit 1 = 9 ... bit 4 = 6)
        ld c,0
.sh9:   rra
        jr c,.got9
        inc c
        jr .sh9
.got9:  ld a,b
        sub c
        jr .slot
.found: ld c,1                  ; bit 0 = 1 ... bit 4 = 5
.sh5:   rra
        jr c,.got5
        inc c
        jr .sh5
.got5:  ld a,c
.slot:  ld (slot),a
        ld a,#7F                ; SYMBOL SHIFT = bit 1 of #7F
        in a,(#FE)
        and 2
        jr z,later

; ---- now: save + reconfigure, wait in RAM, restart the host
now:
        ld hl,txt_now
        call print
        ld a,(slot)
        add a,'0'
        rst 16
        di
        ld a,(slot)
        or #B0                  ; %1011 SSSS
        call send
        ld d,8                  ; ~8 x 0.25 s
.dl:    ld bc,0
.dl2:   dec bc                  ; 26 T x 65536 ~ 0.5 s at 3.5 MHz
        ld a,b
        or c
        jr nz,.dl2
        dec d
        jr nz,.dl
        jp 0

; ---- later: save only
later:
        ld a,(slot)
        or #A0                  ; %1010 SSSS
        call send
        ld hl,txt_later
        call print
        ld a,(slot)
        add a,'0'
        rst 16
        ld hl,txt_later2
        call print
        jp main.wait_free

send:   ld bc,#FC3B
        ld e,#E0
        out (c),e
        ld bc,#FD3B
        out (c),a
        ret

leave:
        ld sp,(saved_sp)
        ret

print:  ld a,(hl)               ; text up to #FF (0 is a valid AT argument)
        cp #FF
        ret z
        rst 16
        inc hl
        jr print

txt_menu:
        db 22,0,0, "DivGMX card: bitstream switch", 13, 13
        db "1..9      slot 1..9 now", 13
        db "SS+1..9   slot 1..9 from the", 13
        db "          next power-on", 13
        db "SPACE     back", 13, 13
        db "Slots: see README of the kit", 13
        db "(1 = the card, 2 = the card with", 13
        db "two white squares in the corner)", 13, #FF
txt_now:
        db 22,12,0, "Switching to slot ", #FF
txt_later:
        db 22,12,0, "Saved: slot ", #FF
txt_later2:
        db " from the next power-on", #FF

slot:      db 1
saved_sp:  dw 0

code_end:
CODE_LEN   equ code_end - start

; BASIC loader: 10 CLEAR 32767: LOAD ""CODE : RANDOMIZE USR 32768
        ORG #C000
basic:
        db 0, 10
        dw .end - .txt
.txt:   db #FD
        db "32767", #0E, 0, 0, low 32767, high 32767, 0
        db ":", #EF, '""', #AF
        db ":", #F9, #C0
        db "32768", #0E, 0, 0, low 32768, high 32768, 0
        db #0D
.end:
BASIC_LEN  equ $ - basic

        EMPTYTAP "switch.tap"
        SAVETAP  "switch.tap", BASIC, "switch", basic, BASIC_LEN, 10
        SAVETAP  "switch.tap", CODE, "switch", start, CODE_LEN
