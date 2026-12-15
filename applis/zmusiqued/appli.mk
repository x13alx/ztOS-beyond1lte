# SPDX-License-Identifier: GPL-2.0-or-later
# applis/zmusiqued : le démon de lecture de Musique (sans fenêtre, sans le cœur).
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
#
# Il partage avec l'interface (applis/musique) le schéma de la base et la clé
# de tri : musique/mu-base.c et musique/mu-tri.c sont compilés ici aussi (ni le
# cœur ni cairo n'y sont). Bancs : tests/test-*.c par « make check » ; les bancs
# du socket, de MPRIS et du vrai moteur par tests/essais.sh.
NOM := zmusiqued
COEUR := non
SOURCES := $(wildcard zmusiqued/*.c) musique/mu-base.c musique/mu-tri.c
PAQUETS := mpv libavformat libavcodec libavutil libswscale libsystemd

# Activation par le bus de session : un casque peut relancer la lecture quand
# rien ne tourne (étude, question 8). La règle générale n'installe pas ce fichier.
installer-zmusiqued::
	install -Dm644 zmusiqued/dbus/org.mpris.MediaPlayer2.ztmusique.service \
		$(DESTDIR)$(PREFIX)/share/dbus-1/services/org.mpris.MediaPlayer2.ztmusique.service
