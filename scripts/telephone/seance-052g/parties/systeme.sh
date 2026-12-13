# Partie « systeme » : premier démarrage de la 0.5.2, après « VERDICT systeme
# OK » de l'installation (procédure, section 5). Lue par run.sh. Lecture seule.

# s1 : version et BOOT (écart E1 de la forme B)
vid=$(sed -n 's/^VERSION_ID="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$ETCF/os-release" 2>/dev/null)
nb=$(boot_attendu)
if [ "$vid" = 0.5.2 ] && [ -n "$nb" ] && [ "$nb" = "$(boot_courant)" ]; then
	ok s1 "ztOS 0.5.2, noyau #$nb ($UNAME_R) : os-release et BOOT d'accord (E1 levé)"
else
	arret s1 "os-release « $vid », ZTOS_KERNEL #${nb:-?}, noyau en marche #$(boot_courant) : ce n'est pas la paire 0.5.2 (installation, section 6)"
fi

# s2 : le BOOT porte les deux nouveautés du noyau
n66=$(ls -d "$SYSF"/bus/i2c/devices/*-0066/of_node 2>/dev/null | wc -l)
nbt=0
for d in "$SYSF"/bus/serial/devices/*; do
	readlink "$d/of_node" 2>/dev/null | grep -q '/serial@10840000/bluetooth$' && nbt=$((nbt + 1))
done
[ "$n66" = 1 ] && ok s2 "MAX77705 déclarée dans l'arbre (nœud sur 0x66) : BOOT MAX77705=1" ||
	arret s2 "aucun nœud sur 0x66 ($n66) : BOOT construit sans MAX77705=1 ; les parties max77705 et vibreur n'ont pas d'objet"
[ "$nbt" = 1 ] && ok s3 "Bluetooth : un appareil serdev de serial@10840000/bluetooth : BOOT BT=1" ||
	arret s3 "$nbt appareil(s) serdev du Bluetooth : BOOT construit sans BT=1 ; les parties bt-* n'ont pas d'objet"

# s4 : la console série (0114) : témoin dans les données, getty en marche
t=$VARF/lib/ztos/console-serie.on
e=$(systemctl is-active serial-getty@ttyGS0.service 2>/dev/null)
if [ -f "$t" ] && [ "$e" = active ]; then ok s4 "console série : témoin présent, serial-getty@ttyGS0 $e"
else ecart s4 "console série : témoin $([ -f "$t" ] && echo présent || echo absent), serial-getty@ttyGS0 « $e »"; fi

# s5 : e2fsck des données au démarrage (nouveau en 0.5.2, pre-root-sysdata)
l=$(noyau | grep -i 'e2fsck' | tail -n 1)
case $l in
*'code 0'*) ok s5 "e2fsck des données : « ${l##*] } »" ;;
'') ecart s5 "aucune ligne e2fsck au journal du noyau de ce démarrage" ;;
*) ecart s5 "e2fsck : « ${l##*] } »" ;;
esac

# s6 : l'horloge (052-horloge) : plus de « non confirmée » au démarrage
n=$(noyau | grep -ci 'non confirm')
[ "$n" = 0 ] && ok s6 "RTC : aucune heure « non confirmée » à ce démarrage" || ecart s6 "RTC : $n ligne(s) « non confirmée » (052-horloge.md)"

# s7 : services
f=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
[ -z "${f// /}" ] && ok s7 "0 unité en échec" || ecart s7 "unités en échec : $f"

# s8 : zbt-b1lte de l'image = celui du paquet (les relevés avant et après
# passent par la copie du paquet)
a=$(sha256sum < "$D/tiers/zbt-b1lte" | cut -c1-16) b=$(sha256sum < $USRF/local/sbin/zbt-b1lte 2>/dev/null | cut -c1-16)
[ "$a" = "$b" ] && ok s8 "zbt-b1lte de l'image identique à celui du paquet ($a…)" || ecart s8 "zbt-b1lte de l'image ${b:-absent}… ≠ paquet $a… (relevés faits avec celui du paquet)"

# s9 à s12 : le micro, présence seulement (essais : partie micro)
grep -q 'capture' "$PROCF/asound/pcm" 2>/dev/null && ok s9 "micro : périphérique de capture ALSA ($(grep capture "$PROCF/asound/pcm" | head -n 1 | cut -c1-60))" ||
	ecart s9 "micro : aucune capture dans /proc/asound/pcm (défaut de la 0.5.1)"
g=$(lit "$SYSF/module/snd_zrn_abox_b1lte/parameters/cap_gain")
[ "$g" = 48 ] && ok s10 "micro : cap_gain=48 (+24 dB)" || ecart s10 "micro : cap_gain « $g », attendu 48"
c=$(cd "$TEMOINS" 2>/dev/null && ls -1 *.off *.on 2>/dev/null | grep -v '^console-serie\.on$' | tr '\n' ' ')
[ -z "$c" ] && ok s11 "interrupteurs : aucun témoin dans /var/lib/ztos hors console-serie.on (tout au défaut de l'image)" ||
	ecart s11 "interrupteurs : témoins présents dans /var/lib/ztos : $c"
e=$(interrupteurs_etc)
[ -z "$e" ] && ok s16 "interrupteurs : rien dans /etc/ztos ni dans etc/modifie/ztos des données" ||
	ecart s16 "interrupteurs hors de /var/lib/ztos : $e (la séance n'y écrit jamais)"
# s17 : le codec (LDO18M) en mode « on » par le fichier de l'image, sans codec.off
co=$( [ -f "$ETCF/ztos/codec.on" ] && echo oui || echo non )
cf=$(ls -1 "$TEMOINS/codec.off" "$ETCF/ztos/codec.off" 2>/dev/null | tr '\n' ' ')
[ "$co" = oui ] && [ -z "$cf" ] && ok s17 "codec : /etc/ztos/codec.on de l'image, aucun codec.off (LDO18M commandé à la capture)" ||
	ecart s17 "codec : codec.on de l'image $co ; codec.off : ${cf:-aucun}"
u=${SUDO_USER:-metro} ui=${SUDO_UID:-1000}
n=$(runuser -u "$u" -- env XDG_RUNTIME_DIR="$RUNF/user/$ui" pw-dump 2>/dev/null | grep -c '"zrn-micros"')
[ "$n" -ge 1 ] && ok s12 "micro : source PipeWire « Micros » (zrn-micros) présente" || ecart s12 "micro : pas de source zrn-micros dans pw-dump"

# s13, s14 : le modem, présence seulement (essais : partie modem)
m=$(find "$USRF/lib/modules/$UNAME_R" -name 'zrn-modem-b1lte.ko*' 2>/dev/null | head -n 1)
[ -n "$m" ] && ok s13 "modem : module ${m##*/} présent pour $UNAME_R" || ecart s13 "modem : pas de zrn-modem-b1lte.ko pour $UNAME_R"
z=$USRF/local/sbin/zmodemd-b1lte
if [ ! -x "$z" ] || [ ! -d "$USRF/local/lib/zmodemd" ]; then ecart s14 "modem : lanceur $z ou /usr/local/lib/zmodemd absent de l'image (cb3faef)"
elif pgrep -f zmodemd > /dev/null 2>&1; then ecart s14 "modem : zmodemd présent et DÉJÀ EN MARCHE (attendu : arrêté, zmodemd-b1lte@.service sans [Install])"
else ok s14 "modem : lanceur zmodemd-b1lte et /usr/local/lib/zmodemd présents, zmodemd arrêté (défaut)"; fi

# s15 : réveils (principe 4 ; étude des réveils) : processus créés en 10 s
p1=$(awk '/^processes/ { print $2 }' "$PROCF/stat"); attends 10; p2=$(awk '/^processes/ { print $2 }' "$PROCF/stat")
ok s15 "processus créés : $(( (p2 - p1) / 10 )) par seconde sur 10 s (relevé 052-2 : 44 à 53), mémoire disponible $(awk '/^MemAvailable/ { print int($2 / 1024) }' "$PROCF/meminfo") Mio"
