#!/bin/bash
# essai-liaison.sh : toutes les bibliothèques demandées par les programmes du
# lot sont-elles trouvées dans l'image plus le lot ? (ztOS 0.6, shell 26.)
#
#   essai-liaison.sh RACINE_IMAGE RACINE_DU_LOT
#
# Dans WSL, sans root : un espace de noms d'utilisateur et de montage privé,
# où le /usr du lot est superposé (overlayfs, lecture seule) au /usr de la
# racine arm64 de l'image, exactement comme essai-wpe.sh le fait sur le
# téléphone. Les programmes arm64 passent par qemu (binfmt, drapeau F).
# Rien n'est écrit dans la racine de l'image : le montage disparaît avec le
# processus. Dernière ligne : « LIAISON : bonne » ou « LIAISON : manquée ».
set -euo pipefail
[ $# -eq 2 ] || { sed -n '2,13p' "$0"; exit 2; }
RACINE="$(cd "$1" && pwd)"
LOT="$(cd "$2" && pwd)"
[ -d "$RACINE/usr/lib" ] && [ -d "$LOT/usr/lib" ] || { echo "essai-liaison : racines incomplètes" >&2; exit 2; }
grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64 2>/dev/null ||
	{ echo "essai-liaison : qemu-aarch64 absent de binfmt_misc, ou sans le drapeau F" >&2; exit 2; }

# les fichiers ELF du lot, vus depuis la racine superposée
ELFS="$(cd "$LOT" && find usr -type f \( -name '*.so' -o -name '*.so.*' -o -perm -u+x \) | sort | while read -r f; do
	[ "$(head -c 4 "$f" | od -An -c | tr -d ' ')" = '177ELF' ] && echo "/$f"
done)"

unshare --user --map-root-user --mount --propagation private bash -s "$RACINE" "$LOT" "$ELFS" <<'DEDANS'
set -eu
RACINE="$1"; LOT="$2"; ELFS="$3"
mount -t overlay overlay -o ro,lowerdir="$LOT/usr:$RACINE/usr" "$RACINE/usr"
mount --rbind /dev "$RACINE/dev"
mount --rbind /proc "$RACINE/proc"
dans() { chroot "$RACINE" /usr/bin/env -i PATH=/usr/bin HOME=/tmp LANG=C.UTF-8 "$@"; }
n=0; manque=0
for f in $ELFS; do
	n=$((n + 1))
	sortie="$(dans /usr/lib/ld-linux-aarch64.so.1 --list "$f" 2>&1 || true)"
	if echo "$sortie" | grep -q 'not found'; then
		manque=$((manque + 1))
		echo "MANQUE pour $f :"
		echo "$sortie" | grep 'not found' | sed 's/^/    /'
	fi
done
echo "fichiers ELF du lot examinés : $n ; avec une bibliothèque introuvable : $manque"
echo "--- MiniBrowser --version"
dans /usr/lib/wpe-webkit-2.0/MiniBrowser --version 2>&1 | head -5 || true
echo "--- MiniBrowser --help-all"
dans /usr/lib/wpe-webkit-2.0/MiniBrowser --help-all 2>&1 | head -80 || true
if [ "$n" -gt 0 ] && [ "$manque" = 0 ]; then echo "LIAISON : bonne"; else echo "LIAISON : manquée"; fi
DEDANS
