#!/bin/bash
# recale-correctif-ztmetro : recaler UN correctif de ztMETRO sur la série qui
# le précède, sans le faire à la main. Écrit pour ztOS beyond1lte, 2026-12-14
# (0.6, lot O0 ; docs/etudes/etude-06-bancs-outils.md, section B).
#
#   scripts/recale-correctif-ztmetro.sh NNNN [--ecrire] [--garder]
#
# Pourquoi : la série s'applique avec --fuzz=0 (build-b1lte-image.sh,
# test-ztmetro-patches.sh). Deux lots de la 0.6 qui touchent le même passage
# de ztmetro.c, de ztsettings.c ou la fin d'une table de ztlang se gênent à la
# fusion, même avec des numéros distincts : le second doit être recalé.
#
# Ce que fait l'outil, dans un dossier temporaire, sans root, à lancer dans WSL :
#   1. ztmetro/ de omonullos-beyondx b05e159 (git archive), sans ref/ ;
#   2. tous les correctifs de numéro inférieur à NNNN, avec --fuzz=0 (un
#      rejet ici : c'est CE correctif-là qu'il faut recaler d'abord) ;
#   3. le correctif NNNN, avec --fuzz=0 : s'il passe, rien à faire ;
#   4. sinon avec tolérance (décalages, --fuzz=3). Un rejet : arrêt, les
#      morceaux rejetés sont montrés ; avec --garder l'arbre reste, pour finir
#      à la main, et le chemin est dit ;
#   5. le correctif est refait (même en-tête, mêmes fichiers dans le même
#      ordre, diff -u -p), réessayé avec --fuzz=0 sur un arbre neuf, et le
#      résultat comparé à celui de l'étape 4 ;
#   6. la différence entre l'ancien et le nouveau correctif est montrée.
#      --ecrire remplace alors le fichier ; sans lui, rien n'est écrit.
#   7. les correctifs de numéro supérieur sont essayés à la suite (--fuzz=0) :
#      le premier qui ne passe plus est nommé (à recaler à son tour).
#
# Ne juge pas le sens : un correctif recalé avec tolérance peut s'être posé
# au mauvais endroit. La différence de l'étape 6 est à relire, et les
# contrôles du correctif (test-ztmetro-patches.sh --no-render) à repasser.
#
# Variables : BX (défaut ~/src/omonullos-beyondx), PATCHES (défaut : ceux du
# dépôt), TMPDIR. Codes : 0 exact ou recalé, 1 erreur, 2 rejet à finir à la main.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
BX_COMMIT=b05e159
PATCHES=${PATCHES:-$SRC/devices/samsung-beyond1lte/patches/ztmetro}
die() { echo "recale-correctif-ztmetro: $*" >&2; exit 1; }

NUM='' ECRIRE=0 GARDER=0
for a; do
	case $a in
	--ecrire) ECRIRE=1 ;;
	--garder) GARDER=1 ;;
	[0-9][0-9][0-9][0-9]) [ -z "$NUM" ] || die "un seul numéro"; NUM=$a ;;
	*) die "usage : scripts/recale-correctif-ztmetro.sh NNNN [--ecrire] [--garder]" ;;
	esac
