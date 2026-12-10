#!/bin/bash
# Essai à vide de kernel/beyond1lte/modem/modem.sh (séance matérielle de la
# 0.5, docs/seances/seance-materiel-05.md de materiel-05 ; docs/etudes/etude-modem.md 15.8),
# dans WSL, sans root, en quelques secondes : faux devmem, faux
# zmodem-b1lte, faux systemctl, modinfo, dmesg et id ; MODEM_ESSAI=1 (rien
# n'est fait, chaque action est écrite).
#
#   scripts/test-modem-seance-b1lte.sh [SHELL]     (dash par défaut)
#
#   a  lire, gpg1 = 0xa : CONFORME, ~/modem-lire.txt ; seul « parts » est
#      demandé à zmodem-b1lte ; AUCUNE action (rien d'écrit)
#   b  lire, gpg1 = 0x9, puis CON != 0 : CONFORME avec une remarque
#      (R3 non proposé, x13alx décide)
#   c  lire, CP_STATUS bit 0 à 1 : ARRET
#   d  suspend.target pas masqué : ARRET avant M3
#   e  sim : CONFORME, ~/modem-sim.txt ; load et root, zprops ; ni
#      modem.hw, ni RIL, ni cbd, ni zcell, ni zsms
#   f  reel : révision mal écrite (0xAA, 0x1, aa, rien) : ARRET ; « non » à la
#      question : ARRET, rien d'écrit ; « oui » : modem.hw = sys_rev=0xaa,
#      puis load, root, zprops, rild-lite, cbd, zcell, zsms, dans cet ordre
#   g  empreintes (SUMS) différentes : ARRET, rien de lancé
#   h  chaque fichier : avant-dernière ligne « == resultat : CONFORME|ARRET »,
#      dernière « FIN » ; une suite de 15 chiffres et une adresse MAC du faux
#      /sys y sont masquées
#   i  modem.sh ne nomme ni partition de démarrage, ni dd, ni of=/dev
#   j  sans argument : usage, code 2, aucun fichier
#   k  hors essai, les VRAIES fonctions zm et fond de modem.sh : zmodem-b1lte
#      part vraiment en arriere-plan (props, ril, up), memes variables que
#      par zm ; un programme ordinaire aussi
set -u
SH=${1:-dash}
cd "$(dirname "$0")/.."
SRC=$PWD
MS=$SRC/kernel/beyond1lte/modem/modem.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-mseance.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
FAIL=0 NOK=0 NKO=0
ok() { NOK=$((NOK + 1)); echo "  ok  $*"; }
ko() { NKO=$((NKO + 1)); echo "  KO  $*"; FAIL=1; }

