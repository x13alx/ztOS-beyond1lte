#!/bin/bash
# releve-06-demandes-1 : relevé en LECTURE SEULE des demandes des shells de la
# 0.6 (fichiers « prêt » du 2026-12-14, première vague), sur le système en
# service (0.5.3.3, BOOT #114). Envoyé par scripts/pilote-b1lte.ps1 -Sudo
# (sudo -n seulement ici). Aucune écriture matérielle ; aucune écriture hors
# de /run/adc.lock (le verrou commun de l'ADC, pris et rendu comme zchg).
# Les sorties vont dans releves/pilote/ (ignoré par Git) ; ce qui part au
# dépôt est recopié à la main, sans identifiant. Écrit pour ztOS beyond1lte,
# 2026-12-14 (shell 1).
export LC_ALL=C XDG_RUNTIME_DIR=/run/user/$(id -u)
t() { echo; echo "===== $*"; }

t "contexte"
date -u +%FT%TZ; uname -r; grep -E '^VERSION_ID=' /etc/os-release; cut -d' ' -f1 /proc/uptime
cat /sys/class/power_supply/*/online 2>/dev/null | tr '\n' ' '; echo "(online)"

t "s02 4 : paquets, place, mémoire"
pacman -Q angelfish pyside6 qt6-svg qt6-wayland qt6-webengine xdg-utils sqlite 2>&1
df -h / | tail -n 1
echo "paquets : $(pacman -Qq | wc -l)"
pgrep -a -f 'kiod|kwalletd|ksecretd|signon' || echo "(aucun kiod, kwalletd, ksecretd, signon)"
free -m

t "s05 : sons du système, choix, ztos-sounds"
ls -R /usr/local/share/sounds/ztos | head -n 80
grep -E '^(notify_sound|cable_sound|boot_sound|key_sound)' "$HOME/.config/ztmetro/config" || echo "(aucune de ces clés)"
pgrep -a ztos-sounds || echo "(ztos-sounds absent)"

t "s11 R1 : GPA0 (lecture)"
for a in 0x15850000 0x15850700 0x15850900 0x15850a00; do
	printf '%s ' "$a"
	sudo -n busybox devmem "$a" 32
done
t "s11 R2 : régulateurs"
sudo -n cat /sys/kernel/debug/regulator/regulator_summary 2>&1 | head -n 120
for r in /sys/class/regulator/regulator.*; do
	echo "$r $(cat "$r/name") $(cat "$r/state" 2>/dev/null) $(cat "$r/num_users")"
done
t "s11 R3 : modules de mailbox, ACPM, MFD"
k=/lib/modules/$(uname -r)
ls "$k/kernel/drivers/mailbox" "$k/kernel/drivers/firmware/samsung" "$k/kernel/drivers/mfd" 2>&1
ls "$k/ztos" 2>&1 | head -n 40

t "s12 6 (avant le BOOT) : chien de garde, PMU, mémoire"
echo "s3c2410_wdt chargé : $(lsmod | grep -c s3c2410_wdt)"
ls -d /sys/bus/platform/devices/10050000.watchdog 2>&1
for a in 0x10050000 0x15861244 0x15860404; do
	printf '%s ' "$a"
	sudo -n busybox devmem "$a" 32
done
sudo -n journalctl -b --no-pager | grep 'wdt: alive' | tail -n 1
grep MemTotal /proc/meminfo

t "s13 D1 : ADC, cinq mots deux fois, verrou commun pris (comme zchg)"
sudo -n sh -c '
	k=0
	until (set -C; echo $$ > /run/adc.lock) 2>/dev/null; do
		k=$((k + 1)); [ $k -gt 50 ] && { echo "verrou de l ADC non obtenu en 5 s"; exit 0; }; sleep 0.1
	done
	for n in 1 2; do
		for a in 0x15c40000 0x15c40004 0x15c40008 0x15c40010 0x15c40014; do
			printf "%s " "$a"
			busybox devmem "$a" 32
		done
	done
	[ "$(cat /run/adc.lock)" = $$ ] && rm -f /run/adc.lock
	echo "verrou rendu"'
t "s13 D5 : qui tient 0x66, gpa1-6, interruptions, 0x26"
for d in /sys/bus/i2c/devices/*-0066; do echo "$d -> $(readlink "$d/driver" 2>/dev/null || echo aucun)"; done
for i in 1 2 3 4 5; do
	printf 'CON '
	sudo -n busybox devmem 0x15850020 32
	printf 'DAT '
	sudo -n busybox devmem 0x15850024 32
	sleep 1
done
grep -i max77705 /proc/interrupts || echo "(pas de ligne max77705)"
bus=$(ls -d /sys/bus/platform/devices/15d60000.i2c/i2c-* 2>/dev/null | head -n 1); bus=${bus##*/i2c-}
if [ -n "$bus" ]; then
	if readlink /sys/bus/i2c/devices/"$bus"-0066/driver >/dev/null 2>&1; then f=-f; else f=; fi
	echo "bus $bus, option ${f:-(aucune)}"
	sudo -n busybox i2ctransfer -y $f "$bus" w1@0x66 0x26 r1 2>&1
