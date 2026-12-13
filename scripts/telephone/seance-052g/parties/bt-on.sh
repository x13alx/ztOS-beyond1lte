# Partie « bt-on » : passage à l'essai D de 052-bluetooth.md. Lue par run.sh.
# Écritures nommées : W1 (pose le témoin bt.on dans /var/lib/ztos), W2
# (EXTINCTION : x13alx pose la SIM du modem, puis rallume). Au démarrage
# suivant, hci_bcm fait les écritures de la liste B
# (3.11), accordées par x13alx.

if [ -e "$TEMOINS/bt.off" ]; then
	arret o1 "bt.off présent : le Bluetooth est coupé ; rien n'est posé, pas d'extinction"
elif pose_temoin W1 bt.on; then
	ok o1 "témoin bt.on présent"
	eteint W2
	ok o2 "extinction dans 10 s : poser la SIM, rallumer ; après l'écran de verrouillage et 1 min : lanceur (procédure, geste 12)"
else
	arret o1 "bt.on impossible à poser ; pas d'extinction"
fi
