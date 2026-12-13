#!/bin/bash
# micro-m6.sh : séance 5, M6 (docs/etudes/etude-micro.md, section 9) : le
# module du son avec la capture, essayé sur le BOOT #85 sans réinstaller.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-10,
# branche micro-052 (décisions de x13alx du 2026-12-10).
#
#   bash micro-m6.sh essai     ~/micro-m6.txt   (utilisateur de la session ;
#                                                « oui » demandé AVANT par zseance)
#   bash micro-m6.sh retour    ~/micro-m6-retour.txt  (après le redémarrage,
#                                                lecture seule)
#
# essai :
#  1. contrôles, rien d'écrit : BOOT #85, le noyau du module servi, ses
#     sommes, mic_mode 3, pas encore de capture, aucun codec.* posé ;
#     /proc/kallsyms lisible (les symboles du module de l'image, sans
#     cap_open : la preuve du point 3 en dépend), aucun montage déjà là ;
#  2. le module dans /run/zseance-m6/, MONTÉ (mount --bind, en mémoire,
#     défait au redémarrage) sur extra/snd-zrn-abox-b1lte.ko de l'image :
#     modprobe suit son chemin habituel (options de zson-b1lte.conf,
#     softdep), seul le fichier lu change ; relu (cmp) avant d'aller plus
#     loin. Rien n'est écrit sur le disque, sauf /etc/ztos/codec.on, le mode
#     réel de zacpm-b1lte, retiré à la fin de ce script (et par zseance) ;
#     PAS de ligne « install » dans /run/modprobe.d : la séance 5 du
#     2026-12-11 l'a montré, kmod l'ignore pour un module qui a un softdep
#     (libkmod-module.c v34.4, l. 920 et 1081 ; MODULE_SOFTDEP du pilote) ;
#  3. PipeWire arrêté (session), rmmod du module de l'image (en cas de
#     figement, un appui long sur marche/arrêt), puis zson-b1lte charger,
#     comme au démarrage (contrôles, options, mic_mode, calibrage de la
#     protection), sa garde dans /run/zseance-m6/etat (un échec ne bloque pas
#     le son au démarrage suivant) ; PREUVE après le chargement : cap_open
#     [snd_zrn_abox_b1lte] dans /proc/kallsyms (absent du module de
#     l'image), sinon ARRET ;
#  4. PipeWire relancé, la source « Micros » créée par pw-cli avec le bloc de
#     53-zrn-micros.conf (object.linger : elle vit jusqu'au redémarrage) ;
#  5. 5 s enregistrées par pw-record dans /dev/shm (en mémoire), niveaux
#     mesurés, le fichier effacé aussitôt : rien n'est gardé ni envoyé ;
#  6. la fermeture : LDO18M rendu (zacpm-b1lte codec off, par le pilote),
#     relu ; codec.on retiré.
# zseance redémarre ensuite le téléphone dans tous les cas : c'est le retour
# arrière (module, montage, source : tout était dans /run ou en mémoire).
# Le fichier se termine TOUJOURS par « == resultat : … » puis FIN.
#
# Variables d'ESSAI (scripts/test-micro-m6-b1lte.sh) : M6_D (dossier servi,
# ~/seance-auto/m6), M6_R (racine : /proc, /sys, /run, /etc/ztos), M6_ZSON
# (/usr/local/sbin/zson-b1lte), M6_SHM (/dev/shm), M6_PAS (1 s),
# M6_SECONDES (5), M6_UV (uname -v).
set -u
D=${M6_D:-$HOME/seance-auto/m6}
R=${M6_R:-}
ZSON=${M6_ZSON:-/usr/local/sbin/zson-b1lte}
SHM=${M6_SHM:-/dev/shm}
PAS=${M6_PAS:-1}
SEC=${M6_SECONDES:-5}
UV=${M6_UV:-$(uname -v)}
MOD=snd_zrn_abox_b1lte
P=$R/sys/module/$MOD/parameters
RUNM=$R/run/zseance-m6
Z=$R/etc/ztos
# codec.on de l'image (ztOS 0.5.2, layer.sh ; 2026-12-11) : gardé, jamais posé
# ni retiré ici. Seulement un vrai fichier, sur une image 0.5.2 ou plus
# (VERSION_ID d'os-release) ; sur la 0.5.1, un codec.on trouvé au départ reste
# un reste de séance : ARRET, comme avant.
version_image() { sed -n 's/^VERSION_ID="\{0,1\}\([0-9][0-9.]*\)"\{0,1\}$/\1/p' "$R/usr/lib/os-release" "$R/etc/os-release" 2>/dev/null | head -n 1; }
codec_image() {
	local v; v=$(version_image)
	[ -n "$v" ] && [ -f "$Z/codec.on" ] && [ ! -L "$Z/codec.on" ] && [ "$(printf '%s\n' 0.5.2 "$v" | sort -V | head -n 1)" = 0.5.2 ]
}
CODEC_IMAGE=0; codec_image && CODEC_IMAGE=1
pose_codec() { [ "$CODEC_IMAGE" = 1 ] || sudo touch "$Z/codec.on"; }
retire_codec() { [ "$CODEC_IMAGE" = 1 ] || sudo rm -f "$Z/codec.on"; }
CMD=${1:-}
case $CMD in essai) SORTIE=$HOME/micro-m6.txt ;; retour) SORTIE=$HOME/micro-m6-retour.txt ;;
*) echo "usage : micro-m6.sh essai | retour" >&2; exit 2 ;; esac
ARRETS=0
WAV=$SHM/zseance-m6.wav

