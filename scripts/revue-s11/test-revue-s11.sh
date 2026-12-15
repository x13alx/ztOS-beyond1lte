#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14, ztOS 0.6
#
# test-revue-s11 : la revue croisée du socle du shell 11 par le shell 13
# (vague 2, lot 3 ; docs/versions/06-s13-pret.md, « Revue du shell 11 »).
# Ce banc ne modifie RIEN : il lit les fichiers du shell 11 dans un dossier
# donné (une copie de origin/06-s11-socle) et montre chaque défaut trouvé à
# la lecture. Une ligne « DEFAUT » par défaut encore présent, « corrige »
# quand il ne l'est plus. Code 1 s'il reste un défaut.
#
#   bash scripts/revue-s11/test-revue-s11.sh DOSSIER
#   (DOSSIER : git archive origin/06-s11-socle | tar -x -C DOSSIER)
set -u
D=${1:?usage : test-revue-s11.sh DOSSIER (copie de origin/06-s11-socle)}
ZR=$D/kernel/beyond1lte/rtc/zrtc-b1lte.c
ZA=$D/kernel/beyond1lte/zacpm-b1lte.sh
CF=$D/kernel/beyond1lte/cpufreq/zt_cpufreq_exynos9820.c
G3=$D/kernel/beyond1lte/cpufreq/zt_g3d_exynos9820.c
TT=$D/scripts/test-tmu-b1lte.sh
TD=$D/kernel/beyond1lte/exynos9820-beyond1lte-tmu.dtsi
ZS=$D/devices/samsung-beyond1lte/overlay/usr/local/sbin/zsocle-b1lte
for f in "$ZR" "$ZA" "$CF" "$G3" "$TT" "$TD" "$ZS"; do
	[ -f "$f" ] || { echo "absent : $f"; exit 2; }
done
nd=0 nc=0
defaut() { echo "DEFAUT  $*"; nd=$((nd + 1)); }
corrige() { echo "corrige $*"; nc=$((nc + 1)); }

# R1 : zrtc-b1lte attend que le verrou de zacpm-b1lte soit libre, sans
# jamais le prendre : zacpm-b1lte peut commencer pendant une opération de
# zrtc (plusieurs messages), sur la même file (canal 2).
v=$(sed -n '/^static int zr_verrou(/,/^}/p' "$ZR")
if grep -q 'vfs_path_lookup' <<<"$v" && ! grep -qE 'vfs_mkdir|kern_path_create|filp_open' <<<"$v"; then
	defaut "R1 zr_verrou (zrtc-b1lte.c) : verrou de zacpm-b1lte attendu, jamais pris"
else corrige "R1"; fi

# R2 : les numéros de séquence ne séparent pas les deux appelants
if grep -q '^#define ZR_SEQ_MIN	48' "$ZR" && grep -q 'SEQ=$((SEQ % 63 + 1))' "$ZA"; then
	defaut "R2 numéros de séquence : zrtc 48 à 63, zacpm 1 à 63 (SEQ % 63 + 1) : recouvrement"
else corrige "R2"; fi

# R3 : zacpm-b1lte ne regarde pas zrtc-b1lte
if ! grep -q 'zrtc' "$ZA"; then
	defaut "R3 zacpm-b1lte.sh ne tient aucun compte de zrtc-b1lte (aucune mention)"
else corrige "R3"; fi

# R4 : en ecrire=0, la fréquence « courante » est la demandée, pas celle du PLL
t=$(sed -n '/^static int zt_target_index(/,/^}/p' "$CF")
if grep -A3 'if (!READ_ONCE(ecrire)) {' <<<"$t" | grep -q 'c->cur = khz;'; then
	defaut "R4 zt_target_index (cpufreq) : en ecrire=0, cur = la demande ; après ecrire=1, une demande égale à cur n'est pas envoyée (cœur cpufreq)"
else corrige "R4"; fi
t=$(sed -n '/^static int zt_g3d_set_rate(/,/^}/p' "$G3")
if grep -A3 'if (!READ_ONCE(ecrire)) {' <<<"$t" | grep -q 'g->cur = khz;'; then
	defaut "R4b zt_g3d_set_rate (G3D) : même chose (le cache de l'horloge)"
else corrige "R4b"; fi

# R5 : le piège E9 « passif en plus sur LITTLE » ne s'applique plus au dtsi
p=$(grep -F 'little-passif { temperature' "$TT" | head -n 1)
if [ -n "$p" ] && cmp -s <(sed "$p" "$TD") "$TD"; then
	defaut "R5 test-tmu-b1lte.sh E9 : le piège « little-passif » n'a plus d'effet (étiquette little_critique: ajoutée) ; le contrôle n'est plus éprouvé sur ce point"
else corrige "R5"; fi

# R6 : la pièce dvfs se charge avec ecrire=0 (valeur au démarrage), le
# témoin est persistant, et zacpm-b1lte refuse alors tout : zgov ne peut
# plus ralentir (niveau HARD de zthermal), le refroidissement passif du
# noyau est simulé
if grep -q 'dvfs) echo "zt_cpufreq_exynos9820 zt_g3d_exynos9820"' "$ZS" &&
   grep -q '^static bool ecrire;' "$CF" && ! grep -qE 'ecrire=1' "$ZS"; then
	defaut "R6 zsocle-b1lte : dvfs chargé avec ecrire=0 à chaque démarrage (témoin persistant) ; zgov coupé par le verrou ; ralentissement passif simulé, sans avertissement à l'écran"
else corrige "R6"; fi

# R7 : retrait de zt-g3d alors que panfrost tient l'horloge
r=$(sed -n '/^static void zt_g3d_remove(/,/^}/p' "$G3")
if grep -q 'of_changeset_revert' <<<"$r" && ! grep -qE 'try_module_get|__module_get|driver' <<<"$r"; then
	defaut "R7 zt_g3d_remove : rmmod possible avec panfrost lié (horloge et nœud retirés sous lui)"
else corrige "R7"; fi

echo "test-revue-s11 : $nd défaut(s), $nc corrigé(s)"
echo "== $nc OK, $nd KO"
[ "$nd" = 0 ]
