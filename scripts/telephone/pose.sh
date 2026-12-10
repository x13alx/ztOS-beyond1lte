#!/bin/sh
# pose.sh : sur le BOOT d'essai unique (zboot.essai=051), la pose de la
# séance de veille : crochet zveille-b1lte, cibles de veille démasquées,
# veille permise dans /run (effacée au redémarrage), puis les contrôles.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06.
#
#   sh ~/veille-essai/pose.sh
#
# Écrit ~/pose.txt, terminé par FIN. Écritures : le crochet dans
# /usr/lib/systemd/system-sleep, les liens de suspend.target et sleep.target
# (unmask), /run/systemd/sleep.conf.d/90-veille-essai.conf. L'hibernation
# reste masquée et interdite. D'abord : la séance « veille » prise pour ce
# démarrage (zseance-b1lte, /run/ztos-seance) ; refusée si une autre l'a été.
# À relancer après chaque redémarrage (/run est effacé).
# Tout se défait par defaire.sh.
set -u
OUT=$HOME/pose.txt
V=$HOME/veille-essai
HOOK=/usr/lib/systemd/system-sleep/zveille-b1lte
CONF=/run/systemd/sleep.conf.d/90-veille-essai.conf
SUMS_HOOK=d885e2abfdb357b5ed0632dab43713764d86b19cc24a4bfc41e78b69b8a572e6
NOUVEAU=${ZV_NOUVEAU:-b1e44e8d0d2c7e04752937247519095529b84de6926776e686b5ccabde823000}
L1=org.freedesktop.login1
ECARTS=0
: > "$OUT"
trap 'echo "ecarts : $ECARTS" >> "$OUT"; echo FIN >> "$OUT"' EXIT
w() { echo "$*" >> "$OUT"; }
ok() { w "ok     $*"; }
ko() { w "ECART  $*"; ECARTS=$((ECARTS + 1)); }
chk() { case "$2" in $3) ok "$1 : $2" ;; *) ko "$1 : « $2 » (attendu $3)" ;; esac; }
arret() { w "ARRET : $* (rien n'a été écrit)"; exit 1; }
s() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
lg() { busctl call $L1 /org/freedesktop/login1 $L1.Manager "$1" 2>&1; }

w "pose.sh $(date '+%F %T')"
sudo -v || arret "sudo refusé"
# BOOT d'essai unique (zboot.essai=051, séance « veille »), ou BOOT d'essai de la
# veille (zboot.veille=essai : verrou de gph0, docs/seances/seance-gph0-051.md), sans séance
E=$(grep -o 'zboot\.essai=051\|zboot\.veille=essai' /proc/cmdline | head -n 1)
chk "BOOT d'essai (unique, ou de la veille)" "$E" 'zboot.*=*'
chk "crochet servi" "$(s "$V/zveille-b1lte")" "$SUMS_HOOK"
chk "module du son sur la racine (etape0)" "$(s "/usr/lib/modules/$(uname -r)/extra/snd-zrn-abox-b1lte.ko")" "$NOUVEAU"
chk "module du son corrige charge" "$(cat /sys/module/snd_zrn_abox_b1lte/parameters/amps_kept 2>/dev/null || echo absent)" '[0-9]*'
[ "$ECARTS" = 0 ] || arret "$ECARTS ecart(s)"
[ "$E" = zboot.veille=essai ] || sh /usr/local/sbin/zseance-b1lte prendre veille >> "$OUT" 2>&1 || arret "séance refusée"

sudo install -D -m 0755 -o root -g root "$V/zveille-b1lte" "$HOOK" || ko "install du crochet : code $?"
sudo systemctl unmask suspend.target sleep.target 2>>"$OUT" || ko "unmask : code $?"
sudo mkdir -p /run/systemd/sleep.conf.d && printf '[Sleep]\nAllowSuspend=yes\n' | sudo tee "$CONF" >/dev/null || ko "$CONF : non ecrit"
w "ecrit : $HOOK, unmask suspend.target sleep.target, $CONF"

chk "crochet pose" "$(s "$HOOK")" "$SUMS_HOOK"
chk "droits du crochet" "$(stat -c '%a %U %G' "$HOOK")" '755 root root'
chk "system-sleep" "$(ls -A /usr/lib/systemd/system-sleep/ | tr '\n' ' ')" 'zveille-b1lte '
chk "cibles" "$(systemctl is-enabled suspend.target sleep.target hibernate.target 2>&1 | tr '\n' ' ')" 'static static masked '
w "sleep.conf (ordre) :"
systemd-analyze cat-config systemd/sleep.conf 2>&1 | grep -E '^# /|^Allow' >> "$OUT"
chk "dernier fichier lu" "$(systemd-analyze cat-config systemd/sleep.conf 2>&1 | grep '^# /' | tail -n 1)" "# $CONF"
chk "CanSuspend" "$(lg CanSuspend)" 's "yes"'
chk "CanHibernate" "$(lg CanHibernate)" 's "n[oa]"'
chk "mem_sleep" "$(cat /sys/power/mem_sleep)" '*\[s2idle\]*'
chk "verrous sleep bloquants" "$(systemd-inhibit --list --mode=block --no-pager 2>/dev/null | grep -c sleep)" 0
w "suite : câble débranché, sh ~/veille-essai/veille.sh"
