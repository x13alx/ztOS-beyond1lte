#!/bin/bash
# releve-bt-complement-b1lte : le relevé qui manque à la liste B du Bluetooth
# (docs/versions/052-bluetooth.md, §3.4 point 1 et §3.7). LECTURE SEULE.
# Écrit pour ztOS beyond1lte, 2026-12-12. À joindre à une prochaine séance
# de relevés ; pas encore lancé sur le téléphone.
#
#   sur le téléphone, en root :  bash releve-bt-complement-b1lte.sh > bt-complement.txt
#
# Ce qu'il lit, et pourquoi :
#   - gpa2 (host-wakeup, gpa2-3 ; ALIVE 0x15850000, banc 0x40) : CON, DAT,
#     PUD, DRV, puis ses EINT de réveil : CON 0x15850708, MASK 0x15850908,
#     PEND 0x15850a08 (exynos7 : 0x700/0x900/0xa00 + 0x08, exynos990_pin_banks0).
#     C'est l'« avant » de B10 et B11 : le banc les a fait partir de 0 et de
#     0xffffffff, seuls les bits 15-12 de CON et le bit 3 de MASK sont
#     établis. gpa2-4 est le bouton Power : son champ (bits 19-16) et son
#     bit de masque sont lus aussi, sans y toucher.
#   - le port (0x10840000) : seulement si les portes de UART_BT sont
#     ouvertes ET l'USI sorti du reset (USI_CON bit 0 à 0). Sous #97 l'USI
#     est en reset : le script le dit et ne lit pas le port. Sous un BOOT
#     BT=1, c'est l'état « après A » du banc.
#     Jamais lus : URXH (0x24, lire vide la file), UERSTAT (0x14, lire
#     efface), UTRSTAT (0x10), UFSTAT (0x18), UMSTAT (0x1c, lire efface le
#     delta de CTS).
#   - /proc/interrupts : les lignes gpa2 et 10840000.
# Rien d'autre. Aucune ligne de commande du noyau (elle porte le numéro de
# série) : seulement « uname -v ».
#
# Garde : la seule fonction qui touche le matériel appelle « devmem ADRESSE
# 32 », deux arguments, jamais une valeur ; et elle refuse toute adresse hors
# de la liste ci-dessous. ZB_DEVMEM remplace devmem pour les essais à vide
# (scripts/test-bt-sim-b1lte.sh, contrôle L).
set -u
DEVMEM=${ZB_DEVMEM:-devmem}
ALIVE=0x15850000 UART=0x10840000
G_PCLK=0x1080209c G_IPCLK=0x10802098 USI_CON=0x108400c4 USI_OPTION=0x108400c8
PERMIS=" $((G_PCLK)) $((G_IPCLK)) $((USI_CON)) $((USI_OPTION)) "
for o in 0x40 0x44 0x48 0x4c 0x708 0x908 0xa08; do PERMIS="$PERMIS$((ALIVE + o)) "; done
for o in 0x00 0x04 0x08 0x0c 0x28 0x2c 0x30 0x34 0x38; do PERMIS="$PERMIS$((UART + o)) "; done

hex() { printf '0x%08x' "$(($1))"; }
rd() {	# rd ADRESSE : lecture 32 bits, seulement une adresse de la liste
	local v
	case $PERMIS in *" $(($1)) "*) ;; *) echo "REFUS : $(hex "$1") hors de la liste" >&2; return 1 ;; esac
	v=$("$DEVMEM" "$(hex "$1")" 32 2>/dev/null) || return 1
	case $v in 0x*|0X*) echo "$((v))" ;; *) return 1 ;; esac
}
montre() {	# montre NOM ADRESSE
	local r
	if r=$(rd "$2"); then echo "$1 : $(hex "$2") = $(hex "$r")"; else echo "$1 : $(hex "$2") illisible"; fi
}
ouverte() {	# porte d'horloge ouverte (bit 21) ou automatique (bit 20 à 0)
	local r
	r=$(rd "$1") || return 1
	[ $(((r >> 20) & 1)) -eq 0 ] || [ $(((r >> 21) & 1)) -eq 1 ]
}

[ "$(id -u)" = 0 ] || [ -n "${ZB_DEVMEM:-}" ] || { echo "il faut root (devmem)"; exit 1; }
echo "== releve-bt-complement : LECTURE SEULE, aucune ecriture"
echo "noyau : $(uname -v 2>/dev/null)"
for n in "CON 0x40" "DAT 0x44" "PUD 0x48" "DRV 0x4c"; do montre "gpa2 ${n% *}" $((ALIVE + ${n#* })); done
for n in "EINT_CON 0x708" "EINT_MASK 0x908" "EINT_PEND 0xa08"; do montre "gpa2 ${n% *}" $((ALIVE + ${n#* })); done
if r=$(rd $((ALIVE + 0x708))); then
	echo "  gpa2-3 (host-wakeup) : type $(((r >> 12) & 0xf)) ; gpa2-4 (Power) : type $(((r >> 16) & 0xf))"
fi
if r=$(rd $((ALIVE + 0x908))); then
	echo "  masque gpa2-3 : $(((r >> 3) & 1)) ; gpa2-4 : $(((r >> 4) & 1)) (1 = masque)"
fi
if ouverte $G_PCLK && ouverte $G_IPCLK; then
	montre "USI_CON (bit 0 : reset)" $USI_CON
	montre "USI_OPTION" $USI_OPTION
	if r=$(rd $USI_CON) && [ $((r & 1)) = 0 ]; then
		for q in "ULCON 0x00" "UCON 0x04" "UFCON 0x08" "UMCON 0x0c" "UBRDIV 0x28" "UFRACVAL 0x2c" \
			"UINTP 0x30" "UINTSP 0x34" "UINTM 0x38"; do
			montre "port ${q% *}" $((UART + ${q#* }))
		done
	else
		echo "port : USI en reset (ou illisible) : registres du port non lus"
	fi
else
	echo "port : portes de UART_BT fermees : rien du port n'est lu"
fi
echo "== /proc/interrupts (gpa2, 10840000)"
grep -E 'gpa2|10840000' "${ZB_PROC:-/proc}/interrupts" 2>/dev/null | tr -s ' ' || echo "(aucune ligne)"
echo "== fin"
