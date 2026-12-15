#!/bin/bash
# test-version-b1lte : la version de ztOS et le nom du noyau (ztOS 0.4, chantier
# GPU, décisions de x13alx du 2026-11-24), essayés À VIDE : sans root, sans
# construire de noyau ni d'image, sans téléphone. Tout se passe dans un
# dossier temporaire, effacé à la fin.
#   1. scripts/version.sh et le fichier VERSION (format contrôlé, valeurs
#      calculées, refus) ;
#   2. build-boot-b1lte.sh : profils (un seul noyau, root avec le Wi-Fi),
#      compteur #N hors du dépôt, nom du noyau tiré de VERSION ;
#   3. build-b1lte-image.sh --modules : controle_modules sur de faux dossiers
#      (modinfo remplacé) et de fausses images BOOT ;
#   4. balises : remplace_balises, controle_balises, controle_osrelease,
#      controle_noyau sur de fausses racines ;
#   5. plus aucune version écrite en dur dans le code des scripts.
# Les fonctions sont extraites TELLES QUELLES des scripts (entre leurs
# marques >>> et <<<).
# Écrit pour ztOS beyond1lte, 2026-11-24.
#
#   bash scripts/test-version-b1lte.sh
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# la version du dépôt (VERSION, lue par version.sh) : le nom du noyau attendu
# en découle (0.5.2 depuis le 2026-12-12, 052-formeb ; 0.5.1 depuis le 2026-12-06 ; 0.5 avant), il n'est plus écrit en dur ici
. "$SRC/scripts/version.sh" || exit 1
export ZTOS_VERSION ZTOS_PRETTY ZTOS_VERSION_ID ZTOS_KSUFFIX	# les attentes ci-dessous en découlent (2026-12-13)
KR=7.1.0$ZTOS_KSUFFIX
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@" >"$T/sortie" 2>&1; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d (accepté : $r)"; ok=$((ok + 1))
	else echo "KO  $d (accepté : $r, attendu $a)"; sed 's/^/    /' "$T/sortie"; ko=$((ko + 1)); fi
}
vrai() {	# vrai DESCRIPTION COMMANDE… : la commande doit réussir
	local d=$1; shift
	if "$@" >"$T/sortie" 2>&1; then echo "OK  $d"; ok=$((ok + 1))
	else echo "KO  $d"; sed 's/^/    /' "$T/sortie"; ko=$((ko + 1)); fi
}

# ---------------------------------------------------------------- 1. VERSION
echo "== 1. VERSION et scripts/version.sh"
vrai "VERSION du dépôt : image 0.6.0 alpha, noyau 0.6.0, BOOT #119 (2026-12-14 : BOOT de la 0.6, TMU110=1)" \
	bash -c '[ "$(grep -v "^#" "$1" | grep -v "^$")" = "$(printf "ZTOS_VERSION=0.6.0\nZTOS_STAGE=alpha\nZTOS_NOYAU=0.6.0\nZTOS_BOOT=119")" ]' _ "$SRC/VERSION"
vrai "valeurs calculées (0.6.0 alpha, 0.6.0-alpha, noyau -ztos0.6.0-beyond1lte, BOOT 119)" bash -c '
	. "$1/scripts/version.sh" &&
	[ "$ZTOS_PRETTY" = "0.6.0 alpha" ] && [ "$ZTOS_VERSION_ID" = "0.6.0-alpha" ] &&
	[ "$ZTOS_KSUFFIX" = "-ztos0.6.0-beyond1lte" ] && [ "$ZTOS_VERSION" = 0.6.0 ] && [ "$ZTOS_STAGE" = alpha ] &&
	[ "$ZTOS_NOYAU" = 0.6.0 ] && [ "$ZTOS_BOOT" = 119 ]' _ "$SRC"
v() {	# v NOM CONTENU : un fichier VERSION d'essai
	printf '%b' "$2" > "$T/V.$1"; echo "$T/V.$1"
}
lit() { ZTOS_VERSION_FILE=$1 bash "$SRC/scripts/version.sh"; }
attendu oui "0.4.1, version finale (étape vide), commentaires et lignes vides" lit "$(v fin '# x\n\nZTOS_VERSION=0.4.1\nZTOS_STAGE=\n')"
vrai "étape vide : PRETTY « 0.4.1 », VERSION_ID « 0.4.1 », suffixe sans étape" \
	bash -c '[ "$(ZTOS_VERSION_FILE=$1 bash "$2" | tr "\n" " ")" = "ZTOS_VERSION=0.4.1 ZTOS_STAGE= ZTOS_PRETTY=0.4.1 ZTOS_VERSION_ID=0.4.1 ZTOS_KSUFFIX=-ztos0.4.1-beyond1lte ZTOS_NOYAU=0.4.1 ZTOS_BOOT= " ]' \
	_ "$T/V.fin" "$SRC/scripts/version.sh"
attendu oui "image 0.5.2.3, noyau 0.5.2, BOOT 103" lit "$(v quatre 'ZTOS_VERSION=0.5.2.3\nZTOS_STAGE=alpha\nZTOS_NOYAU=0.5.2\nZTOS_BOOT=103\n')"
vrai "image 0.5.2.3 : suffixe du noyau tiré de ZTOS_NOYAU (-ztos0.5.2-beyond1lte), pas de l'image" \
	bash -c 'ZTOS_VERSION_FILE=$1 bash "$2" | grep -qx "ZTOS_KSUFFIX=-ztos0.5.2-beyond1lte"' _ "$T/V.quatre" "$SRC/scripts/version.sh"
attendu oui "noyau d'une autre série que l'image (0.6 sur un noyau 0.5.2)" lit "$(v serie 'ZTOS_VERSION=0.6\nZTOS_STAGE=alpha\nZTOS_NOYAU=0.5.2\nZTOS_BOOT=103\n')"
attendu non "image 0.5.2.3 sans ZTOS_NOYAU" lit "$(v sansnoyau 'ZTOS_VERSION=0.5.2.3\nZTOS_STAGE=alpha\n')"
attendu non "image 0.5.2.0 (N commence à 1)" lit "$(v zero4 'ZTOS_VERSION=0.5.2.0\nZTOS_STAGE=alpha\nZTOS_NOYAU=0.5.2\n')"
attendu non "noyau à quatre nombres (0.5.2.3)" lit "$(v noyau4 'ZTOS_VERSION=0.5.2.3\nZTOS_STAGE=alpha\nZTOS_NOYAU=0.5.2.3\n')"
attendu non "ZTOS_BOOT « #103 »" lit "$(v diese 'ZTOS_VERSION=0.5.2\nZTOS_STAGE=alpha\nZTOS_BOOT=#103\n')"
attendu non "ZTOS_BOOT en double" lit "$(v boot2 'ZTOS_VERSION=0.5.2\nZTOS_STAGE=alpha\nZTOS_BOOT=103\nZTOS_BOOT=104\n')"
attendu oui "beta, puis rc3" bash -c 'ZTOS_VERSION_FILE=$1 bash "$3" && ZTOS_VERSION_FILE=$2 bash "$3"' _ \
	"$(v beta 'ZTOS_VERSION=1.0\nZTOS_STAGE=beta\n')" "$(v rc 'ZTOS_STAGE=rc3\nZTOS_VERSION=1.0\n')" "$SRC/scripts/version.sh"
attendu oui "dernière ligne sans fin de ligne" lit "$(v sansfin 'ZTOS_VERSION=0.4\nZTOS_STAGE=alpha')"
attendu non "fichier absent" lit "$T/pas-de-version"
attendu non "fichier vide" lit "$(v vide '')"
attendu non "ZTOS_STAGE manquant" lit "$(v sans-etape 'ZTOS_VERSION=0.4\n')"
attendu non "ZTOS_VERSION en double" lit "$(v double 'ZTOS_VERSION=0.4\nZTOS_VERSION=0.5\nZTOS_STAGE=alpha\n')"
attendu non "clé inconnue" lit "$(v cle 'ZTOS_VERSION=0.4\nZTOS_STAGE=alpha\nZTOS_CODENAME=x\n')"
attendu non "commande cachée « \$(id) » (jamais exécutée)" lit "$(v cmd 'ZTOS_VERSION=0.4$(id)\nZTOS_STAGE=alpha\n')"
attendu non "ligne de shell (export)" lit "$(v export 'export ZTOS_VERSION=0.4\nZTOS_STAGE=alpha\n')"
attendu non "version « 0.4a »" lit "$(v lettre 'ZTOS_VERSION=0.4a\nZTOS_STAGE=alpha\n')"
attendu non "version « 04.1 » (zéro en tête)" lit "$(v zero 'ZTOS_VERSION=04.1\nZTOS_STAGE=alpha\n')"
attendu non "version « 0.4.1.2 » sans ZTOS_NOYAU" lit "$(v long 'ZTOS_VERSION=0.4.1.2\nZTOS_STAGE=alpha\n')"
attendu non "version « 0.4.1.2.5 » (cinq nombres)" lit "$(v cinq 'ZTOS_VERSION=0.4.1.2.5\nZTOS_STAGE=alpha\nZTOS_NOYAU=0.4.1\n')"
attendu non "version « 4 »" lit "$(v court 'ZTOS_VERSION=4\nZTOS_STAGE=alpha\n')"
attendu non "espace : « 0.4 »" lit "$(v espace 'ZTOS_VERSION= 0.4\nZTOS_STAGE=alpha\n')"
attendu non "fin de ligne Windows (CRLF)" lit "$(v crlf 'ZTOS_VERSION=0.4\r\nZTOS_STAGE=alpha\r\n')"
attendu non "étape « Alpha »" lit "$(v Alpha 'ZTOS_VERSION=0.4\nZTOS_STAGE=Alpha\n')"
attendu non "étape « rc10 »" lit "$(v rc10 'ZTOS_VERSION=0.4\nZTOS_STAGE=rc10\n')"
attendu non "étape « stable »" lit "$(v stable 'ZTOS_VERSION=0.4\nZTOS_STAGE=stable\n')"
attendu non "un script en set -e qui lit un VERSION faux s'arrête" \
	bash -c 'set -e; ZTOS_VERSION_FILE=$1; export ZTOS_VERSION_FILE; . "$2"; echo continue' _ "$T/V.cle" "$SRC/scripts/version.sh"
vrai "ztos_balises : les quatre balises, plusieurs par ligne" bash -c '
	. "$1/scripts/version.sh"
	[ "$(printf "%s\n" "ztOS @ZTOS_PRETTY@ (@ZTOS_VERSION@, @ZTOS_VERSION_ID@), kernel @ZTOS_KERNEL@ / @ZTOS_PRETTY@" |
		ztos_balises "7.1.0-ztos0.5.2-beyond1lte #47")" = \
		"ztOS $ZTOS_PRETTY ($ZTOS_VERSION, $ZTOS_VERSION_ID), kernel 7.1.0-ztos0.5.2-beyond1lte #47 / $ZTOS_PRETTY" ]' _ "$SRC"
bal() { bash -c '. "$1/scripts/version.sh"; echo "@ZTOS_KERNEL@" | ztos_balises "$2"' _ "$SRC" "$1"; }
attendu non "ztos_balises : noyau sans #N" bal "7.1.0-ztos0.4-beyond1lte"
attendu non "ztos_balises : noyau avec « | » (sed)" bal "7.1.0|x #4"
attendu non "ztos_balises : noyau avec « & » (sed)" bal "7.1.0& #4"
attendu non "ztos_balises : noyau vide" bal ""

