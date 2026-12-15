#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-03
# zdecon-b1lte (/bin/zdecon, profil root seulement) : l'écran à bx-decon (DECON
# de l'Exynos 9820), à la place de simpledrm, dans l'initramfs.
#
#   zdecon demarrage
#
# Appelé par /etc/zboot/pre-root (kernel/beyond1lte/pre-root.sh) une fois la
# racine validée : un démarrage qui finit en secours garde simpledrm, éprouvé.
# docs/etudes/etude-cadence.md, section 7.
#
# 1. zboot.decon=off sur la ligne de commande (BOOT de secours) : rien n'est
#    chargé, simpledrm reste. Toute autre valeur de zboot.decon : de même.
# 2. backlight.ko (depuis le 2026-12-04 : bx-decon y enregistre « bx-panel »,
#    docs/etudes/etude-luminosite.md), cec.ko et drm_display_helper.ko (depuis
#    la 0.6 : drm_bridge_connector, la sortie DP de bx-decon), drm_dma_helper.ko
#    puis zdp-b1lte.ko (0.6 : le lien DP ; un refus n'arrête pas l'écran) et
#    bx-decon.ko, depuis
#    /lib/modules/zboot. bx-decon adopte la chaîne d'affichage laissée par
#    S-Boot, retire simpledrm (aperture_remove_conflicting_devices) et fbcon
#    passe sur son fbdev. Sa luminosité reste en simulation (bl_dry=1 par
#    défaut) : rien ici ne la change. Depuis le 2026-12-04 (luminosite-2),
#    la racine la lève au démarrage (zluminosite-b1lte.service), sauf
#    /etc/ztos/bl.dry ; l'initramfs, lui, n'envoie jamais rien à la dalle.
# 3. Contrôle : une carte DRM de bx-decon, plus aucune de simpledrm.
# Le résultat va dans /run/zdecon (une ligne : « bx-decon cardN », ou
# « simpledrm (raison) », ou « aucune »), qui reste lisible dans ztOS
# (/run suit switch_root), et dans le journal du noyau (« zboot| zdecon: »).
# Ne fait JAMAIS échouer le démarrage : code 0 dans tous les cas (sauf usage).
# Aucune écriture matérielle ici (pas de devmem, pas d'i2c) : seulement
# insmod ; ce que bx-decon écrit est documenté dans bx-decon.c.
# ZD_SYS, ZD_PROC, ZD_MOD, ZD_RUN, ZD_KMSG, ZD_INSMOD : pour le test à vide
# (scripts/test-zdecon-b1lte.sh).

ZD_SYS=${ZD_SYS:-/sys}
ZD_PROC=${ZD_PROC:-/proc}
ZD_MOD=${ZD_MOD:-/lib/modules/zboot}
ZD_RUN=${ZD_RUN:-/run}
ZD_KMSG=${ZD_KMSG:-/dev/kmsg}
ZD_INSMOD=${ZD_INSMOD:-insmod}

dit() {	# dit [<niveau>] MESSAGE : journal du noyau et /run/zdecon.log
	n=
	case "$1" in '<'[0-7]'>') n=$1; shift ;; esac
	echo "${n}zboot| zdecon: $*" >> "$ZD_KMSG" 2>/dev/null	# >> : le faux kmsg du test
	echo "$*" >> "$ZD_RUN/zdecon.log"
}

etat() {
	echo "$*" > "$ZD_RUN/zdecon"
	dit "etat : $*"
}

# cartes : « cardN=pilote » pour chaque carte DRM (sans les connecteurs)
cartes() {
	for c in "$ZD_SYS"/class/drm/card*; do
		[ -e "$c" ] || continue
		n=${c##*/}
		case "$n" in card[0-9]|card[0-9][0-9]) ;; *) continue ;; esac
		d=$(readlink "$c/device/driver" 2>/dev/null)
		echo "$n=${d##*/}"
	done
}

# carte_de PILOTE : la première carte de ce pilote, rien sinon
carte_de() {
	for x in $(cartes); do
		[ "${x#*=}" = "$1" ] && { echo "${x%%=*}"; return 0; }
	done
	return 1
}

