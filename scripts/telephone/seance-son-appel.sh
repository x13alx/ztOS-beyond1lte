#!/bin/bash
# Séance du son des appels (règle 11), en quatre marches lancées une à une,
# sur le BOOT #114 (M1 à M3) ou sur un BOOT de la 0.6 dont le pilote a les
# voies de l'appel (call_voies ; M1 à M4). Écrit pour ztOS beyond1lte,
# 2026-12-13, branche 053-seance-son-appel ; complété le 2026-12-14 (0.6,
# shell 14, branche 06-s14-son) : M4 (gain du micro en appel), un seul code
# PIN par marche (la remise ne relance plus le modem : on redémarre).
# Procédure, écritures et sources : docs/seances/seance-son-appel-053.md.
# Envoyé par
#   scripts/releve-systeme.ps1 -Sudo -Script seance-son-appel.sh -Entete MARCHE=M1|M2|M3|M4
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
#      réel pendant un appel de l'iPhone vers le S10. Depuis le 2026-12-15
#      (M3 simple) : cinq états, un à la fois, annoncés (« ETAT n SUR 5 ») :
#      écouteur, haut-parleur (20 s), écouteur de nouveau, micro ouvert,
#      micro coupé ; après chacun, une ou deux questions oui/non (Q1 à Q7).
#      RIEN N'AVANCE SANS LA REPONSE : le shell 1 écrit la réponse de x13alx,
#      une ligne « Q3 O » ou « Q3 N », dans /dev/shm/zseance-son.reponse.
#      Seul le script change la sortie et le micro ; x13alx ne touche pas l'écran.
#  M4  (pilote de la 0.6 seulement : call_voies) comme M3, puis quatre appels
#      de 20 s : le ton du codec à la place des micros (mic_tone=1), les
#      micros à +6 dB (mic_gain=12), à +10 dB (20, Samsung au combiné), puis
#      en haut-parleur à 0 dB (mic_gain_hp=0, Samsung).
# Fin de chaque marche, quoi qu'il arrive (trap) : pilote rechargé SANS clé
# par zson-b1lte charger (comme au démarrage), PipeWire relancé,
# /run/zseance-son retiré. M3 et M4 : le zmodemd de l'image n'est PAS
# relancé (le CP redémarrerait : un second code PIN) ; le script demande de
# REDÉMARRER LE TÉLÉPHONE, et l'état de fin est celui d'un démarrage
# ordinaire. Rien n'est écrit sur le disque (l'état de zson-b1lte et la copie de l'état du modem vont dans /run).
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
# question ID ATTENDU TEXTE (2026-12-15, M3 simple pour x13alx) : une question
# oui/non ; RIEN N'AVANCE SANS SA REPONSE. Le shell 1 l'écrit, telle que x13alx
# l'a donnée, dans $REP : une ligne « ID O » ou « ID N ». Redite toutes les
# 30 s ; 10 min sans réponse : la marche s'arrête, et le dit. ATTENDU O, N,
# ou - (pas d'attendu) : un écart est écrit « ECART reponse … ».
REP=/dev/shm/zseance-son.reponse
REPONSES= ECARTS=
question() {
	local i r
	rm -f "$REP" 2>/dev/null
	alerte "QUESTION $1 : $3 ? REPONDS O OU N"
	for i in $(seq 600); do
		r=$(sed -n "s/^$1 \([ONon]\)[[:space:]]*\$/\1/p" "$REP" 2>/dev/null | tail -n 1 | tr on ON)
		if [ -n "$r" ]; then
			rm -f "$REP" 2>/dev/null
			REPONSES="$REPONSES $1=$r"
			if [ "$2" = - ] || [ "$r" = "$2" ]; then echo "reponse $1 : $r (attendu $2) : $3"
			else echo "ECART reponse $1 : $r (attendu $2) : $3"; ECARTS="$ECARTS $1"; fi
			return 0
		fi
		[ $((i % 30)) = 0 ] && alerte "QUESTION $1, TOUJOURS EN ATTENTE : $3 ? REPONDS O OU N"
		# 3 h 45 (forme de x13alx) : rien ne presse ; pendant un appel, la mesure se
		# fait pendant qu'il écoute (call_diag toutes les 2 s, 15 au plus)
		[ -n "${QDIAG:-}" ] && [ $((i % 2)) = 0 ] && [ "$i" -le 30 ] && echo "call_diag : $(cat "$P/call_diag" 2>&1)"
		sleep 1
	done
	alerte "PAS DE REPONSE A LA QUESTION $1 EN 10 MIN : LA MARCHE S'ARRETE, NE FAIS PLUS RIEN"
	arret "pas de réponse à $1 en 600 s"
	return 1
}
# etat N TOTAL NOM CONSIGNE : un seul état à la fois, annoncé en clair
etat() { alerte "ETAT $1 SUR $2 : $3. $4"; }
ok() { echo "ok  $*"; }
arret() { echo "ARRET $*"; ARRETS=1; }
par() { sudo -n cat "$P/$1" 2>/dev/null | tr -d '\n'; }
params() {
	local n
	for n in seance_son vss_cp call_mode call_voies call call_sim call_speaker call_amp_mask mic mic_mode mic_gain mic_gain_hp mic_tone call_rate call_period dsp_state vol_cap; do
		printf '%s=%s ' "$n" "$(par "$n")"
	done
	echo
}
noyau() {	# les lignes du pilote et de zson-b1lte depuis $1 (secondes) ; $2 : les N dernières
	# 2026-12-15 (défaut vu par le shell 1 en M2) : sans $2, TOUTES les lignes.
	# Les recherches (« VSS from the CP », la marque) ne passent pas de $2 : le
	# rechargement des deux amplis écrit ~75 lignes après la projection, et
	# une fenêtre de 80 la faisait sortir du champ (M2 dite en ARRET à tort).
	if [ -n "${2:-}" ]; then
		sudo -n journalctl -k -b --no-pager -o short-precise --since "@$1" 2>/dev/null |
			grep -E 'snd-zrn-abox-b1lte|zson-b1lte' | tail -n "$2"
	else
		sudo -n journalctl -k -b --no-pager -o short-precise --since "@$1" 2>/dev/null |
			grep -E 'snd-zrn-abox-b1lte|zson-b1lte'
	fi
}
etat_modem() { grep -E '^(modem|sim|registered|tech|call)=' "$ST" 2>/dev/null | tr '\n' ' '; echo; }
attend() {	# attend « clé=valeur » (motif étendu) dans l'état du modem, $2 s au plus
	local i
	for i in $(seq "$2"); do grep -qxE "$1" "$ST" 2>/dev/null && return 0; sleep 1; done
	return 1
}
en_ligne() {	# en_ligne UNITÉ DEPUIS : « modem en ligne » dans le journal de
	# l'unité depuis DEPUIS (l'état publié par le zmodemd précédent reste
	# jusqu'au premier état du nouveau : il ne prouve rien), 150 s au plus.
	# 2026-12-15 (M3 du 15 à 3 h 15) : l'unité morte, on le dit tout de suite,
	# avec sa dernière ligne, au lieu d'attendre 150 s en silence
	local i s
	for i in $(seq 150); do
		sudo -n journalctl -b --no-pager -o cat -u "$1" --since "@$2" 2>/dev/null | grep -q 'modem en ligne' && return 0
		s=$(systemctl is-active "$1" 2>/dev/null)
		if [ "$i" -gt 2 ] && [ "$s" != active ] && [ "$s" != activating ]; then
			echo "$1 : arrêté ($s) après $i s ; sa dernière ligne :"
			sudo -n journalctl -b --no-pager -o cat -u "$1" --since "@$2" 2>/dev/null | grep -v '^$' | tail -n 3
			return 1
		fi
		sleep 1
	done
	return 1
}
# attend_geste MOTIF SECONDES ALERTE [SI_RIEN] : un geste de x13alx attendu (2026-12-15,
# alertes de M3) : l'alerte au début, REDITE toutes les 30 s tant que le geste
# ne vient pas, et une fin dite si le délai passe (SI_RIEN, sinon l'arrêt)
attend_geste() {
	local i fin="RIEN VU EN $2 s ($3) : LA MARCHE S'ARRETE, NE FAIS PLUS RIEN"
	alerte "$3"
	for i in $(seq "$2"); do
		grep -qxE "$1" "$ST" 2>/dev/null && return 0
		[ $((i % 30)) = 0 ] && [ "$i" -lt "$2" ] && alerte "TOUJOURS EN ATTENTE, $(($2 - i)) s : $3"
		sleep 1
	done
	[ -n "${4:-}" ] && fin=$4
	alerte "$fin"
	return 1
}
inscription() {	# $1 : qui ; inscrit « home » en 300 s au plus. Le code PIN :
	# une alerte dès « sim=pin », puis l'état est attendu (« sim=ready »), pas
	# un délai ; le code est tapé sur le téléphone (page du PIN), jamais ici
	local i dit= pret=
	for i in $(seq 300); do
		grep -qx 'registered=home' "$ST" 2>/dev/null && { echo "$1 : inscrit home après $i s"; return 0; }
		if grep -qx 'sim=pin' "$ST" 2>/dev/null; then
			# redite toutes les 30 s tant que la carte attend le code
			if [ -z "$dit" ] || [ $((i - dit)) -ge 30 ]; then
				alerte "TAPE LE CODE PIN SUR LE TELEPHONE ($1)"; dit=$i
			fi
		fi
		if [ -z "$pret" ] && grep -qx 'sim=ready' "$ST" 2>/dev/null; then
			echo "$1 : carte prête (sim=ready) après $i s"; pret=1
		fi
		sleep 1
	done
	echo "$1 : pas inscrit home en 300 s (carte : $(grep -E '^sim=' "$ST" 2>/dev/null))"
	return 1
}
ecrit() {	# ecrit PARAMÈTRE VALEUR : un paramètre du pilote, relu
	if echo "$2" | sudo -n tee "$P/$1" >/dev/null 2>&1; then echo "écrit $1=$2 (relu : $(par "$1"))"
	else echo "$1=$2 refusé par le pilote"; return 1; fi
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
	# 2026-12-15, 3 h 45 (forme de x13alx) : l'état annoncé, un geste, la
	# question ; le bip ne part qu'après « O, prêt », rien ne presse
	local q
	case $1 in avant*) q=avant ;; *) q=apres ;; esac
	etat 1 3 "UN BIP DE 3 s VA SORTIR EN BAS DU S10 ($1)" "APPROCHE-TOI DU BAS DU S10"
	question "M2-$q-1" - "ES-TU PRET (O : le bip part)" || return 1
	(sleep 1.5; echo "pendant le bip : dsp_state $(par dsp_state)") & c=$!
	timeout 10 pw-play --target zrn-speakers "$SHM/droite.wav" 2>&1; echo "pw-play haut-parleur : code $?"
	wait "$c"
	question "M2-$q-2" O "AS-TU ENTENDU LE BIP EN BAS DU S10" || return 1
	etat 2 3 "UN BIP DE 3 s VA SORTIR A L'ECOUTEUR DU S10, EN HAUT ($1)" "COLLE LE HAUT DU S10 A TON OREILLE"
	question "M2-$q-3" - "ES-TU PRET (O : le bip part)" || return 1
	(sleep 1.5; echo "pendant le bip : dsp_state $(par dsp_state)") & c=$!
	timeout 10 pw-play --target zrn-ecouteur "$SHM/mono.wav" 2>&1; echo "pw-play écouteur : code $?"
	wait "$c"
	question "M2-$q-4" O "AS-TU ENTENDU LE BIP EN HAUT, A L'OREILLE" || return 1
	if timeout 10 pw-dump 2>/dev/null | grep -q '"node.name": "zrn-micros"'; then
		etat 3 3 "LE S10 VA T'ECOUTER 5 s ($1)" "PARLE NORMALEMENT, A 30 cm DU BAS DU S10, DES QUE TU AS REPONDU"
		question "M2-$q-5" - "ES-TU PRET (O : l'ecoute part, parle 5 s)" || return 1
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
}

