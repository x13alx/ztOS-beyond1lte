#!/bin/bash
# test-reference-052.sh : essai à vide du paquet du relevé de référence
# (scripts/telephone/reference-052), dans WSL, contre de faux fichiers.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/test-reference-052.sh PAQUET
#
# PAQUET : le dossier « paquet » fait par construire.sh (Git Bash). Lancé sous
# « unshare -r » (root dans un espace de noms, sans droit réel) : rien ne
# touche le PC. Environ 1 min (phases réduites à 4 échantillons de 1 s).
# Le même paquet passe deux fois : comme sur la 0.5.1 (jauge lue par
# zbatt-pub en I2C) et comme sur la 0.5.2 (jauge tenue par le noyau).
set -u
PAQ=$(cd "${1:?usage : test-reference-052.sh PAQUET}" && pwd)
REPO=$(cd "$(dirname "$0")/.." && pwd)
ZMESURE=$REPO/devices/samsung-beyond1lte/overlay/usr/local/sbin/zmesure-b1lte
if [ "$(id -u)" != 0 ]; then exec unshare -r bash "$0" "$@"; fi
T=$(mktemp -d /tmp/test-reference-052.XXXXXX)
TICK=
# GARDER=DOSSIER : copie de la sortie du passage 052 (avant le cas « écran
# jamais éteint »), pour la lire
trap '[ -n "$TICK" ] && kill "$TICK" 2>/dev/null; rm -rf "${T:?}"' EXIT
ok=0 ko=0
OK() { ok=$((ok + 1)); echo "OK  $*"; }
KO() { ko=$((ko + 1)); echo "KO  $*"; }
verifie() { local m=$1; shift; if "$@" >/dev/null 2>&1; then OK "$m"; else KO "$m"; fi; }
refuse() { local m=$1; shift; if "$@" >/dev/null 2>&1; then KO "$m (accepté)"; else OK "$m"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu « $2 », obtenu « $3 »"; fi; }
entre() { if awk -v v="$2" -v a="$3" -v b="$4" 'BEGIN { exit !(v + 0 >= a && v + 0 <= b) }'; then OK "$1 ($2)"; else KO "$1 : $2 hors de [$3, $4]"; fi; }

# --- faux programmes : chaque appel est noté ---
F=$T/faux; mkdir -p "$F"
cat > "$F/devmem" <<'EOF'
#!/bin/sh
echo "$*" >> "$JOURNAL_FAUX"
[ $# -eq 2 ] && [ "$2" = 32 ] || { echo "ECRITURE $*" >> "$JOURNAL_FAUX"; exit 1; }
echo 0x00000000
EOF
cat > "$F/systemctl" <<'EOF'
#!/bin/sh
case "$*" in
*is-system-running*) echo running ;;
*--failed*) ;;
*is-active*) echo inactive ;;
show*) echo "ActiveEnterTimestampMonotonic=150000000" ;;
esac
exit 0
EOF
cat > "$F/systemd-analyze" <<'EOF'
#!/bin/sh
case "$*" in
"") echo "Startup finished in 14.512s (kernel) + 2min 30.912s (userspace) = 2min 45.424s" ;;
blame*) echo "2min 0.701s zrepos-b1lte-ok.service" ;;
critical-chain*) echo "graphical.target @2min 30.9s" ;;
esac
EOF
cat > "$F/journalctl" <<'EOF'
#!/bin/sh
case "$*" in
*-k*) printf '[    1.000000] zboot| debut\n[   14.000000] zboot| fin\nMemory: 7464912K/7864320K available (18432K kernel code, 2048K rwdata, 8192K rodata, 4096K init, 1024K bss, 399408K reserved, 0K cma-reserved)\n' ;;
*_PID=1*) echo "[  165.424000] systemd[1]: Startup finished in 14.512s (kernel) + 2min 30.912s (userspace) = 2min 45.424s." ;;
esac
EOF
cat > "$F/findmnt" <<'EOF'
#!/bin/sh
echo "/dev/sda25 erofs ro"
EOF
cp "$ZMESURE" "$F/zmesure-b1lte"
chmod 755 "$F"/*
export JOURNAL_FAUX=$T/appels.log
: > "$JOURNAL_FAUX"

# --- faux /sys, /run, /proc ---
monde() {	# monde 051|052 : un faux téléphone neuf
	rm -rf "${T:?}/sys" "${T:?}/run" "${T:?}/zbatt" "${T:?}/proc"
	mkdir -p "$T/sys/class/drm/card1-DSI-1" "$T/sys/class/backlight/panneau" "$T/run" "$T/zbatt" \
		"$T/sys/fs/cgroup/system.slice/greetd.service" "$T/sys/fs/cgroup/system.slice/zbatt-pub.service" \
		"$T/proc/device-tree/reserved-memory/abox" "$T/proc/device-tree/reserved-memory/cma"
	echo 0 > "$T/sys/class/backlight/panneau/bl_power"
	echo 128 > "$T/sys/class/backlight/panneau/brightness"; echo 128 > "$T/sys/class/backlight/panneau/actual_brightness"
	echo 255 > "$T/sys/class/backlight/panneau/max_brightness"
	echo 524288000 > "$T/sys/fs/cgroup/system.slice/greetd.service/memory.current"
	echo 1048576 > "$T/sys/fs/cgroup/system.slice/zbatt-pub.service/memory.current"
	echo 600000000 > "$T/sys/fs/cgroup/system.slice/memory.current"
	[ "$1" = 052 ] && mkdir -p "$T/sys/class/power_supply/max170xx_battery"
	printf '\0\0\0\2' > "$T/proc/device-tree/reserved-memory/#address-cells"
	printf '\0\0\0\2' > "$T/proc/device-tree/reserved-memory/#size-cells"
	# abox : reg = <0 0x90000000  0 0x400000> (4 Mio) ; cma : size = <0 0x1000000> (16 Mio)
	printf '\0\0\0\0\x90\0\0\0\0\0\0\0\0\x40\0\0' > "$T/proc/device-tree/reserved-memory/abox/reg"
	printf '\0\0\0\0\x01\0\0\0' > "$T/proc/device-tree/reserved-memory/cma/size"
	printf 'MemTotal: 7464912 kB\nMemAvailable: 6000000 kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n' > "$T/proc/meminfo"
	printf '80000000-8fffffff : System RAM\n90000000-903fffff : reserved\n' > "$T/proc/iomem"
	printf 'console=ttySAC0 androidboot.serialno=FAUXNUMERO1234 zboot.gpu=on zboot.chg=reel\n' > "$T/proc/cmdline"
	echo 0 > "$T/zbatt/online"; echo 80 > "$T/zbatt/capacity"; echo Discharging > "$T/zbatt/status"
	echo -450000 > "$T/zbatt/current_now"; echo 3900000 > "$T/zbatt/voltage_now"
	allume
	ecrit_stat 0
}
allume() { echo enabled > "$T/sys/class/drm/card1-DSI-1/enabled"; echo On > "$T/sys/class/drm/card1-DSI-1/dpms"; printf 'mode=standard\nscreen=on\n' > "$T/run/zenergie-b1lte"; }
eteint() { echo disabled > "$T/sys/class/drm/card1-DSI-1/enabled"; echo Off > "$T/sys/class/drm/card1-DSI-1/dpms"; printf 'mode=standard\nscreen=off\n' > "$T/run/zenergie-b1lte"; }
# compteurs du faux noyau, tick k (0,1 s chacun) : 20 % d'occupation,
# 50 processus/s, 500 changements de contexte/s, 300 interruptions/s
ecrit_stat() {
	local k=$1
	printf 'cpu  %d 0 0 %d 0 0 0 0 0 0\ncpu0 0 0 0 0\nintr %d 1 2\nctxt %d\nbtime 1\nprocesses %d\nprocs_running 1\n' \
		$((1000 + 2 * k)) $((5000 + 8 * k)) $((90000 + 30 * k)) $((50000 + 50 * k)) $((40000 + 5 * k)) > "$T/proc/stat.n"
	mv -f "$T/proc/stat.n" "$T/proc/stat"
	printf '%d.%02d 0.00\n' $((100 + k / 10)) $((k % 10 * 10)) > "$T/proc/uptime.n"
	mv -f "$T/proc/uptime.n" "$T/proc/uptime"
	printf '           CPU0       CPU1\n 10:       %d       %d     GICv3  27 Level     arch_timer\n 70:          4          0  gpa2   4 Edge      Power\n' \
		$((1000 + 20 * k)) $((2000 + 10 * k)) > "$T/proc/interrupts.n"
	mv -f "$T/proc/interrupts.n" "$T/proc/interrupts"
}
horloge() { ( k=0; while :; do sleep 0.1; k=$((k + 1)); ecrit_stat $k; done ) & TICK=$!; }
arrete_horloge() { [ -n "$TICK" ] && kill "$TICK" 2>/dev/null; wait "$TICK" 2>/dev/null; TICK=; }

export SEANCE_CHEMIN=$F:/usr/sbin:/usr/bin:/sbin:/bin SEANCE_ZBATT=$T/zbatt SEANCE_SYS=$T/sys SEANCE_RUN=$T/run SEANCE_PROC=$T/proc
export SUDO_USER=root SUDO_UID=0 SUDO_GID=0
export PATH=$SEANCE_CHEMIN

# --- 1. syntaxe et contenu ---
for f in "$PAQ"/*.sh; do verifie "bash -n ${f#$PAQ/}" bash -n "$f"; done
for f in "$PAQ"/garde/*; do verifie "sh -n ${f#$PAQ/}" sh -n "$f"; done
verifie "VERSION-PAQUET présent" test -s "$PAQ/VERSION-PAQUET"
egal "garde : 14 fichiers (devmem, refus, 13 refus)" 15 "$(ls "$PAQ/garde" | wc -l)"
verifie "aucun « /dev/block/sd » en dur (règle 12)" sh -c "! grep -rq '/dev/block/sd' '$PAQ'"
verifie "jamais i2cset, i2ctransfer ni écriture dans /sys ou /proc dans les scripts" \
	sh -c "! grep -nE '(^|[^a-z/])(i2cset|i2ctransfer|i2cget) |> *\"?\\\$(SYSF|PROCF)|> */(sys|proc)/' '$PAQ'/*.sh"

