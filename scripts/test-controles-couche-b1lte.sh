#!/bin/bash
# test-controles-couche-b1lte : rejoue controle_gadget et controle_watchdog,
# extraits TELS QUELS de devices/samsung-beyond1lte/layer.sh, avec les options
# de build-b1lte-image.sh (set -euo pipefail), sans root, sur les vrais fichiers
# du dépôt et sur des copies piégées. Écrit pour ztOS beyond1lte, 2026-11-22
# (5e lancement : « starlte » d'un commentaire refusait notre gadget).
# Complété le 2026-11-22 (lot E) : controle_zbatt_pub sur de fausses racines.
# Complété le 2026-11-23 (lot F) : controle_langue (language = fr dans la
# config du skel) et controle_session_lang (LANG=fr_FR.UTF-8 dans session.env).
# Complété le 2026-11-23 (Wi-Fi, préparation) : controle_wlan_inactif.
# Complété le 2026-11-23 (lot G) : controle_zlowbatt, controle_taille
# (display_size = compact dans la config du skel).
# Complété le 2026-11-24 : controle_bienvenue (commentaires ignorés) et
# controle_tuiles. Puis (ztOS 0.3) : controle_wlan remplace
# controle_wlan_inactif (Wi-Fi au démarrage par zwlan-b1lte seulement).
# Complété le 2026-11-24 (ztOS 0.4) : controle_osrelease_modele (modèle
# d'os-release à balises), puis controle_anciens_noms (plus aucun « b1 »).
# Complété le 2026-11-24 (ztOS 0.4, GPU) : controle_gpu (panfrost chargé par
# zgpu-b1lte seulement, jamais en réel d'office, devmem en lecture seule).
# Complété le 2026-11-24 (ztOS 0.4, son) : controle_son sur les VRAIES
# couches overlay et overlay-son posées ensemble comme layer.sh (les cas un
# par un sont dans scripts/test-zson-b1lte.sh) ; les autres contrôles
# (Wi-Fi, GPU, anciens noms) acceptent toujours la racine avec le son.
# Complété le 2026-11-24 (ztOS 0.4, Store) : le VRAI bloc skip.txt de
# build-b1lte-image.sh rejoué sur os/overlay de beyondx b05e159 (les cinq
# entrées du Store gardées, le reste retiré, arrêt si skip.txt ou un fichier
# du Store change), puis controle_store sur le résultat et sur des pièges.
# Complété le 2026-11-24 (ztOS 0.4, utilisateur metro) : controle_compte et
# controle_acces sur une racine finie faite sans root (comptes de l'archive
# modifiés par les VRAIES commandes de build-b1lte-image.sh, avec -P sous
# unshare -r ; VRAI bloc de layer.sh qui retire 99-ztos-alarm et zrn-pushd ;
# gabarits rendus comme ztos-user-dropins), mot de passe beyond1lte vérifié
# par crypt, puis des pièges ; ztmetro-session essayé avec un faux ztmetro
# (demande de Paramètres tant que le marqueur existe, et seulement alors).
# Complété le 2026-11-26 (correctif ztMETRO 0012, Appareils et services) :
# controle_components sur les vraies couches, puis sur la liste du S9 de
# beyondx b05e159 et sur des pièges.
# Complété le 2026-12-12 (forme B) : forme_b et controle_forme_b sur une racine
# faite des vrais fichiers de la couche, puis des pièges.
# Complété le 2026-12-12 (0.5.2, 052-sans-aur) : la racine d'avant forme_b a
# les cinq pièces d'installation du Store (beyondx b05e159, notre
# ztstore-helper) et le Store ; forme_b les retire (le Store reste) et refuse
# une racine inattendue sans rien toucher ; controle_sans_store (dans
# controle_forme_b) refuse chaque pièce revenue, un lien, un dossier vide,
# une unité, une règle polkit ou un sudoers qui les nomme ; la forme A
# (controle_store, controle_store_cles) accepte toujours la racine d'avant.
# Complété le 2026-12-12 (052-formeb) : controle_forme_b relit aussi nos
# ztos-media-fetch et zcommons-fetch (téléchargements dans /var/local/share) ;
# controle_console sur la vraie surcouche et le vrai bloc bash.bashrc de
# layer.sh, puis des pièges, et le délai essayé dans un vrai bash.
# Complété le 2026-12-12 (0114, console série éteinte par défaut) :
# controle_console_serie sur les vrais fichiers (surcharge de
# serial-getty@ttyGS0, ztos-console-serie, son unité, sa règle polkit, le
# gadget), puis des pièges.
# Complété le 2026-12-03 (lot 1, F11) : ztmetro-session sans exec ; cinq
# journaux, fichier ~/.config/ztmetro/env (style toujours Metro), statut de
# fin dans le journal et rendu à greetd, TERM passé au shell.
# Complété le 2026-12-04 (lot 3, verrouillage par code) : controle_passcoded
# sur la vraie unité et de faux binaires, puis des pièges ; want, compilation
# et paquets relus dans layer.sh, build-b1lte-image.sh et packages.txt.
# Complété le 2026-12-04 (point 4, Bienvenue retirée à la source) : les
# tuiles sont notre fichier de la surcouche (plus les sed de layer.sh) ;
# controle_tuiles sur lui, son contenu comparé à celui de b05e159 (Terminal →
# foot, sans Welcome ni Updates), l'empreinte de layer.sh vérifiée.
# Complété le 2026-12-12 (0.5.2, 052-magasin) : controle_store_cles refuse un
# ztstore-helper sans la garde de lecture seule, ou avec elle après pacman.
# Complété le 2026-12-06 (0045, langues) : controle_store_cles, ztstore-helper
# de la surcouche (clés store.installed, store.removed) accepté, celui de
# beyondx (« Installed », « Removed ») refusé, puis des pièges.
# Complété le 2026-12-06 (0046, lecture) : controle_lecture (playerctl et sa
# bibliothèque) sur de fausses racines ; playerctl dans packages.txt.
# Complété le 2026-12-06 (version corrective de la 0.5, interface-051) :
# controle_veille, et le vrai bloc de layer.sh (timeout = 60) rejoué sur le
# skel de beyondx, avec et sans ligne timeout.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
L=$SRC/devices/samsung-beyond1lte/layer.sh
G=$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/zboot-usb-gadget
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/f.sh"
[ "$(grep -c '^controle_' "$T/f.sh")" = 50 ] && grep -q '^forme_b()' "$T/f.sh" || { echo "extraction ratée"; exit 1; }	# 50 : controle_tables_cam (0.6, appareil photo, shell 12) ; 49 : controle_chaleur (0.5.2.3, 9384d09 ; compte oublié jusqu'à la suite complète de la 0.5.3, 2026-12-13 : ce test passe désormais dans tests-rapides.sh dès que layer.sh change) ; 48 : controle_vibreur (052-max77705-m3) et controle_modem, fusion du 2026-12-12 ; 47 : controle_modem (zmodemd dans l'image, integration-052, 2026-12-12 ; cas dans test-zmodemd-lanceur-b1lte.sh) ; 46 : controle_console_serie (0114) et controle_sans_store (052-sans-aur), fusion du 2026-12-12 ; 45 : l'un ou l'autre seul ; 44 : controle_console (052-formeb, 2026-12-12) ; 43 : controle_codec (micro-052, 2026-12-11 ; cas dans test-zson-b1lte.sh) ; 42 : controle_forme_b, et forme_b (2026-12-12) ; 41 : controle_zlampe (2026-12-07) ; 40 : controle_marche, controle_repos, controle_rtc (integration-051, 2026-12-07) ; 37 : controle_micro (preparation-051, 2026-12-07) ; 36 : controle_pitch (lot-051), controle_veille (interface-051) et controle_tactile (ecran-eteint-051), version corrective 0.5.1, 2026-12-06 (cas de controle_pitch dans test-pitch-b1lte.sh, partie F) ; 33 : controle_lampe (0.5, capteurs-05, 2026-12-06 ; cas dans test-flash-b1lte.sh, partie E) ; 32 : controle_lecture (0046, 2026-12-06) ; 31 : controle_bt (0.5, bluetooth-05, 2026-12-06) ; 30 : controle_gardes et controle_store_cles (0.5, 2026-12-06) ; 28 : controle_charge (0.4.5, 2026-12-04) ; 22 : controle_horloge (2026-12-03) ; 23 : controle_gov (DVFS, 2026-12-03) ; 24 : controle_redemarrage (2026-12-03) ; 25 : controle_passcoded (lot 3, 2026-12-04) ; 26 : controle_energie (lot 4, 2026-12-04) ; 27 : controle_luminosite (2026-12-04)
# shellcheck disable=SC1091
. "$T/f.sh"
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d (accepté : $r)"; ok=$((ok + 1)); else echo "KO  $d (accepté : $r, attendu $a)"; ko=$((ko + 1)); fi
}
piege() {	# piege NOM SED : copie du vrai gadget modifiée par SED
	sed "$2" "$G" > "$T/$1"; cmp -s "$G" "$T/$1" && { echo "piège $1 sans effet"; exit 1; }; echo "$T/$1"
}

echo "== gadget"
attendu oui "vrai gadget du dépôt (« starlte » en commentaire l.5)" controle_gadget "$G"
grep -n starlte "$G" | sed 's/^/    /'
attendu non "« starlte » dans une ligne de code (numéro de série)" \
	controle_gadget "$(piege serie 's|echo "beyond1lte" > |echo "starlte" > |')"
# shellcheck disable=SC2016 # « $a » est la commande sed (ajouter en fin)
attendu non "« starlte » ajouté en code, le reste intact" \
	controle_gadget "$(piege ajout '$a echo starlte > /dev/null')"
attendu non "produit du S9 en code" \
	controle_gadget "$(piege s9 's|echo "Galaxy S10 ztOS" > |echo "Galaxy S9 Arch Linux ARM" > |')"
attendu non "ligne du produit mise en commentaire" \
	controle_gadget "$(piege commente 's|^echo "Galaxy S10 ztOS"|# echo "Galaxy S10 ztOS"|')"
attendu non "ligne du numéro de série mise en commentaire" \
	controle_gadget "$(piege seriecom 's|^echo "beyond1lte"|#echo "beyond1lte"|')"
git -C "$BX" show b05e159:rootfs/overlay/usr/local/sbin/zboot-usb-gadget > "$T/beyondx"
attendu non "gadget d'origine de beyondx (S9)" controle_gadget "$T/beyondx"
: > "$T/vide"
attendu non "fichier vide" controle_gadget "$T/vide"
attendu non "fichier absent" controle_gadget "$T/absent"

echo "== RuntimeWatchdogSec"
attendu oui "dossier absent" controle_watchdog "$T/pas-de-dossier"
mkdir "$T/d0"
attendu oui "dossier vide" controle_watchdog "$T/d0"
mkdir "$T/d1"; git -C "$BX" show b05e159:rootfs/overlay/etc/systemd/system.conf.d/10-zboot-watchdog.conf > "$T/d1/10-zboot-watchdog.conf"
attendu non "10-zboot-watchdog.conf de ztOS (actif)" controle_watchdog "$T/d1"
mkdir "$T/d2"; printf '[Manager]\n#RuntimeWatchdogSec=30s\n; RuntimeWatchdogSec=off\n# un mot : RuntimeWatchdogSec\n' > "$T/d2/x.conf"
attendu oui "seulement en commentaires (# et ;)" controle_watchdog "$T/d2"
mkdir "$T/d3"; printf '[Manager]\n  RuntimeWatchdogSec = 30s\n' > "$T/d3/y.conf"
attendu non "clé active indentée, avec espaces" controle_watchdog "$T/d3"

echo "== cutout_pill (config ztMETRO du skel)"
# la config du skel de ztOS (b05e159), comme layer.sh la reçoit
git -C "$BX" show b05e159:os/overlay/etc/skel/.config/ztmetro/config > "$T/skel"
printf 'language = fr\ncutout_pill = off\n' | cat "$T/skel" - > "$T/pill-ok"
attendu oui "skel avec « cutout_pill = off » (comme layer.sh l'écrit)" controle_pill "$T/pill-ok"
attendu non "skel sans ligne cutout_pill" controle_pill "$T/skel"

echo "== language = fr (config ztMETRO du skel, lot F)"
attendu oui "skel avec « language = fr » (comme layer.sh l'écrit)" controle_langue "$T/pill-ok"
attendu non "skel d'origine, sans ligne language" controle_langue "$T/skel"
printf 'language = en\ncutout_pill = off\n' | cat "$T/skel" - > "$T/lang-en"
attendu non "« language = en » (ALPHA-1)" controle_langue "$T/lang-en"
printf 'language = fr\nlanguage = uz\n' | cat "$T/skel" - > "$T/lang-deux"
attendu non "deux lignes language (fr puis uz)" controle_langue "$T/lang-deux"
printf '  language=fr\n' | cat "$T/skel" - > "$T/lang-forme"
attendu non "« language=fr » indenté, sans espaces (mal écrit)" controle_langue "$T/lang-forme"
attendu non "config absente" controle_langue "$T/pas-de-config"

echo "== display_size = compact (config ztMETRO du skel, lot G)"
printf 'language = fr\ncutout_pill = off\ndisplay_size = compact\n' | cat "$T/skel" - > "$T/taille-ok"
attendu oui "skel avec « display_size = compact » (comme layer.sh l'écrit)" controle_taille "$T/taille-ok"
attendu non "skel d'origine, sans ligne display_size (4.0)" controle_taille "$T/skel"
printf 'display_size = normal\n' | cat "$T/skel" - > "$T/taille-normal"
attendu non "« display_size = normal »" controle_taille "$T/taille-normal"
printf 'display_size = compact\ndisplay_size = large\n' | cat "$T/skel" - > "$T/taille-deux"
attendu non "deux lignes display_size (compact puis large)" controle_taille "$T/taille-deux"
printf 'display_size = compact\nscale = 4.0\n' | cat "$T/skel" - > "$T/taille-scale"
attendu non "« scale = 4.0 » fixe, qui ferait ignorer display_size" controle_taille "$T/taille-scale"
printf 'display_size = compact\nscale = auto\n' | cat "$T/skel" - > "$T/taille-auto"
attendu oui "« scale = auto » en plus (sans effet sur display_size)" controle_taille "$T/taille-auto"
attendu non "config absente" controle_taille "$T/pas-de-config"

echo "== timeout = 60 (config ztMETRO du skel, version corrective de la 0.5)"
# le VRAI bloc de layer.sh rejoué sur une copie du skel de beyondx (timeout = 120)
cp "$T/taille-ok" "$T/veille-ok"
grep -qx 'timeout = 120' "$T/veille-ok" || { echo "skel de beyondx sans « timeout = 120 » : cas à revoir"; exit 1; }
sed -n '/^# Veille de l.écran à 1 minute par défaut/,/^fi$/p' "$L" > "$T/veille-bloc.sh"
[ "$(grep -c 'timeout = 60' "$T/veille-bloc.sh")" = 2 ] || { echo "bloc de la veille non extrait"; exit 1; }
ZC=$T/veille-ok
# shellcheck disable=SC1091
. "$T/veille-bloc.sh"
attendu oui "skel de beyondx passé par le bloc de layer.sh (120 -> 60)" controle_veille "$T/veille-ok"
grep -v '^[[:space:]]*timeout[[:space:]]*=' "$T/skel" > "$T/veille-sans"
cp "$T/veille-sans" "$T/veille-ajout"
ZC=$T/veille-ajout
# shellcheck disable=SC1091
. "$T/veille-bloc.sh"
attendu oui "skel sans ligne timeout : le bloc l'ajoute" controle_veille "$T/veille-ajout"
attendu non "skel d'origine (timeout = 120)" controle_veille "$T/skel"
attendu non "skel sans ligne timeout" controle_veille "$T/veille-sans"
printf 'timeout = 60\ntimeout = 180\n' | cat "$T/veille-sans" - > "$T/veille-deux"
attendu non "deux lignes timeout (60 puis 180)" controle_veille "$T/veille-deux"
printf 'timeout=60\n' | cat "$T/veille-sans" - > "$T/veille-forme"
attendu non "« timeout=60 » sans espaces (mal écrit)" controle_veille "$T/veille-forme"
attendu non "config absente" controle_veille "$T/pas-de-config"

echo "== LANG=fr_FR.UTF-8 (session.env, lot F)"
SE=$SRC/devices/samsung-beyond1lte/overlay/etc/ztos/session.env
attendu oui "vrai session.env du dépôt" controle_session_lang "$SE"
grep -n 'LANG' "$SE" | sed 's/^/    /'
grep -v '^export LANG=' "$SE" > "$T/se-sans"
attendu non "session.env sans LANG" controle_session_lang "$T/se-sans"
printf 'export LC_ALL=C\n' | cat "$SE" - > "$T/se-lcall"
attendu non "un LC_ALL=C ajouté après (écraserait LANG)" controle_session_lang "$T/se-lcall"
sed 's/^export LANG=fr_FR.UTF-8$/export LANG=en_US.UTF-8/' "$SE" > "$T/se-en"
attendu non "LANG=en_US.UTF-8" controle_session_lang "$T/se-en"
sed 's/^export LANG=fr_FR.UTF-8$/# export LANG=fr_FR.UTF-8/' "$SE" > "$T/se-com"
attendu non "la ligne LANG mise en commentaire" controle_session_lang "$T/se-com"
printf 'export LANG=fr_FR.UTF-8\n' | cat "$SE" - > "$T/se-deux"
attendu non "LANG exporté deux fois" controle_session_lang "$T/se-deux"
attendu non "session.env absent" controle_session_lang "$T/pas-de-session"

