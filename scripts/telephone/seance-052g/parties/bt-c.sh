# Partie « bt-c » : essai C de 052-bluetooth.md (section 4, point 3) : BOOT
# BT=1, sans bt.on. Lue par run.sh. Lecture seule. Le noyau a fait au
# démarrage les écritures de la liste A (3.11), accordées par x13alx.

# b1 : USI, port et serdev sondés, CMGP sans erreur
k=$(noyau)
grep -qE '10840000\.serial|serial@10840000' <<<"$k" && ok b1 "port serial@10840000 sondé" || ecart b1 "rien sur 10840000.serial au journal du noyau"
e=$(grep -iE 'pinctrl@15c30000|15c30000\.pinctrl|10840000|exynos-usi' <<<"$k" | grep -iE 'fail|error|-22|-19|-517' | head -n 2 | tr '\n' '|')
[ -z "$e" ] && ok b2 "CMGP, USI et port sans erreur" || arret b2 "erreurs : $e"

# b3 : interruptions du CMGP immobiles (deux lectures à 10 s)
c1=$(grep -E 'gpm|15c30000' "$PROCF/interrupts" | awk '{ s = 0; for (i = 2; i <= NF; i++) { if ($i ~ /^[0-9]+$/) s += $i; else break } t += s } END { print t + 0 }')
attends 10
c2=$(grep -E 'gpm|15c30000' "$PROCF/interrupts" | awk '{ s = 0; for (i = 2; i <= NF; i++) { if ($i ~ /^[0-9]+$/) s += $i; else break } t += s } END { print t + 0 }')
[ "$c1" = "$c2" ] && ok b3 "interruptions du CMGP immobiles en 10 s ($c2)" || arret b3 "interruptions du CMGP : $c1 puis $c2 en 10 s (tempête ?) : RETOUR (bt.off ne suffit pas : section 4.3)"
p=$(awk '/gpa2/ && /Power/ { print; exit }' "$PROCF/interrupts" | cut -c1-70)
[ -n "$p" ] && ok b4 "bouton Power toujours sur gpa2 : $p" || arret b4 "plus de ligne gpa2 Power dans /proc/interrupts"

# b5 : lire, comparé au relevé « avant » : seules les lignes de la liste A
A=$S/bt-avant.txt N=$S/bt-apres-c.txt
zbt_lire "$N"
if [ ! -s "$A" ]; then
	pasfaite b5 "pas de bt-avant.txt (partie « avant » pas faite) : bt-apres-c.txt gardé"
else
	attendu() {	# la valeur que la liste A donne, ou rien si la ligne ne doit pas changer
		case $1 in
		'USI_CON (bit 0 : reset)') echo 0x00000000 ;;
		'USI_OPTION (bit 1 : CLKREQ_ON, bit 2 : CLKSTOP_ON)') echo 0x00000002 ;;
		'gpq0 CON') echo 0x02222222 ;; 'gpq0 PUD') echo 0x03333333 ;; 'gpq0 DRV') echo 0x02000000 ;;
		'port UINTM') echo 0x0000000f ;; 'port UINTP') echo 0x00000000 ;; 'port UINTSP') echo 0x0000000f ;;
		'port UCON') echo 0x000003c5 ;; 'port UFCON') echo 0x00000111 ;;
		esac
	}
	dur= mou= vus=
	while IFS= read -r l; do
		case $l in *' : 0x'*' = 0x'*) ;; *) continue ;; esac
		n=${l% : 0x*} v=${l##* = } av=$(valeur_bt "$A" "$n") at=$(attendu "$n")
		case $n in
		'port ULCON'|'port UBRDIV'|'port UFRACVAL') continue ;;	# reset, non listés : pour information
		'port UMCON') [ $((v & 1)) = 0 ] || dur="$dur UMCON=$v (RTS, bit 0, attendu 0) ;"; vus="$vus UMCON" ; continue ;;
		esac
		if [ -n "$at" ]; then
			[ "$v" = "$at" ] && vus="$vus ${n%% (*}" || dur="$dur ${n%% (*}=$v (liste A : $at) ;"
		elif [ "$v" != "$av" ]; then
			case $n in
			MUX*|DIV*|porte*|QCH*) mou="$mou $n $av -> $v ;" ;;
			*) dur="$dur $n ${av:-absent} -> $v (hors liste A) ;" ;;
			esac
		fi
	done < "$N"
	[ -z "$dur" ] && ok b5 "lire : liste A conforme (${vus# }), gpm8, gpm12, gpm13, gpg2, gpa2 et EINT inchangés" ||
		arret b5 "lire :$dur RETOUR (section 4.3)"
	[ -z "$mou" ] && ok b6 "horloges de UART_BT (MUX, DIV, portes, QCH) inchangées" || ecart b6 "horloges :$mou"
	l=$(grep '^CMGP EINT ouverts' "$N")
	[ "$l" = "CMGP EINT ouverts (masque a 0) : aucun" ] && ok b7 "les 32 EINT du CMGP masqués" || ecart b7 "$l"
fi

# b8 : zbt-b1lte au démarrage, en simulation (pas de bt.on)
j=$(journalctl -b -u zbt-b1lte --no-pager -o cat 2>/dev/null | tail -n 12)
grep -q 'SIMULATION' <<<"$j" && ok b8 "zbt-b1lte en simulation au démarrage (bt.on absent)" ||
	ecart b8 "zbt-b1lte au démarrage : $(tail -n 2 <<<"$j" | tr '\n' '|')"
[ ! -e "$SYSF/class/bluetooth/hci0" ] && ok b9 "pas de hci0 (puce jamais allumée)" || ecart b9 "hci0 présent sans bt.on"
