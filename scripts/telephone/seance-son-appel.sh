#!/bin/bash
# Séance du son des appels (règle 11), en trois marches lancées une à une
# par x13alx, sur le BOOT #114 et l'image 0.5.3.1. Écrit pour ztOS beyond1lte,
# 2026-12-13, branche 053-seance-son-appel. Procédure, écritures et sources :
# docs/seances/seance-son-appel-053.md. Envoyé par
#   scripts/releve-systeme.ps1 -Sudo -Script seance-son-appel.sh -Entete MARCHE=M1|M2|M3
#     -Borne FIN_SEANCE_SON -Alerte ZALERTE_ -AlerteLigne
# La sortie va dans releves/systeme/ (ignoré par Git), masquée : suites de 9
# chiffres ou plus (IMEI, numéros, ICCID), adresses MAC.
#
#  M1  pilote rechargé avec seance_son=1 vss_cp=0 call_mode=1 : SIMULATION.
#      vss_cp n'a pas de simulation dans le pilote (vss_cp=1 projette pour de
#      bon au chargement, snd-zrn-abox-b1lte.c l.4905-4921) : la marche dit ce
#      que fera M2, sans le faire. Puis S1 à S10 simulés par le zmodemd
#      INSTALLÉ (SonDAppel, hors ligne, sans modem) et S2, S3, S10 côté pilote
#      (call_mode=1 : call=1 et call=0 journalisés, rien envoyé).
#  M2  pilote rechargé avec seance_son=1 vss_cp=1 : la projection du VSS du CP
#      et la marque remise à zéro, en réel, sans appel. Le son (haut-parleur
#      du bas, écouteur, micro) essayé avant (pilote de l'image) et après.
#  M3  zmodemd de l'image arrêté ; pilote rechargé avec seance_son=1 vss_cp=1
#      call_mode=2 ; zmodemd lancé depuis /run (le zmodemd installé, son de
#      l'appel en réel pour ce lancement seulement : essai.py) ; S1 à S10 en
#      réel pendant un appel de l'iPhone vers le S10.
# Fin de chaque marche, quoi qu'il arrive (trap) : pilote rechargé SANS clé
# par zson-b1lte charger (comme au démarrage), PipeWire relancé, zmodemd de
# l'image relancé (M3), /run/zseance-son retiré. Rien n'est écrit sur le
# disque (l'état de zson-b1lte et la copie de l'état du modem vont dans /run).
# Si le téléphone se fige : appui long sur marche/arrêt ; rien n'est gardé.
set -u
MARCHE=${MARCHE:-}
F=FIN_; F=${F}SEANCE_SON	# bornes assemblées à l'exécution
A=ZALERTE; A=${A}_
E=/run/zseance-son
MOD=snd_zrn_abox_b1lte
P=/sys/module/$MOD/parameters
ZSON=/usr/local/sbin/zson-b1lte
ZLIB=/usr/local/lib/zmodemd
ORIG=zmodemd-b1lte@reel.service
ESSAI=zseance-son-zmodemd.service
ST=/run/ztoscorenetworking/status
CTL=/run/ztoscorenetworking.ctl
SHM=/dev/shm/zseance-son
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
export DBUS_SESSION_BUS_ADDRESS=${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}
ARRETS=0

