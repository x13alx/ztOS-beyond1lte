#!/bin/bash
# Essai 6 des données 4G, marche A (2026-12-13, branche 053-donnees-ipv4) :
# pose /var/lib/ztos/modem.off, que le lanceur zmodemd-b1lte lit avant tout
# (coupe_temoin) : au redémarrage suivant, ni module ni zmodemd. Jamais de
# rmmod (etude-modem.md §15.1, point 8 ; G4). Ensuite x13alx redémarre, puis
# lance la marche B (releves/essai6/releve-053-essai6.sh), qui charge le
# module corrigé depuis /run et retire modem.off à la fin. Pour annuler sans
# faire l'essai : sudo rm /var/lib/ztos/modem.off, puis redémarrer.
# Écrit pour ztOS beyond1lte, 2026-12-13. Envoyé par
# scripts/releve-systeme.ps1 -Sudo ; la sortie va dans releves/ (hors Git).
set -u
F=FIN_; F=${F}ESSAI6_A	# borne assemblée à l'exécution
OFF=/var/lib/ztos/modem.off
{
	echo "===== essai 6, marche A : modem.off"
	date '+%F %T'
	if ! sudo -n true 2>/dev/null; then
		echo "ESSAI ARRET : sudo n'est pas ouvert (releve-systeme.ps1 -Sudo)"
	elif [ ! -d /var/lib/ztos ]; then
		echo "ESSAI ARRET : /var/lib/ztos absent"
	else
		sudo -n touch "$OFF" && sync
		echo "modem.off posé : $([ -e "$OFF" ] && echo oui || echo NON)"
		/usr/local/sbin/zmodemd-b1lte etat 2>&1 | sed -n '1,2p'
		echo "A FAIRE : redémarre le téléphone, puis lance la marche B"
	fi
} 2>&1
echo "$F"