# bannières : de fausses images BOOT (le noyau y est en clair)
banniere() {	# banniere FICHIER TEXTE… : octets quelconques autour de chaque bannière
	local x
	{ head -c 300 /dev/urandom | tr -d 'L'; for x in "${@:2}"; do printf '\0%s\n\0' "$x"; head -c 200 /dev/urandom | tr -d 'L'; done; } > "$1"
}
# comme un vrai noyau 7.1 (relevé sur releves/phase2d) : la bannière
# provisoire « # SMP », puis la vraie « #47 SMP »
BPROV="Linux version 7.1.0-ztos0.4-beyond1lte (x13alx@ztos) (aarch64-linux-gnu-gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, GNU ld (GNU Binutils for Ubuntu) 2.46) # SMP PREEMPT "
BOK="Linux version 7.1.0-ztos0.4-beyond1lte (x13alx@ztos) (aarch64-linux-gnu-gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, GNU ld (GNU Binutils for Ubuntu) 2.46) #47 SMP PREEMPT Tue Nov 24 10:00:00 CET 2026"
ban() { bash -c '. "$1/scripts/version.sh"; ztos_banniere "$2" "$3" "$4"' _ "$SRC" "$@"; }
banniere "$T/b-ok.img" "$BPROV" "$BOK"
attendu oui "bannière : provisoire + vraie, version, x13alx@ztos, #47" ban "$T/b-ok.img" 7.1.0-ztos0.4-beyond1lte 47
banniere "$T/b-seule.img" "$BOK"
attendu oui "bannière : la vraie seule" ban "$T/b-seule.img" 7.1.0-ztos0.4-beyond1lte 47
banniere "$T/b-prov.img" "$BPROV"
attendu non "bannière : la provisoire seule (pas de numéro)" ban "$T/b-prov.img" 7.1.0-ztos0.4-beyond1lte 47
banniere "$T/b-provautre.img" "${BPROV/ztos0.4/ztos0.3}" "$BOK"
attendu non "bannière provisoire d'une autre version" ban "$T/b-provautre.img" 7.1.0-ztos0.4-beyond1lte 47
attendu non "bannière : autre numéro (#46)" ban "$T/b-ok.img" 7.1.0-ztos0.4-beyond1lte 46
attendu non "bannière : #4 au lieu de #47 (pas de préfixe accepté)" ban "$T/b-ok.img" 7.1.0-ztos0.4-beyond1lte 4
attendu non "bannière : autre version (0.3)" ban "$T/b-ok.img" 7.1.0-ztos0.3-beyond1lte 47
banniere "$T/b-user.img" "${BOK/x13alx@ztos/user@pc}"
attendu non "bannière : autre utilisateur et autre PC (user@pc)" ban "$T/b-user.img" 7.1.0-ztos0.4-beyond1lte 47
# noyau 0.4 réel (b1lte-root #47, 2026-11-24) : la provisoire porte aussi #47
BPROV47="Linux version 7.1.0-ztos0.4-beyond1lte (x13alx@ztos) (aarch64-linux-gnu-gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, GNU ld (GNU Binutils for Ubuntu) 2.46) #47 SMP PREEMPT "
banniere "$T/b-prov47.img" "$BPROV47" "$BOK"
attendu oui "bannière : provisoire #47 + vraie #47 (noyau 0.4 réel)" ban "$T/b-prov47.img" 7.1.0-ztos0.4-beyond1lte 47
banniere "$T/b-deux.img" "$BPROV" "$BOK" "${BOK/\#47 SMP/#46 SMP}"
attendu non "deux bannières numérotées : #47 et #46" ban "$T/b-deux.img" 7.1.0-ztos0.4-beyond1lte 47
banniere "$T/b-prov46.img" "${BPROV47/\#47 SMP/#46 SMP}" "$BOK"
attendu non "provisoire #46 + vraie #47" ban "$T/b-prov46.img" 7.1.0-ztos0.4-beyond1lte 47
banniere "$T/b-rien.img"
attendu non "aucune bannière" ban "$T/b-rien.img" 7.1.0-ztos0.4-beyond1lte 47
# une vraie image BOOT déjà construite (releves/, hors Git), si elle est là :
# la méthode, rejouée avec son propre nom et son propre utilisateur, la lit
# (provisoire + vraie, la provisoire sans numéro en 0.3 ou au même #N en 0.4) ;
# ztos_banniere la refuse (ancien nom, ancien utilisateur et ancien PC)
VRAIE=$(ls -t "$SRC"/releves/phase2d/*.img 2>/dev/null | head -n 1)
if [ -n "$VRAIE" ]; then
	vrai "vraie image ${VRAIE##*/} : un seul numéro dans ses bannières, lu par la méthode de ztos_banniere" bash -c '
		. "$1/scripts/version.sh"
		b=$(grep -a -o "Linux version [[:print:]]*" "$2" | grep -E " #[0-9]+ SMP ") &&
		[ "$(sed -E "s/.* #([0-9]+) SMP .*/\1/" <<<"$b" | sort -u | wc -l)" = 1 ] && b=$(tail -n 1 <<<"$b") &&
		k=$(sed -E "s/^Linux version ([^ ]+) .*/\1/" <<<"$b") && u=$(sed -E "s/^Linux version [^ ]+ \(([^)]+)\).*/\1/" <<<"$b") &&
		n=$(sed -E "s/.* #([0-9]+) SMP .*/\1/" <<<"$b") &&
		f=$(declare -f ztos_banniere | sed "s/x13alx@ztos/$u/") && eval "$f" && ztos_banniere "$2" "$k" "$n" &&
		! ztos_banniere "$2" "$k" "$((n + 1))"' _ "$SRC" "$VRAIE"
	# une image 0.4 (x13alx@ztos, depuis b1lte-root #47) : acceptée avec son
	# propre numéro ; une plus ancienne : refusée
	if grep -aqF 'Linux version 7.1.0-ztos0.4-beyond1lte (x13alx@ztos) ' "$VRAIE"; then
		VN=$(grep -a -o 'Linux version [[:print:]]*' "$VRAIE" | sed -nE 's/.* #([0-9]+) SMP .*/\1/p' | tail -n 1)
		attendu oui "vraie image ${VRAIE##*/} (0.4) : acceptée, #$VN" ban "$VRAIE" 7.1.0-ztos0.4-beyond1lte "$VN"
		attendu non "vraie image ${VRAIE##*/} (0.4) : refusée avec #$((VN + 1))" ban "$VRAIE" 7.1.0-ztos0.4-beyond1lte "$((VN + 1))"
	else
		attendu non "vraie image ${VRAIE##*/} : refusée (nom zboot-b1, pas x13alx@ztos)" \
			ban "$VRAIE" 7.1.0-ztos0.4-beyond1lte 47
	fi
else
	echo "--  (pas d'image BOOT dans releves/phase2d : vérification sur une vraie image sautée)"
fi

# ------------------------------------------------------- 2. build-boot-b1lte.sh
echo "== 2. build-boot-b1lte.sh : profils, compteur, nom du noyau"
BB=$SRC/scripts/build-boot-b1lte.sh
sed -n '/^# >>> version-noyau$/,/^# <<< version-noyau$/p' "$BB" > "$T/vn.sh"
[ "$(grep -cE '^(profil_options|numero_construction|option_gpu|controle_gpu_cmdline)\(\)' "$T/vn.sh")" = 4 ] || { echo "extraction ratée (build-boot-b1lte.sh)"; exit 1; }
# shellcheck disable=SC1091
. "$T/vn.sh"
for p in rescue1 rescue2a rescue2b rescue2c acpmread acpmon touchboot ufsro superro verrouram flashram flash recoveryram recovery; do
	attendu oui "profil $p : connu, sans Wi-Fi ni racine" bash -c '. "$1"; profil_options "$2" && [ -z "$WLAN" ] && [ -z "$ROOTP" ]' _ "$T/vn.sh" "$p"
done
attendu oui "profil root : racine, Wi-Fi, GPU ET son (un seul noyau), UFS, zacpm on, ztouch, sans SYSDATA" \
	bash -c '. "$1"; profil_options root && [ "$ROOTP$WLAN$GPU$SON$UFS$ZTOUCH$ACPM" = 111111on ] && [ -z "$SYSDATA" ]' _ "$T/vn.sh"
# sysdata (2026-12-12, forme B) : root, plus SYSDATA, rien d'autre
attendu oui "profil sysdata : les options de root, plus SYSDATA" \
	bash -c '. "$1"; profil_options root; a="$MEM$ZCHG$SMP$KEYS$TOUCH$DECON$UFS$ACPM$ZTOUCH$ROOTP$WLAN$GPU$SON$ZSUPER$VERROU$ZFLASH$ZREC$ZDATA"
		profil_options sysdata && [ "$MEM$ZCHG$SMP$KEYS$TOUCH$DECON$UFS$ACPM$ZTOUCH$ROOTP$WLAN$GPU$SON$ZSUPER$VERROU$ZFLASH$ZREC$ZDATA" = "$a" ] &&
		[ "$SYSDATA" = 1 ]' _ "$T/vn.sh"
for p in rescue1 rescue2a rescue2b rescue2c acpmread acpmon touchboot ufsro superro root verrouram flashram flash recoveryram recovery; do
	attendu oui "profil $p : sans SYSDATA" bash -c '. "$1"; profil_options "$2" && [ -z "$SYSDATA" ]' _ "$T/vn.sh" "$p"
done
vrai "BINDER=0 : binder remis hors du noyau (le .config conservé ne le garde plus)" \
	bash -c 'grep -qxF "0)	cfg --disable ANDROID_BINDER_IPC --disable ANDROID_BINDERFS ;;" "$1"' _ "$SRC/scripts/build-boot-b1lte.sh"
vrai "sysdata : pre-root-sysdata.sh, overlay intégré, root inchangé (pre-root.sh, overlay en module)" \
	bash -c 'grep -qxF "[ -z \"\$SYSDATA\" ] || PREROOT_SRC=\$B1LTE/pre-root-sysdata.sh" "$1" &&
		grep -qxF "PREROOT_SRC=\$B1LTE/pre-root.sh" "$1" &&
		grep -qxF "	cfg --enable OVERLAY_FS" "$1" && grep -qxF "	cfg --module OVERLAY_FS" "$1" &&
		grep -qF "echo \"root : overlay n'"'"'est plus en module" "$1" &&
		grep -qF "echo \"sysdata : init sans la branche zroot_assemble\"" "$1" &&
		grep -qxF "	sysdata) profil_options root || return 1; SYSDATA=1; return 0 ;;" "$1" &&
		grep -qxF "[ -z \"\$SYSDATA\" ] || PROFILE=root" "$1"' _ "$SRC/scripts/build-boot-b1lte.sh"
for p in rescue1 rescue2a rescue2b rescue2c acpmread acpmon touchboot ufsro superro verrouram flashram flash recoveryram recovery; do
	attendu oui "profil $p : sans GPU ni son" bash -c '. "$1"; profil_options "$2" && [ -z "$GPU" ] && [ -z "$SON" ]' _ "$T/vn.sh" "$p"
done
# recoveryram (2026-12-12) : la base de rescue2c, le tactile allumé comme dans
# touchboot et root (demande de x13alx), zrecovery ; rien d'autre
attendu oui "profil recoveryram : base rescue2c + tactile (zacpm on, ztouch) + zrecovery, sans UFS, zflash, zverrou, zsuper" \
	bash -c '. "$1"; profil_options recoveryram && [ "$MEM$ZCHG$SMP$KEYS$TOUCH$DECON$ZTOUCH$ZREC$ACPM" = 11111111on ] &&
		[ -z "$UFS$ZFLASH$ZDATA$VERROU$ZSUPER$ROOTP" ]' _ "$T/vn.sh"
vrai "recoveryram et recovery : ztouch et zboot.acpm=on admis comme dans touchboot et root, et exigés" \
	bash -c 'grep -qF "case \"\$PROFILE\" in touchboot|root|recoveryram|recovery) ;;" "$1" &&
		grep -qF "case \"\$PROFILE\" in acpmon|touchboot|root|recoveryram|recovery) ;;" "$1" &&
		grep -qF "echo \"\$PROFILE : zacpm-b1lte ou ztouch absent (tactile)\"" "$1" &&
		grep -qF "echo \"recovery : zacpm-b1lte ou ztouch absent (tactile)\"" "$1" &&
		grep -qF "echo \"\$PROFILE : zboot.acpm=on absent\"" "$1"' _ "$SRC/scripts/build-boot-b1lte.sh"
# recovery (2026-12-12, la recovery complète) : recoveryram, plus l'UFS, zflash
# et zdata ; rien d'autre
attendu oui "profil recovery : les options de recoveryram, plus UFS, ZFLASH et ZDATA" \
	bash -c '. "$1"; profil_options recoveryram; a="$MEM$ZCHG$SMP$KEYS$TOUCH$DECON$ACPM$ZTOUCH$ZREC"
		profil_options recovery && [ "$MEM$ZCHG$SMP$KEYS$TOUCH$DECON$ACPM$ZTOUCH$ZREC" = "$a" ] &&
		[ "$UFS$ZFLASH$ZDATA" = 111 ] && [ -z "$VERROU$ZSUPER$ROOTP$WLAN$GPU$SON$SYSDATA" ]' _ "$T/vn.sh"
for p in rescue1 rescue2a rescue2b rescue2c acpmread acpmon touchboot ufsro superro root sysdata verrouram flashram flash recoveryram; do
	attendu oui "profil $p : sans zdata" bash -c '. "$1"; profil_options "$2" && [ -z "$ZDATA" ]' _ "$T/vn.sh" "$p"
done
for p in rescue1 rescue2a rescue2b rescue2c acpmread acpmon touchboot ufsro superro root sysdata verrouram flashram flash; do
	attendu oui "profil $p : sans zrecovery" bash -c '. "$1"; profil_options "$2" && [ -z "$ZREC" ]' _ "$T/vn.sh" "$p"
done
# zflash (lignes changées par 7cd80ee) : les contrôles de build-boot-b1lte.sh
# citent les lignes actuelles, et ces lignes sont bien dans zflash-b1lte.sh
ZF=$SRC/kernel/beyond1lte/zflash-b1lte.sh
ZD=$SRC/kernel/beyond1lte/zdata-b1lte.sh
ZU=$SRC/kernel/beyond1lte/zufs-b1lte.sh
for l in 'ecrire-userdata:1) MODE=ufs CIBLE=userdata ZOPEN=flash ZOK=flashok ;;' \
	'ecrire-system:1) MODE=ufs CIBLE=system ZOPEN=system ZOK=systemok ;;' \
	'ram:1) MODE=ram CIBLE=ram ZOPEN= ZOK= ;;' \
	'*) echo "usage : zflash ecrire-userdata | zflash ecrire-system | zflash ram (essai en RAM)" >&2; exit 2 ;;' \
	'	PSIZE=119126622208	# PARTNAME=userdata, relevé du 2026-11-22 (règle 12)' \
	'	[ "$CIBLE" != system ] || PSIZE=5976883200	# PARTNAME=system, relevé du 2026-12-12' \
	'	$ZUFS $ZOPEN > "$W/zufs.log" 2>&1 || { tail -n 3 "$W/zufs.log"; die "zufs $ZOPEN a echoue"; }' \
	'	[ "$CIBLE" != system ] || { R="ERR DISCARD refuse : pas pour la partition system"; return; }'; do
	vrai "zflash : « ${l:0:50}… » dans zflash-b1lte.sh et contrôlée par build-boot" \
		bash -c 'grep -qxF -- "$1" "$2" && grep -qF -- "$1" "$3"' _ "$l" "$ZF" "$SRC/scripts/build-boot-b1lte.sh"
done
vrai "zflash : MODE, CIBLE, ZOPEN, ZOK posés par les trois lignes du choix seulement ; deux tailles en dur" \
	bash -c '[ "$(grep -c "MODE=" "$1")" = 3 ] && [ "$(grep -c "CIBLE=" "$1")" = 3 ] && [ "$(grep -c "ZOPEN=" "$1")" = 3 ] &&
		[ "$(grep -c "ZOK=" "$1")" = 3 ] && [ "$(grep -c "PSIZE=[0-9]" "$1")" = 2 ]' _ "$ZF"
vrai "zflash : 5 976 883 200 = 11 673 600 secteurs de 512 (system), la même taille dans zufs" \
	bash -c '[ $((11673600 * 512)) = 5976883200 ] && grep -q "^SYSTEM_SIZE=5976883200	" "$1"' _ "$ZU"
# sans mot, ou avec un mot inconnu : usage, code 2, AVANT toute action (ni
# zufs, ni /run) ; vrai sh, sans téléphone
for a in "" ecrire ecrire-systeme "ecrire-system x" ECRIRE-SYSTEM ram2; do
	vrai "zflash « $a » : code 2, rien fait" bash -c 'set -f; d=$(mktemp -d); ZFLASH_RUN=$d ZFLASH_ZUFS=/bin/false sh "$1" $2 2>/dev/null; c=$?
		[ "$c" = 2 ] && [ -z "$(ls -A "$d")" ]; r=$?; rm -rf "${d:?}"; exit $r' _ "$ZF" "$a"
done
for a in "" etat2 creer effacer "creer-userdata x" ecrire-userdata console console-allumer "console-on x" CONSOLE-ON nv "nv-etat x" NV-ETAT; do
	vrai "zdata « $a » : code 2, rien fait" bash -c 'set -f; d=$(mktemp -d); ZDATA_RUN=$d ZDATA_ZUFS=/bin/false sh "$1" $2 2>/dev/null; c=$?
		[ "$c" = 2 ] && [ -z "$(ls -A "$d")" ]; r=$?; rm -rf "${d:?}"; exit $r' _ "$ZD" "$a"
done
vrai "recovery : zdata, mke2fs et crochets contrôlés dans build-boot (profil recovery seulement, zdata sans mode réel par défaut)" \
	bash -c 'grep -qxF "	[ \"\$PROFILE\" = recovery ] && [ -n \"\$ZDATA\" ] || { echo \"zdata, mke2fs, zsha256 ou crochets hors du profil recovery\" >&2; exit 1; }" "$1" &&
		grep -qF "grep -qxF '"'"'etat:1|creer-userdata:1|effacer-userdata:1|console-etat:1|nv-etat:1|console-on:1|console-off:1|usb-etat:1|usb-effacer:1) MODE=\$1 ;;'"'"' \"\$zd\"" "$1" &&
		grep -qxF "etat:1|creer-userdata:1|effacer-userdata:1|console-etat:1|nv-etat:1|console-on:1|console-off:1|usb-etat:1|usb-effacer:1) MODE=\$1 ;;" "$2" &&
		grep -qF "[ \"\$(strings -a \"\$BB\" | grep -cx blkdiscard)\" -ge 1 ] ||" "$1" &&
		grep -qF "echo \"recovery : zdata, mke2fs et crochets absents\"" "$1" &&
		grep -qF "echo \"recoveryram : zufs, zflash, zdata, mke2fs ou crochets present\"" "$1"' \
		_ "$SRC/scripts/build-boot-b1lte.sh" "$ZD"
