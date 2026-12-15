#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14, ztOS 0.6
#
# test-revue-installer : banc de la revue, par le shell 13, de l'installation
# qui garde les données (suite 2 du shell 13). Fait tourner les VRAIS scripts
# du shell 1, sans les modifier, autour de faux outils :
#   scripts/installer-depuis-pc.sh, kernel/beyond1lte/zrecovery-reinstall.sh,
#   kernel/beyond1lte/zdata-b1lte.sh, scripts/flash-systeme.sh,
#   scripts/flash-userdata.sh ; zflash-b1lte.sh et zufs-b1lte.sh lus.
# Faux : la recovery jointe par telnet (un nc qui exécute la commande reçue
# dans un bac à sable, /run et /etc/zrecovery remplacés), zflash (même règle
# que le vrai : un seul à la fois, sinon code 2, l.167), zdata, le PC qui
# envoie l'image, zufs, blockdev, blkdiscard, mke2fs, od.
#
#   bash scripts/revue-installer/test-revue-installer.sh DOSSIER
# DOSSIER : une copie de origin/06-integration (git archive). Rien n'est
# écrit hors d'un dossier temporaire ; rien ne touche un disque.
# Sortie : une ligne CONFORME ou DEFAUT par point ; code 0 si aucun DEFAUT.
set -u
R=${1:?usage : test-revue-installer.sh DOSSIER (copie de origin/06-integration)}
R=$(cd "$R" && pwd) || exit 2
INST=$R/scripts/installer-depuis-pc.sh
HOOK=$R/kernel/beyond1lte/zrecovery-reinstall.sh
ZDATA=$R/kernel/beyond1lte/zdata-b1lte.sh
ZFLASH=$R/kernel/beyond1lte/zflash-b1lte.sh
for f in "$INST" "$HOOK" "$ZDATA" "$ZFLASH" "$R/scripts/flash-systeme.sh" "$R/scripts/flash-userdata.sh"; do
	[ -f "$f" ] || { echo "absent : $f"; exit 2; }
done
TOP=$(mktemp -d)
trap 'rm -rf "${TOP:?}"' EXIT
: > "$TOP/nc.err"
HPATH=$PATH
# les commandes de la busybox de la recovery (BusyBox 1.36.1, Ubuntu
# 1:1.36.1-6ubuntu3.1, celle que scripts/fetch-busybox.py pose dans
# l'initramfs, installée par « busybox --install -s /bin » dans init) ;
# BUSYBOX=binaire arm64 : liste relue sur lui (--list)
APPLETS=$(dirname "${BASH_SOURCE[0]}")/applets-recovery.txt
if [ -n "${BUSYBOX:-}" ]; then "$BUSYBOX" --list > "$TOP/applets" && APPLETS=$TOP/applets; fi
[ -s "$APPLETS" ] || { echo "liste des commandes de la recovery absente : $APPLETS"; exit 2; }
nd=0 nc=0
conforme() { nc=$((nc + 1)); echo "CONFORME $*"; }
defaut() { nd=$((nd + 1)); echo "DEFAUT $*"; }

