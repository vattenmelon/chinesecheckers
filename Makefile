all: chinesecheckers.prg

chinesecheckers.prg: main.asm
	acme main.asm

run: chinesecheckers.prg
	x64sc chinesecheckers.prg

clean:
	rm -f chinesecheckers.prg symbols.txt

.PHONY: all run clean
