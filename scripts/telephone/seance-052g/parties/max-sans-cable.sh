# Partie « max-sans-cable » : essai 6 de 052-max77705.md (13.6, étape 5.2),
# CÂBLE DÉBRANCHÉ, tapée par x13alx dans le terminal du téléphone :
#   sudo bash ~/seance-052g/run.sh max-sans-cable
# Lue par run.sh. Lecture seule. Sa sortie est relue par « max-rebranche ».

o=$(cable)
[ "$o" = 0 ] && ok c1 "câble débranché vu (online=0)" || arret c1 "online=$o : le câble n'est pas vu débranché ; attendre 5 s et relancer"
st=$(lit "$RUNF/zbatt/status")
[ "$st" = Discharging ] && ok c2 "status=Discharging" || ecart c2 "status=$st (attendu Discharging)"
kv=$(lit "$SYSF/class/power_supply/max170xx_battery/voltage_now"); mv=$(( ${kv:-0} / 1000 ))
[ "$mv" -ge 3000 ] && [ "$mv" -le 4400 ] && ok c3 "vcell $mv mV" || ecart c3 "vcell $mv mV (attendu 3000 à 4400)"
if releve_max sans-cable max-sans-cable; then
	R=$HOME_METRO/releve-052/sortie/2a-max77705-sans-cable.txt
	if [ -s "$R" ]; then
		c=$(compare_max "$R" "$S/max-sans-cable.txt")
		[ "$c" = "$MAX_PERMIS" ] && ok c4 "relevé sans câble contre 2a (sous #97) : les deux mêmes changements qu'avec câble" ||
			arret c4 "relevé sans câble contre 2a, changements : $(tr '\n' ';' <<<"$c") : RETOUR"
	else pasfaite c4 "pas de ~/releve-052/sortie/2a-max77705-sans-cable.txt : relevé gardé (max-sans-cable.txt), comparé plus tard"; fi
else arret c4 "relevé sans câble impossible"; fi
i=$(irq_max77705)
[ "$i" = 0 ] && ok c5 "compteur max77705 : 0" || arret c5 "compteur max77705 : $i : RETOUR"
echo ">>> REBRANCHER LE CÂBLE, puis le lanceur : max-rebranche (procédure, 6.3)"
