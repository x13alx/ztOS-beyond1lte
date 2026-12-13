#!/bin/bash
# test-zchg-demarrage-b1lte : constat S2 de la séance 052-1 (câble branché au
# démarrage : zchg n'écrivait rien, la charge restait à 500 / 450 mA).
# Écrit pour ztOS beyond1lte, 2026-12-12 (branche 052-charge-demarrage,
# docs/versions/052-charge-demarrage.md). Sans root, rien sur le téléphone,
# aucune écriture hors d'un dossier temporaire. Durée : ~40 s.
#
#   scripts/test-zchg-demarrage-b1lte.sh        (dans WSL)
#
# zchg-b1lte.sh tourne sous dash (mode reel, tours de 0,2 s) contre un faux
# MAX77705 À ÉTAT, chargé depuis les deux états de départ du banc
# scripts/max77705-sim/sim.c de la branche 052-max77705 (tables releve_cable
# et releve_sans_cable, lues dans le fichier, jamais recopiées ici) :
#   1 « releve » : démarrage câble branché (CDP, BC_STATUS 0x82, CC_STATUS0
#     0x51). Dans ce relevé, CNFG_09 / CNFG_02 valent 0x3b / 0x5e, écrits par
#     zchg ; ils sont remplacés par ce que S-Boot laisse au redémarrage câble
#     branché, 0x13 / 0x49 (relevé du second démarrage de la séance 052-1,
#     releves/052-releves/sortie-telephone/sortie/3a-max77705-cable-2.txt,
#     hors Git : « S-Boot chg : 19 73 21 19 », 0x69:0xc0 0x13, 0x69:0xb9 0x49).
#     Puis débranché, rebranché, arrêt (TERM).
#   2 « releve-sans-cable » : démarrage sans câble, câble branché après (les
#     valeurs 0x25:0x08 et 0x25:0x0a du relevé avec câble), débranché,
#     rebranché, arrêt (TERM).
#   3 comme 1, MAX77705=1 (marche 2 : la jauge est au noyau ; VCELL lu dans
#     voltage_now, i2cget refusé sur 0x36 comme EBUSY).
# Chaque cas tourne avec zchg AVANT la correction (c387c41, integration-052 au départ de la branche ; figé pour rester juste après la fusion) et
# APRÈS (l'arbre de travail). Sortie : chaque écriture (registre, avant,
# après, phase), puis les contrôles « ok / KO ».
set -u
cd "$(dirname "$0")/.."
REPO=$PWD
Z=$REPO/kernel/beyond1lte/zchg-b1lte.sh
SIM=$REPO/scripts/max77705-sim/sim.c
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
FAIL=0
ok() { echo "  ok  $*"; }
ko() { echo "  KO  $*"; FAIL=1; }
chk() { if eval "$1"; then ok "$2"; else ko "$2"; fi; }
# gshow <révision:chemin> : git show ; dans WSL, un worktree créé sous
# Windows a un .git « gitdir: A:/... » que git ne suit pas : on passe alors
# par le dépôt commun (/mnt/<lettre>/...).
gshow() {
	git show "$1" 2>/dev/null && return 0
	[ -f .git ] || return 1
	gd=$(sed -n 's/^gitdir: //p' .git | sed 's#^\([A-Za-z]\):/#/mnt/\L\1/#')
	[ -f "$gd/commondir" ] || return 1
	cd_=$(cat "$gd/commondir"); case $cd_ in /*) ;; *) cd_=$gd/$cd_ ;; esac
	git --git-dir="$cd_" show "$1" 2>/dev/null
}

# ---- les états de départ du banc ----
if grep -q 'releve_sans_cable\[\] = {' "$SIM" 2>/dev/null; then
	cp "$SIM" "$T/sim.c"; SRC="$SIM"
else
	gshow origin/052-max77705:scripts/max77705-sim/sim.c > "$T/sim.c" 2>/dev/null ||
		{ echo "sim.c avec releve_sans_cable introuvable (ni ici, ni origin/052-max77705)"; exit 2; }
	SRC="origin/052-max77705:scripts/max77705-sim/sim.c"
fi
table() {	# table <nom> : lignes « adresse registre valeur »
	sed -n "/^static const struct .* $1\[\] = {/,/^};/p" "$T/sim.c" |
		sed -n 's/.*{ *\(0x[0-9a-f]*\), *\(0x[0-9a-f]*\), *\(0x[0-9a-f]*\) *}.*/\1 \2 \3/p'
}
table releve_cable > "$T/etat-releve"
table releve_sans_cable > "$T/etat-sans-cable"
echo "### états de départ : $SRC ($(wc -l < "$T/etat-releve") et $(wc -l < "$T/etat-sans-cable") registres)"
[ "$(wc -l < "$T/etat-releve")" -ge 80 ] && [ "$(wc -l < "$T/etat-sans-cable")" -ge 80 ] ||
	{ echo "tables du banc illisibles"; exit 2; }
