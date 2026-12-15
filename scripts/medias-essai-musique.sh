#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 24 : les médias d'essai de Musique, fabriqués de toutes
# pièces par ffmpeg (sons de synthèse, pochettes en dégradé : rien n'est repris
# d'ailleurs). Demande de x13alx du 2026-12-14, 21 h 15.
#
#   bash scripts/medias-essai-musique.sh [DOSSIER]     (défaut : ~/Musique/essais-ztos)
#
# Tourne sur le téléphone (envoyé par le pilote du shell 1 : rien ne transite
# que ce script) ou sur le PC. Besoins : bash, ffmpeg (libmp3lame, flac,
# libvorbis, aac, libopus, mjpeg), coreutils. Une minute environ.
#
# 40 morceaux et un fichier abîmé, 6 albums, 4 artistes, 30 Mo au plus,
# MP3, FLAC, Ogg Vorbis, M4A (AAC) et Opus, avec les pièges : pochette
# intégrée, pochette dans le dossier, aucune pochette, grande pochette à
# réduire, accents et caractères hors latin, titre très long, numéros de piste
# et de disque (album double), compilation sans artiste de l'album, morceau
# sans aucune étiquette, morceau à moitié étiqueté, fichier abîmé, fichier qui
# n'est pas de la musique. Ce qu'on doit voir dans Musique : LISEZ-MOI.txt du
# dossier produit.
#
# Un seul dossier, marqué (.essais-ztos) : le script refuse un dossier qui
# existe sans cette marque (jamais rien d'autre écrasé). Pour tout retirer :
#   rm -r -- ~/Musique/essais-ztos && rmdir ~/Musique 2> /dev/null
# (rmdir n'enlève ~/Musique que s'il est vide.)
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -eu
DEST=${1:-$HOME/Musique/essais-ztos}
MARQUE="$DEST/.essais-ztos"

command -v ffmpeg > /dev/null || { echo "MEDIAS_ESSAI : ffmpeg absent, rien n'est fait"; exit 3; }
if [ -e "$DEST" ] && [ ! -e "$MARQUE" ]; then
	echo "MEDIAS_ESSAI : $DEST existe sans la marque .essais-ztos : refusé, rien n'est touché"
	exit 4
fi
mkdir -p "$DEST"
: > "$MARQUE"
T=$(mktemp -d)
trap 'rm -f -- "$T"/*.jpg; rmdir -- "$T"' EXIT

ff() { ffmpeg -hide_banner -loglevel error -nostdin -y "$@"; }

# Une pochette : un dégradé de deux couleurs, CÔTÉ pixels.
pochette() {	# FICHIER R G B CÔTÉ
	ff -f lavfi -i "color=c=black:s=${5}x${5}" -vf \
		"format=rgb24,geq=r='$2*(1-Y/H)+40*Y/H':g='$3*(1-X/W)+60*X/W':b='$4*(0.5+0.5*X/W)'" \
		-frames:v 1 -q:v 4 "$1"
}

# Un son de synthèse : un accord de deux notes qui respire, DURÉE secondes.
son() {	# FRÉQUENCE DURÉE
	echo "aevalsrc=0.22*sin(2*PI*$1*t)*(0.65+0.35*sin(2*PI*0.4*t))*min(1\,t/0.3)*min(1\,($2-t)/0.8)|0.18*sin(2*PI*$1*1.5*t)*(0.65+0.35*sin(2*PI*0.3*t))*min(1\,t/0.3)*min(1\,($2-t)/0.8):s=44100:d=$2"
}

# piste FORMAT FICHIER FRÉQ DURÉE POCHETTE(ou "") ÉTIQUETTES… (clé=valeur)
piste() {
	local format=$1 fichier=$2 freq=$3 duree=$4 couv=$5
	shift 5
	local meta=() code=()
	for e in "$@"; do meta+=(-metadata "$e"); done
	case $format in
	mp3) code=(-c:a libmp3lame -b:a 128k -id3v2_version 3) ;;
	flac) code=(-c:a flac -compression_level 8) ;;
	ogg) code=(-c:a libvorbis -q:a 3) ;;
	m4a) code=(-c:a aac -b:a 128k) ;;
	opus) code=(-c:a libopus -b:a 96k) ;;
	esac
	mkdir -p "$(dirname "$fichier")"
	if [ -n "$couv" ]; then
		ff -f lavfi -i "$(son "$freq" "$duree")" -i "$couv" -map 0:a -map 1:v "${code[@]}" -c:v copy \
			-disposition:v attached_pic -metadata:s:v title="Cover (front)" "${meta[@]}" "$fichier"
	else
		ff -f lavfi -i "$(son "$freq" "$duree")" "${code[@]}" "${meta[@]}" "$fichier"
	fi
}