masque() {
	sed -u -E -e 's/[0-9]{9,}/<N>/g' -e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<MAC>/g'
}
section() { echo; echo "===== $*"; }
alerte() { echo "$A $*"; }
ok() { echo "ok  $*"; }
arret() { echo "ARRET $*"; ARRETS=1; }
par() { sudo -n cat "$P/$1" 2>/dev/null | tr -d '\n'; }
params() {
	local n
	for n in seance_son vss_cp call_mode call call_sim call_speaker call_amp_mask mic_mode dsp_state vol_cap; do
		printf '%s=%s ' "$n" "$(par "$n")"
	done
	echo
}
noyau() {	# les lignes du pilote et de zson-b1lte depuis $1 (secondes)
	sudo -n journalctl -k -b --no-pager -o short-precise --since "@$1" 2>/dev/null |
		grep -E 'snd-zrn-abox-b1lte|zson-b1lte' | tail -n "${2:-80}"
}
etat_modem() { grep -E '^(modem|sim|registered|tech|call)=' "$ST" 2>/dev/null | tr '\n' ' '; echo; }
attend() {	# attend « clé=valeur » (motif étendu) dans l'état du modem, $2 s au plus
	local i
	for i in $(seq "$2"); do grep -qxE "$1" "$ST" 2>/dev/null && return 0; sleep 1; done
	return 1
}
en_ligne() {	# en_ligne UNITÉ DEPUIS : « modem en ligne » dans le journal de
	# l'unité depuis DEPUIS (l'état publié par le zmodemd précédent reste
	# jusqu'au premier état du nouveau : il ne prouve rien), 150 s au plus
	local i
	for i in $(seq 150); do
		sudo -n journalctl -b --no-pager -o cat -u "$1" --since "@$2" 2>/dev/null | grep -q 'modem en ligne' && return 0
		sleep 1
	done
	return 1
}
inscription() {	# $1 : qui ; inscrit « home » en 300 s au plus, alerte au code PIN
	local i dit=
	for i in $(seq 300); do
		grep -qx 'registered=home' "$ST" 2>/dev/null && { echo "$1 : inscrit home après $i s"; return 0; }
		if [ -z "$dit" ] && grep -qx 'sim=pin' "$ST" 2>/dev/null; then
			alerte "TAPE LE CODE PIN SUR LE TELEPHONE ($1)"; dit=1
		fi
		sleep 1
	done
	echo "$1 : pas inscrit home en 300 s"
	return 1
}
tube() {	# un mot au tube de zmodemd, comme ztMETRO
	sudo -n timeout 5 sh -c "printf '%s\n' '$1' > $CTL" && echo "tube : « $1 » envoyé"
}
pipewire() {
	if [ "$1" = stop ]; then
		systemctl --user stop pipewire.socket pipewire-pulse.socket 2>&1
		systemctl --user stop wireplumber pipewire-pulse pipewire 2>&1
	else
		systemctl --user start pipewire.socket pipewire-pulse.socket pipewire wireplumber pipewire-pulse 2>&1
		local t=0
		until timeout 5 pw-cli info 0 >/dev/null 2>&1 || [ "$t" -ge 15 ]; do sleep 1; t=$((t + 1)); done
		"$ZSON" session 2>&1
	fi
}
# recharge OPTIONS : le pilote retiré puis chargé par zson-b1lte charger,
# comme au démarrage (contrôles, options de zson-b1lte.conf, mic_mode,
# calibrage de la protection, plafond), avec OPTIONS en plus (vide : le
# chargement de l'image). L'état de zson-b1lte va dans /run.
recharge() {
	local o=$1 n ret=0
	pipewire stop
	sleep 1
	if [ -e "/sys/module/$MOD" ]; then
		n=$(awk -v m="$MOD" '$1 == m { print $3 }' /proc/modules)
		if [ "${n:-x}" != 0 ]; then
			echo "pilote utilisé par ${n:-?} (PipeWire arrêté) : pas de rmmod"
			pipewire start; return 1
		fi
		if ! sudo -n rmmod "$MOD" 2>&1; then
			echo "rmmod refusé : le pilote chargé reste"
			pipewire start; return 1
		fi
		ok "pilote retiré"
	else
		echo "pilote absent : chargé directement"
	fi
	sudo -n install -d -m 700 "$E/zson-$RECHARGES"
	if [ -n "$o" ]; then
		sudo -n tee "$E/modprobe" >/dev/null <<-EOT
		#!/bin/sh
		# séance du son : options de la marche, pour le seul pilote du son
		if [ "\$1" = snd-zrn-abox-b1lte ]; then shift; exec $MODPROBE snd-zrn-abox-b1lte "\$@" $o; fi
		exec $MODPROBE "\$@"
		EOT
		sudo -n chmod 700 "$E/modprobe"
		echo "zson-b1lte charger, options en plus : $o"
		sudo -n env ZS_ETAT="$E/zson-$RECHARGES" ZS_MODPROBE="$E/modprobe" "$ZSON" charger 2>&1 || ret=1
	else
		echo "zson-b1lte charger (chargement de l'image, sans clé)"
		sudo -n env ZS_ETAT="$E/zson-$RECHARGES" "$ZSON" charger 2>&1 || ret=1
	fi
	RECHARGES=$((RECHARGES + 1))
	[ -e "$P/call_mode" ] || { echo "pilote absent après zson-b1lte charger"; ret=1; }
	grep -q '\[ZrnAboxB1lte *\]' /proc/asound/cards || { echo "carte ZrnAboxB1lte absente"; ret=1; }
	pipewire start
	return $ret
}
cles() {	# cles SEANCE VSS MODE : les valeurs lues doivent être celles-là
	local s v c
	s=$(par seance_son) v=$(par vss_cp) c=$(par call_mode)
	if [ "$s" = "$1" ] && [ "$v" = "$2" ] && [ "$c" = "$3" ]; then
		ok "pilote : seance_son=$s vss_cp=$v call_mode=$c"
	else
		arret "pilote : seance_son=$s vss_cp=$v call_mode=$c ($1, $2, $3 attendus)"; return 1
	fi
}
garde_sudo() {	# sudo reste ouvert pendant les attentes longues (PIN, appel)
	while :; do sudo -n -v 2>/dev/null; sleep 60; done &
	GARDE=$!
}

