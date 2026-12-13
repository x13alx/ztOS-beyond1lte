#!/bin/bash
# releve-connexion.sh : relevé de la connexion par la console série (étude
# docs/etudes/etude-connexion-serie.md, causes 2, 3, 4 et 8). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12, branche
# 052-console-connexion.
#
# LECTURE SEULE (règle 1). Seules lectures accordées par x13alx le 2026-12-12 :
# systemctl, journalctl, /proc/cmdline (zboot.* et systemd.* seulement, jamais
# la ligne entière), fréquences du processeur, /run/systemd/userdb, userdbctl.
# Gardes : PATH commence par garde/ ; systemctl, journalctl et userdbctl n'y
# acceptent que des verbes de lecture ; mount, dd, modprobe… sont refusés.
# Tout ce qui est écrit va dans le dossier de la séance (sortie/ et l'archive),
# sur les données. Aucun identifiant ne sort : machine-id, boot-id, identifiants
# d'invocation (32 chiffres hexadécimaux, UUID), numéros de série, adresses MAC,
# nom de la machine, adresses IPv4 sont masqués avant toute écriture.
#
# Lancé par le collage, après « sudo -v » :
#   sudo -n bash /home/metro/releve-052-cc/releve-connexion.sh
# Durée attendue : moins d'une minute (journal du démarrage en cours), plus l'affichage.
set -u
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
S=$D/sortie
if [ "$(id -u)" != 0 ] && [ -z "${SEANCE_SANS_ROOT:-}" ]; then
	echo "REFUS : à lancer avec sudo (sudo -v, puis le collage)" >&2; exit 1
fi
rm -rf "${S:?}"; mkdir -p "$S" || { echo "REFUS : $S impossible à créer" >&2; exit 1; }

