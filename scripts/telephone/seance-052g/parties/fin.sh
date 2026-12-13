# Partie « fin » : après le relevé de référence n° 2. Essai 7 de la MAX77705
# (écran éteint longtemps, puis rallumé : la phase B du relevé), et retour des
# interrupteurs au défaut de l'image. Lue par run.sh. Écriture nommée : W7
# (retire bt.off).

i=$(irq_max77705) nc=$(nobody_cared)
if g=$(gpa1); then set -- $g; else set -- '?' '?'; fi
[ "$i" = 0 ] && [ "$nc" = 0 ] && [ "$2" = 1 ] && ok n1 "MAX77705 après l'écran éteint : compteur 0, 0 « nobody cared », gpa1-6 niveau 1" ||
	ecart n1 "MAX77705 après l'écran éteint : compteur « $i », $nc « nobody cared », niveau $2"
retire_temoin W7 bt.off && ok n2 "bt.off retiré : Bluetooth au défaut de l'image (simulation) au prochain démarrage" || ecart n2 "bt.off pas retiré"
c=$(cd "$TEMOINS" 2>/dev/null && ls -1 *.off *.on 2>/dev/null | grep -v '^console-serie\.on$' | tr '\n' ' ')
[ -z "$c" ] && ok n3 "plus aucun témoin de la séance dans /var/lib/ztos" || ecart n3 "témoins restants : $c"
e=$(interrupteurs_etc)
[ -z "$e" ] && ok n4 "rien dans /etc/ztos ni dans etc/modifie/ztos des données" || ecart n4 "interrupteurs hors de /var/lib/ztos : $e"
