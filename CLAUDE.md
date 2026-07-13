# Chinese Checkers (C64) — developer notes

A complete Chinese Checkers game for the Commodore 64 in 6510 assembly
(ACME syntax), single source file `main.asm` → `chinesecheckers.prg`
(~30 KB: ~6 KB code + the title photo bitmap, which `!bin`-includes
`img2c64mc.prg` — keep that file). Fully functional and verified; see
README.md for gameplay features and controls. Session premise: written
in the voice of a professional 1980s C64 developer. Branding:
"(C) 2026 VATTENMELON".

## Build

```sh
make                # acme main.asm -> chinesecheckers.prg
make d64            # c1541 -> chinesecheckers.d64 (bootable disk image)
make run            # launch in VICE (x64sc)
acme -l symbols.txt main.asm            # dump label addresses
acme -DTESTJOY=1 --outfile testjoy.prg --format cbm main.asm
                    # test build: joystick port shimmed to ZP $02
```

Toolchain on this machine: `acme` 0.97 and VICE `x64sc`, both via
Homebrew.

## Headless testing workflow (VICE)

The whole game was verified without touching a real keyboard:

```sh
x64sc -default -warp -sounddev dummy -autostartprgmode 1 \
      -limitcycles 40000000 -keybuf " 33 sss s " \
      -exitscreenshot out.png chinesecheckers.prg
```

- `-autostartprgmode 1` injects the prg into RAM instead of loading it
  through the emulated serial bus — essential since the title photo
  grew the prg to ~30 KB (a serial load burns ~60M+ cycles on its
  own). Injected, boot+start is ~3M cycles; the title is up by ~5M.
- The title screen comes first and swallows one key (any key or fire
  dismisses it) — keybuf strings must lead with a throwaway key, hence
  the leading space above.
- The title auto-starts the attract mode after `DEMOSECS` (10) idle
  seconds. `-keybuf` feeds keys within the first emulated seconds, so
  scripted runs never trip it; to test the demo itself, run with NO
  keybuf (injected, the demo begins ~14M cycles in, so budget ~20M+).
  Any key/joystick input during the demo exits to the menu.
- The menu asks three questions: player count (`2`-`6`), human count
  (`1` up to the player count — the rest are computer seats), then
  move timer (`0`/space/return = off, `1`=10s, `3`=30s, `6`=60s) —
  keybuf strings need one key for each (above: 3 players, all human,
  space = timer off). Watch for stray keys between the timer answer
  and the move keys: an extra space selects the top-tip piece, which
  is stuck at game start, and the next move attempt beeps ILLEGAL.

- `-keybuf` types PETSCII into the KERNAL buffer, feeding gradually as
  the program drains it — this is why ALL game controls are plain
  printable keys (WASD/space/Q/digits): trivially scriptable.
- `-limitcycles N` auto-exits after N emulated cycles; with injection
  budget ~30-40M for a few moves. `-warp` makes it seconds of wall
  time. Runs open a GUI window briefly; that's fine.
- `-exitscreenshot f.png` writes a 384×272 PNG at exit. Upscale for
  legibility: `sips -z 544 768 f.png --out f_big.png`.
- The cursor blinks every 16 jiffies (~320k cycles). If a screenshot
  catches blink-off, rerun with limitcycles nudged by ~330000.
- Emulation is deterministic given the same options, so timing tweaks
  are reproducible.

### Poking game state / simulating input: `-moncommands`

`-moncommands script.txt` feeds monitor commands; lines are consumed
sequentially across breakpoint hits. Pattern used for the win test and
joystick tests:

```
break 093b          ; TURNSTART entry (get address from acme -l)
x                   ; run; breaks after menu key + INITGAME
> 4150 01           ; poke board cells
del                 ; remove breakpoints (TURNSTART fires every turn!)
x
```

- Board cell (r,c) lives at `$4000 + (r+2)*32 + (c+4)`; values
  $FF=invalid, 0=empty, 1-6=player piece.
