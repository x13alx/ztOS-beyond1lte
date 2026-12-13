#!/bin/bash
# test-ztstore-helper-ro : ztstore-helper (notre copie de la surcouche) devant
# une base de pacman en lecture seule, puis inscriptible. Écrit pour ztOS
# beyond1lte, 2026-12-12 (0.5.2, branche 052-magasin), avec Claude (Anthropic).
#
#   scripts/test-ztstore-helper-ro.sh
#
# Sans root, sans téléphone, sans qemu : dans un espace de noms utilisateur
# (unshare -r -m), /run est un tmpfs ; le VRAI ztstore-helper tourne pour
# l'utilisateur « root » de l'espace de noms, avec un faux pacman et un faux
# pacman-conf en tête du PATH. Le faux pacman note chaque appel dans un
# fichier ; DBPath vise un dossier remonté en lecture seule, puis un dossier
# inscriptible.
#   - lecture seule : install/repo, install/deps, admin/remove refusés par
#     « failed the system is read-only: nothing can be installed or removed »,
#     code 1, pacman JAMAIS appelé (donc rien dans pacman.log, rien dans le
#     cache des paquets), aucun verrou laissé dans la base ;
#   - inscriptible : la même demande appelle pacman (-S --needed -- htop),
#     « done » : le chemin de la 0.5.1 est inchangé.
# Sortie : « OK … » ou « KO … » ; code 0 seulement si tout est OK.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
H=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztstore-helper
[ "$(id -u)" != 0 ] || { echo "à lancer SANS root" >&2; exit 1; }
[ -f "$H" ] || { echo "pas de $H" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/bin" "$T/ro-db/local" "$T/rw-db/local"
cat > "$T/bin/pacman-conf" <<'EOF'
#!/bin/sh
[ "$1" = DBPath ] && cat "$ZT_DBPATH_FILE"
EOF
cat > "$T/bin/pacman" <<'EOF'
#!/bin/sh
echo "$*" >> "$ZT_PACMAN_CALLS"
exit 0
EOF
chmod 755 "$T/bin/pacman-conf" "$T/bin/pacman"
unshare -r -m --propagation private bash -s "$T" "$H" <<'NS'
set -u
T=$1 H=$2
ok=0 ko=0
v() { if eval "$2"; then echo "OK  $1"; ok=$((ok + 1)); else echo "KO  $1"; ko=$((ko + 1)); fi; }
mount -t tmpfs tmpfs /run
mount --bind "$T/ro-db" "$T/ro-db"
mount -o remount,bind,ro "$T/ro-db"
export PATH=$T/bin:$PATH ZT_DBPATH_FILE=$T/dbpath ZT_PACMAN_CALLS=$T/calls
mkdir -p /run/user/0/ztstore
demande() {	# demande MODE LIGNE : la demande écrite comme le Store, le helper lancé
	printf 'id 4242\n%s\n' "$2" > /run/user/0/ztstore/request
	: > "$T/calls"
	sh "$H" "$1" root > /dev/null 2>&1
	code=$?
	st=$(cat /run/ztstore/root/status)
}
v "la base d'essai en lecture seule est bien refusée à l'écriture" '! touch "$T/ro-db/x" 2> /dev/null'
printf '%s/\n' "$T/ro-db" > "$T/dbpath"
for d in "install|repo htop" "install|deps gtk3 htop" "admin|remove foot"; do
	m=${d%%|*} l=${d#*|}
	demande "$m" "$l"
	v "lecture seule, $m/$l : code 1" '[ "$code" = 1 ]'
	v "lecture seule, $m/$l : « failed the system is read-only… »" \
		'[ "$st" = "4242 failed the system is read-only: nothing can be installed or removed" ]'
	v "lecture seule, $m/$l : pacman jamais appelé" '[ ! -s "$T/calls" ]'
done
v "lecture seule : aucun verrou dans la base" '[ ! -e "$T/ro-db/db.lck" ]'
printf '%s/\n' "$T/rw-db" > "$T/dbpath"
demande install "repo htop"
v "inscriptible, install/repo : done" '[ "$st" = "4242 done" ] && [ "$code" = 0 ]'
v "inscriptible, install/repo : pacman appelé comme avant" \
	'[ "$(cat "$T/calls")" = "--noconfirm --noprogressbar -S --needed -- htop" ]'
demande admin "remove foot"
v "inscriptible, admin/remove : pacman -Rs" '[ "$(cat "$T/calls")" = "--noconfirm --noprogressbar -Rs -- foot" ] && [ "$st" = "4242 done" ]'
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
NS
