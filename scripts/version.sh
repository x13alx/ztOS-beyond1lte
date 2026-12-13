#!/bin/bash
# version.sh : la version de ztOS, lue dans le fichier VERSION à la racine du
# dépôt, la seule source (décision de x13alx, 2026-11-24, point GPU de
# docs/etat-du-projet.md). Écrit pour ztOS beyond1lte, 2026-11-24 (0.4).
#
#   . scripts/version.sh          (depuis un script bash : variables ci-dessous)
#   scripts/version.sh            (affiche les valeurs ; code 1 si VERSION est faux)
#
# VERSION : lignes actives (les lignes vides et celles qui commencent par #
# sont ignorées), chacune une seule fois :
#   ZTOS_VERSION=X.Y, X.Y.Z ou X.Y.Z.N   (nombres sans zéro en tête, sauf 0 ;
#                N >= 1 : correction de l'image seule, décision de x13alx du 2026-12-13)
#   ZTOS_STAGE=alpha | beta | rc1 à rc9 | (vide : version finale)
#   ZTOS_NOYAU=X.Y ou X.Y.Z   (facultatif : la série du noyau, celle du BOOT ;
#                absent, celle de ZTOS_VERSION, qui n'a alors pas de .N)
#   ZTOS_BOOT=N               (facultatif : le numéro du BOOT pour lequel
#                l'image est construite ; build-b1lte-image.sh l'exige)
# Le fichier n'est jamais exécuté : il est lu ligne à ligne.
#
# Calculé :
#   ZTOS_PRETTY      « 0.4 alpha » (« 0.4 » sans étape)
#   ZTOS_VERSION_ID  « 0.4-alpha » (« 0.4 » sans étape ; champ VERSION_ID d'os-release)
#   ZTOS_KSUFFIX     « -ztos0.4-beyond1lte » (LOCALVERSION du noyau, depuis
#                    ZTOS_NOYAU ; sans l'étape : passer d'alpha à beta ne
#                    change pas le dossier des modules)
# Fonction :
#   ztos_balises NOYAU   filtre (entrée -> sortie) qui remplace @ZTOS_VERSION@,
#                        @ZTOS_PRETTY@, @ZTOS_VERSION_ID@ et @ZTOS_KERNEL@ (NOYAU :
#                        « 7.1.0-ztos0.4-beyond1lte #41 », la version du noyau construit)
#   ztos_banniere IMAGE KREL N   la bannière du noyau dans l'image BOOT (voir plus bas)
#
# Variable de test : ZTOS_VERSION_FILE (par défaut VERSION à la racine du dépôt).

ztos_version_lire() {
	local f=$1 l cle val v= s= k= b= nv=0 ns=0 nk=0 nb=0 r='(0|[1-9][0-9]{0,2})'
	[ -f "$f" ] && [ -r "$f" ] || { echo "version.sh : $f absent ou illisible" >&2; return 1; }
	while IFS= read -r l || [ -n "$l" ]; do
		case $l in '' | '#'*) continue ;; esac
		case $l in
		ZTOS_VERSION=*) val=${l#*=}; v=$val; nv=$((nv + 1)) ;;
		ZTOS_STAGE=*) val=${l#*=}; s=$val; ns=$((ns + 1)) ;;
		ZTOS_NOYAU=*) val=${l#*=}; k=$val; nk=$((nk + 1)) ;;
		ZTOS_BOOT=*) val=${l#*=}; b=$val; nb=$((nb + 1)) ;;
		*) cle=${l%%=*}; echo "version.sh : ligne inattendue dans $f : « ${cle:0:40} »" >&2; return 1 ;;
		esac
	done < "$f"
	[ "$nv" = 1 ] && [ "$ns" = 1 ] ||
		{ echo "version.sh : $f doit avoir ZTOS_VERSION et ZTOS_STAGE, une fois chacun" >&2; return 1; }
	[ "$nk" -le 1 ] && [ "$nb" -le 1 ] ||
		{ echo "version.sh : $f : ZTOS_NOYAU ou ZTOS_BOOT en double" >&2; return 1; }
	[[ $v =~ ^$r\.$r(\.$r(\.[1-9][0-9]{0,2})?)?$ ]] ||
		{ echo "version.sh : ZTOS_VERSION « ${v:0:40} » : attendu X.Y, X.Y.Z ou X.Y.Z.N" >&2; return 1; }
	case $s in
	'' | alpha | beta | rc[1-9]) ;;
	*) echo "version.sh : ZTOS_STAGE « ${s:0:40} » : attendu alpha, beta, rc1 à rc9, ou vide" >&2; return 1 ;;
	esac
	# le noyau : ZTOS_NOYAU (X.Y ou X.Y.Z) ; absent, celui de ZTOS_VERSION,
	# qui ne doit alors pas avoir de 4e nombre (une correction de l'image seule
	# ne nomme pas de noyau)
	if [ "$nk" = 0 ]; then
		[[ $v =~ ^$r\.$r(\.$r)?$ ]] ||
			{ echo "version.sh : ZTOS_VERSION « $v » (correction de l'image) sans ZTOS_NOYAU" >&2; return 1; }
		k=$v
	fi
	[[ $k =~ ^$r\.$r(\.$r)?$ ]] ||
		{ echo "version.sh : ZTOS_NOYAU « ${k:0:40} » : attendu X.Y ou X.Y.Z" >&2; return 1; }
	[ "$nb" = 0 ] || [[ $b =~ ^[1-9][0-9]{0,5}$ ]] ||
		{ echo "version.sh : ZTOS_BOOT « ${b:0:40} » : attendu un numéro de BOOT (#N)" >&2; return 1; }
	ZTOS_VERSION=$v
	ZTOS_STAGE=$s
	ZTOS_NOYAU=$k
	ZTOS_BOOT=$b
	ZTOS_PRETTY=$v${s:+ $s}
	ZTOS_VERSION_ID=$v${s:+-$s}
	ZTOS_KSUFFIX="-ztos${ZTOS_NOYAU}-beyond1lte"
}

