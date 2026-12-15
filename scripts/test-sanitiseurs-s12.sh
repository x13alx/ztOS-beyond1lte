#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14
#
# test-sanitiseurs-s12 : le code C du shell 12 qui tourne en espace
# utilisateur, sous AddressSanitizer et UndefinedBehaviorSanitizer (suite 1 :
# « ASan/UBSan et ThreadSanitizer sur ton code C ») : le démon de veille
# zveille (kernel/beyond1lte/veille/zveille.c, par test-zveille-demon) et la
# simulation de la veille profonde (zsommeil-sim, par test-zsommeil).
# ThreadSanitizer : sans objet ici, ces deux programmes n'ont qu'un fil
# (zveille : poll(), signalfd, timerfd, inotify ; vérifié : aucun
# pthread_create). Les modules du noyau ne passent pas par ces outils (KASAN
# et UBSAN du noyau : au BOOT d'essai).
# Fin : « == N OK, N KO ».
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
ok=0 ko=0
export ASAN_OPTIONS="detect_leaks=1:abort_on_error=0:halt_on_error=1"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=1"
F="-fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined -g -O1"
for t in test-zveille-demon-b1lte test-zsommeil-b1lte; do
	out=$(ZV_CFLAGS="$F" bash "scripts/$t.sh" 2>&1); rc=$?
	r=$(grep -c -E "ERROR: AddressSanitizer|ERROR: LeakSanitizer|runtime error:" <<< "$out")
	# les options doivent avoir été prises (sinon l'essai ne prouve rien)
	grep -q "(compilé avec : -fsanitize=address,undefined" <<< "$out" || { ko=$((ko + 1)); echo "KO  $t : options ASan non prises"; continue; }
	if [ "$rc" = 0 ] && [ "$r" = 0 ]; then
		ok=$((ok + 1)); echo "OK  $t sous ASan et UBSan : $(tail -1 <<< "$out")"
	else
		ko=$((ko + 1)); echo "KO  $t sous ASan et UBSan : code $rc, $r rapport(s)"
		grep -E -A10 "ERROR: |runtime error:|^ *KO" <<< "$out" | head -30
	fi
done
if grep -q "pthread_create" kernel/beyond1lte/veille/zveille.c kernel/beyond1lte/veille/test/zsommeil-sim.c; then
	ko=$((ko + 1)); echo "KO  un fil de plus est apparu : passer ThreadSanitizer"
else
	ok=$((ok + 1)); echo "OK  un seul fil (aucun pthread_create) : ThreadSanitizer sans objet"
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
