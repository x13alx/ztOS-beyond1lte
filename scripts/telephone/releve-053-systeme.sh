#!/bin/bash
# Relevé du démarrage en cours de ztOS 0.5.3 (essais de x13alx du 2026-12-13),
# depuis le système, en metro, SANS sudo : lectures seulement (journalctl,
# /run, /sys, nmcli, bluetoothctl show). Rien n'est écrit sur le téléphone.
# Écrit pour ztOS beyond1lte, 2026-12-13. Envoyé par scripts/releve-systeme.ps1
# sur la console série ; la sortie va dans releves/ (ignoré par Git).
#
# Règle 3 et consigne de x13alx : jamais de numéro, de texte de SMS ni d'IMEI.
# Masqués ICI, avant l'envoi au PC :
#   - toute suite de 6 chiffres ou plus (numéros, IMEI, IMSI, ICCID) -> <N>
#   - après « smse », « sms » ou « body »/« text » suivis de = ou : : le reste
#     de la ligne -> <masqué>
#   - adresses MAC -> <MAC>
set -u
F=FIN_; F=${F}RELEVE_053	# borne assemblée à l'exécution (l'écho du script ne la contient pas)
masque() {
	sed -E -e 's/[0-9]{6,}/<N>/g' \
		-e 's/(smse|smsr|body|text|texte|message)([ =:]+).*/\1\2<masqué>/I' \
		-e 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<MAC>/g'
}
section() { echo; echo "===== $*"; }
{
	section "système"
	grep -E '^(PRETTY_NAME|VERSION_ID|ZTOS_KERNEL)=' /etc/os-release
	uname -rv
	id
	uptime
	section "état de zmodemd (/run/ztoscorenetworking/status, sans identité)"
	grep -vE '^(imei|imsi|iccid|number|msisdn|call_number|from|to)=' /run/ztoscorenetworking/status 2>/dev/null
	section "unités"
	systemctl --no-pager --plain list-units 'zmodemd*' 'zbt*' 'bluetooth*' 'NetworkManager*' 'wpa*' 2>&1 | head -n 20
	for u in 'zmodemd-b1lte@*' zbt-b1lte bluetooth NetworkManager wpa_supplicant; do
		section "journal -b : $u"
		journalctl -b --no-pager -o short-precise -u "$u" 2>&1 | tail -n 400
	done
	section "journal -b : noyau (bluetooth, hci, btbcm, rmnet, brcmfmac)"
	journalctl -b -k --no-pager -o short-precise 2>&1 | grep -iE 'bluetooth|hci|btbcm|bcm4375|rmnet|mif:|brcmfmac|wlan' | grep -v 'sbd_print: rmnet' | tail -n 300
	section "journal -b de l'utilisateur : ztmessages, ztphone, ztmetro, ztsettings"
	journalctl --user -b --no-pager -o short-precise 2>&1 | grep -iE 'ztmessages|ztphone|ztmetro|ztsettings|bluetooth|messag|phone|call' | tail -n 400
	section "journal -b : identifiants ztmessages, ztphone (si journalisés sous ce nom)"
	journalctl -b --no-pager -o short-precise -t ztmessages -t ztphone -t ztmetro 2>&1 | tail -n 200
	section "données mobiles : compteurs, une requête DNS, anneaux du modem (rien d'écrit)"
	ip -s link show rmnet0 2>&1
	grep -E '^(Ip|Udp|Tcp):' /proc/net/snmp 2>&1
	journalctl -k -b --no-pager -o short-precise --since '-20 s' 2>&1 | grep -E 'mif: .*TX [0-9]' | tail -n 3
	timeout 12 resolvectl query --interface=rmnet0 --cache=no free.fr 2>&1 | head -n 3
	ip -s link show rmnet0 2>&1
	grep -E '^(Ip|Udp|Tcp):' /proc/net/snmp 2>&1
	journalctl -k -b --no-pager -o short-precise --since '-20 s' 2>&1 | grep -E 'mif: .*TX [0-9]' | tail -n 15
	section "GPU : pilote, /dev/dri, rendu matériel ou logiciel (0.5.3.1, lecture seule)"
	lsmod 2>&1 | grep -E '^(panfrost|mali|drm_shmem_helper|gpu_sched|exynos_drm|decon)' || echo "aucun module GPU chargé"
	ls -l /dev/dri 2>&1
	for d in /sys/class/drm/card* /sys/class/drm/renderD*; do
		[ -e "$d/device/driver" ] && echo "${d##*/} -> $(basename "$(readlink -f "$d/device/driver")")"
	done
	ls /etc/ztos/gpu.* /var/lib/ztos/gpu.* 2>&1
	systemctl is-active zgpu-b1lte.service 2>&1
	journalctl -b -u zgpu-b1lte --no-pager -o cat 2>&1 | tail -n 8
	journalctl -k -b --no-pager -o cat 2>&1 | grep -iE 'panfrost|mali' | tail -n 12
	# fréquence et temps passé par état (une hausse entre deux relevés = travail du GPU)
	for g in /sys/class/devfreq/*; do
		case "$(readlink -f "$g")" in *gpu*|*mali*|*panfrost*) echo "${g##*/} cur_freq=$(cat "$g/cur_freq" 2>&1) gov=$(cat "$g/governor" 2>&1)"; head -n 12 "$g/trans_stat" 2>&1 ;; esac
	done
	# le rendu du shell : variables qui forcent le logiciel, et travail du GPU par
	# processus (fdinfo drm-engine-*, panfrost) ; processus de la session seulement
	for p in $(pgrep -u "$(id -u)" 2>/dev/null); do
		e=$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null | grep -E '^(WLR_RENDERER|WLR_RENDERER_ALLOW_SOFTWARE|LIBGL_ALWAYS_SOFTWARE|GALLIUM_DRIVER|MESA_LOADER_DRIVER_OVERRIDE|QT_QUICK_BACKEND|QT_OPENGL)=' | tr '\n' ' ')
		f=$(grep -hE '^drm-(driver|engine-[a-z-]+):' /proc/$p/fdinfo/* 2>/dev/null | sort | uniq | tr '\n' ' ')
		[ -n "$e$f" ] && echo "$(cat "/proc/$p/comm" 2>/dev/null) : ${e:-sans variable de rendu} ${f:+| $f}"
	done
	journalctl --user -b --no-pager -o cat 2>&1 | grep -iE 'renderer|EGL|GLES|llvmpipe|softpipe|pixman|panfrost' | tail -n 12
	command -v eglinfo >/dev/null && timeout 10 eglinfo -B 2>&1 | grep -iE 'vendor|renderer|version' | head -n 8
	section "résolveur (0.5.3.1) : LLMNR et mDNS de rmnet0, DNS de secours"
	resolvectl llmnr rmnet0 2>&1; resolvectl mdns rmnet0 2>&1
	grep -h "^FallbackDNS" /etc/systemd/resolved.conf.d/*.conf 2>&1
	section "bluetooth (état seulement)"
	bluetoothctl show 2>&1 | grep -E 'Powered|Discoverable|Pairable|Discovering|PowerState'
	ls -l /var/lib/ztos/bt.* /etc/ztos/bt.* 2>&1
	echo "voulu (0126) : $(cat ~/.config/ztmetro/bluetooth 2>&1)"; grep -vE "^[[:space:]]*(#|$)" /etc/bluetooth/main.conf 2>&1
	rfkill list 2>&1
	section "réseau"
	nmcli -t -f DEVICE,TYPE,STATE device 2>&1
	nmcli -t -f WIFI,WWAN general 2>&1
	section "historique d'appels : fichiers présents (noms et tailles seulement)"
	ls -la ~/.local/share/ztos* ~/.local/share/zt* 2>&1 | head -n 40
	section "magasin"
	findmnt -no SOURCE,FSTYPE,OPTIONS / 2>&1
	findmnt -no SOURCE,FSTYPE,OPTIONS /usr 2>&1
	findmnt -no SOURCE,FSTYPE,OPTIONS /var 2>&1
	findmnt -no SOURCE,FSTYPE,OPTIONS /home 2>&1
	ls -la /usr/local/libexec/ztstore /usr/lib/ztos/pacman 2>&1 | head -n 20
	journalctl --user -b --no-pager -o short-precise 2>&1 | grep -iE 'ztstore|store|lecture seule|read-only' | tail -n 60
} 2>&1 | masque
echo "$F"
