# ztOS 0.6, shell 13, lot L4 : le topsys de la MAX77705 dans l'image
# (docs/versions/06-max77705-irq.md). Fragment de couche, format de
# docs/versions/06-shells/fragments.md. Repris de la branche 06-max77705-irq
# (commit a10121f, où ces lignes étaient dans layer.sh), 2026-12-14.
#
# Les fichiers viennent de la surcouche (overlay/) : ztopsys-b1lte, son
# service, sa liste noire. Rien n'est activé en réel : sans le témoin
# topsys.on (absent de l'image), ztopsys-b1lte ne charge aucun module.

# pose : le script exécutable, le service lié dans multi-user.target
pose_s13_topsys() {
	dans_R "$R/usr/local/sbin/ztopsys-b1lte"
	chmod 755 "$R/usr/local/sbin/ztopsys-b1lte"
	want multi-user.target ztopsys-b1lte
}

# controle_s13_topsys RACINE : le topsys se charge par ztopsys-b1lte
# SEULEMENT, et jamais en réel d'office (règle 11).
# - ztopsys-b1lte.conf : « blacklist max77705_topsys_b1lte » active ; aucune
#   ligne active de modprobe.d ni de modules-load.d (etc et usr/lib) ne nomme
#   le module (pas d'« options … mode=reel » non plus) ;
# - ztopsys-b1lte.service (« … charger ») lié dans multi-user.target.wants ;
# - le script exécutable ; dans son code : les témoins cherchés d'abord dans
#   /var/lib/ztos puis dans /etc/ztos, topsys.off avant tout, la simulation
#   par défaut, mode=reel seulement après la garde ; aucun accès au matériel
#   (ni devmem, ni i2c*, ni rmmod) ;
# - ni /etc/ztos ni /var/lib/ztos : aucun topsys.* dans l'image.
controle_s13_topsys() {
	local c=$1/etc/modprobe.d/ztopsys-b1lte.conf code m f
	local s=$1/usr/local/sbin/ztopsys-b1lte d=$1/etc/systemd/system
	[ -f "$c" ] || return 1
	grep -qx 'blacklist max77705_topsys_b1lte' <<<"$(grep -v '^[[:space:]]*#' "$c")" || return 1
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf \
		"$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] || continue
		code=$(grep -vE '^[[:space:]]*(#|blacklist[[:space:]])' "$f") || continue
		! grep -qiE 'max77705[-_]topsys' <<<"$code" || return 1
	done
	grep -qx 'ExecStart=/usr/local/sbin/ztopsys-b1lte charger' "$d/ztopsys-b1lte.service" 2>/dev/null || return 1
	[ "$(readlink "$d/multi-user.target.wants/ztopsys-b1lte.service")" = /etc/systemd/system/ztopsys-b1lte.service ] || return 1
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	for m in 'ZT_DONNEES=${ZT_DONNEES:-/var/lib/ztos}' 'ZT_ZTOS=${ZT_ZTOS:-/etc/ztos}' \
		'if [ -e "$ZT_DONNEES/$1" ]; then' 'elif [ -e "$ZT_ZTOS/$1" ]; then' \
		'if interrupteur topsys.off > /dev/null; then echo off; return; fi' \
		'if interrupteur topsys.on > /dev/null; then echo on; else echo dry; fi' \
		'/usr/local/lib/ztos/zgarde-b1lte' 'zgarde_reste' 'zgarde_marque'; do
		grep -qF -- "$m" <<<"$code" || return 1
	done
	! grep -qiE 'rmmod|insmod|devmem|i2c(get|set|transfer)' <<<"$code" || return 1
	# un seul modprobe, en reel, après la sortie du mode dry
	[ "$(grep -c '"\$ZT_MODPROBE" ' <<<"$code")" = 1 ] &&
		grep -qF '"$ZT_MODPROBE" "$KO" mode=reel ||' <<<"$code" || return 1
	[ "$(grep -n 'if \[ "\$MODE" != on \]; then' <<<"$code" | head -n 1 | cut -d: -f1)" -lt \
		"$(grep -n '"\$ZT_MODPROBE" "\$KO" mode=reel' <<<"$code" | cut -d: -f1)" ] 2>/dev/null || return 1
	for f in "$1/etc/ztos" "$1/var/lib/ztos"; do
		[ -z "$(find "$f" -maxdepth 1 -name 'topsys.*' 2>/dev/null | head -n 1)" ] || return 1
	done
}