# recovery 1.2 (2026-12-12) : zsha256 dans le profil recovery seulement,
# AArch64 statique, et zflash ne s'y fie qu'après le contrôle contre busybox ;
# les lignes de zflash que build-boot cite sont bien dans zflash
vrai "recovery : zsha256 contrôlé dans build-boot (statique, recovery seulement, contrôle contre busybox dans zflash)" \
	bash -c 'grep -qF "\"/bin/zsha256 \$ZSHA256_BIN\"" "$1" &&
		grep -qF "echo \"recovery : \$ZSHA256_BIN n'"'"'est pas un exécutable AArch64 statique\"" "$1" &&
		grep -qF "/bin/mke2fs |/bin/zsha256 |/bin/zsysver |/etc/zrecovery'"'"' \"\$LIST\" &&" "$1" &&
		grep -qxF "ZSHA256=\${ZFLASH_ZSHA256:-/bin/zsha256}" "$2" && grep -qxF "controle_outil || true" "$2" &&
		[ "$(grep -c "^	: > \"\$W/sha.outil\"\$" "$2")" = 1 ]' \
		_ "$SRC/scripts/build-boot-b1lte.sh" "$ZF"
# recovery 1.2 (2026-12-12) : le contrôle du crochet reinstall, rejoué tel
# quel depuis build-boot sur le vrai crochet (accepté) et sur des copies
# fautives (refusées) : effacement avant le système, sans le mot exigé,
# effacement des données gardées, code 3 qui continue, état illisible traité
# comme absent
RI=$SRC/kernel/beyond1lte/zrecovery-reinstall.sh
{
	echo 'B1LTE=$1'
	sed -n '/^	ri=\$(grep -v .*zrecovery-reinstall.sh/,/zrecovery-reinstall.sh fait autre chose/p' "$SRC/scripts/build-boot-b1lte.sh"
} > "$T/controle-reinstall.sh"
vrai "reinstall : le contrôle de build-boot est extrait (une fois, de ri= à son message)" \
	bash -c '[ "$(grep -c "zrecovery-reinstall.sh fait autre chose" "$1")" = 1 ] && [ "$(wc -l < "$2")" -gt 15 ]' \
	_ "$SRC/scripts/build-boot-b1lte.sh" "$T/controle-reinstall.sh"
mkdir -p "$T/ri0"
cp "$RI" "$T/ri0/zrecovery-reinstall.sh"
attendu oui "reinstall : le contrôle accepte le crochet (choix, zflash, code 3, état, données)" bash "$T/controle-reinstall.sh" "$T/ri0"
n=0
for m in 's/^"\$BIN\/zflash" ecrire-system >> "\$L" 2>&1$/"$BIN\/zdata" effacer-userdata >> "$L" 2>\&1\n&/' \
	's/^garder-donnees:1|effacer-donnees:1) DONNEES=\$1 ;;$/*:*) DONNEES=effacer-donnees ;;/' \
	's/^0:garder-donnees)\techo donnees-gardees > "\$E" ;;$/0:garder-donnees)\t"$BIN\/zdata" effacer-userdata >> "$L" 2>\&1 ;;/' \
	's/; exit 3 ;;$/ ;;/' \
	's/^3:\*)/*:*)/'; do
	n=$((n + 1)); mkdir -p "$T/ri$n"
	sed "$m" "$RI" > "$T/ri$n/zrecovery-reinstall.sh"
	# une copie identique (sed sans effet) compte comme acceptée : KO visible
	attendu non "reinstall : copie fautive $n refusée par le contrôle" \
		bash -c 'cmp -s "$1" "$2/zrecovery-reinstall.sh" && exit 0; bash "$3" "$2"' _ "$RI" "$T/ri$n" "$T/controle-reinstall.sh"
done
for a in "" garder effacer "garder-donnees x" GARDER-DONNEES; do
	vrai "reinstall « $a » : code 2, rien fait" bash -c 'set -f; d=$(mktemp -d); ZR_RUN=$d ZR_BIN=/nonexistent sh "$1" $2 2>/dev/null; c=$?
		[ "$c" = 2 ] && [ -z "$(ls -A "$d")" ]; r=$?; rm -rf "${d:?}"; exit $r' _ "$RI" "$a"
done
# recovery 1.2 (2026-12-12) : la console série. Le contrôle de build-boot
# (crochet console et montages de zdata), rejoué tel quel sur les vrais
# fichiers (accepté) et sur des copies fautives (refusées)
CO=$SRC/kernel/beyond1lte/zrecovery-console.sh
{
	echo 'B1LTE=$1; zd=$B1LTE/zdata-b1lte.sh'
	sed -n '/^	co=\$(grep -v .*zrecovery-console.sh/,/montages de la console série, témoin ou effacement/p' "$SRC/scripts/build-boot-b1lte.sh"
} > "$T/controle-console.sh"
vrai "console : le contrôle de build-boot est extrait (une fois, de co= à son message)" \
	bash -c '[ "$(grep -c "montages de la console série, témoin ou effacement" "$1")" = 1 ] && [ "$(wc -l < "$2")" -gt 15 ] &&
		grep -qxF "file /etc/zrecovery/console \$B1LTE/zrecovery-console.sh 0755 0 0" "$1"' \
	_ "$SRC/scripts/build-boot-b1lte.sh" "$T/controle-console.sh"
mkdir -p "$T/co0"; cp "$CO" "$ZD" "$T/co0/"
attendu oui "console : le contrôle accepte le crochet et zdata (un mot exigé, montages, témoin, \$W gardé sous un montage)" bash "$T/controle-console.sh" "$T/co0"
n=0
for m in "c:s/^on:1) ZMODE=console-on ;;\$/on:1) ZMODE=effacer-userdata ;;/" \
	"c:s/^\*) echo \"usage : console on | console off\" >&2; exit 2 ;;\$/*) ZMODE=console-on ;;/" \
	"c:s/^\"\$BIN\/zdata\" \"\$ZMODE\" >> \"\$L\" 2>&1\$/&\n\"\$BIN\/zdata\" effacer-userdata >> \"\$L\" 2>\&1/" \
	"c:s/^echo \"== console \$1 \$(date +%T)\" >> \"\$L\"\$/&\nmount -o remount,rw \/x/" \
	"z:/^	tgt || die \"montage : cible non conforme\"\$/d" \
	"z:s/^	if monte \"\$M\"; then\$/	if false; then/" \
	"z:s/ro,noload,nosuid/ro,nosuid/" \
	"z:s/^TEMOIN=\$TEMOIN_DIR\/console-serie.on\$/TEMOIN=\$TEMOIN_DIR\/console.on/"; do
	n=$((n + 1)); mkdir -p "$T/co$n"; cp "$CO" "$ZD" "$T/co$n/"
	case $m in c:*) f=zrecovery-console.sh ;; *) f=zdata-b1lte.sh ;; esac
	sed "${m#?:}" "$T/co0/$f" > "$T/co$n/$f"
	attendu non "console : copie fautive $n ($f) refusée par le contrôle" \
		bash -c 'cmp -s "$1/$3" "$2/$3" && exit 0; bash "$4" "$2"' _ "$T/co0" "$T/co$n" "$f" "$T/controle-console.sh"
done
for a in "" marche "on off" ON console-on; do
	vrai "console « $a » : code 2, rien fait" bash -c 'set -f; d=$(mktemp -d); ZR_RUN=$d ZR_BIN=/nonexistent sh "$1" $2 2>/dev/null; c=$?
		[ "$c" = 2 ] && [ -z "$(ls -A "$d")" ]; r=$?; rm -rf "${d:?}"; exit $r' _ "$CO" "$a"
