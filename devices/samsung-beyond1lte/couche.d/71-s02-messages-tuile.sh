# Fragment de la couche, ztOS 0.6 (shell 2, lot 11, 2026-12-14) : la tuile
# vivante de Messages quand l'appli est fermée. Les deux unités de
# l'utilisateur viennent de la surcouche (overlay/etc/systemd/user/
# ztmessages-tuile.path et .service) ; ici : leur activation pour toute
# session (default.target, comme zson-b1lte-session dans layer.sh) et le
# contrôle. Rien de matériel, rien qui tourne au repos : l'unité .path
# attend la fermeture du dépôt des SMS de zmodemd. Essai :
# scripts/test-s02-messages-tuile.sh.

pose_s02_messages_tuile() {
	local u w=$R/etc/systemd/user/default.target.wants
	for u in ztmessages-tuile.path ztmessages-tuile.service; do
		[ -f "$R/etc/systemd/user/$u" ] && [ ! -L "$R/etc/systemd/user/$u" ] || die "$u absent de la surcouche, ou lien"
	done
	dans_R "$w"
	mkdir -p "$w"
	ln -sfT /etc/systemd/user/ztmessages-tuile.path "$w/ztmessages-tuile.path"
	ln -sfT /etc/systemd/user/ztmessages-tuile.service "$w/ztmessages-tuile.service"
}

# controle_s02_messages_tuile RACINE
controle_s02_messages_tuile() {
	local r=$1 d=$1/etc/systemd/user u
	for u in ztmessages-tuile.path ztmessages-tuile.service; do
		[ -f "$d/$u" ] && [ ! -L "$d/$u" ] || return 1
		[ "$(readlink "$d/default.target.wants/$u")" = "/etc/systemd/user/$u" ] || return 1
	done
	grep -qx 'PathChanged=/var/lib/ztoscorenetworking/sms/log' "$d/ztmessages-tuile.path" || return 1
	grep -qx 'Unit=ztmessages-tuile.service' "$d/ztmessages-tuile.path" || return 1
	# une seule chose lancée : Messages, en mode tuile, sans fenêtre ; jamais root
	[ "$(grep -c '^ExecStart=' "$d/ztmessages-tuile.service")" = 1 ] || return 1
	grep -qx 'ExecStart=/usr/local/bin/ztmessages --tuile' "$d/ztmessages-tuile.service" || return 1
	grep -qx 'Type=oneshot' "$d/ztmessages-tuile.service" || return 1
	! grep -qiE '^(User|Group|AmbientCapabilities|CapabilityBoundingSet)=' "$d/ztmessages-tuile.service" || return 1
	# rien n'est armé en minuterie
	! grep -qE '^(OnCalendar|OnUnitActiveSec|OnBootSec|Restart)=' "$d/ztmessages-tuile.service" "$d/ztmessages-tuile.path" || return 1
	[ ! -e "$d/ztmessages-tuile.timer" ] || return 1
}
