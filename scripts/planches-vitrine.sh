#!/bin/bash
# planches-vitrine.sh : une planche par appli de la 0.6 (cinq écrans de
# téléphone côte à côte), à partir des rendus COMMITÉS par les shells de
# chaque appli, lus dans Git sur leur branche (jamais recalculés ici), et des
# rendus de Messages faits par son essai. Sortie : docs/vitrine/06/<appli>.png
# et docs/vitrine/06/LISEZ-MOI.md (sources : branche, commit, fichiers).
# Rien n'est publié : la vitrine ne change que par scripts/publier-vitrine.sh.
# Dans WSL : bash scripts/planches-vitrine.sh [--essai]
#   --essai : vérifie que chaque rendu cité existe, sans rien écrire.
# Écrit pour ztOS beyond1lte (shell 2 de la 0.6), 2026-12-14.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
# Le dépôt principal (le .git d'un worktree pointe vers un chemin Windows)
GITDIR=${GITDIR:-$(cd "$SRC" && git rev-parse --git-common-dir 2>/dev/null)}
[ -d "$GITDIR" ] || { echo "dossier .git du dépôt introuvable : GITDIR=<dépôt>/.git (un worktree vu depuis WSL ne le donne pas)"; exit 2; }
G() { git --git-dir="$GITDIR" "$@"; }
SORTIE="$SRC/docs/vitrine/06"
ESSAI=0
[ "${1:-}" = "--essai" ] && ESSAI=1
command -v ffmpeg > /dev/null || { echo "ffmpeg absent"; exit 2; }

# appli | branche | dossier | cinq écrans (sans .png), dans l'ordre de la planche
PLANCHES='fichiers|origin/06-s03-coeur|applis/fichiers/rendus|fichiers-racine fichiers-documents fichiers-tuiles fichiers-recents fichiers-proprietes
galerie|origin/06-s25-galerie|applis/galerie/rendus|chrono albums vue vue-menu retouche
horloge|origin/06-s23-horloge|applis/horloge/rendus|horloge-alarmes horloge-alarme horloge-monde horloge-chrono horloge-minuteurs
magasin|origin/06-s03-coeur|applis/magasin/rendus|magasin-catalogue magasin-detail magasin-progression magasin-installees magasin-recherche
musique|origin/06-s24-musique|applis/musique/rendus|musique-albums musique-album musique-lecteur musique-artistes musique-file
navigateur|origin/06-s26-navigateur|applis/navigateur/rendus|navigateur-page navigateur-onglets navigateur-favoris navigateur-historique navigateur-menu'

T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
manque=0
ok=0
[ "$ESSAI" = 1 ] || mkdir -p "$SORTIE"
{
	echo "# Planches de la vitrine, 0.6"
	echo
	echo "Une planche par appli : cinq écrans de téléphone, tirés des rendus **commités** par le shell de l'appli (lus dans Git, pas recalculés). Rien n'est publié d'ici : la vitrine ne change que par \`scripts/publier-vitrine.sh\`. Refaites par \`scripts/planches-vitrine.sh\` (dans WSL)."
	echo
	echo "| Planche | Source (branche, commit) | Écrans, de gauche à droite |"
	echo "|---|---|---|"
} > "$T/lisez-moi.md"

planche() {	# $1 appli, $2 libellé de la source, $3... images
	local appli=$1 source=$2
	shift 2
	local n=$# entrees=() filtre="" i=0
	for f in "$@"; do
		entrees+=(-i "$f")
		filtre+="[$i:v]scale=360:664:force_original_aspect_ratio=decrease,pad=392:696:(ow-iw)/2:(oh-ih)/2:color=0x1a1a1a[v$i];"
		i=$((i + 1))
	done
	local pile=""
	for ((i = 0; i < n; i++)); do pile+="[v$i]"; done
	if [ "$n" -gt 1 ]; then filtre+="${pile}hstack=inputs=$n,pad=iw+32:ih+32:16:16:color=0x1a1a1a[p]"
	else filtre+="${pile}pad=iw+32:ih+32:16:16:color=0x1a1a1a[p]"; fi
	# -nostdin : sans lui, ffmpeg lit l'entrée de la boucle (la liste des planches)
	if ffmpeg -nostdin -loglevel error -y "${entrees[@]}" -filter_complex "$filtre" -map "[p]" -frames:v 1 "$SORTIE/$appli.png"; then
		echo "OK $appli : $n écrans ($source)"
		ok=$((ok + 1))
	else
		echo "KO $appli : ffmpeg a échoué"
		manque=$((manque + 1))
	fi
}

