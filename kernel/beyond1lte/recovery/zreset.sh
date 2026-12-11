#!/bin/sh
# zreset : remise à zéro des données de ztOS, depuis la recovery. Le système
# reste en place ; ce qui est effacé est dit PAR LE SYSTÈME INSTALLÉ LUI-MÊME,
# dans sa liste /usr/local/lib/ztos/remise-a-zero.liste (chaque version de
# ztOS déclare son propre état ; la recovery n'en devine rien).
# Écrit pour ztOS beyond1lte, 2026-12-11 (docs/recovery/remise-a-zero.md).
#
#   zreset simuler RACINE            dit ce qui serait fait, ne touche à rien
#   zreset effacer-donnees RACINE    le fait : SEULEMENT avec ce mot, jamais par défaut
#   zreset                           (sans argument, ou mot inconnu) : usage, code 2
#
# RACINE : la racine de ztOS, montée par la recovery (en écriture pour
# effacer-donnees). La liste, une instruction par ligne (# : commentaire) :
#   efface CHEMIN            supprime le fichier ou le dossier CHEMIN
#   vide CHEMIN              supprime le contenu du dossier CHEMIN, garde le dossier
#   squelette DOSSIER U:G    remplace DOSSIER par une copie de /etc/skel, rendue à U:G (numéros)
#   restaure ORIGINE CIBLE   remplace CIBLE par la copie d'origine ORIGINE (gardée dans le système)
# Les chemins sont absolus, pris SOUS RACINE.
#
# Gardes (toute la liste est contrôlée AVANT la première suppression ; un seul
# refus et rien n'est fait) :
#   - RACINE est bien une racine de ztOS (son os-release dit ID=ztos) et n'est pas « / » ;
#   - chemin absolu, sans « .. », sans caractère de motif ni espace ;
#   - jamais le système lui-même : /, /usr, /etc, /bin, /sbin, /lib, /boot, /var,
#     /var/lib, /home, /root, /dev, /proc, /sys, /run, /efs, /mnt (ni ce qui les contient) ;
#   - aucun lien symbolique sur le chemin (rien ne sort de RACINE) ;
#   - « restaure » : l'origine existe et est sous /usr/local/lib/ztos/origine/.
# Journal : sortie standard et RUN/zreset.journal. Dernière ligne : ZRESET_OK,
# ZRESET_SIMULE ou ZRESET_REFUS (code 1). Messages en ASCII.
set -uf
case "${1:-}:$#" in
simuler:2) REEL=0 ;;
effacer-donnees:2) REEL=1 ;;
*) echo "usage : zreset simuler RACINE | zreset effacer-donnees RACINE" >&2; exit 2 ;;
esac
R=${2%/}
RUN=${ZRESET_RUN:-/run}
JOURNAL=$RUN/zreset.journal
LISTE=$R/usr/local/lib/ztos/remise-a-zero.liste
INTERDITS="/ /usr /etc /bin /sbin /lib /lib64 /boot /var /var/lib /home /root /dev /proc /sys /run /efs /mnt /usr/local /usr/local/lib /usr/local/lib/ztos"

log() { echo "zreset: $*"; echo "$*" >> "$JOURNAL" 2>/dev/null; }
refus() { log "REFUS : $*"; echo ZRESET_REFUS; exit 1; }

[ -n "$R" ] && [ "$R" != / ] || refus "racine vide ou /"
[ -d "$R" ] || refus "racine absente"
grep -qx 'ID=ztos' "$R/etc/os-release" 2>/dev/null || refus "pas une racine de ztOS (os-release)"
[ -f "$LISTE" ] && [ ! -L "$LISTE" ] || refus "liste absente : ce systeme ne declare pas sa remise a zero"

