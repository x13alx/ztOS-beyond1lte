#!/bin/bash
# micro.sh : les micros du S10 en un coup par bloc (séance matériel de la 0.5).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06,
# branche materiel-05. Plan : docs/seances/seance-materiel-05.md ; marches et
# attendus : docs/procedures/procedure-micro.md (elle fait foi en cas d'écart).
#
# Sur le téléphone, utilisateur ordinaire (sudo demandé au début) :
#   bash micro.sh lire    bloc 1, BOOT normal, LECTURE SEULE :
#                         contrôle, M2 (référence), M1, M3 bis
#                         -> ~/micro-lire.txt
#   bash micro.sh probe   après « sudo touch /etc/ztos/micro.probe ; sudo reboot » :
#                         M1 relu, M2a si LDO18M éteint (ÉCRITURE PMIC),
#                         M4 (ÉCRITURE : GPIO du codec, reset, SPI)
#                         -> ~/micro-probe.txt
#   bash micro.sh on      après « sudo touch /etc/ztos/micro.on ; sudo reboot » :
#                         M1 relu, M2a si besoin, M5 (ÉCRITURE : codec,
#                         UAIF0, son horloge) -> ~/micro-on.txt
#   bash micro.sh capture-sim   M6 en SIMULATION (BOOT normal, micro.* absents)
#                         -> ~/micro-capture-sim.txt
#   bash micro.sh capture après « sudo touch /etc/ztos/micro.on ; sudo reboot » :
#                         M6 (ÉCRITURE) : 5 s des deux micros, niveau mesuré,
#                         ~/micro-dmic1.wav et ~/micro-dmic2.wav (0600)
#                         -> ~/micro-capture.txt
#   bash micro.sh parole  même démarrage armé (micro.on) : l'essai « parle
#                         devant le téléphone » : 5 s de silence, puis 5 s de
#                         parole ; jugé sur l'écart de niveau de chaque micro.
#                         AUCUN son n'est gardé, ni fichier ni envoi : seuls
#                         les niveaux -> ~/micro-parole.txt
#
# Règle 11 : chaque écriture est précédée de sa liste et attend « oui »
# tapé par x13alx ; toute autre réponse arrête sans rien écrire. Au premier
# écart : ligne « ARRET … », rien d'autre n'est fait.
# Le fichier se termine TOUJOURS par la ligne FIN ; sans elle, le script
# n'est pas allé au bout (téléphone figé, Ctrl+C).
# Aucun identifiant n'est lu ni écrit (règle 3).

