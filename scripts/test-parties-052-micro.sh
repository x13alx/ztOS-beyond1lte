#!/bin/bash
# test-parties-052-micro.sh : essai à vide de la partie MICRO de la séance
# groupée de la 0.5.2 (scripts/telephone/parties-052/micro/micro.sh), contre
# un faux téléphone : faux paramètres du module du son, faux pw-record (un
# enregistrement fabriqué, au niveau voulu, et les lignes du pilote au
# journal), faux zacpm-b1lte (LDO18M), faux pw-dump, runuser, journalctl,
# systemctl ; l'écran éteint et rallumé par un « x13alx » simulé.
# Écrit pour ztOS beyond1lte, 2026-12-12. Dans WSL (Python) :
#   bash scripts/test-parties-052-micro.sh      Sans root.
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d /tmp/parties-micro.XXXXXX)
nettoie() { [ "${GARDE_ESSAI:-0}" = 1 ] && { echo "essai gardé : $T"; return; }; rm -rf "${T:?}"; }
trap nettoie EXIT
OK=0 KO=0
verifie() { if eval "$2"; then OK=$((OK + 1)); echo "OK $1"; else KO=$((KO + 1)); echo "KO $1"; fi; }

F=$T/faux; mkdir -p "$F"
# pw-record : fabrique l'enregistrement (crête voulue, en dBFS, selon le nom :
# normal, fort, avant, apres), compte l'ouverture, puis la fermeture 1 s après
cat > "$F/pw-record" <<'EOF'
#!/bin/bash
for a in "$@"; do w=$a; done
n=$(basename "$w" .wav); n=${n#partie-micro-}
case $n in normal) c=${FAUX_NORMAL:--16} ;; fort) c=${FAUX_FORT:--4} ;; *) c=${FAUX_AUTRE:--20} ;; esac
python3 -I - "$w" "$c" "${FAUX_DUREE:-2}" <<'PY'
import math, struct, sys, wave
w, c, d = sys.argv[1], float(sys.argv[2]), float(sys.argv[3])
a = min(2**31 - 1, int(2**31 * 10 ** (c / 20)))
f = wave.open(w, 'wb'); f.setnchannels(2); f.setsampwidth(4); f.setframerate(48000)
n = int(48000 * d)
f.writeframes(b''.join(struct.pack('<ii', int(a * math.sin(i / 7.0)), int(a * 0.5 * math.sin(i / 5.0))) for i in range(n)))
f.close()
PY
P=$FAUX_R/sys/module/snd_zrn_abox_b1lte/parameters
echo $(( $(cat "$P/cap_ldo_on") + 1 )) > "$P/cap_ldo_on"
{ echo "snd-zrn-abox-b1lte: capture: /usr/bin/zacpm-b1lte codec on: done (0 ; on x)"
  echo "snd-zrn-abox-b1lte: codec id 6371"
  echo "snd-zrn-abox-b1lte: codec mics on (inputs 0030, AIF1 TX 0003, sysclk 0444, gain +24.0 dB)"; } >> "$FAUX_T/noyau.txt"
[ "${FAUX_SANS_FERMETURE:-0}" = 1 ] && exit 0
( sleep 1; echo $(( $(cat "$P/cap_ldo_off") + 1 )) > "$P/cap_ldo_off"
  echo "snd-zrn-abox-b1lte: capture: /usr/bin/zacpm-b1lte codec off: done (0 ; on x)" >> "$FAUX_T/noyau.txt" ) &
EOF
cat > "$F/zacpm-b1lte" <<'EOF'
#!/bin/sh
case "$1 $2" in
"codec mode") cat "$FAUX_T/mode" ;;
"codec etat") echo "zacpm[on]: LDO17M (0x56, vdd_pmic_codec_1p8 1800 mV) : lu 0xec"
	echo "zacpm[on]: LDO18M (0x57, vdd_codec_1p2 1200 mV) : lu $(cat "$FAUX_T/ldo18") (vsel 40, bits 7:6 = x)" ;;