# chemin_sur CHEMIN : 0 si CHEMIN peut etre touche
chemin_sur() {
	case $1 in
	/*) ;;
	*) return 1 ;;
	esac
	case $1 in
	*..*|*[\*\?\[\]\ \	]*|*//*|*/) return 1 ;;
	esac
	for i in $INTERDITS; do
		[ "$1" != "$i" ] || return 1
	done
	# aucun lien symbolique sur le chemin, du dernier element a la racine
	p=$1
	while [ -n "$p" ]; do
		[ ! -L "$R$p" ] || return 1
		p=${p%/*}
	done
	return 0
}

# 1. controle de toute la liste
n=0
while read -r verbe a b reste; do
	case $verbe in ''|'#'*) continue ;; esac
	n=$((n + 1))
	[ -z "${reste:-}" ] || refus "ligne $n : trop d'elements"
	case $verbe in
	efface|vide)
		[ -n "${a:-}" ] && [ -z "${b:-}" ] || refus "ligne $n : $verbe CHEMIN"
		chemin_sur "$a" || refus "ligne $n : chemin refuse : $a" ;;
	squelette)
		chemin_sur "${a:-}" || refus "ligne $n : chemin refuse : ${a:-}"
		case ${b:-} in
		*[!0-9:]*|''|:*|*:) refus "ligne $n : squelette DOSSIER U:G (numeros)" ;;
		*:*) ;;
		*) refus "ligne $n : squelette DOSSIER U:G (numeros)" ;;
		esac
		[ -d "$R/etc/skel" ] && [ ! -L "$R/etc/skel" ] || refus "ligne $n : /etc/skel absent" ;;
	restaure)
		case ${a:-} in
		/usr/local/lib/ztos/origine/*) ;;
		*) refus "ligne $n : origine hors de /usr/local/lib/ztos/origine : ${a:-}" ;;
		esac
		case $a in *..*|*[\*\?\[\]\ ]*) refus "ligne $n : origine refusee" ;; esac
		[ -f "$R$a" ] && [ ! -L "$R$a" ] || refus "ligne $n : origine absente : $a"
		# la cible d'une restauration peut etre sous /etc : un fichier nomme, jamais un dossier
		case ${b:-} in
		/*) ;;
		*) refus "ligne $n : cible refusee" ;;
		esac
		case $b in *..*|*[\*\?\[\]\ ]*|*//*|*/) refus "ligne $n : cible refusee : $b" ;; esac
		[ ! -d "$R$b" ] && [ ! -L "$R$b" ] || refus "ligne $n : la cible est un dossier ou un lien : $b"
		p=${b%/*}
		while [ -n "$p" ]; do
			[ ! -L "$R$p" ] || refus "ligne $n : lien sur le chemin de $b"
			p=${p%/*}
		done ;;
	*) refus "ligne $n : instruction inconnue : $verbe" ;;
	esac
done < "$LISTE"
[ "$n" -gt 0 ] || refus "liste vide"
log "liste controlee : $n instructions"

# 2. execution (ou simulation)
fait() { if [ "$REEL" = 1 ]; then "$@" || refus "echec : $*"; fi; }
while read -r verbe a b reste; do
	case $verbe in ''|'#'*) continue ;; esac
	case $verbe in
	efface)
		if [ -e "$R$a" ]; then log "efface $a"; fait rm -rf -- "$R$a"; else log "deja absent : $a"; fi ;;
	vide)
		if [ -d "$R$a" ]; then
			log "vide $a"
			# -mindepth 1 : le dossier lui-meme reste ; -xdev : rien d'un autre montage
			fait find "$R$a" -xdev -mindepth 1 -delete
		else
			log "deja absent : $a"
		fi ;;
	squelette)
		log "squelette $a ($b)"
		fait rm -rf -- "$R$a"
		fait cp -a -- "$R/etc/skel" "$R$a"
		fait chown -R "$b" "$R$a" ;;
	restaure)
		log "restaure $b"
		fait cp -p -- "$R$a" "$R$b.zreset"
		fait mv -f -- "$R$b.zreset" "$R$b" ;;
	esac
done < "$LISTE"
[ "$REEL" = 0 ] || sync
if [ "$REEL" = 1 ]; then log "termine"; echo ZRESET_OK; else log "simulation : rien n'a ete touche"; echo ZRESET_SIMULE; fi
