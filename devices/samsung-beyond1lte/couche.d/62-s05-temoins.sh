# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14, ztOS 0.6 (shell 5)
#
# Fragment de layer.sh (lot s05_temoins) : les interrupteurs de Paramètres
# qui posent un témoin (ztMETRO 0507). Pose : ztos-temoin exécutable (son
# fichier et son unité ztos-temoin@.service viennent de overlay/), et sa
# règle polkit (devices/samsung-beyond1lte/polkit/50-ztos-temoins.rules),
# posée seule comme celles du tactile et de la console série. Aucun témoin
# dans l'image ; l'unité n'est liée nulle part.

pose_s05_temoins() {
	dans_R "$R/usr/local/sbin/ztos-temoin" "$R/etc/polkit-1/rules.d/50-ztos-temoins.rules"
	[ -f "$R/usr/local/sbin/ztos-temoin" ] || die "ztos-temoin absent de la surcouche"
	[ -f "$R/etc/systemd/system/ztos-temoin@.service" ] || die "ztos-temoin@.service absent de la surcouche"
	chmod 755 "$R/usr/local/sbin/ztos-temoin"
	pas_lien "$R/etc/polkit-1/rules.d/50-ztos-temoins.rules"
	install -m644 "$DEVSRC/polkit/50-ztos-temoins.rules" "$R/etc/polkit-1/rules.d/50-ztos-temoins.rules"
}

controle_s05_temoins() {
	local r=$1 f
	[ -x "$r/usr/local/sbin/ztos-temoin" ] || return 1
	f=$r/etc/systemd/system/ztos-temoin@.service
	grep -qx 'ExecStart=/usr/local/sbin/ztos-temoin %i' "$f" 2> /dev/null || return 1
	! grep -q '^\[Install\]' "$f" || return 1
	f=$r/etc/polkit-1/rules.d/50-ztos-temoins.rules
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -qF '"ztos-temoin@son-appel-off.service"];' "$f" || return 1
	grep -qF 'action.lookup("verb") == "start"' "$f" || return 1
	# aucun témoin posé par l'image
	[ ! -e "$r/etc/ztos/donnees-ipv6.on" ] && [ ! -e "$r/etc/ztos/son-appel.off" ] || return 1
}
