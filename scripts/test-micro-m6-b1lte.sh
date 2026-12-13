#!/bin/bash
# test-micro-m6-b1lte.sh : la séance 5 (micro-m6.sh) à vide, dans WSL, avec
# des doublures (sudo, systemctl, rmmod, zson-b1lte, pw-cli, pw-dump,
# pw-record, journalctl, zacpm-b1lte) : rien ne touche au système.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-10,
# branche micro-052.
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$SRC/scripts/seance-materiel-05/micro-m6.sh
CONF=$SRC/devices/samsung-beyond1lte/overlay-son/etc/pipewire/pipewire.conf.d/53-zrn-micros.conf
OK=0 KO=0
ok() { echo "OK  $*"; OK=$((OK + 1)); }
ko() { echo "KO  $*"; KO=$((KO + 1)); }
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT

doublures() {	# doublures DOSSIER
	local b=$1/bin
	mkdir -p "$b"
	cat > "$b/sudo" <<'EOF'
#!/bin/bash
exec "$@"
EOF
	cat > "$b/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$JOURNAL"
EOF
	cat > "$b/rmmod" <<'EOF'
#!/bin/bash
echo "rmmod $*" >> "$JOURNAL"
[ "$CAS" != rmmodko ] || exit 1
sed -i '/\[snd_zrn_abox_b1lte\]$/d' "$M6_R/proc/kallsyms"
EOF
	# mount --bind : le fichier monté remplace celui de l'image ; « bindko » :
	# le montage est noté mais ne change pas le fichier lu
	cat > "$b/mount" <<'EOF'
#!/bin/bash
echo "mount $*" >> "$JOURNAL"
[ "$1" = --bind ] || exit 1
cp "$3" "$TD/extra.orig"
[ "$CAS" = bindko ] || cp "$2" "$3"
echo "99 24 0:23 /zseance-m6/snd-zrn-abox-b1lte.ko $3 rw,nosuid,nodev - tmpfs tmpfs rw" >> "$M6_R/proc/self/mountinfo"
EOF
	cat > "$b/umount" <<'EOF'
#!/bin/bash
echo "umount $*" >> "$JOURNAL"
cp "$TD/extra.orig" "$1"
sed -i '/snd-zrn-abox-b1lte\.ko/d' "$M6_R/proc/self/mountinfo"
EOF
	# zson charger : modprobe charge le fichier extra/ ; « image » : le module
	# de l'image malgré tout (comme la ligne install ignorée le 2026-12-11),
	# capture comprise, pour que seule la preuve par kallsyms l'arrête
	cat > "$b/zson" <<'EOF'
#!/bin/bash
echo "zson $1 ZS_ETAT=${ZS_ETAT:-}" >> "$JOURNAL"
[ "$1" = charger ] || exit 0
if [ "$CAS" != image ] && [ "$(cat "$XK")" = module ]; then
	printf 'ffffffc0 t cap_open\t[snd_zrn_abox_b1lte]\nffffffc0 t vol_cap_set\t[snd_zrn_abox_b1lte]\n' >> "$M6_R/proc/kallsyms"
	[ "$CAS" = nocap ] || echo "00-01: Microphones : Microphones : capture 1" >> "$M6_R/proc/asound/pcm"
else
	printf 'ffffffc0 t vol_cap_set\t[snd_zrn_abox_b1lte]\n' >> "$M6_R/proc/kallsyms"
	[ "$CAS" != image ] || echo "00-01: Microphones : Microphones : capture 1" >> "$M6_R/proc/asound/pcm"
fi
exit 0
EOF
	cat > "$b/pw-cli" <<'EOF'
#!/bin/bash
echo "pw-cli $1" >> "$JOURNAL"
[ "$1" != create-node ] || { echo "$3" > "$TD/noeud"; }
exit 0
EOF
	cat > "$b/pw-dump" <<'EOF'
#!/bin/bash
[ -e "$TD/noeud" ] && printf '%s\n' '"node.name": "zrn-micros",' '"media.class": "Audio/Source",'
exit 0
EOF
	cat > "$b/pw-record" <<'EOF'
#!/bin/bash
f=${!#}
echo "pw-record $*" >> "$JOURNAL"
# Ctrl+C pendant les 5 s : le signal à tout le groupe, comme le Terminal (setsid)
# (le groupe du script, celui du premier plan : micro-m6.sh lance pw-record sous
# timeout, qui a son propre groupe ; le Terminal vise le groupe du premier plan)
[ "$CAS" != ctrlc ] || { kill -INT -- "-$(ps -o sid= -p $$ | tr -d " ")"; sleep 1; }
python3 -I - "$f" "$CAS" <<'PY'
import array, math, sys, wave
f, cas = sys.argv[1], sys.argv[2]
n = 48000 * 5
a = array.array("i", [0] * (2 * n))
if cas != "muet":
    for i in range(n):
        v = int(3000 * 65536 * math.sin(2 * math.pi * 440 * i / 48000))
        a[2 * i] = v; a[2 * i + 1] = v // 2
w = wave.open(f, "wb"); w.setnchannels(2); w.setsampwidth(4); w.setframerate(48000)
w.writeframes(a.tobytes()); w.close()
PY
cp "$f" "$TD/copie.wav"
EOF
	cat > "$b/journalctl" <<'EOF'
#!/bin/bash
[ "$CAS" = noldo ] && exit 0
cat <<'J'
snd-zrn-abox-b1lte: capture: /usr/bin/zacpm-b1lte codec on: done (0)
snd-zrn-abox-b1lte: codec id 6371 rev 0003, boot status 0080
snd-zrn-abox-b1lte: capture: /usr/bin/zacpm-b1lte codec off: done (0)
J
EOF
	cat > "$b/zacpm-b1lte" <<'EOF'
#!/bin/bash
echo "zacpm-b1lte $*" >> "$JOURNAL"
echo "LDO18M (0x57, vdd_codec_1p2 1200 mV) : lu 0x28"; echo "LDO18M ETEINT"
EOF
	chmod +x "$b"/*
}

K=7.3.7-ztos0.5.1-beyond1lte
racine_image() {	# racine_image R : le module de l'image chargé (kallsyms), son fichier, aucun montage
	mkdir -p "$1/proc/self" "$1/usr/lib/modules/$K/extra"
	echo image > "$1/usr/lib/modules/$K/extra/snd-zrn-abox-b1lte.ko"
	printf 'ffffffc0 T snd_pcm_new\t[snd_pcm]\nffffffc0 t vol_cap_set\t[snd_zrn_abox_b1lte]\nffffffc0 t abox_probe\t[snd_zrn_abox_b1lte]\n' > "$1/proc/kallsyms"
	echo "22 1 179:5 / / rw,relatime - ext4 /dev/root rw" > "$1/proc/self/mountinfo"
	echo "00-00: Speakers : Speakers : playback 1" > "$1/proc/asound/pcm"
}
# cas CAS [M6_UV] : une racine neuve, micro-m6.sh essai ; $T/$CAS/sortie
cas() {
	local c=$1 uv=${2:-'#85 SMP PREEMPT Mon Dec  8 2026'} d=$T/$1
	mkdir -p "$d/home" "$d/r/proc/asound" "$d/r/sys/module/snd_zrn_abox_b1lte/parameters" "$d/r/etc/ztos" "$d/r/run" "$d/m6" "$d/shm"
	doublures "$d"
	racine_image "$d/r"
	[ "$c" != nosyms ] || : > "$d/r/proc/kallsyms"
	echo 3 > "$d/r/sys/module/snd_zrn_abox_b1lte/parameters/mic_mode"
	touch "$d/r/etc/ztos/micro.on"
	[ "$c" != codecpose ] || touch "$d/r/etc/ztos/codec.read"
	# 2026-12-11 : le codec.on de l'image 0.5.2 (gardé), ou un reste de séance sur la 0.5.1 (ARRET)
	case $c in image052 | reste051 | image052lien)
		mkdir -p "$d/r/usr/lib"; echo "VERSION_ID=\"$([ "$c" = reste051 ] && echo 0.5.1 || echo 0.5.2)\"" > "$d/r/usr/lib/os-release"
		if [ "$c" = image052lien ]; then ln -s /dev/null "$d/r/etc/ztos/codec.on"; else : > "$d/r/etc/ztos/codec.on"; fi ;;
	esac
	echo module > "$d/m6/snd-zrn-abox-b1lte.ko"; echo 7.3.7-ztos0.5.1-beyond1lte > "$d/m6/kernel.release"
	sed -n '/^    args = {$/,/^    }$/p' "$CONF" | sed '1d;$d; s/^ *//' > "$d/m6/micros.props"
	(cd "$d/m6" && sha256sum snd-zrn-abox-b1lte.ko kernel.release > SHA256SUMS)
	[ "$c" != sommes ] || echo autre > "$d/m6/snd-zrn-abox-b1lte.ko"
	: > "$d/journal"
	PATH=$d/bin:$PATH HOME=$d/home JOURNAL=$d/journal CAS=$c TD=$d XK=$d/r/usr/lib/modules/$K/extra/snd-zrn-abox-b1lte.ko M6_D=$d/m6 M6_R=$d/r M6_ZSON=$d/bin/zson \
		M6_SHM=$d/shm M6_PAS=0 M6_SECONDES=1 M6_UV="$uv" setsid -w timeout 60 bash "${SX:-$S}" essai > "$d/sortie" 2>&1
	sleep 0.2	# tee
	cp "$d/home/micro-m6.txt" "$d/sortie"
}
a() { grep -qF -- "$2" "$T/$1/sortie"; }
j() { grep -qF -- "$2" "$T/$1/journal"; }
ordre() {	# ordre CAS MOT1 MOT2 : MOT1 avant MOT2 dans le journal
	local x y
	x=$(grep -nF -- "$2" "$T/$1/journal" | head -n 1 | cut -d: -f1); y=$(grep -nF -- "$3" "$T/$1/journal" | head -n 1 | cut -d: -f1)
	[ -n "$x" ] && [ -n "$y" ] && [ "$x" -lt "$y" ]
}
fin_ok() { tail -n 2 "$T/$1/sortie" | head -n 1 | grep -qx "== resultat : $2" && tail -n 1 "$T/$1/sortie" | grep -qx FIN; }

bash -n "$S" && ok "syntaxe" || ko "syntaxe"
# le bloc args lu par prepare.sh et micro-m6.sh
p=$(sed -n '/^    args = {$/,/^    }$/p' "$CONF" | sed '1d;$d; s/^ *//')
[ "$(grep -c . <<<"$p")" = 13 ] && grep -qx 'api.alsa.path = "hw:ZrnAboxB1lte,1"' <<<"$p" && grep -qx 'media.class = "Audio/Source"' <<<"$p" &&
	! grep -q '[{}]' <<<"$p" && ok "53-zrn-micros.conf : bloc args (13 lignes, sans accolade)" || ko "bloc args : $p"
! grep -v '^[[:space:]]*#' "$CONF" | grep -qE 'node\.pause-on-idle|session\.suspend-timeout-seconds' && ok "53 : rien de réservé à « Haut-parleurs » (layer.sh)" || ko "53 : réglage réservé"

cas ok
fin_ok ok CONFORME && ok "ok : CONFORME, FIN" || { ko "ok : $(tail -n 3 "$T/ok/sortie" | tr '\n' '|')"; cat "$T/ok/sortie"; }
x=$T/ok/r/usr/lib/modules/$K/extra/snd-zrn-abox-b1lte.ko
[ ! -e "$T/ok/r/run/modprobe.d" ] && cmp -s "$T/ok/m6/snd-zrn-abox-b1lte.ko" "$T/ok/r/run/zseance-m6/snd-zrn-abox-b1lte.ko" &&
	j ok "mount --bind $T/ok/r/run/zseance-m6/snd-zrn-abox-b1lte.ko $x" && cmp -s "$T/ok/m6/snd-zrn-abox-b1lte.ko" "$x" &&
	ok "ok : module dans /run, monté sur extra/ (pas de ligne install)" || ko "ok : pose"
a ok 'cap_open [snd_zrn_abox_b1lte] présent' && ok "ok : preuve kallsyms (cap_open) après chargement" || ko "ok : preuve kallsyms"
ordre ok 'mount --bind' 'stop wireplumber' && ordre ok 'stop wireplumber' 'rmmod snd_zrn_abox_b1lte' && ordre ok 'rmmod' 'zson charger' && ordre ok 'zson charger' 'start pipewire.socket' &&
	ordre ok 'start pipewire.socket' 'pw-cli create-node' && ordre ok 'pw-cli create-node' 'pw-record' && ok "ok : ordre (PipeWire arrêté, rmmod, charger, PipeWire, source, 5 s)" || { ko "ok : ordre"; cat "$T/ok/journal"; }
j ok "zson charger ZS_ETAT=$T/ok/r/run/zseance-m6/etat" && ok "ok : garde de zson dans /run" || ko "ok : ZS_ETAT"
grep -q 'object.linger = true' "$T/ok/noeud" && grep -q 'hw:ZrnAboxB1lte,1' "$T/ok/noeud" && ok "ok : source par pw-cli (linger)" || ko "ok : pw-cli"
[ ! -e "$T/ok/shm/zseance-m6.wav" ] && [ -z "$(ls "$T/ok/home" | grep -v '^micro-m6.txt$')" ] && ok "ok : rien gardé (shm vide, seul le compte rendu)" || ko "ok : fichier gardé"
[ ! -e "$T/ok/r/etc/ztos/codec.on" ] && a ok 'ok  codec.on retiré' && ok "ok : codec.on retiré" || ko "ok : codec.on"
a ok 'dmic1 (IN3L) : crete' && ! a ok 'ARRET' && ok "ok : niveaux mesurés" || ko "ok : niveaux"
a ok 'LDO18M allumé par le pilote' && a ok 'LDO18M rendu par le pilote' && a ok 'LDO18M relu éteint' && ok "ok : LDO18M allumé puis rendu, relu" || ko "ok : LDO18M"

cas uv89 '#89 SMP PREEMPT'
fin_ok uv89 ARRET && [ ! -s "$T/uv89/journal" ] && [ ! -e "$T/uv89/r/run/zseance-m6" ] && ok "uv89 : ARRET, rien fait" || ko "uv89"
cas nosyms
fin_ok nosyms ARRET && [ ! -s "$T/nosyms/journal" ] && [ ! -e "$T/nosyms/r/run/zseance-m6" ] && a nosyms 'la preuve après chargement serait impossible' && ok "nosyms (kallsyms illisible) : ARRET, rien fait" || ko "nosyms"
cas bindko
fin_ok bindko ARRET && a bindko 'le montage ne donne pas le module de la séance' && ! j bindko 'rmmod' && j bindko 'umount' &&
	[ "$(grep -c 'snd-zrn-abox-b1lte' "$T/bindko/r/proc/self/mountinfo")" = 0 ] && [ ! -e "$T/bindko/r/etc/ztos/codec.on" ] && ok "bindko : ARRET avant le rmmod, montage défait, codec.on retiré" || ko "bindko"
cas image
fin_ok image ARRET && a image 'pas de cap_open après le chargement' && ! j image 'pw-record' && ! a image 'le nouveau module est chargé' &&
	[ ! -e "$T/image/r/etc/ztos/codec.on" ] && j image 'start pipewire.socket' && ok "image (modprobe charge le module de l'image malgré le montage, capture comprise) : ARRET par kallsyms" || { ko "image"; cat "$T/image/sortie"; }
cas sommes
fin_ok sommes ARRET && [ ! -s "$T/sommes/journal" ] && ok "sommes : ARRET, rien fait" || ko "sommes"
cas codecpose
fin_ok codecpose ARRET && [ ! -s "$T/codecpose/journal" ] && [ -e "$T/codecpose/r/etc/ztos/codec.read" ] && [ ! -e "$T/codecpose/r/etc/ztos/codec.on" ] && ok "codecpose : ARRET, rien fait" || ko "codecpose"
cas rmmodko
fin_ok rmmodko ARRET && ordre rmmodko 'rmmod' 'start pipewire.socket' && ! j rmmodko 'zson charger' &&
	[ "$(grep -c 'snd-zrn-abox-b1lte' "$T/rmmodko/r/proc/self/mountinfo")" = 0 ] && [ "$(cat "$T/rmmodko/r/usr/lib/modules/$K/extra/snd-zrn-abox-b1lte.ko")" = image ] &&
	[ ! -e "$T/rmmodko/r/etc/ztos/codec.on" ] && ok "rmmodko : ARRET, montage défait, PipeWire relancé, rien laissé" || ko "rmmodko"
cas nocap
fin_ok nocap ARRET && ! j nocap 'pw-record' && [ ! -e "$T/nocap/r/etc/ztos/codec.on" ] && ok "nocap : ARRET avant l'enregistrement, codec.on retiré" || ko "nocap"
cas muet
fin_ok muet ARRET && a muet 'ARRET dmic1 (IN3L) muet' && [ ! -e "$T/muet/shm/zseance-m6.wav" ] && ok "muet : ARRET, enregistrement effacé" || ko "muet"
cas noldo
fin_ok noldo ARRET && a noldo 'ARRET pas de « codec on: done »' && [ ! -e "$T/noldo/r/etc/ztos/codec.on" ] && ok "noldo : ARRET, codec.on retiré" || ko "noldo"
# 2026-12-11 : jamais CONFORME interrompu
cas ctrlc
fin_ok ctrlc INTERROMPU && a ctrlc 'interrompu : signal INT' && ! a ctrlc 'resultat : CONFORME' && [ ! -e "$T/ctrlc/shm/zseance-m6.wav" ] && ok "ctrlc (Ctrl+C pendant les 5 s) : INTERROMPU, FIN, enregistrement effacé" || { ko "ctrlc"; tail -n 5 "$T/ctrlc/sortie"; }
[ "$(tail -n 1 "$S")" = FINI=1 ] && sed '$d' "$S" > "$T/court.sh" && SX=$T/court.sh cas court
fin_ok court INTERROMPU && a court 'interrompu : sortie avant la fin' && ok "court (FINI=1 ôté : sortie avant la dernière ligne utile) : INTERROMPU" || { ko "court"; tail -n 5 "$T/court/sortie"; }
# 2026-12-11 : le codec.on de l'image 0.5.2
cas image052
fin_ok image052 CONFORME && a image052 "codec.on de l'image (0.5.2) : gardé, ni posé ni retiré" && a image052 "codec.on de l'image gardé" &&
	[ -f "$T/image052/r/etc/ztos/codec.on" ] && ! j image052 'rm -f' &&
	ok "image052 (codec.on de l'image 0.5.2) : CONFORME, codec.on gardé, jamais retiré" || { ko "image052"; tail -n 8 "$T/image052/sortie"; }
cas reste051
fin_ok reste051 ARRET && a reste051 'un codec.* est déjà posé' && [ -f "$T/reste051/r/etc/ztos/codec.on" ] && [ ! -s "$T/reste051/journal" ] &&
	ok "reste051 (codec.on trouvé sur la 0.5.1) : ARRET, rien fait, comme avant" || { ko "reste051"; tail -n 5 "$T/reste051/sortie"; }
cas image052lien
fin_ok image052lien ARRET && a image052lien 'un codec.* est déjà posé' && ok "image052lien (codec.on en lien, même en 0.5.2) : ARRET" || { ko "image052lien"; tail -n 5 "$T/image052lien/sortie"; }

# retour (après le redémarrage)
d=$T/retour; mkdir -p "$d/home" "$d/r/proc/asound" "$d/r/sys/module/snd_zrn_abox_b1lte/parameters" "$d/r/etc/ztos" "$d/r/run"
doublures "$d"; racine_image "$d/r"; echo 3 > "$d/r/sys/module/snd_zrn_abox_b1lte/parameters/mic_mode"
PATH=$d/bin:$PATH HOME=$d/home JOURNAL=$d/journal CAS=retour TD=$d M6_R=$d/r M6_UV='#85' timeout 30 bash "$S" retour > /dev/null 2>&1; sleep 0.2
cp "$d/home/micro-m6-retour.txt" "$d/sortie"
fin_ok retour CONFORME && ok "retour : CONFORME" || { ko "retour"; cat "$d/sortie"; }
mkdir -p "$d/r/run/zseance-m6"; PATH=$d/bin:$PATH HOME=$d/home JOURNAL=$d/journal CAS=retour TD=$d M6_R=$d/r M6_UV='#85' timeout 30 bash "$S" retour > /dev/null 2>&1; sleep 0.2
cp "$d/home/micro-m6-retour.txt" "$d/sortie"
fin_ok retour ARRET && ok "retour : /run garde la séance → ARRET" || ko "retour ARRET"
rmdir "$d/r/run/zseance-m6"; printf 'ffffffc0 t cap_open\t[snd_zrn_abox_b1lte]\n' >> "$d/r/proc/kallsyms"
PATH=$d/bin:$PATH HOME=$d/home JOURNAL=$d/journal CAS=retour TD=$d M6_R=$d/r M6_UV='#85' timeout 30 bash "$S" retour > /dev/null 2>&1; sleep 0.2
cp "$d/home/micro-m6-retour.txt" "$d/sortie"
fin_ok retour ARRET && grep -qF 'cap_open 1' "$d/sortie" && ok "retour : cap_open encore chargé → ARRET" || ko "retour cap_open"
# 2026-12-11 : après le redémarrage, le codec.on de l'image 0.5.2 n'est pas un reste ; sur la 0.5.1, si
sed -i '/cap_open/d' "$d/r/proc/kallsyms"; mkdir -p "$d/r/usr/lib"; : > "$d/r/etc/ztos/codec.on"
for v in 0.5.2:CONFORME 0.5.1:ARRET; do
	echo "VERSION_ID=\"${v%%:*}\"" > "$d/r/usr/lib/os-release"
	PATH=$d/bin:$PATH HOME=$d/home JOURNAL=$d/journal CAS=retour TD=$d M6_R=$d/r M6_UV='#85' timeout 30 bash "$S" retour > /dev/null 2>&1; sleep 0.2
	cp "$d/home/micro-m6-retour.txt" "$d/sortie"
	fin_ok retour "${v#*:}" && ok "retour, codec.on présent, image ${v%%:*} : ${v#*:}" || { ko "retour image ${v%%:*}"; tail -n 4 "$d/sortie"; }
done

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
