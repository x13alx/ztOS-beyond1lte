#!/bin/bash
# installer-depuis-pc : réinstallation de ztOS lancée depuis le PC, sans le mot
# tapé à l'écran, EN GARDANT LES DONNÉES, toujours. Proposition B de
# docs/versions/06-boot-sans-odin.md (consigne vague 2 du shell 1, lot 3 ;
# accord de x13alx du 2026-12-14 : installation en gardant les données). Écrit
# pour ztOS beyond1lte, 2026-12-14. Côté PC, dans WSL.
#
#   bash scripts/installer-depuis-pc.sh IMAGE.erofs SHA256 [--a-blanc]
#
# Le téléphone doit être dans NOTRE recovery (1.2 ou plus), câble branché :
# son shell de secours écoute en telnet sur 172.16.42.1:23 (USB), comme pour
# flash-systeme.sh. Ce script :
#   1. vérifie l'image (fichier, empreinte SHA-256 donnée par la construction) ;
#   2. vérifie que la recovery répond, et que son crochet est le nôtre (il
#      connaît « garder-donnees ») ;
#   3. lance dans la recovery « /etc/zrecovery/reinstall garder-donnees », en
#      arrière-plan, comme l'écran le fait après le mot de confirmation ;
#   4. envoie l'image par scripts/flash-systeme.sh (manifeste, tranches
#      vérifiées avant écriture, relues, reprise) ;
#   5. relit l'issue : /run/zrecovery.etape (« donnees-gardees » ou fin) et la
#      fin de /run/zrecovery-travail.log.
# JAMAIS « effacer-donnees » : il n'existe ici ni option ni variable pour le
# demander, et le mot est refusé s'il apparaît dans la commande envoyée.
# --a-blanc : étapes 1 et 2, puis dit ce qu'il enverrait ; rien n'est lancé.
#
# Variables de TEST seulement : ZI_HOST (172.16.42.1), ZI_PORT (23),
# ZI_NC (nc), ZI_FLASH (scripts/flash-systeme.sh), ZI_ATTENTE (secondes
# entre deux lectures de l'issue, 10), ZI_TOURS (lectures au plus, 90).
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HOST=${ZI_HOST:-172.16.42.1}
PORT=${ZI_PORT:-23}
NC=${ZI_NC:-nc}
FLASH=${ZI_FLASH:-$SRC/scripts/flash-systeme.sh}
ATTENTE=${ZI_ATTENTE:-10}
TOURS=${ZI_TOURS:-90}
die() { echo "installer-depuis-pc: ARRET : $*" >&2; exit 1; }
say() { echo "installer-depuis-pc: $*"; }

IMG=${1:-} SUM=${2:-} MODE=${3:-}
[ -n "$IMG" ] && [ -n "$SUM" ] && [ $# -le 3 ] || { echo "usage : installer-depuis-pc.sh IMAGE.erofs SHA256 [--a-blanc]" >&2; exit 2; }
case $MODE in ""|--a-blanc) ;; *) echo "usage : troisième mot --a-blanc seulement (les données sont toujours gardées)" >&2; exit 2 ;; esac
[[ $SUM =~ ^[0-9a-f]{64}$ ]] || die "empreinte attendue : 64 chiffres hexadécimaux"

# une commande à la recovery, par telnet ; la sortie (sans les négociations)
recovery() {
	printf '%s\n' "$1" "exit" | "$NC" -w 20 "$HOST" "$PORT" 2>/dev/null | tr -d '\r' | LC_ALL=C tr -cd '\n -~'
}

# 1. l'image
[ -f "$IMG" ] || die "image absente : $IMG"
say "image : $IMG ($(stat -c %s "$IMG") octets) ; empreinte en cours de calcul"
[ "$(sha256sum < "$IMG" | cut -d' ' -f1)" = "$SUM" ] || die "empreinte différente de celle donnée : rien n'est envoyé"
say "empreinte conforme"

# 2. la recovery
r=$(recovery 'echo ZI_RECOVERY_OK; [ -x /etc/zrecovery/reinstall ] && grep -c garder-donnees /etc/zrecovery/reinstall; cat /run/zrecovery.etape 2>/dev/null')
grep -q ZI_RECOVERY_OK <<<"$r" || die "pas de recovery qui réponde sur $HOST:$PORT (le téléphone est-il dans notre recovery, câble branché ?)"
grep -qE '^[1-9][0-9]*$' <<<"$(grep -A1 ZI_RECOVERY_OK <<<"$r" | tail -n 1)" ||
	die "le crochet /etc/zrecovery/reinstall de cette recovery ne connaît pas « garder-donnees » : recovery trop ancienne"
say "recovery jointe, crochet de réinstallation présent"
# (2026-12-14, premier essai réel : la busybox de la recovery n'a pas nohup ;
# « nohup … & » échouait sans rien lancer.) Le crochet est détaché par setsid
# (nouvelle session : la fin de la session telnet ne l'atteint pas) ; setsid
# exigé ici, avant tout lancement.
r=$(recovery 'echo ZI_SETSID=$(command -v setsid >/dev/null 2>&1 && echo oui || echo non)')
grep -qx 'ZI_SETSID=oui' <<<"$r" || die "setsid absent de la recovery : le crochet ne peut pas être détaché, rien n'est lancé"

