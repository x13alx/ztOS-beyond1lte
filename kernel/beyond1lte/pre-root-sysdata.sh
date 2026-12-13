# Galaxy S10 (beyond1lte) : l'étape de l'initramfs juste avant la racine,
# pour le système sur DEUX partitions (docs/etudes/etude-partitions-distinctes.md,
# sections 2 et 7.2). Remplace pre-root.sh dans les profils qui démarrent
# ainsi ; pre-root.sh (une seule partition ZR_ARCH) reste celui de la 0.5.1.
# Lue (« . ») par initramfs/init en /etc/zboot/pre-root, avec ses fonctions
# log et rescue. Écrit pour ztOS beyond1lte, 2026-12-11.
#
# Ce qui est exigé, et tout écart mène au secours sans aucun montage :
# 1. zufs root : tout l'UFS en lecture seule, sauf userdata (nom ET taille)
#    et son disque.
# 2. Exactement UNE partition PARTNAME=system, de la taille relevée.
# 3. Exactement UN système de fichiers ZR_SYS (EROFS ou ext4), et il est sur
#    cette partition system.
# 4. Exactement UN système de fichiers ZR_DATA (ext4), et il est sur userdata.
# 5. Aucun ZR_ARCH : l'ancienne partition unique ne cohabite pas.
# 6. (2026-12-12) e2fsck -p sur les données passe (code 0 ou 1).
# Ensuite seulement, init appelle zroot_assemble (forme B, voir plus bas) :
# le système est la racine, en lecture seule ; les réglages, /var, /home et
# /root sont sur les données.
# Le système de fichiers des données n'est JAMAIS créé ici : c'est la
# recovery ou l'installation qui le pose.
#
# Lectures seulement, en plus de zufs : uevent et size de chaque sd*, et un
# bloc de 1024 octets à 1024 de chaque sd* (dd vers /run, puis od). Aucun
# blkid (absent du busybox de l'initramfs), aucun findfs. Seule écriture avant
# le montage : ce que « e2fsck -p » répare sans risque sur userdata (point 6).
# Superbloc ext : magic 0xEF53 à 1024+56, étiquette (16 octets) à 1024+120.
# Superbloc EROFS : magic 0xE0F5E1E2 à 1024+0, étiquette (16 octets) à 1024+64.
# ZUFS_SYS / ZUFS_DEV : pour le test à vide (scripts/test-pre-root-sysdata-b1lte.sh).

# sda25 « system », relevé du 2026-11-22 : 5 976 883 200 octets, soit
# 11 673 600 secteurs de 512 octets (le fichier size de sysfs compte ainsi).
# Comparé comme un texte : pas d'arithmétique au-delà de 32 bits.
PR_SYSTEM_SECTORS=11673600

pr_fail() {
	/bin/zufs ro >> /run/zufs-root.log 2>&1
	rescue "pre-root : $* ; AUCUN montage (voir /run/zufs-root.log)"
}

# pr_hex FICHIER DECALAGE LONGUEUR : octets en hexadécimal séparés par une espace
pr_hex() {
	# echo $(od …) sans guillemets : voulu, ramène la sortie d'od à une ligne
	# shellcheck disable=SC2005,SC2046
	echo $(od -v -An -tx1 -j "$2" -N "$3" "$1" 2>/dev/null)
}

log "pre-root: zufs root"
/bin/zufs root > /run/zufs-root.log 2>&1 || pr_fail "zufs root a echoue"
read -r pr_disk pr_part < /run/zufs.rw 2>/dev/null || pr_fail "pas de /run/zufs.rw"
[ -n "$pr_part" ] || pr_fail "/run/zufs.rw vide"
pr_sys=${ZUFS_SYS:-/sys}
pr_ddir=${ZUFS_DEV:-/dev}
pr_sb=/run/pre-root.sb

# 2. la partition system, par son nom et sa taille
pr_n=0
pr_syspart=
for pr_p in "$pr_sys"/class/block/sd*; do
	pr_x=${pr_p##*/}
	case "$pr_x" in *[!a-z0-9]*) continue ;; esac
	[ -r "$pr_p/uevent" ] || continue
	grep -qx PARTNAME=system "$pr_p/uevent" || continue
	pr_n=$((pr_n + 1))
	pr_syspart=$pr_x
done
[ "$pr_n" = 1 ] || pr_fail "$pr_n partitions PARTNAME=system (il en faut une)"
pr_sec=
read -r pr_sec < "$pr_sys/class/block/$pr_syspart/size" 2>/dev/null
[ "$pr_sec" = "$PR_SYSTEM_SECTORS" ] ||
	pr_fail "system ($pr_syspart) fait ${pr_sec:-?} secteurs, attendu $PR_SYSTEM_SECTORS"
[ "$pr_syspart" != "$pr_part" ] || pr_fail "system et userdata sont la meme partition ($pr_part)"