echo "== zbatt-pub (lot E)"
O=$SRC/devices/samsung-beyond1lte/overlay
racine() {	# racine NOM [SED] : fausse racine avec l'unité, le script (modifié par SED) et le lien
	local r=$T/$1
	mkdir -p "$r/etc/systemd/system/multi-user.target.wants" "$r/usr/local/bin"
	cp "$O/etc/systemd/system/zbatt-pub.service" "$r/etc/systemd/system/"
	if [ -n "${2:-}" ]; then
		sed "$2" "$O/usr/local/bin/zbatt-pub" > "$r/usr/local/bin/zbatt-pub"
		cmp -s "$O/usr/local/bin/zbatt-pub" "$r/usr/local/bin/zbatt-pub" && { echo "piège $1 sans effet"; exit 1; }
	else
		cp "$O/usr/local/bin/zbatt-pub" "$r/usr/local/bin/"
	fi
	chmod 755 "$r/usr/local/bin/zbatt-pub"
	ln -sfT /etc/systemd/system/zbatt-pub.service "$r/etc/systemd/system/multi-user.target.wants/zbatt-pub.service"
	echo "$r"
}
attendu oui "vrai script et vraie unité du dépôt (i2cset, devmem, 0x25 en commentaire seulement)" \
	controle_zbatt_pub "$(racine zb-ok)"
grep -nE 'i2cset|devmem|0x25' "$O/usr/local/bin/zbatt-pub" | sed 's/^/    /'
# (pièges suivants : commandes sed, « $ » et « $( » littéraux)
# shellcheck disable=SC2016
attendu non "un i2cset ajouté en code" \
	controle_zbatt_pub "$(racine zb-i2cset '$a i2cset -y "$BUS" 0x69 0xbd 0x01')"
# shellcheck disable=SC2016
attendu non "lecture forcée (-f)" \
	controle_zbatt_pub "$(racine zb-force 's|v=$(i2cget -y |v=$(i2cget -f -y |')"
# shellcheck disable=SC2016
attendu non "écriture I2C de 2 octets (w2@)" \
	controle_zbatt_pub "$(racine zb-w2 's|"w1@$1" "$2" r2|"w2@$1" "$2" 0x00|')"
attendu non "0xB0 (CHG_INT) ajouté à la liste" \
	controle_zbatt_pub "$(racine zb-b0 's/0x69:0xb3 | 0x69:0xb4)/0x69:0xb3 | 0x69:0xb4 | 0x69:0xB0)/')"
# shellcheck disable=SC2016
attendu non "un devmem en code" \
	controle_zbatt_pub "$(racine zb-devmem '$a devmem 0x15c40000 32')"
r=$(racine zb-inactif); rm "$r/etc/systemd/system/multi-user.target.wants/zbatt-pub.service"
attendu non "unité non activée (pas de lien dans multi-user.target.wants)" controle_zbatt_pub "$r"
r=$(racine zb-nonexec); chmod 644 "$r/usr/local/bin/zbatt-pub"
attendu non "script non exécutable" controle_zbatt_pub "$r"
attendu non "racine vide" controle_zbatt_pub "$T/rien"
echo "== Wi-Fi au démarrage par zwlan-b1lte seulement (ztOS 0.3, 2026-11-24)"
wracine() {	# wracine NOM : fausse racine avec les VRAIS fichiers du dépôt, liés comme layer.sh et build-b1lte-image.sh
	local r=$T/$1 d
	d=$r/etc/systemd/system
	mkdir -p "$r/etc/modprobe.d" "$d/multi-user.target.wants" "$d/graphical.target.wants" \
		"$r/usr/local/sbin" "$r/etc/NetworkManager/conf.d"
	cp "$O/etc/modprobe.d/zb1lte-premier-demarrage.conf" "$r/etc/modprobe.d/"
	cp "$O/etc/systemd/system/zwlan-b1lte.service" "$O/etc/systemd/system/zwlan-b1lte-ok.service" "$d/"
	cp "$O/usr/local/sbin/zwlan-b1lte" "$r/usr/local/sbin/"; chmod 755 "$r/usr/local/sbin/zwlan-b1lte"
	cp "$O/etc/NetworkManager/conf.d/50-zb1lte-usb0.conf" "$r/etc/NetworkManager/conf.d/"
	ln -s /etc/systemd/system/zwlan-b1lte.service "$d/multi-user.target.wants/"
	ln -s /etc/systemd/system/zwlan-b1lte-ok.service "$d/graphical.target.wants/"
	ln -s /usr/lib/systemd/system/NetworkManager.service "$d/multi-user.target.wants/"
	echo "$r"
}
attendu oui "vrais fichiers du dépôt : liste noire, zwlan-b1lte, NetworkManager, usb0 non géré" controle_wlan "$(wracine w-ok)"
r=$(wracine w-sans-pcie); sed -i '/^blacklist pcie_exynos9820$/d' "$r/etc/modprobe.d/zb1lte-premier-demarrage.conf"
attendu non "pcie_exynos9820 retiré de la liste noire" controle_wlan "$r"
r=$(wracine w-com); sed -i 's/^blacklist brcmfmac$/# blacklist brcmfmac/' "$r/etc/modprobe.d/zb1lte-premier-demarrage.conf"
attendu non "blacklist brcmfmac mis en commentaire" controle_wlan "$r"
r=$(wracine w-dry0); echo 'options pcie_exynos9820 dry=0' > "$r/etc/modprobe.d/wlan.conf"
attendu non "« options pcie_exynos9820 dry=0 » ajouté (chargement hors zwlan-b1lte)" controle_wlan "$r"
r=$(wracine w-dry0com); echo '# options pcie_exynos9820 dry=0' > "$r/etc/modprobe.d/wlan.conf"
attendu oui "la même ligne en commentaire" controle_wlan "$r"
r=$(wracine w-install); mkdir -p "$r/usr/lib/modprobe.d"; echo 'install brcmfmac /bin/true' > "$r/usr/lib/modprobe.d/x.conf"
attendu non "« install brcmfmac » dans usr/lib/modprobe.d" controle_wlan "$r"
r=$(wracine w-load); mkdir -p "$r/etc/modules-load.d"; echo 'pcie-exynos9820' > "$r/etc/modules-load.d/wlan.conf"
attendu non "pcie-exynos9820 dans modules-load.d" controle_wlan "$r"
r=$(wracine w-cfg); mkdir -p "$r/usr/lib/modules-load.d"; echo 'cfg80211' > "$r/usr/lib/modules-load.d/c.conf"
attendu non "cfg80211 dans usr/lib/modules-load.d" controle_wlan "$r"
r=$(wracine w-nm); rm "$r/etc/systemd/system/multi-user.target.wants/NetworkManager.service"
attendu non "NetworkManager non activé" controle_wlan "$r"
r=$(wracine w-usb0); sed -i 's/^unmanaged-devices=.*/unmanaged-devices=none/' "$r/etc/NetworkManager/conf.d/50-zb1lte-usb0.conf"
attendu non "usb0 géré par NetworkManager" controle_wlan "$r"
r=$(wracine w-usb0c); sed -i 's/^unmanaged-devices=/# unmanaged-devices=/' "$r/etc/NetworkManager/conf.d/50-zb1lte-usb0.conf"
attendu non "la ligne usb0 en commentaire" controle_wlan "$r"
r=$(wracine w-sans-srv); rm "$r/etc/systemd/system/multi-user.target.wants/zwlan-b1lte.service"
attendu non "zwlan-b1lte non activé" controle_wlan "$r"
r=$(wracine w-sans-ok); rm "$r/etc/systemd/system/graphical.target.wants/zwlan-b1lte-ok.service"
attendu non "zwlan-b1lte-ok (garde) non activé" controle_wlan "$r"
r=$(wracine w-ok-avant); sed -i 's/^After=.*/After=zwlan-b1lte.service/' "$r/etc/systemd/system/zwlan-b1lte-ok.service"
attendu non "garde levée sans attendre greetd" controle_wlan "$r"
r=$(wracine w-exec); sed -i 's|^ExecStart=.*|ExecStart=/usr/local/sbin/zwlan-b1lte interface-atteinte|' "$r/etc/systemd/system/zwlan-b1lte.service"
attendu non "zwlan-b1lte.service ne charge pas" controle_wlan "$r"
r=$(wracine w-nonexec); chmod 644 "$r/usr/local/sbin/zwlan-b1lte"
attendu non "zwlan-b1lte non exécutable" controle_wlan "$r"
r=$(wracine w-sans-inter); sed -i "/zboot\\\\.wlan=off/d" "$r/usr/local/sbin/zwlan-b1lte"
attendu non "interrupteur zboot.wlan=off retiré du code" controle_wlan "$r"
r=$(wracine w-inter-com); sed -i 's|^\(.*/etc/ztos/wlan.off.*\)$|# \1|' "$r/usr/local/sbin/zwlan-b1lte"
attendu non "/etc/ztos/wlan.off seulement en commentaire" controle_wlan "$r"
r=$(wracine w-rmmod); echo 'rmmod brcmfmac' >> "$r/usr/local/sbin/zwlan-b1lte"
attendu non "un rmmod en code" controle_wlan "$r"
r=$(wracine w-zwlan); : > "$r/etc/systemd/system/zwlan.service"
attendu non "zwlan.service (beyondx) présent" controle_wlan "$r"
r=$(wracine w-guard); : > "$r/etc/systemd/system/zwlan-guard.service"
attendu non "zwlan-guard.service (beyondx) présent" controle_wlan "$r"
attendu non "racine vide" controle_wlan "$T/rien-w"
echo "== GPU par zgpu-b1lte seulement (ztOS 0.4, 2026-11-24)"
gracine() {	# gracine NOM : fausse racine avec les VRAIS fichiers du dépôt, liés comme layer.sh
	local r=$T/$1 d
	d=$r/etc/systemd/system
	mkdir -p "$r/etc/modprobe.d" "$d/multi-user.target.wants" "$d/graphical.target.wants" "$r/usr/local/sbin" "$r/etc/ztos"
	cp "$O/etc/modprobe.d/zb1lte-premier-demarrage.conf" "$r/etc/modprobe.d/"
	cp "$O/etc/systemd/system/zgpu-b1lte.service" "$O/etc/systemd/system/zgpu-b1lte-ok.service" "$d/"
	cp "$O/usr/local/sbin/zgpu-b1lte" "$r/usr/local/sbin/"; chmod 755 "$r/usr/local/sbin/zgpu-b1lte"
	: > "$r/etc/ztos/gpu.on"	# ztOS 0.4.1 : posé par layer.sh
	ln -s /etc/systemd/system/zgpu-b1lte.service "$d/multi-user.target.wants/"
	ln -s /etc/systemd/system/zgpu-b1lte-ok.service "$d/graphical.target.wants/"
	echo "$r"
}
GS=usr/local/sbin/zgpu-b1lte
attendu oui "vrais fichiers du dépôt : liste noire, zgpu-b1lte et sa garde" controle_gpu "$(gracine g-ok)"
r=$(gracine g-sans-bl); sed -i '/^blacklist panfrost$/d' "$r/etc/modprobe.d/zb1lte-premier-demarrage.conf"
attendu non "panfrost retiré de la liste noire" controle_gpu "$r"
r=$(gracine g-bl-com); sed -i 's/^blacklist panfrost$/# blacklist panfrost/' "$r/etc/modprobe.d/zb1lte-premier-demarrage.conf"
attendu non "blacklist panfrost mis en commentaire" controle_gpu "$r"
r=$(gracine g-dry0); echo 'options panfrost dry=0' > "$r/etc/modprobe.d/gpu.conf"
attendu non "« options panfrost dry=0 » (réel d'office, hors zgpu-b1lte)" controle_gpu "$r"
r=$(gracine g-dry0com); echo '# options panfrost dry=0' > "$r/etc/modprobe.d/gpu.conf"
attendu oui "la même ligne en commentaire" controle_gpu "$r"
r=$(gracine g-load); mkdir -p "$r/etc/modules-load.d"; echo 'panfrost' > "$r/etc/modules-load.d/gpu.conf"
attendu non "panfrost dans modules-load.d" controle_gpu "$r"
r=$(gracine g-sched); mkdir -p "$r/usr/lib/modules-load.d"; echo 'gpu_sched' > "$r/usr/lib/modules-load.d/gpu.conf"
attendu non "gpu_sched dans usr/lib/modules-load.d" controle_gpu "$r"
r=$(gracine g-install); mkdir -p "$r/usr/lib/modprobe.d"; echo 'install panfrost /bin/true' > "$r/usr/lib/modprobe.d/gpu.conf"
attendu non "« install panfrost » dans usr/lib/modprobe.d" controle_gpu "$r"
# ztOS 0.4.1 (décision de x13alx, 2026-11-26) : gpu.on dans l'image, ni read ni off
r=$(gracine g-on); rm "$r/etc/ztos/gpu.on"
attendu non "/etc/ztos/gpu.on absent (0.4.1 : GPU actif d'office)" controle_gpu "$r"
r=$(gracine g-on-lien); rm "$r/etc/ztos/gpu.on"; ln -s /dev/null "$r/etc/ztos/gpu.on"
attendu non "/etc/ztos/gpu.on est un lien" controle_gpu "$r"
r=$(gracine g-on-plein); echo x > "$r/etc/ztos/gpu.on"
attendu non "/etc/ztos/gpu.on non vide" controle_gpu "$r"
r=$(gracine g-read); : > "$r/etc/ztos/gpu.read"
attendu non "/etc/ztos/gpu.read dans l'image" controle_gpu "$r"
r=$(gracine g-off); : > "$r/etc/ztos/gpu.off"
attendu non "/etc/ztos/gpu.off dans l'image (0.4.1 : l'arrêt se pose sur le téléphone ou par la BOOT)" controle_gpu "$r"
r=$(gracine g-off-lien); ln -s /nulle-part "$r/etc/ztos/gpu.off"
attendu non "/etc/ztos/gpu.off en lien cassé" controle_gpu "$r"
# ztOS 0.4.1 : la garde levée seulement si l'interface tourne vraiment
r=$(gracine g-rendu); sed -i 's/^\t\telif \[ -n "\$exige" \] \&\& ! n=\$(rendu_gpu "\$p"); then$/\t\telif false; then/' "$r/$GS"
attendu non "garde levée sans regarder le nœud de rendu de panfrost" controle_gpu "$r"
r=$(gracine g-stable); sed -i 's/ZG_STABLE=\${ZG_STABLE:-20}/ZG_STABLE=${ZG_STABLE:-1}/' "$r/$GS"
attendu non "stabilité ramenée à 1 tour" controle_gpu "$r"
r=$(gracine g-sans-bloque); sed -i 's|zgarde_echec "\$ZG_ETAT" "interface|true "$ZG_ETAT" "interface|' "$r/$GS"
attendu non "échec de l'interface sans « bloque »" controle_gpu "$r"
r=$(gracine g-sans-alerte); sed -i 's/alerte "interface non validée/dit "interface non validée/' "$r/$GS"
attendu non "échec de l'interface sans alerte" controle_gpu "$r"
r=$(gracine g-delai); sed -i '/^TimeoutStartSec=180$/d' "$r/etc/systemd/system/zgpu-b1lte-ok.service"
attendu non "zgpu-b1lte-ok sans délai borné" controle_gpu "$r"
attendu oui "layer.sh pose gpu.on (fichier vide, jamais à travers un lien)" bash -c '
	grep -qxF "dans_R \"\$R/etc/ztos\" \"\$R/etc/ztos/gpu.on\"" "$1" && grep -qxF "pas_lien \"\$R/etc/ztos/gpu.on\"" "$1" &&
	grep -qxF ": > \"\$R/etc/ztos/gpu.on\"" "$1"' _ "$SRC/devices/samsung-beyond1lte/layer.sh"
