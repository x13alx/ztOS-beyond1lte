#!/bin/sh
# interface.sh : relevé des essais de l'interface de la 0.5.1, en LECTURE
# SEULE. Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-06, branche essais-interface-051. Les essais et leurs attendus :
# docs/seances/essais-interface-051.md (il fait foi en cas d'écart).
#
# Sur le téléphone, utilisateur ordinaire, dans le Terminal de ztMETRO, sans
# sudo, à la fin de la séance :
#   sh interface.sh            -> ~/interface.txt (aussi affiché)
#
# Relève : la version (os-release, /etc/ztos-build, uname) ; dans ztmetro.log
# (la session en cours et la précédente) les lignes des correctifs 0051 à 0066
# (largeurs de 0066, « key: start (…) » et « key: bixby … » de 0064, etc.) ;
# les clés bixby_* et timeout de ~/.config/ztmetro/config ; la ligne de
# zbatt-pub sur le câble (0055) ; les sons du pavé (0057) ; la marche du
# tactile au repos (0061).
#
# Rien n'est écrit ailleurs que dans ~/interface.txt (et un dossier temporaire
# effacé à la fin). Rien n'est lancé ni arrêté. Aucun identifiant (règle 3) :
# /proc/cmdline n'est jamais recopié (seul zboot.tactile= en est tiré) ; toute
# adresse MAC et toute suite de 12 chiffres ou plus est masquée dans la sortie ;
# le dossier personnel est écrit « ~ ».
# Le fichier se termine TOUJOURS par la ligne FIN ; sans elle, le script n'est
# pas allé au bout.
#
# Variable de test seulement : INTERFACE_RACINE (fausse racine pour /etc,
# /proc, /run, /usr ; vide sur le téléphone).

R=${INTERFACE_RACINE:-}
SORTIE=$HOME/interface.txt
CONF=${XDG_CONFIG_HOME:-$HOME/.config}/ztmetro/config
ETAT=${XDG_STATE_HOME:-$HOME/.local/state}
LOG=$ETAT/ztmetro.log
T=$(mktemp -d) || { echo "mktemp refuse : rien n'est fait" >&2; exit 2; }
trap 'rm -rf "${T:?}"' EXIT

section() { echo; echo "== $*"; }

# masque : retire les adresses MAC, les suites de 12 chiffres ou plus
# (numéro de série, IMEI) et le chemin du dossier personnel.
masque() {
	sed -e 's/[0-9A-Fa-f][0-9A-Fa-f]\([:-][0-9A-Fa-f][0-9A-Fa-f]\)\{5\}/xx:xx:xx:xx:xx:xx/g' \
		-e 's/[0-9]\{12,\}/(masque)/g' \
		-e "s|$HOME|~|g"
}

# lignes FICHIER MOTIF... : les lignes du journal qui contiennent l'un des
# motifs (texte fixe), avec leur nombre ; « (aucune) » sinon.
lignes() {
	f=$1; shift
	if [ ! -f "$f" ]; then echo "  (${f##*/} absent)"; return; fi
	: > "$T/motifs"
	for m in "$@"; do printf '%s\n' "$m" >> "$T/motifs"; done
	grep -aF -f "$T/motifs" "$f" > "$T/l" 2>/dev/null
	n=$(wc -l < "$T/l")
	if [ "$n" -eq 0 ]; then echo "  (aucune)"; return; fi
	echo "  $n ligne(s), les 40 dernieres :"
	tail -n 40 "$T/l" | cut -c1-220 | sed 's/^/  /'
}

releve() {
	echo "interface.sh : releve des essais de l'interface 0.5.1 (lecture seule)"
	echo "date $(date '+%Y-%m-%d %H:%M:%S')"

	section "version"
	if [ -f "$R/etc/os-release" ]; then
		grep -E '^(PRETTY_NAME|VERSION_ID|ZTOS_KERNEL)=' "$R/etc/os-release"
	else
		echo "os-release absent"
	fi
	echo "uname $(uname -r) $(uname -v | cut -d' ' -f1)"
	if [ -f "$R/etc/ztos-build" ]; then
		grep -E '^(ztOS|construite|depot|noyau) ' "$R/etc/ztos-build"
		n=$(grep -c '^correctif ztmetro ' "$R/etc/ztos-build")
		echo "correctifs ztmetro : $n en tout ; de 0051 a 0066 :"
		grep -E '^correctif ztmetro 00(5[1-9]|6[0-6])-' "$R/etc/ztos-build" | sed 's/^/  /'
		for k in 0051 0052 0053 0054 0055 0056 0057 0058 0059 0060 0061 0062 0063 0064 0065 0066; do
			grep -q "^correctif ztmetro $k-" "$R/etc/ztos-build" || echo "  MANQUE $k"
		done
	else
		echo "/etc/ztos-build absent"
	fi

	section "configuration (~/.config/ztmetro/config) : bixby_*, timeout"
	if [ -f "$CONF" ]; then
		grep -E '^(bixby_[a-z]+|timeout)[[:space:]]*=' "$CONF" || echo "  (aucune de ces cles)"
	else
		echo "  (config absente)"
	fi

	for f in "$LOG" "$LOG.1"; do
		if [ ! -f "$f" ]; then section "journal ${f##*/} : absent"; continue; fi
		section "journal ${f##*/} ($(wc -l < "$f") lignes)"
		echo "-- 0066, fenetres plus larges que l'ecran"
		lignes "$f" "points wide for"
		echo "-- 0064 (et 0032), bouton Bixby"
		lignes "$f" "key: start" "key: bixby"
		echo "-- 0051, rechargement de la configuration"
		lignes "$f" "configuration reloaded"
		echo "-- 0055, cable"
		lignes "$f" "cable:"
		echo "-- 0059, menu marche/arret depuis l'ecran verrouille"
		lignes "$f" "power menu: asked from the lock screen"
		echo "-- 0063, lettres accentuees"
		lignes "$f" "keyboard: "
		echo "-- 0057, ztos-sounds"
		lignes "$f" "ztos-sounds:"
	done

	section "0055 : zbatt-pub (journal du demarrage en cours)"
	if command -v journalctl > /dev/null 2>&1; then
		journalctl -b -u zbatt-pub --no-pager -q 2>&1 | grep -aE 'toutes les|Permission|permission|No journal' | tail -n 3 | cut -c1-220
	else
		echo "  journalctl absent"
	fi

	section "0057 : sons du pave (sounds/ztos/phone)"
	P=$R/usr/local/share/sounds/ztos/phone
	n=0
	for k in 0 1 2 3 4 5 6 7 8 9 ast pd; do
		[ -f "$P/dtmf$k.wav" ] && n=$((n + 1))
	done
	echo "dtmf*.wav presents : $n sur 12"
	[ -f "$R/usr/local/share/backgrounds/ztos/.ztos-media" ] &&
		echo "marque .ztos-media : $(head -c 40 "$R/usr/local/share/backgrounds/ztos/.ztos-media")" ||
		echo "marque .ztos-media : absente"

	section "0061 : tactile au repos (pour memoire)"
	[ -e "$R/etc/ztos/tactile.on" ] && echo "/etc/ztos/tactile.on : present" || echo "/etc/ztos/tactile.on : absent"
	z=$(tr ' ' '\n' < "$R/proc/cmdline" 2>/dev/null | grep -E '^zboot\.tactile=[a-z]{1,8}$')
	echo "zboot.tactile : ${z:-absent}"
}

releve > "$T/brut" 2>&1
masque < "$T/brut" > "$T/net"
echo FIN >> "$T/net"
cp "$T/net" "$SORTIE" && cat "$SORTIE"