# MICRO_R : racine d'ESSAI (scripts/test-micro-codec-b1lte.sh) ; vide sur le téléphone
R=${MICRO_R:-}
P=$R/sys/module/snd_zrn_abox_b1lte/parameters
Z=$R/etc/ztos
# >>> codec-image
# codec.on de l'image (ztOS 0.5.2, layer.sh ; 2026-12-11) : gardé, jamais posé
# ni retiré ici, et il donne le mode « on » de zacpm-b1lte (codec etat lit
# quand même, sans rien écrire). Seulement un vrai fichier, sur une image
# 0.5.2 ou plus (VERSION_ID d'os-release) ; sur la 0.5.1, un codec.on trouvé
# au départ reste un reste de séance : ARRET, comme avant.
version_image() { sed -n 's/^VERSION_ID="\{0,1\}\([0-9][0-9.]*\)"\{0,1\}$/\1/p' "$R/usr/lib/os-release" "$R/etc/os-release" 2>/dev/null | head -n 1; }
codec_image() {
	local v; v=$(version_image)
	[ -n "$v" ] && [ -f "$Z/codec.on" ] && [ ! -L "$Z/codec.on" ] && [ "$(printf '%s\n' 0.5.2 "$v" | sort -V | head -n 1)" = 0.5.2 ]
}
CODEC_IMAGE=0; codec_image && CODEC_IMAGE=1
pose_codec() { [ "$CODEC_IMAGE" = 1 ] || sudo touch "$Z/codec.on"; }
retire_codec() { [ "$CODEC_IMAGE" = 1 ] || sudo rm -f "$Z/codec.on"; }
# les fichiers de mode posés, sans le codec.on de l'image
modes_poses() { ls "$Z"/micro.* "$Z"/codec.* 2>/dev/null | grep -vx "$([ "$CODEC_IMAGE" = 1 ] && echo "$Z/codec.on")"; }
# <<< codec-image
ETAPE=${1:-}
case $ETAPE in lire|probe|on|capture-sim|capture|parole) ;; *) echo "usage : bash micro.sh lire | probe | on | capture-sim | capture | parole" >&2; exit 2 ;; esac
# >>> micro-parole
# juge_parole SILENCE PAROLE : les deux sorties de « micro-capture.py mesure ».
# Pour chaque micro, le niveau efficace en parlant doit dépasser celui du
# silence de 6 dB au moins. 6 dB, c'est le double d'amplitude : sous ce seuil
# on ne distingue pas la voix du bruit de fond d'une mesure à l'autre ; une voix
# à 30 cm d'un micro qui marche le dépasse de 15 à 30 dB. Affiche une ligne par
# micro ; code 1 si un micro ne suit pas, ou si un niveau manque.
juge_parole() {
	local m s p d r=0
	for m in dmic1 dmic2; do
		s=$(sed -n "s/^$m .*efficace \(-\{0,1\}[0-9.]*\) dBFS.*/\1/p" <<<"$1" | tail -n 1)
		p=$(sed -n "s/^$m .*efficace \(-\{0,1\}[0-9.]*\) dBFS.*/\1/p" <<<"$2" | tail -n 1)
		if [ -z "$s" ] || [ -z "$p" ]; then echo "$m : niveau absent (silence « $s », parole « $p »)"; r=1; continue; fi
		d=$(awk -v s="$s" -v p="$p" 'BEGIN { printf "%.1f", p - s }')
		if awk -v d="$d" 'BEGIN { exit !(d >= 6) }'; then echo "$m : silence $s dBFS, parole $p dBFS, ecart +$d dB : la voix est captee"
		else echo "$m : silence $s dBFS, parole $p dBFS, ecart $d dB (6 dB attendus au moins)"; r=1; fi
	done
	return $r
}
# <<< micro-parole
CAPTURE=$(dirname "$0")/micro-capture.py
SORTIE=$HOME/micro-$ETAPE.txt
REF=$HOME/micro-lire.txt
ARRETS=0

sudo -v || { echo "sudo refusé : rien n'est fait" >&2; exit 2; }
# le tee dans sa propre session (setsid) : ni Ctrl+C ni la fermeture du
# Terminal ne l'atteignent, le résultat arrive toujours au fichier (un trap ''
# dans la substitution ne tient pas à l'exec : vérifié le 2026-12-11)
exec > >(exec setsid tee "$SORTIE") 2>&1

# CONFORME seulement si la dernière ligne utile est atteinte (FINI=1) ; un
# signal ou une sortie avant : INTERROMPU (2026-12-11)
FINI=0 SIGNAL=''
fin() {
	local rc=$? r
	if [ -n "$SIGNAL" ]; then echo "interrompu : signal $SIGNAL"; r=INTERROMPU
	elif [ "$ARRETS" != 0 ]; then r=ARRET
	elif [ "$FINI" = 1 ]; then r=CONFORME
	else echo "interrompu : sortie avant la fin (code $rc)"; r=INTERROMPU; fi
	echo "== resultat : $r"
	echo FIN
	sync
}
trap fin EXIT
trap 'SIGNAL=INT; exit 130' INT
trap 'SIGNAL=TERM; exit 143' TERM
trap 'SIGNAL=HUP; exit 129' HUP
section() { echo; echo "== $*"; sync; }
stop() { echo "ARRET $*"; ARRETS=1; exit 1; }
accord() {
	echo "== ACCORD DEMANDE : $*"
	printf '\nTaper oui pour faire cette ecriture (autre chose : arret, rien ecrit) : ' > /dev/tty
	local r
	read -r r < /dev/tty
	echo "reponse : $r"
	# ni oui, ni non, ni vide (une faute de frappe) : la question une seconde fois
	case $r in oui | non | '') ;; *) printf 'Ni oui ni non. Taper oui ou non : ' > /dev/tty; read -r r < /dev/tty; echo "reponse (2e) : $r" ;; esac
	[ "$r" = oui ] || stop "accord non donne : rien n'est ecrit"
}
param() { cat "$P/$1" 2>&1; }
champ() { grep -o "$1=[0-9a-f]*" <<<"$2" | head -n 1 | cut -d= -f2; }	# champ NOM "texte" (hex/décimal)
# zacpm : affiche la sortie, arrêt sur les mots de la procédure
zacpm() {
	local s r
	s=$(sudo zacpm-b1lte codec "$@" 2>&1); r=$?
	echo "$s"
	grep -q -E "REFUSE|l'APM rend|pas de reponse|ECRITURE NON CONFIRMEE" <<<"$s" && stop "zacpm-b1lte codec $* : $(grep -m1 -E "REFUSE|l'APM rend|pas de reponse|ECRITURE NON CONFIRMEE" <<<"$s")"
	[ $r = 0 ] || stop "zacpm-b1lte codec $* : code $r"
	ZACPM=$s
}
journal_son() { journalctl -k -b --no-pager -o short-monotonic | grep 'snd-zrn-abox-b1lte' | tail -n "${1:-20}"; }

