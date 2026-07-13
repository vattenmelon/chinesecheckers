all: chinesecheckers.prg

chinesecheckers.prg: main.asm img2c64mc.prg
	acme main.asm

d64: chinesecheckers.d64

chinesecheckers.d64: chinesecheckers.prg
	c1541 -format "chinese checkers,26" d64 $@ \
	      -write chinesecheckers.prg "chinese checkers"

run: chinesecheckers.prg
	x64sc chinesecheckers.prg

rundisk: chinesecheckers.d64
	x64sc chinesecheckers.d64

clean:
	rm -f chinesecheckers.prg chinesecheckers.d64 symbols.txt

.PHONY: all d64 run rundisk clean
