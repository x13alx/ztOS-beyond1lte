#!/bin/bash
# sim-socle-w4d.sh : simulation de W4d (gpa0-1 en interruption externe pour
# le PMIC S2MPS19) avec les vraies fonctions de pinctrl-exynos.c de 7.3.7,
# extraites sans modification (docs/versions/06-socle.md, section 17.5).
# Dans WSL, quelques secondes. Variable : ZT_K.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
P=$K/drivers/pinctrl/samsung/pinctrl-exynos.c
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

# extraction : la structure, puis chaque fonction de sa signature à la
# première accolade fermante en colonne 0
awk '/^struct exynos_irq_chip \{/{f=1} f{print} f&&/^};/{exit}' "$P" > "$T/x.c"
for fn in to_exynos_irq_chip exynos_irq_mask exynos_irq_ack exynos_irq_unmask exynos_irq_set_type exynos_irq_request_resources; do
	awk -v n="$fn" '$0 ~ "^static .*[ *]" n "\\(" {f=1} f{print} f&&/^}/{exit}' "$P" > "$T/f"
	[ -s "$T/f" ] || { ko "fonction $fn introuvable"; exit 1; }
	cat "$T/f" >> "$T/x.c"
done
gcc -std=gnu11 -Wall -O1 -DPINCTRL_C="\"$T/x.c\"" -o "$T/sim" "$R/scripts/sim-socle/sim-w4d.c" 2> "$T/cc"
[ -x "$T/sim" ] && ok "vraies fonctions de pinctrl-exynos.c compilées ($(grep -c 'warning:' "$T/cc") avertissement(s))" || { ko "compilation"; head -n 30 "$T/cc"; exit 1; }

# GPA0CON, ECON, EMASK de départ : les autres broches portent des valeurs
# quelconques, pour voir toute écriture collatérale
for s in "deja 0x1234f0f5 0x76543201 0xfffffffe" "entree 0x1234f005 0x76543271 0xffffffff"; do
	set -- $s
	"$T/sim" "$2" "$3" "$4" > "$T/o.$1" || { ko "$1 : la simulation s'arrête"; continue; }
	sed 's/^/    /' "$T/o.$1"
	f=$(grep '^== fin' "$T/o.$1")
	con=$(awk '{print $7}' <<<"$f"); econ=$(awk '{print $9}' <<<"$f"); em=$(awk '{print $11}' <<<"$f")
	[ "$(( (con ^ $2) & ~0xf0 ))" = 0 ] && [ "$(( (con >> 4) & 0xf ))" = 15 ] &&
		ok "$1 : GPA0CON : seul le champ de gpa0-1 (bits 7:4) change, = 0xf (EINT)" || ko "$1 : GPA0CON $con"
	[ "$(( (econ ^ $3) & ~0xf0 ))" = 0 ] && [ "$(( (econ >> 4) & 0xf ))" = 0 ] &&
		ok "$1 : EINT_CON (0x15850700) : seul gpa0-1 change, = 0 (niveau bas)" || ko "$1 : ECON $econ"
	[ "$(( (em ^ $4) & ~2 ))" = 0 ] && [ "$(( em & 2 ))" = 0 ] &&
		ok "$1 : EINT_MASK (0x15850900) : seul le bit 1 est effacé (démasqué)" || ko "$1 : EMASK $em"
	a=$(grep '^W' "$T/o.$1" | awk '{print $2}' | sort -u | tr '\n' ' ')
	[ "$a" = "0x15850000 0x15850700 0x15850900 0x15850a00 " ] &&
		ok "$1 : adresses écrites : GPA0CON, EINT_CON, EINT_MASK, EINT_PEND (acquittement, 0x2) seulement" || ko "$1 : adresses $a"
	grep '0x15850a00' "$T/o.$1" | grep -qv -- '-> 0x00000002' && ko "$1 : PEND autre que 0x2" || true
done
echo "sim-socle-w4d : $OK OK, $KO KO"
[ "$KO" = 0 ]
