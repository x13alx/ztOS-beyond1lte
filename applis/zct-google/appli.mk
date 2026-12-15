# SPDX-License-Identifier: GPL-2.0-or-later
# applis/zct-google : la synchronisation Google des contacts vers la base de
# téléphonie. zct-google (C, sans le cœur) écrit dans la base ;
# zrn-contacts-sync (Python) parle à Google et remplace le script de
# ztMETRO 0.5.3.3 sous le même nom (mêmes commandes : ses unités systemd et
# Contacts l'appellent ainsi).
NOM := zct-google
COEUR := non
SOURCES := $(wildcard zct-google/*.c)

installer-zct-google::
	install -Dm755 zct-google/zrn-contacts-sync.py $(DESTDIR)$(PREFIX)/bin/zrn-contacts-sync