pochette "$T/hiver.jpg" 230 240 255 600
pochette "$T/large.jpg" 30 120 200 1400	# grande : Musique la réduit à 480 px
pochette "$T/nocturnes.jpg" 80 40 160 500
pochette "$T/compil.jpg" 250 170 40 600

# 1. FLAC, pochette intégrée, accents : 8 morceaux
A="$DEST/Élodie Mérieux/Lumières d'hiver"
i=0
for t in "Été indien" "À l'aube" "Ça ira mieux demain" "Œuvre n° 3" "Noël sous la neige" "Où va le vent ?" \
	"Fenêtre sur cour" "Déjà l'heure"; do
	i=$((i + 1))
	piste flac "$A/$(printf %02d "$i") - $t.flac" $((220 + 22 * i)) $((18 + i)) "$T/hiver.jpg" \
		"title=$t" "artist=Élodie Mérieux" "album=Lumières d'hiver" "album_artist=Élodie Mérieux" \
		"track=$i/8" "date=2021" "genre=Chanson"
done

# 2. MP3, album double (disques 1 et 2), grande pochette intégrée : 10 morceaux
A="$DEST/Les Marées Hautes/Grand Large (Édition intégrale)"
for d in 1 2; do
	for p in 1 2 3 4 5; do
		piste mp3 "$A/CD$d/$d-$(printf %02d "$p") Vague $d.$p.mp3" $((180 + 30 * p + 7 * d)) 16 "$T/large.jpg" \
			"title=Vague $d.$p" "artist=Les Marées Hautes" "album=Grand Large (Édition intégrale)" \
			"album_artist=Les Marées Hautes" "track=$p/5" "disc=$d/2" "date=2015" "genre=Rock"
	done
done

# 3. Ogg Vorbis, pochette dans le dossier (cover.jpg), même artiste qu'en 1 : 6 morceaux
A="$DEST/Élodie Mérieux/Nocturnes"
mkdir -p "$A"
cp "$T/nocturnes.jpg" "$A/cover.jpg"
i=0
for t in "Nocturne en mi" "Nocturne en la" "Insomnie" "Minuit passé" "Lune rousse" "Petit matin"; do
	i=$((i + 1))
	piste ogg "$A/$(printf %02d "$i") $t.ogg" $((160 + 40 * i)) 20 "" \
		"title=$t" "artist=Élodie Mérieux" "album=Nocturnes" "album_artist=Élodie Mérieux" \
		"track=$i" "date=2023" "genre=Classique"
done

# 4. Opus, aucune pochette, artiste hors latin, titre très long : 6 morceaux
A="$DEST/Kōji & the Ångström Quartet/Signaux faibles"
LONG="Un titre délibérément très long pour vérifier que les listes, le lecteur, le mini-lecteur, la carte du centre de notifications et l'écran verrouillé le coupent proprement avec des points de suspension sans rien déborder"
i=0
for t in "東京の雨" "Ångström" "Σήμα" "$LONG" "Сигнал" "Fin de transmission"; do
	i=$((i + 1))
	court=$(printf %s "$t" | cut -c1-40)
	piste opus "$A/$(printf %02d "$i") ${court}.opus" $((300 + 25 * i)) 15 "" \
		"title=$t" "artist=Kōji & the Ångström Quartet" "album=Signaux faibles" \
		"album_artist=Kōji & the Ångström Quartet" "track=$i/6" "date=2024" "genre=Électronique"
done

