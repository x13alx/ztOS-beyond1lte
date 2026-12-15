# Fragment de la couche, ztOS 0.6, shell 12 (appareil photo, vague 2, lot 2 ;
# docs/versions/06-journal-s12-camera.md) : nos paquets libcamera
# (paquets/libcamera/PKGBUILD : le récepteur zcam-csis-b1lte, les capteurs
# s5k3p9 et s5k2l4), construits à part par scripts/construire-libcamera-b1lte.sh.
#
# Né coupé : sans LIBCAMERA_ZTOS (dossier des paquets et de leur SHA256SUMS),
# rien n'est installé, et le contrôle exige qu'aucune autre libcamera (celle
# d'Arch, sans notre récepteur) ne soit dans l'image. Avec : les trois paquets,
# empreintes vérifiées, installés par pacman -U ; le contrôle exige alors
# notre bibliothèque (le nom du récepteur dedans) et l'outil cam.

pose_s12_libcamera() {
	local d=${LIBCAMERA_ZTOS:-} f n
	if [ -z "$d" ]; then
		step "libcamera de ztOS : LIBCAMERA_ZTOS non donné, rien d'installé (appareil photo coupé)"
		return 0
	fi
	[ -s "$d/SHA256SUMS" ] || die "LIBCAMERA_ZTOS=$d : SHA256SUMS absent"
	n=$(grep -c '  libcamera-ztos-' "$d/SHA256SUMS")
	[ "$n" = 3 ] || die "LIBCAMERA_ZTOS : $n paquets dans SHA256SUMS, 3 attendus"
	(cd "$d" && sha256sum -c --quiet SHA256SUMS) || die "LIBCAMERA_ZTOS : empreintes fausses"
	mkdir -p "$R/var/cache/ztos-paquets"
	while read -r _ f; do
		install -m644 "$d/$f" "$R/var/cache/ztos-paquets/$f"
	done < "$d/SHA256SUMS"
	ch sh -c 'pacman -U --noconfirm --needed /var/cache/ztos-paquets/libcamera-ztos-*.pkg.tar.*'
	rm -rf "${R:?}/var/cache/ztos-paquets"
}

# s12_libcamera_lib RACINE : la bibliothèque libcamera de la racine, s'il y en a une
s12_libcamera_lib() {
	ls "$1"/usr/lib/libcamera.so.[0-9]* 2>/dev/null | head -n 1
}

# controle_s12_libcamera RACINE : sans bibliothèque, rien à dire ; avec, ce
# doit être la nôtre (le récepteur dans la pipeline « simple »), avec son IPA
# signée et l'outil cam ; jamais la couche V4L2 de compatibilité
controle_s12_libcamera() {
	local l
	l=$(s12_libcamera_lib "$1")
	[ -n "$l" ] || return 0
	grep -aq 'zcam-csis-b1lte' "$l" || return 1
	ls "$1"/usr/lib/libcamera/ipa/ipa_soft_simple.so "$1"/usr/lib/libcamera/ipa/ipa_soft_simple.so.sign > /dev/null 2>&1 || return 1
	[ -x "$1/usr/bin/cam" ] || return 1
	! ls "$1"/usr/lib/libcamera/v4l2-compat.so > /dev/null 2>&1 || return 1
}