# ---- le son, sans appel (M2) : haut-parleur du bas, écouteur, micro
bips() {	# 3 s à 440 Hz, -18 dBFS, rampes de 20 ms, dans /dev/shm : droite.wav
	# (stéréo, canal droit seul : le haut-parleur du bas) et mono.wav (pour
	# « Écouteur », rejouée sur le canal gauche : l'écouteur)
	python3 -I - "$SHM" <<-'PY'
	import math, struct, sys, wave
	n = 48000 * 3
	a = 10 ** (-18 / 20) * 32767
	v = []
	for i in range(n):
	    r = min(1.0, i / 960, (n - 1 - i) / 960)
	    v.append(int(a * r * math.sin(2 * math.pi * 440 * i / 48000)))
	for nom, voies, trame in (('droite.wav', 2, lambda x: struct.pack('<hh', 0, x)),
	                          ('mono.wav', 1, lambda x: struct.pack('<h', x))):
	    w = wave.open(sys.argv[1] + '/' + nom, 'wb')
	    w.setnchannels(voies); w.setsampwidth(2); w.setframerate(48000)
	    w.writeframes(b''.join(trame(x) for x in v))
	    w.close()
	print('bips : droite.wav et mono.wav, 3 s, 440 Hz, -18 dBFS')
	PY
}
sons() {	# $1 : avant ou après
	local w=$SHM/micro.wav c
	section "son ($1) : haut-parleur du bas, écouteur, micro"
	c=$(timeout 5 amixer -c ZrnAboxB1lte cget name='Earpiece Only' 2>/dev/null | sed -n 's/.*: values=//p')
	echo "Earpiece Only : ${c:-illisible} (off : les deux sorties)"
	[ -f "$SHM/droite.wav" ] || bips
	alerte "ECOUTE ($1) : 3 s de bip au HAUT-PARLEUR DU BAS"
	sleep 4
	(sleep 1.5; echo "pendant le bip : dsp_state $(par dsp_state)") & c=$!
	timeout 10 pw-play --target zrn-speakers "$SHM/droite.wav" 2>&1; echo "pw-play haut-parleur : code $?"
	wait "$c"
	alerte "ECOUTE ($1) : COLLE L'ECOUTEUR A L'OREILLE, 3 s de bip dans 5 s"
	sleep 5
	(sleep 1.5; echo "pendant le bip : dsp_state $(par dsp_state)") & c=$!
	timeout 10 pw-play --target zrn-ecouteur "$SHM/mono.wav" 2>&1; echo "pw-play écouteur : code $?"
	wait "$c"
	if timeout 10 pw-dump 2>/dev/null | grep -q '"node.name": "zrn-micros"'; then
		alerte "PARLE NORMALEMENT ($1) pendant 5 s, a 30 cm du bas du telephone"
		sleep 3
		timeout -s INT 6 pw-record --target zrn-micros --rate 48000 --channels 2 --format s32 "$w" 2>&1 | tail -n 3
		python3 -I - "$w" <<-'PY'
		import array, math, sys, wave
		def dbfs(x):
		    return 20 * math.log10(x / 32768) if x > 0 else -120.0
		try:
		    w = wave.open(sys.argv[1])
		except Exception as e:
		    print("micro : enregistrement illisible : %s" % e); sys.exit(0)
		n, l, k = w.getnframes(), w.getsampwidth(), w.getnchannels()
		print("micro : %d trames, %.2f s, %d bits, %d voies" % (n, n / 48000.0, 8 * l, k))
		if l != 4 or k != 2 or n < 48000 * 2:
		    print("micro : format ou durée inattendus"); sys.exit(0)
		a = array.array("i", w.readframes(n))
		for i, nom in enumerate(("dmic1", "dmic2")):
		    v = [x >> 16 for x in a[i::2]][24000:]
		    m = sum(v) / len(v)
		    c = max(abs(x - m) for x in v)
		    e = math.sqrt(sum((x - m) ** 2 for x in v) / len(v))
		    print("micro %s : crête %.1f dBFS, efficace %.1f dBFS" % (nom, dbfs(c), dbfs(e)))
		PY
		rm -f "$w"
	else
		echo "micro : pas de source zrn-micros, pas mesuré"
	fi
	alerte "NOTE CE QUE TU AS ENTENDU ($1) : haut-parleur oui/non, écouteur oui/non"
}

