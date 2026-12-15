#!/bin/bash
# test-zmodemd-lanceur-b1lte : essai à vide du lanceur de zmodemd
# (devices/samsung-beyond1lte/overlay/usr/local/sbin/zmodemd-b1lte), de son
# unité, de choix_modem (build-boot-b1lte.sh) et de controle_modem
# (layer.sh). Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-12 (0.5.2, décision de x13alx : zmodemd dans l'image).
# Dans WSL, sans root, quelques secondes ; rien du téléphone.
#
#   L  le lanceur sous dash, dans un faux téléphone (faux /sys, /dev, insmod,
#      blockdev, python3) : coupure, partitions (nombre, taille, lecture
#      seule), modes sim et reel, module déjà chargé, marque restée, insmod
#      en échec, périphériques absents, arguments
#   B  choix_modem tiré tel quel de build-boot-b1lte.sh ; le module dans
#      ROOT_MODS et dans la liste de controle_modules de l'image
#   C  controle_modem tiré tel quel de layer.sh : une racine posée comme la
#      couche passe ; chaque faute est refusée
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LANCEUR=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zmodemd-b1lte
UNITE=$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/zmodemd-b1lte@.service
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
command -v dash >/dev/null || { echo "dash absent"; exit 1; }

# --- faux outils
B=$T/bin; mkdir -p "$B"
cat > "$B/insmod" <<'EOF'
#!/bin/sh
echo "insmod $*" >> "$Z/appels"
[ ! -e "$Z/insmod-refuse" ] || exit 1
s=Y; case " $* " in *" sim=0 "*) s=N ;; esac
mkdir -p "$Z/sys/module/zrn_modem_b1lte/parameters"
echo "$s" > "$Z/sys/module/zrn_modem_b1lte/parameters/sim"
[ -e "$Z/sans-peripheriques" ] || for p in umts_boot0 umts_ipc0 umts_rfs0; do ln -sf /dev/null "$Z/dev/$p"; done
EOF
cat > "$B/blockdev" <<'EOF'
#!/bin/sh
echo "blockdev $*" >> "$Z/appels"
if [ "$1" = --setro ]; then [ ! -e "$Z/setro-refuse" ] || exit 1; echo 1 > "$Z/ro/${2##*/}"; exit 0; fi
[ "$1" = --getro ] || exit 1
cat "$Z/ro/${2##*/}" 2>/dev/null || echo 0
EOF
cat > "$B/python3" <<'EOF'
#!/bin/sh
echo "python3 $*" >> "$Z/appels"
case " $* " in
*" copie-nv "*)
	[ ! -e "$Z/efs-ecrit" ] || echo x >> "$Z/dev/sda3"
	[ ! -e "$Z/copie-refuse" ] || exit 3
	mkdir -p "$Z/etat/nv" && echo nv > "$Z/etat/nv/origine.bin" ;;
