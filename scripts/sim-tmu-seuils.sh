#!/bin/bash
# sim-tmu-seuils.sh : les seuils du TMU tels que S-Boot les laisse, lus avec
# la calibration de CHAQUE capteur de ce téléphone (lot F du socle, docs/
# versions/06-socle.md section 21). Aucune écriture : un calcul sur le relevé
# du 2026-12-14 (docs/materiel/releves-06-preparatifs.md, « Registres du TMU
# tels que S-Boot les a laissés »), avec les formules du pilote de Samsung,
# relues en entier :
#   Samsung a412cfaf8, drivers/thermal/samsung/exynos_tmu.c
#     l.131-152  TRIMINFO(p) = p * 4 ; THD_TEMP(p) = 0xD0 + p * 0x50 ;
#                INTEN(p) = 0xF0 + p * 0x50 ;
#     l.314-340  temp_to_code_with_sensorinfo : (T - 25) * (c85 - c25) / 60
#                + c25, T bornée à 10..125 ;
#     l.432-520  exynos98X0_tmu_initialize : le n-ième point non passif, du
#                plus haut au plus bas, dans le mot THD_TEMP + (n / 2) * 4, au
#                décalage 16 si n est pair (palier 7 - n), 0 sinon ; seuil
#                descendant au même endroit + 0x10 ;
#     l.546-578  tmu_irqs_enable : palier 7 = bit 7 de INTEN ;
#     l.522-532  CONTROL bit 12 THERM_TRIP_EN.
# Notre pilote en service (kernel/beyond1lte/tmu/zt_tmu_exynos9820.c) lit la
# température avec la même formule inverse ; les points de nos zones sont
# lus dans kernel/beyond1lte/exynos9820-beyond1lte-tmu.dtsi.
# Dans WSL (Python), moins d'une seconde. Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-14.
#
#   bash scripts/sim-tmu-seuils.sh
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DT=$R/kernel/beyond1lte/exynos9820-beyond1lte-tmu.dtsi
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

# points critiques de nos zones (en m°C), lus dans l'arbre
crit=$(awk '/-thermal {/ {z=$1; sub(/-thermal/, "", z)} /temperature =/ {t=$3} /type = "critical"/ {gsub(/[<>;]/, "", t); print z ":" t}' "$DT" | tr '\n' ' ')
[ "$crit" = "big:115000 mid:115000 little:115000 g3d:115000 isp:115000 " ] && ok "arbre : point critique 115 °C dans les cinq zones" || ko "arbre : $crit"

O=$(mktemp) || exit 1
trap 'rm -f -- "${O:?}"' EXIT
python3 -I - "$crit" > "$O" <<'PY'
import sys
# --- relevé du 2026-12-14 (docs/materiel/releves-06-preparatifs.md) ---
TRIM = {
    'TOP': [0x0082B51C, 0x0016B51C, 0x001AB51C, 0x0002B31C, 0x0002B51C, 0x0002B51C,
            0x0002B31C, 0x0002B51C, 0x0002B51C, 0x0002B31C, 0x0002B31C],
    'SUB': [0x0082B31B, 0x0016B31B, 0x001AB31B, 0x0002B31B, 0x0002B31B, 0x0002B31B,
            0x0002B11B, 0x0002B31B, 0x0002B31B, 0x0002B31B],
}
THD = {  # mots +0xd0..+0xec, identiques sur tous les capteurs sauf +0xd0 du capteur 0
    'commun': [0x0177016D, 0x01680163, 0x015E0159, 0x0154014F,
               0x0176016C, 0x01670162, 0x015D0158, 0x0153014E],
    ('TOP', 0): 0x0179016D, ('SUB', 0): 0x0178016D,
}
CONTROL = 0x00009503
INTEN0 = 0x00000080   # capteur 0 de chaque bloc ; 0 ailleurs
# zones de la ROM d'origine (06-live.dts l.13505-13621), comme notre pilote
ZONES = [('big', 'TOP', range(6, 11)), ('mid', 'TOP', [5]), ('little', 'TOP', [4]),
         ('g3d', 'SUB', [1, 2, 3, 4, 9]), ('isp', 'SUB', [8])]
# points non passifs de la ROM, zone BIG (06-live.dts l.13629-13709) : du plus
# haut au plus bas, avec l'hystérésis
ROM = [(115, 5), (110, 5), (105, 5), (100, 5), (95, 5), (55, 2), (20, 5)]

def cal(blk, s):
    t = TRIM[blk][s]
    two = bool(TRIM[blk][0] & (1 << 23))
    c25, c85 = t & 0x1ff, (t >> 9) & 0x1ff
    return two, c25, c85

def code_to_t(c, c25, c85):            # exacte (réel)
    return (c - c25) * 60 / (c85 - c25) + 25