# 5. M4A (AAC), compilation : un dossier, un titre d'album, quatre artistes, pas d'artiste de l'album : 6 morceaux
A="$DEST/Compilation d'essai ztOS"
i=0
for e in "Élodie Mérieux|Ouverture" "Les Marées Hautes|Ressac" "Kōji & the Ångström Quartet|Interférences" \
	"Orchestre de l'Essai|Accord parfait" "Élodie Mérieux|Retour" "Orchestre de l'Essai|Final"; do
	i=$((i + 1))
	art=${e%%|*} tit=${e#*|}
	piste m4a "$A/$(printf %02d "$i") $tit.m4a" $((200 + 35 * i)) 17 "$T/compil.jpg" \
		"title=$tit" "artist=$art" "album=Compilation d'essai ztOS" "track=$i/6" "date=2026" "genre=Divers"
done

# 6. Pièces détachées (Orchestre de l'Essai) : MP3 et FLAC mêlés, et les pièges : 4 morceaux, 1 abîmé, 1 non-musique
A="$DEST/Orchestre de l'Essai/Pièces détachées"
piste mp3 "$A/01 Mouvement perpétuel.mp3" 262 20 "" "title=Mouvement perpétuel" "artist=Orchestre de l'Essai" \
	"album=Pièces détachées" "album_artist=Orchestre de l'Essai" "track=1" "date=2019"
piste flac "$A/02 Adagio.flac" 294 22 "" "title=Adagio" "artist=Orchestre de l'Essai" \
	"album=Pièces détachées" "album_artist=Orchestre de l'Essai" "track=2" "date=2019"
piste mp3 "$A/piste sans étiquette.mp3" 330 14 ""	# aucune étiquette : le nom du fichier, artiste inconnu
piste flac "$A/04 seulement un titre.flac" 349 12 "" "title=Seulement un titre"	# ni artiste ni album
head -c 3000 /dev/urandom > "$A/05 abîmé.mp3"	# illisible : compté en erreur, jamais montré
printf 'Ce fichier n\x27est pas de la musique : le balayage l\x27ignore.\n' > "$A/notes.txt"

cat > "$DEST/LISEZ-MOI.txt" <<'FIN'
Médias d'essai de Musique (ztOS 0.6), fabriqués par scripts/medias-essai-musique.sh.
Sons de synthèse et pochettes en dégradé : rien n'est repris d'ailleurs.

Ce que Musique doit montrer après « actualiser » (paramètres) :
- 40 morceaux ; le fichier « 05 abîmé.mp3 » compté en erreur, jamais montré ; notes.txt ignoré.
- Albums : Lumières d'hiver (8, pochette bleue claire), Grand Large (Édition intégrale)
  (10, disque 1 puis disque 2, pochette réduite à 480 px), Nocturnes (6, pochette du dossier),
  Signaux faibles (6, sans pochette : couleur tirée du nom), Compilation d'essai ztOS
  (6, rangée sous « Artistes divers »), Pièces détachées (4, de l'Orchestre de l'Essai :
  le morceau sans étiquette y entre sous son nom de fichier, et « Seulement un titre »
  aussi ; ces deux-là ont pour artiste « Artiste inconnu »).
- Artistes : Élodie Mérieux (sous E), Les Marées Hautes (sous M : l'article est ôté),
  Kōji & the Ångström Quartet (sous K), Orchestre de l'Essai (sous O), et Artistes divers,
  Artiste inconnu.
- 6 albums en tout.
- Le titre très long de « Signaux faibles » coupé par des points de suspension partout.
- Recherche : « ete » trouve « Été indien », « marees » trouve « Les Marées Hautes ».

Pour tout retirer : rm -r -- ~/Musique/essais-ztos && rmdir ~/Musique 2> /dev/null
FIN

n=$(find "$DEST" -type f \( -name '*.mp3' -o -name '*.flac' -o -name '*.ogg' -o -name '*.m4a' -o -name '*.opus' \) | wc -l)
taille=$(du -sk "$DEST" | cut -f1)
echo "MEDIAS_ESSAI : $n fichiers audio (dont 1 abîmé), $((taille / 1024)) Mo, dans $DEST"
[ "$taille" -le $((30 * 1024)) ] || { echo "MEDIAS_ESSAI : plus de 30 Mo"; exit 5; }
