#!/bin/sh
# veille.sh : un essai de veille complet sur le téléphone, d'un bloc (ztOS
# 0.5, BOOT d'essai unique, zboot.essai=051, séance « veille » prise par pose.sh).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-06, après les décisions (a) et (b1, b2) de x13alx (docs/journal.md).
#
#   sh ~/veille-essai/veille.sh        (en utilisateur ; sudo demandé une fois)
#
# Écrit UN seul fichier, ~/veille.txt, terminé par FIN (même en cas d'arrêt).
# Lecture seule, sauf ce qui est voulu :
#   - une ligne de repère dans le journal du noyau (/dev/kmsg) ;
#   - un son court joué avant la veille et un après le réveil ;
#   - la veille elle-même : sudo systemctl suspend (le crochet zveille-b1lte
#     fait ses écritures, comme prévu par la pose).
# Rien d'autre : ni modprobe, ni nmcli on/off, ni ztouch à la main.
#
# Avant : BOOT d'essai unique et séance « veille » ; crochet posé (empreinte) ; module
# du son corrigé chargé (paramètre amps_kept) ; cibles de veille et veille
# permise ; batterie en décharge (CÂBLE DÉBRANCHÉ : jamais de veille en
# charge) et 40 % ou plus ; Wi-Fi lié et connecté ; tactile lié ; chien de
# garde 0xff39 / 0x5cfd. Un écart : arrêt AVANT la veille.
# Veille : jusqu'à l'appui court sur Power (30 min au plus d'attente).
# Après : crochet (pre et post) ; Wi-Fi délié puis relié par le crochet et
# reconnecté (90 s au plus) ; tactile (ztouch on) ; chien de garde 0xff39 /
# 0x5cfd ; son : « amps kept through the sleep », amps_kept + 1, amp_rescues
# inchangé, aucun « should not be sleeping » ; toutes les lignes
# « amps again » (démarrage, et après la veille s'il y en a une).
# À noter par x13alx dans le compte rendu : le son entendu après le réveil
# (sans rien demander), le tactile qui répond.
set -u
OUT=$HOME/veille.txt
HOOK=/usr/lib/systemd/system-sleep/zveille-b1lte
SUMS_HOOK=d885e2abfdb357b5ed0632dab43713764d86b19cc24a4bfc41e78b69b8a572e6
P=/sys/module/snd_zrn_abox_b1lte/parameters
WDRV=/sys/bus/pci/drivers/brcmfmac/0000:01:00.0
TDRV=/sys/bus/i2c/drivers/s6sy761/1-0048
ECARTS=0