# le tee dans sa propre session (setsid) : ni Ctrl+C ni la fermeture du
# Terminal ne l'atteignent, le résultat arrive toujours au fichier (un trap ''
# dans la substitution ne tient pas à l'exec : vérifié le 2026-12-11)
exec > >(exec setsid tee "$SORTIE") 2>&1
# CONFORME seulement si la dernière ligne utile est atteinte (FINI=1) ; un
# signal ou une sortie avant : INTERROMPU (2026-12-11)
FINI=0 SIGNAL=''
fin() {
	local rc=$? r
	rm -f "$WAV"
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
dit() { echo "$*"; }
ok() { echo "ok  $*"; }
arret() { echo "ARRET $*"; ARRETS=1; }
capture_pcm() { grep -c ': capture' "$R/proc/asound/pcm" 2>/dev/null; }
noeud() { timeout 10 pw-dump 2>/dev/null | grep -c '"node.name": "zrn-micros"'; }
# symboles du module chargé (/proc/kallsyms) : sym NOM (ce symbole), sym (tous)
sym() {
	local n
	n=$(sudo grep -cE "[[:space:]]${1:-[^[:space:]]+}[[:space:]]+\[$MOD\]\$" "$R/proc/kallsyms" 2>/dev/null)
	echo "${n:-0}"
}
# montages du module (le nôtre : extra/snd-zrn-abox-b1lte.ko)
monte() { local n; n=$(grep -c 'snd-zrn-abox-b1lte\.ko' "$R/proc/self/mountinfo" 2>/dev/null); echo "${n:-0}"; }
demonte() { [ "$(monte)" = 0 ] || sudo umount "$EXTRA"; }
pipewire() {	# pipewire stop|start
	if [ "$1" = stop ]; then
		systemctl --user stop pipewire.socket pipewire-pulse.socket
		systemctl --user stop wireplumber pipewire-pulse pipewire
	else
		systemctl --user start pipewire.socket pipewire-pulse.socket pipewire wireplumber pipewire-pulse
	fi
}

dit "micro-m6.sh $CMD : $(date '+%F %T') ; $UV"

if [ "$CMD" = retour ]; then
	# après le redémarrage : le module de l'image, rien de la séance
	[ ! -e "$RUNM" ] && [ ! -e "$R/run/modprobe.d/zseance-m6.conf" ] && ok "rien de la séance dans /run" || arret "/run garde la séance"
	[ "$(monte)" = 0 ] && ok "aucun montage du module" || arret "le module est encore monté"
	[ "$(capture_pcm)" = 0 ] && ok "aucune capture : le module de l'image" || arret "une capture existe encore"
	[ "$(sym)" -ge 1 ] && [ "$(sym cap_open)" = 0 ] && ok "kallsyms : $(sym) symboles [$MOD], sans cap_open (le module de l'image)" ||
		arret "kallsyms : $(sym) symboles [$MOD], cap_open $(sym cap_open)"
	[ "$(cat "$P/mic_mode" 2>/dev/null)" = 3 ] && ok "mic_mode 3 (micro.on de l'image)" || arret "mic_mode $(cat "$P/mic_mode" 2>/dev/null)"
	[ "$(noeud)" = 0 ] && ok "pas de source zrn-micros" || arret "source zrn-micros encore là"
	if [ "$CODEC_IMAGE" = 1 ]; then ok "codec.on de l'image (0.5.2) gardé"
	else [ ! -e "$Z/codec.on" ] && ok "pas de codec.on" || arret "codec.on encore là"; fi
	FINI=1
	exit 0
fi

# --- 1. contrôles (rien d'écrit) ---
KREL=$(cat "$D/kernel.release" 2>/dev/null)
EXTRA=$R/usr/lib/modules/$KREL/extra/snd-zrn-abox-b1lte.ko	# lu par modprobe (modules.dep)
case " $UV " in *" #85 "*) ok "BOOT #85" ;; *) arret "pas le BOOT #85 : $UV"; exit 1 ;; esac
[ "$(uname -r)" = "$KREL" ] || [ -n "${M6_R:-}" ] || { arret "noyau $(uname -r), module pour « $KREL »"; exit 1; }
(cd "$D" && sha256sum -c --quiet SHA256SUMS) || { arret "sommes du dossier servi fausses"; exit 1; }
ok "module servi : $(cut -c1-16 < <(sha256sum "$D/snd-zrn-abox-b1lte.ko")) pour $KREL"
[ "$(cat "$P/mic_mode" 2>/dev/null)" = 3 ] || { arret "mic_mode $(cat "$P/mic_mode" 2>/dev/null), 3 attendu (micro.on)"; exit 1; }
[ "$(capture_pcm)" = 0 ] || { arret "une capture existe déjà"; exit 1; }
c=$(ls "$Z"/codec.* 2>/dev/null | grep -vx "$([ "$CODEC_IMAGE" = 1 ] && echo "$Z/codec.on")" | tr '\n' ' ')
if [ -n "$c" ]; then arret "un codec.* est déjà posé : $c"; exit 1; fi
[ "$CODEC_IMAGE" = 0 ] || ok "codec.on de l'image (0.5.2) : gardé, ni posé ni retiré par la séance"
[ -f "$EXTRA" ] || { arret "$EXTRA absent"; exit 1; }
[ "$(monte)" = 0 ] || { arret "le module est déjà monté ($R/proc/self/mountinfo)"; exit 1; }
[ ! -e "$RUNM" ] || { arret "$RUNM existe déjà"; exit 1; }
# la preuve du point 3 doit être possible : le module de l'image visible, sans cap_open
if [ "$(sym)" -ge 1 ] && [ "$(sym cap_open)" = 0 ]; then ok "kallsyms : $(sym) symboles [$MOD], sans cap_open (le module de l'image)"
else arret "kallsyms : $(sym) symboles [$MOD], cap_open $(sym cap_open) : la preuve après chargement serait impossible"; exit 1; fi
ok "mic_mode 3, aucune capture, aucun codec.*, aucun montage"
T0=$(date +%s)

