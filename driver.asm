.model tiny
.386
.code

org 100h
locals @@

; TODO:
; - triple buffering?
; - create a readme

; ===============================================================
; STRUCTURES
; ===============================================================

BorderStyle struc 
  horizontal db ?
  vertical   db ?
  ul_corner  db ?
  ur_corner  db ?
  bl_corner  db ?
  br_corner  db ?
  extra      dw 0
BorderStyle ends  

CpuState    struc
  r_ax       dw ?
  r_bx       dw ?
  r_cx       dw ?
  r_dx       dw ?

  r_si       dw ?
  r_di       dw ?

  r_sp       dw ?
  r_bp       dw ?

  r_cs       dw ?
  r_ds       dw ?
  r_ss       dw ?
  r_es       dw ?

  r_ip       dw ?
CpuState    ends

; ===============================================================
; CONSTANTS
; ===============================================================
BACKTICK_PRESSED    equ 029h
RSHIFT_FLAG         equ 001h

W_PRESSED           equ 011h
A_PRESSED           equ 01eh
S_PRESSED           equ 01fh
D_PRESSED           equ 020h

MINUS_PRESSED       equ 00ch
EQUAL_PRESSED       equ 00dh

LSHIFT_PRESSED      equ 02ah
LSHIFT_RELEASED     equ 0aah
RSHIFT_PRESSED      equ 036h
RSHIFT_RELEASED     equ 0b6h

; we have two space of padding on the sides
; (including the border)
PADDING_H           equ 002h
; and one on the top and bottom
PADDING_V           equ 001h

CHAR_BSIZE          equ 002h
ROW_BSIZE           equ 160d

; how many characters wide is the content of the popup
; (not counting padding)
CONTENT_WIDTH       equ 009h

CMD_LENGTH          equ 080h
CMD_START           equ 081h
; skip the starting space
CMD_STYLE_START     equ CMD_START + 1
; skip 6 characters of style and a space
CMD_ARG_START       equ CMD_STYLE_START + 6 + 1
; the amount of characters to skip to get to the argument
CMD_NONARG_LENGTH   equ (CMD_ARG_START - CMD_START)

; ===============================================================
; MACROS
; ===============================================================

; sets segment register `seg` to `val`
; - destroys: `reg`
setseg macro seg, reg, val
  mov reg, val
  mov seg, reg
endm

setmem equ setseg

; sets `dst` to the value of the segment register `seg`
; - destroys: `reg`
getseg macro dst, reg, seg
  mov reg, seg
  mov dst, reg
endm

jmp_if_ne macro lab, arg1, arg2
  cmp arg1, arg2
  jne lab
endm

jmp_if_eq macro lab, arg1, arg2
  cmp arg1, arg2
  je lab
endm

; writes the string `string` to es:[di], advancing it the needed
; amount of bytes
; - expects:  ah = color, es = 0b800h
; - destroys: al
vga_write macro string
  irpc curr, <string>
    mov al, '&curr'
    stosw
  endm
endm

; a specific macro for `draw_content`:
; 1. write `name = `
; 2. write the saved register value in hex
; 3. move one row down and to the left
write_reg macro name
  vga_write <&name = >
  mov cx, cs:[cpu_state].r_&name
  call write_uhex16
  add di, ROW_BSIZE - (CONTENT_WIDTH * 2)
endm

; ===============================================================
; RESIDENT CODE
; ===============================================================

; a thing that just jumps to resident loading routine
start proc 
  ; TODO: why replacing the call with a jmp gives 
  ; an illegal instruction?
  call load_resident
endp


; an int9 handler that controls the popup
new_int9 proc
  ; save state
  push ax bx cx dx si di ds es bp
  mov bp, sp
  
  ; save the rest of the registers
  call write_cpu_state
  ; save cs and ip as they were before the interrupt
  setmem cs:[cpu_state].r_cs, ax, ss:[bp+18d]
  setmem cs:[cpu_state].r_ip, ax, ss:[bp+20d]
  
  ; read shift flags directly from bios memory
  setseg es, ax, 040h
  mov    al, es:[017h]

  ; save shift codes to bl and isolate rshift flag in al
  mov  bl, al
  and  al, 01h
  mov  ah, cs:[showing_popup]

  ; popup not showing and rshift pressed
  cmp ax, RSHIFT_FLAG
  je  @@show_popup
  
  ; popup showing and rshift pressed
  cmp ax, (0100h + RSHIFT_FLAG)
  je  @@hide_popup
  
  ; if it's any other key, we only care about it when 
  ; the popup is triggered
  cmp ah, 0
  je @@exit_pass
  
  ; it's now in al, and keyboard flags in bl
  in  al, 60h
  ; isolate the left shift bit in bl
  and bl, 02h
  
  ; check movement keys
  jmp_if_ne @@move_left,     al, W_PRESSED
  
  call move_up
  jmp @@exit_block