: > "$OUT"
trap 'echo "ecarts : $ECARTS" >> "$OUT"; echo FIN >> "$OUT"' EXIT
w() { echo "$*" >> "$OUT"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() {	# chk LIBELLÉ VU ATTENDU (motif du case)
	case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac
}
arret() { w "ARRET avant la veille : $*"; exit 1; }
son() {	# un son court, sans rien régler ; le code de retour seulement
	f=$(ls /usr/share/sounds/*/stereo/*.oga /usr/share/sounds/*/*.oga /usr/share/sounds/*/*.wav 2>/dev/null | head -n 1)
	if [ -z "$f" ]; then w "son $1 : aucun fichier dans /usr/share/sounds"; return; fi
	if command -v pw-play >/dev/null; then timeout 10 pw-play "$f"; r=$?
	elif command -v paplay >/dev/null; then timeout 10 paplay "$f"; r=$?
	else w "son $1 : ni pw-play ni paplay"; return; fi
	w "son $1 : $f, code $r"
}
wifi_etat() { nmcli -t -f DEVICE,STATE dev 2>/dev/null | sed -n 's/^wlp1s0://p'; }
lie() { [ -e "$1" ] && echo lie || echo "pas lie"; }

w "veille.sh $(date '+%F %T')"
sudo -v || arret "sudo refusé"

w "== avant"
E=$(grep -o 'zboot\.essai=051\|zboot\.veille=essai' /proc/cmdline | head -n 1)
chk "BOOT d'essai (unique, ou de la veille)" "$E" 'zboot.*=*'
[ "$E" = zboot.veille=essai ] || chk "seance" "$(cat /run/ztos-seance/active 2>/dev/null)" "veille $(cat /proc/sys/kernel/random/boot_id)"
chk "zboot.chg" "$(grep -o 'zboot\.chg=[a-z]*' /proc/cmdline)" 'zboot.chg=reel'
chk "crochet" "$(sha256sum "$HOOK" 2>/dev/null | cut -d' ' -f1)" "$SUMS_HOOK"
chk "module du son corrige charge (amps_kept)" "$(cat $P/amps_kept 2>/dev/null || echo absent)" '[0-9]*'
chk "cibles" "$(systemctl is-enabled suspend.target sleep.target hibernate.target 2>&1 | tr '\n' ' ')" 'static static masked '
chk "CanSuspend" "$(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanSuspend 2>&1)" 's "yes"'
chk "CanHibernate" "$(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanHibernate 2>&1)" 's "n[oa]"'
chk "mem_sleep" "$(cat /sys/power/mem_sleep)" '*\[s2idle\]*'
ST=$(cat /run/zbatt/status 2>/dev/null); CAP=$(cat /run/zbatt/capacity 2>/dev/null)
chk "batterie en decharge (cable debranche)" "$ST" Discharging
if [ "${CAP:-0}" -ge 40 ] 2>/dev/null; then ok "batterie : $CAP %"; else ko "batterie : « $CAP » % (40 ou plus)"; fi
W0=$(wifi_etat); chk "Wi-Fi lie" "$(lie $WDRV)" lie; chk "Wi-Fi" "$W0" 'connected'
chk "tactile lie" "$(lie $TDRV)" lie
chk "WTCON" "$(sudo devmem 0x10050000 32)" '0x0000FF39'
chk "WTDAT" "$(sudo devmem 0x10050004 32)" '0x00005CFD'
K0=$(cat $P/amps_kept 2>/dev/null); R0=$(cat $P/amp_rescues 2>/dev/null)
w "son : amps_kept $K0, amp_rescues $R0, rescue_always $(cat $P/rescue_always 2>/dev/null), dsp_state $(cat $P/dsp_state 2>/dev/null)"
w "heure $(date +%T)"
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s)"
case "$ST" in Discharging) ;; *) arret "batterie « $ST » : jamais de veille en charge" ;; esac

son avant
sleep 6
S0=$(cat /sys/power/suspend_stats/success); F0=$(cat /sys/power/suspend_stats/fail)
echo "zveille-essai: debut $(date +%T)" | sudo tee /dev/kmsg >/dev/null
w "== veille ($(date +%T)) : appui court sur Power pour réveiller"
echo "Veille dans 3 s ; réveil : appui court sur Power."
sleep 3
sudo systemctl suspend || w "systemctl suspend : code $?"
n=0
while [ "$(cat /sys/power/suspend_stats/success)" = "$S0" ] && [ "$(cat /sys/power/suspend_stats/fail)" = "$F0" ] && [ $n -lt 1800 ]; do
	sleep 1; n=$((n + 1))
done
w "== apres ($(date +%T))"
chk "veille reussie (suspend_stats success)" "$(( $(cat /sys/power/suspend_stats/success) - S0 )) echec $(( $(cat /sys/power/suspend_stats/fail) - F0 ))" '1 echec 0'
n=0; until sudo dmesg | sed -n '/zveille-essai: debut/,$p' | grep -q 'post suspend : fait' || [ $n -ge 60 ]; do sleep 1; n=$((n + 1)); done
n=0; until [ "$(wifi_etat)" = connected ] || [ $n -ge 90 ]; do sleep 1; n=$((n + 1)); done
w "Wi-Fi reconnecte apres $n s"
sleep 5
D=$(sudo dmesg | sed -n '/zveille-essai: debut/,$p')
kc() { echo "$D" | grep -c "$1"; }
chk "crochet pre" "$(kc 'pre suspend : fait')" 1
chk "crochet post" "$(kc 'post suspend : fait')" 1
chk "Wi-Fi delie par le crochet" "$(kc 'wifi : delie')" 1
chk "Wi-Fi relie par le crochet" "$(kc 'wifi : relie')" 1
chk "Wi-Fi lie" "$(lie $WDRV)" lie
chk "Wi-Fi" "$(wifi_etat)" connected
chk "brcmf D3 (aucun)" "$(kc 'brcmf_pcie_pm_enter_D3')" 0
chk "tactile : ztouch on" "$(kc 'tactile : ztouch on fait')" 1
chk "tactile lie" "$(lie $TDRV)" lie
chk "tactile -19 (aucun)" "$(kc 's6sy761.*returns -19')" 0
chk "WTCON" "$(sudo devmem 0x10050000 32)" '0x0000FF39'
chk "WTDAT" "$(sudo devmem 0x10050004 32)" '0x00005CFD'
chk "son : amps kept" "$(kc 'amps kept through the sleep')" 1
chk "son : amps_kept" "$(cat $P/amps_kept)" "$((K0 + 1))"
chk "son : amp_rescues inchange" "$(cat $P/amp_rescues)" "$R0"
chk "i2c-38 should not be sleeping (aucun)" "$(kc 'should not be sleeping')" 0
son apres
w "son : dsp_state $(cat $P/dsp_state 2>/dev/null)"
w "== lignes « amps again » (démarrage et après)"
sudo dmesg | grep 'amps again' >> "$OUT"
w "== journal du noyau depuis le repère (veille, PM, Wi-Fi, tactile, son)"
echo "$D" | grep -E 'zveille-essai|veille\[|PM: |brcmf|s6sy761|i2c-38|snd-zrn-abox-b1lte|ztouch' | tail -n 120 >> "$OUT"
w "a noter par x13alx : son entendu apres le reveil (oui/non), tactile qui repond (oui/non)"
