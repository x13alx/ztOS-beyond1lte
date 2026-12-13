# Partie « vibreur » : marche 3 de la MAX77705 (052-max77705.md, section 14 ;
# branche 052-max77705-m3 du shell 33 ; zvib-b1lte à 9d15b28). Lue par run.sh.
#
# Ordre décidé par x13alx (2026-12-12) :
#   1. LECTURE de la porte de l'horloge du PWM (CMU_PERIC0 0x10402020), et de
#      son canal Q (0x10403014), D'ABORD. Le PWM n'est lu que si la porte est
#      ouverte, règle de « zvib-b1lte lire » à 9d15b28 : MANUAL (bit 20) et
#      CG_VAL (bit 21) à 1 (ouverte à la main), ou MANUAL à 0 et HWACG
#      (bit 28) à 1 (automatique). Tout autre cas, porte illisible comprise :
#      « horloge du PWM coupée : vibreur hors de la 0.5.2 », et RIEN d'autre
#      (un accès au PWM sans horloge peut figer le téléphone ; 14.4).
#   2. Porte ouverte : LECTURE de 0x10510000 à 0x10510020 (la garde relit
#      elle-même la porte avant chacune), puis « zvib-b1lte lire » (avant),
#      gardé dans sortie/ ; il passe par les gardes de la séance.
#   3. Seulement sur « o » de x13alx : VB1 pose /var/lib/ztos/vibreur.on, VB2
#      charge le vibreur (« zvib-b1lte charger », commande du shell 33 ;
#      attendu « MODE REEL (/var/lib/ztos/vibreur.on) » puis « vibreur
#      charge »), VB3 une vibration de 300 ms (vibreur.py, EV_FF ; le pilote
#      écrit le PWM et MCONFIG : V3 à V7 de 052-max77705.md 14.2), second
#      « zvib-b1lte lire » (après) et le diff des deux dans sortie/, puis VB4
#      retire le témoin (modules chargés jusqu'au redémarrage).

ZVIB=${SG_ZVIB:-/usr/local/sbin/zvib-b1lte}
# commande du shell 33 pour VB2 (la partie tourne déjà en root par run.sh)
ZVIB_CHARGER=${SG_ZVIB_CHARGER:-/usr/local/sbin/zvib-b1lte charger}
PWM_PORTE=0x10402020 PWM_QCH=0x10403014 PWM=0x10510000

# v0 : la porte de l'horloge du PWM, d'abord
g=$(devmem $PWM_PORTE 32 2>/dev/null) q=$(devmem $PWM_QCH 32 2>/dev/null)
case $g in 0x*|0X*) ouverte=0
	m=$(( (g >> 20) & 1 )) c=$(( (g >> 21) & 1 )) h=$(( (g >> 28) & 1 ))
	{ [ $m = 1 ] && [ $c = 1 ]; } || { [ $m = 0 ] && [ $h = 1 ]; } && ouverte=1 ;;
*) ouverte=0 m=? c=? h=? ;;
esac
if [ "$ouverte" != 1 ]; then
	ecart v0 "horloge du PWM coupée : vibreur hors de la 0.5.2 (porte $PWM_PORTE = ${g:-illisible} : MANUAL $m, CG_VAL $c, HWACG $h ; canal Q ${q:-illisible}) ; rien d'autre n'est lu ni fait"
	return 0 2>/dev/null || exit 0
fi
ok v0 "horloge du PWM ouverte ($( [ $m = 1 ] && echo 'à la main : MANUAL 1, CG_VAL 1' || echo 'automatique : MANUAL 0, HWACG 1' )) : porte $PWM_PORTE = $g, canal Q $PWM_QCH = ${q:-illisible}"

# v1 : le PWM, de 0x10510000 à 0x10510020, gardé dans vibreur-pwm.txt
R=$S/vibreur-pwm.txt w= x=
echo "# vibreur, PWM 0x10510000-0x10510020, $(date '+%F %T'), porte $g" > "$R"
for o in 0x00 0x04 0x08 0x0c 0x10 0x14 0x18 0x1c 0x20; do
	a=$(printf '0x%08x' $((PWM + o)))
	v=$(devmem "$a" 32 2>/dev/null) || v=
	case $v in 0x*|0X*) w="$w ${o}=$v" ;; *) v=illisible x="$x $o" ;; esac
	echo "pwm $a = $v" >> "$R"
done
[ -z "$x" ] && ok v1 "PWM lu (TCFG0, TCFG1, TCON, canaux 0 et 1, TCNTO1) :$w" ||
	ecart v1 "PWM en partie illisible :$x"

# v2 : MCONFIG (0x66:0x10) et MAINCTRL1 (0x66:0x02), avant (sous #97) et après la sonde
A=$S/max-avant-cable.txt N=$S/max-apres-cable.txt
if [ -s "$A" ] && [ -s "$N" ]; then
	ok v2 "MAINCTRL1 $(awk '$1 == "0x66:0x02" { print $2 }' "$A") -> $(awk '$1 == "0x66:0x02" { print $2 }' "$N"), MCONFIG $(awk '$1 == "0x66:0x10" { print $2 }' "$A") -> $(awk '$1 == "0x66:0x10" { print $2 }' "$N") (avant #97 -> après la sonde, pour information)"
