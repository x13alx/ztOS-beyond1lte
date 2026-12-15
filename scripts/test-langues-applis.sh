#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 3 : l'essai des langues de applis/. KO dès qu'une phrase
# d'une appli n'a pas sa traduction française ou allemande (table du cœur,
# de commun/ ou de l'appli), ou qu'une table d'appli n'est pas enregistrée.
# Lecture statique, une seconde ; détail : scripts/langues-applis.py.
# Tables du cœur : l'arbre corrigé du banc (scripts/banc-natif.sh arbre) ; à
# défaut, celui donné par ZTMETRO.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
A=${ZTMETRO:-$(bash "$SRC/scripts/banc-natif.sh" arbre 2>/dev/null | tail -1)}
if [ ! -f "$A/core/ztlang-fr.h" ]; then
	echo "AV  pas d'arbre ztMETRO corrigé (scripts/banc-natif.sh installer, ou ZTMETRO=) : langues non essayées"
	echo "== 0 OK, 0 KO, 1 AV"
	exit 0
fi
exec python3 "$SRC/scripts/langues-applis.py" "$A" "$SRC/applis" "$@"