*) echo "faux zacpm : $*" >&2; exit 2 ;;
esac
EOF
cat > "$F/runuser" <<'EOF'
#!/bin/sh
while [ $# -gt 0 ] && [ "$1" != -- ]; do shift; done; shift
exec "$@"
EOF
cat > "$F/pw-dump" <<'EOF'
#!/bin/sh
[ "${FAUX_SANS_SOURCE:-0}" = 1 ] || echo '      "node.name": "zrn-micros",'
EOF
cat > "$F/journalctl" <<'EOF'
#!/bin/sh
cat "$FAUX_T/noyau.txt" 2>/dev/null
EOF
cat > "$F/systemctl" <<'EOF'
#!/bin/sh
[ "$1" = suspend ] || exit 1
f=$FAUX_R/sys/power/suspend_stats/success
( sleep 1; echo $(( $(cat "$f") + 1 )) > "$f"; echo enabled > "$FAUX_R/sys/class/drm/card0-DSI-1/enabled" ) &
EOF
chmod +x "$F"/*

racine() {	# un téléphone en 0.5.2, micros prêts, écran allumé
	R=$T/r
	rm -rf "${R:?}"
	local P=$R/sys/module/snd_zrn_abox_b1lte/parameters
	mkdir -p "$P" "$R/etc/ztos" "$R/var/lib/ztos" "$R/proc/asound/card0/pcm1c/sub0" "$R/sys/class/drm/card0-DSI-1" "$R/sys/power/suspend_stats" "$T/shm"
	echo 48 > "$P/cap_gain"; echo 12 > "$P/mic_gain"; echo 3 > "$P/mic_mode"
	echo 0 > "$P/cap_ldo_on"; echo 0 > "$P/cap_ldo_off"; echo 0 > "$P/cap_ldo_failed"
	: > "$R/etc/ztos/codec.on"; : > "$R/etc/ztos/micro.on"
	printf '00-00: Speakers : : playback 1\n00-01: Microphones : : capture 1\n' > "$R/proc/asound/pcm"
	echo closed > "$R/proc/asound/card0/pcm1c/sub0/status"
	echo enabled > "$R/sys/class/drm/card0-DSI-1/enabled"
	echo 3 > "$R/sys/power/suspend_stats/success"
	echo on > "$T/mode"; echo 0x28 > "$T/ldo18"; : > "$T/noyau.txt"
}
bash "$ICI/telephone/parties-052/construire-parties.sh" "$T/p" > /dev/null 2>&1
verifie "construire : paquet fait (sans zmodemd ni module : ceux de l image)" '[ -x "$T/p/micro/micro.sh" ] && [ -r "$T/p/micro/niveaux.py" ] && grep -q "ceux de l.image" "$T/p/VERSION-PARTIES"'
S=$T/p/sortie
lance() {	# lance ARGS... : la partie micro, à vide
	FAUX_T=$T FAUX_R=$R PARTIES_ESSAI=1 PARTIES_RACINE=$R PARTIES_CHEMIN=$F:$PATH PARTIES_UID=1000 \
		PARTIES_SHM=$T/shm PARTIES_SECONDES=2 PARTIES_SECONDES_VEILLE=2 PARTIES_AVANT=0 PARTIES_PAS=0.2 \
		PARTIES_ATTENTE_OFF=${PARTIES_ATTENTE_OFF:-25} PARTIES_ATTENTE_ECRAN=${PARTIES_ATTENTE_ECRAN:-50} PARTIES_VEILLE=10 PARTIES_ATTENTE_REVEIL=50 FAUX_DUREE=2 \
		bash "$T/p/micro/micro.sh" "$@" > "$T/console.txt" 2>&1
}
fini() { [ "$(tail -n 1 "$S/$1.txt")" = FIN ] && grep -q "^== verdict : $1 $2 : " "$S/$1.txt"; }
etc_inchange() { [ "$(cd "$R/etc/ztos" && ls | tr '\n' ' ')" = "codec.on micro.on " ]; }
# le « x13alx » simulé : éteint l'écran à « ÉTEINS », le rallume à « RALLUME » ;
# MAX_PENDANT : une commande lancée pendant que l'écran est éteint
max() {
	rm -f "$S/micro-veille.txt"	# le fichier du lancement précédent ne doit pas tromper « x13alx »
	( f=$S/micro-veille.txt; e=0
	  for i in $(seq 1 300); do
		if [ $e = 0 ] && grep -q "ÉTEINS L'ÉCRAN" "$f" 2>/dev/null; then echo disabled > "$R/sys/class/drm/card0-DSI-1/enabled"; e=1; eval "${MAX_PENDANT:-:}"; fi
		if [ $e = 1 ] && grep -q "RALLUME L'ÉCRAN" "$f" 2>/dev/null; then echo enabled > "$R/sys/class/drm/card0-DSI-1/enabled"; break; fi
		grep -q '^FIN$' "$f" 2>/dev/null && [ $e = 1 ] && break
		sleep 0.1
	  done ) &
}

# ---------- micro-gain ----------
racine; lance gain; rc=$?
verifie "gain : CONFORME, code 0" 'fini micro-gain CONFORME && [ $rc = 0 ]'
verifie "gain : niveaux mesurés (normal dmic1 vers -16 dBFS)" 'grep -q "NIVEAU dmic1 crete=-16" "$S/micro-gain.txt" && grep -q "^== verdict : micro-gain CONFORME : normal dmic1 -16" "$S/micro-gain.txt"'
verifie "gain : compteur +2 / +2, LDO18M relu éteint" 'grep -q "compteur +2 / +2" "$S/micro-gain.txt" && grep -q "LDO18M relu éteint après les captures (0x28)" "$S/micro-gain.txt"'
verifie "gain : « gain +24.0 dB » au journal, deux fois" 'grep -q "gain +24.0 dB) » 2 fois" "$S/micro-gain.txt"'
verifie "gain : enregistrements effacés (rien dans le dossier en mémoire)" '[ -z "$(ls -A "$T/shm")" ]'
verifie "gain : /etc/ztos inchangé (rien posé, rien retiré)" 'etc_inchange'
racine; FAUX_FORT=0 lance gain
verifie "gain : voix forte saturée : ECART, cap_gain à revoir" 'fini micro-gain ECART && grep -q "cap_gain à revoir (36, +18 dB), décision de x13alx" "$S/micro-gain.txt"'
racine; FAUX_NORMAL=-40 lance gain
verifie "gain : voix normale trop faible : ECART (gain appliqué ?)" 'fini micro-gain ECART && grep -q "le gain est-il appliqué" "$S/micro-gain.txt"'
racine; FAUX_SANS_FERMETURE=1 PARTIES_ATTENTE_OFF=5 lance gain
verifie "gain : pas de fermeture : ECART" 'fini micro-gain ECART && grep -q "pas de fermeture en 5 s" "$S/micro-gain.txt"'
racine; : > "$R/etc/ztos/codec.off"; lance gain; rc=$?
verifie "gain : codec.off posé : ARRET avant toute capture" 'fini micro-gain ARRET && [ "$(cat "$R/sys/module/snd_zrn_abox_b1lte/parameters/cap_ldo_on")" = 0 ] && [ $rc = 1 ]'
racine; echo 36 > "$R/sys/module/snd_zrn_abox_b1lte/parameters/cap_gain"; lance gain
verifie "gain : cap_gain 36 (pas la 0.5.2 attendue) : ARRET" 'fini micro-gain ARRET && grep -q "cap_gain 36, 48 attendu" "$S/micro-gain.txt"'
racine; echo dry > "$T/mode"; lance gain
verifie "gain : codec en dry : ARRET" 'fini micro-gain ARRET && grep -q "codec mode : « dry »" "$S/micro-gain.txt"'
racine; echo 0xe8 > "$T/ldo18"; lance gain
verifie "gain : LDO18M allumé au départ : ARRET" 'fini micro-gain ARRET && grep -q "LDO18M lu 0xe8, éteint attendu" "$S/micro-gain.txt"'
racine; echo RUNNING > "$R/proc/asound/card0/pcm1c/sub0/status"; lance gain
verifie "gain : une capture déjà ouverte : ARRET" 'fini micro-gain ARRET && grep -q "capture est déjà ouverte" "$S/micro-gain.txt"'
racine; FAUX_SANS_SOURCE=1 lance gain
verifie "gain : pas de source « Micros » : ARRET" 'fini micro-gain ARRET && grep -q "Micros » (zrn-micros) absente" "$S/micro-gain.txt"'
racine; : > "$R/var/lib/ztos/codec.off"; lance gain
verifie "gain : codec.off dans les données (forme B) : ARRET avant toute capture" 'fini micro-gain ARRET && grep -q "/var/lib/ztos/codec.off posé" "$S/micro-gain.txt" && [ "$(cat "$R/sys/module/snd_zrn_abox_b1lte/parameters/cap_ldo_on")" = 0 ]'
racine; rm "$R/etc/ztos/codec.on"; lance gain
verifie "gain : pas de codec.on de l'image : ARRET, rien posé" 'fini micro-gain ARRET && [ ! -e "$R/etc/ztos/codec.on" ]'

# ---------- micro-veille ----------
racine; max; lance veille; rc=$?; wait
verifie "veille : CONFORME, code 0" 'fini micro-veille CONFORME && [ $rc = 0 ]'
verifie "veille : compteurs 0 0 0 -> 1 1 0 -> 1 1 0 -> 2 2 0" 'grep -q "compteur 0 0 0 -> 1 1 0 -> 1 1 0 -> 2 2 0" "$S/micro-veille.txt"'
verifie "veille : écran éteint 10 pas, pas de veille du système (0.5.2)" 'grep -q "écran resté éteint 10 s" "$S/micro-veille.txt" && grep -q "veille du système : non" "$S/micro-veille.txt"'
verifie "veille : le codec répond après (6371), LDO18M éteint" 'grep -q "le codec répond (codec id 6371)" "$S/micro-veille.txt" && grep -q "LDO18M relu éteint après la dernière fermeture" "$S/micro-veille.txt"'
verifie "veille : enregistrements effacés, /etc/ztos inchangé" '[ -z "$(ls -A "$T/shm")" ] && etc_inchange'
racine; MAX_PENDANT='echo 0xe8 > "$T/ldo18"' max; lance veille; wait
verifie "veille : LDO18M allumé après le réveil : ARRET, codec.off PROPOSÉ (pas posé)" 'fini micro-veille ARRET && grep -q "après le réveil : allumé ; proposer /var/lib/ztos/codec.off à x13alx" "$S/micro-veille.txt" && [ ! -e "$R/etc/ztos/codec.off" ] && [ ! -e "$R/var/lib/ztos/codec.off" ]'
racine; MAX_PENDANT='echo 5 > "$R/sys/module/snd_zrn_abox_b1lte/parameters/cap_ldo_on"' max; lance veille; wait
verifie "veille : compteur qui bouge pendant la veille : ARRET" 'fini micro-veille ARRET && grep -q "pendant la veille : le codec a été allumé" "$S/micro-veille.txt"'
racine; MAX_PENDANT='echo "snd-zrn-abox-b1lte: codec id ffff" >> "$T/noyau.txt"' max; lance veille; wait
verifie "veille : erreur du codec au journal pendant la veille : ARRET" 'fini micro-veille ARRET && grep -q "erreurs du codec au journal" "$S/micro-veille.txt"'
racine; max; lance veille-systeme; rc=$?; wait
verifie "veille-systeme : CONFORME, veille du système vue (3 -> 4)" 'fini micro-veille CONFORME && grep -q "veille du système : oui (suspend_stats/success 3 -> 4)" "$S/micro-veille.txt"'
racine; rm -f "$S/micro-veille.txt"; PARTIES_ATTENTE_ECRAN=1000 lance veille & L=$!
for i in $(seq 1 100); do grep -q "ÉTEINS L'ÉCRAN" "$S/micro-veille.txt" 2>/dev/null && break; sleep 0.1; done
pkill -TERM -f -- "$T/p/micro/micro.sh veille"; wait "$L"
verifie "veille interrompue (signal) : INTERROMPU, FIN écrit" 'fini micro-veille INTERROMPU && grep -q "interrompu : signal TERM" "$S/micro-veille.txt"'

# ---------- règle 3, verdicts ----------
tout=$(cat "$S"/*.txt "$S"/*.txt.* 2>/dev/null)
verifie "aucune suite de 9 chiffres dans les sorties" '! grep -qE "[0-9]{9,}" <<<"$tout"'
verifie "chaque fichier finit par un verdict puis FIN" 'for f in "$S"/micro-*.txt*; do [ "$(tail -n 1 "$f")" = FIN ] && tail -n 2 "$f" | head -n 1 | grep -q "^== verdict : " || exit 1; done'
verifie "verdicts.txt : une ligne par lancement (18)" '[ "$(grep -c "^== verdict : micro-" "$S/verdicts.txt")" = 18 ]'
verifie "masque.sed : IMEI, numéro, MAC, ligne « serial » retirés" '[ "$(printf "imei 1\n356789104321987\naa:bb:cc:dd:ee:ff\nok 12345678\n" | sed -E -f "$T/p/masque.sed" | tr "\n" " ")" = "[masque] xx:xx:xx:xx:xx:xx ok 12345678 " ]'
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