ztos_balises() {
	local k=${1:?ztos_balises : version du noyau}
	# la version du noyau est mise telle quelle dans sed : rien qui y compte
	[[ $k =~ ^[0-9A-Za-z.+_-]+\ \#[0-9]+$ ]] ||
		{ echo "ztos_balises : version du noyau « ${k:0:60} » : attendu « VERSION #N »" >&2; return 1; }
	sed -e "s|@ZTOS_VERSION@|$ZTOS_VERSION|g" -e "s|@ZTOS_PRETTY@|$ZTOS_PRETTY|g" \
		-e "s|@ZTOS_VERSION_ID@|$ZTOS_VERSION_ID|g" -e "s|@ZTOS_KERNEL@|$k|g"
}

# ztos_banniere IMAGE KREL N : la bannière du noyau dans l'image BOOT (le
# noyau y est en clair, dans uniLoader). Un noyau 7.1 en porte deux : une
# provisoire sans date (init/version.c, qui inclut version-timestamp.c) et la
# vraie, datée, posée à l'édition de liens finale. En 0.3 la provisoire
# sortait sans numéro (« # SMP ») ; avec KBUILD_BUILD_VERSION fixé (0.4), elle
# porte le même #N (relevé du 2026-11-24, b1lte-root #47). Toutes doivent être
# celles de KREL, construit par x13alx@ztos ; au moins une porte un numéro, et
# chaque bannière numérotée porte exactement #N. Code 1 sinon.
ztos_banniere() {
	local b l n=0
	b=$(grep -a -o 'Linux version [[:print:]]*' -- "$1") || return 1
	while IFS= read -r l; do
		case "$l" in "Linux version $2 (x13alx@ztos) "*) ;; *) return 1 ;; esac
		case "$l" in *" #$3 SMP "*) n=$((n + 1)) ;; *" #"[0-9]*" SMP "*) return 1 ;; esac
	done <<<"$b"
	[ "$n" -ge 1 ]
}

ztos_version_lire "${ZTOS_VERSION_FILE:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/VERSION}" ||
	{ (return 0 2>/dev/null) && return 1 || exit 1; }

if ! (return 0 2>/dev/null); then
	echo "ZTOS_VERSION=$ZTOS_VERSION"
	echo "ZTOS_STAGE=$ZTOS_STAGE"
	echo "ZTOS_PRETTY=$ZTOS_PRETTY"
	echo "ZTOS_VERSION_ID=$ZTOS_VERSION_ID"
	echo "ZTOS_KSUFFIX=$ZTOS_KSUFFIX"
	echo "ZTOS_NOYAU=$ZTOS_NOYAU"
	echo "ZTOS_BOOT=$ZTOS_BOOT"
fi