CHEMIN_SYS=${SEANCE_CHEMIN:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}
trouve() {	# trouve NOM : le vrai programme, jamais celui de garde/
	local p
	p=$(PATH=$CHEMIN_SYS command -v "$1" 2>/dev/null) || return 1
	case $p in "$D"/garde/*) return 1 ;; esac
	echo "$p"
}
VRAI_SYSTEMCTL=$(trouve systemctl) || VRAI_SYSTEMCTL=
VRAI_JOURNALCTL=$(trouve journalctl) || VRAI_JOURNALCTL=
VRAI_USERDBCTL=$(trouve userdbctl) || VRAI_USERDBCTL=
export VRAI_SYSTEMCTL VRAI_JOURNALCTL VRAI_USERDBCTL
export PATH=$D/garde:$CHEMIN_SYS
export LC_ALL=C.UTF-8 SYSTEMD_PAGER= SYSTEMD_COLORS=0
CMDLINE=${SEANCE_CMDLINE:-/proc/cmdline}
SYSF=${SEANCE_SYS:-/sys}
USERDB=${SEANCE_USERDB:-/run/systemd/userdb}
HOTE=$(cat "${SEANCE_HOSTNAME:-/proc/sys/kernel/hostname}" 2>/dev/null)

# masque : identifiants hors des relevés (règle 3)
masque() {
	local e=(-e 's/[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/<UUID>/g'
		-e 's/(^|[^0-9A-Za-z])[0-9A-Fa-f]{32}([^0-9A-Za-z]|$)/\1<ID32>\2/g'
		-e 's/(^|[^0-9A-Za-z])[0-9A-Fa-f]{32}([^0-9A-Za-z]|$)/\1<ID32>\2/g'
		-e 's/(^|[^0-9A-Za-z])[0-9A-Fa-f]{16}([^0-9A-Za-z]|$)/\1<ID16>\2/g'
		-e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/xx:xx:xx:xx:xx:xx/g'
		-e 's/((serial|serialno|serial_number|SERIAL)[A-Za-z_]*[=:][[:space:]]*)[^[:space:];,]+/\1<SERIE>/g'
		-e 's/(^|[^0-9A-Za-z])R[0-9A-Z]{10}([^0-9A-Za-z]|$)/\1<SERIE>\2/g'
		-e 's/(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.-]|$)/\1<IPV4>\3/g')
	if [ -n "$HOTE" ] && [ "$HOTE" != localhost ]; then
		e+=(-e "s/(^|[^A-Za-z0-9_-])$HOTE([^A-Za-z0-9_-]|\$)/\\1HOTE\\2/g")
	fi
	sed -E "${e[@]}"
}
section() { echo; echo "######## $*"; }
ms() { echo $(( $(date +%s%N) / 1000000 )); }

# 1. contexte -----------------------------------------------------------------
{
	section "1. contexte"
	date '+%F %T %Z'
	echo "uptime : $(cut -d' ' -f1 /proc/uptime) s ; noyau : $(uname -r)"
	echo "tty de ce relevé : $(tty -s && tty || echo aucun) ; SUDO_USER=${SUDO_USER:-?}"
	section "1.1 /proc/cmdline : zboot.* et systemd.* seulement"
	tr ' ' '\n' < "$CMDLINE" | grep -E '^(zboot|systemd)\.' || echo "(aucun)"
} 2>&1 | masque > "$S/1-contexte.txt"

# 2. services : systemctl -------------------------------------------------------
{
	section "2.1 serial-getty@ttyGS0"
	systemctl show serial-getty@ttyGS0.service -p Id -p ActiveState -p SubState -p NRestarts \
		-p TTYReset -p TTYVHangup -p TTYVTDisallocate -p TTYRows -p TTYColumns -p Environment \
		-p ExecMainStartTimestamp -p ActiveEnterTimestamp -p StateChangeTimestamp
	section "2.2 serial-getty@ttyGS0 : unité et surcharges"
	systemctl cat serial-getty@ttyGS0.service
	section "2.3 userdbd, homed, logind, resolved"
	for u in systemd-userdbd.socket systemd-userdbd.service systemd-homed.service systemd-logind.service systemd-resolved.service; do
		systemctl show "$u" -p Id -p LoadState -p ActiveState -p SubState -p UnitFileState -p NRestarts \
			-p ExecMainStartTimestamp -p ActiveEnterTimestamp -p InactiveEnterTimestamp -p TriggeredBy
		echo
	done
	section "2.4 sockets (userdb, homed, logind)"
	systemctl list-sockets --all --no-legend | grep -E 'userdb|homed|logind' || echo "(aucune)"
} 2>&1 | masque > "$S/2-services.txt"

# 3. userdb : /run/systemd/userdb et userdbctl -------------------------------------
{
	section "3.1 $USERDB"
	ls -la --time-style=full-iso "$USERDB" 2>&1
	section "3.2 userdbctl services"
	userdbctl services 2>&1
	section "3.3 durée de la recherche du compte (sortie jetée ; code et ms seulement)"
	echo "userdbd actif avant les mesures : $(systemctl is-active systemd-userdbd.service 2>&1)"
	for k in 1 2 3; do
		t0=$(ms); userdbctl user metro > /dev/null 2>&1; c=$?; t1=$(ms)
		echo "userdbctl user metro (passage $k) : code $c, $((t1 - t0)) ms"
	done
	# ce que demande pam_systemd_home : le service io.systemd.Home
	for k in 1 2; do
		t0=$(ms); userdbctl -s io.systemd.Home user metro > /dev/null 2>&1; c=$?; t1=$(ms)
		echo "userdbctl -s io.systemd.Home user metro (passage $k) : code $c, $((t1 - t0)) ms"
	done
	for k in 1 2; do
		t0=$(ms); userdbctl --with-nss=no user metro > /dev/null 2>&1; c=$?; t1=$(ms)
		echo "userdbctl --with-nss=no user metro (passage $k) : code $c, $((t1 - t0)) ms"
	done
	echo "userdbd actif après les mesures : $(systemctl is-active systemd-userdbd.service 2>&1)"
} 2>&1 | masque > "$S/3-userdb.txt"

# 4. fréquences du processeur ------------------------------------------------------
{
	section "4. fréquences (3 lectures à 0,5 s)"
	for k in 1 2 3; do
		echo "-- lecture $k ($(date +%T.%N | cut -c1-12))"
		for p in "$SYSF"/devices/system/cpu/cpufreq/policy*; do
			[ -d "$p" ] || continue
			printf '%s : %s cur=%s min=%s max=%s cpus=%s\n' "${p##*/}" \
				"$(cat "$p/scaling_governor" 2>/dev/null)" "$(cat "$p/scaling_cur_freq" 2>/dev/null)" \
				"$(cat "$p/scaling_min_freq" 2>/dev/null)" "$(cat "$p/scaling_max_freq" 2>/dev/null)" \
				"$(cat "$p/affected_cpus" 2>/dev/null)"
		done
		[ $k = 3 ] || sleep 0.5
	done
} 2>&1 | masque > "$S/4-frequences.txt"