# bac SB : un téléphone factice dans la recovery ; pose SB
bac() {
	SB=$TOP/$1
	mkdir -p "$SB/run" "$SB/etc" "$SB/bin"
	: > "$SB/trace"
	# les commandes de la recovery : SEULEMENT celles de sa busybox (liste
	# applets-recovery.txt), prises sur l'hôte ; rien d'autre dans le PATH des
	# commandes reçues par telnet et du crochet
	mkdir -p "$SB/rbin"
	while read -r a; do
		p=$(PATH=$HPATH command -v "$a" 2>/dev/null) && [ "${p#/}" != "$p" ] && ln -s "$p" "$SB/rbin/$a"
	done < "$APPLETS"
	# la recovery : nc -w 20 HOTE PORT, commande sur l'entrée, puis « exit »
	cat > "$SB/nc" <<EOF
#!/bin/bash
c=\$(cat)
printf '%s\n' "\$c" >> "$SB/nc.log"
c=\$(printf '%s\n' "\$c" | grep -v '^exit\$')
c=\${c//\/etc\/zrecovery\/reinstall/$SB/etc/reinstall}
c=\${c//\/run\//$SB/run/}
# COURSE=1 (I2b) : l'écran lance une réinstallation « effacer » juste entre
# le contrôle de l'installateur et le lancement de son crochet (repéré au
# mot du crochet, pas à l'outil qui le lance)
if [ "\${COURSE:-0}" = 1 ] && [[ \$c == *"reinstall garder-donnees"* ]] && [ ! -e "$SB/course" ]; then
	: > "$SB/course"
	env PATH="$SB/rbin" ZR_BIN=$SB/bin ZR_RUN=$SB/run /bin/sh "$HOOK" effacer-donnees > /dev/null 2>&1 &
	for _ in \$(seq 50); do [ -e "$SB/run/zflash" ] && break; sleep 0.1; done
fi
# une commande introuvable est notée même si la commande envoyée jette sa
# sortie d'erreur (« … > /dev/null 2>&1 & » : c'est ainsi que nohup a passé)
env PATH="$SB/rbin" NCERR="$TOP/nc.err" /bin/bash --posix -c 'command_not_found_handle() { echo "introuvable dans la recovery : \$1" >> "\$NCERR"; return 127; }; eval "\$1"' _ "\$c" 2>> "$TOP/nc.err"
EOF
	# le crochet de la recovery : le VRAI, avec ses variables de test
	cat > "$SB/etc/reinstall" <<EOF
#!/bin/sh
# crochet du banc (garder-donnees)
ZR_BIN=$SB/bin ZR_RUN=$SB/run exec /bin/sh "$HOOK" "\$@"
EOF
	# zflash : un seul à la fois (comme le vrai, l.167) ; attend l'image du PC
	cat > "$SB/bin/zflash" <<EOF
#!/bin/sh
PATH="$HPATH"
echo "zflash \$*" >> "$SB/trace"
[ "\$1" = ecrire-system ] || exit 2
mkdir "$SB/run/zflash" 2>/dev/null || { echo "zflash: $SB/run/zflash existe deja (zflash en cours ?)"; exit 2; }
i=0
while [ ! -e "$SB/run/pc-envoye" ] && [ \$i -lt 200 ]; do sleep 0.1; i=\$((i + 1)); done
rmdir "$SB/run/zflash"
[ -e "$SB/run/pc-envoye" ] || exit 1
echo "zflash: systeme ecrit" ; exit 0
EOF
	cat > "$SB/bin/zdata" <<EOF
#!/bin/sh
PATH="$HPATH"
echo "zdata \$*" >> "$SB/trace"
case "\$1" in etat) exit \${ZD_ETAT:-0} ;; *) exit 0 ;; esac
EOF
	# le PC : flash-systeme.sh, l'image arrive au zflash qui écoute
	cat > "$SB/flash.sh" <<EOF
#!/bin/bash
echo "flash \$*" >> "$SB/trace"
touch "$SB/run/pc-envoye"; sleep 0.5; exit 0
EOF
	chmod +x "$SB/nc" "$SB/etc/reinstall" "$SB/bin/zflash" "$SB/bin/zdata" "$SB/flash.sh"
	head -c 8192 /dev/urandom > "$SB/img"
	SUM=$(sha256sum < "$SB/img" | cut -d' ' -f1)
}
installer() {	# installer ARGS... : le vrai installer-depuis-pc.sh dans le bac
	ZI_NC=$SB/nc ZI_FLASH=$SB/flash.sh ZI_ATTENTE=0.3 ZI_TOURS=30 bash "$INST" "$@" > "$SB/inst.log" 2>&1
}
attendre_fin() {	# les crochets lancés en arrière-plan ont fini
	for _ in $(seq 60); do
		[ -e "$SB/run/zflash" ] || ! pgrep -f "$HOOK" > /dev/null || { sleep 0.2; continue; }
		pgrep -f "$HOOK" > /dev/null || break
		sleep 0.2
	done
	sleep 0.3
}

