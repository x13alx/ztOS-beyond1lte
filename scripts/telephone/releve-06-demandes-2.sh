#!/bin/bash
# releve-06-demandes-2 : relevé en LECTURE SEULE des demandes des shells 12
# (caméra, R-P1 à R-P6) et 26 (navigateur, R7, R9, R10), sur le système en
# service (0.5.3.3, BOOT #114). Envoyé par scripts/pilote-b1lte.ps1 -Sudo.
# Le PC peut y ajouter la marche R de la séance Bluetooth du shell 16
# (docs/versions/06-s16-seance-bt.md) avec ses deux outils, posés dans un
# dossier de /tmp et retirés à la fin. Aucune écriture matérielle ; aucune
# adresse 0x17… (domaines de la caméra peut-être éteints). Écrit pour ztOS
# beyond1lte, 2026-12-14 (shell 1).
export LC_ALL=C XDG_RUNTIME_DIR=/run/user/$(id -u)
t() { echo; echo "===== $*"; }
lit() {	# lit ADRESSE… : un mot de 32 bits chacune, par busybox devmem
	for a; do
		printf '%s ' "$a"
		sudo -n busybox devmem "$a" 32
	done
}

t "contexte"
date -u +%FT%TZ; uname -v; cut -d' ' -f1 /proc/uptime

t "s12 caméra R-P1 : CIS_CLK0 (CMU_CMU)"
lit 0x1a241010 0x1a24180c 0x1a242028 0x1a243008
t "s12 caméra R-P2 : horloge de I2C_CAM0 (CMU_PERIC1)"
lit 0x10800120 0x10801800 0x10802008 0x10802034 0x10802038 0x10803014
t "s12 caméra R-P3 : horloge de I2C_CMGP1 (CMU_CMGP, CMU_APM)"
lit 0x15c01008 0x15c0180c 0x15c0201c 0x15c02020 0x15c03020 0x15801004 0x15801804 0x1580200c
t "s12 caméra R-P4 : mode des USI du CMGP1 (SYSREG_CMGP)"
lit 0x15c22010 0x15c22014
t "s12 caméra R-P5 : broches GPM6, GPM7"
lit 0x15c300c0 0x15c300e0
t "s12 caméra R-P6 : isolation de la D-PHY de CSIS0 (PMU)"
lit 0x1586070c

t "s26 R7 : décodage vidéo matériel"
ls -l /dev/video* 2>/dev/null || echo "(aucun /dev/video*)"
for d in /sys/class/video4linux/video*; do [ -e "$d" ] && echo "$d $(cat "$d/name")"; done
pacman -Q gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad gst-libav gst-plugin-pipewire 2>&1
t "s26 R9 : ouverture des liens, services de session"
xdg-mime query default x-scheme-handler/https 2>&1
xdg-settings get default-web-browser 2>&1
grep -rs 'x-scheme-handler/http' /usr/share/applications /usr/local/share/applications /etc/xdg "$HOME/.config/mimeapps.list" 2>/dev/null | cut -c1-160
busctl --user list 2>&1 | grep -Ei 'mpris|Notifications|portal' | cut -c1-120
ls "$HOME/.local/share" "$HOME/.cache" 2>/dev/null | head -n 40
t "s26 R10 : échelle des applis"
journalctl --user -b --no-pager 2>/dev/null | grep -E 'ZrnMetroCore|GLES renderer' | tail -n 5 | cut -c1-200