# --- faux outils ---
mkdir -p "$T/bin"
cat > "$T/bin/devmem" <<'EOF'
#!/bin/sh
[ $# = 2 ] || { echo "devmem : $# arguments" >&2; exit 1; }
case "$1" in
0x15863004) echo "${FAUX_ST:-0x00000000}" ;;
0x15863024) echo 0x00000000 ;;
0x104300a0) echo "${FAUX_CON:-0x00000000}" ;;
0x104300a4) echo "${FAUX_DAT:-0x00000014}" ;;
0x104300a8) echo 0x00000000 ;;
*) echo "devmem inattendu : $1" >&2; exit 1 ;;
esac
EOF
cat > "$T/bin/systemctl" <<'EOF'
#!/bin/sh
echo "${FAUX_SUSPEND:-masked}"
EOF
printf '#!/bin/sh\nuname -r\n' > "$T/bin/modinfo"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/dmesg"
printf '#!/bin/sh\necho 0\n' > "$T/bin/id"
chmod 755 "$T"/bin/*

prepare() {	# prepare CAS : $T/<cas>/{essai,sys,var,home,run}
	C=$T/$1; mkdir -p "$C/essai" "$C/sys/class/power_supply/battery" "$C/var" "$C/home" "$C/run"
	cp "$MS" "$C/essai/modem.sh"
	cat > "$C/essai/zmodem-b1lte" <<'EOF'
#!/bin/sh
echo "zm $* ETC=$ZMODEM_ETC MODDIR=$ZMODEM_MODDIR ZPROPS=$ZMODEM_ZPROPS ESSAI=$ZMODEM_ESSAI" >> "$FAUX_LOG"
[ "$1" = parts ] && printf '%s\n' "radio /dev/sdx 1 lecture_seule=oui" "efs /dev/sdy 1 lecture_seule=oui"
exit 0
EOF
	for f in zrn-modem-b1lte.ko zrn_drb.ko rild-lite rild-lite-0006 libzselinux.so zprops zcell.py zsend.py zsms.py zreseau.py; do echo "faux $f" > "$C/essai/$f"; done
	cp "$SRC/kernel/beyond1lte/modem/boot-b1lte.prop" "$C/essai/"
	(cd "$C/essai" && sha256sum modem.sh zmodem-b1lte zrn-modem-b1lte.ko zrn_drb.ko rild-lite rild-lite-0006 libzselinux.so zreseau.py zprops zcell.py zsend.py zsms.py boot-b1lte.prop > SUMS)
	echo "123456789012345 aa:bb:cc:dd:ee:ff" > "$C/sys/class/power_supply/battery/capacity"
}
lance() {	# lance CAS ARGS... : code dans $CODE (stdin fermé : jamais de /dev/tty attendu)
	C=$T/$1; shift
	CODE=0
	rm -f "$C/zm.log" "$C/run/essai/essai.log"
	env PATH="$T/bin:$PATH" MODEM_ESSAI=1 MODEM_SYS="$C/sys" MODEM_DEVMEM="$T/bin/devmem" \
		MODEM_VAR="$C/var" MODEM_ETC="$C/run/ztos-modem" MODEM_RUN="$C/run/essai" MODEM_HOME="$C/home" \
		FAUX_LOG="$C/zm.log" timeout 20 "$SH" "$C/essai/modem.sh" "$@" > "$C/out" 2>&1 < /dev/null || CODE=$?
	mkdir -p "$C/run/essai"; touch "$C/zm.log" "$C/run/essai/essai.log"
}
NF=0 BADF=0
fichier() {	# fichier CAS NOM RESULTAT : forme du fichier ; son chemin dans $F
	F=$T/$1/home/modem-$2.txt
	NF=$((NF + 1))
	[ "$(tail -n 1 "$F" 2>/dev/null)" = FIN ] && [ "$(tail -n 2 "$F" | head -n 1)" = "== resultat : $3" ] ||
		{ BADF=$((BADF + 1)); echo "    forme de $F ($3 attendu) : $(tail -n 2 "$F" 2>/dev/null | tr '\n' '|')"; }
}

# a
prepare a; lance a lire; fichier a lire CONFORME
if [ $CODE = 0 ] && grep -q '(gpg1-2..5) : 0xa$' "$F" && grep -q 'B3 0xa : comme la regle supposee' "$F" && grep -q 'R3 : apres sim et un redemarrage, reel 0xaa ; puis reel 0xae' "$F" &&
	[ "$(cut -d' ' -f1,2 "$T/a/zm.log" | tr '\n' ' ')" = "zm parts " ] && [ ! -s "$T/a/run/essai/essai.log" ] &&
	grep -q "^zm parts ETC=$T/a/run/ztos-modem MODDIR=$T/a/essai ZPROPS=$T/a/essai/zprops ESSAI=1\$" "$T/a/zm.log"; then
	ok "a lire : CONFORME, 0xa, seulement « parts », aucune action"
else ko "a lire (code $CODE) : $(grep ARRET "$F" | head -n 1)"; fi

# b
b=0
prepare b; FAUX_DAT=0x00000024 lance b lire; fichier b lire CONFORME
[ $CODE = 0 ] && grep -q '(gpg1-2..5) : 0x9$' "$F" && grep -q 'remarque : 0x9 et non 0xa' "$F" && grep -q 'R3 non propose' "$F" && ! grep -q 'reel 0xaa' "$F" || b=1
FAUX_CON=0x00001100 lance b lire; fichier b lire CONFORME
[ $CODE = 0 ] && grep -q 'remarque : gpg1-2..5 pas toutes en entree' "$F" || b=1
[ $b = 0 ] && ok "b lire : 0x9 ou CON != 0 notes en remarque, CONFORME, rien decide" || ko "b"

# c
prepare c; FAUX_ST=0x00000001 lance c lire; fichier c lire ARRET
[ $CODE = 1 ] && grep -q 'ARRET B2 CP_STATUS bit 0 a 1' "$F" && ok "c CP deja allume : ARRET" || ko "c (code $CODE)"

# d
prepare d; FAUX_SUSPEND=enabled lance d lire; fichier d lire ARRET
[ $CODE = 1 ] && grep -q 'ARRET suspend.target' "$F" && [ ! -s "$T/d/zm.log" ] &&
	ok "d suspend.target non masque : ARRET avant M3" || ko "d (code $CODE)"

# e
prepare e; lance e sim; fichier e sim CONFORME
E=$T/e/run/essai/essai.log
o2=$(cut -d' ' -f1,2 "$T/e/zm.log" | tr '\n' ' ')
if [ $CODE = 0 ] && [ "$o2" = "zm load zm root " ] && grep -q '(fond zprops) zm props' "$E" &&
	! grep -q 'sys_rev' "$E" && ! grep -q 'fond \(ril\|cbd\|zcell\|zsms\)' "$E" && grep -q 'modem.on' "$E"; then
	ok "e sim : CONFORME, load et root, zprops ; ni sys_rev, ni RIL, cbd, zcell, zsms"
else ko "e sim (code $CODE) : « $o2 » $(grep ARRET "$F" | head -n 1)"; fi

# f
fr=0
prepare f
for r in 0xAA 0x1 aa ''; do
	MODEM_OUI=oui lance f reel $r; fichier f reel ARRET
	[ $CODE = 1 ] && grep -q 'ARRET revision' "$F" && [ ! -s "$T/f/zm.log" ] || { fr=1; echo "    f « $r » : code $CODE"; }
done
MODEM_OUI=non lance f reel 0xaa; fichier f reel ARRET
[ $CODE = 1 ] && grep -q "ARRET pas d'accord" "$F" && [ ! -s "$T/f/zm.log" ] && [ ! -s "$T/f/run/essai/essai.log" ] ||
	{ fr=1; echo "    f non : code $CODE"; }
grep -q -- "-- diagnostic" "$F" && { fr=1; echo "    f non : diagnostic alors que rien n'est ecrit"; }
mkdir -p "$T/f/run/essai"; echo "CANNOT LINK EXECUTABLE 356938035643809" > "$T/f/run/essai/cbd.log"
MODEM_OUI=oui MODEM_OUI2=non lance f reel 0xaa; fichier f reel ARRET
grep -q -- "-- diagnostic" "$F" && grep -qx "CANNOT LINK EXECUTABLE \[masque\]" "$F" && grep -q "^- ril.log : absent" "$F" ||
	{ fr=1; echo "    f diagnostic absent ou non masque"; }
# les libelles du pilote (modem_io_device.c l.555, modem_ctrl_s5000ap.c l.100)
printf '%s\n' '[1.0] mif: f: s5000ap->state changed (OFFLINE -> BOOTING)' '[2.0] mif: g: new_state = OFFLINE' > "$T/f/n1"
( noyau() { cat "$T/f/n"; }; eval "$(grep -E '^(etats|en_ligne)\(\)' "$MS")"
  cp "$T/f/n1" "$T/f/n"; [ "$(etats)" = "BOOTING OFFLINE " ] && ! en_ligne || exit 1
  echo '[3.0] mif: f: s5000ap->state changed (BOOTING -> ONLINE)' >> "$T/f/n"; en_ligne ) ||
	{ fr=1; echo "    f libelles d'etat du pilote"; }
[ $CODE = 1 ] && grep -q "ARRET pas d'accord.*CP n'est pas demarre" "$F" && ! grep -q 'fond cbd' "$T/f/run/essai/essai.log" ||
	{ fr=1; echo "    f oui puis non : code $CODE"; }
prepare f
MODEM_OUI=oui lance f reel 0xaa; fichier f reel CONFORME
E=$T/f/run/essai/essai.log
o1=$(grep -o -E "sys_rev=0xaa|\(fond (zprops|ril|cbd|zcell|zsms)\)" "$E" | tr '\n' ' ')
o2=$(cut -d' ' -f1,2 "$T/f/zm.log" | tr '\n' ' ')
grep -q 'essai: install -D -m 0755 .*/essai/rild-lite .*/data/zril/rild-lite' "$E" && [ "$(grep -n 'install -D -m 0755\|(fond ril)' "$E" | head -n 1 | grep -c install)" = 1 ] ||
	{ fr=1; echo "    f reel : rild-lite du dossier pas pose avant la RIL"; }