# ---- S1 à S10 simulés par le zmodemd installé, hors ligne (M1)
simulation_zmodemd() {
	python3 -I - "$ZLIB" <<-'PY'
	import sys, types
	sys.path.insert(0, sys.argv[1])
	import zmodemd as zd
	d = types.SimpleNamespace(commandes={}, journal=lambda t: print('  ' + t, flush=True))
	s = zd.SonDAppel(d)
	print('son_d_appel installe : %s ; pilote : %s' % (zd.Reglages.son_d_appel, s.abox))
	for titre, f in (
	        ('S1 : CP en ligne', lambda: s.en_ligne()),
	        ('appel entrant, pas encore decroche (rien attendu)', lambda: s.suit('incoming')),
	        ('S2 a S7 : appel decroche (active)', lambda: s.suit('active')),
	        ('S8 : speaker on', lambda: d.commandes['speaker'](['on'])),
	        ('S8 : speaker off', lambda: d.commandes['speaker'](['off'])),
	        ('S9 : mute on', lambda: d.commandes['mute'](['on'])),
	        ('S9 : mute off', lambda: d.commandes['mute'](['off'])),
	        ('S10 : fin de l appel (idle)', lambda: s.suit('idle'))):
	    print('-- ' + titre, flush=True)
	    f()
	print('%d etapes simulees par le zmodemd installe : rien envoye au modem, rien ecrit au pilote' % len(s.simule))
	PY
}

