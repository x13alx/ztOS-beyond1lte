#!/bin/bash
# revue-s13-pdo.sh : banc de la revue croisée du shell 11 sur le pilote de la
# prise du shell 13 (kernel/beyond1lte/prise/max77705-prise-b1lte.c), défaut
# R13-1 de docs/versions/06-s11-pret.md. Écrit pour ztOS beyond1lte par x13alx,
# avec Claude (Anthropic), 2026-12-14. Dans WSL. Ne modifie aucun fichier du
# shell 13 : il extrait du pilote les macros des offres PD et zp_pdo_in_ma,
# telles quelles, et les fait tourner sur des offres qu'une source hostile ou
# défaillante peut annoncer.
#
#   bash scripts/revue-s13-pdo.sh [PILOTE]
#
# PILOTE : le fichier .c du pilote de la prise (défaut : celui de ce dépôt,
# sinon celui de origin/06-s13-max77705 tiré par git show).
#
# Ce qu'il montre : zp_choix (l.688) appelle zp_pdo_in_ma sur l'offre EN COURS
# (p->sel), que zp_sel_fixe (l.621-623) ne vérifie que par son type « fixe »,
# pas par zp_pdo_ok (5 à 9 V). Une offre fixe à 0 mV divise par zéro dans le
# noyau (oops dans le fil du tour, verrou p->lock jamais rendu) ; une offre
# fixe à 20 V passe telle quelle au chargeur comme tension de la source.
# Correction proposée (au shell 13) : zp_sel_fixe exige zp_pdo_ok.
# Code de sortie : 0 si le défaut n'est plus là, 1 s'il est montré.
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
P=${1:-$R/kernel/beyond1lte/prise/max77705-prise-b1lte.c}
[ -f "$P" ] || { echo "pilote de la prise introuvable : $P"; exit 2; }

{
	echo '#include <stdio.h>'
	echo '#include <stdint.h>'
	echo '#include <signal.h>'
	echo '#include <stdlib.h>'
	echo 'typedef uint32_t u32;'
	echo '#define min3(a, b, c) ((a) < (b) ? ((a) < (c) ? (a) : (c)) : ((b) < (c) ? (b) : (c)))'
	grep -E '^#define (ZP_PDO_FIXE|ZP_PDO_MV|ZP_PDO_MA|ZP_PD_MW|ZP_PD_MA_MAX|ZP_PD_MV_MAX)\b' "$P"
	sed -n '/^static bool zp_pdo_ok(u32 p)$/,/^}$/p' "$P"
	sed -n '/^static int zp_pdo_in_ma(u32 p)$/,/^}$/p' "$P"
	cat <<'C'
static void fpe(int s) { (void)s; printf("SIGFPE : division par zéro (dans le noyau : oops)\n"); exit(1); }
int main(int argc, char **argv)
{
	u32 o = (u32)strtoul(argv[1], NULL, 0);

	signal(SIGFPE, fpe);
	(void)argc;
	printf("offre 0x%08x : fixe %d, %d mV, %d mA, zp_pdo_ok %d ; ", o, ZP_PDO_FIXE(o), ZP_PDO_MV(o), ZP_PDO_MA(o), zp_pdo_ok(o));
	fflush(stdout);
	printf("zp_pdo_in_ma = %d mA\n", zp_pdo_in_ma(o));
	return 0;
}
C
} > "$T/t.c"
gcc -O0 -o "$T/t" "$T/t.c" 2> "$T/cc" || { echo "compilation : $(head -n 5 "$T/cc")"; exit 2; }

# fixe 5 V 3 A (normal) ; fixe 0 mV 3 A ; fixe 0 mV 0 mA ; fixe 20 V 3 A
d=0
for o in 0x0001912c 0x0000012c 0x00000000 0x0006412c; do
	"$T/t" "$o"; rc=$?
	[ $rc = 0 ] || d=1
done
# la garde de l'offre en cours : zp_sel_fixe vérifie-t-il zp_pdo_ok ?
if sed -n '/^static bool zp_sel_fixe(struct zp \*p)$/,/^}$/p' "$P" | grep -q 'zp_pdo_ok'; then
	echo "zp_sel_fixe vérifie zp_pdo_ok : l'offre en cours est bornée à 5-9 V"
else
	echo "DÉFAUT R13-1 : zp_sel_fixe ne vérifie que le type « fixe » ; zp_choix et zp_source_mv prennent l'offre en cours sans zp_pdo_ok"
	d=1
fi
exit $d
