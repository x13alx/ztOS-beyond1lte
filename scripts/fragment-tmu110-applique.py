#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14
# (shell 11, vague 2, lot 1). Notre code.
"""Pose TMU110 (point critique du TMU à 110 °C, décision de x13alx du 2026-12-14)
dans scripts/build-boot-b1lte.sh, pour le shell 1 (fichier carrefour : ce
script ne s'applique qu'à la demande du shell 1).

Usage : fragment-tmu110-applique.py BUILD_BOOT FRAGMENT

  BUILD_BOOT : scripts/build-boot-b1lte.sh (modifié sur place)
  FRAGMENT   : scripts/fragment-socle-build-boot.sh (d'où viennent les trois
               fonctions choix_tmu110, critique_tmu110, controle_dtb_tmu110)

Ce qu'il pose (fragment, point 11) :
  1. les trois fonctions, dans le bloc « # >>> tmu » ... « # <<< tmu » ;
  2. controle_dtb_tmu attend la valeur de critique_tmu110 "${T110:-0}" au
     lieu de 115000 en dur (les bancs qui rejouent la fonction sans T110
     gardent donc 115000) ;
  3. le choix T110 après celui du TMU (TMU110 vide = 1 avec TMU=1) ;
  4. l'inclusion de exynos9820-beyond1lte-tmu-110.dtsi après celle du TMU ;
  5. le contrôle de l'inclusion dans la partie root, et controle_dtb_tmu110
     après controle_dtb_tmu.
Tout ou rien : chaque texte cherché doit être là une fois, sinon rien n'est
écrit. Idempotent (marque « TMU110 (décision de x13alx) »).
"""
from pathlib import Path
import re
import sys

MARK = 'TMU110 (décision de x13alx'
bb, frag = Path(sys.argv[1]), Path(sys.argv[2])
s = bb.read_text()
if MARK in s:
    sys.exit(0)

f = frag.read_text()
m = re.search(r'^# choix_tmu110 VALEUR TM .*?^}\n# critique_tmu110 .*?\n.*?^# controle_dtb_tmu110 .*?^}\n', f, re.S | re.M)
if not m:
    sys.exit('fragment-tmu110 : fonctions introuvables dans ' + str(frag))
FUNCS = '# ' + MARK + ', 2026-12-14 : scripts/fragment-socle-build-boot.sh, point 11\n' + m.group(0)

edits = [
    ('# <<< tmu\n', FUNCS + '# <<< tmu\n'),
    ('\t\t\t[ "$(fdtget -t u "$b" $z/trips/$zone-critique temperature 2>/dev/null)" = 115000 ] &&\n',
     '\t\t\t[ "$(fdtget -t u "$b" $z/trips/$zone-critique temperature 2>/dev/null)" = "$(critique_tmu110 "${T110:-0}")" ] &&\n'),
    ('{ echo "tmu : $z absent ou différent (capteur $id, relevé 1 s, critique 115 °C)" >&2; return 1; }\n',
     '{ echo "tmu : $z absent ou différent (capteur $id, relevé 1 s, critique $(critique_tmu110 "${T110:-0}") m°C)" >&2; return 1; }\n'),
    ('else echo "TMU du SoC sans pilote (TMU=0) : zthermal seul"; fi\n',
     'else echo "TMU du SoC sans pilote (TMU=0) : zthermal seul"; fi\n'
     '# ' + MARK + ') : TMU110 vide = 1 avec TMU=1 ; TMU110=0 garde 115 °C\n'
     'T110=$(choix_tmu110 "${TMU110-}" "$TM") || exit 1\n'
     'if [ "$T110" = 1 ]; then echo "TMU110=1 : point critique des cinq zones à 110 °C (sous l\'arrêt matériel de S-Boot, 113,1 °C)"\n'
     'elif [ "$TM" = 1 ]; then echo "TMU110=0 : point critique à 115 °C (retour en arrière demandé)"; fi\n'),
    ('[ "$TM" = 0 ] || printf \'#include "exynos9820-beyond1lte-tmu.dtsi"\\n\' >> "$E/$DTS"\n',
     '[ "$TM" = 0 ] || printf \'#include "exynos9820-beyond1lte-tmu.dtsi"\\n\' >> "$E/$DTS"\n'
     '[ "$T110" = 0 ] || printf \'#include "exynos9820-beyond1lte-tmu-110.dtsi"\\n\' >> "$E/$DTS"\n'),
    ('\tgrep -qx "#include \\"exynos9820-beyond1lte-tmu.dtsi\\"" "$E/$DTS" ||\n'
     '\t\t{ echo "root : exynos9820-beyond1lte-tmu.dtsi non inclus" >&2; exit 1; }\n',
     '\tgrep -qx "#include \\"exynos9820-beyond1lte-tmu.dtsi\\"" "$E/$DTS" ||\n'
     '\t\t{ echo "root : exynos9820-beyond1lte-tmu.dtsi non inclus" >&2; exit 1; }\n'
     '\tif [ "$T110" = 1 ]; then\n'
     '\t\tgrep -qx "#include \\"exynos9820-beyond1lte-tmu-110.dtsi\\"" "$E/$DTS" ||\n'
     '\t\t\t{ echo "root : exynos9820-beyond1lte-tmu-110.dtsi non inclus (TMU110=1)" >&2; exit 1; }\n'
     '\telse\n'
     '\t\tgrep -q "exynos9820-beyond1lte-tmu-110.dtsi" "$E/$DTS" && { echo "root : tmu-110 inclus avec TMU110=0" >&2; exit 1; }\n'
     '\tfi\n'),
    ('DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_tmu "$DTB" "$TM" || exit 1\n',
     'DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_tmu "$DTB" "$TM" || exit 1\n'
     'DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_tmu110 "$DTB" "$T110" "$TM" || exit 1\n'),
]
for old, new in edits:
    if s.count(old) != 1:
        sys.exit('fragment-tmu110 : %d occurrence(s) au lieu de 1 dans %s : %s'
                 % (s.count(old), bb, old.splitlines()[0]))
    s = s.replace(old, new)
bb.write_text(s)