- Joystick can't be simulated via pokes to $DC00 (KERNAL scan rewrites
  it, and JOYRAW forces the port high first). Instead build with
  `-DTESTJOY=1`, which reads the "port" from ZP `$02` (active-low, same
  semantics: $FD=down held, $EF=fire, $FF=released) and poke `$02` at
  breakpoints. Useful breakpoints: TURNSTART (turn setup done), MOVETO
  (cursor about to move), ACTION (fire/space accepted).
- Symbol addresses shift when code is edited — regenerate with
  `acme -l` before writing moncommands scripts.
- Keys that `-keybuf` can't type (F1 = PETSCII $85, etc.) can be
  injected by poking the KERNAL keyboard buffer at a breakpoint:
  `> 0277 85` (queue, up to 10 bytes) + `> 00c6 01` (count). Queue
  several keys to script a whole interaction past the poke point.

## Architecture (main.asm)

- **Title screen**: `TITLESCREEN` runs before the menu (and again after
  every game — WINNER jumps to MAIN). It shows a real photograph of the
  board: an img2c64mc conversion to a full-screen **multicolor bitmap**,
  `!bin`-included from `img2c64mc.prg` (the tool's self-displaying prg;
  offsets in the source comment) and assembled at its final address in
  VIC bank 1 — screen at `TSCR` $5C00, bitmap at `TBMP` $6000, above the
  board arrays, so nothing is copied at runtime except the color RAM
  (`TCOLPAK` at $5A00, packed two cells per byte low-nibble-first,
  unpacked by `TCOLUNPACK`). TITLESCREEN sets $DD00 bank 1, $D018=$78,
  $D016 multicolor, $D011=$3B; every exit goes through `TITLEOFF`
  (text mode, bank 0, $D018=$1E) before MENU or DEMO.
  The photo is black at rows 0-3 and 20-24 (board spans rows 4-19,
  cols 9-31); all text is drawn into that black margin, into the bitmap
  itself, as %11 bit pairs so color RAM alone colors it (any of the 16
  colors — no char-mode multicolor restrictions). The big "CHINESE
  CHECKERS" logo: `PUTBIG` maps each 7×7 `BIGGLY` letter pixel to one
  multicolor pixel × two scanlines via `DBLTAB` (doubling a bit makes
  the %11 pair), giving the same 14×14 letters in a 2×2-cell block at
  rows 0-1/3-4; letters are OR'd over the picture, so the board's top
  vertex (cell 4,21 — %01 pixels only) survives between line two's
  letters. `TITLECOLOR`/`TCYCTICK` cycle the letters through all six
  `PCOLORS` (orange included) every 8 jiffies by rewriting color RAM.
  Credits and the key prompt are ROM-font text at double width
  (`PUTSMALL`, glyphs read from CHSET 0-63): rows 20/22 white, prompt
  at row 24 cols 1-38 blinked white/`COL_TDIM` by `TBLINK` via
  `SPANCOL`. `BMADDR`/`BMLO`/`BMHI` map cell (row,col) → bitmap byte.
- **Title music**: "Mo Li Hua" (Jasmine Flower, trad. Chinese, all C
  pentatonic) loops on the title screen. `MUSTICK` is a two-voice
  per-jiffy player polled from the title wait loop: voice 1 melody on
  triangle, voice 2 plucked bass ostinato on pulse. `MELODY`/`BASSTRK`
  are (note-index, duration-in-jiffies) pairs indexing `NOTEL`/`NOTEH`
  ($FF = rest, $FE = loop); every melody phrase and the whole bass loop
  total 224 jiffies, so the voices never drift. Durations must be ≥4
  (the gate drops when 3 jiffies remain, for articulation). `MUSTART`
  arms it, `MUSTOP` silences both voices before the menu — the in-game
  beeps reuse voice 1 freely after that. Verify by ear with
  `-sounddev wav` (no `-warp`).
