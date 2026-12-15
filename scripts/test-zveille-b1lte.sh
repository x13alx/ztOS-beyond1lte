#!/bin/bash
# test-zveille-b1lte.sh : test à vide du crochet de veille zveille-b1lte
# (kernel/beyond1lte/zveille-b1lte.sh, marche V1 de docs/etudes/etude-veille.md), sur
# le PC, sans téléphone. Écrit pour ztOS beyond1lte, 2026-12-06.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   bash scripts/test-zveille-b1lte.sh
# Il faut : bash, dash, sed, grep, coreutils. Durée : quelques secondes.
#
# Tout tourne dans un dossier temporaire (mktemp -d, effacé à la fin) ; les
# chemins /proc/cmdline, /dev/kmsg, /run et /sys/bus de la copie sont
# redirigés vers lui. Faux devmem et faux MAX77705 À ÉTAT (fichiers) ; chaque
# écriture est notée dans « seq ».
#
#   A simulation, pre : aucune écriture, « ecrirait » WTCNT 0x5cfd puis WTCON
#     0xff18, valeurs gardées dans /run/zveille.wdt
#   B simulation, post : « ecrirait » WTDAT, WTCNT, WTCON 0xff39 ; fichier effacé
#   C essai, pre puis post : écritures dans l'ordre de Samsung, état final
#     identique à celui d'avant la veille ; relance du chargeur au nom de
#     wdt-pet.sh (dry)
#   D chien de garde qui n'est pas celui d'uniLoader : rien
#   E pre deux fois : valeurs du premier gardées
#   F reel : zchg vivant -> relance, zchg arrêté -> aucune ; nopet -> aucune
#   G CHG_DTLS 0x0b au réveil : journalisé
#   H build-boot-b1lte.sh refuse zboot.veille, sauf zboot.veille=essai avec
#     VEILLE=essai (profil root, nom en -veille : BOOT d'essai de V2 et V3,
#     2026-12-06 ; bloc « veille » rejoué) ; l'image garde suspend.target
#     masqué et n'installe pas le crochet
#   I tactile (correction A, décision de x13alx du 2026-12-06) : faux ztouch qui
#     note « Z off » / « Z on » dans seq ; pre : ztouch off avant le chien de
#     garde ; post : ztouch on après WTCON 0xff39 et la relance du chargeur ;
#     ztouch en échec ou absent : réarmement fait quand même, « post : fait » ;
#     simulation : « ecrirait ztouch off|on », aucun appel
#   J Wi-Fi (correction (a), décision de x13alx du 2026-12-06) : faux sysfs de
#     brcmfmac (timeout, ip et modprobe factices) ; pre : wlp1s0 down puis
#     unbind après ztouch off, avant le chien de garde ; post : bind en
#     dernier ; pas lié : rien ; unbind ou bind en échec : réarmement fait ;
#     simulation : « ecrirait » ; aucun modprobe ; afc traité comme reel
#   K 0.6 (2026-12-12) : chien de garde du SoC au noyau (s3c2410_wdt lié) :
#     jamais écrit ici, quel que soit le mode ; avec « legere » dans
#     /var/lib/ztos/veille.on en plus, MODE=veille (tactile, Wi-Fi,
#     chargeur réels) ; témoin sans pilote lié : simulation, comme en 0.5
set -u
cd "$(dirname "$0")/.."
REPO=$PWD
V=$REPO/kernel/beyond1lte/zveille-b1lte.sh
BB=$REPO/scripts/build-boot-b1lte.sh
IMG=$REPO/scripts/build-b1lte-image.sh
for f in "$V" "$BB" "$IMG"; do [ -f "$f" ] || { echo "absent : $f" >&2; exit 2; }; done
T=$(mktemp -d)
trap 'kill "${ZPID:-}" 2>/dev/null; rm -rf "${T:?}"' EXIT
FAIL=0 NOK=0
ok() { echo "  ok  $*"; NOK=$((NOK + 1)); }
ko() { echo "  KO  $*"; FAIL=1; }
chk() { if eval "$1"; then ok "$2"; else ko "$2"; fi; }