# --- 2. la pose : le module dans /run, monté sur celui de l'image ---
sudo mkdir -p "$RUNM/etat" &&
	sudo install -m 0644 "$D/snd-zrn-abox-b1lte.ko" "$RUNM/snd-zrn-abox-b1lte.ko" &&
	sudo mount --bind "$RUNM/snd-zrn-abox-b1lte.ko" "$EXTRA" &&
	pose_codec || { arret "pose impossible"; demonte; retire_codec; exit 1; }
if ! cmp -s "$D/snd-zrn-abox-b1lte.ko" "$EXTRA"; then
	arret "le montage ne donne pas le module de la séance ($EXTRA) : rien d'autre fait"
	demonte; retire_codec; exit 1
fi
ok "posé : le module dans $RUNM, monté sur $EXTRA (relu identique), codec.on (le mode réel de zacpm-b1lte)"

# --- 3. le module remplacé ---
pipewire stop
ok "PipeWire arrêté"
if ! sudo rmmod "$MOD"; then
	arret "rmmod refusé : le module de l'image reste ; montage défait, PipeWire relancé"
	demonte; retire_codec; pipewire start; exit 1
fi
ok "module de l'image retiré"
if sudo env ZS_ETAT="$RUNM/etat" "$ZSON" charger; then ok "zson-b1lte charger : fait"
else arret "zson-b1lte charger en échec (le son revient au redémarrage)"; fi
# la preuve : le module chargé est celui de la séance
if [ "$(sym cap_open)" -ge 1 ]; then ok "kallsyms : cap_open [$MOD] présent ($(sym) symboles) : le module chargé est celui de la séance"
else
	arret "kallsyms : pas de cap_open après le chargement ($(sym) symboles [$MOD]) : ce n'est pas le module de la séance ; on s'arrête là (redémarrage)"
	retire_codec; pipewire start; exit 1
fi
if [ "$(capture_pcm)" = 1 ]; then ok "le nouveau module est chargé : $(grep ': capture' "$R/proc/asound/pcm")"
else arret "pas de capture après le chargement : on s'arrête là (redémarrage)"; retire_codec; pipewire start; exit 1; fi
sudo env ZS_ETAT="$RUNM/etat" "$ZSON" interface-atteinte || true

# --- 4. PipeWire et la source ---
pipewire start
t=0
until timeout 5 pw-cli info 0 >/dev/null 2>&1; do
	[ "$t" -lt 15 ] || break
	sleep "$PAS"; t=$((t + 1))
