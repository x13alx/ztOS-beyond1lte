#!/bin/bash
# Test à vide de kernel/beyond1lte/zdecon-b1lte.sh (2026-12-03,
# docs/etudes/etude-cadence.md section 7) : un faux /sys/class/drm, un faux
# /proc (cmdline, modules), un faux insmod qui joue la sonde de bx-decon
# (retrait de simpledrm, carte DRM de bx-decon) ou ses échecs. Lancé par dash,
# comme le busybox sh de l'initramfs. Rien sur le téléphone, aucun privilège.
#
#   bash scripts/test-zdecon-b1lte.sh
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
SRC=$D/kernel/beyond1lte/zdecon-b1lte.sh
PR=$D/kernel/beyond1lte/pre-root.sh
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
nok=0 nko=0
ok() { nok=$((nok + 1)); echo "OK  $*"; }
ko() { nko=$((nko + 1)); echo "KO  $*"; }

command -v dash >/dev/null || { echo "dash absent"; exit 1; }
dash -n "$SRC" && ok "dash -n zdecon-b1lte.sh" || ko "dash -n zdecon-b1lte.sh"
dash -n "$PR" && ok "dash -n pre-root.sh" || ko "dash -n pre-root.sh"
grep -v '^[[:space:]]*#' "$SRC" | grep -qE 'devmem|i2cset|i2ctransfer|i2cget|/dev/mem' &&
	ko "zdecon touche au matériel" || ok "zdecon : ni devmem ni i2c"
[ "$(tail -n 4 "$PR" | grep -cxF '	/bin/zdecon demarrage')" = 1 ] &&
	ok "pre-root.sh lance /bin/zdecon demarrage à la fin" || ko "pre-root.sh : appel de zdecon absent ou déplacé"
# l'appel vient après le dernier contrôle de la racine (dernier pr_fail)
lf=$(grep -n 'pr_fail' "$PR" | tail -n 1 | cut -d: -f1)
lz=$(grep -nxF '	/bin/zdecon demarrage' "$PR" | cut -d: -f1)
[ -n "$lf" ] && [ -n "$lz" ] && [ "$lz" -gt "$lf" ] &&
	ok "zdecon après le dernier pr_fail (l.$lf < l.$lz)" || ko "zdecon avant un contrôle de la racine"

# --- faux insmod -----------------------------------------------------------
# FI_MODE : ok (sonde réussie : simpledrm retiré, carte de bx-decon),
# enodev (refus avant le retrait), apres (échec après le retrait),
# garde (bx-decon chargé, simpledrm encore là), sanscarte (chargé, aucune
# carte), dmafail (drm_dma_helper refusé), blfail (backlight refusé,
# 2026-12-04)
cat > "$T/insmod" <<'EOF'
#!/bin/sh
m=${1##*/}
echo "$m" >> "$C/insmod.log"
case "$m:$FI_MODE" in
backlight.ko:blfail) echo "insmod: can't insert 'backlight.ko': Invalid argument" >&2; exit 1 ;;
backlight.ko:*) echo "backlight 1 - Live" >> "$C/proc/modules"; exit 0 ;;
drm_dma_helper.ko:dmafail) echo "insmod: can't insert 'drm_dma_helper.ko': Invalid argument" >&2; exit 1 ;;
drm_dma_helper.ko:*) echo "drm_dma_helper 1 - Live" >> "$C/proc/modules"; exit 0 ;;
bx-decon.ko:enodev) echo "insmod: can't insert 'bx-decon.ko': No such device" >&2; exit 1 ;;
bx-decon.ko:apres) rm -rf "$C/sys/class/drm/card0"; echo "insmod: can't insert 'bx-decon.ko': Cannot allocate memory" >&2; exit 1 ;;
bx-decon.ko:sanscarte) rm -rf "$C/sys/class/drm/card0"; echo "bx_decon 1 - Live" >> "$C/proc/modules"; exit 0 ;;
bx-decon.ko:garde) mkdir -p "$C/sys/class/drm/card1/device"; ln -s ../../../bus/platform/drivers/bx-decon "$C/sys/class/drm/card1/device/driver"
	echo "bx_decon 1 - Live" >> "$C/proc/modules"; exit 0 ;;
bx-decon.ko:ok) rm -rf "$C/sys/class/drm/card0" "$C/sys/class/drm/card0-Unknown-1"
	mkdir -p "$C/sys/class/drm/card1/device" "$C/sys/class/drm/card1-DSI-1"
	ln -s ../../../bus/platform/drivers/bx-decon "$C/sys/class/drm/card1/device/driver"
	echo "bx_decon 1 - Live" >> "$C/proc/modules"; exit 0 ;;
esac
echo "faux insmod : $m:$FI_MODE inattendu" >&2; exit 9
EOF
chmod +x "$T/insmod"

