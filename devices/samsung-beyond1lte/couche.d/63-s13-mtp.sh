# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14, ztOS 0.6 (shell 13)
#
# Fragment de layer.sh (lot s13_mtp) : le transfert de fichiers par USB
# (docs/versions/06-mtp.md). Les fichiers viennent de overlay/ (zmtp-b1lte,
# ses trois unités) et de polkit/51-zmtp.rules. umtprd vient du paquet
# umtp-responder (paquets/umtp-responder/PKGBUILD, construit par le shell 1
# comme notre libcamera). Pose : le script exécutable, zmtp-b1lte.service
# lié dans multi-user.target (sans ce lien il ne tournerait jamais : leçon
# de U7b), la règle polkit. Charge seulement par défaut : aucun témoin
# usb-transfert.defaut dans l'image.

pose_s13_mtp() {
	local d=${UMTP_ZTOS:-} f
	dans_R "$R/usr/local/sbin/zmtp-b1lte" "$R/etc/polkit-1/rules.d/51-zmtp.rules"
	for f in zmtp-b1lte.service zmtp-b1lte@.service zmtp-umtprd.service; do
		[ -f "$R/etc/systemd/system/$f" ] || die "$f absent de la surcouche"
	done
	chmod 755 "$R/usr/local/sbin/zmtp-b1lte"
	want multi-user.target zmtp-b1lte
	pas_lien "$R/etc/polkit-1/rules.d/51-zmtp.rules"
	install -m644 "$DEVSRC/polkit/51-zmtp.rules" "$R/etc/polkit-1/rules.d/51-zmtp.rules"
	# umtprd : notre paquet (paquets/umtp-responder), comme la libcamera du
	# shell 12. Sans UMTP_ZTOS : rien d'installé ; « transfert » refuse alors
	# proprement (état « erreur umtprd »), le câble garde réseau et console.
	if [ -z "$d" ]; then
		step "umtprd : UMTP_ZTOS non donné, rien d'installé (transfert de fichiers indisponible, charge seulement)"
		return 0
	fi
	[ -s "$d/SHA256SUMS" ] || die "UMTP_ZTOS=$d : SHA256SUMS absent"
	[ "$(grep -c '  umtp-responder-' "$d/SHA256SUMS")" = 1 ] || die "UMTP_ZTOS : un paquet umtp-responder attendu"
	(cd "$d" && sha256sum -c --quiet SHA256SUMS) || die "UMTP_ZTOS : empreinte fausse"
	mkdir -p "$R/var/cache/ztos-paquets"
	while read -r _ f; do
		install -m644 "$d/$f" "$R/var/cache/ztos-paquets/$f"
	done < "$d/SHA256SUMS"
	ch sh -c 'pacman -U --noconfirm --needed /var/cache/ztos-paquets/umtp-responder-*.pkg.tar.*'
	rm -rf "${R:?}/var/cache/ztos-paquets"
}

# controle_s13_mtp RACINE
# - zmtp-b1lte exécutable ; ne touche que le lien ffs.mtp (jamais ncm.usb0
#   ni acm.GS0 : aucun « rm » ni « rmdir » qui les nomme) ;
# - zmtp-b1lte.service lié dans multi-user.target.wants ; les deux autres
#   unités sans [Install] (lancées par zmtp-b1lte et par polkit seulement) ;
# - l'unité d'umtprd bornée (ProtectSystem=strict) ; umtprd, s'il est
#   installé (UMTP_ZTOS), exécutable ;
# - la règle polkit : quatre instances, le seul verbe « start » ;
# - aucun témoin de transfert par défaut dans l'image.
controle_s13_mtp() {
	local r=$1 s d f code
	s=$r/usr/local/sbin/zmtp-b1lte d=$r/etc/systemd/system
	[ -x "$s" ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$s") || return 1
	! grep -qE '(rm|rmdir|unlink)[^|;]*(ncm\.usb0|acm\.GS0)' <<<"$code" || return 1
	grep -qF 'LIEN=$G/configs/c.1/ffs.mtp' <<<"$code" || return 1
	grep -qF 'rm -f "$RUN/verrou"' <<<"$code" || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zmtp-b1lte surveiller' "$d/zmtp-b1lte.service" 2>/dev/null || return 1
	[ "$(readlink "$d/multi-user.target.wants/zmtp-b1lte.service")" = /etc/systemd/system/zmtp-b1lte.service ] || return 1
	for f in zmtp-b1lte@.service zmtp-umtprd.service; do
		[ -f "$d/$f" ] && ! grep -q '^\[Install\]' "$d/$f" || return 1
	done
	grep -qx 'ProtectSystem=strict' "$d/zmtp-umtprd.service" || return 1
	# umtprd : facultatif (UMTP_ZTOS) ; s'il est là, c'est un exécutable
	[ ! -e "$r/usr/bin/umtprd" ] || [ -x "$r/usr/bin/umtprd" ] || return 1
	f=$r/etc/polkit-1/rules.d/51-zmtp.rules
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -qF '"zmtp-b1lte@verrou.service", "zmtp-b1lte@deverrou.service"];' "$f" || return 1
	grep -qF 'action.lookup("verb") == "start"' "$f" || return 1
	[ ! -e "$r/var/lib/ztos/usb-transfert.defaut" ] && [ ! -e "$r/etc/ztos/usb-transfert.defaut" ] || return 1
}
