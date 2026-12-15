# ztOS 0.6, shell 16, suite 1 (2026-12-14) : zhfp, la passerelle mains libres,
# né coupé. Format : docs/versions/06-shells/fragments.md.
#
# Le programme et l'unité sont posés par « make install » de applis/
# (applis/zhfp/appli.mk). Ce fragment ne pose rien : il vérifie que la
# passerelle reste coupée dans l'image.

# pose_s16_zhfp : rien à poser (applis/ le fait) ; dit seulement l'état
pose_s16_zhfp() {
	if [ -e "$R/usr/lib/systemd/system/zhfp.service" ]; then
		step "zhfp : unité présente, liée nulle part (coupée)"
	else
		step "zhfp : pas encore dans l'image (applis/zhfp)"
	fi
}

# controle_s16_zhfp RACINE : la passerelle ne démarre pas sans décision.
# - l'unité, si elle est là : ConditionPathExists=/var/lib/ztos/hfp.on, et
#   liée par aucun .wants (etc et usr/lib) ;
# - aucun hfp.on dans l'image (/var/lib/ztos, /etc/ztos).
controle_s16_zhfp() {
	local u=$1/usr/lib/systemd/system/zhfp.service l
	if [ -e "$u" ]; then
		grep -qx 'ConditionPathExists=/var/lib/ztos/hfp.on' "$u" || return 1
		for l in "$1"/etc/systemd/system/*.wants/zhfp.service "$1"/usr/lib/systemd/system/*.wants/zhfp.service; do
			[ -e "$l" ] || [ -L "$l" ] || continue
			return 1
		done
	fi
	[ ! -e "$1/var/lib/ztos/hfp.on" ] && [ ! -e "$1/etc/ztos/hfp.on" ]
}
