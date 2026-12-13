# Partie « max77705 » : essais 3, 4, 5 et le début du 6 de 052-max77705.md
# (13.6, étapes 2 à 5.1), câble branché, sur le BOOT intégré de la 0.5.2.
# Lue par run.sh. Lecture seule : les seules écritures dans la puce sont celles
# du noyau à sa sonde, accordées par x13alx (12.1) : 0x66:0x23 0x07 -> 0x0f,
# 0x36:0x03 0xff01 -> 0xff00. Durée : environ 1 min 30 (dont 60 s d'attente).

# m1 : le cœur accepté, et nos scripts qui le laissent au noyau
k=$(noyau)
grep -q 'Rev.0x2 accepted (beyond1lte)' <<<"$k" && ok m1 "max77705 : « Rev.0x2 accepted (beyond1lte) »" ||
	arret m1 "max77705 : pas de « Rev.0x2 accepted (beyond1lte) » au journal du noyau (cœur pas sondé)"
n=$(grep -c 'held by the kernel' <<<"$k")
[ "$n" -ge 2 ] && ok m2 "zboot : $n lignes « 0x66 held by the kernel »" || ecart m2 "zboot : $n ligne(s) « held by the kernel » (attendu 2)"
e=$(grep -iE 'max77705|max17042|max170xx|simple-mfd|15d60000' <<<"$k" | grep -iE 'fail|error|-19|-22|is not tested' | head -n 3 | tr '\n' '|')
[ -z "$e" ] && ok m3 "aucune erreur du cœur, de la jauge ni du bus" || arret m3 "erreurs : $e"

# m4 : la ligne d'interruption : présente, immobile
i=$(irq_max77705) nc=$(nobody_cared)
if [ "$i" = 0 ] && [ "$nc" = 0 ]; then ok m4 "ligne max77705 dans /proc/interrupts, compteur 0 ; 0 « nobody cared »"
else arret m4 "ligne max77705 : compteur « $i », $nc « nobody cared » : RETOUR (BOOT de repli, section 4.2)"; fi