[ $CODE = 0 ] && [ "$o1" = "sys_rev=0xaa (fond zprops) (fond ril) (fond cbd) (fond zcell) (fond zsms) " ] &&
	[ "$o2" = "zm load zm root " ] && grep -q 'ok  module charge (sim=0, sys_rev=0xaa)' "$F" ||
	{ fr=1; echo "    f oui : code $CODE, « $o1 » / « $o2 »"; }
grep -q 'noyau sans binder : voie V1' "$F" && ! grep -q 'fond sm' "$E" || { fr=1; echo "    f sans binder : pas la voie V1"; }
# voie V2 : noyau avec binder (MODEM_BINDER=1 le simule) : binderfs, puis
# servicemanager et vndservicemanager AVANT la RIL
prepare f
MODEM_BINDER=1 MODEM_OUI=oui lance f reel 0xaa; fichier f reel CONFORME
o3=$(grep -o -E "\(fond (zprops|sm|smv|vsm|ril|cbd)\)" "$E" | tr '\n' ' ')
[ $CODE = 0 ] && [ "$o3" = "(fond zprops) (fond sm) (fond smv) (fond vsm) (fond ril) (fond cbd) " ] && grep -q '^zm binder' "$T/f/zm.log" &&
	grep -q '^zm svc' "$T/f/zm.log" && grep -q '^zm prop servicemanager.ready true' "$T/f/zm.log" &&
	grep -q 'essai: install -m 0644 .*/essai/libzselinux.so .*/data/zril/libzselinux.so' "$E" && grep -q 'vndservicemanager du vendor sur /dev/binder (repli, voie V2)' "$F" ||
	{ fr=1; echo "    f binder : code $CODE, « $o3 »"; }