r=$(gracine g-sans-srv); rm "$r/etc/systemd/system/multi-user.target.wants/zgpu-b1lte.service"
attendu non "zgpu-b1lte non activé" controle_gpu "$r"
r=$(gracine g-sans-ok); rm "$r/etc/systemd/system/graphical.target.wants/zgpu-b1lte-ok.service"
attendu non "zgpu-b1lte-ok (garde) non activé" controle_gpu "$r"
r=$(gracine g-apres); sed -i 's/^Before=greetd.service$/After=greetd.service/' "$r/etc/systemd/system/zgpu-b1lte.service"
attendu non "zgpu-b1lte après greetd (wlroots ne verrait pas le GPU)" controle_gpu "$r"
r=$(gracine g-ok-avant); sed -i 's/^After=.*/After=zgpu-b1lte.service/' "$r/etc/systemd/system/zgpu-b1lte-ok.service"
attendu non "garde levée sans attendre greetd" controle_gpu "$r"
r=$(gracine g-pre); sed -i '/^ExecStartPre=/d' "$r/etc/systemd/system/zgpu-b1lte.service"
attendu non "zgpu-b1lte.service ne charge pas (ExecStartPre absent)" controle_gpu "$r"
r=$(gracine g-nonexec); chmod 644 "$r/$GS"
attendu non "zgpu-b1lte non exécutable" controle_gpu "$r"
r=$(gracine g-sans-inter); sed -i "/zboot\\\\.gpu=off/d" "$r/$GS"
attendu non "interrupteur zboot.gpu=off retiré du code" controle_gpu "$r"
r=$(gracine g-sans-garde); sed -i 's/en-cours/en_cours/g' "$r/$GS"
attendu non "garde anti-boucle retirée (plus de « en-cours »)" controle_gpu "$r"
r=$(gracine g-rmmod); echo 'rmmod panfrost' >> "$r/$GS"
attendu non "un rmmod en code" controle_gpu "$r"
r=$(gracine g-zacpm); echo 'zacpm-b1lte dvfs set g3d 572' >> "$r/$GS"
attendu non "une requête à l'APM (zacpm) en code" controle_gpu "$r"
r=$(gracine g-ecrit); sed -i 's|^\tMOT=\$(\$ZG_DEVMEM "\$1" 32)$|\tMOT=$($ZG_DEVMEM "$1" 32 0)|' "$r/$GS"
grep -qxF '	MOT=$($ZG_DEVMEM "$1" 32 0)' "$r/$GS" || { echo "piège g-ecrit sans effet"; exit 1; }
attendu non "lit() qui écrit (devmem à trois arguments)" controle_gpu "$r"
r=$(gracine g-devmem2); echo 'devmem 0x18500030 32 1' >> "$r/$GS"
attendu non "un second devmem, en écriture" controle_gpu "$r"
r=$(gracine g-devmem3); echo '$ZG_DEVMEM "$1" 32' >> "$r/$GS"
attendu non "un second appel de \$ZG_DEVMEM" controle_gpu "$r"
r=$(gracine g-seuil); sed -i 's/chaud=\${2:-65}/chaud=${2:-75}/' "$r/$GS"
attendu non "seuil chaud à 75 au lieu de 65 (décision 15)" controle_gpu "$r"
r=$(gracine g-zgpu); : > "$r/etc/systemd/system/zgpu.service"
attendu non "zgpu.service (beyondx) présent" controle_gpu "$r"
attendu non "racine vide" controle_gpu "$T/rien-g"
echo "== zlowbatt (lot G)"
lracine() {	# lracine NOM [SED] : les deux unités, le script (modifié par SED) et les liens
	local r=$T/$1 u
	mkdir -p "$r/usr/local/bin" "$r/etc/systemd/system/multi-user.target.wants"
	cp "$O/usr/local/bin/zlowbatt" "$r/usr/local/bin/"
	[ -z "${2:-}" ] || sed -i "$2" "$r/usr/local/bin/zlowbatt"
	chmod 755 "$r/usr/local/bin/zlowbatt"
	for u in zlowbatt zlowbatt-boot; do
		cp "$O/etc/systemd/system/$u.service" "$r/etc/systemd/system/"
		ln -s "/etc/systemd/system/$u.service" "$r/etc/systemd/system/multi-user.target.wants/"
	done
	echo "$r"
}
attendu oui "vrais fichiers du dépôt" controle_zlowbatt "$(lracine zl-ok)"
# shellcheck disable=SC2016
attendu non "un i2cget en code" controle_zlowbatt "$(lracine zl-i2c '$a i2cget -y 7 0x36 0x06')"
# shellcheck disable=SC2016
attendu non "un devmem en code" controle_zlowbatt "$(lracine zl-devmem '$a devmem 0x15c40000 32')"
# shellcheck disable=SC2016
attendu non "une écriture dans /sys" controle_zlowbatt "$(lracine zl-sys '$a echo 1 > /sys/class/power_supply/x')"
# shellcheck disable=SC2016
attendu non "un /dev/ autre que /dev/kmsg" controle_zlowbatt "$(lracine zl-dev '$a cat /dev/i2c-7')"
# shellcheck disable=SC2016
attendu oui "i2cget seulement en commentaire" controle_zlowbatt "$(lracine zl-com '$a # i2cget -y 7 0x36 0x06')"
r=$(lracine zl-greetd); sed -i '/^Before=greetd.service$/d' "$r/etc/systemd/system/zlowbatt-boot.service"
attendu non "zlowbatt-boot sans Before=greetd.service" controle_zlowbatt "$r"
r=$(lracine zl-inactif); rm "$r/etc/systemd/system/multi-user.target.wants/zlowbatt.service"
attendu non "zlowbatt.service non activé" controle_zlowbatt "$r"
r=$(lracine zl-boot-inactif); rm "$r/etc/systemd/system/multi-user.target.wants/zlowbatt-boot.service"
attendu non "zlowbatt-boot.service non activé" controle_zlowbatt "$r"
r=$(lracine zl-nonexec); chmod 644 "$r/usr/local/bin/zlowbatt"
attendu non "script non exécutable" controle_zlowbatt "$r"
r=$(lracine zl-exec); sed -i 's|^ExecStart=.*|ExecStart=/usr/local/bin/zlowbatt|' "$r/etc/systemd/system/zlowbatt.service"
attendu non "zlowbatt.service sans « veille »" controle_zlowbatt "$r"
attendu non "racine vide" controle_zlowbatt "$T/rien-zl"

echo "== Bienvenue dans ztmetro-session (lot G, corrigé le 2026-11-24)"
ZS=$SRC/devices/samsung-beyond1lte/overlay/usr/local/bin/ztmetro-session
attendu oui "VRAI ztmetro-session du dépôt (os.ztos.welcome en commentaire l.8)" controle_bienvenue "$ZS"
grep -n welcome "$ZS" | sed 's/^/    /'
# la vraie ligne de lancement de beyondx (b05e159, l.23), insérée avant le
# lancement de ztmetro (avant exec jusqu'au lot 1)
# shellcheck disable=SC2016 # texte littéral du script
sed '\|^/usr/local/bin/ztmetro |i (sleep 5; printf '"'"'launch %s\\n'"'"' /usr/local/lib/ztos/apps/os.ztos.welcome > "$runtime/ztmetro.ctl") \&' "$ZS" > "$T/zs-bienvenue"
cmp -s "$ZS" "$T/zs-bienvenue" && { echo "piège zs-bienvenue sans effet"; exit 1; }
attendu non "copie avec une vraie ligne de lancement de Bienvenue" controle_bienvenue "$T/zs-bienvenue"
attendu non "fichier absent" controle_bienvenue "$T/pas-de-session"

echo "== tuiles de l'accueil (lot G ; depuis le 2026-12-04, notre fichier de la surcouche, point 4)"
git -C "$BX" show b05e159:os/overlay/etc/skel/.config/ztmetro/tiles > "$T/tuiles-orig"
TU=$SRC/devices/samsung-beyond1lte/overlay/etc/skel/.config/ztmetro/tiles
attendu oui "VRAI fichier de tuiles de la surcouche" controle_tuiles "$TU"
attendu non "tuiles d'origine (gnome-terminal, Welcome, Updates)" controle_tuiles "$T/tuiles-orig"
# l'empreinte que layer.sh attend du fichier de beyondx est bien celle de b05e159
e=$(sed -n 's/^echo "\([0-9a-f]\{64\}\)  \$ZT_TILES" |$/\1/p' "$SRC/devices/samsung-beyond1lte/layer.sh")
attendu oui "empreinte des tuiles de beyondx dans layer.sh (${e:0:16}…) = celle de b05e159" \
	test "$e" = "$(sha256sum < "$T/tuiles-orig" | cut -c1-64)"
# notre fichier, sur les lignes que ztMETRO lit : celles de beyondx, Terminal
# lançant foot, sans Welcome ni Updates, plus l'Enregistreur à la fin (0047,
# 2026-12-06), sans ZrnDevTest (0076, 2026-12-12 : ouvert par Paramètres) ;
# rien d'autre de changé
grep -v '^#' "$T/tuiles-orig" | sed -e 's/| gnome-terminal$/| foot/' -e '/@os\.ztos\.\(welcome\|updates\)/d' \
	-e '/| zrndevtest$/d' > "$T/tuiles-attendues"
echo 'medium | accent | Recorder | @ztrecorder | ztrecorder' >> "$T/tuiles-attendues"
grep -v '^#' "$TU" > "$T/tuiles-lues"
attendu oui "notre fichier = celui de beyondx, Terminal → foot, sans Welcome ni Updates ni ZrnDevTest, plus l'Enregistreur" cmp -s "$T/tuiles-attendues" "$T/tuiles-lues"
printf '# retirées : Welcome, Updates ; gnome-terminal remplacé par foot\n' | cat - "$TU" > "$T/tuiles-com"
attendu oui "un commentaire en tête cite welcome, updates, gnome-terminal" controle_tuiles "$T/tuiles-com"
printf 'medium | accent | Welcome | @os.ztos.welcome | /usr/local/lib/ztos/apps/os.ztos.welcome\n' | cat "$TU" - > "$T/tuiles-bienvenue"
attendu non "notre fichier avec la ligne Welcome de beyondx remise" controle_tuiles "$T/tuiles-bienvenue"

echo "== modèle d'os-release (ztOS 0.4 : balises, plus de version en dur)"
OM=$SRC/devices/samsung-beyond1lte/overlay/etc/os-release
attendu oui "VRAI modèle du dépôt" controle_osrelease_modele "$OM"
sed 's/^PRETTY_NAME=.*/PRETTY_NAME="ztOS 0.4 alpha"/' "$OM" > "$T/om-endur"
attendu non "version écrite en dur dans PRETTY_NAME" controle_osrelease_modele "$T/om-endur"
grep -v '^ZTOS_KERNEL=' "$OM" > "$T/om-sansnoyau"
attendu non "sans ZTOS_KERNEL" controle_osrelease_modele "$T/om-sansnoyau"
cat "$OM" "$OM" > "$T/om-double"
attendu non "balises en double" controle_osrelease_modele "$T/om-double"
{ cat "$OM"; echo 'BUILD_ID=ALPHA-1'; } > "$T/om-build"
attendu non "BUILD_ID ajouté" controle_osrelease_modele "$T/om-build"
{ cat "$OM"; echo '# ztOS 0.3 alpha'; } > "$T/om-com"
attendu non "« 0.3 alpha » en commentaire (aucune version écrite en dur, même là)" controle_osrelease_modele "$T/om-com"
ln -s "$OM" "$T/om-lien"
attendu non "lien vers le modèle" controle_osrelease_modele "$T/om-lien"
attendu non "fichier absent" controle_osrelease_modele "$T/pas-d-osrelease"

echo "== anciens noms « b1 » (renommés « b1lte » le 2026-11-24)"
# une racine faite de la VRAIE surcouche du dépôt (comme layer.sh la pose)
an() { local r=$T/an-$1; mkdir -p "$r/usr/bin" "$r/var/lib"; cp -a "$SRC/devices/samsung-beyond1lte/overlay/." "$r/"
	printf '#!/bin/sh\necho zacpm\n' > "$r/usr/bin/zacpm-b1lte"; echo "$r"; }
r=$(an bon)
attendu oui "VRAIE surcouche du dépôt (+ /usr/bin/zacpm-b1lte)" controle_anciens_noms "$r"
mkdir -p "$r/usr/lib/firmware"; : > "$r/etc/bcmdhd_sta.bin_b1"; echo 'nvram.txt_CS01_semco_b1 BCM4375B1 0xB1 df -B1' > "$r/etc/ztos/fw.txt"
attendu oui "micrologiciels « _b1 », BCM4375B1, 0xB1, df -B1 : acceptés" controle_anciens_noms "$r"
r=$(an svc); : > "$r/etc/systemd/system/zwlan-b1.service"
attendu non "unité zwlan-b1.service" controle_anciens_noms "$r"
r=$(an sbin); : > "$r/usr/local/sbin/zwlan-b1"
attendu non "script /usr/local/sbin/zwlan-b1" controle_anciens_noms "$r"
r=$(an zb1); : > "$r/etc/modprobe.d/zb1-premier-demarrage.conf"
attendu non "zb1-premier-demarrage.conf" controle_anciens_noms "$r"
r=$(an drop); : > "$r/etc/systemd/system/zboot-firstboot.service.d/10-b1-sans-resize.conf"
attendu non "10-b1-sans-resize.conf" controle_anciens_noms "$r"
r=$(an bin); : > "$r/usr/bin/zacpm-b1"
attendu non "/usr/bin/zacpm-b1" controle_anciens_noms "$r"
r=$(an var); mkdir -p "$r/var/lib/zwlan-b1"
attendu non "dossier /var/lib/zwlan-b1" controle_anciens_noms "$r"
r=$(an lien); mkdir -p "$r/etc/systemd/system/multi-user.target.wants"; ln -s /etc/systemd/system/zwlan-b1lte.service "$r/etc/systemd/system/multi-user.target.wants/zwlan-b1.service"
attendu non "lien .wants nommé zwlan-b1.service" controle_anciens_noms "$r"
r=$(an contenu); echo 'ExecStart=/usr/local/sbin/zwlan-b1 charger' >> "$r/etc/systemd/system/zwlan-b1lte.service"
attendu non "unité qui lance encore /usr/local/sbin/zwlan-b1" controle_anciens_noms "$r"
r=$(an contenu2); echo '/run/zacpm-b1.lock' > "$r/usr/local/lib/x"
attendu non "contenu : /run/zacpm-b1.lock" controle_anciens_noms "$r"
r=$(an contenu3); printf '#!/bin/sh\nexec zufs-b1 root\n' > "$r/usr/bin/zessai"
attendu non "contenu de /usr/bin/z* : zufs-b1" controle_anciens_noms "$r"
r=$(an conf); echo 'unmanaged via 50-zb1-usb0.conf' > "$r/etc/NetworkManager/conf.d/note"
attendu non "contenu : 50-zb1-usb0.conf" controle_anciens_noms "$r"
r=$(an zgpu); : > "$r/usr/local/sbin/zgpu-b1"
attendu non "script /usr/local/sbin/zgpu-b1 (nom d'étude)" controle_anciens_noms "$r"
r=$(an zgpu2); echo 'ExecStart=/usr/local/sbin/zgpu-b1 veille' >> "$r/etc/systemd/system/zgpu-b1lte.service"
attendu non "unité qui lance /usr/local/sbin/zgpu-b1" controle_anciens_noms "$r"

echo "== son par zson-b1lte seulement (ztOS 0.4, 2026-11-24)"
# sracine NOM : les VRAIES couches overlay et overlay-son, posées et liées
# comme layer.sh (want, unité utilisateur, droits)
sracine() {
	local r=$T/s-$1 d
	d=$r/etc/systemd/system
	mkdir -p "$r/usr/bin" "$r/var/lib"
	cp -a "$SRC/devices/samsung-beyond1lte/overlay/." "$r/"
	cp -a "$SRC/devices/samsung-beyond1lte/overlay-son/." "$r/"
	chmod 755 "$r/usr/local/sbin/zson-b1lte" "$r/usr/local/sbin/zgpu-b1lte" "$r/usr/local/sbin/zwlan-b1lte"
	mkdir -p "$r/etc/ztos"; : > "$r/etc/ztos/gpu.on"	# ztOS 0.4.1 : posé par layer.sh
	mkdir -p "$d/multi-user.target.wants" "$d/graphical.target.wants" "$r/etc/systemd/user/default.target.wants"
	for u in zwlan-b1lte zgpu-b1lte zson-b1lte NetworkManager; do ln -sfT "/etc/systemd/system/$u.service" "$d/multi-user.target.wants/$u.service"; done
	for u in zwlan-b1lte-ok zgpu-b1lte-ok zson-b1lte-ok; do ln -sfT "/etc/systemd/system/$u.service" "$d/graphical.target.wants/$u.service"; done
	ln -sfT /etc/systemd/user/zson-b1lte-session.service "$r/etc/systemd/user/default.target.wants/zson-b1lte-session.service"
	# ztOS 0.4.1 : alsactl neutralisé (layer.sh)
	mkdir -p "$r/etc/udev/rules.d"; ln -sfT /dev/null "$r/etc/udev/rules.d/90-alsa-restore.rules"
	for u in alsa-restore alsa-state alsa-card-wait@; do ln -sfT /dev/null "$d/$u.service"; done
	printf '#!/bin/sh\necho zacpm\n' > "$r/usr/bin/zacpm-b1lte"
	echo "$r"
}
r=$(sracine ok)
attendu oui "vraies couches overlay + overlay-son : controle_son" controle_son "$r"
attendu oui "la même racine : controle_gpu toujours accepté" controle_gpu "$r"
attendu oui "la même racine : controle_anciens_noms toujours accepté" controle_anciens_noms "$r"
r=$(sracine sans-lien); rm "$r/etc/systemd/system/multi-user.target.wants/zson-b1lte.service"
attendu non "zson-b1lte non activé (son activé d'office, décision 3)" controle_son "$r"
r=$(sracine sans-session); rm "$r/etc/systemd/user/default.target.wants/zson-b1lte-session.service"
attendu non "unité de session non activée (décision 2)" controle_son "$r"
r=$(sracine zaudio); : > "$r/etc/systemd/system/zaudio.service"
attendu non "zaudio.service (S10 5G) présent" controle_son "$r"
r=$(sracine bl); echo 'blacklist snd_zrn_abox_b1lte' >> "$r/etc/modprobe.d/zb1lte-premier-demarrage.conf"
attendu non "pilote du son en liste noire (jamais chargé)" controle_son "$r"
attendu non "racine vide" controle_son "$T/rien-s"
# ztOS 0.4.1 : alsactl, greetd jamais retenu, délais, calibrage
attendu oui "layer.sh masque la règle udev et les trois unités d'alsactl (liens vers /dev/null)" bash -c '
	grep -qxF "ln -sfT /dev/null \"\$R/etc/udev/rules.d/90-alsa-restore.rules\"" "$1" &&
	grep -qxF "for u in alsa-restore.service alsa-state.service alsa-card-wait@.service; do" "$1" &&
	grep -qxF "	ln -sfT /dev/null \"\$S/\$u\"" "$1"' _ "$SRC/devices/samsung-beyond1lte/layer.sh"
r=$(sracine a-udev); rm "$r/etc/udev/rules.d/90-alsa-restore.rules"
attendu non "règle udev d'alsactl non masquée (alsactl restore à l'apparition de la carte)" controle_son "$r"
r=$(sracine a-udev2); rm "$r/etc/udev/rules.d/90-alsa-restore.rules"; : > "$r/etc/udev/rules.d/90-alsa-restore.rules"
attendu non "règle udev masquée par un fichier vide au lieu de /dev/null" controle_son "$r"
for u in alsa-restore alsa-state alsa-card-wait@; do
	r=$(sracine "a-$u"); rm "$r/etc/systemd/system/$u.service"
	attendu non "$u.service non masqué" controle_son "$r"