val() { awk -v a="$2" -v r="$3" '$1 == a && $2 == r { print $3 }' "$1"; }
BC_CABLE=$(val "$T/etat-releve" 0x25 0x08) CC_CABLE=$(val "$T/etat-releve" 0x25 0x0a)
echo "  câble du relevé : BC_STATUS $BC_CABLE, CC_STATUS0 $CC_CABLE ; sans câble : BC_STATUS $(val "$T/etat-sans-cable" 0x25 0x08)"

# ---- faux outils ----
mkdir -p "$T/bin" "$T/run" "$T/r" "$T/psy" "$T/sys/bus/platform/devices/15d60000.i2c/i2c-7"
cat > "$T/bin/i2cget" <<EOS
#!/bin/sh
# jauge au noyau (cas 3) : 0x36 refusé, comme i2c-dev (EBUSY)
[ "\$3" = 0x36 ] && [ -e $T/jauge-noyau ] && exit 1
f=$T/r/\$3_\$4
[ -f "\$f" ] || { echo 0x00; exit 0; }
v=\$(cat "\$f")
if [ "\${5:-}" = w ]; then printf '0x%04x\n' \$((v)); else printf '0x%02x\n' \$((v & 0xff)); fi
EOS
cat > "$T/bin/i2cset" <<EOS
#!/bin/sh
f=$T/r/\$3_\$4
a=\$(cat "\$f" 2>/dev/null || echo 0)
n=\$((\$5))
# WDTCLR (bits 1:0 de CNFG_06) s'efface seul : relance comptée, pas une écriture de réglage
if [ "\$3:\$4" = 0x69:0xbd ]; then echo K >> $T/kicks; printf '0x%02x\n' \$((n & ~3)) > "\$f"; exit 0; fi
printf '%s:%s %s -> %s [%s]\n' "\$3" "\$4" "\$(printf 0x%02x \$((a)))" "\$(printf 0x%02x \$n)" "\$(cat $T/phase)" >> $T/ecrit
printf '0x%02x\n' \$n > "\$f"
EOS
printf '#!/bin/sh\necho "T $*" >> %s/ecrit\n' "$T" > "$T/bin/i2ctransfer"
cat > "$T/bin/devmem" <<EOS
#!/bin/sh
if [ \$# -ge 3 ]; then [ "\$((\$1))" = \$((0x15c40004)) ] && echo \$((\$3 & 0xf)) > $T/ch; exit 0; fi
if [ "\$((\$1))" = \$((0x15c40008)) ]; then echo \$((0x80000000 | \$(cat $T/raw\$(cat $T/ch)))); else echo 0; fi
EOS
printf '#!/bin/sh\necho "$*" >> %s/sysctl\n' "$T" > "$T/bin/systemctl"
chmod +x "$T"/bin/*
echo 0 > "$T/ch"
# NTC à 30 °C (tables du S10, comme test-zchg-b1lte.sh) : batterie, chargeur, usb
echo 1828 > "$T/raw4"; echo 1787 > "$T/raw3"; echo 1816 > "$T/raw1"

# copie <source> <cible> : chemins redirigés, tours de 0,2 s
copie() {
	sed -e "s#/proc/cmdline#$T/cmdline#; s#> /dev/kmsg#>> $T/kmsg#; s#/run/#$T/run/#g; s#/sys/bus#$T/sys/bus#; s#FG_PSY=/sys/class/power_supply/max170xx_battery#FG_PSY=$T/psy-actif#; s#sleep 3#sleep 0.2#; s#^\t\tsleep 0.5\$#\t\tsleep 0.04#" "$1" > "$2"
}
copie "$Z" "$T/apres.sh"
gshow c387c41:kernel/beyond1lte/zchg-b1lte.sh > "$T/avant-src.sh" 2>/dev/null ||
	{ echo "c387c41:kernel/beyond1lte/zchg-b1lte.sh introuvable"; exit 2; }
copie "$T/avant-src.sh" "$T/avant.sh"
for f in apres avant; do
	grep -q "$T/cmdline" "$T/$f.sh" && grep -q "FG_PSY=$T/psy-actif" "$T/$f.sh" ||
		{ echo "copie de zchg ($f) : chemins non redirigés"; exit 2; }
done
echo "console=tty0 zboot.chg=reel" > "$T/cmdline"

charger() {	# charger <fichier d'état>
	rm -rf "${T:?}"/r/* "${T:?}"/run/* "${T:?}"/psy-actif "${T:?}"/jauge-noyau
	while read -r a r v; do echo "$v" > "$T/r/${a}_${r}"; done < "$1"
	: > "$T/ecrit"; : > "$T/kicks"; : > "$T/kmsg"; rm -f "$T/sysctl"
}
cable() { echo "$1" > "$T/r/0x25_0x08"; echo "$2" > "$T/r/0x25_0x0a"; }
phase() { echo "$1" > "$T/phase"; }
# lance <version> <cas> : déroulé commun, 1,5 s par phase, puis TERM
lance() {
	case $2 in
	releve|jauge)
		charger "$T/etat-releve"
		echo 0x13 > "$T/r/0x69_0xc0"; echo 0x49 > "$T/r/0x69_0xb9"	# S-Boot, câble branché (3a-max77705-cable-2.txt)
		if [ "$2" = jauge ]; then
			: > "$T/jauge-noyau"; mkdir -p "$T/psy-actif"
			echo 4323000 > "$T/psy-actif/voltage_now"	# VCELL 0xd832 du relevé, en µV
		fi
		phase "demarrage, cable branche"
		( sleep 1.5; phase "debranche"; cable 0x00 0x00; sleep 1.5; phase "rebranche"; cable "$BC_CABLE" "$CC_CABLE"; sleep 1.5; phase "arret (TERM)" ) & ;;
	sans)
		charger "$T/etat-sans-cable"
		phase "demarrage, sans cable"
		( sleep 1.5; phase "branche apres le demarrage"; cable "$BC_CABLE" "$CC_CABLE"; sleep 1.5; phase "debranche"; cable 0x00 0x00; sleep 1.5; phase "rebranche"; cable "$BC_CABLE" "$CC_CABLE"; sleep 1.5; phase "arret (TERM)" ) & ;;
	esac
	n=$([ "$2" = sans ] && echo 6.6 || echo 5.1)
	env PATH="$T/bin:$PATH" timeout -s TERM "$n" dash "$T/$1.sh" 2>/dev/null; RC=$?
	wait; sleep 0.3
	cp "$T/ecrit" "$T/ecrit-$1-$2"; cp "$T/kmsg" "$T/kmsg-$1-$2"
	echo "--- zchg $1 la correction, cas $2 : écritures (registre avant -> après [phase]) ; relances du chien de garde : $(wc -l < "$T/kicks") ; code $RC"
	if [ -s "$T/ecrit" ]; then sed 's/^/      /' "$T/ecrit"; else echo "      (aucune)"; fi
	grep -c "cable du depart" "$T/kmsg" > "$T/cdd-$1-$2"
}
# liste <version> <cas> : « registre après » de chaque écriture, dans l'ordre
liste() { awk '{ print $1, $4 }' "$T/ecrit-$1-$2" | tr '\n' ' ' | sed 's/ $//'; }
# par phase : « phase : registre après ... »
parphase() { sed 's/^\([^ ]*\) .* -> \([^ ]*\) \[\(.*\)\]$/\3|\1 \2/' "$T/ecrit-$1-$2" |
	awk -F'|' '$1 != p { if (p != "") printf "%s ; ", s; p = $1; s = $1 ":" } { s = s " " $2 } END { if (p != "") printf "%s", s }'; }

echo; echo "### cas 1 : démarrage câble branché (état « releve », S-Boot 0x13 / 0x49)"
lance avant releve; lance apres releve
echo; echo "### cas 2 : câble branché après le démarrage (état « releve-sans-cable »)"
lance avant sans; lance apres sans
echo; echo "### cas 3 : comme le cas 1, MAX77705=1 (jauge au noyau, VCELL par voltage_now)"
lance apres jauge

echo; echo "### contrôles"
R4="0x69:0xc0 0x3b 0x69:0xb9 0x5e 0x69:0xc0 0x23 0x69:0xb9 0x52 0x69:0xc0 0x3b 0x69:0xb9 0x5e 0x69:0xc0 0x23 0x69:0xb9 0x52"
chk '[ "$(liste avant releve)" = "0x69:0xc0 0x23 0x69:0xb9 0x52 0x69:0xc0 0x3b 0x69:0xb9 0x5e 0x69:0xc0 0x23 0x69:0xb9 0x52" ] && ! grep -q "demarrage" "$T/ecrit-avant-releve" && [ "$(cat "$T/cdd-avant-releve")" -ge 1 ]' \
	"AVANT, cas 1 : rien d'écrit tant que le câble du départ reste branché (le constat S2), écritures au débranchement seulement"
chk '[ "$(liste apres sans)" = "$R4" ]' "APRÈS, cas 2 (branché après) : 0x3b / 0x5e, 0x23 / 0x52, 0x3b / 0x5e, 0x23 / 0x52 (vu : $(liste apres sans))"
chk '[ "$(liste avant sans)" = "$(liste apres sans)" ]' "cas 2 : la correction ne change rien quand le câble arrive après le démarrage"
chk '[ "$(liste apres releve)" = "$R4" ]' "APRÈS, cas 1 (branché au démarrage) : mêmes valeurs, même ordre que le cas 2 (vu : $(liste apres releve))"
chk 'grep -q "^0x69:0xc0 0x13 -> 0x3b \[demarrage, cable branche\]$" "$T/ecrit-apres-releve" && grep -q "^0x69:0xb9 0x49 -> 0x5e \[demarrage, cable branche\]$" "$T/ecrit-apres-releve"' "APRÈS, cas 1 : CNFG_09 0x13 -> 0x3b puis CNFG_02 0x49 -> 0x5e dès le démarrage"
chk '[ "$(liste apres jauge)" = "$R4" ]' "cas 3 (MAX77705=1) : mêmes écritures que le cas 1"
chk '! grep -h -v "^0x69:0xc0 \|^0x69:0xb9 " "$T"/ecrit-apres-* | grep -q .' "APRÈS : rien d'autre que CNFG_09 et CNFG_02 (ni 0x25, ni 0x66, ni 0x36, ni AFC)"
chk '! grep -h "^0x69:" "$T"/ecrit-apres-* | awk "{ print \$4 }" | grep -v -x "0x3b\|0x5e\|0x23\|0x52" | grep -q .' "APRÈS : aucune valeur hors de 0x3b, 0x5e, 0x23, 0x52 (valeurs déjà écrites en C4 à C8, V8 et à la séance 052-1)"
chk '[ "$(cat "$T/cdd-apres-releve")" = 0 ] && [ "$(cat "$T/cdd-apres-sans")" = 0 ] && [ ! -e "$T/run/zchg.depart" ]' "APRÈS : plus de ligne « cable du depart », plus de /run/zchg.depart"
chk 'grep -q "VCELL 4323 mV" "$T/kmsg-apres-jauge" || ! grep -q "VCELL" "$T/kmsg-apres-jauge"' "cas 3 : VCELL lu par le noyau (4323 mV) quand il est journalisé"
for c in releve sans jauge; do
	[ -s "$T/kmsg-apres-$c" ] && ! grep -q "ARRET : .*relu different\|illisible" "$T/kmsg-apres-$c" ||
		ko "cas $c : ligne d'alerte au journal"
done
echo
echo "### par phase (APRÈS) :"
for c in releve sans jauge; do echo "  $c : $(parphase apres "$c")"; done
[ $FAIL -eq 0 ] && { echo "### tout OK"; exit 0; }
echo "### ÉCHEC"; exit 1
