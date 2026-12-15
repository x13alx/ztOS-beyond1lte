# corrige-noyau06.sh : la fonction corrige_noyau06, nos correctifs du noyau
# pour la 0.6 (ce dossier, 0*.patch). Écrite pour ztOS beyond1lte le
# 2026-12-12 dans scripts/build-boot-b1lte.sh (branche 06-gpu-video, commit
# 23188b1) ; mise dans ce fichier le 2026-12-14 par le shell 13 (lot M5) :
# build-boot est au shell 1, qui la lit par « . » (fiche dans
# docs/versions/06-s13-pret.md) ; scripts/test-noyau06-b1lte.sh aussi.
# La fonction est celle de 23188b1, inchangée.
#
# >>> noyau06
# corrige_noyau06 SRC DOSSIER : nos correctifs du noyau pour la 0.6
# (kernel/beyond1lte/noyau-06/0*.patch), chacun appliqué UNE fois à l'arbre
# SRC, dans l'ordre, sans approximation (--fuzz=0), après un essai à blanc
# (--dry-run). Une marque par correctif, SRC/.ztos-06-<nom> (son empreinte),
# dit qu'il y est. Marque d'une autre empreinte : refus (sources à
# réextraire). Un correctif nouveau s'ajoute sans toucher aux autres.
# Aucun ne change le noyau tant que rien ne le demande : un symbole Kconfig
# à nous (non demandé : rien ne change), une instance de PHY créée seulement
# si le DT la décrit.
corrige_noyau06() {
	local src=$1 d=$2 p e m
	for p in "$d"/0*.patch; do
		[ -f "$p" ] || continue
		e=$(sha256sum < "$p" | cut -d' ' -f1)
		m=$src/.ztos-06-$(basename "$p" .patch)
		if [ -f "$m" ]; then
			[ "$(cat "$m")" = "$e" ] && continue
			echo "noyau 0.6 : $src porte une autre version de ${p##*/} ($m) ; réextraire les sources" >&2
			return 1
		fi
		patch -p1 -d "$src" --dry-run --forward --fuzz=0 -s < "$p" > /dev/null ||
			{ echo "noyau 0.6 : ${p##*/} ne s'applique pas à $src" >&2; return 1; }
		patch -p1 -d "$src" --forward --fuzz=0 -s < "$p" ||
			{ echo "noyau 0.6 : ${p##*/} refusé par $src après l'essai" >&2; return 1; }
		echo "$e" > "$m"
	done
}
# <<< noyau06