done
r=$(sracine a-autre); ln -sfT /usr/lib/systemd/system/alsa-restore.service "$r/etc/systemd/system/alsa-restore.service"
attendu non "alsa-restore.service lié à l'unité du paquet au lieu de /dev/null" controle_son "$r"
r=$(sracine g-req); mkdir -p "$r/etc/systemd/system/greetd.service.d"; printf '[Unit]\nRequires=zson-b1lte.service\n' > "$r/etc/systemd/system/greetd.service.d/son.conf"
attendu non "greetd Requires=zson-b1lte (dans un .d de /etc)" controle_son "$r"
r=$(sracine g-req2); mkdir -p "$r/usr/lib/systemd/system"; printf '[Unit]\nAfter=x\nBindsTo=zson-b1lte.service\n' > "$r/usr/lib/systemd/system/greetd.service"
attendu non "greetd BindsTo=zson-b1lte (unité de /usr/lib)" controle_son "$r"
r=$(sracine g-req3); printf 'Requisite=zson-b1lte.service\n' >> "$r/etc/systemd/system/zson-b1lte-ok.service"
attendu non "Requisite=zson-b1lte dans une de nos unités" controle_son "$r"
r=$(sracine g-req4); mkdir -p "$r/usr/lib/systemd/system"; printf '[Unit]\n# Requires=zson-b1lte.service\nWants=x\n' > "$r/usr/lib/systemd/system/greetd.service"
attendu oui "un Requires= de zson en commentaire ne compte pas" controle_son "$r"
r=$(sracine t-long); sed -i 's/^TimeoutStartSec=150$/TimeoutStartSec=infinity/' "$r/etc/systemd/system/zson-b1lte.service"
attendu non "zson-b1lte.service sans délai borné (TimeoutStartSec=infinity)" controle_son "$r"
r=$(sracine t-sess); sed -i '/^TimeoutStartSec=60$/d' "$r/etc/systemd/user/zson-b1lte-session.service"
attendu non "unité de session sans TimeoutStartSec" controle_son "$r"
r=$(sracine t-wp); sed -i 's/^After=pipewire.service wireplumber.service$/After=pipewire.service/' "$r/etc/systemd/user/zson-b1lte-session.service"
attendu non "unité de session pas après wireplumber" controle_son "$r"
r=$(sracine c-cap); sed -i 's|if echo "$VOL_SECOURS" > "$PAR/vol_cap"|if true|' "$r/usr/local/sbin/zson-b1lte"
attendu non "plafond de secours jamais écrit dans vol_cap" controle_son "$r"
r=$(sracine c-rcv); sed -i 's|rr=$(calibre rcv dsp_calibrate_rcv)|rr=ok|' "$r/usr/local/sbin/zson-b1lte"
attendu non "écouteur non calibré (dsp_calibrate_rcv retiré)" controle_son "$r"
r=$(sracine c-plage); sed -i 's|^CAL_MIN=50000 CAL_MAX=80000$|CAL_MIN=0 CAL_MAX=999999|' "$r/usr/local/sbin/zson-b1lte"
attendu non "plage de la bobine élargie (0 à 99 ohms)" controle_son "$r"
r=$(sracine c-sess); sed -i 's|^VOL_SESSION=66%$|VOL_SESSION=100%|' "$r/usr/local/sbin/zson-b1lte"
attendu non "volume de session à 100 %" controle_son "$r"
r=$(sracine c-amb); sed -i 's|^CAL_AMB=23$|CAL_AMB=40|' "$r/usr/local/sbin/zson-b1lte"
attendu non "calibrage à 40 °C" controle_son "$r"

echo "== Store : skip.txt sauf ses cinq entrées, ztos-update* retiré (ztOS 0.4, 2026-11-24)"
# le VRAI bloc de build-b1lte-image.sh (de STORE_GARDE= au contrôle SHA-256),
# rejoué sur os/overlay de beyondx b05e159, avec set -euo pipefail
B=$SRC/scripts/build-b1lte-image.sh
sed -n '/^STORE_GARDE=/,/^	sha256sum -c --quiet - || die "fichiers du Store/p' "$B" > "$T/store-bloc.sh"
# shellcheck disable=SC2016 # le texte cherché contient $STORE_GARDE, voulu
grep -q '^STORE_GARDE=' "$T/store-bloc.sh" && grep -qF 'grep -vxF -- "$STORE_GARDE" <<<"$SKIP"' "$T/store-bloc.sh" &&
	grep -q 'sha256sum -c --quiet - || die "fichiers du Store' "$T/store-bloc.sh" || { echo "extraction du bloc du Store ratée"; exit 1; }
# sroot NOM [BX] : l'overlay de beyondx posé, MODIF (commande, facultative)
# appliquée, puis le bloc ; affiche la racine, ou ARRET:racine si le bloc s'arrête
sroot() {
	local r=$T/st-$1 bx=${2:-$BX}
	mkdir -p "$r"
	git -C "$BX" archive b05e159 os/overlay | tar -x -C "$r" --strip-components=2
	[ -z "${MODIF:-}" ] || (cd "$r" && eval "$MODIF")
	# shellcheck disable=SC1091,SC2034 # R et BX sont lus par le bloc sourcé
	if (set -euo pipefail; R=$r; BX=$bx; die() { echo "    arrêt : $*" >&2; exit 1; }; . "$T/store-bloc.sh") >"$r.err" 2>&1; then
		echo "$r"
	else
		sed 's/^/    /' "$r.err" >&2; echo "ARRET:$r"
	fi
}
arret() { [[ $1 == ARRET:* ]]; }
r=$(sroot ok)
attendu non "le bloc passe sur l'overlay de b05e159" arret "$r"
attendu oui "racine ainsi faite : controle_store" controle_store "$r"
for f in usr/local/sbin/ztstore-helper usr/local/libexec/ztstore/ztstore-aur etc/systemd/system/ztstore-install@.service \
		etc/systemd/system/ztstore-admin@.service etc/polkit-1/rules.d/50-ztstore.rules; do
	attendu oui "gardé : /$f" test -f "$r/$f"
done
for f in usr/local/sbin/ztos-update etc/systemd/system/ztos-update-check.timer etc/systemd/system/ztos-update-check.service \
		etc/systemd/system/ztos-update-apply.service etc/polkit-1/rules.d/50-ztos-update.rules \
		usr/local/bin/ztos-android etc/systemd/system/ztos-memory-policy.service usr/local/bin/ztos-soundd; do
	attendu non "toujours retiré : /$f" test -e "$r/$f"
done
attendu oui "zcommons-walls.service (hors skip.txt) toujours là" test -f "$r/etc/systemd/system/zcommons-walls.service"
# une entrée du Store sortie de skip.txt (beyondx aurait changé) : arrêt
fbx=$T/fbx; mkdir -p "$fbx/image/beyondx"
grep -vxF '/etc/polkit-1/rules.d/50-ztstore.rules' "$BX/image/beyondx/skip.txt" > "$fbx/image/beyondx/skip.txt"
attendu oui "50-ztstore.rules absent de skip.txt : arrêt" arret "$(sroot sans-ligne "$fbx")"
# un fichier du Store différent de celui relu : arrêt
attendu oui "ztstore-helper modifié : arrêt (SHA-256)" arret "$(MODIF='echo "# ajout" >> usr/local/sbin/ztstore-helper' sroot helper)"
attendu oui "règle polkit modifiée : arrêt (SHA-256)" arret "$(MODIF='sed -i s/AUTH_SELF/YES/ etc/polkit-1/rules.d/50-ztstore.rules' sroot regle)"
# pièges sur la racine bonne, un par un
piege_st() {	# piege_st NOM COMMANDE : copie de la racine bonne, COMMANDE lancée dedans
	local d=$T/stp-$1; cp -a "$T/st-ok" "$d"; (cd "$d" && eval "$2"); echo "$d"
}
attendu non "ztstore-install@.service absent" controle_store "$(piege_st u1 'rm etc/systemd/system/ztstore-install@.service')"
attendu non "ztstore-admin@.service absent" controle_store "$(piege_st u2 'rm etc/systemd/system/ztstore-admin@.service')"
attendu non "ztstore-helper en lien" controle_store "$(piege_st lien 'mv usr/local/sbin/ztstore-helper usr/local/sbin/h; ln -s h usr/local/sbin/ztstore-helper')"
attendu non "ztstore-helper non exécutable" controle_store "$(piege_st x 'chmod -x usr/local/sbin/ztstore-helper')"
attendu non "ztstore-aur absent" controle_store "$(piege_st aur 'rm -r usr/local/libexec/ztstore')"
# ztOS 0.5 (0045) : les clés de ztstore-helper ; celui de beyondx (titres
# anglais) est refusé, notre copie de la surcouche acceptée
attendu non "ztstore-helper de beyondx (« Installed ») : controle_store_cles" controle_store_cles "$r"
r=$(piege_st cles "cp '$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztstore-helper' usr/local/sbin/ztstore-helper && chmod 755 usr/local/sbin/ztstore-helper")
attendu oui "notre ztstore-helper (clés) : controle_store_cles" controle_store_cles "$r"
attendu oui "notre ztstore-helper : controle_store aussi" controle_store "$r"
attendu non "0.5.2 : sans la garde de lecture seule" controle_store_cles "$(piege_st ro1 "cp '$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztstore-helper' usr/local/sbin/ztstore-helper && chmod 755 usr/local/sbin/ztstore-helper && sed -i '/the system is read-only: nothing can be installed or removed/d' usr/local/sbin/ztstore-helper")"
attendu non "0.5.2 : garde de lecture seule après l'appel à pacman" controle_store_cles "$(piege_st ro2 "cp '$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztstore-helper' usr/local/sbin/ztstore-helper && chmod 755 usr/local/sbin/ztstore-helper && sed -i '/the system is read-only: nothing can be installed or removed/d' usr/local/sbin/ztstore-helper && sed -i 's/^status done\$/	[ -w \"\$(pacman-conf DBPath)\" ] || fail \"the system is read-only: nothing can be installed or removed\"\\nstatus done/' usr/local/sbin/ztstore-helper")"
attendu non "0.5.2 : garde de lecture seule en commentaire" controle_store_cles "$(piege_st ro3 "cp '$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztstore-helper' usr/local/sbin/ztstore-helper && chmod 755 usr/local/sbin/ztstore-helper && sed -i 's/^	\[ -w \"\$(pacman-conf DBPath)\" \]/#&/' usr/local/sbin/ztstore-helper")"
attendu non "une clé redevenue « Removed »" controle_store_cles "$(piege_st cles2 "cp '$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztstore-helper' usr/local/sbin/ztstore-helper && chmod 755 usr/local/sbin/ztstore-helper && sed -i 's/tell store.removed /tell \"Removed\" /' usr/local/sbin/ztstore-helper")"
# ztOS 0.5 (0046) : playerctl, de packages.txt
attendu oui "packages.txt : playerctl, sur une ligne à lui" grep -qx playerctl "$SRC/devices/samsung-beyond1lte/packages.txt"
# ztOS 0.6 : Angelfish et Qt retirés, xdg-utils et sqlite demandés par leur nom,
# par le fragment paquets.d/s02-angelfish.txt (shell 2) : contrôlés sur la
# liste finale (packages.txt puis paquets.d/, scripts/fragments-b1lte.sh)
LP=$(bash -c '. "$1/scripts/fragments-b1lte.sh"; fragments_paquets "$1/devices/samsung-beyond1lte"' _ "$SRC")
attendu non "liste finale des paquets : plus d'angelfish, de pyside6, de qt6-svg ni de qt6-wayland" grep -qxE 'angelfish|pyside6|qt6-svg|qt6-wayland' <<<"$LP"
attendu oui "liste finale des paquets : xdg-utils" grep -qx xdg-utils <<<"$LP"
attendu oui "liste finale des paquets : sqlite" grep -qx sqlite <<<"$LP"
attendu non "build-b1lte-image : plus de contrôle de présence d'Angelfish" grep -qF 'die "Angelfish absent' "$SRC/scripts/build-b1lte-image.sh"
attendu oui "build-b1lte-image : Angelfish et Qt refusés après pacman" grep -qF 'Angelfish et Qt sont retirés depuis la 0.6' "$SRC/scripts/build-b1lte-image.sh"
attendu oui "build-b1lte-image : xdg-open et libsqlite3 relus après pacman" sh -c 'grep -qF "xdg-utils absent ou pas demandé par son nom" "$1" && grep -qF "sqlite absent ou pas demandé par son nom" "$1"' sh "$SRC/scripts/build-b1lte-image.sh"
attendu oui "build-b1lte-image : DNS de secours FDN et LDN relus" grep -qF 'FallbackDNS=80.67.169.12#ns0.fdn.fr 2001:910:800::12#ns0.fdn.fr 80.67.188.188 2001:913::8' "$SRC/scripts/build-b1lte-image.sh"
r=$T/lecture-ok; mkdir -p "$r/usr/bin" "$r/usr/lib"
printf '#!/bin/sh\n' > "$r/usr/bin/playerctl"; chmod 755 "$r/usr/bin/playerctl"; : > "$r/usr/lib/libplayerctl.so.2"
attendu oui "lecture : playerctl et libplayerctl.so.2" controle_lecture "$r"
r=$T/lecture-x; cp -a "$T/lecture-ok" "$r"; chmod 644 "$r/usr/bin/playerctl"
attendu non "lecture : playerctl non exécutable" controle_lecture "$r"
r=$T/lecture-lib; cp -a "$T/lecture-ok" "$r"; rm "$r/usr/lib/libplayerctl.so.2"
attendu non "lecture : sans libplayerctl.so.2" controle_lecture "$r"
attendu non "lecture : racine sans playerctl" controle_lecture "$T/lecture-vide"
attendu non "notre ztstore-helper non exécutable" controle_store_cles "$(piege_st cles3 "cp '$SRC/devices/samsung-beyond1lte/overlay/usr/local/sbin/ztstore-helper' usr/local/sbin/ztstore-helper && chmod 644 usr/local/sbin/ztstore-helper")"
attendu non "service qui lance autre chose" controle_store "$(piege_st exec 'sed -i "s|ztstore-helper install|true install|" etc/systemd/system/ztstore-install@.service')"
attendu non "règle polkit absente" controle_store "$(piege_st r0 'rm etc/polkit-1/rules.d/50-ztstore.rules')"
attendu non "règle : installation sans mot de passe (YES)" controle_store "$(piege_st r1 'sed -i "0,/return polkit.Result.AUTH_SELF/s//return polkit.Result.YES/" etc/polkit-1/rules.d/50-ztstore.rules')"
attendu non "règle : YES ajouté ailleurs" controle_store "$(piege_st r2 'echo "polkit.addRule(function(a, s) { return polkit.Result.YES; });" >> etc/polkit-1/rules.d/50-ztstore.rules')"
attendu oui "règle : YES seulement en commentaire, accepté" controle_store "$(piege_st r3 'echo "// polkit.Result.YES jamais" >> etc/polkit-1/rules.d/50-ztstore.rules')"
attendu non "ztos-update présent" controle_store "$(piege_st up1 ': > usr/local/sbin/ztos-update')"
attendu non "ztos-update-check.timer présent" controle_store "$(piege_st up2 ': > etc/systemd/system/ztos-update-check.timer')"
attendu non "50-ztos-update.rules présent" controle_store "$(piege_st up3 ': > etc/polkit-1/rules.d/50-ztos-update.rules')"
attendu non "lien d'activation timers.target.wants/ztos-update-check.timer" \
	controle_store "$(piege_st up4 'mkdir -p etc/systemd/system/timers.target.wants; ln -s /usr/lib/systemd/system/ztos-update-check.timer etc/systemd/system/timers.target.wants/ztos-update-check.timer')"
attendu non "ztos-update-check.service sous /usr/lib/systemd" \
	controle_store "$(piege_st up5 'mkdir -p usr/lib/systemd/system; : > usr/lib/systemd/system/ztos-update-check.service')"
