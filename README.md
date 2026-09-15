# Chinese Checkers — Commodore 64

A complete Chinese Checkers game for the Commodore 64, written in 6510
assembly. 2–6 players — any mix of humans (hotseat) and computer
opponents — with full rules enforcement.

![Chinese Checkers title screen](docs/screenshots/title.png)

**Project page with screenshots and downloads:** <https://vattenmelon.github.io/chinesecheckers/>

## Features

- Animated title screen: a photograph of the board (converted to a
  full-screen C64 multicolor bitmap with img2c64mc) with the big
  "CHINESE CHECKERS" logo drawn into the sky above it in a custom
  double-size font with cycling colors, plus credits and a blinking
  key prompt rendered straight into the picture
- Title music: a two-voice SID arrangement of "Mo Li Hua" (Jasmine
  Flower), the traditional Chinese folk song — pentatonic melody on a
  flute-like triangle wave over a plucked bass ostinato
- Attract mode: leave the title screen alone for ten seconds and the
  machine deals itself a game (2, 3, 4 or 6 players, varied per demo)
  and plays it out — each move shows the chosen piece with its
  legal-move rings before it lands; any key or joystick input jumps
  straight to the menu
- Graphical top-down view of the classic star board (121 holes), drawn
  as an equilateral star: a custom charset renders 7×7-pixel pegs on a
  14×12-pixel hex lattice (holes straddle character cells), with
  per-cell color RAM
- 2 to 6 players with standard corner assignments (opposite pairs for 2
  and 4 players, alternating corners for 3, all six for 6)
- Single-player mode: the menu asks how many of the seats are human;
  the rest are played by the computer — from a lone human against one
  to five machine opponents up to a full six-human hotseat. Computer
  turns play out on screen like a human's: the chosen piece lights up
  with its legal-move rings, a beat, and the move lands
- Optional per-move shot clock (off / 10 / 30 / 60 seconds, chosen in
  the menu): the seconds tick down next to the status peg, turn red for
  the last five, and beep with rising pitch for the last three; when
  they run out the turn is forfeit and play passes to the next player;
  the `F1` pause stops the clock
- Full Chinese Checkers rules:
  - Move one step to an adjacent empty hole, **or**
  - Make a chain of jumps over single adjacent pieces (any color),
    stopping at any point — steps and jumps cannot be mixed
  - No captures; first player to fill the opposite corner wins
- Illegal moves are refused with a SID beep and an `ILLEGAL MOVE!`
  message
- Legal destinations for the selected piece are highlighted in white
  (computed with a breadth-first flood fill of the jump graph);
  `F3` toggles these hints on/off for purist play — moves are still
  validated either way
- Blinking cursor, per-player status line, move/select blips, victory
  jingle
- `F1` pauses the game on a full rules screen; any key (or fire)
  resumes exactly where you left off, selection included

## Controls

| Input          | Action                       |
|----------------|------------------------------|
| Joystick (either port) / `W A S D` / cursor keys | Move the cursor |
| Fire / `SPACE` | Select piece / confirm move  |
| `Q`            | Cancel selection             |
| `F1`           | Pause and show the rules     |
| `F3`           | Toggle legal-move hints      |
| `2`–`6`        | Choose player count (menu)   |
| `1`–`6`        | Choose how many are human (menu; the rest play themselves) |
| `0` `1` `3` `6` | Choose move timer: off/10s/30s/60s (menu; `SPACE`/`RETURN` = off) |
| Any key / fire | Leave the title screen (or the demo) |

Joystick directions auto-repeat while held, and diagonal pushes move
diagonally across the board (the natural directions on a hex grid).
Fire also starts a new game from the victory screen.

## Building

Requires [ACME](https://sourceforge.net/projects/acme-crossass/) 0.97+:

```sh
make            # produces chinesecheckers.prg
make d64        # produces chinesecheckers.d64 (needs c1541 from VICE)
make run        # build and launch in VICE (x64sc)
```

Load on real hardware or any emulator: `LOAD "*",8,1` then `RUN`.

## Technical notes

- Board stored as a 17×25 "doubled-width" hex grid inside a `$FF`-padded
  22×32 byte array at `$4000`, so neighbor/jump arithmetic needs no
  explicit bounds checks
- Legal-move computation: BFS over the jump graph (queue in `$4600`),
  with the source hole vacated during the search for correct hop
  physics; single steps are added afterwards
- Pure KERNAL I/O (`GETIN`), no interrupts stolen — the whole game is
  a ~30 KB PRG (~6 KB of code, the rest is the title photograph parked
  at its final VIC bank 1 address so nothing moves at load time)
- Custom charset at `$3800`, built at startup: text chars 0–63 copied
  from ROM, plus peg/hole glyphs pre-shifted to every pixel phase the
  14×12 lattice needs (holes can straddle up to 2×2 chars); reverse-video
  copies live at +128 so selection/cursor still work with `ORA #$80`
- The title runs in multicolor bitmap mode (VIC bank 1: screen `$5C00`,
  bitmap `$6000`); the logo and text are drawn into the bitmap at
  showtime — eight hand-drawn 7×7 letters where each source pixel
  becomes one multicolor pixel two scanlines tall (the same 14×14
  letter shapes as ever), and ROM-font text at double width, all as
  `%11` bit pairs so color RAM alone cycles and blinks them
- Both joystick ports work: `$DC00` (port 2) and `$DC01` (port 1) are
  ANDed together — the lines are active low, so a press on either stick
  wins. All column selects are released first (IRQs briefly masked) so
  the KERNAL keyboard scan can never bleed phantom input into either
  port; fire is edge-triggered, directions auto-repeat via the jiffy
  clock
- The demo AI is a one-instruction-set-sized greedy: every piece's
  reachable holes are scored by distance gained toward the target
  corner tip, best gain wins, ties settled by an 8-bit LFSR so no two
  demos play alike
- `acme -DTESTJOY=1` builds a test variant with the joystick port
  shimmed to zero page `$02`, used for automated input testing in VICE