def code_to_t_pilote(c, c25, c85):     # entière, comme notre pilote et Samsung
    return (c - c25) * 60 // (c85 - c25) + 25

def t_to_code(t, c25, c85):            # Samsung l.314-340
    t = max(10, min(125, t))
    return (t - 25) * (c85 - c25) // 60 + c25

def paliers(blk, s):
    """{palier: (code montant, code descendant)}, palier 7 à 0"""
    w = list(THD['commun'])
    if (blk, s) in THD:
        w[0] = THD[(blk, s)]
    p = {}
    for n in range(8):
        sh = 16 if n % 2 == 0 else 0
        p[7 - n] = ((w[n // 2] >> sh) & 0x1ff, (w[4 + n // 2] >> sh) & 0x1ff)
    return p

crit = dict(x.split(':') for x in sys.argv[1].split())
print('CONTROL 0x%08x : THERM_TRIP_EN %d, CORE_EN %d' % (CONTROL, CONTROL >> 12 & 1, CONTROL & 1))
print('INTEN capteur 0 : 0x%08x (palier 7 montant seulement)' % INTEN0)
for blk in ('TOP', 'SUB'):
    two, _, _ = cal(blk, 0)
    print('BLOC %s : calibration en %s points' % (blk, 'deux' if two else 'un'))
for z, blk, sensors in ZONES:
    mn = None
    for s in sensors:
        two, c25, c85 = cal(blk, s)
        p = paliers(blk, s)
        lad = ' '.join('%d:%.1f/%.1f' % (k, code_to_t(p[k][0], c25, c85), code_to_t(p[k][1], c25, c85)) for k in range(7, -1, -1))
        t7 = code_to_t(p[7][0], c25, c85)
        mn = t7 if mn is None else min(mn, t7)
        sam = ' '.join('%d' % t_to_code(t, c25, c85) for t, _ in ROM)
        print('CAPTEUR %s %s %d c25=%d c85=%d arret=%.1f paliers(montant/descendant) %s' % (z, blk, s, c25, c85, t7, lad))
        print('SAMSUNG %s %d codes de la ROM (115 110 105 100 95 55 20) : %s ; palier 7 S-Boot %d, Samsung %d'
              % (z, s, sam, p[7][0], t_to_code(115, c25, c85)))
    print('ZONE %s arret_materiel_min=%.1f critique_noyau=%d' % (z, mn, int(crit[z]) // 1000))
# point de contrôle : le capteur 0 du TOP (le seul dont le palier 7 diffère)
two, c25, c85 = cal('TOP', 0)
print('TOP0 palier7=%.2f' % code_to_t(paliers('TOP', 0)[7][0], c25, c85))
PY
sed 's/^/    /' "$O"

grep -q '^CONTROL 0x00009503 : THERM_TRIP_EN 1, CORE_EN 1' "$O" && ok "CONTROL : arrêt matériel (bit 12) déjà mis par S-Boot" || ko "CONTROL"
grep -q '^TOP0 palier7=115.00' "$O" && ok "décodage : palier 7 du capteur 0 du TOP = 115,0 °C exactement (S-Boot calcule avec ce capteur)" || ko "décodage du capteur 0"
n=$(grep -c '^CAPTEUR' "$O")
[ "$n" = 13 ] && ok "treize capteurs des cinq zones décodés avec leur propre calibration" || ko "capteurs : $n"
# le cœur de la question : l'arrêt matériel vient-il avant l'arrêt du noyau ?
while read -r _ z a c; do
	a=${a#*=}; c=${c#*=}
	if awk -v a="$a" -v c="$c" 'BEGIN { exit !(a < c) }'; then
		echo "    => $z : la puce coupe à $a °C, AVANT le noyau ($c °C) : l'arrêt propre du noyau n'a pas lieu"
		echo "ZONE_AVANT $z $a" >> "$O"
	else
		echo "    => $z : la puce coupe à $a °C, après le noyau ($c °C)"
	fi
done < <(grep '^ZONE ' "$O")
avant=$(grep -c '^ZONE_AVANT' "$O")
ok "arrêt matériel avant le point critique du noyau dans $avant zone(s) sur 5 (constat, voir 06-socle.md 21)"
mn=$(grep '^ZONE ' "$O" | sed 's/.*arret_materiel_min=\([0-9.]*\).*/\1/' | sort -n | head -n1)
echo "    => arrêt matériel le plus bas, toutes zones : $mn °C"
awk -v m="$mn" 'BEGIN { exit !(m > 110) }' && ok "un point critique du noyau à 110 °C passerait avant l'arrêt matériel partout ($mn °C)" || ko "110 °C ne suffit pas ($mn °C)"

echo "sim-tmu-seuils : $OK OK, $KO KO"
[ "$KO" = 0 ]