attendu non "racine vide" controle_store "$T/rien-st"
echo "== gardes du GPU, du Wi-Fi et du son : garde commune, avertissement, reprise par polkit (ztOS 0.5, 2026-12-06)"
DS=$SRC/devices/samsung-beyond1lte
kracine() {	# kracine NOM [COMMANDE] : fausse racine avec les VRAIS fichiers, liée comme layer.sh ; COMMANDE lancée dedans
	local r=$T/k-$1 d
	d=$r/etc/systemd/system
	mkdir -p "$d/graphical.target.wants" "$r/usr/local/sbin" "$r/usr/local/lib/ztos" "$r/etc/polkit-1/rules.d"
	cp "$DS/overlay/usr/local/lib/ztos/zgarde-b1lte" "$r/usr/local/lib/ztos/"
	cp "$DS/overlay/usr/local/sbin/zgardes-b1lte" "$DS/overlay/usr/local/sbin/zgpu-b1lte" "$DS/overlay/usr/local/sbin/zwlan-b1lte" \
		"$DS/overlay-son/usr/local/sbin/zson-b1lte" "$r/usr/local/sbin/"
	chmod 755 "$r/usr/local/sbin"/*
	cp "$DS/overlay/etc/systemd/system/zgardes-avertir-b1lte.service" "$DS/overlay/etc/systemd/system/zgardes-reprise-b1lte.service" "$d/"
	cp "$DS/polkit/50-zgardes-b1lte.rules" "$r/etc/polkit-1/rules.d/"
	ln -s /etc/systemd/system/zgardes-avertir-b1lte.service "$d/graphical.target.wants/"
	[ -z "${2:-}" ] || (cd "$r" && eval "$2")
	echo "$r"
}
KR=etc/polkit-1/rules.d/50-zgardes-b1lte.rules
KL=usr/local/lib/ztos/zgarde-b1lte
attendu oui "vrais fichiers du dépôt : garde commune, zgardes-b1lte, unités, règle polkit" controle_gardes "$(kracine ok)"
attendu non "seuil de capacité monté à 50 %" controle_gardes "$(kracine cap "sed -i 's/ZGARDE_CAP:-10}/ZGARDE_CAP:-50}/' $KL")"
attendu non "« bloque » dès le 1er échec" controle_gardes "$(kracine un "sed -i 's/if \[ \"\$n\" -ge 2 \]; then/if [ \"\$n\" -ge 1 ]; then/' $KL")"
attendu non "un devmem dans la garde commune" controle_gardes "$(kracine dm "echo 'devmem 0x10000000 32' >> $KL")"
attendu oui "devmem seulement en commentaire" controle_gardes "$(kracine dmc "echo '# devmem jamais' >> $KL")"
attendu non "garde commune absente" controle_gardes "$(kracine sans "rm $KL")"
attendu non "zwlan-b1lte ne la charge plus" controle_gardes "$(kracine zw "sed -i '/^\. \"\$ZW_LIB\"/d' usr/local/sbin/zwlan-b1lte")"
attendu non "zgardes-b1lte non exécutable" controle_gardes "$(kracine x "chmod 644 usr/local/sbin/zgardes-b1lte")"
attendu non "reprise qui retire aussi en-cours" controle_gardes "$(kracine ec "sed -i 's/for f in bloque echecs; do/for f in bloque echecs en-cours; do/' usr/local/sbin/zgardes-b1lte")"
attendu non "reprise qui lance systemctl" controle_gardes "$(kracine sc "echo 'systemctl reboot' >> usr/local/sbin/zgardes-b1lte")"
attendu non "avertissement non activé" controle_gardes "$(kracine av "rm etc/systemd/system/graphical.target.wants/zgardes-avertir-b1lte.service")"
attendu non "avertissement avant greetd" controle_gardes "$(kracine gr "sed -i 's/^After=greetd.service /After=/' etc/systemd/system/zgardes-avertir-b1lte.service")"
attendu non "reprise activée au démarrage" controle_gardes "$(kracine rp "mkdir -p etc/systemd/system/multi-user.target.wants; ln -s /etc/systemd/system/zgardes-reprise-b1lte.service etc/systemd/system/multi-user.target.wants/")"
attendu non "reprise avec un [Install]" controle_gardes "$(kracine in "printf '[Install]\nWantedBy=multi-user.target\n' >> etc/systemd/system/zgardes-reprise-b1lte.service")"
attendu non "règle polkit absente" controle_gardes "$(kracine r0 "rm $KR")"
attendu non "règle polkit en lien" controle_gardes "$(kracine r1 "mv $KR x.rules; ln -s /x.rules $KR")"
attendu non "règle : tout verbe (stop, restart…)" controle_gardes "$(kracine r2 "sed -i '/lookup(\"verb\")/d' $KR")"
attendu non "règle : toute unité" controle_gardes "$(kracine r3 "sed -i 's/action.lookup(\"unit\") == \"zgardes-reprise-b1lte.service\"/true/' $KR")"
attendu non "règle : session non active" controle_gardes "$(kracine r4 "sed -i 's/ && subject.active//' $KR")"
attendu non "règle : un 2e YES ajouté" controle_gardes "$(kracine r5 "echo 'polkit.addRule(function(a, s) { return polkit.Result.YES; });' >> $KR")"
attendu oui "règle : YES seulement en commentaire, accepté" controle_gardes "$(kracine r6 "echo '// polkit.Result.YES jamais' >> $KR")"
attendu oui "layer.sh : la règle posée seule (install -m644, jamais par la surcouche), zgardes-b1lte en 0755, avertissement lié" bash -c '
	grep -qxF "install -m644 \"\$DEVSRC/polkit/50-zgardes-b1lte.rules\" \"\$R/etc/polkit-1/rules.d/50-zgardes-b1lte.rules\"" "$1" &&
	grep -qxF "pas_lien \"\$R/etc/polkit-1/rules.d/50-zgardes-b1lte.rules\"" "$1" && grep -qxF "chmod 755 \"\$R/usr/local/sbin/zgardes-b1lte\"" "$1" &&
	grep -qx "want graphical.target .*zgardes-avertir-b1lte.*" "$1" && grep -qx "controle_gardes \"\$R\" || die .*" "$1" &&
	[ ! -e "$2/overlay/etc/polkit-1" ]' _ "$L" "$DS"
attendu non "racine vide" controle_gardes "$T/rien-k"
echo "== tactile au repos écran éteint : ztactile-b1lte, son unité, sa règle polkit (ztOS 0.5.1, T1, 2026-12-06)"
tracine() {	# tracine NOM [COMMANDE] : fausse racine avec les VRAIS fichiers, posés comme layer.sh ; COMMANDE lancée dedans
	local r=$T/t-$1 d
	d=$r/etc/systemd/system
	mkdir -p "$d" "$r/usr/local/sbin" "$r/etc/polkit-1/rules.d"
	cp "$DS/overlay/usr/local/sbin/ztactile-b1lte" "$r/usr/local/sbin/"
	chmod 755 "$r/usr/local/sbin/ztactile-b1lte"
	cp "$DS/overlay/etc/systemd/system/ztactile-b1lte@.service" "$d/"
	cp "$DS/polkit/50-ztactile-b1lte.rules" "$r/etc/polkit-1/rules.d/"
	[ -z "${2:-}" ] || (cd "$r" && eval "$2")
	echo "$r"
}
TR=etc/polkit-1/rules.d/50-ztactile-b1lte.rules
TS=usr/local/sbin/ztactile-b1lte
TU=etc/systemd/system/ztactile-b1lte@.service
attendu oui "vrais fichiers du dépôt : ztactile-b1lte, unité, règle polkit" controle_tactile "$(tracine ok)"
attendu non "ztactile-b1lte non exécutable" controle_tactile "$(tracine x "chmod 644 $TS")"
attendu non "ztactile-b1lte absent" controle_tactile "$(tracine sans "rm $TS")"
attendu non "simulation retirée (toujours réel)" controle_tactile "$(tracine sim "sed -i 's/^MODE=simulation\$/MODE=reel/; s/if \[ \"\$MODE\" != reel \]; then/if false; then/' $TS")"
attendu non "une écriture ailleurs (/sys/power/state)" controle_tactile "$(tracine w "echo 'echo mem > /sys/power/state' >> $TS")"
attendu non "une écriture par tee" controle_tactile "$(tracine tee "echo 'echo 1 | tee /sys/x' >> $TS")"
attendu non "un appel à zacpm-b1lte" controle_tactile "$(tracine za "echo 'zacpm-b1lte touch off' >> $TS")"
attendu non "un unbind du pilote" controle_tactile "$(tracine ub "echo 'echo 1-0048 > \"\$F\"; : unbind' >> $TS")"
attendu non "une autre entrée que 1-0048" controle_tactile "$(tracine dev "sed -i 's/^DEV=1-0048\$/DEV=0-0049/' $TS")"
attendu oui "zacpm seulement en commentaire" controle_tactile "$(tracine zc "echo '# jamais zacpm-b1lte' >> $TS")"
attendu non "unité avec un [Install]" controle_tactile "$(tracine in "printf '[Install]\nWantedBy=multi-user.target\n' >> $TU")"
attendu non "unité liée au démarrage" controle_tactile "$(tracine lie "mkdir -p etc/systemd/system/multi-user.target.wants; ln -s /etc/systemd/system/ztactile-b1lte@.service etc/systemd/system/multi-user.target.wants/ztactile-b1lte@off.service")"
attendu non "unité qui lance autre chose" controle_tactile "$(tracine ex "sed -i 's|^ExecStart=.*|ExecStart=/bin/sh -c %i|' $TU")"
attendu non "tactile.on dans l'image" controle_tactile "$(tracine on "mkdir -p etc/ztos; : > etc/ztos/tactile.on")"
attendu non "règle polkit absente" controle_tactile "$(tracine r0 "rm $TR")"
attendu non "règle polkit en lien" controle_tactile "$(tracine r1 "mv $TR x.rules; ln -s /x.rules $TR")"
attendu non "règle : tout verbe (stop, restart…)" controle_tactile "$(tracine r2 "sed -i '/lookup(\"verb\")/d' $TR")"
attendu non "règle : une autre instance (@essai)" controle_tactile "$(tracine r3 "sed -i 's/ztactile-b1lte@off.service/ztactile-b1lte@essai.service/' $TR")"
attendu non "règle : toute unité" controle_tactile "$(tracine r4 "sed -i 's/action.lookup(\"unit\") == \"ztactile-b1lte@on.service\" ||/true ||/' $TR")"
attendu non "règle : session non active" controle_tactile "$(tracine r5 "sed -i 's/ && subject.active//' $TR")"
attendu non "règle : un 2e YES ajouté" controle_tactile "$(tracine r6 "echo 'polkit.addRule(function(a, s) { return polkit.Result.YES; });' >> $TR")"
attendu oui "règle : YES seulement en commentaire, accepté" controle_tactile "$(tracine r7 "echo '// polkit.Result.YES jamais' >> $TR")"
attendu oui "layer.sh : la règle posée seule (install -m644), ztactile-b1lte en 0755, contrôle appelé" bash -c '
	grep -qxF "install -m644 \"\$DEVSRC/polkit/50-ztactile-b1lte.rules\" \"\$R/etc/polkit-1/rules.d/50-ztactile-b1lte.rules\"" "$1" &&
	grep -qxF "pas_lien \"\$R/etc/polkit-1/rules.d/50-ztactile-b1lte.rules\"" "$1" && grep -qxF "chmod 755 \"\$R/usr/local/sbin/ztactile-b1lte\"" "$1" &&
	grep -qx "controle_tactile \"\$R\" || die .*" "$1" && ! grep -q "want .*ztactile" "$1"' _ "$L"
attendu non "racine vide" controle_tactile "$T/rien-t"
echo "== console série éteinte par défaut : témoin des données, ztos-console-serie, sa règle polkit (0.5.2, 0114, 2026-12-12)"
ccracine() {	# ccracine NOM [COMMANDE] : fausse racine avec les VRAIS fichiers, posés comme layer.sh et build-b1lte-image.sh ; COMMANDE lancée dedans
	local r=$T/cc-$1 d
	d=$r/etc/systemd/system
	mkdir -p "$d/getty.target.wants" "$r/usr/local/sbin" "$r/etc/polkit-1/rules.d" \
		"$r/usr/lib/systemd/system/serial-getty@ttyGS0.service.d" "$r/var/lib"
	ln -s /usr/lib/systemd/system/serial-getty@.service "$d/getty.target.wants/serial-getty@ttyGS0.service"
	cp "$DS/overlay/usr/lib/systemd/system/serial-getty@ttyGS0.service.d/ztos-temoin.conf" \
		"$r/usr/lib/systemd/system/serial-getty@ttyGS0.service.d/"
	cp "$DS/overlay/usr/local/sbin/zboot-usb-gadget" "$DS/overlay/usr/local/sbin/ztos-console-serie" "$r/usr/local/sbin/"
	chmod 755 "$r/usr/local/sbin/ztos-console-serie"
	cp "$DS/overlay/etc/systemd/system/ztos-console-serie@.service" "$d/"
	cp "$DS/polkit/50-ztos-console-serie.rules" "$r/etc/polkit-1/rules.d/"
	[ -z "${2:-}" ] || (cd "$r" && eval "$2")
	echo "$r"
}
CR=etc/polkit-1/rules.d/50-ztos-console-serie.rules
CS=usr/local/sbin/ztos-console-serie
CU=etc/systemd/system/ztos-console-serie@.service
CD=usr/lib/systemd/system/serial-getty@ttyGS0.service.d
attendu oui "vrais fichiers du dépôt : surcharge, script, unité, règle polkit, gadget" controle_console_serie "$(ccracine ok)"
attendu non "témoin dans /var de l'image (copié dans les données au premier démarrage : allumée d'office)" \
	controle_console_serie "$(ccracine t1 'mkdir -p var/lib/ztos; : > var/lib/ztos/console-serie.on')"
attendu non "témoin dans /etc de l'image" controle_console_serie "$(ccracine t2 'mkdir -p etc/ztos; : > etc/ztos/console-serie.on')"
attendu non "getty de ttyGS0 non lié" controle_console_serie "$(ccracine g1 'rm etc/systemd/system/getty.target.wants/serial-getty@ttyGS0.service')"
attendu non "surcharge absente (console allumée d'office)" controle_console_serie "$(ccracine d1 "rm $CD/ztos-temoin.conf")"
attendu non "surcharge en lien" controle_console_serie "$(ccracine d2 "mv $CD/ztos-temoin.conf x.conf; ln -s /x.conf $CD/ztos-temoin.conf")"
attendu non "surcharge : condition retirée" controle_console_serie "$(ccracine d3 "sed -i '/^ConditionPathExists=/d' $CD/ztos-temoin.conf")"
attendu non "surcharge : témoin dans l'image (/etc)" controle_console_serie "$(ccracine d4 "sed -i 's|^ConditionPathExists=.*|ConditionPathExists=/etc/ztos/console.on|' $CD/ztos-temoin.conf")"
attendu non "surcharge : condition niée (allumée sans témoin)" controle_console_serie "$(ccracine d5 "sed -i 's|^ConditionPathExists=|ConditionPathExists=!|' $CD/ztos-temoin.conf")"
attendu non "surcharge : une ligne de plus (ExecStart)" controle_console_serie "$(ccracine d6 "printf '[Service]\nExecStart=\n' >> $CD/ztos-temoin.conf")"
attendu non "une seconde surcharge de serial-getty@ttyGS0 sous /usr/lib" controle_console_serie "$(ccracine d7 "printf '[Unit]\n' > $CD/zz.conf")"
attendu non "une surcharge de serial-getty@.service sous /usr/lib" \
	controle_console_serie "$(ccracine d8 "mkdir -p usr/lib/systemd/system/serial-getty@.service.d; printf '[Unit]\n' > usr/lib/systemd/system/serial-getty@.service.d/x.conf")"
attendu non "une surcharge de serial-getty@ttyGS0 sous /etc" \
	controle_console_serie "$(ccracine d9 "mkdir -p etc/systemd/system/serial-getty@ttyGS0.service.d; printf '[Unit]\n' > etc/systemd/system/serial-getty@ttyGS0.service.d/x.conf")"
attendu oui "surcharge : commentaire ajouté, accepté" controle_console_serie "$(ccracine d10 "echo '# note' >> $CD/ztos-temoin.conf")"
attendu non "gadget sans port série (acm.GS0 non lié)" \
	controle_console_serie "$(ccracine u1 "sed -i '/^ln -s \"\$g\/functions\/acm.GS0\"/d' usr/local/sbin/zboot-usb-gadget")"
attendu non "ztos-console-serie absent" controle_console_serie "$(ccracine s1 "rm $CS")"
attendu non "ztos-console-serie non exécutable" controle_console_serie "$(ccracine s2 "chmod 644 $CS")"
attendu non "ztos-console-serie : sudo" controle_console_serie "$(ccracine s3 "echo 'sudo true' >> $CS")"
attendu non "ztos-console-serie : une autre unité (systemctl de plus)" controle_console_serie "$(ccracine s4 "echo 'systemctl start sshd.service' >> $CS")"
attendu non "ztos-console-serie : le gadget touché (UDC)" controle_console_serie "$(ccracine s5 "echo 'echo \"\" > \"\$g/UDC\"' >> $CS")"
attendu non "ztos-console-serie : une écriture ailleurs (/etc)" controle_console_serie "$(ccracine s6 "echo ': > /etc/ztos/console.on' >> $CS")"
attendu non "ztos-console-serie : une écriture par tee" controle_console_serie "$(ccracine s7 "echo 'echo 1 | tee /x' >> $CS")"
attendu non "ztos-console-serie : témoin déplacé dans /etc" controle_console_serie "$(ccracine s8 "sed -i 's|^DIR=.*|DIR=\${ZCONSOLE_DIR:-/etc/ztos}|' $CS")"
attendu non "ztos-console-serie : sans raccrochage" controle_console_serie "$(ccracine s9 "sed -i '/^pkill -HUP -t ttyGS0\$/d' $CS")"
attendu oui "ztos-console-serie : sudo seulement en commentaire, accepté" controle_console_serie "$(ccracine s10 "echo '# jamais sudo' >> $CS")"
attendu non "unité avec un [Install]" controle_console_serie "$(ccracine n1 "printf '[Install]\nWantedBy=multi-user.target\n' >> $CU")"
attendu non "unité liée au démarrage" controle_console_serie "$(ccracine n2 "mkdir -p etc/systemd/system/multi-user.target.wants; ln -s /etc/systemd/system/ztos-console-serie@.service etc/systemd/system/multi-user.target.wants/ztos-console-serie@on.service")"
attendu non "unité qui lance autre chose" controle_console_serie "$(ccracine n3 "sed -i 's|^ExecStart=.*|ExecStart=/bin/sh -c %i|' $CU")"
attendu non "unité sans StateDirectory=ztos" controle_console_serie "$(ccracine n4 "sed -i '/^StateDirectory=ztos\$/d' $CU")"
attendu non "règle polkit absente" controle_console_serie "$(ccracine r0 "rm $CR")"
attendu non "règle polkit en lien" controle_console_serie "$(ccracine r1 "mv $CR x.rules; ln -s /x.rules $CR")"
attendu non "règle : tout verbe (stop, restart…)" controle_console_serie "$(ccracine r2 "sed -i '/lookup(\"verb\")/d' $CR")"
attendu non "règle : une autre instance (@essai)" controle_console_serie "$(ccracine r3 "sed -i 's/ztos-console-serie@off.service/ztos-console-serie@essai.service/' $CR")"
attendu non "règle : toute unité" controle_console_serie "$(ccracine r4 "sed -i 's/action.lookup(\"unit\") == \"ztos-console-serie@on.service\" ||/true ||/' $CR")"
attendu non "règle : session non active" controle_console_serie "$(ccracine r5 "sed -i 's/ && subject.active//' $CR")"
attendu non "règle : un 2e YES ajouté" controle_console_serie "$(ccracine r6 "echo 'polkit.addRule(function(a, s) { return polkit.Result.YES; });' >> $CR")"
attendu oui "règle : YES seulement en commentaire, accepté" controle_console_serie "$(ccracine r7 "echo '// polkit.Result.YES jamais' >> $CR")"
attendu oui "layer.sh : règle posée seule (install -m644), script en 0755 ; build-b1lte-image.sh appelle le contrôle sur l'image finie" bash -c '
	grep -qxF "install -m644 \"\$DEVSRC/polkit/50-ztos-console-serie.rules\" \"\$R/etc/polkit-1/rules.d/50-ztos-console-serie.rules\"" "$1" &&
	grep -qxF "pas_lien \"\$R/etc/polkit-1/rules.d/50-ztos-console-serie.rules\"" "$1" && grep -qxF "chmod 755 \"\$R/usr/local/sbin/ztos-console-serie\"" "$1" &&
	! grep -q "want .*ztos-console-serie" "$1" && grep -qx "controle_console_serie \"\$R\" ||" "$2"' _ "$L" "$B"
attendu non "racine vide" controle_console_serie "$T/rien-cc"
# avec les couches de ztOS (overlay et overlay-son) : les autres contrôles
# acceptent toujours la racine du Store
r=$(sracine store); cp -a "$T/st-ok/." "$r/"
attendu oui "couches + Store : controle_store" controle_store "$r"
attendu oui "couches + Store : controle_son toujours accepté" controle_son "$r"
attendu oui "couches + Store : controle_anciens_noms toujours accepté" controle_anciens_noms "$r"

echo "== compte metro, sudo et accès (ztOS 0.4, 2026-11-24)"
# Une racine « finie » pour controle_compte et controle_acces, sans root :
# - comptes : passwd, group, shadow, gshadow de l'archive d'Arch Linux ARM,
#   modifiés par les commandes TELLES QUELLES de build-b1lte-image.sh
#   (renommage, mot de passe, root), « ch CMD » rejoué en « CMD -P racine »
#   sous unshare -r ;
# - sudo et greetd : les surcouches de beyondx b05e159, le VRAI bloc de
#   layer.sh qui retire 99-ztos-alarm et zrn-pushd, puis les gabarits rendus
#   comme ztos-user-dropins (même sed) ;
# - marqueur et user.conf : les VRAIS blocs de build-b1lte-image.sh ;
# - systemd : celui de la racine construite (ROOTFS : sshd désactivé, ttyGS0).
TAR=${TAR:-$HOME/src/b1-image/ArchLinuxARM-aarch64-latest.tar.gz}
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
[ -r "$TAR" ] && [ -d "$ROOTFS/usr/lib/systemd/system" ] || { echo "archive ou racine construite absente ($TAR, $ROOTFS)"; exit 1; }
grep -E "^(ch usermod -l |ch groupmod -n |ch usermod -aG |ch passwd -l root|printf 'metro:beyond1lte)" "$B" > "$T/cpt-cmd.sh"
[ "$(wc -l < "$T/cpt-cmd.sh")" = 5 ] || { echo "extraction des commandes du compte ratée"; exit 1; }
sed -i 's/\bch \([a-z]*\)/\1 -P "$C"/' "$T/cpt-cmd.sh"
sed -n '/^install -Dm644 \/dev\/stdin "\$R\$home\/.config\/ztos\/mot-de-passe-a-changer"/,/^MARQUE$/p' "$B" > "$T/cpt-marque.sh"
sed -n '/^install -Dm644 \/dev\/stdin "\$R\/etc\/ztos\/user.conf"/,/^USERCONF$/p' "$B" > "$T/cpt-userconf.sh"
sed -n '/^# Compte (ztOS 0.4, 2026-11-24/,/ztos-waydroid-recover dans l.image"$/p' "$L" > "$T/cpt-layer.sh"
# 0.5 (sons-05) : les dossiers de l'utilisateur, le VRAI bloc de layer.sh
# (dans skel) puis la VRAIE copie de skel de build-b1lte-image.sh
sed -n '/^# >>> dossiers-utilisateur$/,/^# <<< dossiers-utilisateur$/p' "$L" > "$T/cpt-dossiers.sh"
grep -xF 'cp -a --no-preserve=ownership "$R/etc/skel/." "$R$home/"' "$B" > "$T/cpt-skel.sh"
grep -q 'install -d -m755 "$R/etc/skel/$d"' "$T/cpt-dossiers.sh" && [ "$(wc -l < "$T/cpt-skel.sh")" = 1 ] ||
	{ echo "extraction des dossiers de l'utilisateur ratée"; exit 1; }
grep -q '^MARQUE$' "$T/cpt-marque.sh" && grep -q '^ZTOS_USER=metro$' "$T/cpt-userconf.sh" &&
	grep -qF 'rm -f -- "$f"' "$T/cpt-layer.sh" || { echo "extraction des blocs du compte ratée"; exit 1; }
sed 's/^/    /' "$T/cpt-cmd.sh"
grep -x 'ln -sfT /usr/lib/systemd/system/serial-getty@.service "$S/getty.target.wants/serial-getty@ttyGS0.service"' "$B" > "$T/cpt-getty.sh" ||
	{ echo "ligne de la console série introuvable dans $B"; exit 1; }
# cracine NOM : la racine finie ; MODIF (commande, facultative) lancée dans la
# racine juste avant le bloc de layer.sh ; affiche la racine, ou ARRET:racine
cracine() {
	local C=$T/cpt-$1
	mkdir -p "$C/home/alarm" "$C/usr/lib/systemd" "$C/etc/systemd"
	tar -xzf "$TAR" -C "$C" ./etc/passwd ./etc/group ./etc/shadow ./etc/gshadow 2>/dev/null
	tar -xzf "$TAR" -C "$C" ./etc/sudoers 2>/dev/null || true
	git -C "$BX" archive b05e159 os/overlay rootfs/overlay | tar -x -C "$C" --strip-components=2
	[ -z "${MODIF:-}" ] || (cd "$C" && eval "$MODIF")
	# shellcheck disable=SC2034 # R est lu par le bloc sourcé
	if ! (set -euo pipefail; R=$C; dans_R() { :; }; die() { echo "    arrêt : $*" >&2; exit 1; }; . "$T/cpt-layer.sh"); then
		echo "ARRET:$C"; return 0
	fi
	if ! (set -euo pipefail; R=$C; dans_R() { :; }; die() { echo "    arrêt : $*" >&2; exit 1; }; . "$T/cpt-dossiers.sh"); then
		echo "ARRET:$C"; return 0
	fi
	unshare -r bash -c 'set -euo pipefail; C=$1; die() { exit 1; }; . "$2" >/dev/null' _ "$C" "$T/cpt-cmd.sh"
	# shellcheck disable=SC2034 # lus par les blocs sourcés
	(set -euo pipefail; R=$C; home=/home/metro; uid=1000; gid=1000; dans_R() { :; }; . "$T/cpt-skel.sh"; . "$T/cpt-marque.sh"; . "$T/cpt-userconf.sh")
	(cd "$C/usr/lib/ztos/user-templates" && find . -type f) | while read -r t; do
		mkdir -p "$(dirname "$C/${t#./}")"
		sed -e "s|@USER@|metro|g" -e "s|@UID@|1000|g" -e "s|@GID@|1000|g" -e "s|@HOME@|/home/metro|g" \
			"$C/usr/lib/ztos/user-templates/${t#./}" > "$C/${t#./}"
	done
	# systemd : les unités d'origine de la racine construite (usr/lib, sans nos
	# noms) ; PAS son /etc/systemd/system (ancienne racine : noms « b1 »
	# d'avant le 2026-11-24) ; la console série par la ligne du script
	cp -a "$ROOTFS/usr/lib/systemd/system" "$C/usr/lib/systemd/"
	(set -euo pipefail; S=$C/etc/systemd/system; mkdir -p "$S/getty.target.wants"; eval "$(cat "$T/cpt-getty.sh")")
	echo "$C"
}
r=$(cracine ok)
attendu non "la racine finie se construit" arret "$r"
attendu oui "racine finie : controle_compte" controle_compte "$r"
attendu oui "racine finie : controle_acces" controle_acces "$r"
grep -E '^(root|metro):' "$r/etc/shadow" | cut -d: -f1,3-9 | sed 's/^/    shadow /'
grep -E 'metro' "$r/etc/passwd" "$r/etc/group" | sed "s|^$r/|    |"
attendu oui "metro : UID 1000, /home/metro" grep -qx 'metro:x:1000:1000::/home/metro:/bin/bash' "$r/etc/passwd"
attendu oui "/home/alarm déplacé dans /home/metro" bash -c '[ -d "$1/home/metro" ] && [ ! -e "$1/home/alarm" ]' _ "$r"
attendu oui "mot de passe de metro : beyond1lte" \
	bash -c 'h=$(grep "^metro:" "$1/etc/shadow" | cut -d: -f2); [ "$(perl -e "print crypt(\$ARGV[0], \$ARGV[1])" beyond1lte "$h")" = "$h" ]' _ "$r"
attendu non "mot de passe de metro : pas alarm" \
	bash -c 'h=$(grep "^metro:" "$1/etc/shadow" | cut -d: -f2); [ "$(perl -e "print crypt(\$ARGV[0], \$ARGV[1])" alarm "$h")" = "$h" ]' _ "$r"
attendu oui "99-ztos-shell gardé, 99-ztos-alarm et zrn-pushd retirés" \
	bash -c '[ -f "$1/etc/sudoers.d/99-ztos-shell" ] && [ ! -e "$1/etc/sudoers.d/99-ztos-alarm" ] && [ ! -e "$1/etc/sudoers.d/zrn-pushd" ]' _ "$r"
sed 's/^/    99-ztos-shell : /' "$r/etc/sudoers.d/99-ztos-shell"
# 2026-12-04 (marche R6, correctif ztMETRO 0024) : ztMETRO redémarre par
# logind ; plus de redémarrage sans mot de passe dans 99-ztos-shell
attendu non "99-ztos-shell : plus de redémarrage sans mot de passe (0024)" grep -q 'reboot' "$r/etc/sudoers.d/99-ztos-shell"
attendu oui "le bloc de layer.sh s'arrête sur un gabarit 99-ztos-shell inconnu" \
	arret "$(MODIF='echo "@USER@ ALL=(root) NOPASSWD: ALL" > usr/lib/ztos/user-templates/etc/sudoers.d/99-ztos-shell' cracine shell-inconnu)"
attendu oui "le bloc de layer.sh s'arrête si ztos-waydroid-recover est là" \
	arret "$(MODIF='mkdir -p usr/local/libexec; : > usr/local/libexec/ztos-waydroid-recover' cracine waydroid)"
attendu oui "le bloc de layer.sh s'arrête sans le gabarit 99-ztos-shell" \
	arret "$(MODIF='rm usr/lib/ztos/user-templates/etc/sudoers.d/99-ztos-shell' cracine sans-shell)"
piege_c() {	# piege_c NOM COMMANDE : copie de la racine finie, COMMANDE lancée dedans
	local d=$T/cptp-$1; cp -a "$T/cpt-ok" "$d"; (cd "$d" && eval "$2"); echo "$d"
}
attendu non "99-ztos-alarm remis" controle_compte "$(piege_c s1 "git -C '$BX' show b05e159:rootfs/overlay/etc/sudoers.d/99-ztos-alarm > etc/sudoers.d/99-ztos-alarm")"
attendu non "zrn-pushd dans sudoers.d" controle_compte "$(piege_c s2 'sed s/@USER@/metro/ "'"$BX"'/rootfs/overlay/usr/lib/ztos/user-templates/etc/sudoers.d/zrn-pushd" > etc/sudoers.d/zrn-pushd')"
attendu non "gabarit zrn-pushd remis" controle_compte "$(piege_c s3 ': > usr/lib/ztos/user-templates/etc/sudoers.d/zrn-pushd')"
attendu non "autre règle NOPASSWD" controle_compte "$(piege_c s4 'echo "metro ALL=(ALL) NOPASSWD: ALL" > etc/sudoers.d/50-essai')"
attendu non "NOPASSWD actif dans /etc/sudoers" controle_compte "$(piege_c s5 'echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" >> etc/sudoers')"
attendu oui "NOPASSWD seulement en commentaire dans /etc/sudoers" controle_compte "$(piege_c s6 'echo "# %wheel ALL=(ALL:ALL) NOPASSWD: ALL" >> etc/sudoers')"
attendu non "99-ztos-shell élargi (touch)" controle_compte "$(piege_c s7 'sed -i "s|NOPASSWD: |NOPASSWD: /usr/bin/touch, |" etc/sudoers.d/99-ztos-shell')"
attendu non "99-ztos-shell : redémarrage sans mot de passe remis (0024)" \
	controle_compte "$(piege_c s9 'sed -i "s|NOPASSWD: |NOPASSWD: /usr/bin/systemctl reboot --reboot-argument=recovery, |" etc/sudoers.d/99-ztos-shell')"
attendu non "99-ztos-shell absent" controle_compte "$(piege_c s8 'rm etc/sudoers.d/99-ztos-shell')"
attendu non "alarm dans un groupe" controle_compte "$(piege_c g1 'sed -i "s/^video:\(.*\)metro/video:\1metro,alarm/" etc/group')"
attendu non "compte alarm resté" controle_compte "$(piege_c g2 'echo "alarm:x:1001:1001::/home/alarm:/bin/bash" >> etc/passwd')"
attendu non "/home/alarm resté" controle_compte "$(piege_c g3 'mkdir home/alarm')"
attendu non "un second UID 1000" controle_compte "$(piege_c g4 'echo "autre:x:1000:1000::/home/autre:/bin/bash" >> etc/passwd')"
attendu non "metro hors de wheel" controle_compte "$(piege_c g5 'sed -i "s/^wheel:\([^:]*:[0-9]*\):metro$/wheel:\1:/" etc/group')"
attendu non "root non verrouillé" controle_compte "$(piege_c p1 'sed -i "s/^root:!/root:/" etc/shadow')"
attendu non "compte expiré (changement forcé, champ 3 à 0)" controle_compte "$(piege_c p2 'sed -i -E "s/^(metro:[^:]*):[0-9]*:/\1:0:/" etc/shadow')"
attendu non "compte avec une date de fin" controle_compte "$(piege_c p3 'sed -i -E "s/^(metro:([^:]*:){6})[^:]*:/\120000:/" etc/shadow')"
attendu non "mot de passe de metro verrouillé (« ! »)" controle_compte "$(piege_c p4 'sed -i "s/^metro:/metro:!/" etc/shadow')"
attendu non "marqueur absent" controle_compte "$(piege_c m1 'rm home/metro/.config/ztos/mot-de-passe-a-changer')"
attendu non "marqueur en lien" controle_compte "$(piege_c m2 'f=home/metro/.config/ztos/mot-de-passe-a-changer; rm "$f"; ln -s /etc/passwd "$f"')"
attendu non "user.conf : alarm" controle_compte "$(piege_c u1 'sed -i "s/=metro$/=alarm/; s|/home/metro|/home/alarm|" etc/ztos/user.conf')"
attendu non "greetd : root" controle_compte "$(piege_c u2 'sed -i "0,/user = \"metro\"/s//user = \"root\"/" etc/greetd/config.toml')"
attendu non "greetd : un troisième user" controle_compte "$(piege_c u3 'echo "user = \"metro\"" >> etc/greetd/config.toml')"
attendu non "dossier Pictures/Screenshots absent (0.5)" controle_compte "$(piege_c d1 'rmdir home/metro/Pictures/Screenshots')"
attendu non "dossier Music en lien (0.5)" controle_compte "$(piege_c d2 'rmdir home/metro/Music; ln -s /tmp home/metro/Music')"
attendu non "Ringtones en fichier (0.5)" controle_compte "$(piege_c d3 'rmdir home/metro/Ringtones; : > home/metro/Ringtones')"
attendu oui "les dix dossiers de l'utilisateur dans /home/metro (0.5)" \
	bash -c 'cd "$1/home/metro" && for d in Documents Downloads Music Pictures Pictures/Screenshots DCIM Videos Notes Recordings Ringtones; do [ -d "$d" ] || exit 1; done' _ "$r"
attendu oui "le bloc des dossiers s'arrête sur un skel/Music en lien (0.5)" \
	arret "$(MODIF='mkdir -p etc/skel; ln -s /tmp etc/skel/Music' cracine skel-lien)"
attendu non "racine vide" controle_compte "$T/rien-cpt"
attendu non "racine construite (ancienne, alarm) : controle_compte" controle_compte "$ROOTFS"
w=etc/systemd/system
attendu non "sshd activé" controle_acces "$(piege_c a1 "mkdir -p $w/multi-user.target.wants; ln -s /usr/lib/systemd/system/sshd.service $w/multi-user.target.wants/sshd.service")"
attendu non "sshd.socket activé" controle_acces "$(piege_c a2 "mkdir -p $w/sockets.target.wants; ln -s /usr/lib/systemd/system/sshd.socket $w/sockets.target.wants/sshd.socket")"
attendu non "telnet.socket activé (sous /usr/lib)" controle_acces "$(piege_c a3 'mkdir -p usr/lib/systemd/system/sockets.target.wants; ln -s ../telnet.socket usr/lib/systemd/system/sockets.target.wants/telnet.socket')"
attendu non "telnetd installé" controle_acces "$(piege_c a4 'mkdir -p usr/bin; : > usr/bin/telnetd')"
attendu non "console série non activée" controle_acces "$(piege_c a5 "rm $w/getty.target.wants/serial-getty@ttyGS0.service")"
attendu non "connexion automatique (surcharge de serial-getty@ttyGS0)" controle_acces "$(piege_c a6 "mkdir -p $w/serial-getty@ttyGS0.service.d; printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin root --keep-baud 115200 - \$TERM\n' > $w/serial-getty@ttyGS0.service.d/auto.conf")"
attendu non "surcharge sans autologin de serial-getty@ttyGS0 (aucune permise)" controle_acces "$(piege_c a7 "mkdir -p $w/serial-getty@ttyGS0.service.d; printf '[Service]\nTTYVTDisallocate=no\n' > $w/serial-getty@ttyGS0.service.d/x.conf")"
attendu non "connexion automatique sur tty1 (getty@tty1)" controle_acces "$(piege_c a8 "mkdir -p $w/getty@tty1.service.d; printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin metro --noclear %%I \$TERM\n' > $w/getty@tty1.service.d/auto.conf")"
attendu non "serial-getty@.service avec -a root" controle_acces "$(piege_c a9 'sed -i "s|agetty --noreset|agetty -a root --noreset|" usr/lib/systemd/system/serial-getty@.service')"
attendu oui "gpg-agent-ssh de pacman (socket de gnupg, pas un serveur) accepté" \
	bash -c 'ls "$1"/usr/lib/systemd/system/sockets.target.wants/ | grep -q gpg-agent-ssh' _ "$r"
attendu non "racine vide" controle_acces "$T/rien-acc"
attendu oui "racine construite (ROOTFS) : controle_acces" controle_acces "$ROOTFS"
# les autres contrôles acceptent toujours la racine finie avec les couches
r2=$(sracine compte); cp -a "$T/cpt-ok/." "$r2/"
attendu oui "couches + compte : controle_compte" controle_compte "$r2"
attendu oui "couches + compte : controle_acces" controle_acces "$r2"
attendu oui "couches + compte : controle_anciens_noms toujours accepté" controle_anciens_noms "$r2"

echo "== components du S10 (Appareils et services, correctif 0012, 2026-11-26)"
# cracine NOM [COMMANDE] : les vraies couches (sracine), NetworkManager.service
# comme le paquet le pose, puis COMMANDE lancée dans la racine
cracine() {
	local r
	r=$(sracine "c-$1")
	mkdir -p "$r/usr/lib/systemd/system"
	: > "$r/usr/lib/systemd/system/NetworkManager.service"
	[ -z "${2:-}" ] || (cd "$r" && eval "$2")
	echo "$r"
}
CF=etc/ztoscoresensorframework/components
attendu oui "vraies couches : notre components" controle_components "$(cracine ok)"
r=$(cracine ok2)
attendu oui "la même racine : controle_son toujours accepté" controle_son "$r"
attendu oui "la même racine : controle_anciens_noms toujours accepté" controle_anciens_noms "$r"
attendu non "liste du S9 de beyondx b05e159 (celle que l'image avait)" \
	controle_components "$(cracine s9 "git -C '$BX' show b05e159:ztmetro/csf/components > $CF")"
attendu non "une ligne module" controle_components "$(cracine mod "echo 'module|zrn_haptic|zrn-haptic|Vibration motor' >> $CF")"
attendu non "une ligne mal formée (argument non vide)" \
	controle_components "$(cracine arg "echo 'unit|ztouch.service|x|Touch screen' >> $CF")"
attendu non "une unité absente de l'image (sshd)" controle_components "$(cracine ssh "echo 'unit|sshd.service||SSH' >> $CF")"
attendu non "NetworkManager.service absent" \
	controle_components "$(cracine sans-nm "rm usr/lib/systemd/system/NetworkManager.service")"
attendu non "zson-b1lte retiré de la liste" controle_components "$(cracine sans-son "sed -i '/zson-b1lte/d' $CF")"
attendu non "components est un lien" \
	controle_components "$(cracine lien "mv $CF $CF.vrai && ln -s components.vrai $CF")"
attendu non "commentaires seulement" controle_components "$(cracine vide "sed -i '/^[^#]/d' $CF")"
attendu non "racine vide" controle_components "$T/rien-c"
# sans retour à la ligne final, la dernière ligne compte quand même
attendu non "dernière ligne sans fin de ligne, unité absente" \
	controle_components "$(cracine fin "printf 'unit|absent.service||Absent' >> $CF")"

echo "== verrouillage par code : zrn-passcoded (lot 3, 2026-12-04)"
# fausse racine : la VRAIE unité de la surcouche, deux faux ELF (en-tête seul)
# à la place des binaires compilés, le lien que pose « want », la doc
pracine() {	# pracine NOM [COMMANDE, lancée dans la racine]
	local r=$T/pc-$1 d
	d=$r/etc/systemd/system
	mkdir -p "$d/multi-user.target.wants" "$r/usr/local/sbin" "$r/usr/local/bin" "$r/usr/local/share/doc/ztos" "$r/var/lib"
	cp "$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/zrn-passcoded.service" "$d/"
	for b in zrn-passcoded zrn-passcode; do printf '\177ELF\002\001\001' > "$r/usr/local/sbin/$b"; chmod 755 "$r/usr/local/sbin/$b"; done
	: > "$r/usr/local/bin/ztmetro"; : > "$r/usr/local/bin/ztsettings"
	ln -sfT /etc/systemd/system/zrn-passcoded.service "$d/multi-user.target.wants/zrn-passcoded.service"
	cp "$SRC/docs/materiel/verrouillage-code.md" "$r/usr/local/share/doc/ztos/zrn-passcode.md"
	[ -z "${2:-}" ] || (cd "$r" && bash -c "$2")
	echo "$r"
}
U=etc/systemd/system/zrn-passcoded.service
attendu oui "layer.sh active zrn-passcoded (want multi-user.target)" grep -qx 'want multi-user.target zrn-passcoded' "$L"
attendu oui "build-b1lte-image.sh compile zrn-passcoded avec -lcryptsetup -lcrypto" \
	grep -q 'cc \$F -o zrn-passcoded zrn-passcoded.c -lcryptsetup -lcrypto -lpthread' "$SRC/scripts/build-b1lte-image.sh"
attendu oui "paquets : cryptsetup et openssl" \
	bash -c 'grep -qx cryptsetup "$1" && grep -qx openssl "$1"' _ "$SRC/devices/samsung-beyond1lte/packages.txt"
attendu oui "vraie unité, binaires, lien et doc" controle_passcoded "$(pracine ok)"
attendu non "démon absent" controle_passcoded "$(pracine d0 'rm usr/local/sbin/zrn-passcoded')"
attendu non "outil zrn-passcode absent" controle_passcoded "$(pracine d1 'rm usr/local/sbin/zrn-passcode')"
attendu non "démon en 0775" controle_passcoded "$(pracine d2 'chmod 775 usr/local/sbin/zrn-passcoded')"
attendu non "démon : un script, pas un ELF" controle_passcoded "$(pracine d3 'printf "#!/bin/sh\n" > usr/local/sbin/zrn-passcoded')"
attendu non "démon : un lien" controle_passcoded "$(pracine d4 'mv usr/local/sbin/zrn-passcoded usr/local/sbin/vrai; ln -s vrai usr/local/sbin/zrn-passcoded')"
attendu non "ztsettings absent de /usr/local/bin (le démon ne lui répondrait pas)" controle_passcoded "$(pracine d5 'rm usr/local/bin/ztsettings')"
attendu non "unité absente" controle_passcoded "$(pracine u0 "rm $U")"
attendu non "unité non activée (lien absent)" controle_passcoded "$(pracine u1 'rm etc/systemd/system/multi-user.target.wants/zrn-passcoded.service')"
attendu non "unité : User=metro ajouté" controle_passcoded "$(pracine u2 "sed -i '/^\[Service\]/a User=metro' $U")"
attendu non "unité : PrivateNetwork en commentaire" controle_passcoded "$(pracine u3 "sed -i 's/^PrivateNetwork=yes/#&/' $U")"
attendu non "unité : MemorySwapMax=0 retiré" controle_passcoded "$(pracine u4 "sed -i '/^MemorySwapMax=0/d' $U")"
attendu non "unité : AF_INET permis" controle_passcoded "$(pracine u5 "sed -i 's/^RestrictAddressFamilies=AF_UNIX$/RestrictAddressFamilies=AF_UNIX AF_INET/' $U")"
attendu non "unité : FailureAction=reboot ajouté" controle_passcoded "$(pracine u6 "sed -i '/^\[Service\]/a FailureAction=reboot' $U")"
attendu non "unité : ExecStart ailleurs" controle_passcoded "$(pracine u7 "sed -i 's|^ExecStart=.*|ExecStart=/tmp/zrn-passcoded|' $U")"
attendu non "unité : un lien" controle_passcoded "$(pracine u8 "mv $U etc/x.service; ln -s ../../x.service $U")"
attendu non "/var/lib/zrn-passcode dans l'image (code déjà posé)" controle_passcoded "$(pracine e0 'mkdir var/lib/zrn-passcode')"
attendu non "doc de secours absente" controle_passcoded "$(pracine e1 'rm usr/local/share/doc/ztos/zrn-passcode.md')"
attendu non "racine vide" controle_passcoded "$T/rien-pc"
attendu oui "l'unité ne redémarre pas le téléphone (controle_redemarrage n'a rien à y redire)" \
	bash -c '! grep -qE "^[^#]*reboot" "$1"' _ "$SRC/devices/samsung-beyond1lte/overlay/$U"

echo "== ztmetro-session : Paramètres tant que le marqueur existe"
# la VRAIE session, le lancement de /usr/local/bin/ztmetro remplacé par
# « sleep N » ou une autre commande (ztMETRO absent ici) ; un faux systemctl
# (rien dans la session de WSL). Lot 1 (2026-12-03, F11) : ztMETRO n'est plus
# lancé par exec, mais en arrière-plan, attendu par la session.
S0=$SRC/devices/samsung-beyond1lte/overlay/usr/local/bin/ztmetro-session
sess_cmd() {	# sess_cmd NOM COMMANDE : la session d'essai, COMMANDE à la place de ztMETRO
	sed "s|^/usr/local/bin/ztmetro >\"\$log\" 2>&1 &\$|$2 >\"\$log\" 2>\&1 \&|" "$S0" > "$T/session-$1"
	! cmp -s "$S0" "$T/session-$1" || { echo "session : lancement de ztmetro introuvable"; exit 1; }
	mkdir -p "$T/sh-$1/home/.config/ztos" "$T/sh-$1/run" "$T/sh-$1/bin"
	mkfifo "$T/sh-$1/run/ztmetro.ctl"
	printf '#!/bin/sh\nexit 0\n' > "$T/sh-$1/bin/systemctl"; chmod 755 "$T/sh-$1/bin/systemctl"
}
sess() { sess_cmd "$1" "sleep $2"; }	# sess NOM N : ztMETRO « vivant » N secondes
lance() {
	env -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$T/sh-$1/home" XDG_RUNTIME_DIR="$T/sh-$1/run" \
		PATH="$T/sh-$1/bin:$PATH" sh "$T/session-$1" &
}
lit() { timeout "$2" head -n 1 "$T/sh-$1/run/ztmetro.ctl" 2>/dev/null || true; }
sess avec 30; : > "$T/sh-avec/home/.config/ztos/mot-de-passe-a-changer"; lance avec
l=$(lit avec 8)
attendu oui "marqueur : la session demande « launch /usr/local/bin/ztsettings password » ($l)" \
	test "$l" = "launch /usr/local/bin/ztsettings password"
l=$(lit avec 8)
attendu oui "marqueur : la demande est refaite (écran verrouillé, Paramètres pas lancé)" \
	test "$l" = "launch /usr/local/bin/ztsettings password"
rm "$T/sh-avec/home/.config/ztos/mot-de-passe-a-changer"; sleep 6
l=$(lit avec 5)
attendu oui "marqueur effacé : plus de demande" test -z "$l"
sess sans 15; lance sans
l=$(lit sans 6)
attendu oui "sans marqueur : aucune demande" test -z "$l"
sess fin 2; : > "$T/sh-fin/home/.config/ztos/mot-de-passe-a-changer"; lance fin
sleep 7
l=$(lit fin 5)
attendu oui "ztMETRO arrêté : plus de demande (et rien ne reste bloqué)" test -z "$l"
wait
# ztOS 0.4.1 : media_volume = 67 (20 graduations sur 30) à chaque session
attendu oui "volume : sans config, la session crée « media_volume = 67 » seule" \
	test "$(cat "$T/sh-sans/home/.config/ztmetro/config" 2>/dev/null)" = "media_volume = 67"
sess vol 1; mkdir -p "$T/sh-vol/home/.config/ztmetro"
printf 'nav_bar = on\nmedia_volume = 100\nring_volume = 70\n  media_volume=12\nmedia_volume_x = 5\n' > "$T/sh-vol/home/.config/ztmetro/config"
lance vol; wait
attendu oui "volume : config existante, les autres clés gardées, media_volume remplacé une fois, à la fin" \
	test "$(cat "$T/sh-vol/home/.config/ztmetro/config")" = "$(printf 'nav_bar = on\nring_volume = 70\nmedia_volume_x = 5\nmedia_volume = 67')"
attendu oui "volume : 67 relu par ztMETRO comme 20 graduations sur 30 (67 * 30 / 100)" test $((67 * 30 / 100)) = 20
sess lien 1; mkdir -p "$T/sh-lien/home/.config/ztmetro"; echo 'media_volume = 90' > "$T/sh-lien/cible"
ln -s "$T/sh-lien/cible" "$T/sh-lien/home/.config/ztmetro/config"
lance lien; wait
attendu oui "volume : config en lien, rien écrit (ni la cible, ni à côté)" \
	bash -c '[ "$(cat "$1/cible")" = "media_volume = 90" ] && [ -L "$1/home/.config/ztmetro/config" ] && [ ! -e "$1/home/.config/ztmetro/config.zs" ]' _ "$T/sh-lien"

echo "== ztmetro-session : journaux, fichier env, statut de fin (lot 1, F11)"
attendu non "plus d'exec de ztmetro" grep -q '^[[:space:]]*exec[[:space:]]' "$S0"
attendu oui "session lisible par sh -n" sh -n "$S0"
# cinq journaux : le courant devient .1, .1 devient .2… .4 devient .5, l'ancien .5 disparaît
sess jx 1; J=$T/sh-jx/home/.local/state; mkdir -p "$J"
echo courant > "$J/ztmetro.log"; for i in 1 2 3 4 5; do echo "ancien $i" > "$J/ztmetro.log.$i"; done
lance jx; rc=0; wait $! || rc=$?
attendu oui "journaux : .1 = le précédent, .2 à .5 décalés, l'ancien .5 perdu" \
	bash -c '[ "$(cat "$1.1")" = courant ] && [ "$(cat "$1.2")" = "ancien 1" ] && [ "$(cat "$1.5")" = "ancien 4" ] && ! grep -rqx "ancien 5" "$1".*' _ "$J/ztmetro.log"
attendu oui "statut : sortie 0 de ztMETRO, session 0 ($rc), ligne de fin dans le journal" \
	bash -c '[ "$2" = 0 ] && tail -n 1 "$1" | grep -qE "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} ztmetro-session: the shell ended with status 0$"' _ "$J/ztmetro.log" "$rc"
# fichier env : ses variables arrivent au shell ; le style reste Metro ; statut 3
mkdir -p "$T/sh-env/bin"
printf '#!/bin/sh\necho "PERF=$ZTMETRO_PERFLOG STYLE=$ZTRF_SHELL_STYLE"\nexit 3\n' > "$T/sh-env/bin/faux-ztmetro"
chmod 755 "$T/sh-env/bin/faux-ztmetro"
sess_cmd env "$T/sh-env/bin/faux-ztmetro"
mkdir -p "$T/sh-env/home/.config/ztmetro"
printf 'ZTMETRO_PERFLOG=1\nZTRF_SHELL_STYLE=dotmatrix\n' > "$T/sh-env/home/.config/ztmetro/env"
lance env; rc=0; wait $! || rc=$?
E=$T/sh-env/home/.local/state/ztmetro.log
attendu oui "env : ZTMETRO_PERFLOG=1 transmis, style toujours metro" grep -qx 'PERF=1 STYLE=metro' "$E"
attendu oui "statut : sortie 3 de ztMETRO, session 3 ($rc), « status 3 » à la fin du journal" \
	bash -c '[ "$2" = 3 ] && tail -n 1 "$1" | grep -q "ztmetro-session: the shell ended with status 3$"' _ "$E" "$rc"
sess_cmd sansenv "$T/sh-env/bin/faux-ztmetro"; lance sansenv; wait $! || true
attendu oui "sans fichier env : rien de transmis" grep -qx 'PERF= STYLE=metro' "$T/sh-sansenv/home/.local/state/ztmetro.log"
# TERM à la session (fin de session, arrêt de greetd) : passé à ztMETRO, statut 143
mkdir -p "$T/sh-term/bin"
printf '#!/bin/sh\necho $$ > "%s"\nexec sleep 30\n' "$T/sh-term/pid" > "$T/sh-term/bin/faux-ztmetro"
chmod 755 "$T/sh-term/bin/faux-ztmetro"
sess_cmd term "$T/sh-term/bin/faux-ztmetro"; lance term; sp=$!
for _ in $(seq 50); do [ -s "$T/sh-term/pid" ] && break; sleep 0.1; done
d0=$SECONDS; kill -TERM "$sp"; rc=0; wait "$sp" || rc=$?
attendu oui "TERM : la session finit tout de suite ($((SECONDS - d0)) s), statut 143 ($rc)" \
	bash -c '[ "$1" = 143 ] && [ "$2" -le 2 ]' _ "$rc" "$((SECONDS - d0))"
attendu oui "TERM : ztMETRO arrêté aussi, « status 143 » dans le journal" \
	bash -c '! kill -0 "$(cat "$1")" 2>/dev/null && tail -n 1 "$2" | grep -q "status 143$"' _ "$T/sh-term/pid" "$T/sh-term/home/.local/state/ztmetro.log"
# forme_b et controle_forme_b (2026-12-12, système en lecture seule, forme B) :
# une racine faite des VRAIS fichiers de la couche (firstboot, zvendor-firmware,
# zbt-b1lte, zson-b1lte, ztstore-helper), d'un pacman.conf d'Arch et d'une
# base de pacman factice ; forme_b, puis controle_forme_b, puis des pièges.
O=$SRC/devices/samsung-beyond1lte
fb_racine() {	# fb_racine DOSSIER : la racine d'avant forme_b
	local r=$1 d=$1/etc/systemd/system
	mkdir -p "$r/var/lib/pacman/local/bash-5.2-1" "$r/var/lib/pacman/sync" "$d/sysinit.target.wants" \
		"$r/usr/local/sbin" "$r/usr/lib/firmware" "$r/etc/ssh"
	: > "$r/var/lib/pacman/local/bash-5.2-1/desc"; : > "$r/var/lib/pacman/sync/core.db"
	printf '[options]\n#RootDir     = /\n#DBPath      = /var/lib/pacman/\n#CacheDir    = /var/cache/pacman/pkg/\n' > "$r/etc/pacman.conf"
	: > "$d/zboot-grow.service"; ln -s /etc/systemd/system/zboot-grow.service "$d/sysinit.target.wants/zboot-grow.service"
	cp "$O/overlay/etc/systemd/system/zvendor-firmware.service" "$d/"
	cp "$O/overlay/usr/local/sbin/zboot-firstboot-b1lte" "$O/overlay/usr/local/sbin/zbt-b1lte" \
		"$O/overlay/usr/local/sbin/ztstore-helper" "$O/overlay-son/usr/local/sbin/zson-b1lte" "$r/usr/local/sbin/"
	printf '# deux partitions\n' > "$r/etc/fstab"
	: > "$r/etc/machine-id"; : > "$r/etc/zboot-firstboot"
	# 2026-12-12 (052-formeb) : nos deux scripts de téléchargement, /var/local
	mkdir -p "$r/usr/local/libexec" "$r/var/local"
	cp "$O/overlay/usr/local/libexec/ztos-media-fetch" "$O/overlay/usr/local/libexec/zcommons-fetch" "$r/usr/local/libexec/"
	# 0.5.2 (052-sans-aur) : les pièces du Store, comme la couche les pose
	# (beyondx b05e159, notre ztstore-helper ci-dessus) ; et le Store lui-même,
	# qui reste (un binaire qui nomme ztstore-aur, ses sections, son .desktop)
	mkdir -p "$r/etc/polkit-1/rules.d" "$r/usr/local/libexec/ztstore" "$r/usr/local/bin" "$r/etc/ztstore" \
		"$r/usr/local/share/applications"
	cp "$BX/os/overlay/etc/systemd/system/ztstore-install@.service" "$BX/os/overlay/etc/systemd/system/ztstore-admin@.service" "$d/"
	cp "$BX/os/overlay/etc/polkit-1/rules.d/50-ztstore.rules" "$r/etc/polkit-1/rules.d/"
	cp "$BX/os/overlay/usr/local/libexec/ztstore/ztstore-aur" "$r/usr/local/libexec/ztstore/"
	printf 'ELF\0/usr/local/libexec/ztstore/ztstore-aur\0ztstore-%%s@%%s.service\0' > "$r/usr/local/bin/ztstore"
	: > "$r/etc/ztstore/sections"; : > "$r/usr/local/share/applications/ztstore.desktop"
}
fb_ok() {	# fb_ok DOSSIER [MODIF] : forme_b puis MODIF, puis controle_forme_b
	rm -rf "${1:?}"; fb_racine "$1"; forme_b "$1" || return 2
	[ -z "${2:-}" ] || (cd "$1" && eval "$2")
	controle_forme_b "$1"
}
attendu oui "forme B : forme_b puis controle_forme_b sur la vraie couche" fb_ok "$T/fb"
attendu oui "forme B : DBPath réglé, base dans /usr/lib/ztos/pacman, plus de /var/lib/pacman ni de zboot-grow" \
	bash -c 'grep -qx "DBPath      = /usr/lib/ztos/pacman/" "$1/etc/pacman.conf" && [ -f "$1/usr/lib/ztos/pacman/local/bash-5.2-1/desc" ] &&
		[ -f "$1/usr/lib/ztos/pacman/sync/core.db" ] && [ ! -e "$1/var/lib/pacman" ] &&
		[ ! -e "$1/etc/systemd/system/zboot-grow.service" ] && [ ! -L "$1/etc/systemd/system/sysinit.target.wants/zboot-grow.service" ]' _ "$T/fb"
attendu non "forme B : forme_b une seconde fois (déjà faite) refusée" forme_b "$T/fb"
rm -rf "$T/fb2"; fb_racine "$T/fb2"; sed -i 's|^#DBPath .*|DBPath = /ailleurs/|' "$T/fb2/etc/pacman.conf"
attendu non "forme B : DBPath déjà réglé ailleurs : forme_b refuse, rien déplacé" forme_b "$T/fb2"
attendu oui "forme B : … et la base est restée à sa place" test -d "$T/fb2/var/lib/pacman/local"
attendu non "forme B : machine-id non vide" fb_ok "$T/fb" 'echo 0123456789abcdef0123456789abcdef > etc/machine-id'
attendu non "forme B : machine-id absent" fb_ok "$T/fb" 'rm etc/machine-id'
attendu non "forme B : clé d'hôte SSH dans l'image" fb_ok "$T/fb" ': > etc/ssh/ssh_host_ed25519_key'
attendu non "forme B : zsuper dans l'image" fb_ok "$T/fb" 'mkdir -p usr/local/bin; : > usr/local/bin/zsuper'
attendu non "forme B : zboot-grow revenu" fb_ok "$T/fb" ': > etc/systemd/system/zboot-grow.service'
attendu non "forme B : fstab qui monte /" fb_ok "$T/fb" 'echo "LABEL=ZR_SYS / erofs ro 0 0" >> etc/fstab'
attendu non "forme B : ZR_ARCH dans une unité" fb_ok "$T/fb" 'echo "What=LABEL=ZR_ARCH" > etc/systemd/system/x.mount'
attendu non "forme B : /var/lib/pacman revenu" fb_ok "$T/fb" 'mkdir -p var/lib/pacman/local'
attendu non "forme B : verrou de pacman dans la base" fb_ok "$T/fb" ': > usr/lib/ztos/pacman/db.lck'
attendu non "forme B : DBPath deux fois" fb_ok "$T/fb" 'echo "DBPath = /var/lib/pacman/" >> etc/pacman.conf'
# 0.5.2 (052-sans-aur) : les pièces d'installation du Store retirées, le Store gardé
attendu oui "forme B : ni ztstore-helper, ni ztstore-aur (ni son dossier), ni ztstore-install@, ztstore-admin@, 50-ztstore.rules" \
	bash -c 'for f in usr/local/sbin/ztstore-helper usr/local/libexec/ztstore etc/systemd/system/ztstore-install@.service \
		etc/systemd/system/ztstore-admin@.service etc/polkit-1/rules.d/50-ztstore.rules; do [ ! -e "$1/$f" ] || exit 1; done' _ "$T/fb"
attendu oui "forme B : le Store lui-même gardé (binaire, sections, .desktop)" \
	bash -c '[ -s "$1/usr/local/bin/ztstore" ] && [ -f "$1/etc/ztstore/sections" ] && [ -f "$1/usr/local/share/applications/ztstore.desktop" ]' _ "$T/fb"
attendu oui "forme B : controle_sans_store sur ce résultat" controle_sans_store "$T/fb"
cinq_pieces() { [ "$(pieces_store | wc -l)" = 5 ] && [ "$(pieces_store | sort -u | wc -l)" = 5 ]; }
attendu oui "forme B : pieces_store, les cinq" cinq_pieces
for f in $(pieces_store); do
	attendu non "forme B : ${f##*/} revenu" fb_ok "$T/fb" "mkdir -p '${f%/*}' && : > '$f'"