# lecture de LDO18M (M1) : pose ETAT18 (ALLUME, ETEINT) ; codec.read le temps de la lecture
m1() {
	section "M1 : LDO17M et LDO18M lus par l'ACPM (aucune ecriture PMIC)"
	local m a=read
	if [ "$CODEC_IMAGE" = 1 ]; then
		# l'image a codec.on : mode « on », codec.read inutile (on passe avant read)
		[ ! -e "$Z/codec.off" ] || stop "codec.off pose : rien n'est lu"
		a=on; echo "codec.on de l'image (0.5.2) : garde ; lecture en mode on"
	else
		[ -e "$Z/codec.on" ] || [ -e "$Z/codec.off" ] && stop "codec.on ou codec.off deja pose : $(ls "$Z"/codec.* 2>&1 | tr '\n' ' ')"
		sudo touch "$Z/codec.read" || stop "codec.read non pose"
	fi
	m=$(zacpm-b1lte codec mode); echo "codec mode : $m"
	[ "$m" = "$a" ] || { [ "$CODEC_IMAGE" = 1 ] || sudo rm -f "$Z/codec.read"; stop "codec mode $m, attendu $a"; }
	zacpm etat
	[ "$CODEC_IMAGE" = 1 ] || sudo rm -f "$Z/codec.read"
	echo "codec mode apres : $(zacpm-b1lte codec mode)"
	grep -qE "CODEC $([ "$CODEC_IMAGE" = 1 ] && echo '(LECTURE|ECRITURE)' || echo LECTURE)" <<<"$ZACPM" || stop "pas de « CODEC LECTURE »"
	grep -q 'LDO17M (0x56.* : lu 0xec ' <<<"$ZACPM" || stop "LDO17M autre que 0xec"
	grep 'LDO18M (0x57' <<<"$ZACPM" | grep -q 'vsel 40,' || stop "VSEL de LDO18M autre que 40"
	if grep -q 'LDO18M ALLUME' <<<"$ZACPM"; then ETAT18=ALLUME
	elif grep -q 'LDO18M ETEINT' <<<"$ZACPM"; then ETAT18=ETEINT
	else stop "etat de LDO18M illisible"; fi
	echo "LDO18M : $ETAT18"
}
# M2a : LDO18M allumé (écriture PMIC, bits 7:6 de 0x57 seulement)
m2a() {
	section "M2a : LDO18M allume (ECRITURE PMIC)"
	accord "PMIC S2MPS19, registre 0x57 (LDO18M), bits 7:6 seulement : 0x28 -> 0xe8, puis 5 ms ; RESTE apres un redemarrage (retour : zacpm-b1lte codec off)"
	pose_codec || stop "codec.on non pose"
	zacpm on
	grep -q 'LDO18M allume' <<<"$ZACPM" || { retire_codec; stop "pas de « LDO18M allume »"; }
	zacpm etat
	retire_codec
	grep -q 'LDO18M ALLUME' <<<"$ZACPM" || stop "relu : LDO18M pas ALLUME"
	echo "codec mode apres : $(zacpm-b1lte codec mode)"
}
# entête commun
section "micro.sh $ETAPE : $(date '+%F %T')"
uname -v
grep '^VERSION=' /etc/os-release
echo "fichiers de mode : $(ls $Z/micro.* $Z/codec.* 2>/dev/null | tr '\n' ' ')"
[ -r "$P/mic_mode" ] || stop "module du son absent (snd_zrn_abox_b1lte)"
MM=$(param mic_mode); echo "mic_mode : $MM"

