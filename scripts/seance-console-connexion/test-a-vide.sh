#!/bin/bash
# test-a-vide.sh : essai à vide du relevé de la connexion série, dans WSL, sans
# root et sans téléphone. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-12, branche 052-console-connexion.
#
# Faux systemctl, journalctl, userdbctl (ils notent leurs appels), faux
# /proc/cmdline, /sys (cpufreq), /run/systemd/userdb et nom de machine, remplis
# de FAUX identifiants (machine-id, boot-id, invocation, série, MAC, IPv4) ;
# prepare.sh construit le paquet et le collage dans un dossier temporaire ; le
# collage est exécuté tel quel par bash (sudo simulé : « sudo -n X » lance X).
# Contrôles : paquet vérifié et déposé, relevé complet, aucun identifiant ni
# ligne entière de cmdline dans l'affichage ni dans l'archive, archive conforme
# à son sha256, gardes qui refusent sans appeler le vrai programme.
#   bash scripts/seance-console-connexion/test-a-vide.sh
set -u
ICI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
ok() { echo "  ok  $*"; OK=$((OK + 1)); }
ko() { echo "  KO  $*"; KO=$((KO + 1)); }

# --- faux identifiants (inventés pour l'essai) ---
MID=0123456789abcdef0123456789abcdef
BID=fedcba98-7654-3210-fedc-ba9876543210
INV=aaaabbbbccccddddeeeeffff00001111
SER=R58M0000000
MAC=02:11:22:33:44:55
IP=192.168.1.42
HOTE=beyond1lte

F=$T/faux; mkdir -p "$F" "$T/home" "$T/sys/devices/system/cpu/cpufreq/policy0" "$T/sys/devices/system/cpu/cpufreq/policy4" "$T/userdb"
for p in policy0 policy4; do
	d=$T/sys/devices/system/cpu/cpufreq/$p
	echo schedutil > "$d/scaling_governor"; echo 442000 > "$d/scaling_cur_freq"
	echo 442000 > "$d/scaling_min_freq"; echo 1950000 > "$d/scaling_max_freq"; echo 0 1 2 3 > "$d/affected_cpus"
done
: > "$T/userdb/io.systemd.Multiplexer"; : > "$T/userdb/io.systemd.DynamicUser"
echo "$HOTE" > "$T/hostname"
echo "console=ttySAC0,115200 androidboot.serialno=$SER androidboot.bootloader=G973FXXX zboot.acpm=on zboot.console=1 systemd.log_level=info systemd.machine_id=$MID" > "$T/cmdline"

cat > "$F/systemctl" <<EOF
#!/bin/bash
echo "systemctl \$*" >> "$T/appels"
case \$1 in
show) echo "Id=\$2"; echo "ActiveState=active"; echo "InvocationID=$INV"; echo "TTYReset=yes"; echo "TTYVHangup=yes"; echo "TTYRows=[not set]";
	echo "ExecMainStartTimestamp=Sat 2026-12-12 12:50:58 CET" ;;
cat) echo "# /usr/lib/systemd/system/serial-getty@.service"; echo "[Service]"; echo "ExecStart=-/usr/bin/agetty --noreset - \\\${TERM}"; echo "# machine $MID boot $BID" ;;
is-active) echo inactive; exit 3 ;;
list-sockets) echo "/run/systemd/userdb/io.systemd.Multiplexer systemd-userdbd.socket systemd-userdbd.service" ;;
esac
EOF
cat > "$F/journalctl" <<EOF
#!/bin/bash
echo "journalctl \$*" >> "$T/appels"
h=$HOTE
case "\$*" in
*serial-getty*)
	echo "2026-12-12T12:50:58.100000+01:00 \$h systemd[1]: Started Serial Getty on ttyGS0."
	echo "2026-12-12T12:52:10.000000+01:00 \$h systemd[1]: serial-getty@ttyGS0.service: Deactivated successfully." ;;
*_COMM=login*|*SYSLOG_IDENTIFIER=login*)
	echo "2026-12-12T12:51:20.500000+01:00 \$h login[4242]: pam_unix(login:session): session opened for user metro(uid=1000) by metro(uid=0)"
	echo "2026-12-12T12:51:20.600000+01:00 \$h login[4242]: LOGIN ON ttyGS0 BY metro" ;;
*_COMM=agetty*) : ;;
*userdbd*)
	echo "2026-12-12T12:51:17.000000+01:00 \$h systemd[1]: Starting User Database Manager..."
	echo "2026-12-12T12:51:18.900000+01:00 \$h systemd[1]: Started User Database Manager." ;;