done
attendu non "forme B : ztstore-helper revenu en lien" fb_ok "$T/fb" 'ln -s /bin/true usr/local/sbin/ztstore-helper'
attendu non "forme B : dossier /usr/local/libexec/ztstore vide revenu" fb_ok "$T/fb" 'mkdir usr/local/libexec/ztstore'
attendu non "forme B : ztstore-helper ailleurs (/usr/local/bin)" fb_ok "$T/fb" ': > usr/local/bin/ztstore-helper'
attendu non "forme B : une unité ztstore-install@ activée (lien)" fb_ok "$T/fb" \
	'mkdir -p etc/systemd/system/multi-user.target.wants; ln -s /etc/systemd/system/ztstore-install@.service etc/systemd/system/multi-user.target.wants/ztstore-install@metro.service'
attendu non "forme B : une unité système qui lance ztstore-helper" fb_ok "$T/fb" \
	'mkdir -p usr/lib/systemd/system; echo "ExecStart=/usr/local/sbin/ztstore-helper install %i" > usr/lib/systemd/system/x.service'
attendu non "forme B : une règle polkit d'un autre nom pour ztstore-admin@" fb_ok "$T/fb" \
	"echo 'if (unit == \"ztstore-admin@\" + subject.user + \".service\") {' > etc/polkit-1/rules.d/60-x.rules"