@@move_left:
  jmp_if_ne @@move_down,     al, A_PRESSED

  call move_left
  jmp @@exit_block
@@move_down:
  jmp_if_ne @@move_right,    al, S_PRESSED

  call move_down
  jmp @@exit_block
@@move_right:
  jmp_if_ne @@left_action,   al, D_PRESSED

  call move_right
  jmp @@exit_block
@@left_action:
  jmp_if_ne @@right_action,  al, MINUS_PRESSED
  jmp_if_ne @@border_left,   bl, 02h
  
  call color_left
  jmp  @@exit_block

  @@border_left:
    call border_left
    jmp @@exit_block
@@right_action:
  jmp_if_ne @@pass_specials, al, EQUAL_PRESSED
  jmp_if_ne @@border_right,  bl, 02h 
  
  call color_right
  jmp  @@exit_block

  @@border_right:
    call border_right
    jmp @@exit_block

; If we just block everything, int 16 won't be able to detect 
; the rshift press to hide the popup, so we specifically test
; for these scancodes and pass only them.
; The same goes for the left shift key to control colors
@@pass_specials:
  jmp_if_eq @@exit_pass, al, RSHIFT_PRESSED
  jmp_if_eq @@exit_pass, al, RSHIFT_RELEASED
  jmp_if_eq @@exit_pass, al, LSHIFT_PRESSED
  jmp_if_eq @@exit_pass, al, LSHIFT_RELEASED
  jmp @@exit_block

@@show_popup:
  mov cs:[showing_popup], 1
  
  ; copy the screen buffer to `saved_screen`
  call screen2buffer

  ; show the actual popup
  setseg es, ax, 0b800h
  call show_popup
  
  jmp @@exit_pass
@@hide_popup:
  mov cs:[showing_popup], 0
  
  ; copy the `saved_screen` back to screen buffer
  call buffer2screen
  jmp @@exit_pass

  ; restore registers and execute the original handler
@@exit_pass:
  pop bp es ds di si dx cx bx ax
  jmp dword ptr cs:[old_int9]
  
  ; restore registers and skip the original handler, never 
  ; passing the key to other apps
@@exit_block:
  mov al, 20h
  out 20h, al

  pop bp es ds di si dx cx bx ax
  iret
endp

; copies the vga buffer to `saved_screen`
; - destroys: ds, es, si, di, cx, ax
screen2buffer proc
  setseg ds, ax, 0b800h
  xor    si, si

  setseg es, ax, cs
  mov    di, offset saved_screen

  call copy_screen
  ret
endp

; copies the `saved_screen` buffer to vga buffer
; - destroys: ds, es, si, di, cx, ax
buffer2screen proc
  setseg ds, ax, cs
  mov    si, offset saved_screen

  setseg es, ax, 0b800h
  xor    di, di
    
  call copy_screen
  ret
endp

; copy 4000 bytes from ds:[si] to es:[di]
; - destroys: cx
copy_screen proc
  mov cx, 2000d

  rep movsw
  ret
endp

; shows a popup with register values
; - expects: es = 0b800h
show_popup proc
  call draw_frame  
  call draw_border
  call draw_content
  ret
endp

; draws a frame of dimensions (popup_w, popup_h) 
; at (popup_x, popup_y)
; - expects:  es = 0b800h
; - destroys: ax, bx, di
draw_frame proc
  ; get the top left index in dx
  mov di, cs:[popup_top_left]

  ; calculate the background character in ax
  mov al, ' '
  mov ah, cs:[popup_color] 

  ; calculate popup height in bx
  mov bx, cs:[popup_h]

  ; draw a row of background (without the frame)
@@draw_row:
  mov cx, cs:[popup_w]  ; fill row
  rep stosw             ; 

  add di, ROW_BSIZE     ; move one row down
  sub di, cs:[popup_w]  ;
  sub di, cs:[popup_w]  ;

  dec bx
  jnz @@draw_row
    
  ret
endp

; draw a border with the character set specified in `border_index`
; - expects: es = 0b800h
; - destroys: cx, bx, si, di
draw_border proc
  ; si - current border style
  mov si, cs:[border_index]
  shl si, 3
  add si, offset BORDERS
  
  ; di - popup's top left corner
  mov di, cs:[popup_top_left]
  
  ; draw top left corner
  mov bl, byte ptr cs:[si].ul_corner
  mov byte ptr es:[di], bl
  
  ; move di one to the right
  add di, CHAR_BSIZE
  ; prepare cx = popup_w - 2
  mov cx, cs:[popup_w]
  sub cx, 2
  ; prepare bl = horizontal bar
  mov bl, byte ptr cs:[si].horizontal
  
  ; draw the horizontal top part
