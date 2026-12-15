# fragments-b1lte : les fragments des fichiers carrefours (ztOS 0.6, lot O0,
# 2026-12-14). Lu (« . ») par scripts/build-b1lte-image.sh avant layer.sh, et
# par scripts/test-fragments-b1lte.sh. Règles et formats :
# docs/versions/06-shells/fragments.md.
#
# But : dix-huit shells travaillent en même temps ; aucun ne touche
# packages.txt ni layer.sh. Chacun livre ses fichiers à lui :
#   devices/samsung-beyond1lte/paquets.d/<lot>.txt   paquets ajoutés ou retirés
#   devices/samsung-beyond1lte/couche.d/NN-<lot>.sh  poses et contrôle du lot
#
# Aucune fonction d'ici n'écrit hors de ce que pose_<lot> fait lui-même.
# Demandé à l'appelant : die (arrêt avec message). Écrit pour ztOS beyond1lte.

# fragments_paquets DEVSRC : la liste finale des paquets, un par ligne, sur la
# sortie. packages.txt d'abord, puis paquets.d/*.txt dans l'ordre des noms.
# Une ligne « nom » ajoute (déjà là : rien), une ligne « -nom » retire (absent
# de la liste à ce moment : refus, le retrait serait sans objet). Commentaires
# « # » en début de ligne, lignes vides ignorées. Tout autre texte : refus.
fragments_paquets() {
	local dev=$1 f l n liste=$'\n'
	[ -s "$dev/packages.txt" ] || { echo "fragments_paquets : $dev/packages.txt absent" >&2; return 1; }
	for f in "$dev/packages.txt" "$dev"/paquets.d/*.txt; do
		[ -e "$f" ] || continue	# paquets.d vide
		if [ "$f" != "$dev/packages.txt" ] && ! [[ ${f##*/} =~ ^[a-z0-9]+(-[a-z0-9]+)*\.txt$ ]]; then
			echo "fragments_paquets : nom de fragment refusé (${f##*/})" >&2; return 1
		fi
		[ -f "$f" ] && [ ! -L "$f" ] || { echo "fragments_paquets : ${f##*/} n'est pas un vrai fichier" >&2; return 1; }
		while IFS= read -r l || [ -n "$l" ]; do
			l=${l%$'\r'}
			case $l in "" | "#"*) continue ;; esac
			if ! [[ $l =~ ^-?[a-z0-9@_+][a-z0-9@._+-]*$ ]]; then
				echo "fragments_paquets : ligne refusée dans ${f##*/} : « $l »" >&2; return 1
			fi
			if [ "${l#-}" != "$l" ]; then
				n=${l#-}
				if [ "$f" = "$dev/packages.txt" ]; then
					echo "fragments_paquets : un retrait (« $l ») dans packages.txt" >&2; return 1
				fi
				case $liste in *$'\n'"$n"$'\n'*) ;; *)
					echo "fragments_paquets : ${f##*/} retire « $n », qui n'est pas dans la liste" >&2; return 1 ;;
				esac
				liste=${liste//$'\n'"$n"$'\n'/$'\n'}
			else
				case $liste in *$'\n'"$l"$'\n'*) ;; *) liste+=$l$'\n' ;; esac
			fi
		done < "$f"
	done
	liste=${liste#$'\n'}
	[ -n "$liste" ] || { echo "fragments_paquets : liste vide" >&2; return 1; }
	printf '%s' "$liste"
}

