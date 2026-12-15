#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14
#
# test-cpuidle-s2idle : banc du correctif de la veille légère
# (scripts/patch-cpuidle-s2idle.py), écrit après le défaut trouvé le
# 2026-12-14 dans sa première forme (12 décembre) : un pilote cpuidle
# enregistré au démarrage sur les huit cœurs, qui empêchait zrepos-b1lte de
# se charger (C2 bloqué). Ce banc garde ce défaut fermé. 0.6, shell 12
# (docs/versions/06-journal-s12.md, vague 2, lot 1). Sans téléphone.
#
#   A le correctif ne touche que kernel/sched/idle.c : rien sous
#     drivers/cpuidle, aucun cpuidle_register, aucun état ni drapeau cpuidle ;
#     l'interrupteur zt_veille naît à 0 ; deux points d'appel, chacun
#     derrière idle_should_enter_s2idle() et l'interrupteur ;
#   B appliqué à une copie de kernel/ de 7.3.7 : une fois, sans effet la
#     deuxième ; refus d'un fichier qui n'est pas celui attendu ;
#   C le lanceur de zrepos-b1lte (qui renonce si un pilote cpuidle est déjà
#     là) : le correctif n'en enregistre aucun, donc il se charge comme avant ;
#   D le fichier corrigé compilé (build_policy.c, qui inclut idle.c) avec la
#     commande exacte de la construction, vers /dev/null, si l'arbre est là.
# Variables : LINUX (sources propres), KB (arbre de construction avec out-b1).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
P=$SRC/scripts/patch-cpuidle-s2idle.py
ZR=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zrepos-b1lte
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
KB=${KB:-$HOME/src/b1-build/linux-7.3.7}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }

# A
vrai "A1 un seul fichier visé : kernel/sched/idle.c" \
	test "$(grep -oE "'[a-z/]+\.c'" "$P" | sort -u | paste -sd' ')" = "'kernel/sched/idle.c'"
vrai "A2 rien de cpuidle-psci ni de pilote : ni cpuidle_register, ni CPUIDLE_FLAG, ni state_count dans le code ajouté" \
	bash -c '! sed -n "/^FONC = /,/^\x27\x27\x27$/p" "$1" | grep -qE "cpuidle_register|CPUIDLE_FLAG|state_count|drv->states"' _ "$P"
vrai "A3 interrupteur né à 0 (static bool, core_param 0644)" \
	bash -c 'grep -q "^static bool zt_veille __read_mostly;" "$1" && grep -q "^core_param(zt_veille, zt_veille, bool, 0644);" "$1"' _ "$P"
vrai "A4 la fonction sort tout de suite hors s2idle ou sans l'interrupteur" \
	grep -qF 'if (!idle_should_enter_s2idle() || !READ_ONCE(zt_veille))' "$P"

# B
if [ -f "$LINUX/kernel/sched/idle.c" ] && command -v python3 >/dev/null; then
	mkdir -p "$T/k/kernel/sched"; cp "$LINUX"/kernel/sched/*.[ch] "$T/k/kernel/sched/"
	vrai "B1 appliqué à 7.3.7" python3 -I "$P" "$T/k"
	cp "$T/k/kernel/sched/idle.c" "$T/idle1.c"
	vrai "B2 deuxième passage sans effet" bash -c 'python3 -I "$1" "$2" && cmp -s "$3" "$2/kernel/sched/idle.c"' _ "$P" "$T/k" "$T/idle1.c"
	vrai "B3 deux points d'appel : cœur sans pilote, cœur sans état s2idle" \
		test "$(grep -c 'if (zt_veille_s2idle())' "$T/idle1.c")" = 2
	vrai "B4 ajouts seulement (aucune ligne de 7.3.7 retirée)" \
		test "$(diff "$LINUX/kernel/sched/idle.c" "$T/idle1.c" | grep -c '^<')" = 0
	mkdir -p "$T/x/kernel/sched"; echo "autre" > "$T/x/kernel/sched/idle.c"
	vrai "B5 fichier inattendu : refus" bash -c '! python3 -I "$1" "$2" 2>/dev/null' _ "$P" "$T/x"
else SAUTE "B sources de 7.3.7 absentes ($LINUX)"; fi

# C
vrai "C1 zrepos-b1lte renonce seulement si un pilote cpuidle est déjà là (current_driver)" \
	grep -q 'un pilote cpuidle est deja la' "$ZR"
vrai "C2 le correctif n'enregistre aucun pilote : current_driver reste « none », zrepos se charge" \
	bash -c '! sed -n "/^FONC = /,$p" "$1" | grep -v "^#" | grep -q "cpuidle_register("' _ "$P"

# D
CMD=$KB/out-b1/kernel/sched/.build_policy.o.cmd
if [ -f "$CMD" ] && [ -d "$T/k/kernel/sched" ] && command -v aarch64-linux-gnu-gcc >/dev/null; then
	c=$(sed -n '1s/^savedcmd_[^ ]* := //p' "$CMD" | sed -e 's#-Wp,-MMD,[^ ]*##' -e 's# -o [^ ]*# -o /dev/null#' \
		-e "s#[^ ]*kernel/sched/build_policy.c#$T/k/kernel/sched/build_policy.c#")
	if (cd "$KB/out-b1" && sh -c "$c -I../kernel/sched" > "$T/cc.txt" 2>&1) && ! grep -q 'idle.c.*warning' "$T/cc.txt"; then
		OK "D build_policy.c (idle.c corrigé) compilé, sans avertissement dans idle.c"
	else KO "D compilation"; head -20 "$T/cc.txt"; fi
else SAUTE "D arbre de construction absent ($KB/out-b1)"; fi

echo "== $ok OK, $ko KO${saute:+, $saute sautés}"
[ "$ko" = 0 ]