attendu non "forme B : sudoers.d qui permet ztstore-aur" fb_ok "$T/fb" \
	'mkdir -p etc/sudoers.d; echo "metro ALL=(ALL) NOPASSWD: /usr/local/libexec/ztstore/ztstore-aur" > etc/sudoers.d/x'
fb_avant() {	# fb_avant DOSSIER MODIF : la racine d'avant forme_b, MODIF, puis forme_b
	rm -rf "${1:?}"; fb_racine "$1"
	(cd "$1" && eval "$2")
	forme_b "$1"
}
attendu non "forme B : forme_b sans ztstore-aur (racine inattendue)" fb_avant "$T/fb3" 'rm usr/local/libexec/ztstore/ztstore-aur'
attendu oui "forme B : … rien touché (ztstore-helper et la base à leur place)" \
	bash -c '[ -f "$1/usr/local/sbin/ztstore-helper" ] && [ -d "$1/var/lib/pacman/local" ]' _ "$T/fb3"
attendu non "forme B : forme_b avec autre chose dans libexec/ztstore" fb_avant "$T/fb3" ': > usr/local/libexec/ztstore/autre'
attendu oui "forme B : … rien touché (ztstore-aur et 50-ztstore.rules à leur place)" \
	bash -c '[ -f "$1/usr/local/libexec/ztstore/ztstore-aur" ] && [ -f "$1/etc/polkit-1/rules.d/50-ztstore.rules" ]' _ "$T/fb3"