- **Attract mode**: `DEMO` runs when the title sits idle for `DEMOSECS`
  seconds (the title wait loop counts whole seconds off the jiffy low
  byte, drift-free like TIMERTICK; a stick wiggle rearms it). Player
  count drawn from `DEMONP` (2/3/4/6) via `RND` (8-bit LFSR, taps $1D,
  jiffy-seeded). Each turn `DEMOAI` scans every own piece, runs
  COMPREACH, and scores each reachable hole with `DIST` = 2·|Δr|+|Δc|
  toward the turn's goal, picked once by `FINDDEEP`: the deepest OPEN
  hole of the target corner (lowest `TIPDIST` = same metric to the
  corner tip, `TIPR`/`TIPC`), falling back to the plain tip pull while
  the corner has no open hole (early game, enemy still seated). A peg
  already parked in the corner at least as deep as the goal scores
  SDIST 0 and is skipped — never disturbed. This goal-hole aiming is
  load-bearing: a bare tip pull was an endgame trap on the SIDE
  corners, where tip-row cells outside the corner measure nearer the
  tip than the corner's own pocket cells, so the last peg orbited the
  tip row forever instead of walking around into the one free hole
  (seen as "the AI repeats the same move and refuses to win").
  Score kept unsigned via a +100 offset (real range 44-156,
  `BSCORE`=0 means stuck → pass). Strictly better wins, dead heats
  flip an LFSR coin, so no two demos match. Moves are staged like a human turn: select + reach rings, a
  30-frame beat (`DEMOWAIT`), land, 15 frames. `DEMOWAIT` polls GETIN
  + JOYRAW; any input bails to `MENU` (the menu half of MAIN — DEMO
  resets the stack pointer since it's jumped into mid-TITLESCREEN). A
  win or `DEMOTURNS` (200) turns without one jumps back to MAIN. Shot
  clock forced off, hints forced on for the show.
- **Computer opponents**: the menu's second question (`NHUMANS`, 1 up
  to NPLAYERS) splits the seats — players 0..NHUMANS-1 are human, the
  rest belong to the machine. `TURNSTART` routes those to `AITURN`,
  which reuses `DEMOAI` verbatim and stages the move like the demo
  (select + rings, 30 frames, land, 15), but with plain `WAITFR`s —
  input mustn't bail mid-game — and the shot clock never ticks for it.
  Keys mashed during the machine's turn are flushed (`$C6`=0) before
  play passes on; a win jumps to the shared WINNER. MENU seeds `RNDS`
  from the jiffy clock for the AI's tie-breaking coin flips. Note for
  staged tests: to force a specific move it must score strictly best —
  opening jumps over a corner's front row gain ~4-6, so give the
  intended piece a bigger gain (e.g. a jump chain into the goal hole)
  or the coin flip may pick another piece.
