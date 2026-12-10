# Galaxy S10 (beyond1lte), profil root de scripts/build-boot-b1lte.sh : l'étape
# de l'initramfs juste avant la recherche de la racine. Lue (« . ») par
# initramfs/init en /etc/zboot/pre-root, avec ses fonctions log et rescue.
# Écrit pour ztOS beyond1lte, 2026-11-22 (étape 7 du plan d'installation).
#
# 1. zufs root : charge l'UFS avec la protection (chaque sd* en lecture
#    seule), puis rend écrivables userdata (nom ET taille relevée) et son
#    disque SEULEMENT, et vérifie tout le reste.
# 2. Exactement UN système de fichiers ZR_ARCH, et c'est cette userdata.
# 3. (2026-12-03) /bin/zdecon demarrage : l'écran à bx-decon (voir en bas).
# Au moindre échec : tout est remis en lecture seule, AUCUN montage, shell
# de secours (rescue ne revient jamais : init ne cherche pas la racine).
# Lectures seulement en plus de zufs : le superbloc ext de chaque sd* (dd
# vers /run, puis od) et findfs (comme le findfs d'init juste après).
# Corrigé le 2026-11-22 : le busybox de l'initramfs (1.36.1 d'Ubuntu) n'a
# PAS blkid ; « blkid | grep -c » donnait 0, donc toujours le secours.
# Comptage : magic 0xEF53 (octets 1024+56, « 53 ef ») et s_volume_name
# (16 octets à 1024+120) égal à « ZR_ARCH » suivi de 9 octets nuls, sur
# TOUS les sd* (disques et partitions), avec seulement des applets
# présentes (dd, od, rm). ZUFS_SYS / ZUFS_DEV : pour le test à vide
# (scripts/test-pre-root-b1lte.sh), comme dans zufs-b1lte.sh.

pr_fail() {
	/bin/zufs ro >> /run/zufs-root.log 2>&1
	rescue "pre-root : $* ; AUCUN montage (voir /run/zufs-root.log)"
}

log "pre-root: zufs root"
/bin/zufs root > /run/zufs-root.log 2>&1 || pr_fail "zufs root a echoue"
read -r pr_disk pr_part < /run/zufs.rw 2>/dev/null || pr_fail "pas de /run/zufs.rw"
[ -n "$pr_part" ] || pr_fail "/run/zufs.rw vide"
pr_sys=${ZUFS_SYS:-/sys}
pr_ddir=${ZUFS_DEV:-/dev}
pr_sb=/run/pre-root.sb
pr_n=0
pr_hit=
for pr_p in "$pr_sys"/class/block/sd*; do
	pr_x=${pr_p##*/}
	case "$pr_x" in sd*) ;; *) continue ;; esac
	case "$pr_x" in *[!a-z0-9]*) continue ;; esac
	[ -r "$pr_ddir/$pr_x" ] || { log "pre-root: $pr_x sans noeud lisible"; continue; }
	rm -f "$pr_sb"
	dd if="$pr_ddir/$pr_x" of="$pr_sb" bs=1024 skip=1 count=1 2>/dev/null ||
		{ log "pre-root: $pr_x illisible"; continue; }
	# echo $(od …) sans guillemets : voulu, ramène la sortie d'od à des
	# octets séparés par une espace
	# shellcheck disable=SC2005,SC2046
	[ "$(echo $(od -v -An -tx1 -j 56 -N 2 "$pr_sb" 2>/dev/null))" = "53 ef" ] || continue
	# shellcheck disable=SC2005,SC2046
	[ "$(echo $(od -v -An -tx1 -j 120 -N 16 "$pr_sb" 2>/dev/null))" = \
		"5a 52 5f 41 52 43 48 00 00 00 00 00 00 00 00 00" ] || continue
	pr_n=$((pr_n + 1))
	pr_hit="$pr_hit $pr_x"
done
rm -f "$pr_sb"
log "pre-root: ZR_ARCH (superbloc ext) :${pr_hit:- aucun}"
[ "$pr_n" = 1 ] || pr_fail "$pr_n systemes de fichiers ZR_ARCH (il en faut un) :${pr_hit:- aucun}"
[ "$pr_hit" = " $pr_part" ] || pr_fail "ZR_ARCH est sur$pr_hit, pas sur $pr_part (userdata)"
pr_dev=$(findfs LABEL=ZR_ARCH 2>/dev/null)
[ "$pr_dev" = "/dev/$pr_part" ] || pr_fail "ZR_ARCH est ${pr_dev:-introuvable}, pas /dev/$pr_part (userdata)"
log "pre-root: ZR_ARCH = /dev/$pr_part (userdata), ecrivable avec $pr_disk ; le reste en lecture seule"

# 3. (2026-12-03, docs/etudes/etude-cadence.md section 7) La racine est bonne : l'écran
#    passe de simpledrm à bx-decon (zboot.decon=off : simpledrm reste). Après
#    les contrôles, pour qu'un secours garde simpledrm ; ne fait jamais échouer.
if [ -x /bin/zdecon ]; then
	log "pre-root: zdecon demarrage"
	/bin/zdecon demarrage
fi
