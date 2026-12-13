# zrecovery, variante « image » : sur la machine de construction, sans téléphone.
#   make            construit build/zrecovery-image
#   make check      contrôle des textes, puis scénario de navigation
#   make zrecovery  construit build/zrecovery, le programme du téléphone (zr-main.c)
# La police embarquée (zrecovery.zpol) est suivie par Git ; « make police » la
# refabrique (POLICES = dossier node_modules/@fontsource, voir mkpolice.py).
CC ?= cc
CFLAGS ?= -std=gnu11 -O2 -Wall -Wextra
B ?= build
COMMUN := zr-draw.c zr-font.c zr-ui.c zr-sys.c
SRC := $(COMMUN) zr-image.c
TEXTES := textes.json

$(B)/zrecovery-image: $(SRC) $(B)/zr-strings.c $(B)/police.o zr.h
	$(CC) $(CFLAGS) -I. -o $@ $(SRC) $(B)/zr-strings.c $(B)/police.o -lm

$(B)/zr-strings.c: $(TEXTES) mktextes.py zr-ui.c zr-image.c zr-sys.c | $(B)
	python3 -I mktextes.py $(TEXTES) $@ zr-ui.c zr-image.c zr-sys.c

$(B)/police.o: zrecovery.zpol | $(B)
	$(LD) -r -b binary -z noexecstack -o $@ zrecovery.zpol

# le programme du téléphone (make zrecovery CC=aarch64-linux-gnu-gcc LD=aarch64-linux-gnu-ld
#   CFLAGS='-std=gnu11 -O2 -static -Wall -Wextra -Werror') ; LD : la police est un objet
#   de la machine cible, pas de celle qui construit
zrecovery: $(B)/zrecovery
$(B)/zrecovery: $(COMMUN) zr-main.c $(B)/zr-strings.c $(B)/police.o zr.h
	$(CC) $(CFLAGS) -I. -o $@ $(COMMUN) zr-main.c $(B)/zr-strings.c $(B)/police.o -lm

$(B):
	mkdir -p $(B)

check: $(B)/zrecovery-image
	$(B)/zrecovery-image scenario

police:
	python3 -I mkpolice.py $(POLICES)/open-sans/files $(POLICES)/source-code-pro/files zrecovery.zpol

clean:
	rm -rf $(B)

.PHONY: check police clean zrecovery