# ---- S1 à S10 simulés par le zmodemd installé, hors ligne (M1)
simulation_zmodemd() {
	python3 -I - "$ZLIB" <<-'PY'
	import sys, types
	sys.path.insert(0, sys.argv[1])
	import zmodemd as zd
	# 0.6 : le SonDAppel du shell 15 passe en RÉEL quand le pilote a
	# call_libre ; ici, simulation forcée, et un dossier du pilote qui
	# n'existe pas (rien ne peut y être écrit). oreille : appelée par la
	# commande « speaker » depuis la 0.6 (proximité).
	zd.Reglages.son_d_appel = 'simulation'
	d = types.SimpleNamespace(commandes={}, journal=lambda t: print('  ' + t, flush=True),
	                          oreille=types.SimpleNamespace(suit=lambda: None))
	s = zd.SonDAppel(d, '/run/zseance-son/pas-de-pilote')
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


	def init(self, d, abox=zd.PARAMETRES_ABOX, *autres, **nommes):
	    # l'installé dit « reel refuse » s'il le voit à sa création : posé après.
	    # 2026-12-15 (M3 du 15 à 3 h 15, zmodemd mort au lancement) : les
	    # arguments que le zmodemd installé ajoute (zson_bt, …) sont passés tels quels
	    zd.Reglages.son_d_appel = 'simulation'
	    _init(self, d, abox, *autres, **nommes)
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

# ---- M3 et M4 : le zmodemd de l'image arrêté, le pilote en réel, le zmodemd
# de la séance lancé ; rend 0 quand le téléphone est inscrit (un code PIN)
prepare_appel() {
	APPEL=1
	section "$MARCHE : zmodemd de l'image arrêté"
	sudo -n systemctl stop "$ORIG" 2>&1
	echo "$ORIG : $(systemctl is-active "$ORIG")"
	section "$MARCHE : pilote rechargé avec seance_son=1 vss_cp=1 call_mode=2$VOIES"
	CHARGE=1
	recharge "seance_son=1 vss_cp=1 call_mode=2$VOIES" || { arret "rechargement en échec"; return 1; }
	cles Y 1 2 || return 1
	noyau "$T0" | grep -q 'VSS from the CP at 0xf7800000' && ok "VSS du CP projeté" || { arret "VSS du CP pas projeté"; return 1; }
	section "$MARCHE : zmodemd de la séance, depuis /run (rien sur le disque)"
	sudo -n install -d -m 700 "$E/zmodemd"
	sudo -n cp -a /var/lib/zmodem "$E/zmodemd/etat"
	essai_py
	T1=$(date +%s)
	sudo -n systemd-run --unit="${ESSAI%.service}" --collect -p RuntimeMaxSec=1500 \
		-p "ExecStopPost=/bin/sh -c 'test -e $E/remise || systemctl start --no-block $ORIG'" \
		/usr/bin/python3 -I "$E/zmodemd/essai.py" demon --etat "$E/zmodemd/etat" 2>&1
	alerte "ATTENDS : LE MODEM DE LA SEANCE DEMARRE (2 MIN 30 AU PLUS), RIEN A FAIRE"
	if en_ligne "$ESSAI" "$T1"; then
		ok "modem en ligne (zmodemd de la séance)"
	else
		arret "modem pas en ligne (zmodemd de la séance arrêté, ou 150 s passées)"
		alerte "ARRET : LE MODEM DE LA SEANCE N'A PAS DEMARRE, LA MARCHE S'ARRETE, NE FAIS RIEN"
		return 1
	fi
	sleep 3
	sudo -n journalctl -b --no-pager -o cat -u "$ESSAI" 2>/dev/null | grep -E 'son d appel' | tail -n 5
	noyau "$T1" | grep -q 'VSS mark was .*cleared (START_VSS)' && ok "S1 : ABOX_START_VSS envoyé (marque remise à zéro avant)" ||
		arret "S1 : pas de START_VSS au journal du pilote"
	if inscription "zmodemd de la séance" && systemctl is-active -q "$ESSAI"; then
		etat_modem
		return 0
	fi
	arret "zmodemd de la séance : pas inscrit home en 300 s, ou arrêté ($(systemctl is-active "$ESSAI" 2>/dev/null))"
	etat_modem
	return 1
}
journaux_appel() {
	section "$MARCHE : journal du zmodemd de la séance"
	sudo -n journalctl -b --no-pager -o short-precise -u "$ESSAI" 2>&1 | grep -vE ' (<-|->) (SMS|SEC|NET|MISC|GPRS) ' | tail -n 200
	section "$MARCHE : journal du pilote pendant l'essai"
	noyau "$T1" 200
}
# ---- M3 simple (2026-12-15) : les états de l'appel, un à la fois
diag() {	# diag N : N lectures de call_diag, toutes les 2 s
	local i
	for i in $(seq "$1"); do sleep 2; echo "call_diag : $(cat "$P/call_diag" 2>&1)"; done
}
en_appel() {	# l'appel tient encore ; sinon dit, en alerte, et la suite est sautée
	grep -qx 'call=active' "$ST" 2>/dev/null && return 0
	arret "l'appel s'est fini avant la fin des états"
	alerte "L'APPEL S'EST FINI : LES ETATS QUI RESTENT SONT SAUTES, NE FAIS RIEN"
	return 1
}
m3_simple() {
	local micros nb_etats=5
	micros=$(par mic)
	echo "micros du S10 dans l'appel : mic=$micros ($( [ "$micros" = 1 ] && echo allumés || echo 'pas allumés : la voie montante est le remplaçant, ce que le S10 reçoit'))"
	# 3 h 45 (forme de x13alx, toutes les séances) : chaque étape annonce l'état
	# attendu, demande UN geste, puis pose la question ; rien n'avance sans la
	# réponse, aucun délai ne presse ; la mesure (call_diag) se fait pendant
	# la question (QDIAG)
	local QDIAG=1
	# 1. l'écouteur
	en_appel || return 0
	tube "speaker off"
	etat 1 $nb_etats "LE SON DOIT SORTIR A L'ECOUTEUR DU S10 (en haut)" "PARLE DANS L'IPHONE, LE HAUT DU S10 CONTRE TON OREILLE"
	question Q1 O "ENTENDS-TU TA VOIX DANS L'ECOUTEUR DU S10, EN HAUT" || return 0
	question Q2 O "LE BAS DU S10 RESTE-T-IL MUET" || return 0
	# 2. le haut-parleur (M3 de 3 h 31 : coupé après 5 à 10 s) : tient-il ?
	en_appel || return 0
	tube "speaker on"
	etat 2 $nb_etats "LE SON DOIT SORTIR EN BAS DU S10 (haut-parleur)" "PARLE DANS L'IPHONE, LE S10 POSE SUR LA TABLE"
	question Q3 O "ENTENDS-TU TA VOIX EN BAS DU S10" || return 0
	question Q4 O "CONTINUE A PARLER 20 s A LA MONTRE DU PC : LE SON TIENT-IL, SANS COUPURE" || return 0
	# 3. retour à l'écouteur
	en_appel || return 0
	tube "speaker off"
	etat 3 $nb_etats "LE SON DOIT REVENIR A L'ECOUTEUR DU S10 (en haut)" "PARLE DANS L'IPHONE, LE HAUT DU S10 CONTRE TON OREILLE"
	question Q5 O "ENTENDS-TU TA VOIX EN HAUT, ET PLUS EN BAS" || return 0
	# 4 et 5. le micro et son coupe-micro. Sans micros, le S10 renvoie ce qu'il
	# reçoit (le remplaçant) : l'iPhone entend son propre écho, et c'est cet
	# écho que le coupe-micro doit faire taire
	if [ "$micros" = 1 ]; then
		en_appel || return 0
		tube "mute off"
		etat 4 $nb_etats "LE MICRO DU S10 EST OUVERT" "PARLE DANS LE BAS DU S10, A 30 cm"
		question Q6 O "L'IPHONE T'ENTEND-IL" || return 0
		en_appel || return 0
		tube "mute on"
		etat 5 $nb_etats "LE MICRO DU S10 EST COUPE" "PARLE DANS LE BAS DU S10, A 30 cm"
		question Q7 N "L'IPHONE T'ENTEND-IL" || return 0
	else
		en_appel || return 0
		tube "mute off"
		etat 4 $nb_etats "LE MICRO DU S10 EST OUVERT (sans micros, le S10 te renvoie ta voix)" "PARLE DANS L'IPHONE, LE S10 LOIN DE TOI"
		question Q6 - "T'ENTENDS-TU EN ECHO DANS L'IPHONE" || return 0
		en_appel || return 0
		tube "mute on"
		etat 5 $nb_etats "LE MICRO DU S10 EST COUPE (l'echo doit disparaitre)" "PARLE DANS L'IPHONE, LE S10 LOIN DE TOI"
		question Q7 N "T'ENTENDS-TU EN ECHO DANS L'IPHONE" || return 0
	fi
	tube "mute off"
	echo "== reponses de M3 :$REPONSES"
}

# ---- un appel de M4 : appel_m4 N TITRE ETAT GESTE ATTENDU QUESTION ;
# call_diag pendant la question (2026-12-15, forme de x13alx)
appel_m4() {
	local i t
	t=$(date +%s)
	section "M4, appel $1 sur 4 : $2"
	echo "pilote : $(params)"
	if ! attend_geste 'call=active' 180 "APPEL $1 SUR 4 ($2) : APPELLE LE S10 DEPUIS L'IPHONE ET DECROCHE"; then
		arret "appel $1 : pas décroché en 180 s"; etat_modem; return 1
	fi
	ok "appel $1 décroché (call=active)"
	sleep 2
	echo "micros : mic=$(par mic) ; $(noyau "$t" 200 | grep -E 'codec mics on|mic on' | tail -n 2 | sed 's/.*snd-zrn-abox-b1lte: //' | tr '\n' ' ')"
	# 3 h 45 (forme de x13alx) : l'état annoncé, un geste, une question ; la
	# mesure pendant la question, rien ne presse
	etat "$1" 4 "$3" "$4"
	QDIAG=1 question "M4-$1" "$5" "$6" || return 1
	if attend_geste 'call=idle' 600 "RACCROCHE DEPUIS L'IPHONE (appel $1)" \
		"PAS RACCROCHE EN 10 MIN : LE S10 RACCROCHE LUI-MEME (appel $1), NE FAIS RIEN"; then ok "appel $1 fini (call=idle)"
	else echo "toujours en appel après 60 s : raccroché d'ici"; tube hangup; attend 'call=idle' 15; fi
	sleep 3
	[ "$(par call)" = 0 ] && ok "appel $1 : call=0 au pilote" || { arret "pilote : call=$(par call) après l'appel $1"; return 1; }
	[ "$(par mic)" = 0 ] && ok "appel $1 : micros rendus (mic=0)" || { arret "pilote : mic=$(par mic) après l'appel $1"; return 1; }
}

remise() {
	trap - EXIT INT TERM HUP
	section "remise de l'état d'origine"
	if [ "$APPEL" = 1 ]; then
		sudo -n touch "$E/remise"	# l'ExecStopPost de l'essai ne relance pas l'original
		sudo -n systemctl stop "$ESSAI" 2>/dev/null
		echo "zmodemd de la séance : $(systemctl is-active "$ESSAI" 2>/dev/null)"
	fi
	if [ "$CHARGE" = 1 ]; then
		if recharge ""; then
			# shellcheck disable=SC2086
			cles $D0 && ok "pilote rechargé comme au démarrage ($D0)"
		else
			arret "pilote pas rechargé : REDEMARRE LE TELEPHONE (appui long), rien n'est gardé"
			alerte "ARRET : REDEMARRE LE TELEPHONE (appui long sur marche/arret)"
		fi
		[ "$(par mic_mode)" = "$MIC0" ] && ok "mic_mode $MIC0 comme avant" || arret "mic_mode $(par mic_mode), $MIC0 avant"
		echo "pilote : $(params)"
	fi
	if [ "$APPEL" = 1 ]; then
		# Le zmodemd de l'image n'est PAS relancé : le CP redémarrerait et
		# demanderait le code PIN une seconde fois. Le téléphone est redémarré
		# par x13alx ; d'ici là, pas de modem. (Si le zmodemd de la séance s'est
		# arrêté de lui-même, son ExecStopPost a déjà relancé l'original : dit.)
		echo "$ORIG : $(systemctl is-active "$ORIG" 2>/dev/null) (pas relancé par la remise)"
		echo "modem : $(etat_modem)"
		alerte "MARCHE FINIE : REDEMARRE LE TELEPHONE (menu marche/arret), un seul code PIN au retour"
	fi
	[ -n "${GARDE:-}" ] && kill "$GARDE" 2>/dev/null
	rm -rf -- "${SHM:?}"
	rm -f -- "${REP:?}" 2>/dev/null
	sudo -n rm -rf -- "${E:?}" 2>&1
	[ ! -e "$E" ] && [ ! -e "$SHM" ] && ok "/run/zseance-son et /dev/shm/zseance-son retirés" || arret "dossier de séance encore là"
	# 2026-12-15 : une réponse de x13alx qui n'est pas l'attendue est un écart
	# (la marche est allée au bout, mais le son n'est pas celui voulu)
	echo "== resultat $MARCHE : $([ "$ARRETS" != 0 ] && echo ARRET || { case $REPONSES in *=*) [ -z "$ECARTS" ] && echo CONFORME || echo "ECART (reponses :$ECARTS)" ;; *) echo CONFORME ;; esac; })"
}

principal() {
	section "séance du son des appels, marche ${MARCHE:-?}"
	date '+%F %T'; uname -r -v
	grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release
	case $MARCHE in M1|M2|M3|M4) ;; *) arret "MARCHE « $MARCHE » : M1, M2, M3 ou M4"; return ;; esac
	# -- contrôles, rien écrit
	sudo -n true 2>/dev/null || { arret "sudo n'est pas ouvert (releve-systeme.ps1 -Sudo)"; return; }
	# le BOOT #114 (0.5.3 : M1 à M3, sans les voies de l'appel), ou un BOOT
	# de la 0.6 reconnu à son pilote (call_voies)
	if [ -e "$P/call_voies" ]; then
		ok "BOOT $(uname -v | cut -d' ' -f1) : pilote de la 0.6 (call_voies)"
		# 0.6 (lot 5, décision de x13alx) : le son des appels est allumé par
		# défaut : départ « N 1 2 » (allumé) ou « N 0 0 » (coupé, retenu)
		echo "son des appels à ce démarrage (zson-b1lte) : $(cat /run/zson-b1lte.appel 2>/dev/null || echo inconnu)"
		D0="N $(par vss_cp) $(par call_mode)"
		case "$D0 $(par call_libre) $(par call_voies)" in
		"N 1 2 Y 1"|"N 0 0 N 0") ok "départ : seance_son, vss_cp, call_mode = $D0 (call_libre $(par call_libre), call_voies $(par call_voies))" ;;
		*) arret "départ inattendu : $D0, call_libre $(par call_libre), call_voies $(par call_voies) (N 1 2 Y 1 ou N 0 0 N 0)"; return ;;
		esac
		VOIES=' call_voies=1'
	else
		case " $(uname -v) " in *" #114 "*) ok "BOOT #114" ;; *) arret "ni le BOOT #114 ni un pilote avec call_voies"; return ;; esac
		echo "pilote du #114 : PAS de voies de l'appel (micros, NSRC0/1, RDMA4 vers le mixeur) :"
		echo "  aucun son n'est attendu à l'écouteur ni chez le correspondant ; M3 mesure le reste (fiche, « À savoir »)"
	fi
	[ -e "$P/seance_son" ] && [ -e "$P/call_mode" ] && [ -e "$P/vss_cp" ] ||
		{ arret "le pilote chargé n'a pas seance_son, call_mode et vss_cp (pas celui de la 0.5.3)"; return; }
	# shellcheck disable=SC2086	# trois mots
	cles $D0 || return
	[ "$(par call)" = 0 ] && [ "$(par call_sim)" = N ] || { arret "un appel du pilote est en cours (call, call_sim)"; return; }
	[ ! -e "$E" ] || { arret "$E existe déjà (séance précédente pas finie ? redémarrer)"; return; }
	MIC0=$(par mic_mode)
	local b
	# la jauge du noyau (max170xx_battery, #114), sinon celle de zbatt-pub
	# (remarque du shell 1 : M1 s'arrêtait sur le #114)
	b=
	for f in /sys/class/power_supply/max170xx_battery/capacity /sys/class/power_supply/battery/capacity; do
		b=$(cat "$f" 2>/dev/null) && [ -n "$b" ] && break
	done
	[ "${b:-0}" -ge 30 ] && ok "batterie $b %" || { arret "batterie ${b:-?} % (30 % au moins)"; return; }
	echo "pilote : $(params)"
	echo "modem : $(etat_modem)"
	MODPROBE=$(command -v modprobe)
	[ -x "$MODPROBE" ] || { arret "modprobe introuvable"; return; }
	if [ "$MARCHE" = M4 ]; then
		[ -n "$VOIES" ] && [ -e "$P/mic_gain_hp" ] ||
			{ arret "M4 demande le pilote de la 0.6 (call_voies, mic_gain_hp) : sans les voies, les micros n'atteignent pas l'appel"; return; }
		[ "$MIC0" = 3 ] || { arret "mic_mode=$MIC0 : M4 demande les micros en réel (3)"; return; }
	fi
	if [ "$MARCHE" = M3 ] || [ "$MARCHE" = M4 ]; then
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
		section "M1 : pilote rechargé avec seance_son=1 vss_cp=0 call_mode=1$VOIES"
		CHARGE=1
		recharge "seance_son=1 vss_cp=0 call_mode=1$VOIES" || { arret "rechargement en échec"; return; }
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
		prepare_appel || { journaux_appel; return; }
		section "M3 : l'appel"
		if systemctl is-active -q "$ESSAI"; then
			# 2026-12-15 (consigne de 3 h 35, M3 « ça fonctionne et ça ne
			# fonctionne pas ») : un seul état à la fois, annoncé ; une question
			# oui/non après chacun, rien n'avance sans la réponse. Seul le script
			# change la sortie et le micro, par des mots explicites (« speaker
			# on », jamais la bascule du bouton) : x13alx ne touche pas l'écran.
			if attend_geste 'call=active' 180 "APPELLE LE S10 DEPUIS L'IPHONE ET DECROCHE. ENSUITE NE TOUCHE PLUS L'ECRAN DU S10 (NI HAUT-PARLEUR, NI MICRO)"; then
				ok "appel décroché (call=active)"
				m3_simple
				if attend_geste 'call=idle' 600 "RACCROCHE DEPUIS L'IPHONE" "PAS RACCROCHE EN 10 MIN : LE S10 RACCROCHE LUI-MEME, NE FAIS RIEN"; then ok "appel fini (call=idle)"
				else echo "toujours en appel après 60 s : raccroché d'ici"; tube hangup; attend 'call=idle' 15; fi
				sleep 3
				[ "$(par call)" = 0 ] && ok "S10 : call=0 au pilote" || arret "pilote : call=$(par call) après l'appel"
			else
				arret "pas d'appel décroché en 180 s"; etat_modem
			fi
		fi
		journaux_appel
		;;
	M4)
		# Le gain du micro en appel (étude 0.6, 1.4 point 3). mic_gain et
		# mic_tone ne sont lus qu'à l'ouverture des micros (call=1 avec
		# call_voies=1) : ils sont écrits entre deux appels. Le pilote rechargé
		# à la remise reprend ses valeurs par défaut.
		prepare_appel || { journaux_appel; return; }
		echo "valeurs de départ : mic_gain=$(par mic_gain) mic_gain_hp=$(par mic_gain_hp) mic_tone=$(par mic_tone)"
		if ecrit mic_tone 1 && ecrit mic_gain 12 &&
			appel_m4 1 "ton du codec, 1 kHz" "L'IPHONE DOIT ENTENDRE UN SON CONTINU (le ton du S10)" "ECOUTE L'IPHONE" O "L'IPHONE FAIT-IL ENTENDRE UN SON CONTINU" &&
			ecrit mic_tone 0 &&
			appel_m4 2 "micros a +6 dB (mic_gain=12, aujourd'hui)" "L'IPHONE DOIT T'ENTENDRE (micros du S10 a +6 dB)" "PARLE NORMALEMENT A L'ECOUTEUR DU S10" O "L'IPHONE T'ENTEND-IL CLAIREMENT" &&
			ecrit mic_gain 20 &&
			appel_m4 3 "micros a +10 dB (mic_gain=20, Samsung)" "L'IPHONE DOIT T'ENTENDRE UN PEU PLUS FORT (+10 dB)" "PARLE PAREIL A L'ECOUTEUR DU S10" O "L'IPHONE T'ENTEND-IL PLUS FORT, SANS SATURER" &&
			ecrit mic_gain 12 && ecrit mic_gain_hp 0 && tube "speaker on" &&
			appel_m4 4 "haut-parleur, micros a 0 dB (mic_gain_hp=0, Samsung)" "LE SON DOIT SORTIR EN BAS DU S10, ET L'IPHONE T'ENTENDRE" "PARLE A 30 cm DU S10 POSE SUR LA TABLE" O "L'IPHONE T'ENTEND-IL, ET LA VOIX DE L'IPHONE SORT-ELLE EN BAS DU S10"; then
			ok "M4 : les quatre appels sont passés"
		fi
		ecrit mic_tone 0
		journaux_appel
		;;
	esac
}

RECHARGES=0 CHARGE=0 APPEL=0 VOIES='' MIC0='' GARDE='' T1=0 D0='N 0 0'
principal </dev/null 2>&1 | masque
echo "$F"
