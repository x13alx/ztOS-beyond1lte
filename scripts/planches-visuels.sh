#!/bin/bash
# planches-visuels.sh VISUELS SORTIE : une planche par appli de la 0.6 (ses
# écrans de téléphone côte à côte), à partir des écrans d'UNE langue dessinés
# par scripts/visuels-vitrine.sh (LANGUE=fr ou en, OUT=VISUELS). Chaque jeu de
# la vitrine est ainsi dans une seule langue (suite 5 du shell 2). Rien n'est
# publié : la vitrine ne change que par scripts/publier-vitrine.sh.
# Dans WSL. Dernière ligne : « == N OK, N KO ». Écrit pour ztOS beyond1lte, 2026-12-14.
set -u
V=${1:?usage : planches-visuels.sh VISUELS SORTIE}
S=${2:?usage : planches-visuels.sh VISUELS SORTIE}
command -v ffmpeg > /dev/null || { echo "ffmpeg absent"; exit 2; }
[ -f "$V/VISUELS.txt" ] || { echo "$V : pas de VISUELS.txt (lancer scripts/visuels-vitrine.sh)"; exit 2; }
mkdir -p "$S"

# appli | écrans de visuels-vitrine.sh, dans l'ordre de la planche
PLANCHES='telephone|04-telephone 05-clavier 06-appel-entrant
messages|07-messages 08-conversation
contacts|09-contacts 10-fiche
horloge|11-horloge 12-monde
musique|13-musique 14-lecteur
galerie|16-galerie 17-albums
fichiers|18-fichiers
navigateur|19-onglets'

ok=0 ko=0
while IFS='|' read -r appli ecrans; do
	entrees=() filtre="" pile="" i=0
	for e in $ecrans; do
		[ -f "$V/$e.png" ] || { echo "KO $appli : $e.png absent"; ko=$((ko + 1)); continue 2; }
		entrees+=(-i "$V/$e.png")
		filtre+="[$i:v]scale=360:664:force_original_aspect_ratio=decrease,pad=392:696:(ow-iw)/2:(oh-ih)/2:color=0x1a1a1a[v$i];"
		pile+="[v$i]"
		i=$((i + 1))
	done
	if [ "$i" -gt 1 ]; then filtre+="${pile}hstack=inputs=$i,pad=iw+32:ih+32:16:16:color=0x1a1a1a[p]"
	else filtre+="${pile}pad=iw+32:ih+32:16:16:color=0x1a1a1a[p]"; fi
	# -nostdin : ffmpeg ne lit pas la liste des planches
	if ffmpeg -nostdin -loglevel error -y "${entrees[@]}" -filter_complex "$filtre" -map "[p]" -frames:v 1 "$S/06-$appli.png" &&
		[ "$(stat -c %s "$S/06-$appli.png")" -le 409600 ]; then
		echo "OK $appli : $i écran(s), $(($(stat -c %s "$S/06-$appli.png") / 1024)) Ko"
		ok=$((ok + 1))
	else
		echo "KO $appli : ffmpeg, ou plus de 400 Ko"
		ko=$((ko + 1))
	fi
done <<< "$PLANCHES"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
