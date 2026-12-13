# Partie « max-rebranche » : essai 6 de 052-max77705.md (13.6, étape 5.3),
# câble rebranché depuis au moins 30 s. Lue par run.sh. Lecture seule.

# r1 : ce qu'a vu la partie sans câble (tapée dans le terminal du téléphone)
f=$(ls -t "$S"/max-sans-cable-*.txt 2>/dev/null | head -n 1)
if [ -z "$f" ]; then
	pasfaite r1 "aucune sortie de « max-sans-cable » (pas lancée dans le terminal ?)"
else
	v=$(grep -E "^$W_V max-sans-cable " "$f" | tail -n 1)
	grep -E "^$W_C max-sans-cable\." "$f" | sed 's/^/    sans câble : /'
	case $v in
	*" OK :"*) ok r1 "sans câble : ${v#* }" ;;
	*" ECART :"*) ecart r1 "sans câble : ${v#* }" ;;
	*" ARRET :"*) arret r1 "sans câble : ${v#* }" ;;
	*) pasfaite r1 "sans câble : pas de verdict dans ${f##*/} (interrompue ?)" ;;
	esac
fi
# r2 : la charge a repris
o=$(cable) st=$(lit "$RUNF/zbatt/status")
z=$(noyau | grep 'chg\[' | tail -n 4 | tr '\n' '|')
if [ "$o" = 1 ] && { [ "$st" = Charging ] || [ "$st" = Full ]; } && [ -e "$RUNF/zchg.pid" ]; then ok r2 "charge reprise : online=1, $st, zchg en marche ; $z"
else ecart r2 "charge : online=$o, status=$st, zchg.pid $([ -e "$RUNF/zchg.pid" ] && echo oui || echo non) ; $z"; fi
# r3 : la ligne, toujours immobile et haute
i=$(irq_max77705) nc=$(nobody_cared)
if g=$(gpa1); then set -- $g; else set -- '?' '?'; fi
[ "$i" = 0 ] && [ "$nc" = 0 ] && [ "$2" = 1 ] && ok r3 "compteur 0, 0 « nobody cared », gpa1-6 niveau 1" ||
	arret r3 "compteur « $i », $nc « nobody cared », gpa1-6 niveau $2 : RETOUR"
