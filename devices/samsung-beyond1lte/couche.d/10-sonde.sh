# Fragment de la couche, ztOS 0.6 (shell 1, 2026-12-14, question S1 des
# préparatifs, accord de x13alx) : zsonde-b1lte, la sonde de la batterie publiée
# pour la garde de chaleur zchaleur-b1lte (la valeur de la jauge du noyau est
# figée sur ce téléphone : docs/materiel/releves-06-preparatifs.md, section 1).
# Les fichiers viennent de la surcouche (overlay/usr/local/sbin/zsonde-b1lte,
# overlay/etc/systemd/system/zsonde-b1lte.service) ; ici : les droits,
# l'activation, et le contrôle. Essai : scripts/test-zsonde-b1lte.sh.

pose_sonde() {
	dans_R "$R/usr/local/sbin/zsonde-b1lte"
	[ -f "$R/usr/local/sbin/zsonde-b1lte" ] && [ ! -L "$R/usr/local/sbin/zsonde-b1lte" ] || die "zsonde-b1lte absent de la surcouche, ou lien"
	chmod 755 "$R/usr/local/sbin/zsonde-b1lte"
	want multi-user.target zsonde-b1lte
}

# sonde_code FICHIER : le script sans ses commentaires
sonde_code() {
	grep -v '^[[:space:]]*#' "$1"
}

# sonde_acces : les seules lignes du script qui peuvent nommer devmem, mot
# pour mot (lire_adc de zbatt.sh, et la vérification de sa présence)
sonde_acces() {
	printf '%s\n' \
		'c2=$(devmem $((ADC + 4)) 32)' \
		'devmem $((ADC + 4)) 32 $(( (c2 & ~0xf) | $1 ))' \
		'c1=$(devmem $ADC 32)' \
		'devmem $ADC 32 $(( c1 | 1 ))' \
		'd=$(devmem $((ADC + 8)) 32)' \
		'devmem $((ADC + 0x14)) 32 1' \
		'command -v devmem >/dev/null 2>&1 || { say "devmem absent : rien de publie"; exit 1; }'
}

# controle_sonde RACINE : zsonde-b1lte présent, exécutable, activé ; ses seuls
# accès au matériel sont ceux de l'ADC (CON2, CON1, DAT, INT_ST de
# 0x15c40000), pour le seul canal 4 ; aucun I2C, aucune écriture dans /sys ou
# /proc ; la garde zchaleur-b1lte lit bien sa publication, et reste sans accès
# au matériel.
controle_sonde() {
	local s=$1/usr/local/sbin/zsonde-b1lte d=$1/etc/systemd/system g=$1/usr/local/sbin/zchaleur-b1lte code
	[ -f "$s" ] && [ ! -L "$s" ] && [ -x "$s" ] || return 1
	[ -f "$d/zsonde-b1lte.service" ] && [ ! -L "$d/zsonde-b1lte.service" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zsonde-b1lte' "$d/zsonde-b1lte.service" || return 1
	grep -qx 'CapabilityBoundingSet=CAP_SYS_RAWIO' "$d/zsonde-b1lte.service" || return 1
	grep -qx 'RuntimeDirectory=zsonde' "$d/zsonde-b1lte.service" || return 1
	[ "$(readlink "$d/multi-user.target.wants/zsonde-b1lte.service")" = /etc/systemd/system/zsonde-b1lte.service ] || return 1
	code=$(sonde_code "$s") || return 1
	# l'ADC, et lui seul : une seule adresse de base, quatre décalages
	[ "$(grep -c '^ADC=' <<<"$code")" = 1 ] && grep -qx 'ADC=0x15c40000' <<<"$code" || return 1
	[ "$(grep -c devmem <<<"$code")" = 7 ] || return 1
	! grep devmem <<<"$code" | sed 's/^[[:space:]]*//' | grep -qvxFf <(sonde_acces) || return 1
	# un seul canal : le 4
	[ "$(grep -cE '(^|[[:space:];])lire_adc [^<]' <<<"$code")" = 1 ] && grep -qE '^[[:space:]]*lire_adc 4$' <<<"$code" || return 1
	! grep -qiE 'i2c(get|set|transfer|detect)|/dev/i2c' <<<"$code" || return 1
	! grep -qE '>[[:space:]]*"?/(sys|proc)/' <<<"$code" || return 1
	# la garde lit la publication, et n'a toujours aucun accès au matériel
	grep -qF "SONDE = E('ZC_SONDE', '/run/zsonde/batterie')" "$g" 2>/dev/null || return 1
	! sonde_code "$g" | grep -qiE 'i2c|devmem' || return 1
}
