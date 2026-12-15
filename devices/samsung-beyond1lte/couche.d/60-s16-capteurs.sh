# ztOS 0.6, shell 16, lot 3 (2026-12-14) : le hub de capteurs dans l'image.
# Repris de la branche 06-capteurs (2026-12-12 ; docs/etudes/capteurs-06.md),
# où ces lignes étaient dans layer.sh. Format : docs/versions/06-shells/fragments.md.
#
# Né coupé : zshub-b1lte ne charge rien si le BOOT n'a pas le module zshub
# (BOOT sans HUB=1), et seulement mode=sim (aucune écriture) tant que
# /var/lib/ztos/hub.on n'existe pas ; /var/lib/ztos/hub.off : rien du tout.

# pose_s16_capteurs : zshub-b1lte, posé par la surcouche, exécutable ici ;
# son unité liée dans multi-user.target (après zvendor-firmware).
pose_s16_capteurs() {
	dans_R "$R/usr/local/sbin/zshub-b1lte"
	chmod 755 "$R/usr/local/sbin/zshub-b1lte"
	want multi-user.target zshub-b1lte
}

# controle_s16_capteurs RACINE : le hub se charge par zshub-b1lte SEULEMENT,
# en simulation tant que /var/lib/ztos/hub.on n'existe pas.
# - zshub-b1lte.conf : « blacklist zshub » active ; aucune ligne active de
#   modprobe.d ni de modules-load.d (etc et usr/lib) ne nomme zshub ;
# - zshub-b1lte.service (« … charger », après zvendor-firmware) lié dans
#   multi-user.target.wants ;
# - le script exécutable ; dans son code : les deux témoins de /var/lib/ztos,
#   la simulation par défaut (« else echo sim »), la garde commune
#   (zgarde-b1lte, zgarde_reste, zgarde_marque), le correctif copié de
#   /var/lib/ztos/firmware vers /run/ztos/firmware sous l'empreinte épinglée
#   (décision de x13alx du 2026-12-12) ; ni devmem, ni outil i2c, ni rmmod, ni
#   zboot.hub= (ligne de commande figée) ;
# - ni hub.on ni hub.off dans l'image (/var/lib/ztos, /etc/ztos) ; pas de
#   correctif du hub dans l'image (brcm/bcm4775-shub.patch, nulle part).
controle_s16_capteurs() {
	local c=$1/etc/modprobe.d/zshub-b1lte.conf code m f
	local s=$1/usr/local/sbin/zshub-b1lte d=$1/etc/systemd/system
	[ -f "$c" ] && [ ! -L "$c" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$c") || return 1
	grep -qx 'blacklist zshub' <<<"$code" || return 1
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf \
		"$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] || continue
		code=$(grep -vE '^[[:space:]]*(#|blacklist[[:space:]])' "$f") || continue
		! grep -qiE 'zshub' <<<"$code" || return 1
	done
	grep -qx 'ExecStart=/usr/local/sbin/zshub-b1lte charger' "$d/zshub-b1lte.service" 2>/dev/null || return 1
	grep '^After=' "$d/zshub-b1lte.service" | grep -qw 'zvendor-firmware\.service' || return 1
	[ "$(readlink "$d/multi-user.target.wants/zshub-b1lte.service")" = /etc/systemd/system/zshub-b1lte.service ] || return 1
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for m in 'DIR=${ZSHUB_DIR:-/var/lib/ztos}' '"$DIR/hub.off"' '"$DIR/hub.on"' 'else echo sim; fi' \
		'/usr/local/lib/ztos/zgarde-b1lte' 'zgarde_reste' 'zgarde_marque' '"$MODPROBE" zshub mode="$m"' \
		'SHA_HUB=${ZSHUB_SHA:-1ee83ff2209f8e545119aa3bb63953b633a3ccd8b164a370c4259d651caf2fe5}' \
		'src=$DIR/firmware/$NOMFW dst=$RUN/ztos/firmware/$NOMFW'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	! grep -qiE 'devmem|rmmod|i2c(get|set|transfer)|zboot\.hub' <<<"$code" || return 1
	[ ! -e "$1/var/lib/ztos/hub.on" ] && [ ! -e "$1/var/lib/ztos/hub.off" ] &&
		[ ! -e "$1/etc/ztos/hub.on" ] && [ ! -e "$1/etc/ztos/hub.off" ] || return 1
	[ -z "$(find "$1/usr/lib/firmware" "$1/lib/firmware" -name 'bcm4775-shub.patch*' 2>/dev/null | head -n 1)" ]
}