- **Board**: 17 rows × 25 cols "doubled-width" hex grid inside a
  $FF-padded 22×32 array at `$4000` (REACH parallel array at `$42C0`,
  BFS queue at `$4600`, HOMES parallel array at `$4700` = start-corner
  owner 0-6 per cell, stamped by INITGAME so DRAWCELL rings empty start
  holes in the owner's color via `GETHOME`; hint rings override).
  Neighbors are (r,c±2) and (r±1,c±1); jumps are
  double that. Padding makes all out-of-bounds arithmetic land on $FF
  cells — no explicit bounds checks anywhere.
- **Legal moves**: `COMPREACH` = BFS flood fill of the jump graph
  (source hole temporarily vacated for correct hop physics; source
  marked $80 so a null move is illegal), then adjacent-step cells added.
  A destination is legal iff its REACH byte == 1. Legal cells render as
  white rings when `HINTFLAG` is set (F3 toggles it, display only —
  validation always uses REACH).
- **Rendering**: custom charset at `$3800` ($D018=$1E; chars 0-63 kept
  from ROM for text). Hole (r,c) draws at pixel (72+7c, 12r) — a 14×12px
  hex lattice, so the star is equilateral (√(7²+12²)≈14). Pegs/rings are
  7×7px glyphs pre-shifted to each x phase by `CHARSETINIT` (21 chars
  per set: ball@64, ring@85, reversed copies at +128 so `ORA #$80` still
  reverses; the status-line peg is char 64 = `CH_BALL0`). A hole can
  straddle up to 2×2 chars but no two holes ever share a char cell, so
  per-cell color RAM works; `DRAWCELL` writes the block via
  BXCOL/BXPH/BYROW + VBASE/VNCOL/VNROW tables and leaves DROW/DCOL/
  DNR/DNC for `CURSORDRAW`. The board spans all 25 screen rows; chrome
  lives in the corners (title top-left, status top-right, 16-col message
  zone bottom-left at MSGROW=21, key help bottom-right). Never blank a
  full row in-game — use SPANCLR/SPANCOL spans. Full-board redraw on
  state change; cursor = reverse-bit blink driven by jiffy clock $A2.
- **Pause/rules**: F1 (GETIN $85) → `HELPSCREEN` shows rules from the
  table-driven `RULETAB` (row, col, string ptr), waits for any key or
  fire, then `REDRAWGAME` rebuilds the whole screen from game state
  (board, REACH highlights, selection, status) via `CHROME` + existing
  draw routines. Screen chrome lives in `CHROME`; use `REDRAWGAME`
  after anything that trashes the display.
- **Move timer**: optional per-move shot clock chosen at the menu
  (`TIMERSEC` = 0/10/30/60 s). `TURNSTART` winds `TCOUNT`/`TJLAST`;
  `TIMERTICK` (polled from KEYLOOP) counts whole seconds off the jiffy
  low byte drift-free (latch += 60 per tick) and returns carry set on
  expiry → `TIMEUP` drops any selection and forfeits the turn.
  `TIMERDRAW` paints the seconds at status-row cols 35-36 (red when
  ≤5), and `BLIPPANIC` ticks with rising pitch at 3/2/1 s left (verify
  audio by recording: `-sounddev wav -soundarg f.wav`, WITHOUT `-warp`
  — warp silences the SID); `STATUS` tail-calls TIMERDRAW so
  REDRAWGAME repaints it too, and
  REDRAWGAME resyncs `TJLAST` so the F1 pause stops the clock.
  Low-byte jiffy math is safe because KEYLOOP polls far more often
  than every 4.2 s.
- **Input**: KERNAL GETIN for keys; both joystick ports polled when no
  key pending — `JOYRAW` ANDs $DC00 (port 2) with $DC01 (port 1); lines
  are active low so either stick wins (IRQs masked + column selects
  released so the keyboard scan can't bleed into either port). The
  reverse bleed is hardware-inherent: a stick held in port 1 makes the
  KERNAL scan see phantom keys (up='1', down='←', right='2',
  fire=shifted space $A0) — all ignored by KEYTAB, so never map those
  as in-game keys. Fire is edge-triggered; directions auto-repeat (12
  then 4 jiffies); diagonal pushes map to true hex diagonals with
  nearest-hole fallback.
- **Corner tables**: `CORNERS` = 6 corners × 10 (r,c) pairs; corner i's
  target is (i+3) mod 6; `ASSIGN` maps player count 2-6 to corners.
  Win = all 10 target cells hold the player's value.

## ACME gotchas (hit during development)

- `!scr "text"` must be written in **lowercase** to display as
  uppercase in the C64 default charset (uppercase source → PETSCII
  graphics symbols).
- Macros (`!macro` / `+name`) must be **defined before first use**.
- Local labels (`.x`) are per-`!zone`; duplicate locals in one zone are
  errors — every routine gets its own `!zone`.
- Conditional branches out of range → use `beq +` / `jmp FAR` pairs.