# ---- le zmodemd de la séance (M3) : l'installé, son de l'appel en réel
essai_py() {
	sudo -n tee "$E/zmodemd/essai.py" >/dev/null <<-'PY'
	# essai.py (séance du son, M3) : le zmodemd INSTALLÉ (/usr/local/lib/zmodemd),
	# Reglages.son_d_appel = « reel » pour ce lancement seulement, et les deux
	# étapes de SonDAppel faites pour de bon au lieu d'être journalisées :
	# etape_ipc envoie le message au modem (S4 à S10), etape_abox écrit le
	# paramètre du pilote (S1, S2, S3, S8, S10). Même ordre, mêmes valeurs que
	# la simulation de M1 (zmodemd.py l.2033-2090, zmodem_ipc.py l.624-638).
	import os
	import sys
	sys.path.insert(0, '/usr/local/lib/zmodemd')
	import zmodem_ipc as ipc
	import zmodemd as zd

	for o, n in ((zd, 'SonDAppel'), (zd, 'Reglages'), (zd, 'PARAMETRES_ABOX'),
	             (ipc, 'horloge_son'), (ipc, 'TYPE_NOM')):
	    if not hasattr(o, n):
	        print('essai : %s absent du zmodemd installe, arret' % n, flush=True)
	        sys.exit(3)
	for n in ('etape_ipc', 'etape_abox', 'en_ligne', 'suit', 'commande_haut_parleur', 'commande_micro'):
	    if not hasattr(zd.SonDAppel, n):
	        print('essai : SonDAppel.%s absent, arret' % n, flush=True)
	        sys.exit(3)

	_init = zd.SonDAppel.__init__


	def init(self, d, abox=zd.PARAMETRES_ABOX):
	    # l'installé dit « reel refuse » s'il le voit à sa création : posé après
	    zd.Reglages.son_d_appel = 'simulation'
	    _init(self, d, abox)
	    zd.Reglages.son_d_appel = 'reel'
	    d.journal('son d appel : REEL pour ce lancement (seance du son, regle 11), pilote %s' % abox)


	def etape_ipc(self, msg):
	    g, i, t, donnees = msg
	    self.simule.append(('ipc', msg))
	    d = self.d
	    d.journal('son d appel (REEL, envoye) : %02x:%02x %s %s'
	              % (g, i, ipc.TYPE_NOM.get(t, t), donnees.hex()))
	    r = d.envoie(g, i, t, donnees, sur_reponse=lambda c: d.journal(
	        'son d appel : reponse a %02x:%02x : 0x%04x' % (g, i, c)))
	    if r is None:
	        d.journal('son d appel : %02x:%02x NON envoye (modem pas en ligne)' % (g, i))


	def etape_abox(self, parametre, valeur):
	    self.simule.append(('abox', parametre, valeur))
	    try:
	        with open(os.path.join(self.abox, parametre), 'w') as f:
	            f.write('%s\n' % valeur)
	        self.d.journal('son d appel (REEL, ecrit) : %s=%s' % (parametre, valeur))
	    except OSError as e:
	        self.d.journal('son d appel (REEL) : %s=%s refuse par le pilote : %s'
	                       % (parametre, valeur, e.strerror))


	zd.SonDAppel.__init__ = init
	zd.SonDAppel.etape_ipc = etape_ipc
	zd.SonDAppel.etape_abox = etape_abox
	print('seance du son, M3 : zmodemd installe, son de l appel en reel', flush=True)
	sys.exit(zd.main(sys.argv[1:]))
	PY
	sudo -n python3 -I -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$E/zmodemd/essai.py" && ok "essai.py lisible"
}