else
	echo "bus du contrôleur 15d60000.i2c introuvable"
fi
sleep 55
grep -i max77705 /proc/interrupts || echo "(pas de ligne max77705)"

t "s14 D2 : micrologiciel du DSP"
sudo -n dmesg | grep -i -E "calliope_dram|VSS|fw_no_uf|not patched" | tail -n 12
t "s14 D3 : paramètres du pilote du son, volumes"
grep -H . /sys/module/snd_zrn_abox_b1lte/parameters/{cap_gain,mic_gain,mic_mode,vol_max,vol_cap,gain_dual_bot,gain_dual_rcv,gain_handset_rcv,call_mode,vss_cp,call_period,call_rate,amp_mask,call_amp_mask} 2>&1
sudo -n cat /sys/module/snd_zrn_abox_b1lte/parameters/seance_son 2>&1
wpctl status 2>&1 | sed -n '/Sources/,/Filters/p'
wpctl get-volume @DEFAULT_AUDIO_SOURCE@ 2>&1
wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>&1
sudo -n dmesg | grep -i "codec mics on" | tail -n 5

t "s15 R7 : causes de fin d'appel"
sudo -n journalctl -u 'zmodemd-b1lte@*' --no-pager | grep -o "libere par le modem, cause 0x[0-9a-f]*" | sort | uniq -c
t "s15 RB1 : rmnet, IPv6"
for i in 0 1; do ip -d link show "rmnet$i" 2>&1 | grep -v -E 'link/'; done
for f in disable_ipv6 accept_ra accept_ra_defrtr ra_defrtr_metric forwarding; do
	echo "$f $(cat /proc/sys/net/ipv6/conf/rmnet0/$f 2>&1)"
done

t "s23 7.5, 7.9, 7.10, 7.13"
grep -E 'Cap(Bnd|Eff|Amb|Prm)' /proc/"$(pgrep -u metro -x systemd | head -n 1)"/status
ls -l /usr/lib/libsqlite3.so*
command -v pw-play sqlite3
systemctl --user list-units --type=service,socket --no-pager 2>&1 | head -n 40
loginctl show-user metro -p Linger -p State
ls "$XDG_RUNTIME_DIR/ztos-live/" 2>&1

t "s24 R3, R7, R11"
pacman -Q | grep -Ei 'ffmpeg|mpv|sqlite|playerctl|libsndfile'
if command -v ffmpeg >/dev/null; then ffmpeg -hide_banner -decoders 2>/dev/null | grep -Ei ' (mp3|aac|alac|flac|vorbis|opus|wmav2|wmapro|ape|wavpack) '; fi
xdg-user-dir MUSIC 2>&1
ls -ld "$HOME/Musique" "$HOME/Music" 2>/dev/null
findmnt -t vfat,exfat,ext4 -o TARGET,FSTYPE
ls -la "$XDG_RUNTIME_DIR" | grep -E 'ztmetro|ztos' | awk '{print $1, $NF}'

t "s25 R6 : fichiers de la galerie"
s=$(date +%s.%N)
n=$(find "$HOME/Pictures" "$HOME/Videos" "$HOME/Downloads" -type f -printf '%s %T@ %p\n' 2>/dev/null | wc -l)
echo "fichiers : $n, en $(echo "$(date +%s.%N) - $s" | bc 2>/dev/null || echo '?') s"

t "fin"
echo FIN_PILOTE