echo "== I1 : chemin normal, données présentes (zdata etat 0)"
bac i1
export ZD_ETAT=0
installer "$SB/img" "$SUM"; c=$?
attendre_fin
if [ $c = 0 ] && grep -q INSTALLER_DEPUIS_PC_OK "$SB/inst.log" && ! grep -q -E "effacer|creer" "$SB/trace"; then
	conforme "I1 : système écrit, données gardées, ni effacer ni créer ($(tr '\n' ';' < "$SB/trace"))"
else
	defaut "I1 : code $c ; trace : $(tr '\n' ';' < "$SB/trace")"
fi

echo "== I2 : une réinstallation « effacer » déjà lancée depuis l'écran, en attente du PC"
bac i2
export ZD_ETAT=0
ZR_BIN=$SB/bin ZR_RUN=$SB/run sh "$HOOK" effacer-donnees > /dev/null 2>&1 &
for _ in $(seq 50); do [ -e "$SB/run/zflash" ] && break; sleep 0.1; done
installer "$SB/img" "$SUM"; c=$?
attendre_fin
wait
if grep -q "zdata effacer-userdata" "$SB/trace"; then
	defaut "I2 (haute) : installer-depuis-pc.sh envoie l'image au zflash de la session « effacer » déjà en attente ; les données sont EFFACÉES (installer : code $c, « $(tail -n 1 "$SB/inst.log")») ; trace : $(tr '\n' ';' < "$SB/trace")"
else
	conforme "I2 : refus quand une réinstallation est déjà en cours (code $c)"
fi

echo "== I2b : la même réinstallation « effacer », lancée depuis l'écran PENDANT l'installation (entre le contrôle et le crochet)"
bac i2b
export ZD_ETAT=0
COURSE=1 installer "$SB/img" "$SUM"; c=$?
attendre_fin
wait
if grep -q "zdata effacer-userdata" "$SB/trace"; then
	defaut "I2b : course entre le contrôle (étape 2 bis) et le crochet : données EFFACÉES (installer : code $c, « $(tail -n 1 "$SB/inst.log")») ; trace : $(tr '\n' ';' < "$SB/trace")"
else
	conforme "I2b : course : rien d'effacé (installer : code $c, « $(tail -n 1 "$SB/inst.log")»)"
fi

echo "== I3 : lecture de userdata en erreur (EIO) : zdata etat dit « absente »"
SB=$TOP/i3; mkdir -p "$SB/sys/class/block/sdz31" "$SB/dev" "$SB/run" "$SB/path"
printf 'DEVNAME=sdz31\nPARTNAME=userdata\n' > "$SB/sys/class/block/sdz31/uevent"
: > "$SB/sys/class/block/sdz31/partition"
: > "$SB/trace"
# des données ZR_DATA valides : 53 ef à 1080, ZR_DATA à 1144
head -c 4096 /dev/zero > "$SB/dev/sdz31"
printf '\x53\xef' | dd of="$SB/dev/sdz31" bs=1 seek=1080 conv=notrunc status=none
printf 'ZR_DATA' | dd of="$SB/dev/sdz31" bs=1 seek=1144 conv=notrunc status=none
cat > "$SB/path/blockdev" <<'EOF'
#!/bin/sh
case "$1" in --getsize64) echo 119126622208 ;; --getro) echo 0 ;; esac
EOF
cat > "$SB/path/zufs" <<EOF
#!/bin/sh
case "\$1" in flashok) echo "ZUFS_TARGET=$SB/dev/sdz31" ;; esac
exit 0
EOF
for o in blkdiscard mke2fs; do
	printf '#!/bin/sh\necho "%s $*" >> "%s/trace"\nexit 0\n' "$o" "$SB" > "$SB/path/$o"