*logind*)
	echo "2026-12-12T12:51:20.700000+01:00 \$h systemd-logind[300]: New session 6 of user metro." ;;
*-k*)
	echo "2026-12-12T12:51:07.000000+01:00 \$h kernel: usb 1-1: new device, serial_number=$SER"
	echo "2026-12-12T12:51:07.100000+01:00 \$h kernel: usb0: rndis host $MAC ip $IP boot $BID machine $MID"
	echo "2026-12-12T12:51:07.200000+01:00 \$h kernel: g_serial gadget: acm ttyGS0: DTR set"
	echo "2026-12-12T09:00:00.000000+01:00 \$h kernel: sans rapport" ;;
esac
EOF
cat > "$F/userdbctl" <<EOF
#!/bin/bash
echo "userdbctl \$*" >> "$T/appels"
case \$1 in services) echo "SERVICE io.systemd.Multiplexer LISTENING yes"; echo "machine $MID" ;; *) echo "User name: metro"; echo "Machine ID: $MID"; sleep 0.05 ;; esac
EOF
chmod +x "$F"/*

echo "== preparation"
BASE=$T/home bash "$ICI/prepare.sh" "$T/out" > "$T/prep.log" 2>&1 && grep -q PREPARE_OK "$T/prep.log" && ok "prepare.sh : $(grep '^paquet.tgz' "$T/prep.log")" || { ko "prepare.sh : $(cat "$T/prep.log")"; exit 1; }
[ "$(grep -c '' "$T/out/collage.txt")" -gt 3 ] && head -n 2 "$T/out/collage.txt" | tail -n 1 | grep -q "^cd $T/home && mkdir -p releve-052-cc" && ok "collage : une seule commande entre { et }" || ko "collage : forme"
bash -n "$T/out/collage.txt" && ok "collage : syntaxe bash" || ko "collage : syntaxe"

echo "== collage execute (sudo simule)"
sudo() { [ "$1" = -n ] && shift; "$@"; }
export -f sudo
export SEANCE_SANS_ROOT=1 SEANCE_CHEMIN=$F:/usr/bin:/bin SEANCE_CMDLINE=$T/cmdline SEANCE_SYS=$T/sys \
	SEANCE_USERDB=$T/userdb SEANCE_HOSTNAME=$T/hostname
t0=$SECONDS
bash "$T/out/collage.txt" > "$T/ecran" 2>&1; c=$?
echo "   (code $c, $((SECONDS - t0)) s)"
[ -z "${GARDE_ECRAN:-}" ] || cp "$T/ecran" "$GARDE_ECRAN"	# pour relire l'affichage simulé
grep -q "releve-052-cc/paquet.tgz: OK" "$T/ecran" && grep -q "PAQUET DEPOSE ET VERIFIE" "$T/ecran" && ok "paquet : sha256 verifie et depose" || ko "paquet : $(head -n 5 "$T/ecran")"
grep -q "FIN DU RELEVÉ" "$T/ecran" && ok "releve mene au bout" || ko "releve : $(tail -n 5 "$T/ecran")"
for s in 1-contexte 2-services 3-userdb 4-frequences 5-journal; do grep -q "################ $s.txt" "$T/ecran" || ko "section $s absente"; done && ok "cinq sections affichees"

# identifiants : ni à l'écran (hors base64 de l'archive), ni dans l'archive
sed '/^=== DEBUT ARCHIVE$/,/^=== FIN ARCHIVE$/d' "$T/ecran" > "$T/texte"
fuite() {	# fuite FICHIER : 0 si un identifiant ou la ligne entière de cmdline y est
	grep -qiE "$MID|$BID|$INV|$SER|$MAC|$IP|androidboot|console=ttySAC|(^|[^A-Za-z])$HOTE([^A-Za-z]|$)" "$1" ||
		grep -qE '(^|[^0-9A-Za-z])[0-9A-Fa-f]{32}([^0-9A-Za-z]|$)' "$1"
}
fuite "$T/texte" && ko "identifiant a l'ecran : $(grep -iE "$MID|$BID|$INV|$SER|$MAC|$IP|androidboot|console=|$HOTE" "$T/texte" | head -n 3)" || ok "aucun identifiant a l'ecran (machine-id, boot-id, invocation, serie, MAC, IPv4, nom, cmdline entiere)"
grep -q '^zboot.acpm=on$' "$T/texte" && grep -q '^systemd.log_level=info$' "$T/texte" && grep -q '^systemd.machine_id=<ID32>$' "$T/texte" &&
	ok "cmdline : zboot.* et systemd.* seulement, valeurs d'identifiant masquees" || ko "cmdline : $(sed -n '/1.1/,/######## 2/p' "$T/texte" | head)"

sha=$(sed -n 's/^sha256 \([0-9a-f]\{64\}\) octets .*/\1/p' "$T/ecran")
sed -n '/^=== DEBUT ARCHIVE$/,/^=== FIN ARCHIVE$/p' "$T/ecran" | sed '1d;$d' | base64 -d > "$T/arch.tgz" 2>/dev/null
[ -n "$sha" ] && [ "$(sha256sum < "$T/arch.tgz" | cut -d' ' -f1)" = "$sha" ] && ok "archive : base64 relue, sha256 conforme" || ko "archive : sha256"
mkdir -p "$T/arch" && tar -xzf "$T/arch.tgz" -C "$T/arch" && [ "$(ls "$T/arch/sortie" | tr '\n' ' ')" = "1-contexte.txt 2-services.txt 3-userdb.txt 4-frequences.txt 5-journal.txt " ] &&
	ok "archive : les cinq fichiers, rien d'autre (extraits bruts du journal effaces)" || ko "archive : $(ls -A "$T/arch/sortie" 2>&1)"
