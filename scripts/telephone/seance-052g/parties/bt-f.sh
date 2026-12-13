# Partie « bt-f » : essai F de 052-bluetooth.md (coupure au démarrage par le
# témoin bt.off), et les conditions du relevé de référence n° 2. Lue par
# run.sh. Lecture seule.

[ -e "$TEMOINS/bt.off" ] && ok e1 "témoin bt.off présent" || arret e1 "pas de témoin bt.off : partie bt-off pas faite"
j=$(journalctl -b -u zbt-b1lte --no-pager -o cat 2>/dev/null)
grep -q 'desactive' <<<"$j" && ok e2 "zbt-b1lte : « desactive » au journal" || ecart e2 "zbt-b1lte : pas de « desactive » ($(tail -n 1 <<<"$j"))"
l=
for x in bluetooth btbcm hci_uart; do [ -e "$SYSF/module/$x" ] && l="$l $x"; done
[ -z "$l" ] && [ ! -e "$SYSF/class/bluetooth/hci0" ] && ok e3 "aucun module du Bluetooth, pas de hci0 : la coupure tient" ||
	arret e3 "coupure : modules chargés :${l:- aucun}, hci0 $([ -e "$SYSF/class/bluetooth/hci0" ] && echo présent || echo absent)"
v=$(devmem 0x15c30100 32 2>/dev/null) w=$(devmem 0x15c30104 32 2>/dev/null)
[ "$v:$w" = "0x00000000:0x00000000" ] && ok e4 "gpm8 CON et DAT à 0 : la puce n'est pas allumée" || ecart e4 "gpm8 CON=$v DAT=$w (attendu 0 et 0, comme en C)"
# conditions du relevé de référence (releve-reference.md, section 3)
c=$(capacite)
[ "$c" -ge 90 ] && ok e5 "batterie $c % (90 % ou plus)" || arret e5 "batterie $c % : moins de 90 % ; laisser charger avant le relevé"
u=$(cut -d' ' -f1 "$PROCF/uptime"); u=${u%.*}
[ "$u" -ge 300 ] && ok e6 "démarré depuis $((u / 60)) min (5 min au moins)" || ecart e6 "démarré depuis $u s : attendre $((300 - u)) s de plus avant le relevé"