*" verifie "*) [ ! -e "$Z/verifie-refuse" ] || exit 1 ;;
esac
exit 0
EOF
chmod 755 "$B"/*

neuf() {	# un faux téléphone dans $Z : les quatre partitions, en lecture seule
	Z=$(mktemp -d "$T/z.XXXXXX"); export Z
	mkdir -p "$Z"/{sys/class/block,dev,etat,ro,donnees,ztos,mod/7.3.7-essai/extra}
	: > "$Z/appels"; : > "$Z/kmsg"
	echo "console=tty0 zboot.chg=reel" > "$Z/cmdline"
	: > "$Z/mod/7.3.7-essai/extra/zrn-modem-b1lte.ko"
	part sda10 radio 102400
	part sda3 efs 40960
	part sda7 sec_efs 40960
	part sda12 cpefs 12288
	echo efs > "$Z/dev/sda3"
	mkdir -p "$Z/etat/nv"; echo nv > "$Z/etat/nv/origine.bin"	# copie de NV déjà faite (sauf essais N)
}
part() {	# part DEV PARTNAME SECTEURS [ro]
	mkdir -p "$Z/sys/class/block/$1"
	printf 'DEVNAME=%s\nPARTNAME=%s\n' "$1" "$2" > "$Z/sys/class/block/$1/uevent"
	echo "$3" > "$Z/sys/class/block/$1/size"
	echo "${4:-1}" > "$Z/sys/class/block/$1/ro"; echo "${4:-1}" > "$Z/ro/$1"
}
zm() {	# zm ARG… : le lanceur sous dash, sortie dans $Z/sortie, code dans $Z/code
	ZM_CMDLINE=$Z/cmdline ZM_SYS=$Z/sys ZM_DEV=$Z/dev ZM_ETAT=$Z/etat ZM_MODULES=$Z/mod \
		ZM_KREL=7.3.7-essai ZM_DEMON=/usr/local/lib/zmodemd/zmodemd.py ZM_INSMOD=$B/insmod \
		ZM_BLOCKDEV=$B/blockdev ZM_PYTHON=$B/python3 ZM_SYNC=true ZM_SLEEP=true ZM_KMSG=$Z/kmsg \
		ZM_ATTENTE=2 ZM_DONNEES=$Z/donnees ZM_ZTOS=$Z/ztos dash "$LANCEUR" "$@" > "$Z/sortie" 2>&1
	echo $? > "$Z/code"
}
code() { cat "$Z/code"; }
ins() { grep '^insmod ' "$Z/appels" | paste -sd'|'; }
lance() { grep -c '^python3 .* demon$' "$Z/appels"; }
# panne : la cause publiée par le lanceur avant un arrêt franc (0.6), ou rien
panne() { sed -n 's|^python3 -I /usr/local/lib/zmodemd/zmodemd.py panne ||p' "$Z/appels" | paste -sd'|'; }

echo "--- L : le lanceur"
dash -n "$LANCEUR" && pass "L syntaxe (dash)" || fail "L syntaxe"
neuf; zm demarrer sim
[ "$(code)" = 0 ] && [ "$(ins)" = "insmod $Z/mod/7.3.7-essai/extra/zrn-modem-b1lte.ko sim=1" ] &&
	[ "$(grep '^python3 ' "$Z/appels")" = "python3 -I /usr/local/lib/zmodemd/zmodemd.py demon" ] &&
	pass "L sim : insmod sim=1, puis python3 -I zmodemd.py demon" || fail "L sim : code $(code), $(paste -sd'|' "$Z/appels") ; $(tail -n 2 "$Z/sortie" | paste -sd'|')"
[ ! -e "$Z/etat/chargement" ] && [ "$(stat -c %a "$Z/etat")" = 700 ] && pass "L marque retirée après le chargement, état en 700" || fail "L marque ou droits"
grep -q 'zboot| modem: module en SIMULATION' "$Z/kmsg" && pass "L dit au journal du noyau" || fail "L kmsg : $(paste -sd'|' "$Z/kmsg")"
neuf; zm demarrer reel
[ "$(code)" = 0 ] && [ "$(ins)" = "insmod $Z/mod/7.3.7-essai/extra/zrn-modem-b1lte.ko sim=0 sys_rev=0xaa" ] && [ "$(lance)" = 1 ] &&
	pass "L reel : insmod sim=0 sys_rev=0xaa (séance 2), puis le démon" || fail "L reel : $(ins)"
neuf; echo "console=tty0 zboot.modem=off" > "$Z/cmdline"; zm demarrer reel
[ "$(code)" = 0 ] && [ ! -s "$Z/appels" ] && grep -q 'coupe (zboot.modem=off)' "$Z/sortie" &&
	pass "L zboot.modem=off : rien (ni lecture, ni insmod, ni démon)" || fail "L coupure : $(paste -sd'|' "$Z/appels")"
neuf; echo "console=tty0 zboot.modem=offx" > "$Z/cmdline"; zm demarrer sim
[ "$(lance)" = 1 ] && pass "L « zboot.modem=offx » n'est pas la coupure" || fail "L offx"
neuf; part sda3 efs 40960 0; zm demarrer sim
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && [ "$(lance)" = 0 ] && grep -q 'efs sda3 lecture_seule=non' "$Z/sortie" &&
	pass "L efs inscriptible : refus, rien chargé" || fail "L efs ro : $(cat "$Z/sortie")"
neuf; echo 1 > "$Z/sys/class/block/sda10/ro"; echo 0 > "$Z/ro/sda10"; zm demarrer sim
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && pass "L radio : ro du noyau sans getro : refus" || fail "L radio getro"
neuf; part sda30 efs 40960; zm demarrer sim
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && grep -q '2 partition(s) PARTNAME=efs' "$Z/sortie" && pass "L deux partitions efs : refus (règle 12)" || fail "L deux efs"
neuf; rm -rf "$Z/sys/class/block/sda12"; zm demarrer sim
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && pass "L cpefs absente : refus" || fail "L cpefs absente"
neuf; echo 102401 > "$Z/sys/class/block/sda10/size"; zm demarrer sim
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && grep -q 'radio (sda10) : 52429312 octets, attendu 52428800' "$Z/sortie" && pass "L radio d'une autre taille : refus" || fail "L taille"
neuf; mkdir -p "$Z/sys/module/zrn_modem_b1lte/parameters"; echo Y > "$Z/sys/module/zrn_modem_b1lte/parameters/sim"
for p in umts_boot0 umts_ipc0 umts_rfs0; do ln -s /dev/null "$Z/dev/$p"; done; zm demarrer sim
[ "$(code)" = 0 ] && [ -z "$(ins)" ] && [ "$(lance)" = 1 ] && pass "L module déjà chargé en sim, demande sim : pas d'insmod, le démon" || fail "L déjà chargé"
neuf; mkdir -p "$Z/sys/module/zrn_modem_b1lte/parameters"; echo Y > "$Z/sys/module/zrn_modem_b1lte/parameters/sim"; zm demarrer reel
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && [ "$(lance)" = 0 ] && grep -q 'jamais de rmmod' "$Z/sortie" &&
	pass "L chargé en sim, demande reel : refus, jamais de rmmod" || fail "L sim puis reel"
neuf; : > "$Z/etat/chargement"; zm demarrer sim
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && grep -q "n'a pas abouti" "$Z/sortie" && pass "L marque restée : pas de nouvel essai" || fail "L marque"
neuf; : > "$Z/insmod-refuse"; zm demarrer sim
[ "$(code)" = 3 ] && [ -e "$Z/etat/chargement" ] && [ "$(lance)" = 0 ] && pass "L insmod en échec : marque gardée, pas de démon" || fail "L insmod refusé"
neuf; : > "$Z/sans-peripheriques"; zm demarrer sim
[ "$(code)" = 3 ] && [ "$(lance)" = 0 ] && grep -q 'peripheriques absents apres 2 s : umts_boot0 umts_ipc0 umts_rfs0' "$Z/sortie" &&
	pass "L périphériques absents : refus après l'attente" || fail "L périphériques : $(tail -n 1 "$Z/sortie")"
neuf; rm "$Z/mod/7.3.7-essai/extra/zrn-modem-b1lte.ko"; zm demarrer sim
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && grep -q 'BOOT sans MODEM=1' "$Z/sortie" && pass "L module absent : refus" || fail "L module absent"
echo "--- P : arrêt franc, cause publiée (0.6, ligne 2.6)"
neuf; part sda3 efs 40960 0; zm demarrer reel
[ "$(code)" = 3 ] && [ "$(panne)" = partitions ] && pass "P efs inscriptible : code 3, modem_cause=partitions publiée" || fail "P partitions : $(code) $(panne)"
neuf; : > "$Z/etat/chargement"; zm demarrer reel
[ "$(code)" = 3 ] && [ "$(panne)" = module ] && pass "P marque de chargement : code 3, cause module" || fail "P module : $(code) $(panne)"
neuf; : > "$Z/sans-peripheriques"; zm demarrer sim
[ "$(code)" = 3 ] && [ "$(panne)" = peripheriques ] && pass "P périphériques absents : code 3, cause peripheriques" || fail "P périphériques : $(code) $(panne)"
neuf; rm -rf "$Z/etat/nv"; : > "$Z/efs-ecrit"; zm demarrer reel
[ "$(code)" = 3 ] && [ "$(panne)" = nv ] && pass "P empreinte de efs changée : code 3, cause nv" || fail "P nv : $(code) $(panne)"
neuf; zm demarrer reel
[ "$(code)" = 0 ] && [ -z "$(panne)" ] && pass "P démarrage réussi : aucune panne publiée" || fail "P réussi : $(panne)"
neuf; : > "$Z/donnees/modem.off"; zm demarrer reel
[ "$(code)" = 0 ] && [ -z "$(panne)" ] && pass "P modem.off : code 0, aucune panne publiée (coupure voulue)" || fail "P modem.off"
grep -qx 'ARRET_FRANC=3' "$LANCEUR" && grep -qx 'ARRET_FRANC = 3' "$SRC/kernel/beyond1lte/modem/zmodemd/zmodemd.py" &&
	pass "P le code d'arrêt franc est le même dans le lanceur et dans zmodemd (3)" || fail "P code d'arrêt franc"
for c in partitions nv module peripheriques lanceur; do
	grep -q "^CAUSES_DE_PANNE = .*'$c'" "$SRC/kernel/beyond1lte/modem/zmodemd/zmodemd.py" ||
		sed -n '/^CAUSES_DE_PANNE = /,/)$/p' "$SRC/kernel/beyond1lte/modem/zmodemd/zmodemd.py" | grep -q "'$c'" || { fail "P cause $c inconnue de zmodemd"; c=; break; }
done
[ -n "$c" ] && pass "P les causes du lanceur sont dans CAUSES_DE_PANNE de zmodemd"
neuf; zm demarrer; a=$(code); zm demarrer autre; b=$(code); zm; c=$(code)
[ "$a:$b:$c" = 2:2:2 ] && [ ! -s "$Z/appels" ] && pass "L arguments manquants ou inconnus : code 2, rien" || fail "L arguments : $a $b $c"
echo "--- N : copie de NV au premier démarrage (053-defauts, décision de x13alx du 2026-12-13)"
sans_nv() { neuf; rm -rf "$Z/etat/nv"; }
appels() { paste -sd'|' "$Z/appels"; }
sans_nv; zm demarrer reel
o=$(grep -E '^(blockdev --setro|python3|insmod) ' "$Z/appels" | awk '{ if ($1 == "python3") print "py " $4; else if ($1 == "insmod") print "insmod"; else print $1 " " $2 }' | paste -sd'|')
[ "$(code)" = 0 ] && [ "$o" = "blockdev --setro|py copie-nv|py verifie|insmod|py demon" ] &&
	grep -qx "blockdev --setro $Z/dev/sda3" "$Z/appels" &&
	grep -qx "python3 -I /usr/local/lib/zmodemd/zmodemd.py copie-nv --etat $Z/etat" "$Z/appels" &&
	grep -qx "python3 -I /usr/local/lib/zmodemd/zmodemd.py verifie --etat $Z/etat" "$Z/appels" &&
	[ -s "$Z/etat/nv/origine.bin" ] && [ ! -e "$Z/etat/copie-nv" ] && grep -q "copie d'origine de NV faite et verifiee ; efs inchange" "$Z/sortie" &&
	pass "N pas de copie : efs mis en lecture seule (par son nom), copie, vérifiée, puis module et démon" || fail "N copie : code $(code), $(appels) ; $(tail -n 2 "$Z/sortie" | paste -sd'|')"
grep -q 'zboot| modem: pas de copie d.origine de NV' "$Z/kmsg" && pass "N dit au journal du noyau" || fail "N kmsg"
neuf; zm demarrer reel
! grep -q 'copie-nv\|verifie\|--setro' "$Z/appels" && [ "$(lance)" = 1 ] && pass "N copie déjà là : ni copie ni setro" || fail "N déjà là : $(appels)"
sans_nv; : > "$Z/copie-refuse"; zm demarrer reel
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && ! grep -q ' demon$\| verifie ' "$Z/appels" && [ -e "$Z/etat/copie-nv" ] && grep -q 'copie-nv en echec (code 3) : modem arrete' "$Z/sortie" &&
	pass "N copie-nv en échec : modem arrêté, marque gardée" || fail "N copie refusée : $(appels) ; $(tail -n 1 "$Z/sortie")"
zm demarrer reel
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && [ "$(grep -c copie-nv "$Z/appels")" = 1 ] && grep -q "derniere copie de NV n'a pas abouti" "$Z/sortie" &&
	pass "N marque restée : pas de nouvel essai au démarrage suivant" || fail "N marque : $(tail -n 1 "$Z/sortie")"
sans_nv; : > "$Z/efs-ecrit"; zm demarrer reel
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && ! grep -q ' demon$\| verifie ' "$Z/appels" && grep -q 'EMPREINTE DE EFS CHANGEE' "$Z/sortie" && [ -e "$Z/etat/copie-nv" ] &&
	pass "N empreinte de efs changée : modem arrêté, rien d'autre" || fail "N empreinte : $(tail -n 1 "$Z/sortie")"
sans_nv; : > "$Z/verifie-refuse"; zm demarrer reel
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && grep -q 'zmodemd verifie en echec : modem arrete' "$Z/sortie" && pass "N verifie en échec : modem arrêté" || fail "N verifie"
sans_nv; : > "$Z/setro-refuse"; zm demarrer reel
[ "$(code)" = 3 ] && [ -z "$(ins)" ] && ! grep -q copie-nv "$Z/appels" && grep -q 'blockdev --setro sda3 en echec' "$Z/sortie" && pass "N setro en échec : pas de copie, modem arrêté" || fail "N setro"
sans_nv; part sda30 efs 40960; zm demarrer reel
[ "$(code)" = 3 ] && ! grep -q 'copie-nv\|--setro' "$Z/appels" && pass "N deux efs : refus avant toute copie (règle 12)" || fail "N deux efs"
sans_nv; : > "$Z/donnees/modem.off"; zm demarrer reel
[ "$(code)" = 0 ] && [ ! -s "$Z/appels" ] && pass "N modem.off : pas de copie non plus" || fail "N modem.off"
sans_nv; zm etat
! grep -q 'copie-nv\|--setro' "$Z/appels" && [ ! -e "$Z/etat/nv" ] && pass "N etat : pas de copie" || fail "N etat"
neuf; zm etat
[ "$(code)" = 0 ] && grep -qx 'module : pas charge' "$Z/sortie" && grep -qx 'coupure : non' "$Z/sortie" &&
	[ -z "$(ins)" ] && [ "$(lance)" = 0 ] && [ "$(ls "$Z/etat")" = nv ] && [ "$(ls "$Z/etat/nv")" = origine.bin ] && pass "L etat : rien chargé, rien écrit" || fail "L etat"
neuf; : > "$Z/donnees/modem.off"; zm demarrer reel
[ "$(code)" = 0 ] && [ ! -s "$Z/appels" ] && grep -q 'coupe (modem.off)' "$Z/sortie" && pass "L modem.off des données : rien, code 0 (053-defauts)" || fail "L modem.off données"
neuf; : > "$Z/ztos/modem.off"; zm demarrer reel
[ "$(code)" = 0 ] && [ ! -s "$Z/appels" ] && grep -q 'coupe (modem.off)' "$Z/sortie" && pass "L modem.off de /etc/ztos : rien, code 0" || fail "L modem.off /etc/ztos"
neuf; : > "$Z/donnees/modem.off"; rm -rf "$Z/sys/class/block/sda3"; zm demarrer reel
[ "$(code)" = 0 ] && [ ! -s "$Z/appels" ] && pass "L modem.off lu avant les partitions (efs absente : pas de refus)" || fail "L modem.off avant tout"
neuf; : > "$Z/donnees/modem.off"; zm etat
grep -qx 'coupure : modem.off' "$Z/sortie" && [ -z "$(ins)" ] && [ "$(lance)" = 0 ] && pass "L etat : coupure modem.off dite" || fail "L etat modem.off"
grep -qx 'ConditionKernelCommandLine=!zboot.modem=off' "$UNITE" && grep -qx 'ExecStart=/usr/local/sbin/zmodemd-b1lte demarrer %i' "$UNITE" &&
	[ "$(sed -n '/^\[Install\]$/,$p' "$UNITE" | grep -v '^[[:space:]]*\(#\|$\)' | paste -sd' ')" = '[Install] WantedBy=multi-user.target' ] &&
	pass "L unité : coupure, ExecStart, [Install] WantedBy=multi-user.target (053-defauts)" || fail "L unité"

echo "--- B : construction"
BB=$SRC/scripts/build-boot-b1lte.sh
sed -n '/^# >>> modem$/,/^# <<< modem$/p' "$BB" > "$T/modem.sh"
grep -q '^choix_modem() {$' "$T/modem.sh" && pass "B choix_modem tiré de build-boot" || fail "B choix_modem introuvable"
# shellcheck source=/dev/null
. "$T/modem.sh"
[ "$(choix_modem "" root)" = 0 ] && [ "$(choix_modem 0 recovery)" = 0 ] && [ "$(choix_modem 1 root)" = 1 ] &&
	pass "B MODEM vide ou 0 : 0 ; MODEM=1 en root : 1" || fail "B choix_modem"
choix_modem 1 recovery 2>/dev/null && fail "B MODEM=1 accepté en recovery" || pass "B MODEM=1 refusé hors root"
choix_modem 2 root 2>/dev/null && fail "B MODEM=2 accepté" || pass "B MODEM=2 refusé"
grep -qx 'ROOT_MODS="$WLAN_MODS $GPU_MODS $SON_MODS $BT_MODS $VIB_MODS $CAM_MODS $REPOS_MODS $RTC_MODS $FLASH_MODS $MODEM_MODS"' "$BB" &&
	pass "B le module dans ROOT_MODS (OUT/NOM.modules)" || fail "B ROOT_MODS"
grep -qF "modinfo -F parm \"\$WM/zrn-modem-b1lte.ko\" | grep -q '^sim:1 (default): '" "$BB" && pass "B sim=1 par défaut relu sur le module" || fail "B sim par défaut"
grep -qF 'for m in zrepos-b1lte.ko zrtc-b1lte.ko s2mpb02-flash-b1lte.ko zrn-modem-b1lte.ko; do' "$SRC/scripts/build-b1lte-image.sh" &&
	pass "B l'image prend le module s'il est dans NOM.modules" || fail "B controle_modules"
grep -qF 'controle_modem "$R" "$DEVROOT/kernel/beyond1lte" ||' "$SRC/scripts/build-b1lte-image.sh" && pass "B l'image appelle controle_modem" || fail "B appel"

echo "--- C : controle_modem"
L=$SRC/devices/samsung-beyond1lte/layer.sh
K=$SRC/kernel/beyond1lte
sed -n '/^controle_modem() {$/,/^}$/p' "$L" > "$T/ctrl.sh"
[ -s "$T/ctrl.sh" ] && pass "C controle_modem tiré de layer.sh" || fail "C controle_modem introuvable"
# shellcheck source=/dev/null
. "$T/ctrl.sh"
racine() {	# comme la couche : surcouche, lanceur 755, zmodemd, module
	R=$(mktemp -d "$T/r.XXXXXX")
	mkdir -p "$R/etc/systemd/system/multi-user.target.wants" "$R/usr/local/sbin" "$R/usr/local/lib/zmodemd" \
		"$R/usr/lib/modules/7.3.7-essai/extra" "$R/etc/ztos"
	cp "$UNITE" "$R/etc/systemd/system/"
	install -m755 "$LANCEUR" "$R/usr/local/sbin/zmodemd-b1lte"
	for f in "$K"/modem/zmodemd/zmodem*.py "$K"/modem/zmodemd/zims_*.py; do install -m644 "$f" "$R/usr/local/lib/zmodemd/"; done
	: > "$R/usr/lib/modules/7.3.7-essai/extra/zrn-modem-b1lte.ko"
	ln -s /etc/systemd/system/zmodemd-b1lte@.service "$R/etc/systemd/system/multi-user.target.wants/zmodemd-b1lte@reel.service"
	mkdir -p "$R/var/lib/ztos"
}
faute() {	# faute DESCRIPTION COMMANDE
	racine; eval "$2" || { fail "C faute non posée : $1"; return; }
	controle_modem "$R" "$K" && fail "C controle_modem accepte : $1" || pass "C controle_modem refuse : $1"
}
racine; controle_modem "$R" "$K" && pass "C la racine posée comme la couche passe" || fail "C la racine posée est refusée"
grep -qF 'install -m644 "$K/modem/zmodemd/$f" "$R/usr/local/lib/zmodemd/$f"' "$L" && grep -qF 'chmod 755 "$R/usr/local/sbin/zmodemd-b1lte"' "$L" &&
	pass "C la couche pose zmodemd et le lanceur" || fail "C pose dans layer.sh"
SD=etc/systemd/system
U=$SD/zmodemd-b1lte@.service
S=usr/local/sbin/zmodemd-b1lte
faute "unité sans [Install]" 'sed -i "/^\[Install\]$/,\$d" "$R/$U"'
faute "[Install] vers une autre cible" 'sed -i "s/^WantedBy=multi-user.target$/WantedBy=graphical.target/" "$R/$U"'
faute "zmodemd-b1lte@reel non lié" 'rm "$R/$SD/multi-user.target.wants/zmodemd-b1lte@reel.service"'
faute "@sim lié à la place de @reel" 'mv "$R/$SD/multi-user.target.wants/zmodemd-b1lte@reel.service" "$R/$SD/multi-user.target.wants/zmodemd-b1lte@sim.service"'
faute "@sim lié en plus" 'ln -s /etc/systemd/system/zmodemd-b1lte@.service "$R/$SD/multi-user.target.wants/zmodemd-b1lte@sim.service"'
faute "lien @reel vers un autre fichier" 'ln -sfn /dev/null "$R/$SD/multi-user.target.wants/zmodemd-b1lte@reel.service"'
faute "modem.off plus lu" 'sed -i "/^	if coupe_temoin; then/d" "$R/$S"'
faute "modem.off des données plus cherché" 'sed -i "s|\[ -e \"\$DONNEES/modem.off\" \] \|\| ||" "$R/$S"'
faute "modem.off lu après zboot.modem=off" 'awk '"'"'/^	if coupe_temoin; then/{o=$0; next} {print} /^	if coupe; then dit/{print o}'"'"' "$R/$S" > "$R/x" && cat "$R/x" > "$R/$S"'
faute "copie de NV plus appelée" 'sed -i "/^	copie_nv$/d" "$R/$S"'
faute "copie de NV après le module" 'awk '"'"'/^	copie_nv$/{next} {print} /^	module "\$voulu"$/{print "	copie_nv"}'"'"' "$R/$S" > "$R/x" && cat "$R/x" > "$R/$S"'
faute "efs plus mis en lecture seule avant la copie" 'sed -i "/--setro \"\$DEV\/\$e\"/d" "$R/$S"'
faute "empreinte de efs plus comparée" 'sed -i "/^	\[ \"\$a\" = \"\$b\" \] || meurt/d" "$R/$S"'
faute "copie sans vérification" 'sed -i "/verifie --etat \"\$ETAT\" || meurt/d" "$R/$S"'
faute "modem.off dans l'image" ': > "$R/etc/ztos/modem.off"'
faute "modem.off dans /var/lib/ztos de l'image" ': > "$R/var/lib/ztos/modem.off"'
faute "une autre unité zmodemd" 'printf "[Service]\nExecStart=/bin/true\n" > "$R/$SD/zmodemd.service"'
faute "coupure retirée de l'unité" 'sed -i "/^ConditionKernelCommandLine=/d" "$R/$U"'
faute "relance toujours" 'sed -i "s/^Restart=on-failure$/Restart=always/" "$R/$U"'
faute "relance sur un arrêt franc" 'sed -i "s/^RestartPreventExitStatus=2 3$/RestartPreventExitStatus=2/" "$R/$U"'
faute "relance bornée (failed au bout)" 'sed -i "/^StartLimitIntervalSec=0$/d" "$R/$U"'
faute "plus de relance" 'sed -i "s/^Restart=on-failure$/Restart=no/" "$R/$U"'
faute "module chargé par modules-load.d" 'mkdir -p "$R/etc/modules-load.d" && echo zrn-modem-b1lte > "$R/etc/modules-load.d/m.conf"'
faute "options du module dans modprobe.d" 'mkdir -p "$R/usr/lib/modprobe.d" && echo "options zrn_modem_b1lte sim=0" > "$R/usr/lib/modprobe.d/m.conf"'
faute "lanceur non exécutable" 'chmod 644 "$R/$S"'
faute "coupure retirée du lanceur" "sed -i \"s|grep -qx 'zboot\\\\\\\\.modem=off'|false|\" \"\$R/\$S\""
faute "lecture seule plus vérifiée" 'sed -i "s|\"\$BLOCKDEV\" --getro|echo 1 #|" "$R/$S"'
faute "une autre révision" 'sed -i "s/^SYS_REV=0xaa$/SYS_REV=0xae/" "$R/$S"'
faute "rmmod dans le lanceur" 'echo "rmmod zrn_modem_b1lte" >> "$R/$S"'
faute "mise en écriture" 'echo "blockdev --setrw /dev/sda3" >> "$R/$S"'
faute "dd dans le lanceur" 'echo "dd if=/dev/zero of=/dev/sda3" >> "$R/$S"'
faute "démon lancé sans -I" 'sed -i "s|exec \"\$PYTHON\" -I \"\$DEMON\" demon|exec \"\$PYTHON\" \"\$DEMON\" demon|" "$R/$S"'
faute "zmodemd différent du dépôt" 'echo "# x" >> "$R/usr/local/lib/zmodemd/zmodemd.py"'
faute "un fichier de plus (cache)" 'mkdir "$R/usr/local/lib/zmodemd/__pycache__"'
faute "zmodem_nv.py absent" 'rm "$R/usr/local/lib/zmodemd/zmodem_nv.py"'
faute "zims_sip.py absent (VoLTE, 0.6)" 'rm "$R/usr/local/lib/zmodemd/zims_sip.py"'
faute "zmodem_ims.py différent du dépôt" 'echo "# x" >> "$R/usr/local/lib/zmodemd/zmodem_ims.py"'
faute "un fichier zims de plus" 'echo x > "$R/usr/local/lib/zmodemd/zims_autre.py"'
faute "module absent" 'rm "$R/usr/lib/modules/7.3.7-essai/extra/zrn-modem-b1lte.ko"'
faute "deux noyaux dans l'image" 'mkdir -p "$R/usr/lib/modules/7.3.6-autre/extra"'
faute "modem.on de la 0.5.1 dans l'image" ': > "$R/etc/ztos/modem.on"'
faute "modem.hw de la 0.5.1 dans l'image" 'echo sys_rev=0xaa > "$R/etc/ztos/modem.hw"'

echo
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
