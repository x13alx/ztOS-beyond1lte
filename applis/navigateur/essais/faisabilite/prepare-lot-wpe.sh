#!/bin/bash
# prepare-lot-wpe.sh : assemble, dans WSL, le lot de l'essai de faisabilité de
# WPE WebKit (ztOS 0.6, shell 26, Navigateur, lot 1).
#
# Le système du téléphone est en lecture seule (forme B) : rien ne peut y être
# installé. Le lot est donc un dossier « racine/usr » fait des paquets qui
# manquent à l'image, que essai-wpe.sh pose dans un tmpfs sous /run et
# superpose à /usr dans un espace de montage privé, le temps de l'essai.
#
# Sans root, sans le téléphone, sans rien écrire dans le dépôt ni dans la
# racine de l'image. Réseau : le miroir d'Arch Linux ARM seulement.
#
#   prepare-lot-wpe.sh [--travail DOSSIER] [--racine DOSSIER] [--bases DOSSIER]
#                      [--sans-essai] [paquet...]
#
#   --travail  dossier de travail, hors dépôt (défaut : ~/src/s26-essai-wpe)
#   --racine   racine arm64 de l'image, lue seulement
#              (défaut : ~/src/b1-image-formeb/root)
#   --bases    dossier de core.db, extra.db, alarm.db déjà téléchargés ;
#              sans cette option ils sont pris au miroir
#   --sans-essai  ne pas lancer l'essai de liaison sous qemu
#   paquet...  paquets voulus (défaut : wpewebkit)
#
# Produit dans le dossier de travail :
#   essai-wpe.tar.zst          le lot (racine/, page/, LISTE, VERSION)
#   essai-wpe.tar.zst.sha256   son empreinte
#   liste.txt                  les paquets nouveaux (nom, version, tailles)
#   liaison.txt                résultat de l'essai de liaison sous qemu
#
# Contrôles faits ici : empreinte SHA-256 de chaque paquet contre la base du
# dépôt ; signature de chaque paquet par une clé du trousseau archlinuxarm de
# l'image ; aucun fichier du lot ne remplace un fichier de l'image ; toutes
# les bibliothèques demandées par les programmes de WPE sont trouvées dans
# l'image plus le lot (essai sous qemu, dans un espace de noms sans root).
set -euo pipefail

ICI="$(cd "$(dirname "$0")" && pwd)"
TRAVAIL="$HOME/src/s26-essai-wpe"
RACINE="$HOME/src/b1-image-formeb/root"
BASES=""
ESSAI=1
MIROIR="http://mirror.archlinuxarm.org/aarch64"
PAQUETS=()

die() { echo "prepare-lot-wpe : $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
	case "$1" in
	--travail) TRAVAIL="$2"; shift 2 ;;
	--racine) RACINE="$2"; shift 2 ;;
	--bases) BASES="$2"; shift 2 ;;
	--sans-essai) ESSAI=0; shift ;;
	-h|--help) sed -n '2,36p' "$0"; exit 0 ;;
	-*) die "option inconnue : $1" ;;
	*) PAQUETS+=("$1"); shift ;;
	esac