case $ETAPE in
lire)
	[ "$MM" = 1 ] || stop "mic_mode $MM, attendu 1 (dry)"
	[ -z "$(modes_poses)" ] || stop "un fichier micro.* ou codec.* est deja pose"
	a=dry; [ "$CODEC_IMAGE" = 0 ] || a=on
	C=$(zacpm-b1lte codec mode); echo "codec mode : $C"; [ "$C" = "$a" ] || stop "codec mode $C, attendu $a"

	section "M2 : codec_state (reference pour M4 et M5, lecture seule)"
	S=$(param codec_state); echo "codec_state : $S"
	[ "$(champ up "$S")" = 0 ] && [ "$(champ mic "$S")" = 0 ] || stop "up ou mic non nul avant tout"

	m1

	section "M3 bis : simulation sur le telephone (aucun acces materiel)"
	if [ "$CODEC_IMAGE" = 1 ]; then echo "codec.on de l'image : pas de simulation de zacpm-b1lte (mode on)"
	else zacpm etat; grep -q 'CODEC SIMULATION' <<<"$ZACPM" || stop "pas de « CODEC SIMULATION »"; fi
	N0=$(journalctl -k -b --no-pager | grep -c 'snd-zrn-abox-b1lte: sim:')
	echo 1 | sudo tee $P/mic_probe >/dev/null || stop "mic_probe=1 (simulation) refuse"
	R=$(param mic_probe); echo "mic_probe : $R"
	N1=$(journalctl -k -b --no-pager | grep -c 'snd-zrn-abox-b1lte: sim:')
	echo "lignes sim: au journal : $N0 avant, $N1 apres"
	[ "$(champ up "$R")" = 1 ] && [ "$(champ id "$R")" = 6371 ] && [ "$(champ mode "$R")" = 1 ] || stop "attendu up=1 id=6371 mode=1"
	[ "$(champ sim_writes "$R")" -gt 0 ] 2>/dev/null || stop "sim_writes nul"
	[ "$N1" -gt "$N0" ] || stop "aucune ligne sim: nouvelle"
	journal_son 5
	echo
	echo "Suite (M4) : LDO18M $ETAT18 ; avec l'accord de x13alx : sudo touch /etc/ztos/micro.probe ; sudo reboot ; puis bash micro.sh probe"
	;;

capture-sim)
	[ "$MM" = 1 ] || stop "mic_mode $MM, attendu 1 (dry)"
	section "M6 : capture, SIMULATION (registres de l'ABOX et tables du SysMMU lus, rien d'ecrit)"
	sudo python3 -I "$CAPTURE" sim; r=$?
	[ $r = 0 ] || stop "simulation de la capture : code $r"
	;;