# cas NOM MODE CMDLINE [modules déjà chargés] [ko absent] : un faux système
# neuf (simpledrm en card0, son connecteur), zdecon lancé par dash
cas() {
	C=$T/$1
	mkdir -p "$C/sys/class/drm/card0/device" "$C/sys/class/drm/card0-Unknown-1" "$C/proc" "$C/run" "$C/mod"
	ln -s ../../../bus/platform/drivers/simple-framebuffer "$C/sys/class/drm/card0/device/driver"
	echo "$3" > "$C/proc/cmdline"
	printf '%s' "${4:-}" > "$C/proc/modules"
	: > "$C/mod/backlight.ko"
	: > "$C/mod/drm_dma_helper.ko"
	: > "$C/mod/bx-decon.ko"
	[ -z "${5:-}" ] || rm -f "$C/mod/$5"
	: > "$C/insmod.log"
	C=$C FI_MODE=$2 ZD_SYS=$C/sys ZD_PROC=$C/proc ZD_MOD=$C/mod ZD_RUN=$C/run \
		ZD_KMSG=$C/kmsg ZD_INSMOD=$T/insmod dash "$SRC" demarrage > "$C/out" 2>&1
	RC=$?
	ETAT=$(cat "$C/run/zdecon" 2>/dev/null)
	INS=$(tr '\n' ' ' < "$C/insmod.log")
	KM=$(cat "$C/kmsg" 2>/dev/null)
}
L="console=tty0 zboot.wdt=pet zboot.chg=dry zboot.acpm=on"
verifie() {	# verifie NOM ETAT_ATTENDU INSMOD_ATTENDUS [motif kmsg]
	[ "$RC" = 0 ] && [ "$ETAT" = "$2" ] && [ "$INS" = "$3" ] &&
		{ [ -z "${4:-}" ] || grep -q -- "$4" "$C/kmsg"; } &&
		ok "$1 : « $ETAT » ; insmod : ${INS:-aucun}" ||
		ko "$1 : code $RC, état « $ETAT » (attendu « $2 »), insmod « $INS » (attendu « $3 »)"
}

cas A ok "$L"
verifie "A sonde réussie" "bx-decon card1" "backlight.ko drm_dma_helper.ko bx-decon.ko "
grep -q 'avant : card0=simple-framebuffer' "$C/kmsg" && grep -q 'apres : card1=bx-decon' "$C/kmsg" &&
	ok "A : cartes avant et après au journal" || ko "A : cartes avant/après absentes du journal"
grep -q '^zboot| zdecon: ' "$C/kmsg" && ok "A : préfixe « zboot| zdecon: »" || ko "A : préfixe du journal"
[ -s "$C/run/zdecon.log" ] && ok "A : /run/zdecon.log écrit" || ko "A : /run/zdecon.log absent"

cas B ok "$L zboot.decon=off"
verifie "B zboot.decon=off" "simpledrm (zboot.decon=off)" ""
cas B2 ok "zboot.decon=off $L"
verifie "B2 zboot.decon=off en tête de ligne" "simpledrm (zboot.decon=off)" ""
cas C ok "$L zboot.decon=on"
verifie "C zboot.decon=on (inconnu)" "simpledrm (zboot.decon=on inconnu)" "" "<4>zboot| zdecon: zboot.decon=on inconnu"
cas C2 ok "$L xzboot.decon=off"
verifie "C2 xzboot.decon=off n'est pas zboot.decon" "bx-decon card1" "backlight.ko drm_dma_helper.ko bx-decon.ko "
cas D enodev "$L"
verifie "D refus avant le retrait (ENODEV)" "simpledrm (bx-decon non charge, card0 reste)" "backlight.ko drm_dma_helper.ko bx-decon.ko " "<3>zboot| zdecon: insmod bx-decon.ko a echoue"
cas E apres "$L"
verifie "E échec après le retrait" "aucune (bx-decon non charge, simpledrm parti)" "backlight.ko drm_dma_helper.ko bx-decon.ko " "<2>zboot| zdecon: bx-decon non charge ET simpledrm parti"
cas F dmafail "$L"
verifie "F drm_dma_helper refusé : bx-decon non tenté" "simpledrm (drm_dma_helper non charge)" "backlight.ko drm_dma_helper.ko "
cas G ok "$L" "bx_decon 1 - Live
"
# déjà chargé : la carte n'existe pas dans ce faux système (simpledrm seul)
verifie "G bx-decon déjà chargé : aucun insmod" "simpledrm (bx-decon sans carte, card0 reste)" ""
cas H ok "$L" "drm_dma_helper 1 - Live
"
verifie "H drm_dma_helper déjà chargé : backlight et bx-decon" "bx-decon card1" "backlight.ko bx-decon.ko "
cas I ok "$L" "" bx-decon.ko
verifie "I bx-decon.ko absent" "simpledrm (bx-decon non charge, card0 reste)" "backlight.ko drm_dma_helper.ko " "bx-decon.ko absent"
cas J garde "$L"
verifie "J simpledrm encore présent" "bx-decon card1 (simpledrm encore card0)" "backlight.ko drm_dma_helper.ko bx-decon.ko " "<4>"
cas K sanscarte "$L"
verifie "K chargé sans carte, simpledrm parti" "aucune (bx-decon sans carte, simpledrm parti)" "backlight.ko drm_dma_helper.ko bx-decon.ko " "<2>"
# 2026-12-04 (docs/etudes/etude-luminosite.md) : la classe backlight avant bx-decon
cas L2 blfail "$L"
verifie "L backlight refusé : ni drm_dma_helper ni bx-decon tentés" "simpledrm (backlight non charge)" "backlight.ko " "<3>zboot| zdecon: insmod backlight.ko a echoue"
cas M ok "$L" "backlight 1 - Live
"
verifie "M backlight déjà chargé : drm_dma_helper et bx-decon" "bx-decon card1" "drm_dma_helper.ko bx-decon.ko "
cas N ok "$L" "" backlight.ko
verifie "N backlight.ko absent : bx-decon non tenté" "simpledrm (backlight non charge)" "" "backlight.ko absent"

# usage
dash "$SRC" > /dev/null 2>&1; [ $? = 2 ] && ok "sans argument : code 2" || ko "sans argument : code attendu 2"
dash "$SRC" charger > /dev/null 2>&1; [ $? = 2 ] && ok "argument inconnu : code 2" || ko "argument inconnu : code attendu 2"

echo "---"
[ "$nko" = 0 ] && echo "TOUT OK ($nok contrôles)" || echo "$nko KO, $nok OK"
[ "$nko" = 0 ]
