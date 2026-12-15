# SPDX-License-Identifier: GPL-2.0-or-later
# applis/zalarmd : le service des alarmes et des minuteurs (ligne 6.8 de la
# 0.6). Démon sans fenêtre : libc et SQLite, ni cœur ni cairo.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
#
# Deux programmes : zalarmd (le service, main.c) et zalarm (sa ligne de
# commande, zalarm.c), plus deux unités systemd de la session.
# Banc d'intégration (service réel, heure simulée) : tests/banc.sh, lancé par
# scripts/test-zalarmd.sh ; il compile lui-même sa variante (-DZA_BANC).
NOM := zalarmd
COEUR := non
SOURCES := $(filter-out zalarmd/zalarm.c,$(wildcard zalarmd/*.c))

all: $(O)/bin/zalarm

$(O)/bin/zalarm: zalarmd/zalarm.c zalarmd/champs.c zalarmd/zalarmd.h
	@mkdir -p $(dir $@)
	@echo "  LIEN  zalarm"
	$(Q)$(CC) $(CFLAGS) $(WARN) -D_GNU_SOURCE -o $@ zalarmd/zalarm.c zalarmd/champs.c

installer-zalarmd:: $(O)/bin/zalarm
	install -Dm755 $(O)/bin/zalarm $(DESTDIR)$(PREFIX)/bin/zalarm
	install -Dm644 zalarmd/zalarmd.service $(DESTDIR)/usr/lib/systemd/user/zalarmd.service
	install -Dm644 zalarmd/zalarmd.socket $(DESTDIR)/usr/lib/systemd/user/zalarmd.socket