done
chmod +x "$SB/path/"*
zd() { PATH="$SB/path:$PATH" ZDATA_ZUFS=$SB/path/zufs ZDATA_RUN=$SB/run ZDATA_DEV=$SB/dev ZDATA_SYS=$SB/sys \
	ZDATA_MKE2FS=$SB/path/mke2fs ZDATA_MOUNTS=/dev/null sh "$ZDATA" "$@" > "$SB/zd.log" 2>&1; }
zd etat; c0=$?
# la lecture échoue : od ne rend rien (erreur d'entrée-sortie de l'UFS)
printf '#!/bin/sh\necho "od: read error: Input/output error" >&2\nexit 1\n' > "$SB/path/od"; chmod +x "$SB/path/od"
zd etat; c1=$?
if [ $c0 = 0 ] && [ $c1 = 3 ]; then
	zd creer-userdata; c2=$?
	if grep -q -E "blkdiscard|mke2fs" "$SB/trace"; then
		defaut "I3 (haute) : données ZR_DATA présentes (etat lisible : code $c0), puis une erreur de lecture : « zdata etat » rend 3 (« ZDATA absente ») au lieu de 1 ; « reinstall garder-donnees » appelle alors « zdata creer-userdata », qui relit, échoue de même et EFFACE (code $c2 ; $(tr '\n' ';' < "$SB/trace"))"
	else
		defaut "I3 : « zdata etat » rend 3 sur une erreur de lecture (code $c1) ; creer-userdata n'a rien écrit ici (code $c2)"
	fi
else
	conforme "I3 : erreur de lecture : etat rend $c1 (pas « absente »)"
fi

echo "== I4 : aucun argument de installer-depuis-pc.sh ne mène à « effacer »"
bac i4
k=0 bad=
for a in "--effacer-tout|IMG|SUM" "IMG|SUM|--effacer-tout" "IMG|SUM|effacer-donnees" "IMG|effacer-donnees" \
	"IMG|SUM|--a-blanc|x" "IMG|SUM|--a-blanc" "IMG|SUM|-x" "--a-blanc|IMG|SUM" "IMG|SUM; effacer|--a-blanc"; do
	IFS='|' read -r -a v <<< "$a"
	for i in "${!v[@]}"; do v[$i]=${v[$i]//IMG/$SB/img}; v[$i]=${v[$i]//SUM/$SUM}; done
	installer "${v[@]}"; c=$?
	k=$((k + 1))
	case "$a" in "IMG|SUM|--a-blanc") [ $c = 0 ] || bad="$bad [$a : code $c]" ;; *) [ $c != 0 ] || bad="$bad [$a : code 0]" ;; esac
done
if grep -q effacer "$SB/nc.log" 2>/dev/null || grep -q -E "flash|zflash|zdata" "$SB/trace" || [ -n "$bad" ]; then
	defaut "I4 : $bad ; envoyé : $(grep -c . "$SB/nc.log" 2>/dev/null) lignes, dont « effacer » : $(grep -c effacer "$SB/nc.log" 2>/dev/null)"
else
	conforme "I4 : $k jeux d'arguments ; seul « IMAGE SHA256 --a-blanc » passe (à blanc) ; rien de lancé, « effacer » jamais envoyé"
fi

