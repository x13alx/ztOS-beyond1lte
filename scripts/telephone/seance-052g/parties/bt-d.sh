# Partie « bt-d » : essai D de 052-bluetooth.md (section 4, point 4) : témoin
# bt.on posé, téléphone redémarré. Lue par run.sh. Lecture seule, sauf W3
# (allumage du contrôleur et recherche de 20 s, par HCI : « bluetoothctl power
# on », « scan on ») ; les registres de la liste B ont été écrits par hci_bcm
# au démarrage, sous l'accord de x13alx.

[ -e "$TEMOINS/bt.on" ] && ok d1 "témoin bt.on présent" || { arret d1 "pas de témoin bt.on : partie bt-on pas faite"; return 0 2>/dev/null || exit 0; }
j=$(journalctl -b -u zbt-b1lte --no-pager -o cat 2>/dev/null)
m=
for x in 'appareil : serial' 'BCM4362A2.hcd -> bcm4375B1_semco_sem.hcd' 'veille de la puce interdite' 'adresse posee' 'Bluetooth charge'; do
	grep -qF "$x" <<<"$j" || m="$m « $x »"
done
[ -z "$m" ] && ok d2 "zbt-b1lte : appareil, .hcd, veille interdite, adresse posée, Bluetooth chargé" ||
	ecart d2 "zbt-b1lte : manque$m ; dernières lignes : $(tail -n 3 <<<"$j" | tr '\n' '|')"
k=$(noyau | grep -iE 'bluetooth|hci|bcm')
grep -q "BCM4362A2 'brcm/BCM4362A2.hcd' Patch" <<<"$k" && ok d3 "micrologiciel chargé (« BCM4362A2 'brcm/BCM4362A2.hcd' Patch »)" ||
	ecart d3 "pas de ligne « Patch » du micrologiciel"
e=$(grep -iE 'unexpected cc 0x204b|setup failed|timeout' <<<"$k" | head -n 2 | tr '\n' '|')
[ -z "$e" ] && ok d4 "ni « unexpected cc 0x204b » ni « setup failed »" || ecart d4 "$e"
[ -e "$SYSF/class/bluetooth/hci0" ] && ok d5 "hci0 présent" || arret d5 "pas de hci0 : RETOUR (témoin bt.off, section 4.3)"

# d6 : l'adresse (comparée, jamais affichée)
a=$(btmgmt info 2>/dev/null | sed -n 's/.*addr \([0-9A-Fa-f:]\{17\}\).*/\1/p' | head -n 1 | tr 'A-F' 'a-f')
case $a in
'') ecart d6 "btmgmt info : pas d'adresse lue" ;;
00:00:00:00:00:00|43:45:c0:00:1f:ac) ecart d6 "adresse par défaut du contrôleur (pas celle de /efs)" ;;
*) ok d6 "adresse du contrôleur posée (masquée), différente de l'adresse par défaut" ;;
esac

# d7 : W3, allumage et recherche de 20 s
ecrit W3 "bluetoothctl power on, puis scan on pendant 20 s (HCI)" true
r=$(timeout 30 bluetoothctl --timeout 20 power on 2>&1 | tail -n 1)
s=$(timeout 30 bluetoothctl --timeout "${SG_SCAN:-20}" scan on 2>&1 | grep -c 'NEW.*Device')
grep -qi 'succeeded' <<<"$r" && ok d7 "contrôleur allumé ($r)" || ecart d7 "power on : $r"
[ "$s" -ge 1 ] && ok d8 "recherche : $s appareil(s) vu(s) en 20 s" || ecart d8 "recherche : aucun appareil vu en 20 s (réception muette ?)"
timeout 10 bluetoothctl power off > /dev/null 2>&1

# d9 : lire, liste B
A=$S/bt-avant.txt N=$S/bt-apres-d.txt
zbt_lire "$N"
b= g=
for q in "gpm8 CON=0x00000001" "gpm8 PUD=0x00000000" "gpm8 DAT=0x00000001" "gpg2 PUD=0x01110110" "gpg2 CONPDN=0x00002aab" \
	"gpg2 PUDPDN=0x01111110" "gpg2 DAT=0x0000000d" "gpa2 CON=0x000ff000" "gpa2 EINT_CON=0x00043000" "gpa2 EINT_MASK=0x000000e7" \
	"port ULCON=0x00000003" "port UCON=0x0000f3c5" "port UFCON=0x00000131" "port UINTM=0x0000000e"; do
	v=$(valeur_bt "$N" "${q%=*}"); [ "$v" = "${q##*=}" ] || b="$b ${q%=*}=${v:-illisible} (liste B : ${q##*=}) ;"
done
v=$(valeur_bt "$N" "gpg2 CON"); [ -n "$v" ] && [ $((v & 0xf)) = 1 ] || b="$b gpg2 CON=${v:-illisible} (champ 0 attendu à 1) ;"
v=$(valeur_bt "$N" "port UMCON"); [ -n "$v" ] && [ $((v & 0x11)) = 17 ] && [ $((v & 0xe0)) = 0 ] || b="$b UMCON=${v:-illisible} (bits 0 et 4 à 1, 7-5 à 0) ;"
[ -z "$b" ] && ok d9 "lire : liste B conforme" || ecart d9 "lire :$b"
# Power (gpa2-4) et le bus du chargeur (gpm12, gpm13) : jamais touchés
c=$(valeur_bt "$N" "gpa2 EINT_CON") m=$(valeur_bt "$N" "gpa2 EINT_MASK")
for n in "gpm12 CON" "gpm12 DAT" "gpm12 PUD" "gpm12 DRV" "gpm13 CON" "gpm13 DAT" "gpm13 PUD" "gpm13 DRV"; do
	[ "$(valeur_bt "$N" "$n")" = "$(valeur_bt "$A" "$n")" ] || g="$g $n"
done
if [ -n "$c" ] && [ -n "$m" ] && [ $(((c >> 16) & 7)) = 4 ] && [ $(((m >> 4) & 1)) = 0 ] && [ -z "$g" ]; then
	ok d10 "Power (gpa2-4) gardé (champ 4, démasqué) ; gpm12 et gpm13 inchangés"
else arret d10 "Power : EINT_CON=${c:-?} EINT_MASK=${m:-?} ; changés :${g:- rien} : RETOUR"; fi
