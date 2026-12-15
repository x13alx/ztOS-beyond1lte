#!/bin/bash
# test-installer-depuis-pc : scripts/installer-depuis-pc.sh contre un faux
# téléphone (faux nc qui joue la recovery, faux flash-systeme.sh). Sans
# réseau, sans root. Écrit pour ztOS beyond1lte, 2026-12-14.
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$SRC/scripts/installer-depuis-pc.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-installer.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@" > "$T/sortie" 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (résultat : $r, attendu $a)"; sed 's/^/    /' "$T/sortie" | tail -n 5; ko=$((ko + 1)); fi
}
head -c 4096 /dev/urandom > "$T/img"; SUM=$(sha256sum < "$T/img" | cut -d' ' -f1)
# faux nc : lit la commande, répond comme la recovery selon $T/etat ; note tout
cat > "$T/nc" <<'N'
#!/bin/bash
cmd=$(cat)
echo "$cmd" >> "$ZT_LOG"
case $(cat "$ZT_ETAT") in absent) exit 1 ;; esac
if grep -q 'echo ZI_RECOVERY_OK' <<<"$cmd"; then
	printf 'ZI_RECOVERY_OK\r\n'; [ "$(cat "$ZT_ETAT")" = ancienne ] && echo 0 || echo 3; echo attente
elif grep -q 'ZI_SETSID=' <<<"$cmd"; then
	[ "$(cat "$ZT_ETAT")" = sans-setsid ] && echo 'ZI_SETSID=non' || echo 'ZI_SETSID=oui'
elif grep -q 'ZI_FLASH=' <<<"$cmd"; then
	case $(cat "$ZT_ETAT") in
	occupe) printf 'ZI_FLASH=oui\nZI_ZDATA=non\nZI_VIF=oui\nZI_ETAPE=attente\n' ;;
	vif) printf 'ZI_FLASH=non\nZI_ZDATA=non\nZI_ENCOURS=oui\nZI_VIF=oui\nZI_ETAPE=\n' ;;
	*) printf 'ZI_FLASH=non\nZI_ZDATA=non\nZI_ENCOURS=non\nZI_VIF=non\nZI_ETAPE=\n' ;;
	esac
elif grep -q 'ZI_MODE=' <<<"$cmd"; then
	case $(cat "$ZT_ETAT") in autre) printf 'ZI_MODE=effacer-donnees\nZI_VIF=oui\n' ;; *) printf 'ZI_MODE=garder-donnees\nZI_VIF=oui\n' ;; esac
elif grep -q 'cat /run/zrecovery.etape' <<<"$cmd"; then
	case $(cat "$ZT_ETAT") in
	echec) printf 'attente\nZI_DONNEES=\nreinstall : ecriture du systeme en echec\n' ;;
	perdues) printf 'effacement\nZI_DONNEES=0\n== reinstall termine 12:00:00\n' ;;
	*) printf 'donnees-gardees\nZI_DONNEES=0\n== reinstall termine 12:00:00\n' ;;
	esac
fi
N
chmod 755 "$T/nc"
printf '#!/bin/bash\necho "flash $1" >> "$ZT_LOG"; exit ${ZT_FLASH_RC:-0}\n' > "$T/flash"; chmod 755 "$T/flash"
export ZI_NC=$T/nc ZI_FLASH=$T/flash ZI_ATTENTE=0 ZI_TOURS=3 ZT_LOG=$T/log ZT_ETAT=$T/etat
run() { : > "$T/log"; echo "$1" > "$T/etat"; shift; bash "$S" "$@"; }

echo "== usage et refus"
attendu non "sans argument" bash "$S"
attendu non "un mot de plus que --a-blanc (effacer-donnees) refusé" run ok "$T/img" "$SUM" effacer-donnees
attendu non "quatre arguments refusés" run ok "$T/img" "$SUM" --a-blanc x
attendu non "empreinte mal formée" run ok "$T/img" abc
attendu non "empreinte différente : rien n'est envoyé" run ok "$T/img" "$(printf '%064d' 0)"
attendu oui "… et la recovery n'a pas été jointe" test ! -s "$T/log"
attendu non "image absente" run ok "$T/rien" "$SUM"
attendu non "recovery qui ne répond pas" run absent "$T/img" "$SUM"
attendu non "recovery trop ancienne (pas de garder-donnees)" run ancienne "$T/img" "$SUM"
echo "== à blanc"
attendu oui "à blanc : accepté, rien lancé" run ok "$T/img" "$SUM" --a-blanc
attendu oui "… ni le crochet ni le flash" bash -c '! grep -q -e "setsid /etc" -e "^flash" "$1"' _ "$T/log"
echo "== en vrai, contre le faux téléphone"
attendu oui "réinstallation : crochet, flash, issue lue" run ok "$T/img" "$SUM"
attendu oui "… le crochet avec garder-donnees, avant le flash" bash -c 'grep -n -e "reinstall garder-donnees" -e "^flash" "$1" | head -2 | grep -q "garder-donnees" && grep -q "^flash" "$1"' _ "$T/log"
attendu oui "… jamais effacer-donnees" bash -c '! grep -q effacer "$1"' _ "$T/log"
attendu non "échec dit par la recovery : arrêt" run echec "$T/img" "$SUM"
ZT_FLASH_RC=1 attendu non "flash-systeme en échec : arrêt" run ok "$T/img" "$SUM"
echo "== lancement détaché (premier essai réel : pas de nohup dans la recovery)"
attendu non "recovery sans setsid : refus" run sans-setsid "$T/img" "$SUM"
attendu oui "… rien lancé, rien envoyé" bash -c '! grep -q -e "setsid /etc" -e "^flash" "$1"' _ "$T/log"
attendu oui "le crochet est lancé par setsid, entrée et sorties détachées" grep -qF "CMD='setsid /etc/zrecovery/reinstall garder-donnees < /dev/null > /dev/null 2>&1 &'" "$S"
attendu oui "nohup n'est plus employé" bash -c '! grep -v "^#" "$1" | grep -q nohup' _ "$S"
echo "== I2 (revue du shell 13)"
attendu non "zflash déjà tenu (réinstallation lancée depuis l'écran) : refus" run occupe "$T/img" "$SUM"
attendu oui "… ni crochet ni image envoyés" bash -c '! grep -q -e "setsid /etc" -e "^flash" "$1"' _ "$T/log"
attendu non "un crochet vit encore : refus" run vif "$T/img" "$SUM"
attendu non "le crochet relu n'est pas en garder-donnees : rien envoyé" run autre "$T/img" "$SUM"
attendu oui "… l'image n'est pas envoyée" bash -c '! grep -q "^flash" "$1"' _ "$T/log"
attendu non "données valides au départ, issue sans donnees-gardees : ALERTE, pas OK" run perdues "$T/img" "$SUM"
attendu oui "le script ne nomme effacer-donnees que pour le refuser" bash -c '[ "$(grep -v "^#" "$1" | grep -c "effacer")" = 1 ]' _ "$S"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