@@draw_horizontal_top:
  mov es:[di], bl
  add di, CHAR_BSIZE
  loop @@draw_horizontal_top

  ; draw top right corner
  mov bl, byte ptr cs:[si].ur_corner
  mov es:[di], bl

  ; di = the symbol to the bottom of top right corner
  add di, ROW_BSIZE
  ; bl = vertical bar
  mov bl, byte ptr cs:[si].vertical
  ; prepare cx = popup_h - 2
  mov cx, cs:[popup_h]
  sub cx, 2

@@draw_vertical_parts:
  ; place the bar and move to the other end 
  ; of the frame
  mov es:[di], bl
  sub di, cs:[popup_w]
  sub di, cs:[popup_w]
  add di, CHAR_BSIZE
  
  ; place the bar and move back
  mov es:[di], bl  
  add di, cs:[popup_w]
  add di, cs:[popup_w]
  sub di, CHAR_BSIZE
  
  ; go to next row
  add di, 160
  loop @@draw_vertical_parts
  
  ; place bottom right corner
  mov bl, byte ptr cs:[si].br_corner
  mov es:[di], bl
  
  mov bl, byte ptr cs:[si]
  mov cx, cs:[popup_w]
  dec cx
@@draw_horizontal_bottom:
  sub di, CHAR_BSIZE
  mov es:[di], bl
  loop @@draw_horizontal_bottom
  
  mov bl, byte ptr cs:[si].bl_corner
  mov es:[di], bl
  ret
endp


; draw the register values on the frame
; - expects: es = 0b800h
; - destroys: di, bx, cx
draw_content proc
  ; this is required for xlatb and movs to work correctly
  setseg ds, ax, cs
  ; get di to the content's top left corner
  mov di, cs:[popup_top_left]
  add di, PADDING_V * ROW_BSIZE + PADDING_H * CHAR_BSIZE
  mov ah, cs:[popup_color]
  
  ; ds:si = argument, es:di = content in the buffer
  mov si, CMD_START + CMD_NONARG_LENGTH
  ; cx = argument length
  xor cx, cx 
  mov cl, byte ptr cs:[CMD_LENGTH]
  sub cl, CMD_NONARG_LENGTH
  push cx
  
  ; draw the argument
@@arg_loop:
  movsb
  inc di
  loop @@arg_loop
  
  ; newline and a row of padding
  add di, ROW_BSIZE * 2
  pop cx
  ; carriage return xd
  sub di, cx
  sub di, cx

  ; prepare for drawing registers
  mov bx, offset hex_alph
  
  irp reg, <ax, bx, cx, dx, si, di, sp, bp, cs, ip>
    write_reg <reg>
  endm

  ret
endp

; writes a 16bit value in hex format onto the vga buffer
; - expects: es = 0b800h, ah = color, cx = value, di = index,
;            ds:bx = hex_alph
; - destroys: al, bx
write_uhex16 proc
  ; cx = |1234|
  ; cx = |3412|
  ror cx, 8
  call write_uhex8
  
  ; cx = |1234|
  ror cx, 8
  call write_uhex8

  ret
endp

; writes a 8bit value in hex format onto the vga buffer
; - expects: es = 0b800h, ah = color, cl = value, di = index, 
;            ds:bx = hex_alph
; - destroys: al
write_uhex8 proc
  ; cl = |12|
  ; cl = |21|
  ror cl, 4
  ; output |1|
  mov al, cl
  and al, 0fh
  xlatb
  stosw

  ; cl = |12|
  ror cl, 4
  ; output |2|
  mov al, cl
  and al, 0fh
  xlatb
  stosw

  ret
endp

move_up proc
  call buffer2screen
  sub cs:[popup_top_left], ROW_BSIZE

  call show_popup
  ret
endp

move_left proc
  call buffer2screen
  sub cs:[popup_top_left], CHAR_BSIZE

  call show_popup
  ret
endp

move_down proc
  call buffer2screen
  add cs:[popup_top_left], ROW_BSIZE

  call show_popup
  ret
endp

move_right proc
  call buffer2screen
  add cs:[popup_top_left], CHAR_BSIZE

  call show_popup
  ret
endp


border_left proc
  cmp cs:[border_index], 0
  je  @@wrap
  
  dec cs:[border_index]
  jmp @@exit

@@wrap:
  mov cs:[border_index], BORDERS_SIZE - 1
@@exit:
  call buffer2screen
  call show_popup
  ret
endp

border_right proc
  cmp cs:[border_index], BORDERS_SIZE - 1
  je @@wrap

  inc cs:[border_index]
  jmp @@exit

