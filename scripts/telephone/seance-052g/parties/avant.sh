# Partie « avant » : sous le BOOT #97 (0.5.1 forme B), câble branché, AVANT
# l'installation de la 0.5.2 (procédure, section 3). Lue par run.sh.
# Écritures nommées : W0 (ce dossier et sa sortie, dans les données).
# Rien d'autre : relevés en lecture seule (devmem et i2ctransfer par la garde).

# a1 : le BOOT en marche
case "$(boot_courant)" in
97) ok a1 "noyau #97 (0.5.1 forme B), comme attendu avant l'installation" ;;
*) arret a1 "noyau #$(boot_courant), attendu #97 : la partie « avant » se fait AVANT l'installation (relevés « avant » de la MAX77705 et du Bluetooth)" ;;
esac

# a2 : la batterie (installation : 50 % ; relevé de référence : 90 %)
c=$(capacite)
if [ "$c" -ge 90 ]; then ok a2 "batterie $c %"
elif [ "$c" -ge 50 ]; then ok a2 "batterie $c % (assez pour l'installation ; le relevé de référence demandera 90 % ou plus : laisser le câble branché)"
else arret a2 "batterie ${c} % : moins de 50 %, charger avant l'installation"; fi

# a3 : le câble (la console série passe par lui)
[ "$(cable)" = 1 ] && ok a3 "câble branché (online=1)" || ecart a3 "online=$(cable) : câble pas vu par zbatt (la console marche pourtant ?)"

# a4 : la ligne gpa1-6 sous #97 (séance 052-2 : niveau 0, ligne basse)
if g=$(gpa1); then
	set -- $g
	if [ "$2" = 0 ]; then ok a4 "gpa1-6 fonction 0x$1, niveau 0 (ligne basse, comme la séance 052-2) ; CON=$3 DAT=$4"
	else ecart a4 "gpa1-6 fonction 0x$1, niveau $2 (attendu 0, séance 052-2) ; CON=$3 DAT=$4 ; l'essai 3 compare quand même"; fi
else ecart a4 "gpa1 illisible"; fi

# a5 : relevé « avant » de la MAX77705, câble branché, et les trois valeurs
# sur lesquelles repose l'accord de x13alx (052-max77705.md 12.1)
if releve_max cable max-avant-cable; then
	f=$S/max-avant-cable.txt
	v02=$(awk '$1 == "0x66:0x02" { print $2 }' "$f") v23=$(awk '$1 == "0x66:0x23" { print $2 }' "$f") v03=$(awk '$1 == "0x36:0x03" { print $2 }' "$f")
	if [ "$v02:$v23:$v03" = "0x81:0x07:0xff01" ]; then
		ok a5 "MAX77705 relevée (max-avant-cable.txt) : 0x66:0x02=0x81, 0x66:0x23=0x07, 0x36:0x03=0xff01, les valeurs de l'accord"
	else
		arret a5 "MAX77705 : 0x66:0x02=$v02, 0x66:0x23=$v23, 0x36:0x03=$v03 ; l'accord porte sur 0x81, 0x07, 0xff01 : revenir vers x13alx AVANT d'installer"
	fi
	n=$(grep -c '??' "$f")
	[ "$n" = 0 ] || ecart a5b "$n registre(s) illisible(s) dans le relevé"
else
	arret a5 "relevé de la MAX77705 impossible (bus 15d60000 ? i2c-exynos5 chargé ?)"
fi

# a6 : relevé « avant » du Bluetooth (zbt-b1lte lire), comparé aux « avant »
# de la demande d'accord (052-bluetooth.md 3.11)
f=$S/bt-avant.txt
zbt_lire "$f"
if grep -q '^port : USI en reset' "$f"; then ok a6 "Bluetooth relevé (bt-avant.txt) : port de UART_BT en reset, comme au 3.1"
else ecart a6 "Bluetooth : la ligne « port : USI en reset » manque (voir bt-avant.txt)"; fi
dur= mou=
for q in "USI_CON (bit 0 : reset)=0x00000001" "USI_OPTION (bit 1 : CLKREQ_ON, bit 2 : CLKSTOP_ON)=0x00000001" \
	"gpq0 CON=0x02220000" "gpq0 PUD=0x03331111" "gpq0 DRV=0x02002222" \
	"gpa2 CON=0x000f0000" "gpa2 EINT_CON=0x00040000" "gpa2 EINT_MASK=0x000000ef"; do
	v=$(valeur_bt "$f" "${q%=*}")
	n=${q%=*}
	[ "$v" = "${q##*=}" ] || dur="$dur ${n%% (*}=${v:-illisible} (attendu ${q##*=}) ;"
done
for q in "gpm8 CON=0x00000000" "gpm8 PUD=0x00000001" "gpm8 DAT=0x00000000" "gpg2 PUD=0x01110111" \
	"gpg2 CONPDN=0x00002aaa" "gpg2 PUDPDN=0x01111111" "gpg2 DAT=0x0000000c"; do
	v=$(valeur_bt "$f" "${q%=*}")
	[ "$v" = "${q##*=}" ] || mou="$mou ${q%=*}=${v:-illisible} (attendu ${q##*=}) ;"
done
[ -z "$dur" ] && ok a7 "Bluetooth, liste A et gpa2 : les « avant » de la demande d'accord" ||
	arret a7 "Bluetooth, « avant » différents de la demande d'accord :$dur revenir vers x13alx AVANT d'installer"
[ -z "$mou" ] && ok a8 "Bluetooth, liste B (gpm8, gpg2) : les « avant » de la demande d'accord" ||
	ecart a8 "Bluetooth, liste B :$mou à relire contre 052-bluetooth.md 3.11"
m=$(valeur_bt "$f" "gpa2 EINT_MASK") p=$(valeur_bt "$f" "gpa2 EINT_PEND")
if [ -n "$m" ] && [ -n "$p" ] && [ $(((m >> 3) & 1)) = 1 ] && [ $(((p >> 3) & 1)) = 0 ]; then
	ok a9 "gpa2-3 (host-wakeup) masqué, rien en attente (MASK=$m PEND=$p)"
else ecart a9 "gpa2 EINT : MASK=${m:-?} PEND=${p:-?} (attendu bit 3 de MASK à 1, de PEND à 0)"; fi

# a10 : l'état du modem dans les données (052-modem.md, T2), lecture seule
z=$VARF/lib/zmodem
if [ ! -e "$z" ]; then ok a10 "/var/lib/zmodem absent (rien d'une séance de modem antérieure)"
else ecart a10 "/var/lib/zmodem présent : $(find "$z" -maxdepth 2 -printf '%P(%s) ' 2>/dev/null | head -c 300) ; rien n'est effacé, x13alx décide"; fi
