#!/bin/bash
# revue-s26-verrou : la revue croisée du shell 26 (vague 2, lot 3) sur le
# verrouillage de ztMETRO, montrée sur un arbre corrigé (b05e159 + une série).
# Lecture seule, sans root, quelques secondes. Ce n'est pas un essai de
# non-régression : il dit, pour chaque défaut relevé, s'il est encore là
# (« PRÉSENT ») ou corrigé (« CORRIGÉ »), avec la ligne. Code 1 si un défaut
# est présent. Détail : docs/versions/06-s26-pret.md, « Revue du shell 4 ».
#
#   scripts/revue-s26-verrou.sh [ARBRE]   (défaut : scripts/banc-natif.sh arbre)
#
# Deuxième passe (2026-12-14, suite 1, après le 0418 du shell 4) : le banc ne
# juge plus sur la seule présence du repli « falling back to swipe » (toujours
# là, à bon droit, pour un téléphone sans code) mais sur ce qui ferme le trou :
# le témoin PC_SET_MARK lu par pc_needed et par pc_verdict (R1), la couverture
# de l'appel levée par le rapport du modem (R2), et R2b, le cas où ce rapport
# manque (zmodemd arrêté pendant l'appel).
# Écrit pour ztOS beyond1lte, 2026-12-14.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
A=${1:-$(bash "$SRC/scripts/banc-natif.sh" arbre 2>/dev/null | tail -1)}
Z=$A/ztmetro.c
[ -f "$Z" ] || { echo "revue-s26-verrou : pas d'arbre corrigé ($A)"; exit 2; }
present=0
dit() {	# dit ÉTAT DESCRIPTION
	echo "$1  $2"
	[ "$1" = PRÉSENT ] && present=$((present + 1))
	return 0
}
fonction() {	# fonction NOM : le corps de la fonction C NOM
	awk -v n="$1" '$0 ~ "^static [a-z_ ]+\\*?" n "\\(" && $0 !~ /;$/ {p = 1} p {print} p && /^}/ {exit}' "$Z"
}

# R1 : le code échouait ouvert (pc_needed faux sans réponse fraîche du démon,
# et pc_verdict qui ouvrait sans réponse). Corrigé si un témoin hors du démon
# fait demander le pavé, et si pc_verdict ne tombe sur lock_open qu'après lui.
besoin=$(fonction pc_needed)
verdict=$(fonction pc_verdict)
if grep -q 'PC_SET_MARK' "$Z" && grep -q 'pc_mark()' <<<"$besoin" &&
		awk '/pc_mark\(\) && strcmp\(code, "not-set"\)/ {m = 1} /lock_open\(server\);/ && m {ok = 1} END {exit !ok}' <<<"$verdict"; then
	dit CORRIGÉ "R1 : un code posé (témoin $(sed -n 's/^#define PC_SET_MARK[[:space:]]*//p' "$Z")) fait toujours demander le pavé ; seul « ok » ouvre (pc_needed, pc_verdict)"
else
	dit PRÉSENT "R1 : sans réponse fraîche du démon du code, un balayage ouvre sans PIN (lignes $(grep -n 'falling back to swipe' "$Z" | cut -d: -f1 | tr '\n' ' '))"
fi

# R2 : l'appel par-dessus le verrou survivait à la fin de l'appel sans
# « call_screen end ». Corrigé si le rapport du modem sans appel lève la
# couverture (modem_read).
modem=$(fonction modem_read)
if grep -q 'call_over_lock' <<<"$modem" && grep -qE 'call_cover_end\(server\)|call_over_lock = false' <<<"$modem"; then
	dit CORRIGÉ "R2 : un rapport du modem sans appel lève la couverture du Téléphone (modem_read)"
	# R2b : et quand le rapport manque (zmodemd arrêté ou mort pendant l'appel) ?
	if grep -q 'if (f && !any_call' <<<"$modem"; then
		dit PRÉSENT "R2b (basse) : zmodemd planté pendant un appel et pas relancé (rapport figé sur l'appel, ou absent : « if (f && !any_call ») : la couverture reste ; un arrêt franc (publie_panne) ou une relance la lèvent"
	else
		dit CORRIGÉ "R2b : sans rapport du modem, la couverture tombe aussi"
	fi
else
	dit PRÉSENT "R2 : call_over_lock ne retombe qu'avec « call_screen end » ou la fin de ztphone (lignes $(grep -n 'call_over_lock = ' "$Z" | cut -d: -f1 | tr '\n' ' '))"
fi

# R3 (mineur) : le titre et l'artiste d'un lecteur, traduits comme des clés.
if fonction lock_media_paint | grep -q 'draw_text(cr, server->media_title'; then
	dit PRÉSENT "R3 : le titre du lecteur est traduit comme une clé (lock_media_paint, draw_text fait zt_tr)"
else
	dit CORRIGÉ "R3 : le titre et l'artiste du lecteur sont dessinés tels quels"
fi

echo "== revue du verrou : $present défaut(s) présent(s)"
[ "$present" = 0 ]