while IFS='|' read -r appli branche dossier ecrans; do
	commit=$(G rev-parse --short "$branche" 2>/dev/null) || { echo "KO $appli : branche $branche absente"; manque=$((manque + 1)); continue; }
	images=()
	noms=()
	for e in $ecrans; do
		if G cat-file -e "$branche:$dossier/$e.png" 2>/dev/null; then
			G show "$branche:$dossier/$e.png" > "$T/$appli-$e.png"
			images+=("$T/$appli-$e.png")
			noms+=("\`$e\`")
		else
			echo "  $appli : $dossier/$e.png absent sur $branche (écran sauté)"
			manque=$((manque + 1))
		fi
	done
	[ "${#images[@]}" -gt 0 ] || { echo "KO $appli : aucun écran"; continue; }
	if [ "$ESSAI" = 1 ]; then echo "OK $appli : ${#images[@]} écrans trouvés"; ok=$((ok + 1)); continue; fi
	planche "$appli" "$branche $commit" "${images[@]}"
	echo "| [$appli.png]($appli.png) | \`${branche#origin/}\` \`$commit\`, \`$dossier/\` | $(IFS=,; echo "${noms[*]}" | sed 's/,/, /g') |" >> "$T/lisez-moi.md"
done <<< "$PLANCHES"

# Messages (shell 2) : ses rendus ne sont pas commités ; l'essai de l'appli
# les fait (données inventées, en français) dans un dossier jetable.
if [ "$ESSAI" = 0 ]; then
	M=$(mktemp -d)
	mkdir -p "$M/.config/ztmetro" "$M/sorties"
	echo "language = fr" > "$M/.config/ztmetro/config"
	cd "$SRC/applis" || exit 2
	SC=$(ls commun/*.c commun/*/*.c | grep -v -e '^commun/tests/' -e '^commun/test/' | tr '\n' ' ')
	O="$(dirname "$(bash "$SRC/scripts/banc-natif.sh" sorties)")"
	# « ztmessages --render PAGE » : la base d'exemple inventée (personnes et
	# numéros de fiction), comme scripts/visuels-vitrine.sh
	pages="fils fil choisir nouveau recherche"
	if bash "$SRC/scripts/banc-natif.sh" applis SRC_COMMUN="$SC" "$O/bin/ztmessages" > "$T/m.log" 2>&1; then
		im=()
		for p in $pages; do
			bash "$SRC/scripts/banc-natif.sh" lancer env -u XDG_DATA_HOME -u XDG_RUNTIME_DIR HOME="$M" \
				"$O/bin/ztmessages" --render "$p" "$M/sorties/$p.png" >> "$T/m.log" 2>&1 &&
				[ -f "$M/sorties/$p.png" ] && im+=("$M/sorties/$p.png")
		done
		[ "${#im[@]}" = 5 ] || { echo "  messages : ${#im[@]} rendus sur 5"; manque=$((manque + 1)); }
		planche messages "ztmessages --render, 06-s02-rapide" "${im[@]}"
		echo "| [messages.png](messages.png) | \`06-s02-rapide\`, \`ztmessages --render\` (exemples inventés ; pas commités : refaits par le script) | \`$(echo $pages | sed 's/ /`, `/g')\` |" >> "$T/lisez-moi.md"
	else
		echo "KO messages : Messages pas construit (voir ci-dessous)"
		tail -n 8 "$T/m.log"
		manque=$((manque + 1))
	fi
	rm -rf "${M:?}"
	# Téléphone et Contacts : pas de rendus commités par leurs shells ; ceux de
	# scripts/visuels-vitrine.sh (banc natif, données inventées), s'il a tourné
	V=${VISUELS:-$SRC/releves/visuels-vitrine}
	for pl in "telephone|04-telephone 05-clavier 06-appel-entrant" "contacts|09-contacts 10-fiche"; do
		appli=${pl%%|*}
		im=()
		for e in ${pl#*|}; do [ -f "$V/$e.png" ] && im+=("$V/$e.png"); done
		if [ "${#im[@]}" -gt 0 ]; then
			planche "$appli" "visuels-vitrine.sh" "${im[@]}"
			echo "| [$appli.png]($appli.png) | \`06-s02-rapide\`, \`scripts/visuels-vitrine.sh\` (banc natif, exemples inventés ; écrans en anglais) | \`$(echo ${pl#*|} | sed 's/ /`, `/g')\` |" >> "$T/lisez-moi.md"
		else
			echo "  $appli : pas de rendus dans $V (lancer scripts/visuels-vitrine.sh) : pas de planche"
		fi
	done
	{
		echo
		echo "Les écrans sont ceux que chaque shell a commités, dans la langue où il les a faits. Téléphone et Contacts n'ont pas de rendus commités par leurs shells : leurs planches viennent de \`scripts/visuels-vitrine.sh\`."
	} >> "$T/lisez-moi.md"
	cp "$T/lisez-moi.md" "$SORTIE/LISEZ-MOI.md"
fi
echo "== $ok OK, $manque KO"
[ "$manque" = 0 ]