done
props=$(tr '\n' ' ' < "$D/micros.props")
timeout 10 pw-cli create-node adapter "{ $props object.linger = true }" >/dev/null 2>&1 || true
t=0
until [ "$(noeud)" -ge 1 ]; do
	[ "$t" -lt 10 ] || break
	sleep "$PAS"; t=$((t + 1))
done
if [ "$(noeud)" -ge 1 ] && timeout 10 pw-dump 2>/dev/null | grep -q '"media.class": "Audio/Source"'; then ok "source « Micros » (zrn-micros, Audio/Source)"
else arret "source zrn-micros absente"; retire_codec; exit 1; fi
"$ZSON" session >/dev/null 2>&1 || true

# --- 5. 5 s, rien gardé ---
dit ""
dit ">>> PARLE NORMALEMENT pendant $SEC s, a 30 cm du bas du telephone <<<"
timeout -s INT $((SEC + 1)) pw-record --target zrn-micros --rate 48000 --channels 2 --format s32 "$WAV" 2>&1 | tail -n 3
N=$(python3 -I - "$WAV" 2>&1 <<'EOF'
import math, sys, wave
def dbfs(x):
    return 20 * math.log10(x / 32768) if x > 0 else -120.0
try:
    w = wave.open(sys.argv[1])
except Exception as e:
    print("ARRET enregistrement illisible : %s" % e); sys.exit(0)
n, l, k = w.getnframes(), w.getsampwidth(), w.getnchannels()
b = w.readframes(n)
print("enregistre : %d trames, %.2f s, %d bits, %d voies" % (n, n / 48000.0, 8 * l, k))
if l != 4 or k != 2 or n < 48000 * 2:
    print("ARRET format ou duree inattendus"); sys.exit(0)
import array
a = array.array("i", b)
for i, nom in enumerate(("dmic1 (IN3L)", "dmic2 (IN4L)")):
    v = [x >> 16 for x in a[i::2]][24000:]
    m = sum(v) / len(v)
    c = max(abs(x - m) for x in v)
    e = math.sqrt(sum((x - m) ** 2 for x in v) / len(v))
    s = sum(1 for x in v if abs(x) >= 32760) / len(v)
    print("%s : crete %.1f dBFS, efficace %.1f dBFS, sature %.2f %%" % (nom, dbfs(c), dbfs(e), 100 * s))
    if dbfs(c) < -85:
        print("ARRET %s muet" % nom)
    elif s > 0.01:
        print("ARRET %s sature" % nom)
EOF
)
echo "$N"
grep -q '^ARRET' <<<"$N" && ARRETS=1
rm -f "$WAV"
[ ! -e "$WAV" ] && ok "enregistrement effacé (rien gardé, rien envoyé)" || arret "$WAV pas effacé"

# --- 6. la fermeture : LDO18M rendu par le pilote ---
t=0
until sudo journalctl -k -b --no-pager -o cat --since "@$T0" 2>/dev/null | grep -q 'zacpm-b1lte codec off: done'; do
	[ "$t" -lt 20 ] || break
	sleep "$PAS"; t=$((t + 1))
done
dit "-- journal du pilote depuis la pose"
sudo journalctl -k -b --no-pager -o cat --since "@$T0" 2>/dev/null | grep -E 'snd-zrn-abox-b1lte: (capture|codec id|mic (on|off)|sim:)|zacpm\[on\]: LDO18M' | tail -n 20
j=$(sudo journalctl -k -b --no-pager -o cat --since "@$T0" 2>/dev/null)
grep -q 'zacpm-b1lte codec on: done' <<<"$j" && ok "LDO18M allumé par le pilote à l'ouverture" || arret "pas de « codec on: done » au journal"
grep -q 'codec id 6371' <<<"$j" && ok "codec CS47L93 (6371)" || arret "codec non lu (6371)"
grep -q 'zacpm-b1lte codec off: done' <<<"$j" && ok "LDO18M rendu par le pilote à la fermeture" || arret "pas de « codec off: done » en 20 s"
e=$(sudo zacpm-b1lte codec etat 2>&1)
grep -E 'LDO1[78]M' <<<"$e"
grep -q 'LDO18M ETEINT' <<<"$e" && ok "LDO18M relu éteint (0x28)" || arret "LDO18M pas relu éteint"
retire_codec
if [ "$CODEC_IMAGE" = 1 ]; then [ -f "$Z/codec.on" ] && ok "codec.on de l'image gardé" || arret "codec.on de l'image disparu"
else [ ! -e "$Z/codec.on" ] && ok "codec.on retiré" || arret "codec.on pas retiré"; fi
dit "ensuite : redemarrage par zseance (retour au module de l'image)"
FINI=1