# m5 : les liaisons sur le bus 15d60000
l=
for a in 0066:max77705 0036:simple-mfd-i2c; do
	d=$(ls -d "$SYSF"/bus/i2c/devices/*-${a%%:*} 2>/dev/null | head -n 1)
	p=$(basename "$(readlink "$d/driver" 2>/dev/null)" 2>/dev/null)
	[ "$p" = "${a#*:}" ] || l="$l ${a%%:*}->${p:-aucun} (attendu ${a#*:})"
done
for a in 0069 0025; do ls -d "$SYSF"/bus/i2c/devices/*-$a > /dev/null 2>&1 && l="$l $a lié (attendu absent)"; done
[ -z "$l" ] && ok m5 "0x66 -> max77705, 0x36 -> simple-mfd-i2c, rien sur 0x69 ni 0x25" || arret m5 "liaisons :$l : RETOUR"
[ -d "$SYSF/class/power_supply/max170xx_battery" ] && ok m6 "max170xx_battery inscrite" || arret m6 "max170xx_battery absente"

# m7 : gpa1-6, cinq lectures : fonction 0xf (EINT), niveau 1 (ligne haute)
b=
for j in 1 2 3 4 5; do
	if g=$(gpa1); then set -- $g; [ "$1:$2" = f:1 ] || b="$b lecture $j : fonction 0x$1 niveau $2 (CON=$3 DAT=$4) ;"
	else b="$b lecture $j illisible ;"; fi
	[ $j = 5 ] || attends 1
done
[ -z "$b" ] && ok m7 "gpa1-6 : fonction 0xf, niveau 1 aux cinq lectures (ligne remontée par le masque du noyau)" || arret m7 "gpa1-6 :$b RETOUR"

# m8 : 60 s après, toujours rien
attends "${SG_ATTENTE:-60}"
i=$(irq_max77705) nc=$(nobody_cared)
[ "$i" = 0 ] && [ "$nc" = 0 ] && ok m8 "60 s après : compteur 0, 0 « nobody cared »" || arret m8 "60 s après : compteur « $i », $nc « nobody cared » : RETOUR"

# m9 : relevé après, comparé au relevé « avant » (partie avant, sous #97)
A=$S/max-avant-cable.txt
if [ ! -s "$A" ]; then
	pasfaite m9 "pas de max-avant-cable.txt (partie « avant » pas faite) ; comparaison impossible"
elif releve_max cable max-apres-cable; then
	c=$(compare_max "$A" "$S/max-apres-cable.txt")
	if [ "$c" = "$MAX_PERMIS" ]; then ok m9 "relevé après : seules 0x66:0x23 0x07 -> 0x0f et 0x36:0x03 0xff01 -> 0xff00 ont changé (accord 12.1)"
	else arret m9 "relevé après, changements : $(tr '\n' ';' <<<"$c") (permis : 0x66:0x23 et 0x36:0x03 seulement) : RETOUR"; fi
	v=$(awk '$1 == "0x66:0x02" { print $2 }' "$S/max-apres-cable.txt")
	[ "$v" = 0x81 ] && ok m10 "MAINCTRL1 0x66:0x02 = 0x81" || arret m10 "MAINCTRL1 0x66:0x02 = $v (attendu 0x81)"
	n=$(diff <(grep -E '^0x(69|25):' "$A") <(grep -E '^0x(69|25):' "$S/max-apres-cable.txt") | grep -c '^>')
	ok m11 "chargeur 0x69 et prise 0x25 : $n ligne(s) différente(s), pour information (zchg écrit 0x69)"
else
	arret m9 "relevé après impossible"
fi

# m12 : noyau contre puce (essai 5)
P5=$SYSF/class/power_supply/max170xx_battery
bus=
for a in "$SYSF"/bus/i2c/devices/i2c-*; do case $(readlink -f "$a") in */15d60000.i2c/*) bus=${a##*/i2c-} ;; esac; done
mot() { set -- $(i2ctransfer -y "$bus" w1@0x36 "$1" r2 2>/dev/null); [ $# = 2 ] && echo $(( ($2 << 8) | $1 )); }
if [ -n "$bus" ] && s=$(mot 0x06) && v=$(mot 0x09) && c=$(mot 0x0a) && d=$(mot 0x18); then
	[ "$c" -ge 32768 ] && c=$((c - 65536))
	pc=$((s >> 8)) pv=$((v * 625 / 8)) pi=$((c * 3125 / 10)) pd=$((d * 1000))
	kc=$(lit "$P5/capacity") kv=$(lit "$P5/voltage_now") ki=$(lit "$P5/current_now") kd=$(lit "$P5/charge_full_design") ks=$(lit "$P5/status")
	r="puce : $pc %, $pv µV, $pi µA, $pd µAh ; noyau : $kc %, $kv µV, $ki µA, $kd µAh, status=$ks"
	dv=$(( ${kv:-0} - pv )); dv=${dv#-}
	if [ "$kc" = "$pc" ] && [ "$kd" = "$pd" ] && [ "$kd" = 3273000 ] && [ "$dv" -le 50000 ] && [ $(( ${ki:-0} * pi >= 0 )) = 1 ]; then
		ok m12 "noyau et puce d'accord : $r"
	else ecart m12 "noyau et puce en désaccord : $r"; fi
else ecart m12 "lecture directe de la jauge impossible (bus ${bus:-?})"; fi

# m13 : la charge, câble branché (essai 6, première partie)
z=$(noyau | grep 'chg\[' | tail -n 2 | tr '\n' '|')
o=$(cable) st=$(lit "$RUNF/zbatt/status") kv=$(lit "$P5/voltage_now")
mv=$(( ${kv:-0} / 1000 ))
if [ -e "$RUNF/zchg.pid" ] && [ "$o" = 1 ] && { [ "$st" = Charging ] || [ "$st" = Full ]; } && [ "$mv" -ge 3000 ] && [ "$mv" -le 4400 ]; then
	ok m13 "charge : zchg en marche, online=1, $st, vcell $mv mV ; ${z:-pas de ligne chg[}"
else ecart m13 "charge : zchg.pid $([ -e "$RUNF/zchg.pid" ] && echo oui || echo non), online=$o, status=$st, vcell $mv mV ; ${z:-pas de ligne chg[}"; fi