done
vrai "recovery : rescue-ui = zrecovery-ui.sh, qui lance zufs (sans argument) AVANT zsysver et zrecovery ; ni pre-root, zsuper, zverrou ni zdecon" \
	bash -c 'grep -qxF "		grep -qxF \"file /etc/zboot/rescue-ui \$B1LTE/zrecovery-ui.sh 0755 0 0\" \"\$LIST\" &&" "$1" &&
		grep -qF "{ echo \"\$PROFILE : pre-root, zsuper, zverrou ou zdecon present\" >&2; exit 1; }" "$1" &&
		[ "$(grep -v "^[[:space:]]*#" "$2" | head -n 1)" = "if /bin/zufs > /run/zufs-recovery.log 2>&1; then" ] &&
		grep -v "^[[:space:]]*#" "$2" | grep -qxF "	/bin/zsysver /run/zr-systeme > /run/zsysver.log 2>&1" &&
		grep -qxF "		echo \"file /bin/zsysver \$B1LTE/zsysver-b1lte.sh 0755 0 0\" >> \"\$LIST\"" "$1" &&
		grep -qF "{ echo \"recovery : zsysver-b1lte.sh n'"'"'est pas la lecture seule attendue\" >&2; exit 1; }" "$1" &&
		[ "$(grep -c "/bin/zufs" "$2")" = 1 ] && ! grep -v "^[[:space:]]*#" "$2" | grep -qE "zufs (root|flash|system|lock)"' \
		_ "$SRC/scripts/build-boot-b1lte.sh" "$SRC/kernel/beyond1lte/zrecovery-ui.sh"
vrai "zrecovery : profils recoveryram et recovery seulement, statique AArch64, crochet « zrecovery --sans-stockage » seul (recoveryram), init qui le lance" \
	bash -c 'grep -qF "	case \"\$PROFILE\" in recoveryram|recovery) ;; *) false ;; esac && [ -n \"\$ZREC\" ] ||" "$1" &&
		grep -qF "! grep -qE '"'"'INTERP|DYNAMIC'"'"'" "$1" &&
		[ "$(grep -v "^[[:space:]]*#" "$2" | grep -c .)" = 1 ] &&
		grep -qxF "exec /bin/zrecovery --sans-stockage >> /run/zrecovery.log 2>&1" "$2" &&
		grep -qxF "		/etc/zboot/rescue-ui" "$3"' \
		_ "$SRC/scripts/build-boot-b1lte.sh" "$SRC/kernel/beyond1lte/zrecovery-ram.sh" "$SRC/kernel/beyond1lte/initramfs/init"
vrai "le son n'est accepté que dans le profil root ; zboot.son jamais sur la ligne de commande" \
	bash -c 'grep -qxF "	[ \"\$PROFILE\" = root ] || { echo \"son hors du profil root\" >&2; exit 1; }" "$1" &&
		grep -qF "case \" \$CMDLINE \" in *\" zboot.son=\"*) echo" "$1"' _ "$SRC/scripts/build-boot-b1lte.sh"
vrai "le GPU n'est accepté que dans le profil root ; la ligne de commande passe par controle_gpu_cmdline" \
	bash -c 'grep -qxF "	[ \"\$PROFILE\" = root ] || { echo \"GPU hors du profil root\" >&2; exit 1; }" "$1" &&
		grep -qxF "controle_gpu_cmdline \"\$CMDLINE\" || exit 1	# zboot.gpu=off seul permis (0.4.1)" "$1" &&
		grep -qxF "options_supp \"\${@:3}\" || exit 1" "$1" &&
		grep -qxF "option_gpu \"\$PROFILE\" \"\$GPUARG\" || exit 1" "$1" &&
		grep -qxF "[ -z \"\$GPUOFF\" ] || CMDLINE=\"\$CMDLINE \$GPUOFF\"	# ztOS 0.4.1 : image de secours sans GPU" "$1"' \
		_ "$SRC/scripts/build-boot-b1lte.sh"
# ztOS 0.4.1 (décision de x13alx, 2026-11-26) : IPsec de l'IMS (VoLTE) en modules
# dans le profil root, et le refus si une option manque au .config final
vrai "IPsec de l'IMS : XFRM_USER, INET_ESP, INET6_ESP, CRYPTO_NULL en modules (root), contrôlés" \
	bash -c 'grep -qxF "IPSEC_IMS=\"XFRM_USER INET_ESP INET6_ESP CRYPTO_NULL\"" "$1" &&
		grep -qxF "		cfg --module \"\$sym\"" "$1" &&
		grep -qF "grep -q \"^CONFIG_\$s=m\" \$KOUT/.config || { echo \"root : CONFIG_\$s=m absent (IPsec de l" "$1" &&
		grep -qF "for s in CRYPTO_HMAC CRYPTO_MD5 CRYPTO_SHA1 CRYPTO_CBC CRYPTO_AES CRYPTO_AUTHENC; do" "$1"' \
		_ "$SRC/scripts/build-boot-b1lte.sh"
vrai "IPsec de l'IMS : ajouté seulement si ROOTP (dans le bloc if [ -n \"\$ROOTP\" ])" \
	bash -c 'sed -n "/^IPSEC_IMS=/,/^fi$/p" "$1" | grep -qxF "if [ -n \"\$ROOTP\" ]; then"' _ "$SRC/scripts/build-boot-b1lte.sh"
# ztOS 0.4.1 (décision de x13alx, 2026-11-26) : arguments facultatifs après le
# profil, dans n'importe quel ordre (options_supp) : dry|man et zboot.gpu=off
os() { bash -c '. "$1"; shift; options_supp "$@" && echo "CHGARG=$CHGARG GPUARG=$GPUARG"' _ "$T/vn.sh" "$@"; }
vrai "options_supp : aucun argument" [ "$(os)" = "CHGARG= GPUARG=" ]
vrai "options_supp : man" [ "$(os man)" = "CHGARG=man GPUARG=" ]
vrai "options_supp : dry" [ "$(os dry)" = "CHGARG=dry GPUARG=" ]
vrai "options_supp : zboot.gpu=off" [ "$(os zboot.gpu=off)" = "CHGARG= GPUARG=zboot.gpu=off" ]
vrai "options_supp : man zboot.gpu=off" [ "$(os man zboot.gpu=off)" = "CHGARG=man GPUARG=zboot.gpu=off" ]
vrai "options_supp : zboot.gpu=off man (ordre inverse)" [ "$(os zboot.gpu=off man)" = "CHGARG=man GPUARG=zboot.gpu=off" ]
vrai "options_supp : argument vide ignoré" [ "$(os '' man)" = "CHGARG=man GPUARG=" ]
attendu non "options_supp : man dry refusé (doublon)" os man dry
attendu non "options_supp : man man refusé (doublon)" os man man
attendu non "options_supp : zboot.gpu=off en double refusé" os zboot.gpu=off zboot.gpu=off
attendu non "options_supp : on refusé" os on
attendu non "options_supp : zboot.gpu=on refusé" os zboot.gpu=on
attendu non "options_supp : valeur inconnue refusée" os x
attendu non "options_supp : man zboot.gpu=off dry refusé (doublon de mode)" os man zboot.gpu=off dry
attendu non "options_supp : quatre arguments refusés (plus de 5 en tout, 2026-12-03)" os man zboot.gpu=off zboot.decon=off ''
# zboot.gpu=off : profil root seulement ; on et read toujours refusés
og() { bash -c '. "$1"; option_gpu "$2" "${3-}" && echo "GPUOFF=$GPUOFF"' _ "$T/vn.sh" "$@"; }
attendu oui "option_gpu : root sans argument" og root
vrai "option_gpu : root sans argument, GPUOFF vide" [ "$(og root)" = "GPUOFF=" ]
attendu oui "option_gpu : root zboot.gpu=off" og root zboot.gpu=off
vrai "option_gpu : root zboot.gpu=off, GPUOFF=zboot.gpu=off" [ "$(og root zboot.gpu=off)" = "GPUOFF=zboot.gpu=off" ]
attendu non "option_gpu : zboot.gpu=on refusé" og root zboot.gpu=on
attendu non "option_gpu : zboot.gpu=read refusé" og root zboot.gpu=read
attendu non "option_gpu : zboot.gpu=offx refusé" og root zboot.gpu=offx
attendu non "option_gpu : zboot.son=off refusé (pas un drapeau libre)" og root zboot.son=off
attendu non "option_gpu : zboot.gpu=off hors du profil root (ufsro)" og ufsro zboot.gpu=off
attendu non "option_gpu : zboot.gpu=off hors du profil root (rescue1)" og rescue1 zboot.gpu=off
cg() { bash -c '. "$1"; controle_gpu_cmdline "$2"' _ "$T/vn.sh" "$1"; }
L="console=tty0 loglevel=8 zboot.wdt=pet zboot.chg=dry zboot.acpm=on"
attendu oui "ligne de commande sans zboot.gpu" cg "$L"
attendu oui "ligne de commande avec zboot.gpu=off" cg "$L zboot.gpu=off"
attendu non "ligne de commande avec zboot.gpu=on" cg "$L zboot.gpu=on"
attendu non "ligne de commande avec zboot.gpu=read" cg "$L zboot.gpu=read"
attendu non "ligne de commande avec zboot.gpu=off en double" cg "$L zboot.gpu=off zboot.gpu=off"
attendu non "ligne de commande avec zboot.gpu=off et zboot.gpu=on" cg "zboot.gpu=off $L zboot.gpu=on"
attendu non "ligne de commande avec zboot.gpu= (vide)" cg "$L zboot.gpu="
attendu oui "ligne de commande avec xzboot.gpu=on (autre mot)" cg "$L xzboot.gpu=on"
attendu non "profil rootwlan : n'existe plus" profil_options rootwlan
vrai "profil rootwlan : code 2 (profil inconnu)" bash -c '. "$1"; profil_options rootwlan; [ $? = 2 ]' _ "$T/vn.sh"
attendu non "profil vide" profil_options ""
# 2026-12-03 (docs/etudes/etude-cadence.md section 7) : zboot.decon=off, troisième
# argument facultatif, profil root seulement ; contrôles de la ligne de
# commande et de /bin/zdecon dans le script
od3() { bash -c '. "$1"; shift; options_supp "$@" && echo "CHGARG=$CHGARG GPUARG=$GPUARG DECONARG=$DECONARG"' _ "$T/vn.sh" "$@"; }
vrai "options_supp : zboot.decon=off" [ "$(od3 zboot.decon=off)" = "CHGARG= GPUARG= DECONARG=zboot.decon=off" ]
vrai "options_supp : les trois, dans le désordre" \
	[ "$(od3 zboot.decon=off man zboot.gpu=off)" = "CHGARG=man GPUARG=zboot.gpu=off DECONARG=zboot.decon=off" ]
vrai "options_supp : sans zboot.decon, DECONARG vide" [ "$(od3 dry)" = "CHGARG=dry GPUARG= DECONARG=" ]
attendu non "options_supp : zboot.decon=off en double refusé" od3 zboot.decon=off zboot.decon=off
attendu non "options_supp : zboot.decon=on refusé" od3 zboot.decon=on
odc() { bash -c '. "$1"; option_decon "$2" "${3-}" && echo "DECONOFF=$DECONOFF"' _ "$T/vn.sh" "$@"; }
vrai "option_decon : root sans argument, DECONOFF vide" [ "$(odc root)" = "DECONOFF=" ]
vrai "option_decon : root zboot.decon=off" [ "$(odc root zboot.decon=off)" = "DECONOFF=zboot.decon=off" ]
attendu non "option_decon : zboot.decon=on refusé" odc root zboot.decon=on
attendu non "option_decon : zboot.gpu=off refusé (pas le sien)" odc root zboot.gpu=off
attendu non "option_decon : zboot.decon=off hors du profil root (rescue2c)" odc rescue2c zboot.decon=off
attendu non "option_decon : zboot.decon=off hors du profil root (flash)" odc flash zboot.decon=off
cdc() { bash -c '. "$1"; controle_decon_cmdline "$2"' _ "$T/vn.sh" "$1"; }
attendu oui "ligne de commande sans zboot.decon" cdc "$L"
attendu oui "ligne de commande avec zboot.decon=off" cdc "$L zboot.decon=off"
attendu oui "ligne de commande avec zboot.gpu=off zboot.decon=off" cdc "$L zboot.gpu=off zboot.decon=off"
attendu non "ligne de commande avec zboot.decon=on" cdc "$L zboot.decon=on"
attendu non "ligne de commande avec zboot.decon=off en double" cdc "$L zboot.decon=off zboot.decon=off"
attendu non "ligne de commande avec zboot.decon= (vide)" cdc "$L zboot.decon="
vrai "zboot.decon : options_supp, option_decon, ligne de commande et contrôles de /bin/zdecon dans le script" \
	bash -c 'grep -qxF "option_decon \"\$PROFILE\" \"\$DECONARG\" || exit 1" "$1" &&
		grep -qxF "[ -z \"\$DECONOFF\" ] || CMDLINE=\"\$CMDLINE \$DECONOFF\"	# 2026-12-03 : secours, écran à simpledrm" "$1" &&
		grep -qxF "controle_decon_cmdline \"\$CMDLINE\" || exit 1	# zboot.decon=off seul permis" "$1" &&
		grep -qxF "[ -z \"\$ROOTP\" ] || echo \"file /bin/zdecon \$B1LTE/zdecon-b1lte.sh 0755 0 0\" >> \"\$LIST\"" "$1" &&
		grep -qxF "	[ -n \"\$ROOTP\" ] || { echo \"/bin/zdecon hors du profil root\" >&2; exit 1; }" "$1" &&
		grep -qxF "	[ -z \"\$ROOTP\" ] || { echo \"\$PROFILE : /bin/zdecon absent\" >&2; exit 1; }" "$1"' \
		_ "$SRC/scripts/build-boot-b1lte.sh"
# compteur : un faux dossier de travail
C=$T/work/kbuild-version; mkdir -p "$T/work" "$T/out-b1"
echo 46 > "$T/out-b1/.version"
vrai "compteur absent : repris de .version (46) -> 47, écrit" bash -c '. "$1"; [ "$(numero_construction "$2" "$3")" = 47 ] && [ "$(cat "$2")" = 47 ]' _ "$T/vn.sh" "$C" "$T/out-b1/.version"
vrai "construction suivante : 48 (.version n'est plus lu)" bash -c '. "$1"; echo 99 > "$3"; [ "$(numero_construction "$2" "$3")" = 48 ]' _ "$T/vn.sh" "$C" "$T/out-b1/.version"
vrai "ni compteur ni .version : 1" bash -c '. "$1"; [ "$(numero_construction "$2.neuf" "$2.rien")" = 1 ]' _ "$T/vn.sh" "$C"
vrai "« 0099 » lu en décimal : 100" bash -c '. "$1"; echo 0099 > "$2.z"; [ "$(numero_construction "$2.z")" = 100 ]' _ "$T/vn.sh" "$C"
echo 'abc' > "$C.faux"
attendu non "compteur illisible (« abc ») : refusé" numero_construction "$C.faux"
vrai "compteur illisible : laissé tel quel" bash -c '[ "$(cat "$1")" = abc ]' _ "$C.faux"
printf '12; rm -rf /\n' > "$C.cmd"
attendu non "compteur « 12; rm -rf / » : refusé" numero_construction "$C.cmd"
# compteur commun au BOOT et à la recovery (décision de x13alx du 2026-12-12) :
# numero_construction COMMUN ANCIEN COMPTEUR… ; état du poste le 2026-12-12 :
# b1-build et b1-build-recovery tous deux à 102
K=$T/cc; mkdir -p "$K/b1-build" "$K/b1-build-recovery" "$K/out"
cc_pose() {	# cc_pose COMMUN B1 RECO : pose les trois compteurs (« - » : absent)
	rm -f "$K/commun" "$K/b1-build/kbuild-version" "$K/b1-build-recovery/kbuild-version"
	[ "$1" = - ] || echo "$1" > "$K/commun"
	[ "$2" = - ] || echo "$2" > "$K/b1-build/kbuild-version"
	[ "$3" = - ] || echo "$3" > "$K/b1-build-recovery/kbuild-version"
}
cc_num() {	# cc_num ARBRE : numero_construction comme build-boot-b1lte.sh, WORK=ARBRE
	bash -c '. "$1"; numero_construction "$2/commun" "$2/out/.version" "$2/$3/kbuild-version" "$2/b1-build/kbuild-version" "$2/b1-build-recovery/kbuild-version"' _ "$T/vn.sh" "$K" "$1"
}
cc_lit() { echo "$(cat "$K/commun" 2>/dev/null)/$(cat "$K/b1-build/kbuild-version" 2>/dev/null)/$(cat "$K/b1-build-recovery/kbuild-version" 2>/dev/null)"; }
export -f cc_pose cc_num cc_lit; export K T
echo 500 > "$K/out/.version"
vrai "commun : 102 et 102, pas de commun -> 103 pour le BOOT ; les trois à 103" \
	bash -c 'cc_pose - 102 102; [ "$(cc_num b1-build)" = 103 ] && [ "$(cc_lit)" = 103/103/103 ]'
vrai "commun : puis la recovery prend 104 (pas un second 103)" \
	bash -c '[ "$(cc_num b1-build-recovery)" = 104 ] && [ "$(cc_lit)" = 104/104/104 ]'
vrai "commun : un compteur en retard (90) ne fait pas redescendre : 103, et il est relevé" \
	bash -c 'cc_pose - 90 102; [ "$(cc_num b1-build)" = 103 ] && [ "$(cc_lit)" = 103/103/103 ]'
vrai "commun : la recovery en retard (90) prend aussi 103, pas 91" \
	bash -c 'cc_pose - 102 90; [ "$(cc_num b1-build-recovery)" = 103 ] && [ "$(cc_lit)" = 103/103/103 ]'
vrai "commun en avance (110) : 111" \
	bash -c 'cc_pose 110 102 102; [ "$(cc_num b1-build)" = 111 ] && [ "$(cc_lit)" = 111/111/111 ]'
vrai "commun : .version (500) ignoré dès qu'un compteur existe" \
	bash -c 'cc_pose - 102 -; [ "$(cc_num b1-build)" = 103 ]'
vrai "commun : le compteur de l'arbre (le premier) est créé s'il manque, les autres non" \
	bash -c 'cc_pose 102 - -; [ "$(cc_num b1-build-recovery)" = 103 ] && [ "$(cc_lit)" = 103//103 ]'
vrai "commun illisible : refusé, rien d'écrit" \
	bash -c 'cc_pose abc 102 102; ! cc_num b1-build >/dev/null 2>&1 && [ "$(cc_lit)" = abc/102/102 ]'
vrai "compteur d'un arbre illisible : refusé, le commun n'est pas écrit" \
	bash -c 'cc_pose 102 102 "7;x"; ! cc_num b1-build >/dev/null 2>&1 && [ "$(cc_lit)" = "102/102/7;x" ]'
if command -v flock >/dev/null; then
	vrai "commun : huit constructions en même temps, huit numéros différents (103 à 110)" \
		bash -c 'cc_pose - 102 102; for i in 1 2 3 4 5 6 7 8; do cc_num b1-build > "$1.$i" & done; wait
			[ "$(cat "$1".[1-8] | sort -n | tr "\n" " ")" = "103 104 105 106 107 108 109 110 " ] && [ "$(cc_lit)" = 110/110/110 ]' _ "$K/par"
fi
# le code : nom tiré de VERSION, utilisateur et hôte fixes, plus de b1/-wlan
code() { grep -v '^[[:space:]]*#' "$1"; }
vrai "LOCALVERSION = \$ZTOS_KSUFFIX pour tous les profils, LOCALVERSION_AUTO coupé" \
	bash -c 'c=$(grep -v "^[[:space:]]*#" "$1"); grep -qxF "cfg --set-str LOCALVERSION \"\$ZTOS_KSUFFIX\"" <<<"$c" &&
		[ "$(grep -c "LOCALVERSION \"" <<<"$c")" = 1 ] && grep -qxF "cfg --disable LOCALVERSION_AUTO" <<<"$c"' _ "$BB"
vrai "KBUILD_BUILD_USER=x13alx, KBUILD_BUILD_HOST=ztos, numéro du compteur commun (BOOT et recovery)" \
	bash -c 'c=$(grep -v "^[[:space:]]*#" "$1"); grep -qF "export KBUILD_BUILD_USER=x13alx KBUILD_BUILD_HOST=ztos KBUILD_BUILD_VERSION" <<<"$c" &&
		grep -qxF "ZTOS_COMPTEUR=\${ZTOS_COMPTEUR:-\$HOME/src/ztos-numero-noyau}" <<<"$c" &&
		grep -qxF "KBUILD_BUILD_VERSION=\$(numero_construction \"\$ZTOS_COMPTEUR\" \"\$KOUT/.version\" \"\$WORK/kbuild-version\" \\" <<<"$c" &&
		grep -qxF "	\"\$HOME/src/b1-build/kbuild-version\" \"\$HOME/src/b1-build-recovery/kbuild-version\") || exit 1" <<<"$c" &&
		[ "$(grep -c "numero_construction \"" <<<"$c")" = 1 ]' _ "$BB"
vrai "WORK et ZTOS_COMPTEUR dans le dépôt : refusés avant le compteur" \
	bash -c 'a=$(grep -n "WORK=\$WORK est dans le dépôt" "$1" | cut -d: -f1); z=$(grep -n "ZTOS_COMPTEUR=\$ZTOS_COMPTEUR est dans le dépôt" "$1" | cut -d: -f1)
		b=$(grep -n "numero_construction \"\$ZTOS_COMPTEUR" "$1" | cut -d: -f1); [ -n "$a" ] && [ -n "$z" ] && [ "$a" -lt "$b" ] && [ "$z" -lt "$b" ]' _ "$BB"
vrai "version vérifiée : Linux de l'arbre + suffixe, bannière, NOM.kernel" \
	bash -c 'c=$(grep -v "^[[:space:]]*#" "$1"); grep -qF "[ \"\$KREL\" = \"\$KVER\$ZTOS_KSUFFIX\" ]" <<<"$c" &&
		grep -qF "ztos_banniere \"\$IMG\" \"\$KREL\" \"\$KBUILD_BUILD_VERSION\"" <<<"$c" &&
		grep -qF "echo \"\$KREL #\$KBUILD_BUILD_VERSION\" > \"\$OUT/\$NAME.kernel\"" <<<"$c"' _ "$BB"
vrai "NOM.modules (BT_MODS en 0.5, REPOS_MODS et RTC_MODS en 0.5.1) : les index (0.4.1), kernel.release, kernel.build, boot.sha256 dans SHA256SUMS" \
	bash -c 'grep -qF "sha256sum \$ROOT_MODS \$KIDX kernel.release kernel.build boot.sha256 > SHA256SUMS" "$1" && grep -qF "WM=\$OUT/\$NAME.modules" "$1" &&
		grep -qxF "ROOT_MODS=\"\$WLAN_MODS \$GPU_MODS \$SON_MODS \$BT_MODS \$VIB_MODS \$CAM_MODS \$REPOS_MODS \$RTC_MODS \$FLASH_MODS \$MODEM_MODS\"" "$1" && grep -qxF "		FLASH_MODS=\"s2mpb02-flash-b1lte.ko\"" "$1" && grep -qxF "		REPOS_MODS=\"zrepos-b1lte.ko\"" "$1" && grep -qxF "		RTC_MODS=\"zrtc-b1lte.ko\"" "$1" && grep -qxF "	GPU_MODS=\"gpu-sched.ko panfrost.ko\"" "$1" &&
		grep -qxF "	SON_MODS=\"soundcore.ko snd.ko snd-timer.ko snd-pcm.ko i2c-algo-bit.ko snd-zrn-abox-b1lte.ko\"" "$1"' _ "$BB"
vrai "plus de « zboot-b1 », de « -wlan » ni de profil rootwlan dans le code" \
	bash -c '! grep -v "^[[:space:]]*#" "$1" | grep -E "zboot-b1|-wlan\"|rootwlan|wlan\.modules|\.wlan-modules"' _ "$BB"
vrai "le Wi-Fi n'est accepté que dans le profil root" \
	bash -c 'grep -qxF "	[ \"\$PROFILE\" = root ] || { echo \"Wi-Fi hors du profil root\" >&2; exit 1; }" "$1"' _ "$BB"
vrai "build-boot-b1lte.sh : syntaxe" bash -n "$BB"

# ------------------------------------------------------- 3. --modules
echo "== 3. build-b1lte-image.sh --modules : controle_modules"
BI=$SRC/scripts/build-b1lte-image.sh
sed -n '/^# >>> modules-et-balises$/,/^# <<< modules-et-balises$/p' "$BI" > "$T/mb.sh"
[ "$(grep -cE '^(controle_modules|remplace_balises|controle_balises|controle_osrelease|controle_noyau)\(\)' "$T/mb.sh")" = 5 ] ||
	{ echo "extraction ratée (build-b1lte-image.sh)"; exit 1; }
# faux modinfo : « -F vermagic F » lit F.vermagic du dossier FAUX ; « -F parm »
# lit F.parm ; « -F depends » lit F.depends
mkdir -p "$T/fx"
cat > "$T/fx/modinfo" <<'EOF'
#!/bin/bash
f=$3; n=${f##*/}
case $2 in vermagic) cat "$FAUX/$n.vermagic" ;; parm) cat "$FAUX/$n.parm" 2>/dev/null ;; depends) cat "$FAUX/$n.depends" 2>/dev/null ;; esac
EOF
chmod 755 "$T/fx/modinfo"
KO_LIST="brcmfmac-wcc.ko brcmfmac.ko brcmutil.ko cfg80211.ko gpu-sched.ko i2c-algo-bit.ko panfrost.ko pcie-exynos9820.ko snd-pcm.ko snd-timer.ko snd-zrn-abox-b1lte.ko snd.ko soundcore.ko"
IDX_LIST="modules.builtin modules.builtin.modinfo modules.order"	# ztOS 0.4.1
fabrique() {	# fabrique NOM [KREL] [N] : NOM.modules, NOM.img, NOM.kernel corrects
	local n=$T/m/$1 k=${2:-$KR} b=${3:-47} m
	mkdir -p "$n.modules" "$T/m/faux-$1"
	for m in $KO_LIST; do
		echo "module $m" > "$n.modules/$m"
		echo "$k SMP preempt mod_unload aarch64" > "$T/m/faux-$1/$m.vermagic"
		echo "extra/$m" >> "$n.modules/modules.order"
	done
	# ztOS 0.4.1 : les index (modules.order écrit ci-dessus, comme build-boot)
	printf 'kernel/arch/arm64/crypto/ghash-ce.ko\nkernel/fs/ext4/ext4.ko\n' > "$n.modules/modules.builtin"
	printf 'ext4.license=GPL\000ext4.file=fs/ext4/ext4\000' > "$n.modules/modules.builtin.modinfo"
	printf 'dry:1 (default)\n' > "$T/m/faux-$1/pcie-exynos9820.ko.parm"
	printf 'dry:1 (default): read and log the GPU ID registers (bool)\ntransparent_hugepage:Use a dedicated tmpfs (bool)\n' > "$T/m/faux-$1/panfrost.ko.parm"
	echo gpu-sched > "$T/m/faux-$1/panfrost.ko.depends"
	# le pilote du son, tel que modinfo le dit (MODULE_PARM_DESC du pilote)
	printf '%s\n' "dry:0: real (default); 1: reads only, then -ENODEV; 2: and the amps' bus, reset and ids (int)" \
		"vol_max:ceiling of the amps' volume, 0.125 dB steps (-192 = -24 dB), -816..-48; required (int)" \
		"vol_cap:a second ceiling of the amps' volume, 0.125 dB steps, only lowered (-816..vol_cap) until reboot; starts at vol_max" \
		"gain_dual_bot:AMP PCM Gain, bottom speaker in stereo (stock dual-speaker), 1..20; required (int)" \
		> "$T/m/faux-$1/snd-zrn-abox-b1lte.ko.parm"
	echo 'snd-pcm,snd,i2c-algo-bit' > "$T/m/faux-$1/snd-zrn-abox-b1lte.ko.depends"
	banniere "$n.img" "Linux version $k (x13alx@ztos) (gcc 15.2.0) # SMP PREEMPT " "Linux version $k (x13alx@ztos) (gcc 15.2.0) #$b SMP PREEMPT Tue Nov 24 10:00:00 CET 2026"
	echo "$k" > "$n.modules/kernel.release"
	echo "$b" > "$n.modules/kernel.build"
	sha256sum < "$n.img" | cut -d' ' -f1 > "$n.modules/boot.sha256"
	(cd "$n.modules" && sha256sum $KO_LIST $IDX_LIST kernel.release kernel.build boot.sha256 > SHA256SUMS)
	echo "$k #$b" > "$n.kernel"
	echo "$n.modules"
}
resomme() { (cd "$1" && sha256sum $KO_LIST $IDX_LIST kernel.release kernel.build boot.sha256 > SHA256SUMS); }
cm() {	# cm DOSSIER [SUFFIXE] : controle_modules avec le faux modinfo du dossier
	local f=${1%.modules}; f=$T/m/faux-${f##*/}
	bash -c '. "$1/scripts/version.sh"; . "$2"; FAUX=$3 MODINFO=$4 controle_modules "$5" "$6" &&
		[ "$MOD_KERNEL" = "$MOD_KREL #$MOD_BUILD" ] && [ "$MOD_BOOT" = "${5%.modules}.img" ] && echo "$MOD_KERNEL"' \
		_ "$SRC" "$T/mb.sh" "$f" "$T/fx/modinfo" "$1" "${2:-$ZTOS_KSUFFIX}"
}
mkdir -p "$T/m"
d=$(fabrique bon)
attendu oui "dossier correct : $KR #47" cm "$d"
vrai "MOD_KERNEL = « $KR #47 »" [ "$(cm "$d" 2>/dev/null)" = "$KR #47" ]
attendu non "VERSION passée à 0.6 sans reconstruire le noyau (suffixe)" cm "$d" -ztos0.6-beyond1lte
d=$(fabrique ancien 7.1.0-zboot-b1-wlan 40)
attendu non "ancien noyau 7.1.0-zboot-b1-wlan" cm "$d"
d=$(fabrique nom-faux); mv "$d" "$T/m/nom-faux.wlan-modules"
attendu non "dossier qui ne s'appelle pas NOM.modules" cm "$T/m/nom-faux.wlan-modules"
d=$(fabrique manque); rm "$d/brcmutil.ko"
attendu non "module manquant" cm "$d"
d=$(fabrique trop); echo x > "$d/autre.ko"
attendu non "fichier en trop" cm "$d"
d=$(fabrique somme); echo "autre" > "$d/brcmfmac.ko"
attendu non "module changé après SHA256SUMS" cm "$d"
d=$(fabrique couvre); grep -v kernel.build "$d/SHA256SUMS" > "$d/S" && mv "$d/S" "$d/SHA256SUMS"
attendu non "SHA256SUMS sans kernel.build" cm "$d"
# 0.6 (2026-12-14) : module du modem avec pktproc exigé ; dossier de relevés refusé
modem() {	# modem NOM CONTENU : dossier correct avec zrn-modem-b1lte.ko de ce contenu
	local d; d=$(fabrique "$1")
	printf '%s\n' "$2" > "$d/zrn-modem-b1lte.ko"
	echo "extra/zrn-modem-b1lte.ko" >> "$d/modules.order"
	echo "$KR SMP preempt mod_unload aarch64" > "$T/m/faux-$1/zrn-modem-b1lte.ko.vermagic"
	(cd "$d" && sha256sum $KO_LIST zrn-modem-b1lte.ko $IDX_LIST kernel.release kernel.build boot.sha256 > SHA256SUMS)
	echo "$d"
}
attendu oui "module du modem avec pktproc : accepté" cm "$(modem mpk 'zrn pktproc : en-tete')"
attendu non "module du modem sans pktproc (images a, b, c) : refusé" cm "$(modem msans 'zrn modem')"
d=$(fabrique rel); mkdir -p "$T/releves/phase2d"; mv "$d" "${d%.modules}.img" "${d%.modules}.kernel" "$T/releves/phase2d/"
mv "$T/m/faux-rel" "$T/m/faux-rel.tmp" && mv "$T/m/faux-rel.tmp" "$T/m/faux-rel"
attendu non "dossier de relevés comme source des modules : refusé" cm "$T/releves/phase2d/rel.modules"
d=$(fabrique vermagic); echo "7.1.0-zboot-b1-wlan SMP preempt mod_unload aarch64" > "$T/m/faux-vermagic/cfg80211.ko.vermagic"
attendu non "un module d'un autre noyau (vermagic)" cm "$d"
d=$(fabrique prefixe); echo "${KR}x SMP preempt" > "$T/m/faux-prefixe/brcmfmac.ko.vermagic"
attendu non "vermagic « ${KR}x » (préfixe seulement)" cm "$d"
d=$(fabrique dry); printf 'dry:0\n' > "$T/m/faux-dry/pcie-exynos9820.ko.parm"
attendu non "hôte PCIe sans dry=1 par défaut" cm "$d"
d=$(fabrique pdry); printf 'transparent_hugepage:Use a dedicated tmpfs (bool)\n' > "$T/m/faux-pdry/panfrost.ko.parm"
attendu non "panfrost sans paramètre dry (correctif 0006 absent)" cm "$d"
d=$(fabrique pdry0); printf 'dry:0: probe for real (bool)\n' > "$T/m/faux-pdry0/panfrost.ko.parm"
attendu non "panfrost à dry=0 par défaut" cm "$d"
d=$(fabrique pdep); echo 'gpu-sched,drm_shmem_helper' > "$T/m/faux-pdep/panfrost.ko.depends"
attendu non "panfrost qui dépend d'un autre module (drm_shmem_helper)" cm "$d"
d=$(fabrique pdep0); : > "$T/m/faux-pdep0/panfrost.ko.depends"
attendu non "panfrost sans gpu-sched (dépendance vide)" cm "$d"
d=$(fabrique sansgpu); rm "$d/panfrost.ko"
attendu non "dossier sans panfrost.ko (noyau sans GPU)" cm "$d"
d=$(fabrique sansson); rm "$d/snd-zrn-abox-b1lte.ko"
attendu non "dossier sans snd-zrn-abox-b1lte.ko (noyau sans son)" cm "$d"
d=$(fabrique sanscoeur); rm "$d/snd-pcm.ko"
attendu non "dossier sans snd-pcm.ko (cœur du son incomplet)" cm "$d"
d=$(fabrique sdry); sed -i 's/^dry:0: real (default)/dry:1: reads only (default)/' "$T/m/faux-sdry/snd-zrn-abox-b1lte.ko.parm"
attendu non "pilote du son à dry=1 par défaut (décision 3 : réel)" cm "$d"
d=$(fabrique svol); sed -i '/^vol_max:/d' "$T/m/faux-svol/snd-zrn-abox-b1lte.ko.parm"
attendu non "pilote du son sans vol_max (plafond de beyondx absent)" cm "$d"
d=$(fabrique svolo); sed -i 's/; required (int)$/ (int)/' "$T/m/faux-svolo/snd-zrn-abox-b1lte.ko.parm"
attendu non "pilote du son à vol_max facultatif" cm "$d"
d=$(fabrique svcap); sed -i '/^vol_cap:/d' "$T/m/faux-svcap/snd-zrn-abox-b1lte.ko.parm"
attendu non "pilote du son sans vol_cap (0.4 : plafond de secours impossible)" cm "$d"
# ztOS 0.5 (bluetooth-05) : le lot Bluetooth d'un BOOT BT=1, tout ou rien,
# chaque module ne dépendant que du lot
# 0.5.3 (BOOT #112) : rfcomm et bnep (de bluetooth), uinput (de rien) en plus
BT_LIST="bluetooth.ko bnep.ko btbcm.ko ecc.ko ecdh_generic.ko hci_uart.ko kpp.ko rfcomm.ko uinput.ko"
avec_bt() {	# avec_bt DOSSIER [SAUF] : ajoute le lot (sauf SAUF), dépendances réelles attendues
	local d=$1 f=${1%.modules} m l
	f=$T/m/faux-${f##*/}
	for m in $BT_LIST; do
		[ "$m" != "${2:-}" ] || continue
		echo "module $m" > "$d/$m"; echo "extra/$m" >> "$d/modules.order"
		cp "$f/brcmfmac.ko.vermagic" "$f/$m.vermagic"
	done
	echo 'ecc,kpp' > "$f/ecdh_generic.ko.depends"; echo 'ecdh_generic,kpp' > "$f/bluetooth.ko.depends"
	echo bluetooth > "$f/btbcm.ko.depends"; echo 'bluetooth,btbcm' > "$f/hci_uart.ko.depends"
	echo bluetooth > "$f/rfcomm.ko.depends"; echo bluetooth > "$f/bnep.ko.depends"
	l=$(cd "$d" && LC_ALL=C ls *.ko | paste -sd' ')
	(cd "$d" && sha256sum $l $IDX_LIST kernel.release kernel.build boot.sha256 > SHA256SUMS)
}
d=$(fabrique bt); avec_bt "$d"
attendu oui "dossier avec le lot Bluetooth (BT=1)" cm "$d"
d=$(fabrique btpart); avec_bt "$d" kpp.ko
attendu non "lot Bluetooth incomplet (kpp.ko manquant)" cm "$d"
d=$(fabrique btseul); echo "module hci_uart.ko" > "$d/hci_uart.ko"; echo extra/hci_uart.ko >> "$d/modules.order"; resomme "$d"
attendu non "hci_uart.ko sans bluetooth.ko" cm "$d"
d=$(fabrique btdep); avec_bt "$d"; echo 'ecdh_generic,kpp,rfkill' > "$T/m/faux-btdep/bluetooth.ko.depends"
attendu non "bluetooth.ko qui dépend d'un module hors du lot (rfkill)" cm "$d"
d=$(fabrique btbcm); avec_bt "$d"; echo bluetooth > "$T/m/faux-btbcm/hci_uart.ko.depends"
attendu non "hci_uart.ko sans btbcm (protocole bcm absent)" cm "$d"
d=$(fabrique btvm); avec_bt "$d"; echo "7.1.0-zboot-b1-wlan SMP preempt" > "$T/m/faux-btvm/btbcm.ko.vermagic"
attendu non "btbcm.ko d'un autre noyau (vermagic)" cm "$d"
# ztOS 0.5.2 (052-max77705-m3) : le lot du vibreur d'un BOOT VIBREUR=1, tout
# ou rien ; max77693-haptic dépend de ff-memless seul, les deux autres de rien
VIB_LIST="ff-memless.ko max77693-haptic.ko pwm-samsung.ko"
avec_vib() {	# avec_vib DOSSIER [SAUF]
	local d=$1 f=${1%.modules} m l
	f=$T/m/faux-${f##*/}
	for m in $VIB_LIST; do
		[ "$m" != "${2:-}" ] || continue
		echo "module $m" > "$d/$m"; echo "extra/$m" >> "$d/modules.order"
		cp "$f/brcmfmac.ko.vermagic" "$f/$m.vermagic"
	done
	echo ff-memless > "$f/max77693-haptic.ko.depends"
	l=$(cd "$d" && LC_ALL=C ls *.ko | paste -sd' ')
	(cd "$d" && sha256sum $l $IDX_LIST kernel.release kernel.build boot.sha256 > SHA256SUMS)
}
d=$(fabrique vib); avec_vib "$d"
attendu oui "dossier avec le lot du vibreur (VIBREUR=1)" cm "$d"
d=$(fabrique vibbt); avec_vib "$d"; avec_bt "$d"
attendu oui "dossier avec le vibreur et le Bluetooth" cm "$d"
d=$(fabrique vibpart); avec_vib "$d" pwm-samsung.ko
attendu non "lot du vibreur incomplet (pwm-samsung.ko manquant)" cm "$d"
d=$(fabrique vibseul); echo "module pwm-samsung.ko" > "$d/pwm-samsung.ko"; echo extra/pwm-samsung.ko >> "$d/modules.order"; resomme "$d"
attendu non "pwm-samsung.ko sans max77693-haptic.ko" cm "$d"
d=$(fabrique vibdep); avec_vib "$d"; echo 'ff-memless,led-class' > "$T/m/faux-vibdep/max77693-haptic.ko.depends"
attendu non "max77693-haptic.ko qui dépend d'un module hors du lot" cm "$d"
d=$(fabrique vibdep0); avec_vib "$d"; : > "$T/m/faux-vibdep0/max77693-haptic.ko.depends"
attendu non "max77693-haptic.ko sans ff-memless" cm "$d"
d=$(fabrique vibpwm); avec_vib "$d"; echo ff-memless > "$T/m/faux-vibpwm/pwm-samsung.ko.depends"
attendu non "pwm-samsung.ko avec une dépendance" cm "$d"
# ztOS 0.4.1 : les index du noyau dans NOM.modules
for i in $IDX_LIST; do
	d=$(fabrique "sans-$i"); rm "$d/$i"; resomme "$d" 2>/dev/null
	attendu non "dossier sans $i" cm "$d"
	d=$(fabrique "vide-$i"); : > "$d/$i"; resomme "$d"
	attendu non "$i vide" cm "$d"
done
d=$(fabrique couvre-idx); grep -v ' modules.order$' "$d/SHA256SUMS" > "$d/S" && mv "$d/S" "$d/SHA256SUMS"
attendu non "SHA256SUMS sans modules.order" cm "$d"
d=$(fabrique ordre-manque); sed -i '/^extra\/panfrost.ko$/d' "$d/modules.order"; resomme "$d"
attendu non "modules.order sans panfrost" cm "$d"
d=$(fabrique ordre-double); echo extra/snd.ko >> "$d/modules.order"; resomme "$d"
attendu non "modules.order avec snd.ko deux fois" cm "$d"
d=$(fabrique ordre-noyau); sed -i 's|^extra/cfg80211.ko$|kernel/net/wireless/cfg80211.ko|' "$d/modules.order"; resomme "$d"
attendu non "modules.order au format de l'arbre (kernel/…), pas tel qu'installé" cm "$d"
d=$(fabrique ordre-o); sed -i 's|^extra/snd.ko$|sound/core/snd.o|' "$d/modules.order"; resomme "$d"
attendu non "modules.order brut de kbuild (.o)" cm "$d"
d=$(fabrique bi-ligne); echo 'rm -rf /' >> "$d/modules.builtin"; resomme "$d"
attendu non "modules.builtin avec une ligne étrangère" cm "$d"
d=$(fabrique bi-extra); echo 'extra/x.ko' >> "$d/modules.builtin"; resomme "$d"
attendu non "modules.builtin hors de kernel/" cm "$d"
d=$(fabrique ordre-melange); tac "$d/modules.order" > "$d/o" && mv "$d/o" "$d/modules.order"; resomme "$d"
attendu oui "modules.order dans un autre ordre : accepté (la liste compte)" cm "$d"
vrai "le pilote déclare vol_cap tel que les contrôles le lisent (MODULE_PARM_DESC, 0644, descend seulement)" bash -c '
	f=$1/kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
	grep -qxF "module_param_cb(vol_cap, &vol_cap_ops, &vol_cap, 0644);" "$f" &&
	grep -qF "MODULE_PARM_DESC(vol_cap, \"a second ceiling of the amps'"'"' volume, 0.125 dB steps, only lowered (-816..vol_cap) until reboot; starts at vol_max\");" "$f" &&
	grep -qxF "	if (vol_cap == VOL_MAX_ABSENT || v < AMP_VOL_MIN || v > vol_cap) {" "$f" &&
	grep -qxF "	WRITE_ONCE(vol_cap, vol_max);	/* ztOS 0.4.1: then only lowered */" "$f" &&
	grep -qF "min3(amp_volume + dsp_vol_boost, vol_max, READ_ONCE(vol_cap))" "$f"' _ "$SRC"
d=$(fabrique sdep); echo 'snd-pcm,snd,i2c-algo-bit,snd-soc-core' > "$T/m/faux-sdep/snd-zrn-abox-b1lte.ko.depends"
attendu non "pilote du son qui dépend d'ASoC (snd-soc-core)" cm "$d"
d=$(fabrique sdep2); echo 'snd,i2c-algo-bit' > "$T/m/faux-sdep2/snd-zrn-abox-b1lte.ko.depends"
attendu non "pilote du son sans snd-pcm" cm "$d"
d=$(fabrique sdep3); echo 'i2c_algo_bit,snd,snd_pcm' > "$T/m/faux-sdep3/snd-zrn-abox-b1lte.ko.depends"
attendu oui "dépendances écrites avec « _ » : mêmes modules, accepté" cm "$d"
d=$(fabrique build); echo "47a" > "$d/kernel.build"; resomme "$d"
attendu non "kernel.build « 47a »" cm "$d"
d=$(fabrique release); echo "7.1-ztos0.4-beyond1lte" > "$d/kernel.release"; resomme "$d"
attendu non "kernel.release « 7.1-ztos0.4-beyond1lte » (version de Linux incomplète)" cm "$d"
d=$(fabrique sansimg); rm "${d%.modules}.img"
attendu non "image BOOT absente" cm "$d"
d=$(fabrique autreimg); banniere "${d%.modules}.img" "Linux version $KR (x13alx@ztos) (gcc) #47 SMP PREEMPT"
attendu non "autre image BOOT à côté (empreinte différente)" cm "$d"
d=$(fabrique kfich); echo "$KR #46" > "${d%.modules}.kernel"
attendu non "NOM.kernel dit #46" cm "$d"
d=$(fabrique kabs); rm "${d%.modules}.kernel"
attendu non "NOM.kernel absent" cm "$d"
d=$(fabrique bann); banniere "${d%.modules}.img" "Linux version $KR (x13alx@ztos) (gcc) #46 SMP PREEMPT"
sha256sum < "${d%.modules}.img" | cut -d' ' -f1 > "$d/boot.sha256"; resomme "$d"
attendu non "image BOOT d'une autre construction (#46), empreinte pourtant à jour" cm "$d"
d=$(fabrique lien); mv "$d" "$T/m/vrai-lien.modules"; ln -s "$T/m/vrai-lien.modules" "$d"
attendu non "dossier qui est un lien" cm "$d"
# le vrai modinfo sur de vrais modules (releves/, hors Git), s'ils sont là :
# le vermagic commence bien par « version espace »
VM=$(ls -d "$SRC"/releves/phase2d/*.wlan-modules 2>/dev/null | head -n 1)
if [ -n "$VM" ] && command -v modinfo >/dev/null; then
	vrai "vrai modinfo, vrais modules (${VM##*/}) : vermagic « kernel.release espace … »" \
		bash -c 'k=$(cat "$1/kernel.release"); for m in "$1"/*.ko; do case $(modinfo -F vermagic "$m") in "$k "*) ;; *) exit 1 ;; esac; done' _ "$VM"
	vrai "vrai modinfo : « dry:1 (default) » de pcie-exynos9820.ko" \
		bash -c 'modinfo -F parm "$1/pcie-exynos9820.ko" | grep -q "^dry:1 (default)"' _ "$VM"
else
	echo "--  (pas de vrais modules ou pas de modinfo : vérification sur de vrais modules sautée)"
fi
vrai "build-b1lte-image.sh : --modules obligatoire, --wlan-modules refusé, contrôle avant l'heure de travail" \
	bash -c 'grep -qF "[ -n \"\$MODS\" ] || die \"--modules DOSSIER obligatoire" "$1" &&
		grep -qF -- "--wlan-modules) echo \"build-b1lte-image: --wlan-modules est remplacé par --modules (ztOS 0.4)\" >&2; exit 2 ;;" "$1" &&
		[ "$(grep -n "controle_modules \"\$MODS\" \"\$ZTOS_KSUFFIX\"" "$1" | cut -d: -f1)" -lt "$(grep -n "^# --- busybox, Arch Linux ARM ---" "$1" | cut -d: -f1)" ]' _ "$BI"
# --partitions obligatoire (décision de x13alx du 2026-12-12) : le vrai script,
# lancé sans root, WORKDIR dans un dossier vide ; il doit s'arrêter en code 2
# avec le message, sans rien écrire, avant toute autre étape.
pas_de_partitions() {	# pas_de_partitions ATTENDU ARGUMENTS… : ATTENDU dans le message
	local w=$T/wd-parts a=$1 c; shift
	rm -rf "${w:?}"; mkdir -p "$w"
	WORKDIR=$w bash "$BI" "$@" >"$T/parts.out" 2>&1; c=$?
	[ "$c" = 2 ] && grep -qF -- "$a" "$T/parts.out" && grep -qF "rien n'est construit" "$T/parts.out" &&
		[ -z "$(ls -A "$w")" ] || { echo "code $c"; cat "$T/parts.out"; return 1; }
}
vrai "build-b1lte-image.sh sans --partitions : arrêt (code 2), rien d'écrit" \
	pas_de_partitions "--partitions est obligatoire" --modules / --media /
vrai "build-b1lte-image.sh sans aucune option : même arrêt" \
	pas_de_partitions "--partitions est obligatoire"
vrai "build-b1lte-image.sh « --partitions » sans valeur : même arrêt" \
	pas_de_partitions "--partitions est obligatoire" --partitions
vrai "build-b1lte-image.sh « --partitions trois » : refusé" \
	pas_de_partitions "reçu : « trois »" --partitions trois
vrai "build-b1lte-image.sh : plus de forme par défaut (PARTS vide, contrôle avant l'heure de travail)" \
	bash -c 'grep -qx "PARTS=" "$1" && ! grep -qE "^PARTS=(une|deux)" "$1" &&
		[ "$(grep -n "^\[ -n \"\$PARTS\" \] ||" "$1" | cut -d: -f1)" -lt "$(grep -n "^# --- busybox, Arch Linux ARM ---" "$1" | cut -d: -f1)" ]' _ "$BI"
if [ "$(id -u)" != 0 ]; then
	vrai "build-b1lte-image.sh --partitions deux : le contrôle des partitions passe (arrêt plus loin, sans root)" \
		bash -c 'w=$2/wd-deux; mkdir -p "$w"; WORKDIR=$w bash "$1" --partitions deux --modules / --media / >"$2/deux.out" 2>&1
			! grep -qF -- "--partitions" "$2/deux.out" && [ -z "$(ls -A "$w")" ]' _ "$BI" "$T"
fi

# ------------------------------------------------------- 4. balises
echo "== 4. balises et contrôles de la racine"
OM=$SRC/devices/samsung-beyond1lte/overlay/etc/os-release
racine() {	# racine NOM : une fausse racine après layer.sh et depmod
	local r=$T/r/$1 m
	mkdir -p "$r/etc/systemd/system" "$r/usr/lib/modules/$KR/extra" "$r/usr/local/sbin" "$r/usr/share/doc" "$r/hors"
	cp "$OM" "$r/etc/os-release"; cp "$OM" "$r/usr/lib/os-release"
	printf '#!/bin/sh\n# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, 0.4: test\n# Part of ztOS @ZTOS_PRETTY@, kernel @ZTOS_KERNEL@\necho ok\n' > "$r/usr/local/sbin/zessai"
	chmod 755 "$r/usr/local/sbin/zessai"
	printf '[Unit]\nDescription=ztOS @ZTOS_VERSION@\n' > "$r/etc/systemd/system/zessai.service"
	# un lien vers un fichier hors des dossiers traités : jamais réécrit
	printf 'balise @ZTOS_PRETTY@ hors\n' > "$r/hors/cible"
	ln -s ../hors/cible "$r/etc/lien-balise"
	for m in $KO_LIST; do echo "module $m" > "$r/usr/lib/modules/$KR/extra/$m"; done
	idx "$r/usr/lib/modules/$KR"
	: > "$r/usr/lib/modules/$KR/modules.dep"
	echo "$r"
}
idx() {	# idx DOSSIER : les trois index (0.4.1), toujours le même contenu
	local m
	for m in $KO_LIST; do echo "extra/$m"; done > "$1/modules.order"
	printf 'kernel/fs/ext4/ext4.ko\n' > "$1/modules.builtin"
	printf 'ext4.license=GPL\000' > "$1/modules.builtin.modinfo"
}
mods() { local d=$T/r/$1.modules m; mkdir -p "$d"; for m in $KO_LIST; do echo "module $m" > "$d/$m"; done; idx "$d"; echo "$d"; }
fx() { bash -c '. "$1/scripts/version.sh"; . "$2"; "${@:3}"' _ "$SRC" "$T/mb.sh" "$@"; }
K47="$KR #47"
r=$(racine bonne)
attendu oui "remplace_balises" fx remplace_balises "$r" "$K47"
vrai "os-release rempli : PRETTY_NAME, VERSION, VERSION_ID, ZTOS_KERNEL" bash -c '
	grep -qx "PRETTY_NAME=\"ztOS $ZTOS_PRETTY\"" "$1/etc/os-release" && grep -qx "VERSION=\"$ZTOS_PRETTY\"" "$1/etc/os-release" &&
	grep -qx "VERSION_ID=\"$ZTOS_VERSION_ID\"" "$1/etc/os-release" && grep -qx "ZTOS_KERNEL=\"$2\"" "$1/etc/os-release" &&
	cmp -s "$1/etc/os-release" "$1/usr/lib/os-release"' _ "$r" "$K47"
vrai "en-tête « Part of ztOS $ZTOS_PRETTY, kernel $K47 », droits 755 gardés" bash -c '
	grep -qx "# Part of ztOS $ZTOS_PRETTY, kernel $2" "$1/usr/local/sbin/zessai" && [ "$(stat -c %a "$1/usr/local/sbin/zessai")" = 755 ] &&
	[ ! -e "$1/usr/local/sbin/zessai.balises" ]' _ "$r" "$K47"
vrai "unité : « ztOS $ZTOS_VERSION »" grep -qx "Description=ztOS $ZTOS_VERSION" "$r/etc/systemd/system/zessai.service"
vrai "lien : ni suivi ni réécrit (la cible garde sa balise)" bash -c '[ -L "$1/etc/lien-balise" ] && grep -q "@ZTOS_PRETTY@" "$1/hors/cible"' _ "$r"
attendu non "controle_balises : la balise derrière le lien (hors des dossiers traités) est trouvée" fx controle_balises "$r"
rm -rf "${r:?}/hors" "$r/etc/lien-balise"
attendu oui "controle_balises : plus aucune balise" fx controle_balises "$r"
attendu oui "controle_osrelease" fx controle_osrelease "$r" "$K47"
attendu non "controle_osrelease : un autre noyau (#46)" fx controle_osrelease "$r" "$KR #46"
attendu oui "controle_noyau : le seul noyau $KR, ses modules" fx controle_noyau "$r" "$KR" "$(mods bonne)"
r=$(racine reste); fx remplace_balises "$r" "$K47"; rm -rf "${r:?}/hors" "$r/etc/lien-balise"
echo "@ZTOS_KERNEL@" > "$r/usr/share/doc/oubli"
attendu non "balise restée dans /usr/share (hors des dossiers traités)" fx controle_balises "$r"
r=$(racine inconnue); fx remplace_balises "$r" "$K47"; rm -rf "${r:?}/hors" "$r/etc/lien-balise"
echo "version @ZTOS_CODENAME@" > "$r/etc/autre"
attendu non "balise inconnue (@ZTOS_CODENAME@), jamais remplacée" fx controle_balises "$r"
r=$(racine dif); fx remplace_balises "$r" "$K47"; echo '# autre' >> "$r/usr/lib/os-release"
attendu non "/usr/lib/os-release différent" fx controle_osrelease "$r" "$K47"
r=$(racine lienos); fx remplace_balises "$r" "$K47"; rm "$r/etc/os-release"; ln -s ../usr/lib/os-release "$r/etc/os-release"
attendu non "/etc/os-release est un lien" fx controle_osrelease "$r" "$K47"
r=$(racine sans); attendu non "os-release jamais rempli (balises)" fx controle_osrelease "$r" "$K47"
r=$(racine deuxk); fx remplace_balises "$r" "$K47"; echo 'ZTOS_KERNEL="autre"' >> "$r/etc/os-release"; cp "$r/etc/os-release" "$r/usr/lib/os-release"
attendu non "deux lignes ZTOS_KERNEL" fx controle_osrelease "$r" "$K47"
r=$(racine deuxnoyaux); mkdir -p "$r/usr/lib/modules/7.1.0-zboot-b1-wlan/extra"
attendu non "un second dossier de modules (ancien noyau)" fx controle_noyau "$r" "$KR" "$(mods deuxnoyaux)"
r=$(racine modch); echo "autre" > "$r/usr/lib/modules/$KR/extra/brcmfmac.ko"
attendu non "un module différent de celui du dossier" fx controle_noyau "$r" "$KR" "$(mods modch)"
r=$(racine modmanque); rm "$r/usr/lib/modules/$KR/extra/cfg80211.ko"
attendu non "un module manquant" fx controle_noyau "$r" "$KR" "$(mods modmanque)"
r=$(racine modtrop); echo x > "$r/usr/lib/modules/$KR/extra/autre.ko"
attendu non "un module en trop" fx controle_noyau "$r" "$KR" "$(mods modtrop)"
attendu non "noyau demandé autre que celui de la racine" fx controle_noyau "$(racine autre)" 7.1.0-ztos0.6-beyond1lte "$(mods autre)"
# ztOS 0.4.1 : les index dans la racine, ceux du dossier
for i in $IDX_LIST; do
	r=$(racine "sans-$i"); rm "$r/usr/lib/modules/$KR/$i"
	attendu non "$i absent de la racine" fx controle_noyau "$r" "$KR" "$(mods "sans-$i")"
	r=$(racine "ch-$i"); echo autre >> "$r/usr/lib/modules/$KR/$i"
	attendu non "$i de la racine différent de celui du dossier" fx controle_noyau "$r" "$KR" "$(mods "ch-$i")"
done
r=$(racine idxlien); d=$(mods idxlien); rm "$r/usr/lib/modules/$KR/modules.builtin"; ln -s "$d/modules.builtin" "$r/usr/lib/modules/$KR/modules.builtin"
attendu non "modules.builtin en lien (même contenu)" fx controle_noyau "$r" "$KR" "$d"
vrai "build-b1lte-image.sh : les index posés avant depmod, dans le dossier du noyau" bash -c '
	a=$(grep -nxF "for m in \$MODS_IDX; do install -m644 \"\$MODS/\$m\" \"\$R/usr/lib/modules/\$MOD_KREL/\"; done" "$1" | cut -d: -f1)
	b=$(grep -n "^ch depmod -a \"\$MOD_KREL\"" "$1" | cut -d: -f1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$BI"
vrai "build-boot-b1lte.sh : modules.builtin(.modinfo) du noyau, modules.order écrit, les trois dans SHA256SUMS" bash -c '
	grep -qxF "	for f in modules.builtin modules.builtin.modinfo; do" "$1" &&
	grep -qxF "		cp \"\$SRC/\$KOUT/\$f\" \"\$WM/\"" "$1" &&
	grep -qxF "	for m in \$ROOT_MODS; do echo \"extra/\$m\"; done > \"\$WM/modules.order\"" "$1" &&
	grep -qxF "	(cd \"\$WM\" && sha256sum \$ROOT_MODS \$KIDX kernel.release kernel.build boot.sha256 > SHA256SUMS && cat SHA256SUMS)" "$1"' _ "$SRC/scripts/build-boot-b1lte.sh"
vrai "les deux listes de modules sont les mêmes (build-boot ROOT_MODS et MODS_KO de l'image)" bash -c '
	. <(grep -E "^\s*(WLAN_MODS|GPU_MODS|SON_MODS)=" "$1" | sed "s/^\s*//")
	a=$(tr " " "\n" <<<"$WLAN_MODS $GPU_MODS $SON_MODS" | grep . | LC_ALL=C sort | tr "\n" " ")
	. <(grep "^MODS_KO=" "$2"); [ "$a" = "$MODS_KO " ]' _ "$SRC/scripts/build-boot-b1lte.sh" "$BI"
vrai "build-b1lte-image.sh : remplace_balises après depmod ; contrôles noyau, os-release, balises avant l'image" bash -c '
	l() { grep -n "$1" "$2" | head -n 1 | cut -d: -f1; }
	a=$(l "^remplace_balises \"\$R\" \"\$MOD_KERNEL\"" "$1"); b=$(l "^ch depmod -a \"\$MOD_KREL\"" "$1")
	c=$(l "^controle_noyau \"\$R\" \"\$MOD_KREL\" \"\$MODS\"" "$1"); d=$(l "^controle_osrelease \"\$R\" \"\$MOD_KERNEL\"" "$1")
	e=$(l "^controle_balises \"\$R\"" "$1"); f=$(l "^mke2fs " "$1")
	[ -n "$a" ] && [ -n "$c" ] && [ -n "$d" ] && [ -n "$e" ] && [ "$b" -lt "$a" ] && [ "$a" -lt "$c" ] && [ "$c" -lt "$f" ] && [ "$d" -lt "$f" ] && [ "$e" -lt "$f" ]' _ "$BI"
vrai "build-b1lte-image.sh : syntaxe" bash -n "$BI"

# ------------------------------------------------------- 5. versions en dur
echo "== 5. plus aucune version écrite en dur (lignes de code, hors commentaires)"
for f in scripts/build-boot-b1lte.sh scripts/build-b1lte-image.sh devices/samsung-beyond1lte/layer.sh scripts/test-zwlan-b1lte.sh \
		devices/samsung-beyond1lte/overlay/etc/os-release; do
	vrai "$f : ni 7.1.0-zboot, ni zboot-b1, ni « 0.3 alpha » / 0.3-alpha / 0.4 en dur" \
		bash -c '! grep -v "^[[:space:]]*#" "$1" | grep -nE "zboot-b1|7\.1\.0-z|0\.[34][ -]alpha|\"0\.[34]\""' _ "$SRC/$f"
done
vrai "test-zwlan-b1lte.sh : la version du noyau vient de version.sh" \
	bash -c 'grep -qx "KREL=7.1.0\$ZTOS_KSUFFIX" "$1" && grep -qx ". scripts/version.sh || exit 1" "$1"' _ "$SRC/scripts/test-zwlan-b1lte.sh"
# 2026-12-13 (décision de x13alx, numéro à une seule source) : dans tout ce qui
# construit l'image et la contrôle, aucune version ni aucun suffixe de noyau en
# dur, hors commentaires : ni « ztos0.x », ni '0.5.2…' entre guillemets, ni =0.5.2
RE_DUR="ztos-?0\.[0-9]|['\"]0\.[0-9]+(\.[0-9]+){1,3}(-[a-z0-9]+)?['\"]|=0\.[0-9]+\.[0-9]+"
for f in scripts/build-boot-b1lte.sh scripts/build-b1lte-image.sh devices/samsung-beyond1lte/layer.sh \
		scripts/controle-installation-b1lte.sh scripts/verdict-052-systeme.ps1 scripts/telephone/verdict-052-systeme.sh \
		scripts/publier-vitrine.sh $(cd "$SRC" && git ls-files devices/samsung-beyond1lte/overlay devices/samsung-beyond1lte/overlay-son |
			grep -vE '\.(png|jpg|svg|wav|ogg)$'); do
	vrai "$f : aucune version en dur" bash -c '! grep -v "^[[:space:]]*#" "$1" | grep -nE "$2"' _ "$SRC/$f" "$RE_DUR"
done
vrai "verdict-052-systeme.ps1 : version et BOOT attendus lus dans VERSION (ZTOS_VERSION, ZTOS_STAGE, ZTOS_BOOT)" \
	bash -c 'grep -qF "[string]\$Version = '"''"'," "$1" && grep -qF "[int]\$Boot = 0," "$1" &&
		grep -qF "Join-Path \$racine '"'VERSION'"'" "$1" && grep -qF "\$vf['"'ZTOS_BOOT'"']" "$1"' _ "$SRC/scripts/verdict-052-systeme.ps1"
vrai "build-b1lte-image.sh : l'image refuse les modules d'un autre BOOT que ZTOS_BOOT" \
	bash -c 'grep -qF "[ \"\$MOD_BUILD\" = \"\$ZTOS_BOOT\" ] || die" "$1" && grep -qF "VERSION sans ZTOS_BOOT" "$1"' _ "$SRC/scripts/build-b1lte-image.sh"
vrai "controle-installation-b1lte.sh : le BOOT de l'image est ZTOS_BOOT" \
	bash -c 'grep -qF "[ \"\$N\" = \"\$ZTOS_BOOT\" ] ||" "$1"' _ "$SRC/scripts/controle-installation-b1lte.sh"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
