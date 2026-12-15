#!/bin/bash
# releve-son-demarrage.sh : le son de démarrage, étape par étape, sur le
# démarrage en cours (LECTURE SEULE). Écrit pour ztOS beyond1lte par x13alx,
# avec Claude (Anthropic), 2026-12-15, branche 06-s14-son (consigne du
# 15 décembre, 3 h 05 : le son manque au premier démarrage après une
# installation). À lancer deux fois par le shell 1, en `metro` :
#   1. sur le premier démarrage après une installation (avant tout reboot) ;
#   2. après un redémarrage ordinaire.
# puis comparer les deux sorties. Rien n'est écrit, rien n'est changé.
# Les heures sont celles du journal (short-precise) : on lit l'ordre et les
# écarts entre les étapes.
#
# 2026-12-15, 3 h 50 : un argument, le démarrage à lire (0 par défaut, -1 le
# précédent : journalctl -b). Pour le calibrage raté de 3 h 35 (« dsp_calibrate
# … Périphérique ou ressource occupé », sons muets) : la partie 2 donne aussi
# chaque ligne du pilote sur les amplis (allumés, protection, calibrage).
# Les parties 1 et 5 décrivent toujours le démarrage EN COURS.
set -u
B=${1:-0}
case $B in 0|-[0-9]|-[0-9][0-9]) ;; *) echo "démarrage : 0, -1, -2 …"; exit 2 ;; esac
J() { journalctl --no-pager -o short-precise -b "$B" "$@" 2>/dev/null; }
UJ() { journalctl --user --no-pager -o short-precise -b "$B" "$@" 2>/dev/null; }

echo "===== son de démarrage : relevé du démarrage $B (0 : en cours)"
date '+%F %T'
echo "noyau : $(uname -v | cut -d' ' -f1-2) ; en marche depuis $(cut -d' ' -f1 /proc/uptime) s"
echo "démarrages connus du journal : $(journalctl --list-boots --no-pager 2>/dev/null | wc -l)"

echo "===== 1. premier démarrage ? (unités qui ne tournent qu'une fois)"
for u in systemd-firstboot ldconfig systemd-hwdb-update systemd-journal-catalog-update \
	systemd-update-done zboot-firstboot zvendor-firmware; do
	s=$(systemctl show -p ActiveState,ExecMainStartTimestamp,ExecMainExitTimestamp "$u.service" 2>/dev/null | tr '\n' ' ')
	echo "$u : $s"
done
ls -l --time-style=+%T /etc/.updated /var/.updated 2>&1 | sed 's/^/  /'

echo "===== 2. le son du système (zson-b1lte, protection des haut-parleurs)"
J -u zson-b1lte -u zson-b1lte-ok | grep -E 'chargement|calibrage|Speaker Playback|son chargé|garde levée|son des appels' | head -12
J -k | grep -E 'spk-prot\.(wmfw|bin)|calibration (bot|rcv)' | head -6
J | grep -E 'vendor-firmware: cs35l40' | head -4
echo "--- le pilote et les amplis, jusqu'à la fin du calibrage"
J -k | grep -E 'snd-zrn-abox-b1lte' | grep -E 'bottom speaker|earpiece|calibrat|stays off|AMP PCM Gain|protection|IRQ1_STATUS1|: -[0-9]+|NAK|refused|failed|error' | head -40
echo "--- WirePlumber et PipeWire : erreurs et cartes"
UJ -u wireplumber -u pipewire | grep -E 'disabled|rror|failed|busy|occup' | head -10

echo "===== 3. la session : PipeWire, WirePlumber, sortie par défaut"
UJ -u pipewire -u wireplumber | grep -E 'Started|Starting' | head -6
UJ -u zson-b1lte-session | grep -E 'zson-b1lte: session' | head -6
echo "signal zson-haut-parleurs.pret : $(ls -l --time-style=+%T "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/zson-haut-parleurs.pret" 2>&1)"
echo "état de WirePlumber : $(ls -ld --time-style=+%F_%T "$HOME/.local/state/wireplumber" 2>&1)"
ls -l --time-style=+%F_%T "$HOME/.local/state/wireplumber" 2>/dev/null | sed 's/^/  /' | head -8

echo "===== 4. les sons du système et ztMETRO"
UJ | grep -E 'ztos-sounds|sounds-ready' | head -8
f=$HOME/.local/state/ztmetro.log
echo "journal de ztMETRO : $(ls -l --time-style=+%T "$f" 2>&1)"
grep -n -E 'boot sound|sounds-ready|loudspeakers|splash removed' "$f" 2>/dev/null | head -8

echo "===== 5. maintenant"
wpctl status -n 2>/dev/null | sed -n '/Sinks:/,/Sources:/p' | head -8
echo "FIN_RELEVE_SON_DEMARRAGE"