attendu non "forme B : forme_b avec ztstore-helper en lien" fb_avant "$T/fb3" \
	'rm usr/local/sbin/ztstore-helper; ln -s /bin/true usr/local/sbin/ztstore-helper'
attendu non "forme B : forme_b avec libexec/ztstore en lien" fb_avant "$T/fb3" \
	'mv usr/local/libexec/ztstore usr/local/libexec/z; ln -s z usr/local/libexec/ztstore'
fb_forme_a() {	# fb_forme_a DOSSIER : la racine d'avant forme_b, contrôles de la forme A
	rm -rf "${1:?}"; fb_racine "$1"
	chmod 755 "$1/usr/local/sbin/ztstore-helper" "$1/usr/local/libexec/ztstore/ztstore-aur"
	controle_store "$1" && controle_store_cles "$1"
}
attendu oui "forme A : controle_store et controle_store_cles acceptent la racine d'avant forme_b" fb_forme_a "$T/fb4"
attendu non "forme A : controle_sans_store refuse cette racine" controle_sans_store "$T/fb4"
attendu non "forme B : marqueur de premier démarrage absent" fb_ok "$T/fb" 'rm etc/zboot-firstboot'
attendu non "forme B : premier démarrage qui contrôle l'agrandissement sur l'EROFS" fb_ok "$T/fb" \
	"sed -i 's/!= erofs/!= ext4/' usr/local/sbin/zboot-firstboot-b1lte"
attendu non "forme B : zvendor-firmware vers /usr/lib/firmware" fb_ok "$T/fb" \
	"sed -i 's|/run/ztos/firmware\$|/usr/lib/firmware|' etc/systemd/system/zvendor-firmware.service"
attendu non "forme B : zbt-b1lte lit /usr/lib/firmware" fb_ok "$T/fb" \
	"sed -i 's|^ZB_FW=.*|ZB_FW=\${ZB_FW:-/usr/lib/firmware}|' usr/local/sbin/zbt-b1lte"
attendu non "forme B : un micrologiciel Samsung dans l'image" fb_ok "$T/fb" ': > usr/lib/firmware/calliope_dram.bin'
# 2026-12-12 (052-formeb) : les téléchargements dans les données
attendu non "forme B : ztos-media-fetch de beyondx (dépaquette dans /)" fb_ok "$T/fb" \
	"cp '$BX/os/overlay/usr/local/libexec/ztos-media-fetch' usr/local/libexec/ztos-media-fetch 2>/dev/null || echo 'tar -C / -xJf -' >> usr/local/libexec/ztos-media-fetch"
attendu non "forme B : zcommons-fetch qui écrit dans /usr/local/share" fb_ok "$T/fb" \
	"sed -i 's|\"\$DL_SHARE\" 16|/usr/local/share 16|' usr/local/libexec/zcommons-fetch"
attendu non "forme B : ztos-media-fetch sans DL dans les données" fb_ok "$T/fb" \
	"sed -i 's|^DL=/var/local/share\$|DL=/usr/local/share|' usr/local/libexec/ztos-media-fetch"
attendu non "forme B : chmod sous /usr" fb_ok "$T/fb" "echo 'chmod -R a+rX /usr/local/share/backgrounds/ztos' >> usr/local/libexec/zcommons-fetch"
attendu non "forme B : pas de /var/local" fb_ok "$T/fb" 'rmdir var/local'

# controle_console (2026-12-12, 052-formeb) : la vraie surcouche et la vraie
# ligne que layer.sh ajoute à /etc/bash.bashrc, sur un bash.bashrc d'Arch
cs_racine() {	# cs_racine DOSSIER
	local R=$1
	mkdir -p "$R/etc/profile.d"
	cp "$O/overlay/etc/profile.d/ztos-console-serie.sh" "$R/etc/profile.d/"
	printf '%s\n' '#' '# /etc/bash.bashrc' '#' "[[ \$- != *i* ]] && return" > "$R/etc/bash.bashrc"
	eval "$(sed -n "/^printf '%s\\\\n' '\[ -r \/etc\/profile.d\/ztos-console-serie.sh \]/,/bash.bashrc\"\$/p" "$L")"
}
cs_ok() {	# cs_ok DOSSIER [MODIF]
	rm -rf "${1:?}"; cs_racine "$1"
	[ -z "${2:-}" ] || (cd "$1" && eval "$2")
	controle_console "$1"
}
attendu oui "console : la ligne de layer.sh est extraite" bash -c '[ "$(grep -c "ztos-console-serie" "$1")" -ge 1 ]' _ "$L"
attendu oui "console : surcouche et bash.bashrc de layer.sh acceptés" cs_ok "$T/cs"
attendu oui "console : bash.bashrc lit le délai en dernière ligne" bash -c 'tail -n 1 "$1/etc/bash.bashrc" | grep -q "^\[ -r /etc/profile.d/ztos-console-serie.sh \] && \. "' _ "$T/cs"
attendu non "console : fichier absent" cs_ok "$T/cs" 'rm etc/profile.d/ztos-console-serie.sh'
attendu non "console : fichier en lien" cs_ok "$T/cs" 'mv etc/profile.d/ztos-console-serie.sh x; ln -s ../../x etc/profile.d/ztos-console-serie.sh'
attendu non "console : délai changé sans le contrôle" cs_ok "$T/cs" "sed -i 's/TMOUT=600/TMOUT=0/' etc/profile.d/ztos-console-serie.sh"
attendu non "console : pas en lecture seule" cs_ok "$T/cs" "sed -i '/readonly TMOUT/d' etc/profile.d/ztos-console-serie.sh"
attendu non "console : tous les terminaux au lieu de ttyGS0" cs_ok "$T/cs" "sed -i 's|= /dev/ttyGS0|!= x|' etc/profile.d/ztos-console-serie.sh"
attendu non "console : bash.bashrc sans la ligne" cs_ok "$T/cs" "sed -i '\$d' etc/bash.bashrc"
attendu non "console : la ligne deux fois" cs_ok "$T/cs" "tail -n 1 etc/bash.bashrc >> etc/bash.bashrc"
attendu non "console : la ligne pas en dernier" cs_ok "$T/cs" "echo 'alias x=y' >> etc/bash.bashrc"
# le délai dans un vrai bash : ttyGS0 remplacé par ce que tty répond ici
sed 's|= /dev/ttyGS0 \]|= "$(tty 2>/dev/null)" ]|' "$O/overlay/etc/profile.d/ztos-console-serie.sh" > "$T/cs-ici.sh"
attendu oui "console : TMOUT=600, exporté, en lecture seule, relu deux fois sans erreur" \
	bash -c '. "$1"; . "$1" || exit 1; [ "$TMOUT" = 600 ] && env | grep -qx TMOUT=600 && ! (TMOUT=0) 2>/dev/null' _ "$T/cs-ici.sh"
attendu oui "console : hors de ttyGS0, aucun délai" \
	bash -c 'unset TMOUT; . "$1"; [ -z "${TMOUT:-}" ]' _ "$O/overlay/etc/profile.d/ztos-console-serie.sh"
attendu oui "console : sh (pas bash) : rien" \
	sh -c 'unset TMOUT; . "$1"; [ -z "${TMOUT:-}" ]' _ "$T/cs-ici.sh"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
