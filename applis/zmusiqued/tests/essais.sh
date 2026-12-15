#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS, applis/zmusiqued : les bancs du démon de lecture qui ne sont pas des
# programmes C (ceux-là passent par « make check-zmusiqued ») : le balayage sur
# de vrais fichiers, le socket, MPRIS, la chaîne jusqu'au shell, le vrai moteur.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
#
#   sh applis/zmusiqued/tests/essais.sh DOSSIER_DU_BINAIRE
#   ZTNOTIFYD=…/notifyd/ztnotifyd sh …/essais.sh …     (+ la chaîne jusqu'au shell)
#
# DOSSIER_DU_BINAIRE : là où « make » de applis/ a posé zmusiqued (au banc
# natif : « $(scripts/banc-natif.sh sorties)/../bin »).
#
# Durée : une quarantaine de secondes, dont une vingtaine pour le vrai moteur
# (les morceaux s'y écoulent en temps réel). Sans carte son, sans téléphone,
# sans rien écrire hors de dossiers temporaires. Outils : python3, ffmpeg,
# dbus-run-session, busctl ; playerctl pour la chaîne. Un banc dont l'outil
# manque est dit « sauté », jamais compté bon.

O=${1:?dossier du binaire zmusiqued attendu}
ICI=$(dirname "$0")
echecs=0
sautes=0
export PYTHONDONTWRITEBYTECODE=1

lancer() {
	nom=$1
	shift
	if "$@"; then :; else
		echo "ECHEC : $nom"
		echecs=$((echecs + 1))
	fi
}

sauter() {
	echo "SAUTE : $1"
	sautes=$((sautes + 1))
}

if [ ! -x "$O/zmusiqued" ]; then
	echo "essais : pas de $O/zmusiqued (construire d'abord applis/)"
	exit 2
fi

if command -v python3 >/dev/null 2>&1 && command -v ffmpeg >/dev/null 2>&1; then
	lancer test-balayage python3 "$ICI/test-balayage.py" "$O"
	lancer test-demon python3 "$ICI/test-demon.py" "$O"
	lancer test-appel python3 "$ICI/test-appel.py" "$O"
	if command -v dbus-run-session >/dev/null 2>&1 && command -v busctl >/dev/null 2>&1; then
		lancer test-mpris dbus-run-session -- python3 "$ICI/test-mpris.py" "$O"
	else
		sauter "test-mpris (dbus-run-session ou busctl absent)"
	fi
	# La chaîne jusqu'au shell : ZTNOTIFYD désigne un ztnotifyd qui porte le
	# correctif 2400 (scripts/banc-natif.sh coeur notifyd/ztnotifyd).
	if [ -n "${ZTNOTIFYD:-}" ] && [ -x "$ZTNOTIFYD" ] && command -v playerctl >/dev/null 2>&1 &&
		command -v dbus-run-session >/dev/null 2>&1; then
		lancer test-chaine-mpris dbus-run-session -- python3 "$ICI/test-chaine-mpris.py" "$O" "$ZTNOTIFYD"
	else
		sauter "test-chaine-mpris (ZTNOTIFYD non donné, ou playerctl absent)"
	fi
	lancer test-mpv python3 "$ICI/test-mpv.py" "$O"
else
	sauter "test-balayage, test-demon, test-mpris, test-chaine-mpris, test-mpv (python3 ou ffmpeg absent)"
fi

echo "essais de zmusiqued : $echecs échec(s), $sautes sauté(s)"
[ "$echecs" -eq 0 ]