done
[ -n "$NUM" ] || die "usage : scripts/recale-correctif-ztmetro.sh NNNN [--ecrire] [--garder]"
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = $BX_COMMIT ] || die "$BX n'est pas omonullos-beyondx $BX_COMMIT"
C=("$PATCHES"/"$NUM"-*.patch)
[ "${#C[@]}" = 1 ] && [ -f "${C[0]}" ] || die "pas de correctif $NUM-*.patch (ou plusieurs) dans $PATCHES"
C=${C[0]}
P=("$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch)

T=$(mktemp -d "${TMPDIR:-/tmp}/zt-recale.XXXXXX")
fin() { if [ "$GARDER" = 1 ]; then echo "arbre gardé : $T"; else rm -rf --one-file-system "${T:?}"; fi; }
trap fin EXIT
mkdir "$T/a"
git -C "$BX" archive $BX_COMMIT ztmetro | tar -x -C "$T/a" --strip-components=1
rm -rf --one-file-system "${T:?}/a/ref"

applique() {	# applique ARBRE CORRECTIF [options de patch] : sans bruit
	local d=$1 c=$2; shift 2
	patch -d "$d" -p1 --forward --no-backup-if-mismatch "$@" -s < "$c"
}

# 2. la série avant NNNN
avant=0
for p in "${P[@]}"; do
	n=${p##*/}; n=${n%%-*}
	[ "$n" \< "$NUM" ] || continue
	applique "$T/a" "$p" --fuzz=0 --reject-file=- ||
		die "${p##*/} ne s'applique pas exactement : c'est lui qu'il faut recaler d'abord"
	avant=$((avant + 1))
done
echo "== $avant correctifs avant $NUM appliqués exactement"

# 3. exact ?
cp -a "$T/a" "$T/b"
if applique "$T/b" "$C" --fuzz=0 --reject-file=- 2>/dev/null; then
	echo "== ${C##*/} s'applique exactement : rien à recaler"
	exact=1
else
	exact=0
	rm -rf --one-file-system "${T:?}/b"; cp -a "$T/a" "$T/b"
	# 4. avec tolérance
	if ! applique "$T/b" "$C" --fuzz=3 --reject-file="$T/rejets" > "$T/patch.log" 2>&1; then
		echo "== ${C##*/} : rejet, même avec tolérance"
		cat "$T/patch.log"
		[ ! -s "$T/rejets" ] || { echo "-- morceaux rejetés :"; cat "$T/rejets"; }
		[ "$GARDER" = 1 ] || echo "   (relancer avec --garder pour finir à la main dans l'arbre b/, puis refaire le correctif)"
		exit 2
	fi
	find "$T/b" -name '*.orig' -delete
	# 5. le correctif refait : l'en-tête, puis les fichiers dans l'ordre de l'ancien
	sed -n '/^--- \(a\/\|\/dev\/null\)/q;p' "$C" > "$T/nouveau.patch"
	grep -E '^\+\+\+ (b/|/dev/null)' "$C" | sed -E 's/^\+\+\+ (b\/)?//; s/\t.*$//' > "$T/b.liste"
	grep -E '^--- (a/|/dev/null)' "$C" | sed -E 's/^--- (a\/)?//; s/\t.*$//' > "$T/a.liste"
	paste -d'|' "$T/a.liste" "$T/b.liste" > "$T/fichiers"
	while IFS='|' read -r fa fb; do
		if [ "$fa" = /dev/null ]; then
			f=$fb la=/dev/null lb=b/$fb
		elif [ "$fb" = /dev/null ]; then
			f=$fa la=a/$fa lb=/dev/null
		else
			f=$fa la=a/$fa lb=b/$fb
		fi
		rc=0
		(cd "$T" && diff -u -p -N --label "$la" --label "$lb" "a/$f" "b/$f") >> "$T/nouveau.patch" || rc=$?
		[ "$rc" -le 1 ] || die "diff a échoué sur $f"
		[ "$rc" = 1 ] || echo "   (attention : $f ne change plus)"
	done < "$T/fichiers"
	# rien d'autre n'a changé que les fichiers du correctif
	autres=$( (cd "$T" && diff -rq a b || true) | wc -l)
	[ "$autres" -le "$(wc -l < "$T/fichiers")" ] || die "l'arbre recalé diffère sur d'autres fichiers que ceux du correctif"
	cp -a "$T/a" "$T/c"
	applique "$T/c" "$T/nouveau.patch" --fuzz=0 --reject-file=- || die "le correctif refait ne s'applique pas exactement (défaut de l'outil)"
	diff -r "$T/b" "$T/c" > /dev/null || die "le correctif refait ne donne pas l'arbre recalé (défaut de l'outil)"
	echo "== ${C##*/} recalé ; différence entre l'ancien et le nouveau correctif :"
	diff -u "$C" "$T/nouveau.patch" || true
	if [ "$ECRIRE" = 1 ]; then
		cp "$T/nouveau.patch" "$C"
		echo "== écrit : $C"
	else
		echo "== rien d'écrit (--ecrire pour remplacer $C)"
	fi
fi

# 7. la suite de la série
apres=0
for p in "${P[@]}"; do
	n=${p##*/}; n=${n%%-*}
	[ "$n" \> "$NUM" ] || continue
	if ! applique "$T/b" "$p" --fuzz=0 --reject-file=- 2>/dev/null; then
		echo "== après $NUM : ${p##*/} ne s'applique plus exactement (à recaler à son tour) ; $apres correctifs passés avant lui"
		exit 0
	fi
	apres=$((apres + 1))
done
echo "== après $NUM : $apres correctifs s'appliquent exactement"
[ "$exact" = 1 ] && echo "== EXACT" || echo "== RECALÉ"