[ $fr = 0 ] && ok "f reel : revision mal ecrite ou « non » : ARRET sans rien ; « oui » : sys_rev=0xaa puis load, root, zprops, rild-lite, cbd, zcell, zsms" ||
	ko "f reel"

# g
prepare g; echo autre > "$T/g/essai/zcell.py"; lance g lire; fichier g lire ARRET
[ $CODE = 1 ] && grep -q 'ARRET empreintes (SUMS) differentes' "$F" && [ ! -s "$T/g/zm.log" ] &&
	ok "g empreinte differente : ARRET, rien de lance" || ko "g (code $CODE)"

# h
m=0
for x in "$T"/*/home/modem-*.txt; do grep -qE '[0-9]{9,}|([0-9a-f]{2}:){5}' "$x" && m=1; done
grep -q 'batterie : \[masque\] \[masque\] %' "$T/a/home/modem-lire.txt" || m=1
[ $BADF = 0 ] && [ $m = 0 ] && ok "h $NF fichiers : « == resultat : ... » puis FIN ; 15 chiffres et adresse MAC masques" ||
	ko "h forme $BADF/$NF, masque $m"

# i
if grep -nE 'sboot|bootloader|up_param|by-name/(boot|cm|param)|[^_a-z]dd |of=/dev' "$MS" | grep -v '^[0-9]*:#' | grep -q .; then
	ko "i modem.sh nomme une partition de demarrage ou un dd"
else ok "i ni partition de demarrage, ni dd, ni of=/dev dans modem.sh"; fi

# j
prepare j; lance j
[ $CODE = 2 ] && [ -z "$(ls "$T/j/home")" ] && ok "j sans argument : usage, code 2, aucun fichier" || ko "j (code $CODE)"

# k
prepare k; C=$T/k
{ sed -n '/^fond() {/,/^}/p;/^zm() {/,/^}/p' "$MS"
echo 'for a in props ril up; do fond $a zm $a; done; fond py echo ordinaire; wait'; } > "$C/k.sh"
FAUX_LOG=$C/zm.log env D="$C/essai" ESSAI=0 SYS="$C/sys" V="$C/var" ETC="$C/etc" J="$C/run" timeout 20 "$SH" "$C/k.sh"
sort "$C/zm.log" > "$C/vu" 2>/dev/null
for a in props ril up; do echo "zm $a ETC=$C/etc MODDIR=$C/essai ZPROPS=$C/essai/zprops ESSAI=0"; done > "$C/attendu"
cmp -s "$C/vu" "$C/attendu" && grep -qx ordinaire "$C/run/py.log" &&
	ok "k hors essai : props, ril, up partent vraiment en arriere-plan" || ko "k : $(cat "$C"/run/*.log)"

[ $FAIL = 0 ] && echo "TEST_MODEM_SEANCE_B1LTE_OK ($SH)" || echo "TEST_MODEM_SEANCE_B1LTE_KO ($SH)"
echo "== $NOK OK, $NKO KO (test-modem-seance-b1lte, $SH)"
[ $FAIL = 0 ]