charge() {	# charge MODULE (sans .ko) : insmod s'il n'est pas déjà là
	m=$(echo "$1" | tr - _)
	grep -q "^$m " "$ZD_PROC/modules" 2>/dev/null && return 0
	[ -r "$ZD_MOD/$1.ko" ] || { dit "<3>" "$ZD_MOD/$1.ko absent"; return 1; }
	if "$ZD_INSMOD" "$ZD_MOD/$1.ko" 2> "$ZD_RUN/zdecon.err"; then
		dit "insmod $1.ko"
	else
		dit "<3>" "insmod $1.ko a echoue : $(cat "$ZD_RUN/zdecon.err" 2>/dev/null)"
		return 1
	fi
}

demarrage() {
	v=$(sed -n 's/.*\bzboot\.decon=\([^ ]*\).*/\1/p' "$ZD_PROC/cmdline" 2>/dev/null)
	case "$v" in
	'') ;;
	off) etat "simpledrm (zboot.decon=off)"; return 0 ;;
	*) dit "<4>" "zboot.decon=$v inconnu (seul off est prevu)"
		etat "simpledrm (zboot.decon=$v inconnu)"; return 0 ;;
	esac
	dit "avant : $(echo $(cartes))"
	if grep -q '^bx_decon ' "$ZD_PROC/modules" 2>/dev/null; then
		dit "bx-decon deja charge"
	else
		charge backlight || { etat "simpledrm (backlight non charge)"; return 0; }
		# 0.6 (lot M5, 2026-12-14) : cec et drm_display_helper seulement dans un
		# BOOT qui porte la sortie DP (zdp-b1lte.ko présent : bx-decon construit
		# avec BX_DECON_DP, qui les demande) ; sans elle, bx-decon n'en a pas
		# besoin et l'écran se charge comme avant
		if [ -e "$ZD_MOD/zdp-b1lte.ko" ]; then
			charge cec || { etat "simpledrm (cec non charge)"; return 0; }
			charge drm_display_helper || { etat "simpledrm (drm_display_helper non charge)"; return 0; }
		fi
		charge drm_dma_helper || { etat "simpledrm (drm_dma_helper non charge)"; return 0; }
		# 0.6 : le lien DP (zdp-b1lte, dry=1, rien au chargement) avant bx-decon,
		# qui le prend par symbol_get ; refusé : l'écran seul, sans sortie DP
		if [ -e "$ZD_MOD/zdp-b1lte.ko" ]; then
			charge zdp-b1lte || dit "<4>" "zdp-b1lte non charge : bx-decon sans sortie DP"
		fi
		if ! charge bx-decon; then
			# la sonde refuse AVANT de retirer simpledrm (fenêtre, adresse
			# de S-Boot) ; après, une erreur laisse sans carte du tout
			if c=$(carte_de simple-framebuffer); then
				etat "simpledrm (bx-decon non charge, $c reste)"
			else
				dit "<2>" "bx-decon non charge ET simpledrm parti : plus d'ecran (BOOT zboot.decon=off pour revenir)"
				etat "aucune (bx-decon non charge, simpledrm parti)"
			fi
			return 0
		fi
	fi
	dit "apres : $(echo $(cartes))"
	if c=$(carte_de bx-decon); then
		if s=$(carte_de simple-framebuffer); then
			dit "<4>" "bx-decon sur $c, mais simpledrm encore present ($s)"
			etat "bx-decon $c (simpledrm encore $s)"
		else
			etat "bx-decon $c"
		fi
	elif s=$(carte_de simple-framebuffer); then
		dit "<3>" "bx-decon charge sans carte DRM ; simpledrm reste ($s)"
		etat "simpledrm (bx-decon sans carte, $s reste)"
	else
		dit "<2>" "ni bx-decon ni simpledrm : plus d'ecran (BOOT zboot.decon=off pour revenir)"
		etat "aucune (bx-decon sans carte, simpledrm parti)"
	fi
	return 0
}

case "${1:-}" in
demarrage) demarrage; exit 0 ;;
*) echo "usage : zdecon demarrage" >&2; exit 2 ;;
esac