# 2 bis (revue du shell 13, défaut I2, a) : AUCUN travail déjà en cours. Une
# réinstallation lancée depuis l'écran (peut-être « effacer-donnees ») qui
# attend le PC serait nourrie par l'image envoyée ici. Refus si zflash ou
# zdata tiennent leur verrou, si un crochet reinstall vit encore (son PID dans
# /run/zrecovery.mode, écrit par le crochet), ou si l'étape affichée est
# celle d'un travail en marche. Rien d'autre que des lectures de /run.
r=$(recovery 'echo ZI_FLASH=$([ -e /run/zflash ] && echo oui || echo non); echo ZI_ZDATA=$([ -e /run/zdata ] && echo oui || echo non); echo ZI_ENCOURS=$([ -e /run/zrecovery.encours ] && echo oui || echo non); set -- $(cat /run/zrecovery.mode 2>/dev/null); echo ZI_VIF=$([ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null && echo oui || echo non); echo ZI_ETAPE=$(cat /run/zrecovery.etape 2>/dev/null)')
v() { sed -n "s/^$1=//p" <<<"$r" | head -n 1; }
[ "$(v ZI_FLASH)" = non ] && [ "$(v ZI_ZDATA)" = non ] ||
	die "un travail tient déjà zflash ou zdata dans la recovery (réinstallation ou remise à zéro lancée depuis l'écran ?) : rien n'est envoyé"
[ "$(v ZI_VIF)" = non ] || die "un crochet reinstall vit encore dans la recovery : rien n'est envoyé"
# (I2b) le verrou du crochet : la file est tenue par une autre réinstallation
[ "$(v ZI_ENCOURS)" = non ] || die "une réinstallation tient la file de la recovery (zrecovery.encours) : rien n'est envoyé"
case $(v ZI_ETAPE) in
attente*|verification*|ecriture*|relecture*|effacement*|creation*) die "étape en cours dans la recovery : « $(v ZI_ETAPE) » : rien n'est envoyé" ;;
esac

CMD='setsid /etc/zrecovery/reinstall garder-donnees < /dev/null > /dev/null 2>&1 &'
case $CMD in *effacer*) die "commande refusée : elle nomme l'effacement" ;; esac
if [ "$MODE" = --a-blanc ]; then
	say "À BLANC : enverrait « $CMD » à la recovery, puis $FLASH $IMG ; rien n'est lancé"
	echo "INSTALLER_A_BLANC_OK"
	exit 0
fi

# 3. le crochet, comme après le mot de confirmation
recovery "$CMD" > /dev/null
# (b, I2) : le crochet lancé ici a écrit son mode ; rien n'est envoyé si ce
# n'est pas garder-donnees (un autre crochet, ou le nôtre parti en erreur)
m=
for _ in 1 2 3 4 5 6 7 8 9 10; do
	m=$(recovery 'set -- $(cat /run/zrecovery.mode 2>/dev/null); echo "ZI_MODE=${2:-}"; echo ZI_VIF=$([ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null && echo oui || echo non)')
	grep -qx 'ZI_MODE=garder-donnees' <<<"$m" && grep -qx 'ZI_VIF=oui' <<<"$m" && break
	sleep 0.5
done
grep -qx 'ZI_MODE=garder-donnees' <<<"$m" && grep -qx 'ZI_VIF=oui' <<<"$m" ||
	die "le crochet lancé n'est pas vivant en « garder-donnees » dans la recovery : RIEN N'EST ENVOYÉ (l'image n'est pas écrite)"
say "réinstallation lancée dans la recovery (garder-donnees, relu) ; envoi de l'image"
# 4. l'image
bash "$FLASH" "$IMG" || die "flash-systeme.sh a échoué : lire /run/zrecovery-travail.log dans la recovery ; les données n'ont pas été touchées (elles ne le sont qu'après le système)"
# 5. l'issue
for _ in $(seq "$TOURS"); do
	e=$(recovery 'cat /run/zrecovery.etape 2>/dev/null; echo "ZI_DONNEES=$(cat /run/zrecovery.donnees 2>/dev/null)"; tail -n 3 /run/zrecovery-travail.log 2>/dev/null')
	if grep -q '== reinstall termine' <<<"$e"; then
		say "issue :"; sed 's/^/    /' <<<"$e"
		# (c, I2) : des données valides (état 0 lu par le crochet) doivent
		# être dites gardées ; un état absent du fichier est une alerte aussi
		d=$(sed -n 's/^ZI_DONNEES=//p' <<<"$e")
		if [ -z "$d" ] || { [ "$d" = 0 ] && ! grep -qx donnees-gardees <<<"$e"; }; then
			echo "installer-depuis-pc: ALERTE : les données étaient valides au départ et l'issue ne dit pas « donnees-gardees » : regarder la recovery avant tout redémarrage" >&2
			exit 1
		fi
		echo "INSTALLER_DEPUIS_PC_OK"
		exit 0
	fi
	if grep -qE 'reinstall : .*(echec|illisible|annule)' <<<"$e"; then sed 's/^/    /' <<<"$e"; die "la recovery dit un échec"; fi
	sleep "$ATTENTE"
done
die "pas d'issue lue en $((TOURS * ATTENTE)) s : regarder l'écran de la recovery"