# --- 2. la garde devmem seule ---
G=$PAQ/garde
export VRAI_DEVMEM=$F/devmem
for a in 0x10090000 0x10090084 0x100a0010 0x10022048 0x1002204c 0x15862104 0x1a240140; do
	verifie "devmem : lecture $a (zmesure-b1lte)" "$G/devmem" $a 32
done
for a in 0x15850020 0x10840000 0x13100000 0x15c30930 0x10000000; do
	refuse "devmem : $a (hors des blocs de zmesure)" "$G/devmem" $a 32
done
refuse "devmem : écriture (3 arguments)" "$G/devmem" 0x10090000 32 0x0
refuse "devmem : largeur 8" "$G/devmem" 0x10090000 8
refuse "devmem : caractères" "$G/devmem" '0x1;rm' 32
for n in i2ctransfer i2cset i2cget modprobe insmod rmmod mount umount losetup blockdev dd btattach btmgmt; do
	refuse "refus : $n" "$G/$n" -y 1 2 3
done
egal "devmem : aucune écriture parvenue au faux" 0 "$(grep -c ECRITURE "$JOURNAL_FAUX")"
unset VRAI_DEVMEM

passage() {	# passage 051|052 : les trois étapes sur un faux téléphone
	local v=$1 H=$T/home-$1 R out rc
	R=$H/reference-052
	mkdir -p "$H"; cp -r "$PAQ" "$R"
	monde "$v"
	: > "$JOURNAL_FAUX"
	local avant; avant=$(cd "$T" && find sys run zbatt -type f -exec sha256sum {} + | sort | sha256sum)
	echo "--- passage $v : étape 1 (câble branché)"
	echo 1 > "$T/zbatt/online"
	out=$(bash "$R/etape1-cable.sh" 2>&1); rc=$?
	egal "$v étape 1 : code 0" 0 "$rc"
	verifie "$v étape 1 : FIN DE L'ÉTAPE 1" grep -q "FIN DE L'ÉTAPE 1" <<< "$out"
	verifie "$v 1a : Startup finished" grep -q 'Startup finished in 14.512s' "$R/sortie/1a-demarrage.txt"
	verifie "$v 1a : blame (zrepos-b1lte-ok)" grep -q 'zrepos-b1lte-ok' "$R/sortie/1a-demarrage.txt"
	verifie "$v 1b : ligne Memory: du noyau" grep -q '^Memory: 7464912K' "$R/sortie/1b-memoire.txt"
	verifie "$v 1b : zones réservées, total 20 Mio" grep -q '^20971520 TOTAL (20 Mio' "$R/sortie/1b-memoire.txt"
	verifie "$v 1b : abox 4 Mio, cma 16 Mio dyn" sh -c "grep -q '^4194304 abox\$' '$R/sortie/1b-memoire.txt' && grep -q '^16777216 cma dyn\$' '$R/sortie/1b-memoire.txt'"
	verifie "$v 1b : mémoire par service (greetd 512000 Kio)" grep -q '^512000 system.slice/greetd.service$' "$R/sortie/1b-memoire.txt"
	verifie "$v 1.0 : luminosité notée" grep -q '^luminosite : panneau 128/255 (actual 128)' "$R/sortie/1.0-contexte.txt"
	verifie "$v 1.0 : zboot.* gardés" grep -q 'zboot.gpu=on zboot.chg=reel' "$R/sortie/1.0-contexte.txt"
	refuse "$v 1.0 : aucun numéro de série (ligne de commande non recopiée)" grep -rq FAUXNUMERO "$R/sortie"
	if [ "$v" = 052 ]; then
		verifie "$v 1.0 : jauge tenue par le noyau" grep -q 'jauge : tenue par le noyau' "$R/sortie/1.0-contexte.txt"
	else
		verifie "$v 1.0 : jauge lue par zbatt-pub" grep -q 'jauge : lue par zbatt-pub' "$R/sortie/1.0-contexte.txt"
	fi

	echo "--- passage $v : étape 2, refus"
	out=$(SEANCE_POSE=0 SEANCE_PAS=1 SEANCE_N=2 bash "$R/mesure.sh" 2>&1); rc=$?
	egal "$v mesure, câble branché : refus (code 1)" 1 "$rc"
	verifie "$v mesure, câble branché : message" grep -q 'ARRÊT : le chargeur voit encore une entrée' <<< "$out"
	echo 0 > "$T/zbatt/online"; eteint
	out=$(SEANCE_POSE=0 SEANCE_PAS=1 SEANCE_N=2 bash "$R/mesure.sh" 2>&1); rc=$?
	egal "$v mesure, écran éteint au départ : refus (code 1)" 1 "$rc"
	verifie "$v mesure, écran éteint au départ : message" grep -q "ARRÊT : l'écran n'est pas vu allumé" <<< "$out"
	allume

	echo "--- passage $v : étape 2, déroulé complet (faux noyau qui avance)"
	horloge
	# l'utilisateur : éteint l'écran quand on le lui demande
	( for i in $(seq 200); do grep -q "ÉTEINS L'ÉCRAN MAINTENANT" "$R/sortie/2-mesure.txt" 2>/dev/null && { sleep 1; eteint; exit 0; }; sleep 0.1; done ) &
	local u=$!
	out=$(SEANCE_POSE=0 SEANCE_PAS=1 SEANCE_N=4 SEANCE_ATTENTE_ECRAN=20 bash "$R/mesure.sh" 2>&1); rc=$?
	wait "$u" 2>/dev/null
	arrete_horloge
	egal "$v mesure : code 0" 0 "$rc"
	verifie "$v mesure : TERMINÉ" grep -q '^== TERMINÉ' "$R/sortie/2-mesure.txt"
	verifie "$v mesure : heure d'extinction annoncée" grep -qE "^>>> À [0-9]{2}:[0-9]{2} : ÉTEINS L'ÉCRAN" "$R/sortie/2-mesure.txt"
	egal "$v résumé : deux phases" "A-ecran-allume B-ecran-eteint" "$(cut -d' ' -f1 "$R/sortie/resume.txt" | paste -sd' ')"
	local a b
	a=$(grep '^A-' "$R/sortie/resume.txt") b=$(grep '^B-' "$R/sortie/resume.txt")
	verifie "$v A : écran allumé 4/4" grep -q ' ecran=4/4 ' <<< "$a"
	verifie "$v B : écran éteint 4/4" grep -q ' ecran=4/4 ' <<< "$b"
	entre "$v A : processeur ≈ 20 %" "$(sed -E 's/.* cpu=([0-9.]+)%.*/\1/' <<< "$a")" 18 22
	entre "$v B : processeur ≈ 20 %" "$(sed -E 's/.* cpu=([0-9.]+)%.*/\1/' <<< "$b")" 18 22
	entre "$v A : créations ≈ 50/s (moins celles du script)" "$(sed -E 's/.* procs_s=([0-9.]+) .*/\1/' <<< "$a")" 35 51
	entre "$v A : ctxt ≈ 500/s" "$(sed -E 's/.* ctxt_s=([0-9]+) .*/\1/' <<< "$a")" 480 520
	entre "$v A : interruptions ≈ 300/s" "$(sed -E 's/.* intr_s=([0-9]+) .*/\1/' <<< "$a")" 285 315
	verifie "$v A : courant -450 mA, niveau 80->80" grep -q ' courant_ma=-450 niveau=80->80 ' <<< "$a"
	verifie "$v A : luminosité notée en tête de phase" grep -q 'luminosité : panneau 128/255' "$R/sortie/A-ecran-allume.txt"
	refuse "$v A : aucun « No such file » de zmesure-b1lte" grep -q 'No such file' "$R/sortie/A-ecran-allume.txt"
	verifie "$v A : températures de zmesure-b1lte lues" grep -q '^     debut : little=' "$R/sortie/A-ecran-allume.txt"
	verifie "$v A : créations du script comptées à part" grep -qE 'dont [0-9]+ par ce script' "$R/sortie/A-ecran-allume.txt"
	verifie "$v A : interruptions de la fenêtre listées (arch_timer, gpa2 sans écart absent)" \
		sh -c "grep -qE '^     [0-9]+ 10: GICv3 27 Level arch_timer\$' '$R/sortie/A-ecran-allume.txt' && ! grep -q 'gpa2' '$R/sortie/A-ecran-allume.txt'"
	verifie "$v A : zmesure-b1lte écrit dans le dossier du relevé" test -s "$R/sortie/zmesure-A-ecran-allume/mesures.csv"
	verifie "$v C : mémoire au repos" grep -q '^MemTotal' "$R/sortie/2c-memoire-repos.txt"
	refuse "$v mesure : aucun REFUS de garde" grep -rq REFUS "$R/sortie"

	echo "--- passage $v : étape 3"
	echo 1 > "$T/zbatt/online"
	out=$(bash "$R/etape3-fin.sh" 2>&1); rc=$?
	egal "$v étape 3 : code 0" 0 "$rc"
	local s64 sdec
	s64=$(sed -n 's/^sha256 \([0-9a-f]*\) .*/\1/p' <<< "$out")
	sdec=$(sed -n '/^=== DEBUT ARCHIVE$/,/^=== FIN ARCHIVE$/p' <<< "$out" | sed '1d;$d' | base64 -d | sha256sum | cut -d' ' -f1)
	egal "$v étape 3 : base64 décodé = sha256 annoncé" "$s64" "$sdec"
	verifie "$v étape 3 : l'archive contient 2-mesure.txt et resume.txt" sh -c "sed -n '/^=== DEBUT ARCHIVE\$/,/^=== FIN ARCHIVE\$/p' | sed '1d;\$d' | base64 -d | tar -tzf - | grep -q 'sortie/resume.txt'" <<< "$out"
	verifie "$v étape 3 : sorties affichées" grep -q '################ 2-mesure.txt' <<< "$out"
	egal "$v aucune écriture devmem" 0 "$(grep -c ECRITURE "$JOURNAL_FAUX")"
	verifie "$v devmem : seulement les blocs de zmesure" sh -c "! cut -d' ' -f1 '$JOURNAL_FAUX' | grep -vE '^0x(1002|1009|100a|1586|1a24)[0-9a-f]{4}\$' | grep -q ."
	# le faux téléphone remis dans l'état posé par monde : rien d'autre n'a changé
	echo 0 > "$T/zbatt/online"; allume
	egal "$v /sys, /run, /run/zbatt : rien d'écrit par le relevé" "$avant" "$(cd "$T" && find sys run zbatt -type f -exec sha256sum {} + | sort | sha256sum)"
	[ -n "${GARDER:-}" ] && [ "$v" = 052 ] && { mkdir -p "$GARDER" && cp -r "$R/sortie" "$GARDER/"; }
	echo "--- passage $v : écran jamais éteint"
	rm -rf "${R:?}/sortie"; allume; echo 0 > "$T/zbatt/online"
	out=$(SEANCE_POSE=0 SEANCE_PAS=1 SEANCE_N=2 SEANCE_ATTENTE_ECRAN=4 bash "$R/mesure.sh" 2>&1); rc=$?
	egal "$v écran jamais éteint : code 1" 1 "$rc"
	verifie "$v écran jamais éteint : ARRÊT avec les quatre sources" grep -q 'ARRÊT : écran pas vu éteint (ecran=1 ; enabled=enabled dpms=On screen=on bl_power=0)' "$R/sortie/2-mesure.txt"
	verifie "$v écran jamais éteint : phase A gardée" grep -q '^A-ecran-allume ' "$R/sortie/resume.txt"
}
passage 051
passage 052
cmp -s "$T/home-051/reference-052/commun.sh" "$T/home-052/reference-052/commun.sh" && OK "même paquet pour les deux versions" || KO "paquets différents"

echo "== $ok OK, $ko KO (test-reference-052)"
[ "$ko" = 0 ]