@@wrap:
  mov cs:[border_index], 0
@@exit:
  call buffer2screen
  call show_popup
  ret
endp

color_left proc
  sub cs:[popup_color], 10h  ; shift background color by 1
  and cs:[popup_color], 07fh ; prevent blinking text
  
  call buffer2screen
  call show_popup
  ret
endp

color_right proc
  add cs:[popup_color], 10h  ; shift background color by 1
  and cs:[popup_color], 07fh ; prevent blinking text

  call buffer2screen
  call show_popup
  ret
endp

; write the cpu state to `cpu_state`
write_cpu_state proc
  push ax

  mov    cs:[cpu_state].r_ax, ax
  mov    cs:[cpu_state].r_bx, bx
  mov    cs:[cpu_state].r_cx, cx
  mov    cs:[cpu_state].r_dx, dx
  mov    cs:[cpu_state].r_si, si
  mov    cs:[cpu_state].r_di, di
  mov    cs:[cpu_state].r_sp, sp
  mov    cs:[cpu_state].r_bp, bp
  
  getseg cs:[cpu_state].r_ds, ax, ds
  getseg cs:[cpu_state].r_ss, ax, ss
  getseg cs:[cpu_state].r_es, ax, es
  
  ; cs and ip are saved before this call
  pop ax
  ret
endp

; ===============================================================
; RESIDENT VARIABLES
; ===============================================================

; the saved int9 handler pointer
old_int9 dd ?

; the popup's color (default is white on cyan)
popup_color db 03fh

; the popup's total width and height (with the frame)
; 9 for registers string, 2 for each border and padding
popup_w  dw 2 * 2 + 9
; 10 for registers, 2 for arguemnt, 2 for borders, 
popup_h  dw 10 + 2 + 2

; the popup's top left corner position
popup_top_left dw 80

; the border type
border_index dw 0

; is the popup turned on?
showing_popup db 0

; multiple sets of borders, each in the format:
; - horizontal bar
; - vertical bar
; - ul, ur, ll, lr corners in order
; - two zero bytes
BORDERS:
  b_single BorderStyle <0c4h, 0b3h, 0dah, 0bfh, 0c0h, 0d9h>
  b_double BorderStyle <0cdh, 0bah, 0c9h, 0bbh, 0c8h, 0bch>
  b_ascii  BorderStyle <'-',  '|',  '+',  '+',  '+',  '+' >
  b_custom BorderStyle <?>

; the borders array size
BORDERS_BSIZE equ $-borders                     ; total bytes
BORDERS_ESIZE equ type BorderStyle              ; element size
BORDERS_SIZE  equ BORDERS_BSIZE / BORDERS_ESIZE ; total elements

; the saved vga buffer to be shown after popup disappears
; 25 * 80 * 2 = 4000
saved_screen db 4000 dup (?)

; the saved cpu state to display on the popup
cpu_state CpuState <>

; hexadecimal alphabet for formatting
hex_alph  db '0123456789abcdef'

resident_end:

; ===============================================================
; LOADER CODE
; ===============================================================

; install the new interrupt handler and TSR
load_resident proc  
  ; parse the arguments and shit
  call parse_arguments

  ; get the 9th interrupt handler
  mov ax, 3509h
  int 21h
  
  ; mov it into `old_int9`
  mov word ptr [old_int9],   bx
  mov word ptr [old_int9+2], es

  ; set the new interrupt
  mov ax, 2509h
  mov dx, offset new_int9
  int 21h
  
  ; terminate and stay resident, leaving everything before
  ; `resident_end` loaded in memory
  mov ax, 3100h
  mov dx, offset resident_end + 15
  shr dx, 4
  int 21h
endp

; parse command line arguments accoring to the format:
; driver.com SSSSSS AAAAAAAAAAAAAAAAAAAAAA...
;  - S = 6 characters of a custom border style
;  - A = a message to be shown on top of the popup
; - destroys: ax
parse_arguments proc
  ; move the style thing into the style thing
  setmem <word ptr cs:[b_custom+0]>, ax, <word ptr cs:[082h]>
  setmem <word ptr cs:[b_custom+2]>, ax, <word ptr cs:[084h]>
  setmem <word ptr cs:[b_custom+4]>, ax, <word ptr cs:[086h]>

  ; calculate the width of the popup
  xor ax, ax
  mov al, byte ptr cs:[CMD_LENGTH]
  sub ax, CMD_NONARG_LENGTH
  cmp ax, CONTENT_WIDTH
  jle @@skip_width_adjustment

  ; if the required width is not reached, adjust it
  add ax, PADDING_H * 2
  mov cs:[popup_w], ax

@@skip_width_adjustment:
  ret
endp

end start