probe|on|capture|parole)
	[ -s "$REF" ] && grep -qx FIN "$REF" && grep -q '^== resultat : CONFORME' "$REF" || stop "$REF absent ou non conforme : faire d'abord micro.sh lire"
	S0=$(sed -n 's/^codec_state : //p' "$REF" | head -n 1)
	[ -n "$S0" ] || stop "reference codec_state absente de $REF"
	if [ "$ETAPE" = probe ]; then VOULU=2; F=micro.probe; else VOULU=3; F=micro.on; fi
	[ "$MM" = "$VOULU" ] || stop "mic_mode $MM, attendu $VOULU ($Z/$F pose avant le redemarrage ?)"
	R=$(param mic_probe); echo "mic_probe avant : $R"
	[ "$(champ up "$R")" = 0 ] || stop "codec deja allume avant la marche"

	m1
	[ "$ETAT18" = ALLUME ] || m2a

	if [ "$ETAPE" = probe ]; then
		section "M4 : mic_probe=1 reel (ECRITURE)"
		accord "broches gpp0-4..7 (SPI) et gpg1-0 (reset, tenu 20 ms) de PERIC0, puis 38 registres du codec (correctif de Samsung) ; rien d'autre"
		echo 1 | sudo tee $P/mic_probe >/dev/null; echo "ecriture mic_probe=1 : code $?"
		R=$(param mic_probe); echo "mic_probe : $R"
		S=$(param codec_state); echo "codec_state : $S"
		journal_son 20
		[ "$(champ id "$R")" = ffff ] && stop "id ffff : le codec ne repond pas (LDO18M ?)"
		[ "$(champ up "$R")" = 1 ] && [ "$(champ id "$R")" = 6371 ] && [ "$(champ boot "$R")" = 0080 ] &&
			[ "$(champ errors "$R")" = 0 ] && [ "$(champ mode "$R")" = 2 ] && [ "$(champ sim_writes "$R")" = 0 ] ||
			stop "attendu up=1 id=6371 boot=0080 errors=0 mode=2 sim_writes=0"
		# gpg1 : seule la broche 0 (reset) change ; le reste (révision du modem gpg1-2..5, vibreur gpg1-7) identique
		g0=$(grep -o 'gpg1 con=[0-9a-f]* dat=[0-9a-f]* pud=[0-9a-f]*' <<<"$S0"); g1=$(grep -o 'gpg1 con=[0-9a-f]* dat=[0-9a-f]* pud=[0-9a-f]*' <<<"$S")
		echo "gpg1 avant (M2) : $g0"; echo "gpg1 apres      : $g1"
		c0=$(champ con "$g0") c1=$(champ con "$g1") d0=$(champ dat "$g0") d1=$(champ dat "$g1") p0=$(champ pud "$g0") p1=$(champ pud "$g1")
		[ $((0x$c0 & 0xfffffff0)) = $((0x$c1 & 0xfffffff0)) ] && [ $((0x$d0 & 0xfe)) = $((0x$d1 & 0xfe)) ] &&
			[ $((0x$p0 & 0xfffffff0)) = $((0x$p1 & 0xfffffff0)) ] || stop "gpg1 : une broche autre que gpg1-0 a change"
		[ $((0x$d1 & 1)) = 1 ] || stop "gpg1-0 (reset) pas haut"
		echo "gpp0 avant : $(grep -o 'gpp0 con=[0-9a-f]* dat=[0-9a-f]* pud=[0-9a-f]*' <<<"$S0")"
		echo "gpp0 apres : $(grep -o 'gpp0 con=[0-9a-f]* dat=[0-9a-f]* pud=[0-9a-f]*' <<<"$S")"

		section "M4 : mic=1 doit etre refuse en mic_mode=2 (rien d'ecrit)"
		echo 1 | sudo tee $P/mic >/dev/null 2>&1 && stop "mic=1 accepte en mic_mode=2"
		journal_son 3
		journalctl -k -b --no-pager | grep -q 'mic=1 refused: mic_mode=2' || stop "pas de « mic=1 refused: mic_mode=2 »"
		R2=$(param mic_probe); echo "mic_probe : $R2"
		[ "$(champ errors "$R2")" = 0 ] || stop "errors= a monte"
	elif [ "$ETAPE" = parole ]; then
		section "M6 bis : parle devant le telephone (ECRITURE ; aucun son garde)"
		accord "codec et UAIF0 comme en M5, sans la tonalite ; ABOX comme en M6 ; deux captures de 5 s (silence, puis ta voix) dont RIEN n'est garde : ni fichier, ni envoi, seulement les niveaux ; puis tout remis"
		echo 1 | sudo tee $P/mic_probe >/dev/null; echo "ecriture mic_probe=1 : code $?"
		R=$(param mic_probe); echo "mic_probe : $R"
		[ "$(champ up "$R")" = 1 ] && [ "$(champ id "$R")" = 6371 ] && [ "$(champ errors "$R")" = 0 ] && [ "$(champ mode "$R")" = 3 ] ||
			stop "attendu up=1 id=6371 errors=0 mode=3"
		dire() { printf '\a\n>>> %s\n' "$1" > /dev/tty; echo ">>> $1"; }
		dire "SILENCE : ne dis rien, ne touche a rien (5 s, depart dans 3 s)"; sleep 3
		S=$(sudo python3 -I "$CAPTURE" mesure 2>&1); r1=$?; echo "$S"
		[ $r1 = 0 ] || stop "capture du silence : code $r1 (voir ECHEC ci-dessus)"
		dire "PARLE maintenant, a voix normale, telephone devant toi (5 s, depart dans 3 s)"; sleep 3
		V=$(sudo python3 -I "$CAPTURE" mesure 2>&1); r2=$?; echo "$V"
		dire "c'est fini, merci"
		journal_son 8
		R2=$(param mic_probe); echo "mic_probe : $R2 ; mic $(param mic)"
		[ $r2 = 0 ] || stop "capture de la parole : code $r2 (voir ECHEC ci-dessus)"
		[ "$(param mic)" = 0 ] || stop "mic pas revenu a 0"
		[ "$(champ errors "$R2")" = 0 ] || stop "errors= a monte"
		echo "-- jugement (ecart entre silence et parole, par micro)"
		juge_parole "$S" "$V" || stop "un micro ne suit pas la voix"
		ls "$HOME"/micro-parole*.wav >/dev/null 2>&1 && stop "un fichier de son existe : il ne devrait pas"
		echo "aucun son garde : ni fichier, ni envoi"
	elif [ "$ETAPE" = capture ]; then
		section "M6 : capture des deux micros (ECRITURE)"
		accord "codec et UAIF0 comme en M5, sans la tonalite ; ABOX : ROUTE_CTRL1 0x18c50044 bits 3:0 <- 8 (et SPUM_CTRL0 0x18c50300 bit 7 <- 0), messages SIFM0 et WDMA1 ; 5 s ENREGISTREES, gardees ici et envoyees au PC ; puis tout remis. Parle pendant l'essai"
		echo 1 | sudo tee $P/mic_probe >/dev/null; echo "ecriture mic_probe=1 : code $?"
		R=$(param mic_probe); echo "mic_probe : $R"
		[ "$(champ up "$R")" = 1 ] && [ "$(champ id "$R")" = 6371 ] && [ "$(champ errors "$R")" = 0 ] && [ "$(champ mode "$R")" = 3 ] ||
			stop "attendu up=1 id=6371 errors=0 mode=3"
		rm -f "$HOME/micro-dmic1.wav" "$HOME/micro-dmic2.wav"
		sudo python3 -I "$CAPTURE" reel "$HOME"; r=$?
		sudo chown "$(id -u):$(id -g)" "$HOME"/micro-dmic[12].wav 2>/dev/null
		journal_son 8
		R2=$(param mic_probe); echo "mic_probe : $R2 ; mic $(param mic)"
		[ $r = 0 ] || stop "capture : code $r (voir ECHEC ci-dessus)"
		[ "$(param mic)" = 0 ] || stop "mic pas revenu a 0"
		[ "$(champ errors "$R2")" = 0 ] || stop "errors= a monte"
	else
		section "M5 : tonalite, puis micros (ECRITURE)"
		accord "codec : IN3L et IN4L (DMIC1, DMIC2), AIF1 TX1 et TX2, SYSCLK 0444, gain +6 dB (99 ecritures en simulation) ; SoC : diviseur et mux de l'UAIF0 (CMU_AUD), broches gpb0, UAIF0_CTRL0/1, QCH du BCLK (9 ecritures) ; puis mic=0"
		echo 1 | sudo tee $P/mic_probe >/dev/null; echo "ecriture mic_probe=1 : code $?"
		R=$(param mic_probe); echo "mic_probe : $R"
		[ "$(champ up "$R")" = 1 ] && [ "$(champ id "$R")" = 6371 ] && [ "$(champ errors "$R")" = 0 ] && [ "$(champ mode "$R")" = 3 ] ||
			stop "attendu up=1 id=6371 errors=0 mode=3"
		echo 1 | sudo tee $P/mic_tone >/dev/null; echo "mic_tone : $(param mic_tone)"
		echo 1 | sudo tee $P/mic >/dev/null; echo "ecriture mic=1 : code $?"
		S=$(param codec_state); echo "codec_state : $S"
		J=$(journal_son 20); echo "$J"
		echo 0 | sudo tee $P/mic >/dev/null; echo "ecriture mic=0 : code $?"
		journal_son 2
		R2=$(param mic_probe); echo "mic_probe : $R2"
		grep -q 'codec mics on (inputs 00a0, AIF1 TX 0003, sysclk 0444, gain +6.0 dB' <<<"$J" || stop "pas de « codec mics on (inputs 00a0, AIF1 TX 0003, sysclk 0444, gain +6.0 dB »"
		grep 'mic on (32 bit)' <<<"$J" | grep -qv SIMULATION || stop "pas de « mic on (32 bit) » sans SIMULATION"
		[ "$(champ up "$S")" = 1 ] && [ "$(champ mic "$S")" = 1 ] || stop "codec_state : attendu up=1 mic=1 pendant la marche"
		journalctl -k -b --no-pager | tail -n 50 | grep -q 'snd-zrn-abox-b1lte: mic off' || stop "pas de « mic off »"
		[ "$(champ errors "$R2")" = 0 ] || stop "errors= a monte"
		echo "(uaif0 status a lire a la main dans codec_state ci-dessus, compare a M2)"
	fi

	section "fin de la marche : $Z/$F retire (retour a dry au prochain redemarrage)"
	sudo rm -f "$Z/$F"
	echo "fichiers de mode : $(ls $Z/micro.* $Z/codec.* 2>/dev/null | tr '\n' ' ')"
	[ "$ETAPE" = probe ] && echo "Suite (M5), avec l'accord de x13alx : sudo touch /etc/ztos/micro.on ; sudo reboot ; puis bash micro.sh on"
	;;
esac
FINI=1
exit 0
