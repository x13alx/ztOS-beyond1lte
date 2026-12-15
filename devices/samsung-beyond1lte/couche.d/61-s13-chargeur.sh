# ztOS 0.6, shell 13, lot L5 : le chargeur de la MAX77705 par le noyau dans
# l'image (docs/versions/06-charge.md, docs/versions/06-s13-pret.md). Fragment
# de couche, format de docs/versions/06-shells/fragments.md. Repris de la
# branche 06-charge (commit b168d7c, controle_chgnoyau de layer.sh), revu le
# 2026-12-14 :
#   - l'image n'est PAS prête pour le mode reel : chgnoyau-pret n'est pas
#     posé (zbatt, zbatt-pub, wdt-pet, zcharge et le crochet de veille lisent
#     encore 0x69 par I2C) ; zchgnoyau-b1lte refuse donc chgnoyau.on ;
#   - le mode « sim » (témoin /var/lib/ztos/chgnoyau.sim) : le module en dry,
#     à côté de zchg, qui force ses accès (lot L5).
#
# Les fichiers viennent de la surcouche (overlay/) : zchgnoyau-b1lte, son
# service, sa liste noire.

# pose : le script exécutable, le service lié dans multi-user.target
pose_s13_chargeur() {
	dans_R "$R/usr/local/sbin/zchgnoyau-b1lte"
	chmod 755 "$R/usr/local/sbin/zchgnoyau-b1lte"
	want multi-user.target zchgnoyau-b1lte
}

# controle_s13_chargeur RACINE : le module du chargeur n'est chargé que par
# zchgnoyau-b1lte, coupé par défaut, jamais en reel tant que l'image n'est
# pas prête.
# - le lanceur : témoins dans /var/lib/ztos, chgnoyau.off d'abord, puis on,
#   puis sim, sinon off ; refus sur un BOOT d'essai et sans image prête ;
#   trois chargements exactement (sim sans mode, reel, la prise sans mode) ;
#   aucun accès matériel direct ;
# - l'unité : charger, coupée par chgnoyau.off, avant zchg-b1lte, liée ;
# - la liste noire : chargeur et prise, et aucun autre fichier de
#   modprobe.d ou modules-load.d ne nomme ces modules ;
# - aucun témoin chgnoyau.* dans l'image ; chgnoyau-pret ABSENT ;
# - zchg : son passage par le module (chg_noyau) est là.
controle_s13_chargeur() {
	local z=$1/usr/local/sbin/zchgnoyau-b1lte d=$1/etc/systemd/system code f a b c
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(stat -c %a "$z")" = 755 ] || return 1
	code=$(grep -v '^[[:space:]]*#' "$z") || return 1
	grep -qx 'ZT_DONNEES=${ZT_DONNEES:-/var/lib/ztos}' <<<"$code" &&
		grep -qx 'ZT_PRET=${ZT_PRET:-/usr/local/lib/ztos/chgnoyau-pret}' <<<"$code" || return 1
	a=$(grep -nF 'if [ -e "$ZT_DONNEES/chgnoyau.off" ]; then echo off; return; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	b=$(grep -nF 'if [ -e "$ZT_DONNEES/chgnoyau.on" ]; then echo on; return; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	c=$(grep -nF 'if [ -e "$ZT_DONNEES/chgnoyau.sim" ]; then echo sim; else echo off; fi' <<<"$code" | head -n 1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ] || return 1
	for f in 'if essai; then' '[ -e "$ZT_PRET" ] ||' 'if $ZT_MODPROBE max77705-chargeur-b1lte mode=reel; then' \
		'if $ZT_MODPROBE max77705-chargeur-b1lte; then' 'if $ZT_MODPROBE max77705-prise-b1lte; then' \
		'$ZT_MODPROBE zsondes-b1lte mode=reel ||'; do
		grep -qF -- "$f" <<<"$code" || return 1
	done
	[ "$(grep -c '\$ZT_MODPROBE ' <<<"$code")" = 4 ] && ! grep -q 'mode=dry' <<<"$code" || return 1
	# en reel, les sondes avant le chargeur (revue du shell 11, R13-2)
	a=$(grep -n '^	sondes || exit 0$' <<<"$code" | head -n 1 | cut -d: -f1)
	b=$(grep -nF 'if $ZT_MODPROBE max77705-chargeur-b1lte mode=reel; then' <<<"$code" | head -n 1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || return 1
	# la simulation est traitée avant le test de l'image prête, et sort
	a=$(grep -nF 'if [ "$(mode)" = sim ]; then' <<<"$code" | head -n 1 | cut -d: -f1)
	b=$(grep -nF '[ -e "$ZT_PRET" ] ||' <<<"$code" | head -n 1 | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] || return 1
	! grep -qiE 'devmem|i2cget|i2cset|i2ctransfer|/dev/mem|rmmod' <<<"$code" || return 1
	f=$d/zchgnoyau-b1lte.service
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -qx 'ExecStart=/usr/local/sbin/zchgnoyau-b1lte charger' "$f" && grep -qx 'ConditionPathExists=!/var/lib/ztos/chgnoyau.off' "$f" &&
		grep -qx 'Before=zchg-b1lte.service' "$f" && [ "$(grep -c '^ExecStart' "$f")" = 1 ] || return 1
	[ "$(readlink "$d/multi-user.target.wants/zchgnoyau-b1lte.service")" = /etc/systemd/system/zchgnoyau-b1lte.service ] || return 1
	z=$1/etc/modprobe.d/zchgnoyau-b1lte.conf
	[ -f "$z" ] && [ ! -L "$z" ] && [ "$(grep -vE '^[[:space:]]*(#|;)' "$z" | grep . | tr '\n' ' ')" = 'blacklist max77705_chargeur_b1lte blacklist max77705_prise_b1lte blacklist zsondes_b1lte ' ] || return 1
	for f in "$1"/etc/modprobe.d/*.conf "$1"/usr/lib/modprobe.d/*.conf "$1"/etc/modules-load.d/*.conf "$1"/usr/lib/modules-load.d/*.conf; do
		[ -f "$f" ] && [ "$f" != "$z" ] || continue
		! grep -vE '^[[:space:]]*(#|;)' "$f" | grep -qiE 'max77705.(chargeur|prise)' || return 1
	done
	for f in "$1"/var/lib/ztos/chgnoyau.* "$1"/etc/ztos/chgnoyau.*; do
		[ ! -e "$f" ] && [ ! -L "$f" ] || return 1
	done
	[ ! -e "$1/usr/local/lib/ztos/chgnoyau-pret" ] && [ ! -L "$1/usr/local/lib/ztos/chgnoyau-pret" ] || return 1
	f=$1/usr/local/bin/zchg
	[ -f "$f" ] || return 1
	grep -qx 'CHGM=/sys/module/max77705_chargeur_b1lte/parameters/mode' "$f" &&
		grep -qxF '	if [ "$m" = dry ]; then' "$f" && grep -qxF 'chg_noyau' "$f" && grep -qxF '	chg_noyau' "$f" || return 1
}
