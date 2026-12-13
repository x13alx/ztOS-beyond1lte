#!/bin/bash
# etape3-apres-redemarrage.sh : séance de relevés 052-1, étape 3, après le
# second démarrage, câble branché (console série). Écrit pour ztOS beyond1lte
# par x13alx, avec Claude (Anthropic), 2026-12-12. Tapé à la main :
#   sudo bash ~/releve-052/etape3-apres-redemarrage.sh
# LECTURE SEULE (règle 1) ; gardes dans commun.sh. Attend la fin du
# démarrage (5 min au plus), relève ce démarrage, refait le MAX77705 et le
# Bluetooth câble branché (comparaison), affiche tout, puis une archive en
# base64 de ~/releve-052/sortie pour le journal de PuTTY.
. "$(dirname "$0")/commun.sh"

echo "== étape 3 (après le redémarrage) : lecture seule"
echo "-- attente de la fin du démarrage (5 min au plus)"
etat=$(timeout "${SEANCE_ATTENTE_DEMARRAGE:-300}" systemctl is-system-running --wait 2>&1)
echo "   systemctl is-system-running : $etat"
{
	section "3.0 contexte"
	date '+%F %T %Z'
	uname -r
	echo "is-system-running : $etat"
	echo "zbatt : online=$(cable) capacity=$(cat /run/zbatt/capacity 2>/dev/null) status=$(cat /run/zbatt/status 2>/dev/null)"
	section "pre-root de chaque démarrage (lignes zboot| du noyau)"
	for b in $(journalctl --list-boots -q --no-pager 2>/dev/null | awk '{print $1}'); do
		echo "-- démarrage $b"
		jnl -k -b "$b" -o short-monotonic | grep -E 'zboot\|' | sed -E 's/^\[ *([0-9.]+)\] [^ ]+ /[\1] /'
	done
	section "données : témoin et copie initiale (rien ne doit être refait)"
	ls -la --time-style=full-iso /run/ztos/donnees 2>&1
	for d in etc/modifie var home root; do
		echo "$d : entrées=$(find "/run/ztos/donnees/$d" -mindepth 1 2>/dev/null | wc -l)"
	done
	find /run/ztos/donnees/etc/modifie -maxdepth 2 | sort
} 2>&1 | masque > "$S/3.0-contexte.txt"
echo "-- d. ce démarrage"
releve_demarrage "$S/3d-demarrage-apres.txt"
mesures_systeme "$S/3c-systeme-apres.txt"
echo "-- a. MAX77705, câble branché, second relevé"
releve_max cable "$S/3a-max77705-cable-2.txt"
echo "-- b. Bluetooth, second relevé"
releve_bt "$S/3b-bt-lire-2.txt"
{
	section "MAX77705 câble : étape 1 contre étape 3 (registres seulement)"
	diff <(grep -E '^0x' "$S/1a-max77705-cable.txt") <(grep -E '^0x' "$S/3a-max77705-cable-2.txt") && echo "identiques"
	section "Bluetooth : étape 1 contre étape 3"
	diff <(grep -E ' = |EINT' "$S/1b-bt-lire.txt") <(grep -E ' = |EINT' "$S/3b-bt-lire-2.txt") && echo "identiques"
	section "MAX77705 : câble (étape 1) contre sans câble (étape 2)"
	diff <(grep -E '^0x' "$S/1a-max77705-cable.txt") <(grep -E '^0x' "$S/2a-max77705-sans-cable.txt" 2>/dev/null)
} > "$S/3x-comparaisons.txt" 2>&1
rends

echo
echo "================ SORTIE DES ÉTAPES 2 ET 3 ================"
for f in "$S"/2*.txt "$S"/3*.txt; do [ -e "$f" ] || continue; echo; echo "################ ${f##*/}"; cat "$f"; done
A=$D/releve-052-sortie.tgz
tar -C "$D" --owner=0 --group=0 --numeric-owner -czf "$A" sortie
echo
echo "================ ARCHIVE (sortie complète, base64) ================"
echo "sha256 $(sha256sum "$A" | cut -d' ' -f1) octets $(stat -c %s "$A")"
echo "=== DEBUT ARCHIVE"
base64 -w 76 "$A"
echo "=== FIN ARCHIVE"
rends
chown "${SUDO_UID:-0}:${SUDO_GID:-0}" "$A" 2>/dev/null
echo "================ FIN DE LA SÉANCE ($(date '+%T')) ================"