remise() {
	trap - EXIT INT TERM HUP
	section "remise de l'état d'origine"
	if [ "$MARCHE" = M3 ]; then
		sudo -n touch "$E/remise"	# l'ExecStopPost de l'essai ne relance pas l'original
		sudo -n systemctl stop "$ESSAI" 2>/dev/null
		echo "zmodemd de la séance : $(systemctl is-active "$ESSAI" 2>/dev/null)"
	fi
	if [ "$CHARGE" = 1 ]; then
		if recharge ""; then
			cles N 0 0 && ok "pilote rechargé sans clé"
		else
			arret "pilote pas rechargé : REDEMARRE LE TELEPHONE (appui long), rien n'est gardé"
			alerte "ARRET : REDEMARRE LE TELEPHONE (appui long sur marche/arret)"
		fi
		[ "$(par mic_mode)" = "$MIC0" ] && ok "mic_mode $MIC0 comme avant" || arret "mic_mode $(par mic_mode), $MIC0 avant"
		echo "pilote : $(params)"
	fi
	if [ "$MARCHE" = M3 ]; then
		local T2
		T2=$(date +%s)
		# déjà relancé (l'essai arrêté de lui-même : son ExecStopPost) : son
		# « modem en ligne » est depuis le début de la marche
		if systemctl is-active -q "$ORIG"; then T2=$T0; else sudo -n systemctl start "$ORIG" 2>&1; fi
		sleep 2
		echo "$ORIG : $(systemctl is-active "$ORIG")"
		en_ligne "$ORIG" "$T2" && ok "modem en ligne (zmodemd de l'image)" || arret "zmodemd de l'image : modem pas en ligne en 150 s"
		inscription "zmodemd de l'image"
		etat_modem
		journalctl -b --no-pager -o short-precise -u "$ORIG" --since '-3 min' 2>&1 | tail -n 20
	fi
	[ -n "${GARDE:-}" ] && kill "$GARDE" 2>/dev/null
	rm -rf -- "${SHM:?}"
	sudo -n rm -rf -- "${E:?}" 2>&1
	[ ! -e "$E" ] && [ ! -e "$SHM" ] && ok "/run/zseance-son et /dev/shm/zseance-son retirés" || arret "dossier de séance encore là"
	echo "== resultat $MARCHE : $([ "$ARRETS" = 0 ] && echo CONFORME || echo ARRET)"
}

