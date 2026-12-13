#!/bin/bash
# test-zsysver-b1lte : essai à vide de zsysver (kernel/beyond1lte/zsysver-b1lte.sh,
# la version du système installé pour le titre de la recovery), de son
# lancement par zrecovery-ui.sh, et du masque d'affichage de
# releve-recovery-b1lte.sh. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-12 (section 15 du plan de la recovery).
# WSL, sans root, quelques secondes ; aucun vrai montage (mount et umount
# sont simulés : un dossier tient lieu du système EROFS).
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ZSV=$SRC/kernel/beyond1lte/zsysver-b1lte.sh
UI=$SRC/kernel/beyond1lte/zrecovery-ui.sh
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
command -v dash >/dev/null || { echo "dash absent"; exit 1; }

B=$T/bin; mkdir -p "$B"
# faux mount : « monte » $Z/erofs/<dev> (le contenu du système) sur le dossier
cat > "$B/mount" <<'EOF'
#!/bin/sh
echo "mount $*" >> "$Z/appels"
[ ! -e "$Z/mount-refuse" ] || exit 32
d=; m=; for a; do d=$m; m=$a; done
src=$Z/erofs/${d##*/}
[ -d "$src" ] || exit 32
cp -a "$src/." "$m/" && echo "$d $m erofs ro 0 0" >> "$Z/mounts"
EOF
cat > "$B/umount" <<'EOF'
#!/bin/sh
echo "umount $*" >> "$Z/appels"
[ ! -e "$Z/umount-refuse" ] || exit 1
grep -v " $1 " "$Z/mounts" > "$Z/mounts.n"; mv "$Z/mounts.n" "$Z/mounts"
find "$1" -mindepth 1 -delete
EOF
cat > "$B/blockdev" <<'EOF'
#!/bin/sh
echo "blockdev $*" >> "$Z/appels"
[ "$1" = --getro ] || exit 1
cat "$Z/getro/${2##*/}" 2>/dev/null || echo 0
EOF
chmod 755 "$B"/*

neuf() {
	Z=$(mktemp -d "$T/z.XXXXXX"); export Z
	mkdir -p "$Z"/{sys/class/block,dev,run,getro,out,erofs}
	: > "$Z/appels"; : > "$Z/mounts"
	part sda25 system 11673600
	part sda31 userdata 232669184
	mkdir -p "$Z/erofs/sda25/etc"
	printf 'NAME="ztOS"\nVERSION_ID="0.5.2-alpha"\n' > "$Z/erofs/sda25/etc/os-release"
}
part() {	# part DEV PARTNAME SECTEURS [ro]
	mkdir -p "$Z/sys/class/block/$1"
	printf 'DEVNAME=%s\nPARTNAME=%s\n' "$1" "$2" > "$Z/sys/class/block/$1/uevent"
	echo "$3" > "$Z/sys/class/block/$1/size"
	echo "${4:-1}" > "$Z/sys/class/block/$1/ro"; echo "${4:-1}" > "$Z/getro/$1"
}
zs() {
	ZSV_SYS=$Z/sys ZSV_DEV=/dev ZSV_RUN=$Z/run ZSV_MOUNTS=$Z/mounts ZSV_MOUNT=$B/mount \
		ZSV_UMOUNT=$B/umount ZSV_BLOCKDEV=$B/blockdev dash "$ZSV" "$@" > "$Z/sortie" 2>&1
	echo $? > "$Z/code"
}
code() { cat "$Z/code"; }
propre() { [ ! -s "$Z/mounts" ] && [ ! -e "$Z/run/zsysver.mnt" ]; }

echo "--- V : zsysver"
dash -n "$ZSV" && pass "V syntaxe (dash)" || fail "V syntaxe"
neuf; zs "$Z/out"
[ "$(code)" = 0 ] && grep -qx 'VERSION_ID="0.5.2-alpha"' "$Z/out/etc/os-release" && propre &&
	pass "V os-release copié, démonté, dossier retiré" || fail "V cas normal : $(code) $(cat "$Z/sortie")"
[ "$(grep '^mount ' "$Z/appels")" = "mount -t erofs -o ro,nosuid,nodev,noexec /dev/sda25 $Z/run/zsysver.mnt" ] &&
	pass "V montage EROFS en lecture seule de sda25 (system), une fois" || fail "V montage : $(grep '^mount' "$Z/appels")"
! grep -q sda31 "$Z/appels" && pass "V userdata jamais touchée" || fail "V userdata touchée"
neuf; rm "$Z/erofs/sda25/etc/os-release"; mkdir -p "$Z/erofs/sda25/usr/lib"
printf 'VERSION_ID="0.5.3"\n' > "$Z/erofs/sda25/usr/lib/os-release"; zs "$Z/out"
[ "$(code)" = 0 ] && grep -qx 'VERSION_ID="0.5.3"' "$Z/out/etc/os-release" && pass "V usr/lib/os-release si etc/ n'en a pas" || fail "V usr/lib"
neuf; rm "$Z/erofs/sda25/etc/os-release"; ln -s /etc/os-release "$Z/erofs/sda25/etc/os-release"; zs "$Z/out"
[ "$(code)" = 1 ] && [ ! -e "$Z/out/etc/os-release" ] && propre && pass "V os-release en lien (viserait la recovery) : refusé, démonté" || fail "V lien : $(code)"
neuf; echo 0 > "$Z/sys/class/block/sda25/ro"; zs "$Z/out"
[ "$(code)" = 1 ] && ! grep -q '^mount' "$Z/appels" && pass "V system pas en lecture seule (noyau) : rien monté" || fail "V ro noyau"
neuf; echo 0 > "$Z/getro/sda25"; zs "$Z/out"
[ "$(code)" = 1 ] && ! grep -q '^mount' "$Z/appels" && pass "V system pas en lecture seule (getro) : rien monté" || fail "V getro"
neuf; echo 11673601 > "$Z/sys/class/block/sda25/size"; zs "$Z/out"
[ "$(code)" = 1 ] && ! grep -q '^mount' "$Z/appels" && pass "V autre taille : rien monté (règle 12)" || fail "V taille"
neuf; part sda40 system 11673600; zs "$Z/out"
[ "$(code)" = 1 ] && ! grep -q '^mount' "$Z/appels" && pass "V deux partitions system : rien monté" || fail "V deux"
neuf; rm -rf "$Z/sys/class/block/sda25"; zs "$Z/out"
[ "$(code)" = 1 ] && ! grep -q '^mount' "$Z/appels" && pass "V pas de partition system : rien" || fail "V absente"
neuf; rm -rf "$Z/erofs/sda25"; zs "$Z/out"
[ "$(code)" = 1 ] && propre && pass "V pas EROFS (montage refusé) : pas de version, rien de monté" || fail "V pas erofs"
neuf; echo "/dev/sda25 /ailleurs erofs ro 0 0" > "$Z/mounts"; zs "$Z/out"
[ "$(code)" = 1 ] && ! grep -q '^mount' "$Z/appels" && pass "V system déjà monté ailleurs : rien" || fail "V déjà monté"
neuf; : > "$Z/umount-refuse"; zs "$Z/out"
[ "$(code)" = 3 ] && grep -q 'reste monte' "$Z/sortie" && pass "V démontage refusé : code 3" || fail "V umount refusé : $(code)"
neuf; zs; a=$(code); zs relatif; b=$(code); zs "$Z/out" x; c=$(code)
[ "$a:$b:$c" = 2:2:2 ] && [ ! -s "$Z/appels" ] && pass "V usage : code 2, rien" || fail "V usage $a $b $c"
c=$(grep -v '^[[:space:]]*#' "$ZSV")
! grep -qE 'zufs|zflash|zdata|userdata|efs|--setrw|rw,|remount|(^|[;&|[:space:]])(dd|mkfs[.a-z0-9]*|blkdiscard)[[:space:]]' <<<"$c" &&
	pass "V ni zufs, ni écriture, ni userdata, ni efs dans le code" || fail "V mots interdits"

echo "--- U : zrecovery-ui.sh (les trois issues de zsysver)"
ui() {	# ui CODE_ZSYSVER : ce que le lanceur exécute
	local d; d=$(mktemp -d "$T/u.XXXXXX")
	sed -e "s#/bin/zufs#true#; s#/bin/zsysver#sh -c 'exit $1' x#; s#exec /bin/zrecovery#exec echo zrecovery#; s#/run/#$d/#g" "$UI" > "$d/ui.sh"
	dash "$d/ui.sh"; cat "$d/zrecovery.log"
}
o=$(ui 0); case $o in "zrecovery --systeme "*/zr-systeme) pass "U code 0 : zrecovery --systeme" ;; *) fail "U 0 : $o" ;; esac
o=$(ui 1); [ "$o" = zrecovery ] && pass "U code 1 : zrecovery, sans version" || fail "U 1 : $o"
o=$(ui 3); case $o in *"system reste monte"*"zrecovery --sans-stockage") pass "U code 3 : sans stockage" ;; *) fail "U 3 : $o" ;; esac

echo "--- M : masque du relevé (releve-recovery-b1lte.sh)"
sed -n '/^masquer() {$/,/^}$/p' "$SRC/scripts/releve-recovery-b1lte.sh" > "$T/mq.sh"
# shellcheck source=/dev/null
. "$T/mq.sh"
H=0fcff62d922953b0fe38e4896abe41b0923a5258de5c564b3f66d1676895d05a
[ "$(echo "sha $H" | masquer)" = "sha $H" ] && pass "M une empreinte n'est plus masquée" || fail "M empreinte : $(echo "sha $H" | masquer)"
[ "$(echo "imei 111111111111111 lu" | masquer)" = "imei [masque] lu" ] && pass "M un IMEI isolé est masqué" || fail "M imei"
[ "$(printf '111111111111111,111111111111111\n' | masquer)" = "[masque],[masque]" ] && pass "M deux IMEI séparés par un seul signe" || fail "M deux"
[ "$(echo "1111111111111111 x" | masquer)" = "[masque] x" ] && pass "M IMEISV (16 chiffres)" || fail "M 16"
[ "$(echo "mac 00:00:00:00:00:00" | masquer)" = "mac [mac]" ] && pass "M adresse MAC" || fail "M mac"

echo
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
