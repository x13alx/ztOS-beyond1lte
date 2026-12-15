#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 22 : essai rapide du lot Fichiers et Store, pour
# scripts/tests-rapides.sh (fragment scripts/tests-rapides.d/s22.liste).
#   1. les tests de applis/fichiers (natif, gcc, ASan et UBSan, ~12 s) ;
#   2. les tests du modèle du Store (banc natif du shell 3 : glib, gio ; 1 s) ;
#   3. l'essai du fragment de couche du magasin sur de fausses racines (1 s).
# Les contrôles des correctifs 2200 à 2202 passent par
# test-ztmetro-patches.sh (scripts/ztmetro-controles.d/220*.sh).
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ok=0 ko=0
if bash "$SRC/applis/fichiers/tests/lance.sh"; then ok=$((ok + 1)); echo "OK  applis/fichiers"; else ko=$((ko + 1)); echo "KO  applis/fichiers"; fi
# l'appli Fichiers entière (cœur, pièces communes, rendus PNG) par le Makefile du socle
if bash "$SRC/scripts/banc-natif.sh" applis fichiers check-fichiers > /dev/null 2>&1; then ok=$((ok + 1)); echo "OK  applis/fichiers par le Makefile (rendus)"; else ko=$((ko + 1)); echo "KO  applis/fichiers par le Makefile (rendus)"; fi
if bash "$SRC/applis/magasin/tests/lance.sh"; then ok=$((ok + 1)); echo "OK  applis/magasin, modèle"; else ko=$((ko + 1)); echo "KO  applis/magasin, modèle"; fi
# le Store entier (écran, rendus) par le Makefile commun
if bash "$SRC/scripts/banc-natif.sh" applis magasin check-magasin > /dev/null 2>&1; then ok=$((ok + 1)); echo "OK  applis/magasin par le Makefile (rendus)"; else ko=$((ko + 1)); echo "KO  applis/magasin par le Makefile (rendus)"; fi
if bash "$SRC/applis/magasin/tests/test-image.sh"; then ok=$((ok + 1)); echo "OK  applis/magasin, fragment de couche"; else ko=$((ko + 1)); echo "KO  applis/magasin, fragment de couche"; fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