mkdir -p "$T/bin" "$T/run" "$T/r" "$T/sys/bus/platform/devices/15d60000.i2c/i2c-7"
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
a=\$(printf 0x%08x \$((\$1)))
if [ \$# -ge 3 ]; then echo "D \$a \$(printf 0x%08x \$((\$3)))" >> $T/seq; printf 0x%08x \$((\$3)) > $T/r/\$a; exit 0; fi
cat $T/r/\$a
EOS
cat > "$T/bin/i2cget" <<EOS
#!/bin/sh
f=$T/r/\$3_\$4; [ -f "\$f" ] && cat "\$f" || exit 1
EOS
cat > "$T/bin/i2cset" <<EOS
#!/bin/sh
echo "I \$3 \$4 \$(printf 0x%02x \$((\$5)))" >> $T/seq
v=\$(printf 0x%02x \$((\$5)))
[ "\$3:\$4" = 0x69:0xbd ] && v=\$(printf 0x%02x \$((\$5 & ~3)))
echo \$v > $T/r/\$3_\$4
EOS
cat > "$T/bin/ztouch" <<EOS
#!/bin/sh
echo "Z \$1" >> $T/seq
[ -e $T/ztouch.echec ] && exit 1
exit 0
EOS
# faux sysfs de brcmfmac : timeout lance la commande, puis imite le noyau
# (unbind retire le lien du périphérique, bind le remet) ; *.echec : refus
cat > "$T/bin/timeout" <<EOS
#!/bin/sh
shift
D=$T/sys/bus/pci/drivers/brcmfmac
"\$@" || exit 1
if [ -s \$D/unbind ]; then
	: > \$D/unbind
	[ -e $T/unbind.echec ] && exit 1
	echo "W unbind" >> $T/seq; rmdir \$D/0000:01:00.0
fi
if [ -s \$D/bind ]; then
	: > \$D/bind
	[ -e $T/bind.echec ] && exit 1
	echo "W bind" >> $T/seq; mkdir -p \$D/0000:01:00.0
fi
exit 0
EOS
cat > "$T/bin/ip" <<EOS
#!/bin/sh
echo "N \$3 \$4" >> $T/seq
EOS
cat > "$T/bin/modprobe" <<EOS
#!/bin/sh
echo "M \$*" >> $T/seq
EOS
chmod +x "$T"/bin/*
sed -e "s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g; s#/sys/bus#$T/sys/bus#; s#/usr/local/bin/ztouch#$T/bin/ztouch#; s#/var/lib/ztos/#$T/var/lib/ztos/#g" "$V" > "$T/v.sh"

reset() {	# reset <cmdline> : chien de garde d'uniLoader, chargeur de S-Boot
	echo "console=tty0 $1" > "$T/cmdline"
	rm -rf "${T:?}"/run/* "${T:?}"/r/* "$T/ztouch.echec" "$T/unbind.echec" "$T/bind.echec" "$T/sys/bus/pci"; chmod +x "$T/bin/ztouch"
	mkdir -p "$T/sys/bus/pci/drivers/brcmfmac"; : > "$T/sys/bus/pci/drivers/brcmfmac/unbind"; : > "$T/sys/bus/pci/drivers/brcmfmac/bind"
	echo 0x0000ff39 > "$T/r/0x10050000"; echo 0x00005cfd > "$T/r/0x10050004"; echo 0x00001000 > "$T/r/0x10050008"
	echo 0x0c > "$T/r/0x69_0xbd"; echo 0x01 > "$T/r/0x69_0xb4"
	: > "$T/kmsg"; : > "$T/seq"
}
hook() { env PATH="$T/bin:$PATH" dash "$T/v.sh" "$@"; RC=$?; }
seql() { tr '\n' '|' < "$T/seq"; }
kmsg() { grep -c -- "$1" "$T/kmsg"; }
show() { sed 's/^zboot| veille\[[a-z]*\]: /      | /' "$T/kmsg"; }

echo "### A : simulation, pre"
reset "zboot.chg=dry"
hook pre suspend; show
chk '[ "$RC" = 0 ] && [ ! -s "$T/seq" ]' "A aucune écriture (ni devmem, ni i2cset)"
chk '[ "$(cat "$T/run/zveille.wdt")" = "65337 23805" ]' "A WTCON 0xff39 et WTDAT 0x5cfd gardés (vu : $(cat "$T/run/zveille.wdt" 2>/dev/null))"
chk 'grep -n "ecrirait" "$T/kmsg" | grep -q "0x10050008 <- 0x00005cfd" && grep -q "ecrirait 0x10050000 <- 0x0000ff18 : WTCON sans ENABLE ni RSTEN" "$T/kmsg"' "A ecrirait WTCNT <- 0x5cfd, puis WTCON 0xff18"
chk '[ "$(grep -n "ecrirait 0x1005" "$T/kmsg" | head -n1 | grep -c 0x10050008)" = 1 ]' "A relance avant l'arrêt"
chk '[ "$(kmsg "chargeur : ecrirait 0x69:0xbd 0x0c -> 0x0d (relance avant la veille, au nom de wdt-pet)")" = 1 ]' "A chargeur : ecrirait la relance au nom de wdt-pet.sh"
chk '[ "$(kmsg "ecrirait ztouch off")" = 1 ] && [ "$(grep -n "ecrirait" "$T/kmsg" | head -n1 | grep -c "ztouch off")" = 1 ]' "A ecrirait ztouch off, avant le chien de garde (aucun appel : seq vide)"

echo "### B : simulation, post"
: > "$T/kmsg"
hook post suspend; show
chk '[ ! -s "$T/seq" ] && [ ! -e "$T/run/zveille.wdt" ]' "B aucune écriture, état effacé"
chk '[ "$(grep -o "ecrirait 0x1005000[048] <- 0x[0-9a-f]*" "$T/kmsg" | tr "\n" "|")" = "ecrirait 0x10050004 <- 0x00005cfd|ecrirait 0x10050008 <- 0x00005cfd|ecrirait 0x10050000 <- 0x0000ff39|" ]' "B ecrirait WTDAT, WTCNT, WTCON 0xff39, dans l'ordre de s3c2410wdt_dev_resume"
chk '[ "$(kmsg "chargeur : CHG_DTLS 0x01")" = 1 ]' "B CHG_DTLS relu"
chk '[ "$(kmsg "ecrirait ztouch on")" = 1 ] && [ "$(grep "ecrirait" "$T/kmsg" | tail -n1 | grep -c "ztouch on")" = 1 ]' "B ecrirait ztouch on, après le chien de garde (aucun appel : seq vide)"

echo "### C : essai, pre puis post"
reset "zboot.chg=dry zboot.veille=essai"
hook pre suspend
chk '[ "$(seql)" = "Z off|D 0x10050008 0x00005cfd|D 0x10050000 0x0000ff18|I 0x69 0xbd 0x0d|" ]' "C pre : ztouch off, WTCNT, WTCON 0xff18, relance du chargeur (vu : $(seql))"
chk '[ "$(cat "$T/r/0x10050000")" = 0x0000ff18 ]' "C pendant la veille : WTCON 0xff18 (arrêté)"
: > "$T/seq"
hook post suspend; show
chk '[ "$(seql)" = "D 0x10050004 0x00005cfd|D 0x10050008 0x00005cfd|D 0x10050000 0x0000ff39|I 0x69 0xbd 0x0d|Z on|" ]' "C post : WTDAT, WTCNT, WTCON 0xff39, relance du chargeur, ztouch on (vu : $(seql))"
chk '[ "$(cat "$T/r/0x10050000")" = 0x0000ff39 ] && [ "$(cat "$T/r/0x10050004")" = 0x00005cfd ] && [ ! -e "$T/run/zveille.wdt" ]' "C après le réveil : WTCON 0xff39, WTDAT 0x5cfd, comme avant"
chk '[ "$(kmsg "post : WTCON 0x0000ff39, WTDAT 0x00005cfd")" = 1 ]' "C relu et journalisé"

echo "### D : chien de garde qui n'est pas celui d'uniLoader"
reset "zboot.chg=dry zboot.veille=essai"; echo 0x00000000 > "$T/r/0x10050000"
hook pre suspend
chk '! grep -q "^D " "$T/seq" && [ ! -e "$T/run/zveille.wdt" ] && [ "$(kmsg "pas celui d.uniLoader")" = 1 ]' "D pre : rien sur le chien de garde du SoC"
hook post suspend
chk '! grep -q "^D " "$T/seq" && [ "$(kmsg "rien a reprendre")" = 1 ]' "D post : rien"

echo "### E : pre deux fois"
reset "zboot.chg=dry zboot.veille=essai"
hook pre suspend; hook pre suspend
chk '[ "$(cat "$T/run/zveille.wdt")" = "65337 23805" ] && [ "$(grep -c "^D 0x10050000" "$T/seq")" = 1 ] && [ "$(kmsg "deja la")" = 1 ]' "E valeurs d'avant la veille gardées, un seul arrêt"
hook post suspend
chk '[ "$(cat "$T/r/0x10050000")" = 0x0000ff39 ]' "E post : WTCON 0xff39 remis"

echo "### F : qui relance le chien de garde du chargeur"
reset "zboot.chg=reel zboot.veille=essai"; : > "$T/run/zboot.chg-zchg"
sleep 30 & ZPID=$!; echo "$ZPID" > "$T/run/zchg.pid"
hook pre suspend
chk 'grep -q "^I 0x69 0xbd" "$T/seq" && [ "$(kmsg "au nom de zchg")" = 1 ]' "F reel, zchg vivant : relance au nom de zchg"
kill "$ZPID" 2>/dev/null; wait "$ZPID" 2>/dev/null; : > "$T/seq"; : > "$T/kmsg"
hook post suspend
chk '! grep -q "^I " "$T/seq" && [ "$(kmsg "personne ne relance")" = 1 ]' "F reel, zchg arrêté : aucune relance (la charge s'arrête d'elle-même)"
reset "zboot.chg=man zboot.veille=essai"
hook pre suspend
chk '[ "$(kmsg "au nom de wdt-pet")" = 1 ]' "F man, zchg pas encore lancé : au nom de wdt-pet.sh"
reset "zboot.chg=on zboot.veille=essai"
hook pre suspend
chk '! grep -q "^I " "$T/seq"' "F on sans zchg : aucune relance"
reset "zboot.chg=dry zboot.veille=essai"; : > "$T/run/zboot.nopet"
hook pre suspend
chk '! grep -q "^I " "$T/seq" && grep -q "^D 0x10050000" "$T/seq"' "F /run/zboot.nopet : pas de relance du chargeur (le SoC est quand même arrêté puis remis)"

echo "### G : chien de garde du chargeur expiré pendant la veille"
reset "zboot.chg=dry"; echo 0x0b > "$T/r/0x69_0xb4"
hook post suspend
chk '[ "$(kmsg "expire pendant la veille (CHG_DTLS 0x0b)")" = 1 ]' "G CHG_DTLS 0x0b journalisé"
hook autre
chk '[ "$RC" = 1 ]' "G appel inconnu : code 1"

echo "### I : tactile (correction A)"
reset "zboot.chg=dry zboot.veille=essai"
hook pre suspend
chk '[ "$(head -n1 "$T/seq")" = "Z off" ] && [ "$(grep -c "^Z " "$T/seq")" = 1 ] && [ "$(kmsg "tactile : ztouch off fait")" = 1 ]' "I pre : ztouch off appelé une fois, en premier (vu : $(seql))"
: > "$T/seq"; : > "$T/kmsg"
hook post suspend
chk '[ "$(tail -n1 "$T/seq")" = "Z on" ] && [ "$(grep -n "" "$T/seq" | grep "D 0x10050000 0x0000ff39" | cut -d: -f1)" -lt "$(grep -n "^Z on" "$T/seq" | cut -d: -f1)" ] && [ "$(kmsg "tactile : ztouch on fait")" = 1 ]' "I post : ztouch on après WTCON 0xff39 (vu : $(seql))"
chk '[ "$(grep -n "tactile : ztouch on" "$T/kmsg" | cut -d: -f1)" -lt "$(grep -n "post suspend : fait" "$T/kmsg" | cut -d: -f1)" ]' "I post : ztouch on avant « post suspend : fait »"
reset "zboot.chg=dry zboot.veille=essai"; : > "$T/ztouch.echec"
hook pre suspend
chk '[ "$RC" = 0 ] && [ "$(cat "$T/r/0x10050000")" = 0x0000ff18 ] && [ -s "$T/run/zveille.wdt" ] && [ "$(kmsg "ztouch off en echec (code 1)")" = 1 ] && [ "$(kmsg "pre suspend : fait")" = 1 ]' "I ztouch off en échec : chien de garde arrêté quand même, valeurs gardées, pre fait"
: > "$T/kmsg"
hook post suspend
chk '[ "$RC" = 0 ] && [ "$(cat "$T/r/0x10050000")" = 0x0000ff39 ] && [ "$(cat "$T/r/0x10050004")" = 0x00005cfd ] && [ ! -e "$T/run/zveille.wdt" ] && [ "$(kmsg "ztouch on en echec (code 1)")" = 1 ] && [ "$(kmsg "post suspend : fait")" = 1 ]' "I ztouch on en échec : WTCON 0xff39 réarmé quand même, post fait, code 0"
reset "zboot.chg=dry zboot.veille=essai"; chmod -x "$T/bin/ztouch"
hook pre suspend; hook post suspend
chk '[ "$RC" = 0 ] && ! grep -q "^Z " "$T/seq" && [ "$(kmsg "ztouch absent, rien")" = 2 ] && [ "$(cat "$T/r/0x10050000")" = 0x0000ff39 ] && [ "$(kmsg "post suspend : fait")" = 1 ]' "I ztouch absent : rien appelé, chien de garde arrêté puis réarmé"
reset "zboot.chg=dry"
hook pre suspend; hook post suspend
chk '! grep -q "^Z " "$T/seq" && [ "$(kmsg "ecrirait ztouch off")" = 1 ] && [ "$(kmsg "ecrirait ztouch on")" = 1 ] && ! grep -q "tactile :" "$T/kmsg"' "I simulation : ecrirait ztouch off et on, aucun appel"

echo "### J : Wi-Fi délié avant la veille, relié au réveil (correction (a))"
lie() { mkdir -p "$T/sys/bus/pci/drivers/brcmfmac/0000:01:00.0"; }
reset "zboot.chg=dry zboot.veille=essai"; lie
hook pre suspend
chk '[ "$(seql)" = "Z off|N wlp1s0 down|W unbind|D 0x10050008 0x00005cfd|D 0x10050000 0x0000ff18|I 0x69 0xbd 0x0d|" ] && [ -e "$T/run/zveille.wlan" ] && [ "$(kmsg "wifi : delie")" = 1 ]' "J pre, lié : ztouch off, wlp1s0 down, unbind, puis le chien de garde ; marque posée (vu : $(seql))"
: > "$T/seq"
hook post suspend
chk '[ "$(seql)" = "D 0x10050004 0x00005cfd|D 0x10050008 0x00005cfd|D 0x10050000 0x0000ff39|I 0x69 0xbd 0x0d|Z on|W bind|" ] && [ ! -e "$T/run/zveille.wlan" ] && [ -d "$T/sys/bus/pci/drivers/brcmfmac/0000:01:00.0" ] && [ "$(kmsg "wifi : relie")" = 1 ]' "J post : WTCON 0xff39, chargeur, ztouch on, puis bind en dernier ; marque effacée (vu : $(seql))"
chk '[ "$(grep -n "wifi : relie" "$T/kmsg" | cut -d: -f1)" -lt "$(grep -n "post suspend : fait" "$T/kmsg" | cut -d: -f1)" ]' "J bind avant « post suspend : fait »"
reset "zboot.chg=dry zboot.veille=essai"
hook pre suspend; hook post suspend
chk '! grep -q "^[NW] " "$T/seq" && [ ! -e "$T/run/zveille.wlan" ] && [ "$(kmsg "brcmfmac pas lie, rien")" = 1 ] && [ "$(cat "$T/r/0x10050000")" = 0x0000ff39 ]' "J pas lié (Wi-Fi coupé, bloqué ou jamais chargé) : ni unbind ni bind"
reset "zboot.chg=dry zboot.veille=essai"; lie; : > "$T/unbind.echec"
hook pre suspend
chk '[ "$RC" = 0 ] && [ "$(cat "$T/r/0x10050000")" = 0x0000ff18 ] && [ ! -e "$T/run/zveille.wlan" ] && [ "$(kmsg "deliaison en echec")" = 1 ] && [ "$(kmsg "pre suspend : fait")" = 1 ]' "J unbind en échec : chien de garde arrêté quand même, pas de marque, pre fait"
hook post suspend
chk '[ "$RC" = 0 ] && [ "$(cat "$T/r/0x10050000")" = 0x0000ff39 ] && ! grep -q "^W bind" "$T/seq"' "J … et au réveil : WTCON 0xff39, pas de bind (rien n'a été délié)"
reset "zboot.chg=dry zboot.veille=essai"; lie
hook pre suspend; : > "$T/bind.echec"; : > "$T/kmsg"
hook post suspend
chk '[ "$RC" = 0 ] && [ "$(cat "$T/r/0x10050000")" = 0x0000ff39 ] && [ "$(cat "$T/r/0x10050004")" = 0x00005cfd ] && [ ! -e "$T/run/zveille.wlan" ] && [ "$(kmsg "liaison en echec")" = 1 ] && [ "$(kmsg "post suspend : fait")" = 1 ]' "J bind en échec : WTCON 0xff39, post fait, code 0, marque effacée"
reset "zboot.chg=dry"; lie
hook pre suspend; hook post suspend
chk '! grep -q "^[NW] " "$T/seq" && [ ! -s "$T/seq" ] && [ "$(kmsg "ecrirait wifi unbind")" = 1 ] && [ "$(kmsg "ecrirait wifi bind")" = 1 ] && [ ! -e "$T/run/zveille.wlan" ]' "J simulation : ecrirait wifi unbind puis bind, aucune écriture"
chk '! grep -q "^M " "$T/seq" && ! grep -qE "^[^#]*\bmodprobe\b" "$V"' "J aucun modprobe dans le crochet"
reset "zboot.chg=afc zboot.veille=essai"
hook pre suspend
chk '[ "$(kmsg "au nom de wdt-pet")" = 1 ]' "J afc, zchg pas lancé : au nom de wdt-pet.sh, comme reel"
reset "zboot.chg=afc zboot.veille=essai"; : > "$T/run/zboot.chg-zchg"
hook pre suspend
chk '! grep -q "^I " "$T/seq" && [ "$(kmsg "personne ne relance")" = 1 ]' "J afc, zchg arrêté : aucune relance du chargeur (jamais au nom de wdt-pet.sh)"

echo "### H : rien d'activé hors du BOOT d'essai (VEILLE=essai)"
sed -n '/^# >>> veille$/,/^# <<< veille$/p' "$BB" > "$T/veille.sh"
chk '[ "$(grep -c "^choix_veille() {$\|^controle_veille_cmdline() {$" "$T/veille.sh")" = 2 ]' "H bloc « veille » de build-boot-b1lte.sh extrait (2 fonctions)"
cv() { (. "$T/veille.sh"; choix_veille "$@") 2>/dev/null; }
ccl() { (. "$T/veille.sh"; controle_veille_cmdline "$@") 2>/dev/null; }
chk '[ "$(cv "" root b1lte-root-05)" = "" ] && cv "" root b1lte-root-05' "H VEILLE vide : rien (BOOT de tous les jours)"
chk '[ "$(cv essai root b1lte-root-05-veille)" = essai ]' "H VEILLE=essai, root, nom en -veille : essai"
chk '! cv essai root b1lte-root-05 && ! cv essai flash b1lte-flash-veille && ! cv essai rescue2c x-veille' "H VEILLE=essai refusé : nom sans -veille, profil autre que root"
chk '! cv 1 root b1lte-root-05-veille && ! cv on root b1lte-root-05-veille && ! cv ESSAI root b1lte-root-05-veille' "H VEILLE=1, on, ESSAI refusés"
L="console=tty0 zboot.wdt=pet zboot.chg=reel"
chk 'ccl "$L" "" && ccl "$L zboot.veille=essai" essai' "H ligne : sans zboot.veille (VE vide), un zboot.veille=essai (VE=essai)"
chk '! ccl "$L zboot.veille=essai" "" && ! ccl "$L zboot.veille=on" "" && ! ccl "$L zboot.veille=" ""' "H ligne : zboot.veille refusé sans VEILLE=essai"
chk '! ccl "$L" essai && ! ccl "$L zboot.veille=essai zboot.veille=essai" essai && ! ccl "$L zboot.veille=on" essai' "H ligne : VEILLE=essai sans zboot.veille, en double ou autre valeur refusés"
chk 'grep -q "^controle_veille_cmdline \"\$CMDLINE\" \"\$VE\" || exit 1" "$BB" && grep -q "^VE=\$(choix_veille \"\${VEILLE:-}\" \"\$PROFILE\" \"\$NAME\") || exit 1$" "$BB" && grep -q "^\[ -z \"\$VE\" \] || CMDLINE=\"\$CMDLINE zboot.veille=\$VE\"" "$BB"' "H build-boot-b1lte.sh appelle choix_veille et controle_veille_cmdline"
chk 'grep -q "^for t in sleep suspend hibernate hybrid-sleep suspend-then-hibernate; do$" "$IMG" && grep -q "ln -sfT /dev/null \"\$S/\$t.target\"" "$IMG"' "H build-b1lte-image.sh masque toujours suspend.target"
# la ligne est dans layer.sh, ou, tant que le shell 1 ne l'a pas appliqué, dans notre fragment
chk 'grep -qF "install -Dm755 \"\$K/zveille-b1lte.sh\" \"\$R/usr/local/lib/zveille/crochet\"" "$REPO/devices/samsung-beyond1lte/layer.sh" "$REPO/docs/versions/06-s12-fragments/carrefours-veille.patch" && ! grep -rqE "(install|cp|ln|mv)[[:space:]][^#]*system-sleep" "$REPO/devices" "$IMG"' "H crochet posé par la couche pour zveille seulement (0.6), jamais posé dans system-sleep (la garde qui le vérifie le nomme)"

echo "### K : 0.6, chien de garde du SoC au noyau (s3c2410_wdt lié)"
lie() { mkdir -p "$T/sys/bus/platform/drivers/s3c2410-wdt/10050000.watchdog"; }
temoin() { mkdir -p "$T/var/lib/ztos"; echo "$1" > "$T/var/lib/ztos/veille.on"; }
reset "zboot.chg=dry"; rm -rf "${T:?}/sys/bus/platform/drivers/s3c2410-wdt" "${T:?}/var"; lie; temoin legere
hook pre suspend
chk '[ "$(seql)" = "Z off|I 0x69 0xbd 0x0d|" ] && [ "$(kmsg "veille\[veille\]")" -ge 1 ] && [ "$(kmsg "pre : chien de garde du SoC au noyau")" = 1 ] && [ ! -e "$T/run/zveille.wdt" ]' "K1 témoin et pilote lié, pre : ztouch off et chargeur réels, chien de garde du SoC jamais écrit (vu : $(seql))"
: > "$T/seq"; hook post suspend
chk '[ "$(seql)" = "I 0x69 0xbd 0x0d|Z on|" ] && [ "$(kmsg "post : chien de garde du SoC au noyau")" = 1 ] && [ "$(cat "$T/r/0x10050000")" = 0x0000ff39 ]' "K1 post : chargeur puis ztouch on, WTCON intact (vu : $(seql))"
reset "zboot.chg=dry"; rm -rf "${T:?}/sys/bus/platform/drivers/s3c2410-wdt" "${T:?}/var"; lie
hook pre suspend
chk '[ ! -s "$T/seq" ] && [ "$(kmsg "veille\[dry\]")" -ge 1 ] && [ "$(kmsg "pre : chien de garde du SoC au noyau")" = 1 ]' "K2 pilote lié sans témoin : simulation, chien de garde du SoC laissé au noyau"
reset "zboot.chg=dry"; rm -rf "${T:?}/sys/bus/platform/drivers/s3c2410-wdt" "${T:?}/var"; temoin legere
hook pre suspend
chk '[ ! -s "$T/seq" ] && [ "$(kmsg "veille\[dry\]")" -ge 1 ] && [ "$(kmsg "ecrirait 0x10050000 <- 0x0000ff18")" = 1 ]' "K3 témoin sans pilote lié : simulation (comme en 0.5)"
reset "zboot.chg=dry zboot.veille=essai"; rm -rf "${T:?}/sys/bus/platform/drivers/s3c2410-wdt" "${T:?}/var"; lie
hook pre suspend
chk '! grep -q "^D " "$T/seq" && [ "$(kmsg "veille\[essai\]")" -ge 1 ]' "K4 essai avec pilote lié : chien de garde du SoC jamais écrit"
rm -rf "${T:?}/sys/bus/platform/drivers/s3c2410-wdt" "${T:?}/var"

echo "### syntaxe"
chk 'dash -n "$V"' "dash -n kernel/beyond1lte/zveille-b1lte.sh"

echo
if [ $FAIL = 0 ]; then echo "TOUT OK ($NOK contrôles)"; else echo "ECHECS ($NOK ok)"; exit 1; fi
