# Partie « bt-off » : fin de l'essai D, passage à l'essai F (coupure) de
# 052-bluetooth.md. Lue par run.sh. Écritures nommées : W4 (retire bt.on), W5
# (pose bt.off), W6 (redémarrage). bt.off sert aussi au relevé de référence
# (Bluetooth éteint, comme au relevé 1).

if retire_temoin W4 bt.on && pose_temoin W5 bt.off; then
	ok f1 "bt.on retiré, bt.off posé"
	redemarre W6
	ok f2 "redémarrage dans 10 s ; puis 5 min sans rien faire et la partie bt-f (procédure, 8.1)"
else
	arret f1 "témoins : bt.on $([ -e "$TEMOINS/bt.on" ] && echo présent || echo absent), bt.off $([ -e "$TEMOINS/bt.off" ] && echo présent || echo absent) ; pas de redémarrage"
fi
