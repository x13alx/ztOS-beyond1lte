#!/bin/bash
# test-terminal-b1lte : le Terminal de ztOS 0.6 (shell 26, ligne 7.2 a) à
# vide : le foot.ini de la surcouche, l'entrée « Terminal », le fragment
# couche.d/60-terminal.sh (pose et contrôle) sur de fausses racines et ses
# pièges. Sans root, sans téléphone, sans la racine arm64 (2 s).
#
#   scripts/test-terminal-b1lte.sh [--complet]
#
# --complet : en plus, foot 1.28 lui-même lit le fichier (foot --check-config)
# dans la racine arm64 de l'image, par qemu, dans un espace de noms sans root
# (ZT_RACINE, défaut ~/src/b1-image-formeb/root) ; « AV » si elle manque.
# Écrit pour ztOS beyond1lte, 2026-12-14.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
DEV=$SRC/devices/samsung-beyond1lte
INI=$DEV/overlay/etc/xdg/foot/foot.ini
ENT=$DEV/overlay/usr/local/share/applications/foot.desktop
FRAG=$DEV/couche.d/60-terminal.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-terminal.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
ok=0 ko=0 av=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@" > /dev/null 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (résultat : $r, attendu $a)"; ko=$((ko + 1)); fi
}

echo "== le texte"
attendu oui "foot.ini : fins de ligne LF, pas de tabulation en tête de clé" bash -c '! grep -q $'"'"'\r'"'"' "$1" && ! grep -qE "^[[:space:]]+[a-z]" "$1"' _ "$INI"
attendu oui "foot.ini : chaque ligne active est une section ou clé=valeur" bash -c '! grep -vE "^[[:space:]]*(#|$)" "$1" | grep -qvE "^(\[[a-z-]+\]|[a-z0-9-]+=.+)$"' _ "$INI"
attendu oui "foot.ini : aucune clé écrite deux fois dans une section" bash -c '
	[ -z "$(grep -vE "^[[:space:]]*(#|$)" "$1" | awk "/^\[/ {s=\$0; next} {split(\$0, a, \"=\"); print s \" \" a[1]}" | sort | uniq -d)" ]' _ "$INI"
attendu oui "fragment : syntaxe" bash -n "$FRAG"
attendu oui "entrée : syntaxe d'une entrée de bureau" bash -c 'grep -qx "\[Desktop Entry\]" "$1" && grep -qx "Type=Application" "$1"' _ "$ENT"

echo "== le fragment sur de fausses racines"
die() { echo "die : $*" >&2; exit 1; }	# comme dans layer.sh : arrête tout
sous() { ( "$@" ); }	# la pose dans un sous-shell, pour qu'un die n'arrête pas l'essai
dans_R() { local p; for p; do case $(realpath -m -- "$p") in "$R" | "$R"/*) ;; *) die "hors racine : $p" ;; esac; done; }
# shellcheck source=/dev/null
. "$FRAG"
racine() {	# racine NOM : une fausse racine bonne
	local r=$T/$1
	mkdir -p "$r/etc/xdg/foot" "$r/usr/local/share/applications" "$r/usr/bin" "$r/usr/share/fonts/noto"
	cp "$INI" "$r/etc/xdg/foot/foot.ini"
	cp "$ENT" "$r/usr/local/share/applications/foot.desktop"
	: > "$r/usr/share/fonts/noto/NotoSansMono-Regular.ttf"
	printf '#!/bin/sh\n' > "$r/usr/bin/foot"; chmod 755 "$r/usr/bin/foot"
	echo "$r"
}
R=$(racine bonne)
chmod 600 "$R/etc/xdg/foot/foot.ini"; echo "# fichier du paquet" > "$R/etc/xdg/foot/foot.ini.pacnew"
attendu oui "pose : passe sur une racine bonne" sous pose_terminal
attendu oui "pose : droits 644" bash -c '[ "$(stat -c %a "$1")" = 644 ]' _ "$R/etc/xdg/foot/foot.ini"
attendu oui "pose : le fichier du paquet posé à côté est retiré" bash -c '[ ! -e "$1.pacnew" ]' _ "$R/etc/xdg/foot/foot.ini"
attendu oui "contrôle : racine bonne acceptée" controle_terminal "$R"
avant=$(cd "$R" && find . -type f -exec sha256sum {} + | sort | sha256sum)
controle_terminal "$R" || true
attendu oui "contrôle : n'écrit rien" bash -c '[ "$1" = "$(cd "$2" && find . -type f -exec sha256sum {} + | sort | sha256sum)" ]' _ "$avant" "$R"
chmod -R a-w "$R"
attendu oui "contrôle : accepte une racine en lecture seule (forme B)" controle_terminal "$R"
chmod -R u+w "$R"

piege() {	# piege DESCRIPTION COMMANDE-SUR-LA-RACINE… : le contrôle doit refuser
	local d=$1 r; shift
	r=$(racine "p$((ok + ko))")
	( cd "$r" && "$@" )
	attendu non "piège : $d" controle_terminal "$r"
}
F=etc/xdg/foot/foot.ini
E=usr/local/share/applications/foot.desktop
piege "foot.ini absent" rm "$F"
piege "foot.ini en lien" bash -c "mv $F x.ini && ln -s /x.ini $F"
piege "foot.ini du paquet (tout en commentaire)" bash -c "sed -i 's/^\([^#]\)/# \1/' $F"
piege "foot absent de l'image" rm usr/bin/foot
piege "police absente de l'image" rm usr/share/fonts/noto/NotoSansMono-Regular.ttf
piege "police sans nom de famille (monospace)" sed -i 's/^font=.*/font=monospace:size=8/' "$F"
piege "deux lignes font=" bash -c "sed -i 's/^dpi-aware=no/font=Noto Sans Mono:size=9\n&/' $F"
piege "dpi-aware=yes (taille prise sur la dalle)" sed -i 's/^dpi-aware=no/dpi-aware=yes/' "$F"
piege "identifiant de fenêtre changé (ztMETRO ne reconnaît plus le terminal)" sed -i 's/^dpi-aware=no/&\napp-id=terminal/' "$F"
piege "raccourcis redéfinis" bash -c "printf '[key-bindings]\nclipboard-copy=Control+c\n' >> $F"
piege "curseur clignotant" sed -i 's/^blink=no/blink=yes/' "$F"
piege "blink=no dans une autre section que cursor" bash -c "sed -i 's/^blink=no//' $F && printf '[bell]\nblink=no\n' >> $F"
piege "barre de titre de foot" sed -i 's/^preferred=none/preferred=client/' "$F"
piege "cloche du système" sed -i 's/^system=no/system=yes/' "$F"
piege "fond qui n'est pas noir" sed -i 's/^background=000000/background=242424/' "$F"
piege "une couleur de la palette manque" sed -i '/^bright5=/d' "$F"
piege "une couleur mal écrite" sed -i 's/^regular1=.*/regular1=rouge/' "$F"
piege "fichier du paquet resté à côté" bash -c "echo x > $F.pacnew"
piege "entrée absente" rm "$E"
piege "entrée cachée" bash -c "echo NoDisplay=true >> $E"
piege "entrée qui ne lance pas foot" sed -i 's/^Exec=foot/Exec=kgx/' "$E"
piege "entrée qui ne s'appelle pas Terminal" sed -i 's/^Name=Terminal/Name=Foot/' "$E"

R=$(racine lien)
mv "$R/etc/xdg/foot/foot.ini" "$T/dehors.ini"; ln -s "$T/dehors.ini" "$R/etc/xdg/foot/foot.ini"
attendu non "pose : refuse un foot.ini en lien vers l'extérieur" sous pose_terminal
attendu oui "pose refusée : le fichier visé hors de la racine est intact" bash -c '[ "$(stat -c %a "$1")" != 644 ] || cmp -s "$1" "$2"' _ "$T/dehors.ini" "$INI"

echo "== la tuile et les paquets"
attendu oui "tuile Terminal → foot dans la surcouche" grep -qx 'medium | accent | Terminal | terminal | foot' "$DEV/overlay/etc/skel/.config/ztmetro/tiles"
attendu oui "foot et foot-terminfo dans packages.txt" bash -c 'grep -qx foot "$1" && grep -qx foot-terminfo "$1"' _ "$DEV/packages.txt"

if [ "${1:-}" = --complet ]; then
	echo "== foot lit le fichier (racine arm64, qemu)"
	RA=${ZT_RACINE:-$HOME/src/b1-image-formeb/root}
	if [ -x "$RA/usr/bin/foot" ] && grep -q '^flags:.*F' /proc/sys/fs/binfmt_misc/qemu-aarch64 2>/dev/null; then
		lit() {	# lit FICHIER : foot --check-config dans la racine, rien n'y est écrit
			unshare --user --map-root-user --mount --propagation private bash -c '
				mount --rbind /dev "$1/dev" && mount --rbind /proc "$1/proc" && mount -t tmpfs t "$1/tmp" &&
				cp "$2" "$1/tmp/foot.ini" &&
				chroot "$1" /usr/bin/env -i PATH=/usr/bin HOME=/tmp LANG=C.UTF-8 foot --check-config --config=/tmp/foot.ini' _ "$RA" "$1"
		}
		attendu oui "foot --check-config accepte notre foot.ini" lit "$INI"
		sed 's/^background=000000/background=zz/' "$INI" > "$T/faux.ini"
		attendu non "foot --check-config refuse une couleur fausse (l'essai voit bien les erreurs)" lit "$T/faux.ini"
	else
		echo "AV  racine arm64 ou qemu absents : foot --check-config non passé"; av=$((av + 1))
	fi
fi

echo "== $ok OK, $ko KO$([ "$av" = 0 ] || echo ", $av AV")"
[ "$ko" = 0 ]