done
[ ${#PAQUETS[@]} -gt 0 ] || PAQUETS=(wpewebkit)

for o in bsdtar curl zstd python3 gpg sha256sum glib-compile-schemas; do
	command -v "$o" >/dev/null || die "outil absent : $o"
done
LOCAL="$RACINE/usr/lib/ztos/pacman/local"
[ -d "$LOCAL" ] || LOCAL="$RACINE/var/lib/pacman/local"
[ -d "$LOCAL" ] || die "base de pacman de l'image introuvable sous $RACINE"
TROUSSEAU="$RACINE/usr/share/pacman/keyrings/archlinuxarm.gpg"
[ -f "$TROUSSEAU" ] || die "trousseau absent : $TROUSSEAU"
case "$TRAVAIL" in /mnt/*) die "le dossier de travail doit être dans WSL, pas sous /mnt" ;; esac

mkdir -p "$TRAVAIL/paquets" "$TRAVAIL/sync"

# --- 1. bases des dépôts ---
if [ -n "$BASES" ]; then
	for d in core extra alarm; do cp -f "$BASES/$d.db" "$TRAVAIL/sync/$d.db"; done
else
	for d in core extra alarm; do
		echo "base $d"
		curl -fsSL -o "$TRAVAIL/sync/$d.db.part" "$MIROIR/$d/$d.db"
		mv -f "$TRAVAIL/sync/$d.db.part" "$TRAVAIL/sync/$d.db"
	done
fi

# --- 2. paquets nouveaux ---
python3 "$ICI/lot-wpe.py" "$LOCAL" "$TRAVAIL/sync" "${PAQUETS[@]}" >"$TRAVAIL/liste.txt"
[ -s "$TRAVAIL/liste.txt" ] || die "rien à ajouter : ${PAQUETS[*]} déjà dans l'image"
echo "paquets nouveaux : $(wc -l <"$TRAVAIL/liste.txt")"

# --- 3. téléchargement, empreinte, signature ---
GNUPG="$TRAVAIL/gnupg"
if [ ! -d "$GNUPG" ]; then
	mkdir -m 700 "$GNUPG"
	gpg --homedir "$GNUPG" --batch --quiet --import "$TROUSSEAU"
fi
while read -r nom version depot fichier sha _c _i; do
	f="$TRAVAIL/paquets/$fichier"
	if [ ! -s "$f" ] || [ "$(sha256sum "$f" | cut -d' ' -f1)" != "$sha" ]; then
		curl -fsSL -o "$f.part" "$MIROIR/$depot/$fichier"
		mv -f "$f.part" "$f"
	fi
	[ "$(sha256sum "$f" | cut -d' ' -f1)" = "$sha" ] || die "empreinte fausse : $fichier"
	[ -s "$f.sig" ] || { curl -fsSL -o "$f.sig.part" "$MIROIR/$depot/$fichier.sig"; mv -f "$f.sig.part" "$f.sig"; }
	gpg --homedir "$GNUPG" --batch --status-fd 1 --verify "$f.sig" "$f" 2>/dev/null |
		grep -q '^\[GNUPG:\] VALIDSIG ' || die "signature refusée : $fichier"
	echo "  $nom $version : empreinte et signature bonnes"
done <"$TRAVAIL/liste.txt"

# gpg lance un agent pour ce trousseau : on ne le laisse pas derrière nous
gpgconf --homedir "$GNUPG" --kill gpg-agent 2>/dev/null || true

# --- 4. extraction ---
LOT="$TRAVAIL/lot"
rm -rf "${LOT:?}"
mkdir -p "$LOT/racine"
while read -r _n _v _d fichier _reste; do
	bsdtar -xf "$TRAVAIL/paquets/$fichier" -C "$LOT/racine" --no-same-owner \
		--exclude '.PKGINFO' --exclude '.MTREE' --exclude '.BUILDINFO' --exclude '.INSTALL' \
		--exclude '.CHANGELOG' --exclude 'usr/include' --exclude 'usr/share/doc' \
		--exclude 'usr/share/gtk-doc' --exclude 'usr/share/man' --exclude 'usr/share/info' \
		--exclude 'usr/share/gir-1.0'
done <"$TRAVAIL/liste.txt"
# Seul /usr est superposé sur le téléphone : ce qui est ailleurs est noté.
( cd "$LOT/racine" && find . -mindepth 1 ! -path ./usr ! -path "./usr/*" ! -type d | sort ) >"$TRAVAIL/hors-usr.txt"

# aucun fichier du lot ne doit remplacer un fichier de l'image
( cd "$LOT/racine" && find usr ! -type d | sort ) | while read -r f; do
	if [ -e "$RACINE/$f" ] || [ -L "$RACINE/$f" ]; then echo "$f"; fi
done >"$TRAVAIL/remplaces.txt"
[ ! -s "$TRAVAIL/remplaces.txt" ] || die "le lot remplacerait des fichiers de l'image : voir $TRAVAIL/remplaces.txt"

# --- 5. schémas GSettings : la table compilée doit couvrir image + lot ---
SCH="$TRAVAIL/schemas"
rm -rf "${SCH:?}"
mkdir -p "$SCH" "$LOT/racine/usr/share/glib-2.0/schemas"
cp -f "$RACINE"/usr/share/glib-2.0/schemas/*.xml "$SCH/" 2>/dev/null || true
cp -f "$RACINE"/usr/share/glib-2.0/schemas/*.override "$SCH/" 2>/dev/null || true
cp -f "$LOT"/racine/usr/share/glib-2.0/schemas/*.xml "$SCH/" 2>/dev/null || true
glib-compile-schemas --strict "$SCH" 2>"$TRAVAIL/schemas.log" || glib-compile-schemas "$SCH" 2>>"$TRAVAIL/schemas.log"
cp -f "$SCH/gschemas.compiled" "$LOT/racine/usr/share/glib-2.0/schemas/gschemas.compiled"

# --- 6. page d'essai, liste, version ---
mkdir -p "$LOT/page"
cp -f "$ICI/page/essai.html" "$ICI/page/serveur.py" "$ICI/../wpe/serveur-essai.py" "$LOT/page/"
# la séance du navigateur (essai-wpe.sh seance) : ztnavigateur construit avec
# WPE par scripts/navigateur-wpe-appli-arm64.sh, s'il est là
if [ -x "$TRAVAIL/ztnavigateur-wpe" ]; then
	mkdir -p "$LOT/racine/usr/lib/ztos-essai"
	cp -f "$TRAVAIL/ztnavigateur-wpe" "$LOT/racine/usr/lib/ztos-essai/ztnavigateur"
	echo "ztnavigateur (WPE) ajouté au lot, pour la séance"
fi
cut -d' ' -f1,2,3,6,7 "$TRAVAIL/liste.txt" >"$LOT/LISTE"
{
	echo "lot de l'essai de faisabilité de WPE WebKit (ztOS 0.6, shell 26)"
	echo "paquets : $(awk '{printf "%s%s-%s", s, $1, $2; s=" "}' "$TRAVAIL/liste.txt")"
	echo "image de référence : $(cat "$RACINE/etc/os-release" 2>/dev/null | sed -n 's/^PRETTY_NAME=//p' | tr -d '"')"
} >"$LOT/VERSION"

# --- 7. essai de liaison sous qemu, sans root ---
if [ "$ESSAI" = 1 ]; then
	"$ICI/essai-liaison.sh" "$RACINE" "$LOT/racine" | tee "$TRAVAIL/liaison.txt"
	grep -q '^LIAISON : bonne' "$TRAVAIL/liaison.txt" || die "essai de liaison manqué : voir $TRAVAIL/liaison.txt"
fi

# --- 8. archive ---
A="$TRAVAIL/essai-wpe.tar.zst"
tar -C "$LOT" --owner=0 --group=0 --numeric-owner -cf - . | zstd -q -10 -T0 -f -o "$A"
( cd "$TRAVAIL" && sha256sum essai-wpe.tar.zst >essai-wpe.tar.zst.sha256 )
echo
echo "lot : $A"
echo "  archive : $(du -m "$A" | cut -f1) Mio ; posé : $(du -sm "$LOT" | cut -f1) Mio"
echo "  $(cat "$A.sha256")"
[ ! -s "$TRAVAIL/hors-usr.txt" ] || echo "  fichiers hors de /usr (non posés sur le téléphone) : $(wc -l <"$TRAVAIL/hors-usr.txt"), voir $TRAVAIL/hors-usr.txt"
