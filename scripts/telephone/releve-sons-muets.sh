#!/bin/bash
# releve-sons-muets.sh : pour CHAQUE démarrage gardé par le journal, comment
# le démarrage d'avant s'est arrêté, et si le calibrage des haut-parleurs a
# réussi (LECTURE SEULE). Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-15, branche 06-s14-son (consigne du 15 décembre, 4 h :
# « sons muets » après un redémarrage brusque, commandé par un shell, ou une
# réinstallation ; revenus au démarrage d'après, avec des à-coups).
#
# Ce que l'on cherche : un lien entre l'arrêt d'avant (propre : « systemd-
# shutdown », « reboot: Restarting system » ; brusque : rien de tout cela)
# et le calibrage raté (« dsp_calibrate … occupé » : l'ampli du bas pas
# allumé par sa protection), puis ce que disait le pilote des amplis.
# À lancer par le shell 1, en `metro`, comme les autres marches.
# Borne : FIN_RELEVE_SONS_MUETS. Rien n'est écrit, rien n'est changé.
set -u
J() { journalctl --no-pager -o short-precise "$@" 2>/dev/null; }

echo "===== sons muets : tous les démarrages du journal"
date '+%F %T'
journalctl --list-boots --no-pager 2>/dev/null | tail -n 30
for b in $(journalctl --list-boots --no-pager 2>/dev/null | awk 'NR > 1 || $1 ~ /^-?[0-9]+$/ { print $1 }' | grep -E '^-?[0-9]+$' | tail -n 15); do
	echo
	echo "===== démarrage $b : $(J -b "$b" -n 1 -r --output=short-iso | head -n 1 | cut -c1-25)"
	p=$((b - 1))
	echo "--- fin du démarrage d'avant ($p)"
	if J -b "$p" -n 1 >/dev/null 2>&1 && [ -n "$(J -b "$p" -n 1)" ]; then
		J -b "$p" -k | grep -E 'reboot: (Restarting|Power down)|systemd-shutdown|Shutting down|watchdog|Kernel panic|sysrq' | tail -n 3
		echo "  dernière ligne : $(J -b "$p" -n 1 | tail -n 1 | cut -c1-160)"
		J -b "$p" | grep -E 'Reached target (shutdown|reboot|final)|Stopping zson-b1lte|Stopped zson-b1lte' | tail -n 3
	else
		echo "  (pas dans le journal)"
	fi
	echo "--- calibrage et son"
	J -b "$b" -u zson-b1lte | grep -E 'calibrage|Speaker Playback|son chargé' | head -n 4
	echo "--- le pilote et les amplis, jusqu'au calibrage"
	J -b "$b" -k | grep -E 'snd-zrn-abox-b1lte' |
		grep -E 'bottom speaker|earpiece|calibrat|stays off|IRQ1_STATUS1|NAK|: -[0-9]+\)?$|not set up|failed|error|refused|amps again' | head -n 25
done
echo "FIN_RELEVE_SONS_MUETS"