else pasfaite v2 "relevés avant ou après de la MAX77705 absents (parties avant et max77705)"; fi

# v7 : « zvib-b1lte lire » avant, lecture seule, par les gardes de la séance
LA=$S/zvib-lire-avant.txt LP=$S/zvib-lire-apres.txt LD=$S/zvib-lire.diff
if [ ! -x "$ZVIB" ]; then
	pasfaite v7 "$ZVIB absent de l'image (marche 3 pas dans cette 0.5.2) : rien n'est posé ni chargé"
	return 0 2>/dev/null || exit 0
fi
"$ZVIB" lire > "$LA" 2>&1
r=$?
[ "$r" = 0 ] && grep -q '^pwm tcon' "$LA" && ok v7 "zvib-b1lte lire (avant) : $(grep -c ' = ' "$LA") valeurs, dans ${LA##*/}" ||
	ecart v7 "zvib-b1lte lire (avant) : code $r, $(grep -m 1 '^pwm' "$LA" 2>/dev/null)"

# v3 à v6 : sur « o » de x13alx seulement
if ! question v3 "Poser vibreur.on, charger le vibreur et le faire vibrer 300 ms (marche 3, accord de x13alx) ?"; then
	pasfaite v3 "réponse de x13alx : rien n'est posé ni chargé"
	return 0 2>/dev/null || exit 0
fi
pose_temoin VB1 vibreur.on || { arret v3 "vibreur.on impossible à poser : rien n'est chargé"; return 0 2>/dev/null || exit 0; }
# VB2 : hors des gardes de la séance (zvib-b1lte charge ses modules par modprobe)
C=$S/zvib-charger.txt
ecrit VB2 "chargement du vibreur : $ZVIB_CHARGER" env PATH="$CHEMIN_SYS" sh -c "$ZVIB_CHARGER > '$C' 2>&1"
r=$?
cat "$C" 2>/dev/null
ev= i=0
while [ -z "$ev" ] && [ "$i" -le 10 ]; do
	ev=$(awk '/^N: Name=/ { h = ($0 ~ /haptic/) } h && /^H: Handlers=/ { for (i = 2; i <= NF; i++) if ($i ~ /^event[0-9]+$/) { print $i; exit } }' "$PROCF/bus/input/devices" 2>/dev/null)
	[ -n "$ev" ] || { attends 1; i=$((i + 1)); }
done
grep -q 'MODE REEL (/var/lib/ztos/vibreur.on)' "$C" 2>/dev/null && grep -q 'vibreur charge' "$C" 2>/dev/null && t=oui || t=non
if [ -z "$ev" ]; then
	ecart v3 "vibreur pas chargé (code $r, « MODE REEL » et « vibreur charge » vus : $t ; aucune entrée « haptic » après 10 s ; journal : ${C##*/})"
else
	[ "$t" = oui ] && ok v3 "vibreur chargé : « MODE REEL (/var/lib/ztos/vibreur.on) », « vibreur charge », /dev/input/$ev" ||
		ecart v3 "entrée /dev/input/$ev, mais « MODE REEL (/var/lib/ztos/vibreur.on) » ou « vibreur charge » absent (code $r, ${C##*/})"
	ecrit VB3 "vibration de 300 ms par /dev/input/$ev (EVIOCSFF, EV_FF)" python3 -I -B "$D/vibreur.py" "/dev/input/$ev" 300
	r=$?
	if [ "$r" != 0 ]; then ecart v4 "vibration : code $r (voir la ligne au-dessus)"
	elif question v4 "As-tu senti la vibration ?"; then ok v4 "vibration commandée et sentie par x13alx"
	else ecart v4 "vibration commandée sans erreur, PAS sentie par x13alx"; fi
	i=$(irq_max77705) nc=$(nobody_cared)
	[ "$i" = 0 ] && [ "$nc" = 0 ] && ok v5 "après la vibration : compteur max77705 0, 0 « nobody cared »" || arret v5 "après la vibration : compteur « $i », $nc « nobody cared »"
fi
# v8 : « zvib-b1lte lire » après, et le diff (la ligne de titre, datée, écartée)
"$ZVIB" lire > "$LP" 2>&1
r=$?
diff <(tail -n +2 "$LA") <(tail -n +2 "$LP") > "$LD"
n=$(grep -c '^[<>]' "$LD")
[ "$r" = 0 ] && ok v8 "zvib-b1lte lire (après) : ${LP##*/} ; $n ligne(s) différente(s) dans ${LD##*/}$( [ "$n" -gt 0 ] && printf ' : %s' "$(grep '^>' "$LD" | head -n 6 | cut -c3- | tr '\n' ';')")" ||
	ecart v8 "zvib-b1lte lire (après) : code $r"
retire_temoin VB4 vibreur.on && ok v6 "vibreur.on retiré : au prochain démarrage, vibreur au défaut de l'image (modules chargés jusque-là)" ||
	ecart v6 "vibreur.on pas retiré"