principal() {
	section "séance du son des appels, marche ${MARCHE:-?}"
	date '+%F %T'; uname -r -v
	grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release
	case $MARCHE in M1|M2|M3) ;; *) arret "MARCHE « $MARCHE » : M1, M2 ou M3"; return ;; esac
	# -- contrôles, rien écrit
	sudo -n true 2>/dev/null || { arret "sudo n'est pas ouvert (releve-systeme.ps1 -Sudo)"; return; }
	case " $(uname -v) " in *" #114 "*) ok "BOOT #114" ;; *) arret "pas le BOOT #114"; return ;; esac
	[ -e "$P/seance_son" ] && [ -e "$P/call_mode" ] && [ -e "$P/vss_cp" ] ||
		{ arret "le pilote chargé n'a pas seance_son, call_mode et vss_cp (pas celui de la 0.5.3)"; return; }
	cles N 0 0 || return
	[ "$(par call)" = 0 ] && [ "$(par call_sim)" = N ] || { arret "un appel du pilote est en cours (call, call_sim)"; return; }
	[ ! -e "$E" ] || { arret "$E existe déjà (séance précédente pas finie ? redémarrer)"; return; }
	MIC0=$(par mic_mode)
	local b
	b=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)
	[ "${b:-0}" -ge 30 ] && ok "batterie $b %" || { arret "batterie ${b:-?} % (30 % au moins)"; return; }
	echo "pilote : $(params)"
	echo "modem : $(etat_modem)"
	MODPROBE=$(command -v modprobe)
	[ -x "$MODPROBE" ] || { arret "modprobe introuvable"; return; }
	if [ "$MARCHE" = M3 ]; then
		systemctl is-active -q "$ORIG" || { arret "$ORIG pas actif"; return; }
		grep -qx 'call=idle' "$ST" || { arret "un appel est en cours"; return; }
		python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import zmodemd as z; z.SonDAppel.etape_ipc; z.SonDAppel.etape_abox' "$ZLIB" 2>/dev/null ||
			{ arret "le zmodemd installé n'a pas SonDAppel"; return; }
		ok "zmodemd installé : SonDAppel présent"
	fi
	garde_sudo
	trap remise EXIT INT TERM HUP
	sudo -n install -d -m 700 "$E"
	install -d -m 700 "$SHM"
	T0=$(date +%s)

	case $MARCHE in
	M1)
		section "M1 : vss_cp, ce que fera M2 (rien fait ici)"
		echo "vss_cp=1 n'a pas de simulation dans le pilote : au chargement, avec seance_son=1, il projette"
		echo "  IOVA 0xa0000000 -> 0xf7800000, 8 Mio (le VSS du CP) et IOVA 0xa1000000 -> 0xfb700000, 2 Mio"
		echo "  (ses paramètres), puis écrit 0 dans le mot 0xf7f00000 (la marque du VSS, 0x700000 plus loin)."
		echo "  M1 charge donc vss_cp=0 : rien de cela n'est fait."
		sudo -n grep -iE 'f[0-9a-f]{7}-.*(modem|reserved|shm)' /proc/iomem 2>/dev/null | sed 's/^ */iomem : /' | head -n 6
		section "M1 : S1 à S10, simulés par le zmodemd installé (hors ligne, sans modem)"
		simulation_zmodemd 2>&1
		section "M1 : pilote rechargé avec seance_son=1 vss_cp=0 call_mode=1"
		CHARGE=1
		recharge "seance_son=1 vss_cp=0 call_mode=1" || { arret "rechargement en échec"; return; }
		cles Y 0 1 || return
		noyau "$T0" | grep -q 'VSS from the CP' && arret "le VSS du CP a été projeté" || ok "VSS du CP pas projeté (stand-ins)"
		section "M1 : S2, S3, S10 côté pilote (call_mode=1 : journalisés, rien envoyé)"
		local T1 v
		T1=$(date +%s)
		for v in "call_speaker 0" "call 1" "call 0" "call_speaker 1" "call 1" "call 0" "call_speaker 0"; do
			set -- $v
			echo "$2" | sudo -n tee "$P/$1" >/dev/null && echo "écrit $1=$2" || echo "$1=$2 refusé"
			sleep 1
		done
		[ "$(par call)" = 0 ] && ok "call_on resté à 0 (simulation)" || arret "call=$(par call)"
		sleep 1
		noyau "$T1" 120
		;;
	M2)
		sons "avant, pilote de l'image"
		section "M2 : pilote rechargé avec seance_son=1 vss_cp=1 call_mode=0 (réel, sans appel)"
		CHARGE=1
		recharge "seance_son=1 vss_cp=1 call_mode=0" || { arret "rechargement en échec"; return; }
		cles Y 1 0 || return
		noyau "$T0" | grep -E 'VSS|vss|refused|error|failed' | tail -n 10
		noyau "$T0" | grep -q 'VSS from the CP at 0xf7800000' && ok "VSS du CP projeté" || arret "pas de « VSS from the CP » au journal"
		noyau "$T0" | grep -q 'VSS mark was .*cleared (probe)' && ok "marque du VSS remise à zéro (probe)" || arret "pas de remise à zéro de la marque"
		echo "call_diag : $(cat "$P/call_diag" 2>&1)"
		sons "après, vss_cp=1"
		noyau "$T0" 40
		;;
	M3)
		section "M3 : zmodemd de l'image arrêté"
		sudo -n systemctl stop "$ORIG" 2>&1
		echo "$ORIG : $(systemctl is-active "$ORIG")"
		section "M3 : pilote rechargé avec seance_son=1 vss_cp=1 call_mode=2"
		CHARGE=1
		recharge "seance_son=1 vss_cp=1 call_mode=2" || { arret "rechargement en échec"; return; }
		cles Y 1 2 || return
		noyau "$T0" | grep -q 'VSS from the CP at 0xf7800000' && ok "VSS du CP projeté" || { arret "VSS du CP pas projeté"; return; }
		section "M3 : zmodemd de la séance, depuis /run (rien sur le disque)"
		sudo -n install -d -m 700 "$E/zmodemd"
		sudo -n cp -a /var/lib/zmodem "$E/zmodemd/etat"
		essai_py
		local T1
		T1=$(date +%s)
		sudo -n systemd-run --unit="${ESSAI%.service}" --collect -p RuntimeMaxSec=1500 \
			-p "ExecStopPost=/bin/sh -c 'test -e $E/remise || systemctl start --no-block $ORIG'" \
			/usr/bin/python3 -I "$E/zmodemd/essai.py" demon --etat "$E/zmodemd/etat" 2>&1
		en_ligne "$ESSAI" "$T1" && ok "modem en ligne (zmodemd de la séance)" || arret "modem pas en ligne en 150 s"
		sleep 3
		sudo -n journalctl -b --no-pager -o cat -u "$ESSAI" 2>/dev/null | grep -E 'son d appel' | tail -n 5
		noyau "$T1" | grep -q 'VSS mark was .*cleared (START_VSS)' && ok "S1 : ABOX_START_VSS envoyé (marque remise à zéro avant)" ||
			arret "S1 : pas de START_VSS au journal du pilote"
		if inscription "zmodemd de la séance" && systemctl is-active -q "$ESSAI"; then
			etat_modem
			section "M3 : l'appel"
			alerte "APPELLE LE S10 DEPUIS L'IPHONE ET DECROCHE"
			if attend 'call=active' 180; then
				ok "appel décroché (call=active)"
				alerte "PARLEZ DANS LES DEUX SENS, 20 s (ecouteur) ; note qui entend qui"
				local i
				for i in 1 2 3 4; do sleep 5; echo "call_diag : $(cat "$P/call_diag" 2>&1)"; done
				if grep -qx 'call=active' "$ST"; then
					alerte "HAUT-PARLEUR (S8), 15 s : note d'ou sort la voix"
					tube "speaker on"
					for i in 1 2 3; do sleep 5; echo "call_diag : $(cat "$P/call_diag" 2>&1)"; done
				fi
				if grep -qx 'call=active' "$ST"; then
					tube "speaker off"
					alerte "RETOUR A L'ECOUTEUR (S8), 10 s"
					sleep 10
				fi
				if grep -qx 'call=active' "$ST"; then
					alerte "MICRO COUPE (S9), 10 s : PARLE, l'iPhone ne doit RIEN entendre"
					tube "mute on"
					sleep 10
				fi
				if grep -qx 'call=active' "$ST"; then
					tube "mute off"
					alerte "MICRO RETABLI (S9), 10 s : PARLE, l'iPhone doit t'entendre"
					sleep 10
				fi
				alerte "RACCROCHE DEPUIS L'IPHONE"
				if attend 'call=idle' 60; then ok "appel fini (call=idle)"
				else echo "toujours en appel après 60 s : raccroché d'ici"; tube hangup; attend 'call=idle' 15; fi
				sleep 3
				[ "$(par call)" = 0 ] && ok "S10 : call=0 au pilote" || arret "pilote : call=$(par call) après l'appel"
			else
				arret "pas d'appel décroché en 180 s"; etat_modem
			fi
		else
			arret "zmodemd de la séance : pas inscrit home en 300 s, ou arrêté ($(systemctl is-active "$ESSAI" 2>/dev/null))"
			etat_modem
		fi
		section "M3 : journal du zmodemd de la séance"
		sudo -n journalctl -b --no-pager -o short-precise -u "$ESSAI" 2>&1 | grep -vE ' (<-|->) (SMS|SEC|NET|MISC|GPRS) ' | tail -n 200
		section "M3 : journal du pilote pendant l'essai"
		noyau "$T1" 150
		;;
	esac
}

RECHARGES=0 CHARGE=0 MIC0='' GARDE=''
principal </dev/null 2>&1 | masque
echo "$F"