cat "$T"/arch/sortie/* > "$T/archtexte" 2>/dev/null
fuite "$T/archtexte" && ko "identifiant dans l'archive" || ok "aucun identifiant dans l'archive"
[ ! -e "$T/home/releve-052-cc/sortie/.journal" ] && ok "extraits bruts du journal effaces sur le telephone" || ko "extraits bruts restes"

grep -q "dernière ouverture de session par login : 2026-12-12T12:51:20.500000+01:00" "$T/texte" &&
	sed -n '/5.3 dernière connexion/,/5.4/p' "$T/texte" | grep -q 'Starting User Database Manager' &&
	! sed -n '/5.3 dernière connexion/,/5.4/p' "$T/texte" | grep -q 'sans rapport' &&
	ok "5.3 : fenetre de la derniere connexion (userdbd 3 s avant : dedans ; 09:00 : dehors)" || ko "5.3 : $(sed -n '/5.3/,/5.4/p' "$T/texte")"
grep -qE 'userdbctl user metro \(passage 1\) : code 0, [0-9]+ ms' "$T/texte" && grep -q 'io.systemd.Home user metro (passage 2)' "$T/texte" &&
	! grep -q 'User name: metro' "$T/ecran" && ok "userdbctl : durees et codes, fiche du compte jamais affichee" || ko "userdbctl : $(grep userdbctl "$T/texte")"
grep -q 'policy4 : schedutil cur=442000' "$T/texte" && ok "frequences lues (2 politiques, 3 lectures)" || ko "frequences"

echo "== gardes"
G=$T/home/releve-052-cc/garde
: > "$T/appels"
export VRAI_SYSTEMCTL=$F/systemctl VRAI_JOURNALCTL=$F/journalctl VRAI_USERDBCTL=$F/userdbctl
for cmd in "systemctl restart serial-getty@ttyGS0" "systemctl show x -p Id restart" "systemctl daemon-reload" "systemctl set-property x CPUQuota=1%" \
	"journalctl --vacuum-time=1s" "journalctl -b --rotate" "journalctl --flush" "userdbctl ssh-authorized-keys metro" "userdbctl user root" \
	"mount -o remount,rw /" "dd if=/dev/zero of=/dev/null" "loginctl terminate-user metro" "systemd-run true"; do
	set -- $cmd
	"$G/$1" "${@:2}" > /dev/null 2>&1 && ko "garde laisse passer : $cmd" || :
done
[ ! -s "$T/appels" ] && ok "gardes : 13 commandes d'ecriture ou hors liste refusees, vrai programme jamais appele" || ko "gardes : appels $(cat "$T/appels")"
"$G/systemctl" is-active x > /dev/null 2>&1; "$G/journalctl" -b -q -o short-iso-precise -u x > /dev/null; "$G/userdbctl" services > /dev/null
[ "$(wc -l < "$T/appels")" = 3 ] && ok "gardes : les lectures permises passent" || ko "gardes : lectures $(cat "$T/appels")"

echo
echo "$OK ok, $KO KO"
[ $KO = 0 ] && echo RELEVE_CONNEXION_A_VIDE_OK || { echo ECHECS; exit 1; }
