#Requires AutoHotkey v2.0
#SingleInstance Force

; Stop a bare Win tap from opening the Start menu.
;
; Windows opens Start on Win *keyup* only if no other key was pressed in
; between. The `~` prefix passes the real LWin/RWin through untouched, and
; sending vkE8 (an unassigned virtual key, so nothing else reacts to it)
; poisons that check -- Windows sees a chord, not a solo tap.
;
; Net effect: bare Win does nothing, every Win+<key> combo still works.
~LWin::Send "{Blind}{vkE8}"
~RWin::Send "{Blind}{vkE8}"