# 3 à 5. les systèmes de fichiers, sur TOUS les sd* (disques et partitions)
pr_nsys=0; pr_hsys=; pr_tsys=
pr_ndata=0; pr_hdata=; pr_tdata=
pr_narch=0; pr_harch=
for pr_p in "$pr_sys"/class/block/sd*; do
	pr_x=${pr_p##*/}
	case "$pr_x" in sd*) ;; *) continue ;; esac
	case "$pr_x" in *[!a-z0-9]*) continue ;; esac
	[ -r "$pr_ddir/$pr_x" ] || { log "pre-root: $pr_x sans noeud lisible"; continue; }
	rm -f "$pr_sb"
	dd if="$pr_ddir/$pr_x" of="$pr_sb" bs=1024 skip=1 count=1 2>/dev/null ||
		{ log "pre-root: $pr_x illisible"; continue; }
	if [ "$(pr_hex "$pr_sb" 56 2)" = "53 ef" ]; then
		pr_t=ext4; pr_l=$(pr_hex "$pr_sb" 120 16)
	elif [ "$(pr_hex "$pr_sb" 0 4)" = "e2 e1 f5 e0" ]; then
		pr_t=erofs; pr_l=$(pr_hex "$pr_sb" 64 16)
	else
		continue
	fi
	case "$pr_l" in
	"5a 52 5f 53 59 53 00 00 00 00 00 00 00 00 00 00")	# ZR_SYS
		pr_nsys=$((pr_nsys + 1)); pr_hsys="$pr_hsys $pr_x"; pr_tsys=$pr_t ;;
	"5a 52 5f 44 41 54 41 00 00 00 00 00 00 00 00 00")	# ZR_DATA
		pr_ndata=$((pr_ndata + 1)); pr_hdata="$pr_hdata $pr_x"; pr_tdata=$pr_t ;;
	"5a 52 5f 41 52 43 48 00 00 00 00 00 00 00 00 00")	# ZR_ARCH
		pr_narch=$((pr_narch + 1)); pr_harch="$pr_harch $pr_x" ;;
	esac
done
rm -f "$pr_sb"
log "pre-root: ZR_SYS :${pr_hsys:- aucun} ; ZR_DATA :${pr_hdata:- aucun} ; ZR_ARCH :${pr_harch:- aucun}"
[ "$pr_nsys" = 1 ] || pr_fail "$pr_nsys systemes de fichiers ZR_SYS (il en faut un) :${pr_hsys:- aucun}"
[ "$pr_hsys" = " $pr_syspart" ] || pr_fail "ZR_SYS est sur$pr_hsys, pas sur $pr_syspart (system)"
[ "$pr_ndata" = 1 ] || pr_fail "$pr_ndata systemes de fichiers ZR_DATA (il en faut un) :${pr_hdata:- aucun}"
[ "$pr_hdata" = " $pr_part" ] || pr_fail "ZR_DATA est sur$pr_hdata, pas sur $pr_part (userdata)"
[ "$pr_tdata" = ext4 ] || pr_fail "ZR_DATA est en $pr_tdata, attendu ext4"
[ "$pr_narch" = 0 ] || pr_fail "un ancien ZR_ARCH est present :$pr_harch"

# 6. Le système de fichiers des données, contrôlé AVANT tout montage
# (2026-12-12, après le premier démarrage en forme B) : « e2fsck -p », le mode
# d'e2fsprogs qui ne répare que ce qui se répare sans risque et sans question
# (rejeu du journal, compteurs de blocs et d'inodes, …) ; devant tout autre
# défaut, il s'arrête sans rien toucher, avec un code >= 4.
# Codes 0 (propre) et 1 (corrigé sans risque) : on continue. Tout autre code
# (2 : corrigé, redémarrage demandé, ce qui ne vaut que pour un système déjà
# monté ; 4 : défauts laissés ; 8 : erreur de fonctionnement ; 16, 32, 128) :
# secours, AUCUN montage, tout l'UFS remis en lecture seule, rien d'effacé
# (e2fsck -p n'efface rien de lui-même, et rien ici ne crée de système de
# fichiers). La suite se fait depuis la recovery.
# L'horloge n'est remise à l'heure qu'une fois dans le système (zacpm, vers
# 21 s) : e2fsck.conf la déclare non fiable (broken_system_clock), sans quoi
# des dates « dans le futur » seraient prises pour des défauts.
# Les lignes de l'initramfs arrivent dans le journal datées en bloc (écart E3
# du relevé de la forme B) : la durée du contrôle est écrite dans la ligne.
[ -x /bin/e2fsck ] || pr_fail "pas de /bin/e2fsck dans l'initramfs"
read -r pr_t0 _ < /proc/uptime
E2FSCK_CONFIG=/etc/zboot/e2fsck.conf /bin/e2fsck -p "$pr_ddir/$pr_part" > /run/pre-root-e2fsck.log 2>&1
pr_rc=$?
read -r pr_t1 _ < /proc/uptime
log "pre-root: e2fsck -p $pr_part : code $pr_rc, de $pr_t0 a $pr_t1 s ; $(tail -n 1 /run/pre-root-e2fsck.log)"
case "$pr_rc" in
0|1) ;;
*) pr_fail "e2fsck -p $pr_part : code $pr_rc (voir /run/pre-root-e2fsck.log), donnees non montees" ;;
esac
log "pre-root: systeme = /dev/$pr_syspart ($pr_tsys, lecture seule) ; donnees = /dev/$pr_part (ecrivable avec $pr_disk) ; le reste en lecture seule"