# fragments_couche_nom FICHIER : le nom du lot (« 20-mon-lot.sh » → mon_lot)
fragments_couche_nom() {
	local n=${1##*/}
	n=${n%.sh}; n=${n#[0-9][0-9]-}
	printf '%s\n' "${n//-/_}"
}

# fragments_couche_verifier FICHIER : le fragment ne contient que des
# fonctions à lui. Refus, avec la raison sur l'erreur standard, si :
#   le nom n'est pas NN-<lot>.sh (minuscules, chiffres, tirets) ;
#   bash -n le refuse ;
#   une ligne qui commence en colonne 0 n'est ni vide, ni un commentaire, ni
#   « nom() { », ni « } » (aucun code hors d'une fonction : le fragment est lu
#   à la construction ET par les essais, il ne doit rien faire à la lecture) ;
#   une fonction ne s'appelle ni pose_<lot>, ni controle_<lot>, ni <lot>_… ;
#   pose_<lot> ou controle_<lot> manque.
fragments_couche_verifier() {
	local f=$1 b=${1##*/} n l mauvais
	[[ $b =~ ^[0-9][0-9]-[a-z0-9]+(-[a-z0-9]+)*\.sh$ ]] || { echo "fragment $b : nom refusé (NN-<lot>.sh)" >&2; return 1; }
	[ -f "$f" ] && [ ! -L "$f" ] || { echo "fragment $b : pas un vrai fichier" >&2; return 1; }
	bash -n "$f" 2>/dev/null || { echo "fragment $b : refusé par bash -n" >&2; return 1; }
	! grep -q $'\r' "$f" || { echo "fragment $b : fins de ligne CRLF" >&2; return 1; }
	n=$(fragments_couche_nom "$f")
	mauvais=$(grep -n -v -E '^($|#|[[:space:]]|[a-z_][a-z0-9_]*\(\) \{([[:space:]]*#.*)?$|\}([[:space:]]*#.*)?$)' "$f" | head -n 3) || true
	[ -z "$mauvais" ] || { echo "fragment $b : code hors d'une fonction : $mauvais" >&2; return 1; }
	while IFS= read -r l; do
		l=${l%%(*}
		case $l in "pose_$n" | "controle_$n" | "${n}_"*) ;; *)
			echo "fragment $b : fonction « $l » hors de son nom (pose_$n, controle_$n, ${n}_…)" >&2; return 1 ;;
		esac
	done < <(grep -E '^[a-z_][a-z0-9_]*\(\) \{' "$f")
	grep -q "^pose_$n() {" "$f" && grep -q "^controle_$n() {" "$f" ||
		{ echo "fragment $b : pose_$n ou controle_$n manque" >&2; return 1; }
}

# fragments_couche_liste DEVSRC : les fragments, dans l'ordre des noms, un par
# ligne ; refus si deux fragments ont le même nom de lot.
fragments_couche_liste() {
	local dev=$1 f n vus=" "
	for f in "$dev"/couche.d/*.sh; do
		[ -e "$f" ] || continue
		fragments_couche_verifier "$f" || return 1
		n=$(fragments_couche_nom "$f")
		case $vus in *" $n "*) echo "fragment ${f##*/} : le lot $n a déjà un fragment" >&2; return 1 ;; esac
		vus+="$n "
		printf '%s\n' "$f"
	done
}

# fragments_couche_poser DEVSRC RACINE : pour chaque fragment, dans l'ordre :
# le lire, lancer pose_<lot> (sans argument : $R, $DEVSRC, $DEVROOT, $K et les
# outils de layer.sh sont là), puis exiger controle_<lot> RACINE.
# À APPELER SEUL SUR SA LIGNE (ni « || », ni « if ») : sinon bash coupe
# « set -e » dans les poses, et une pose ratée passerait.
fragments_couche_poser() {
	local dev=$1 racine=$2 f n l
	l=$(fragments_couche_liste "$dev") || die "fragments de la couche refusés"
	FRAGMENTS_COUCHE=()
	[ -n "$l" ] || return 0
	while IFS= read -r f; do
		n=$(fragments_couche_nom "$f")
		! declare -F "pose_$n" > /dev/null && ! declare -F "controle_$n" > /dev/null ||
			die "fragment ${f##*/} : pose_$n ou controle_$n existe déjà"
		# shellcheck disable=SC1090
		. "$f"
		step "fragment de la couche : ${f##*/}"
		"pose_$n"
		"controle_$n" "$racine" || die "fragment ${f##*/} : controle_$n refuse la racine après la pose"
		FRAGMENTS_COUCHE+=("$n")
	done <<<"$l"
}

# fragments_couche_controler RACINE : sur l'image finie, les contrôles des
# fragments posés par fragments_couche_poser, relus.
fragments_couche_controler() {
	local racine=$1 n
	for n in "${FRAGMENTS_COUCHE[@]}"; do
		"controle_$n" "$racine" || die "fragment $n : controle_$n refuse l'image finie"
	done
}
