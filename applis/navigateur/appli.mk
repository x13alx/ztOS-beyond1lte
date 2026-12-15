# SPDX-License-Identifier: GPL-2.0-or-later
# applis/navigateur : le Navigateur (ligne 6.9 de la 0.6, maquette B24).
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
#
# Le moteur web est derrière vueweb.h :
# - là où WPE WebKit est installé (l'image : wpewebkit, fragment
#   devices/samsung-beyond1lte/paquets.d/s26-navigateur.txt), la couche WPE
#   (vueweb-wpe.c) ; l'appli est installée ;
# - ailleurs (le banc natif : Ubuntu n'a pas WPE WebKit), le moteur factice
#   (vueweb-factice.c), pour les rendus et les essais de l'interface ;
#   rien n'est installé.
# Essais : test-adresse, test-onglets, test-stock partout ; test-navigateur
# (écrit pour le moteur factice) se met de côté sous WPE, où la couche est
# essayée par essais/wpe/essai-vueweb-wpe.c (scripts/navigateur-wpe-arm64.sh).
NOM := ztnavigateur
NAV_WPE := $(shell $(PKG_CONFIG) --exists wpe-webkit-2.0 wpe-platform-2.0 wpe-platform-headless-2.0 2>/dev/null && echo oui)
SOURCES := navigateur/main.c navigateur/navigateur.c navigateur/pages.c navigateur/reglages.c \
	navigateur/adresse.c navigateur/onglets.c navigateur/stock.c
ifeq ($(NAV_WPE),oui)
SOURCES += navigateur/vueweb-wpe.c
PAQUETS := wpe-webkit-2.0 wpe-platform-2.0 wpe-platform-headless-2.0
INSTALLER := oui
else
SOURCES += navigateur/vueweb-factice.c
INSTALLER := non
endif