# Appelée par init à la place de la recherche de ZR_ARCH. Monte la racine
# sur /newroot ; au moindre échec, défait tout et part au secours.
#
# Forme B (décision de x13alx, 2026-12-12 ; docs/etudes/etude-magasin.md, 4.3) :
# - la racine EST le système, strictement en lecture seule : rien ne s'écrit
#   dans /usr, aucun paquet ne s'installe sur le système en service ;
# - /etc : les réglages. Le système porte les valeurs par défaut ; seuls les
#   fichiers modifiés sont gardés dans les données (overlay limité à /etc,
#   comme SteamOS, système figé lui aussi bâti sur Arch). Un réglage jamais
#   touché suit donc le système à chaque nouvelle version ;
# - /var, /home, /root : dans les données. Au tout premier démarrage sur des
#   données neuves, ils sont copiés une fois depuis le système ; le témoin
#   .ztos-initialise est écrit en dernier, une copie interrompue est refaite.
# Les données restent visibles sous /run/ztos/donnees une fois dans la racine.
ZBOOT_ROOT=sysdata
PR_RW=/run/ztos/donnees
zroot_undo() {
	umount /newroot/root 2>/dev/null
	umount /newroot/home 2>/dev/null
	umount /newroot/var 2>/dev/null
	umount /newroot/etc 2>/dev/null
	umount "$PR_RW" 2>/dev/null
	umount /newroot 2>/dev/null
}
zroot_fail() {
	zroot_undo
	/bin/zufs ro >> /run/zufs-root.log 2>&1
	rescue "racine : $* ; tout est demonte et remis en lecture seule"
}
zroot_assemble() {
	case "$pr_tsys" in
	erofs) mount -t erofs -o ro "$pr_ddir/$pr_syspart" /newroot ;;
	# noload : le périphérique est en lecture seule, aucun rejeu de journal
	*) mount -t ext4 -o ro,noload "$pr_ddir/$pr_syspart" /newroot ;;
	esac || zroot_fail "montage du systeme ($pr_syspart, $pr_tsys) refuse"
	[ -x /newroot/sbin/init ] || [ -L /newroot/sbin/init ] || zroot_fail "pas de /sbin/init dans ZR_SYS"
	for pr_d in etc var home root; do
		[ -d "/newroot/$pr_d" ] || zroot_fail "pas de /$pr_d dans ZR_SYS"
	done
	mkdir -p "$PR_RW" || zroot_fail "mkdir $PR_RW"
	mount -t ext4 -o rw,noatime "$pr_ddir/$pr_part" "$PR_RW" ||
		zroot_fail "montage des donnees ($pr_part) refuse"
	mkdir -p "$PR_RW/etc/modifie" "$PR_RW/etc/travail" || zroot_fail "dossiers des reglages"
	if [ ! -e "$PR_RW/.ztos-initialise" ]; then
		log "pre-root: donnees neuves : copie de /var, /home et /root depuis le systeme"
		for pr_d in var home root; do
			rm -rf "${PR_RW:?}/$pr_d"
			cp -a "/newroot/$pr_d" "$PR_RW/$pr_d" || zroot_fail "copie initiale de /$pr_d"
		done
		sync
		: > "$PR_RW/.ztos-initialise" || zroot_fail "temoin d'initialisation"
	fi
	for pr_d in var home root; do
		[ -d "$PR_RW/$pr_d" ] || zroot_fail "pas de $pr_d dans les donnees"
	done
	mount -t overlay -o "lowerdir=/newroot/etc,upperdir=$PR_RW/etc/modifie,workdir=$PR_RW/etc/travail" \
		ztos-etc /newroot/etc || zroot_fail "reglages (/etc) refuses"
	for pr_d in var home root; do
		mount -o bind "$PR_RW/$pr_d" "/newroot/$pr_d" || zroot_fail "montage de /$pr_d refuse"
	done
	log "pre-root: racine = ZR_SYS ($pr_syspart) en lecture seule ; /etc, /var, /home, /root sur ZR_DATA ($pr_part)"
}

# L'écran passe de simpledrm à bx-decon une fois les contrôles passés (comme
# pre-root.sh) : un secours garde simpledrm. Ne fait jamais échouer.
if [ -x /bin/zdecon ]; then
	log "pre-root: zdecon demarrage"
	/bin/zdecon demarrage
fi
