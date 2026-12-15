# Fragment de la couche, ztOS 0.6 (shell 23, 2026-12-14, ligne 6.8) :
# zalarmd, le service des alarmes et des minuteurs de la session de metro
# (applis/zalarmd/, etude-06-horloge.md). Les programmes et les deux unités
# sont posés par « make install » de applis/ (étape du shell 3 dans le script
# d'image) ; ici : l'activation dans la session et le contrôle.
#
# Activation : le socket (aucun processus tant que personne ne s'en sert) et
# le service (lancé une fois à l'ouverture de la session, pour réarmer ce qui
# est en base ; il sort s'il n'a rien à armer). Image seule, rien dans le BOOT.
# Aucune écriture matérielle : le service n'ouvre ni /dev/rtc0, ni wakealarm.
# Essai : scripts/test-zalarmd.sh.

pose_zalarmd() {
	local u=$R/usr/lib/systemd/user w=$R/etc/systemd/user
	dans_R "$R/usr/local/bin/zalarmd"
	[ -f "$R/usr/local/bin/zalarmd" ] && [ ! -L "$R/usr/local/bin/zalarmd" ] || die "zalarmd absent (make install de applis/), ou lien"
	[ -f "$R/usr/local/bin/zalarm" ] && [ ! -L "$R/usr/local/bin/zalarm" ] || die "zalarm absent (make install de applis/), ou lien"
	[ -f "$u/zalarmd.service" ] && [ -f "$u/zalarmd.socket" ] || die "unités de zalarmd absentes de $u"
	chmod 755 "$R/usr/local/bin/zalarmd" "$R/usr/local/bin/zalarm"
	dans_R "$w/sockets.target.wants"
	dans_R "$w/default.target.wants"
	mkdir -p "$w/sockets.target.wants" "$w/default.target.wants"
	ln -sfT /usr/lib/systemd/user/zalarmd.socket "$w/sockets.target.wants/zalarmd.socket"
	ln -sfT /usr/lib/systemd/user/zalarmd.service "$w/default.target.wants/zalarmd.service"
}

# zalarmd_unite FICHIER CLE=VALEUR… : chaque ligne est dans l'unité, mot pour mot
zalarmd_unite() {
	local f=$1 l
	shift
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	for l; do
		grep -qxF -- "$l" "$f" || return 1
	done
}

# controle_zalarmd RACINE : programmes présents et exécutables, unités de la
# session telles qu'écrites, activées par lien ; pas de Restart=always (le
# service sort au repos) ; une seule capacité, CAP_WAKE_ALARM (réveil depuis
# la veille, vague 2 lot 3), aucune autre ; le service ne
# tourne pas en root (unité de la session, pas du système).
controle_zalarmd() {
	local r=$1 u=$1/usr/lib/systemd/user w=$1/etc/systemd/user
	[ -f "$r/usr/local/bin/zalarmd" ] && [ ! -L "$r/usr/local/bin/zalarmd" ] && [ -x "$r/usr/local/bin/zalarmd" ] || return 1
	[ -f "$r/usr/local/bin/zalarm" ] && [ ! -L "$r/usr/local/bin/zalarm" ] && [ -x "$r/usr/local/bin/zalarm" ] || return 1
	zalarmd_unite "$u/zalarmd.socket" 'ListenStream=%t/zalarmd.sock' 'SocketMode=0600' || return 1
	zalarmd_unite "$u/zalarmd.service" 'ExecStart=/usr/local/bin/zalarmd' 'Restart=on-failure' \
		'RestartPreventExitStatus=3' 'Requires=zalarmd.socket' || return 1
	grep -qx 'AmbientCapabilities=CAP_WAKE_ALARM' "$u/zalarmd.service" || return 1
	[ "$(grep -c '^AmbientCapabilities=' "$u/zalarmd.service")" = 1 ] || return 1
	! grep -qE '^(Restart=always|User=|CapabilityBoundingSet=|SecureBits=)' "$u/zalarmd.service" || return 1
	[ ! -e "$r/etc/systemd/system/zalarmd.service" ] || return 1
	[ "$(readlink "$w/sockets.target.wants/zalarmd.socket")" = /usr/lib/systemd/user/zalarmd.socket ] || return 1
	[ "$(readlink "$w/default.target.wants/zalarmd.service")" = /usr/lib/systemd/user/zalarmd.service ] || return 1
}