echo "== I5 : crochet « garder-donnees », toutes les issues de zflash et de zdata etat"
bac i5
cat > "$SB/bin/zflash" <<EOF
#!/bin/sh
echo "zflash \$*" >> "$SB/trace"; exit \${ZF:-0}
EOF
chmod +x "$SB/bin/zflash"
k=0 bad=
for zf in 0 1 2 3 9; do for ze in 0 1 2 3 4 5 6 7; do
	: > "$SB/trace"
	ZF=$zf ZD_ETAT=$ze ZR_BIN=$SB/bin ZR_RUN=$SB/run sh "$HOOK" garder-donnees > /dev/null 2>&1; c=$?
	k=$((k + 1))
	grep -q effacer "$SB/trace" && bad="$bad [zflash $zf, etat $ze : effacer]"
	if grep -q creer-userdata "$SB/trace"; then [ "$zf:$ze" = 0:3 ] || bad="$bad [zflash $zf, etat $ze : creer]"; fi
	[ "$zf" = 0 ] || ! grep -q zdata "$SB/trace" || bad="$bad [zflash $zf : zdata appelé]"
	case "$zf:$ze" in 0:0|0:3) [ $c = 0 ] || bad="$bad [$zf:$ze code $c]" ;; *) [ $c != 0 ] || bad="$bad [$zf:$ze code 0]" ;; esac
done; done
if [ -z "$bad" ]; then
	conforme "I5 : $k combinaisons ; jamais « effacer » ; « creer-userdata » seulement si système écrit et etat 3 ; userdata jamais touché si zflash échoue"
else
	defaut "I5 :$bad"
fi

echo "== I6 : le PC ne peut pas demander l'effacement au système"
bac i6
cp "$R/scripts/flash-systeme.sh" "$R/scripts/flash-userdata.sh" "$SB/"
printf '#!/bin/sh\necho "nc $*" >> "%s/trace"\ncat > /dev/null\n' "$SB" > "$SB/pcnc"; chmod +x "$SB/pcnc"
ZFLASH_NC=$SB/pcnc bash "$SB/flash-systeme.sh" --effacer-tout > /dev/null 2>&1; c1=$?
ZFLASH_NC=$SB/pcnc ZFLASH_FORMAT=erofs bash "$SB/flash-userdata.sh" --effacer-tout "$SB/img" > /dev/null 2>&1; c2=$?
d=$(grep -c -F '[ "$CIBLE" != system ] || { R="ERR DISCARD refuse' "$ZFLASH")
if [ $c1 != 0 ] && [ $c2 = 2 ] && ! grep -q "^nc" "$SB/trace" && [ "$d" = 1 ]; then
	conforme "I6 : flash-systeme --effacer-tout : code $c1 ; erofs + --effacer-tout : code $c2, aucune connexion ; zflash ecrire-system refuse DISCARD (l.442)"
else
	defaut "I6 : codes $c1 / $c2, connexions : $(grep -c '^nc' "$SB/trace"), garde DISCARD : $d"
fi

echo "== I7 : règles 2 et 12 (lecture)"
f=$(grep -n -E "(/dev/(block/)?sd[a-z][0-9]|sboot|up_param|bootloader)" "$INST" "$HOOK" "$ZDATA" "$ZFLASH" "$R/scripts/flash-systeme.sh" "$R/scripts/flash-userdata.sh" | grep -v -E ":[0-9]+:\s*#")
if [ -z "$f" ]; then
	conforme "I7 : aucun /dev/sdXN en dur, aucune partition de démarrage nommée hors commentaire ; cibles par PARTNAME et taille (zufs flashok/systemok, zdata userdata_lecture)"
else
	defaut "I7 : $f"
fi

echo "== I8 : chaque commande envoyée à la recovery existe dans sa busybox"
if grep -q -i -E "not found|introuvable|applet not found" "$TOP/nc.err"; then
	defaut "I8 : commande absente de la recovery : $(grep -i -E "not found|introuvable" "$TOP/nc.err" | sort -u | head -3 | tr '\n' ';')"
elif ! grep -q -x setsid "$APPLETS" || grep -q -x nohup "$APPLETS"; then
	defaut "I8 : liste des commandes inattendue (setsid absent ou nohup présent) : $APPLETS"
else
	conforme "I8 : aucune commande introuvable dans les envois des cas I1 à I4 ($(wc -l < "$APPLETS") commandes de la busybox ; nohup absent, setsid présent)"
fi

echo "== $nc CONFORME, $nd DEFAUT"
[ "$nd" = 0 ]