# 5. journal du démarrage en cours ---------------------------------------------------
J=$S/.journal; mkdir -p "$J"
jx() {	# jx NOM ARGUMENTS : un extrait du journal, horodatage ISO à la µs
	journalctl -b --no-pager -q -o short-iso-precise "${@:2}" > "$J/$1" 2>&1
}
jx getty -u serial-getty@ttyGS0.service
jx login _COMM=login
jx login2 SYSLOG_IDENTIFIER=login
jx agetty _COMM=agetty
jx userdb -u systemd-userdbd.service -u systemd-userdbd.socket -u systemd-homed.service
jx logind -u systemd-logind.service
jx noyau -k
grep -iE 'ttyGS|gadget|acm|u_serial|gserial|dwc3|udc|usb' "$J/noyau" > "$J/noyau-usb"
cat "$J/getty" "$J/login" "$J/login2" "$J/agetty" "$J/userdb" "$J/logind" "$J/noyau-usb" |
	grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}T' | LC_ALL=C sort -u > "$J/fusion"
{
	section "5.1 nombre de lignes par source (démarrage en cours)"
	for f in getty login login2 agetty userdb logind noyau-usb; do printf '%-10s %s\n' "$f" "$(grep -c . "$J/$f")"; done
	section "5.2 événements repères (toutes les connexions du démarrage)"
	grep -E 'Serial Getty|Started .*serial-getty|Stopped .*serial-getty|serial-getty@ttyGS0.service: (Deactivated|Scheduled restart)|session opened for user|session closed for user|FAILED LOGIN|authentication failure|pam_systemd_home|pam_faillock|LOGIN ON|New session|Removed session|Starting .*[Uu]ser [Dd]atabase|Started .*[Uu]ser [Dd]atabase|systemd-userdbd.service: Deactivated|Starting .*[Hh]ome|homed' "$J/fusion" || echo "(aucun)"
	section "5.3 dernière connexion : tout ce qui précède de 3 min et suit de 30 s la dernière ouverture de session par login"
	der=$(grep -E 'login\[[0-9]+\]: .*session opened for user' "$J/fusion" | tail -n 1 | cut -d' ' -f1)
	if [ -n "$der" ] && td=$(date -d "$der" +%s 2>/dev/null); then
		echo "dernière ouverture de session par login : $der"
		while IFS= read -r l; do
			tl=$(date -d "${l%% *}" +%s 2>/dev/null) || continue
			[ "$tl" -ge $((td - 180)) ] && [ "$tl" -le $((td + 30)) ] && echo "$l"
		done < <(tail -n 1500 "$J/fusion")
	else
		echo "(aucune ouverture de session par login dans ce démarrage)"
	fi
	section "5.4 les 200 dernières lignes fusionnées (getty, login, agetty, userdbd, homed, logind, noyau USB)"
	tail -n 200 "$J/fusion"
	section "5.5 erreurs de journalctl (s'il y en a)"
	grep -hvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T' "$J"/getty "$J"/login "$J"/login2 "$J"/agetty "$J"/userdb "$J"/logind "$J"/noyau | head -n 20
} 2>&1 | masque > "$S/5-journal.txt"
rm -rf "${J:?}"	# extraits bruts non masqués : jamais gardés

[ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$S" 2>/dev/null

echo
echo "================ RELEVÉ DE LA CONNEXION SÉRIE ================"
for f in "$S"/*.txt; do echo; echo "################ ${f##*/}"; cat "$f"; done
A=$D/releve-052-cc-sortie.tgz
tar -C "$D" --owner=0 --group=0 --numeric-owner -czf "$A" sortie
echo
echo "================ ARCHIVE (sortie complète, base64) ================"
echo "sha256 $(sha256sum "$A" | cut -d' ' -f1) octets $(stat -c %s "$A")"
echo "=== DEBUT ARCHIVE"
base64 -w 76 "$A"
echo "=== FIN ARCHIVE"
[ -n "${SUDO_UID:-}" ] && chown "$SUDO_UID:${SUDO_GID:-$SUDO_UID}" "$A" 2>/dev/null
echo "================ FIN DU RELEVÉ ($(date '+%T')) ================"
