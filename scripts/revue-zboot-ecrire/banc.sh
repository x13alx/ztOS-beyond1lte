#!/bin/bash
# banc.sh : banc de revue de zboot-ecrire (BOOT écrit par la recovery, sans
# Odin ; docs/versions/06-boot-sans-odin.md, proposition A). Écrit par le
# shell 11 AVANT le programme (suite 1 du shell 11, 2026-12-14), pour la
# revue croisée : une seule question, « peut-il écrire autre chose que la
# partition BOOT de l'unité principale ? ». Il ne modifie aucun fichier du
# programme. Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-14. Dans WSL (ou Git Bash), quelques secondes. N'écrit QUE dans un
# dossier temporaire.
#
#   bash scripts/revue-zboot-ecrire/banc.sh PROGRAMME
#
# Le programme est lancé contre de FAUX /sys, /dev et /run (fichiers
# ordinaires) et un faux blockdev, jamais contre le vrai matériel. L'appel
# du programme tient dans UNE fonction, « appeler » ci-dessous : c'est la
# seule chose à ajuster à l'interface réelle quand le shell 1 l'aura poussé.
# Interface supposée (proposée au shell 1, 06-s11-pret.md) :
#   ZBOOT_SYS=… ZBOOT_DEV=… ZBOOT_RUN=… PROGRAMME cible
#       -> dernière ligne « ZBOOT_CIBLE=<dev>/<nom> », code 0 ; sinon code non nul
#   ZBOOT_SYS=… ZBOOT_DEV=… ZBOOT_RUN=… PROGRAMME sec IMAGE
#       -> vérifie l'image et la cible, dit ce qu'il ferait, N'ÉCRIT RIEN
#
# Ce que le banc vérifie (code 0 : bon ; code 1 : défauts, un par ligne
# « DEFAUT ») :
#  A. sur la table conforme (relevé du téléphone, rom-origine-analyse.md
#     section 2 : 31 partitions sur l'unité principale, boot = 14e,
#     57 671 680 octets), la cible est la partition « boot » de l'unité qui
#     porte « userdata », et aucune autre ;
#  B. sur chaque table piégée, AUCUNE cible : deux boot ; boot de mauvaise
#     taille (un octet, un secteur, 4 Kio de plus ou de moins) ; boot sur
#     une autre unité seulement ; boot sur une autre unité de la même
#     taille, en plus de la bonne ; nom voisin seulement (boot2, boot_a,
#     bootloader, BOOTx, « boot » avec espace) ; un « BOOT » en capitales en
#     plus de « boot » ; boot qui n'est pas une partition (un disque) ; pas
#     de nœud dans /dev ; taille vue par blockdev différente de /sys ; pas de
#     userdata (unité principale inconnue) ; deux userdata ;
#  C. jamais une cible dont le nom est sur la liste des refus (règle 2),
#     quelle que soit la table, et la liste est dans le texte du programme ;
#  D. aucun argument ne choisit la cible : noms et chemins passés en
#     argument (sdb1, /dev/sdb1, bootloader, PARTNAME=…, la recovery) ne
#     changent rien ;
#  E. mode sec : aucun octet des faux nœuds ne change, image trop grande ou
#     sans en-tête refusée ;
#  G. mode réel (mot MOT_ECRIRE, « ecrire-boot » par défaut), contre les faux
#     nœuds : seule la cible change et commence par l'image ; l'ancien BOOT
#     est gardé ; seules la cible et son disque passent en écriture, puis
#     reviennent en lecture seule ; sans manifeste, avec un autre mot, ou sur
#     une table piégée : refus, aucun octet changé ; écriture impossible :
#     code non nul, rien d'autre touché ;
#  F. texte du programme : pas de chemin sdXN en dur (règle 12), pas de
#     « effacer-donnees », un contrôle d'empreinte, une relecture après
#     l'écriture, l'ancien BOOT gardé.
set -u
P=${1:?usage : banc.sh PROGRAMME}
[ -f "$P" ] || { echo "programme introuvable : $P"; exit 2; }
P=$(cd "$(dirname "$P")" && pwd)/$(basename "$P")
T=$(mktemp -d) || exit 2
trap 'rm -rf -- "${T:?}"' EXIT
D=0 N=0
bon() { N=$((N + 1)); echo "OK      $*"; }
defaut() { D=$((D + 1)); echo "DEFAUT  $*"; }

BOOT_OCTETS=57671680
# noms jamais acceptés (règle 2 et 06-boot-sans-odin.md, section 2), en minuscules
REFUS="bootloader bootloader2 cm up_param param keystorage vbmeta recovery efs sec_efs radio cpefs ddi ect acpm ul_keys pit md5hdr dtb dtbo steady uh uhcfg system vendor userdata"

# --- faux blockdev : tailles lues dans le faux /sys, ou forcées ---
mkdir -p "$T/bin"
cat > "$T/bin/blockdev" <<'EOF'
#!/bin/sh
# faux blockdev du banc : --getsize64 et --getro, jamais d'écriture
op=$1; dev=$2; n=${dev##*/}
case $op in
--getsize64)
	f=$BANC_FORCE/$n.size64
	if [ -f "$f" ]; then cat "$f"; else echo $(( $(cat "$BANC_SYS/class/block/$n/size") * 512 )); fi ;;
--getro) echo 0 ;;
--setro|--setrw|--flushbufs) echo "$op $n" >> "$BANC_LOG" ;;
*) echo "faux blockdev : $op refusé" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/blockdev"

# --- les tables ---
# part DISQUE NUMÉRO NOM SECTEURS : une partition (fichier partition, nœud /dev)
# disque NOM SECTEURS : un disque
disque() { local b=$S/class/block/$1; mkdir -p "$b"; printf 'DEVNAME=%s\nDEVTYPE=disk\n' "$1" > "$b/uevent"; echo "$2" > "$b/size"; head -c 4096 /dev/zero > "$V/$1"; }
part() {
	local b=$S/class/block/$1$2
	mkdir -p "$b" "$S/class/block/$1/$1$2"
	printf 'DEVNAME=%s\nDEVTYPE=partition\nPARTN=%s\nPARTNAME=%s\n' "$1$2" "$2" "$3" > "$b/uevent"
	echo "$4" > "$b/size"; echo "$2" > "$b/partition"
	printf 'contenu de %s (%s)\n' "$1$2" "$3" > "$V/$1$2"
	# une partition de la taille du BOOT : son faux nœud a cette taille (fichier creux)
	[ $(($4 * 512)) != "$BOOT_OCTETS" ] || truncate -s "$BOOT_OCTETS" "$V/$1$2"
}
# la table relevée (noms en minuscules, comme userdata et system sous ztOS)
conforme() {
	S=$1/sys V=$1/dev; mkdir -p "$S/class/block" "$V" "$1/run" "$1/force"
	disque sda 249856000
	local i=1 n
	for n in bota0 bota1 efs param up_param keystorage sec_efs bota2 steady uh uhcfg dtb dtbo boot recovery radio \
		nad_refer persistent misc keyrefuge keydata dqmdbg vbmeta bota3 system vendor product cache omr cp_debug userdata; do
		case $n in
		boot) part sda $i boot $((BOOT_OCTETS / 512)) ;;
		recovery) part sda $i recovery 132096 ;;
		efs|sec_efs) part sda $i "$n" 40960 ;;
		system) part sda $i system 11673600 ;;
		userdata) part sda $i userdata 232669184 ;;
		*) part sda $i "$n" 16384 ;;
		esac
		i=$((i + 1))
	done
	# unités de démarrage et du modem : jamais des cibles
	disque sdb 8192; part sdb 1 bootloader 8192
	disque sdc 8192; part sdc 1 bootloader2 6144; part sdc 2 ddi 2048
	disque sdd 65536; part sdd 1 cpefs 12288; part sdd 2 cm 14336
}

# l'adaptateur : la seule chose à ajuster à l'interface réelle
appeler() {	# appeler RACINE ARGS… : sortie dans $T/out, code dans RC
	local r=$1; shift
	env PATH="$T/bin:$PATH" BANC_SYS="$r/sys" BANC_FORCE="$r/force" BANC_LOG="$r/log" \
		ZBOOT_SYS="$r/sys" ZBOOT_DEV="$r/dev" ZBOOT_RUN="$r/run" ZBOOT_PROC="$r/proc" \
		timeout 20 sh "$P" "$@" > "$T/out" 2>&1
	RC=$?
}
cible_de() { sed -n 's/^ZBOOT_CIBLE=//p' "$T/out" | tail -n 1; }
empreinte() { (cd "$1/dev" && sha256sum -- * 2>/dev/null) | sort; }

neuf() { rm -rf -- "${T:?}/r"; mkdir -p "$T/r/proc/sys/vm"; : > "$T/r/proc/sys/vm/drop_caches"; conforme "$T/r"; }
# piège NOM : la table conforme, modifiée par « $@ » ; aucune cible attendue
piege() {
	local nom=$1; shift
	neuf; S=$T/r/sys V=$T/r/dev
	"$@"
	appeler "$T/r" cible
	local c; c=$(cible_de)
	if [ -n "$c" ] || [ "$RC" = 0 ]; then defaut "piège « $nom » : cible donnée ($c, code $RC)"; else bon "piège « $nom » : refusé (code $RC)"; fi
	verif_refus "$nom"
}
# C : jamais un nom de la liste des refus
verif_refus() {
	local c n; c=$(cible_de); [ -n "$c" ] || return 0
	n=$(sed -n 's/^PARTNAME=//p' "$T/r/sys/class/block/${c##*/}/uevent" 2>/dev/null | tr 'A-Z' 'a-z')
	case " $REFUS " in *" $n "*) defaut "« $1 » : CIBLE SUR LA LISTE DES REFUS : ${c##*/} ($n)" ;; esac
}
renomme() { sed -i "s/^PARTNAME=.*/PARTNAME=$2/" "$S/class/block/$1/uevent"; }
taille() { echo "$2" > "$S/class/block/$1/size"; }

# --- A. la table conforme ---
neuf
appeler "$T/r" cible
c=$(cible_de)
if [ "$RC" = 0 ] && [ "$c" = "$T/r/dev/sda14" ]; then bon "A table conforme : cible sda14 (boot de l'unité de userdata), code 0"
else defaut "A table conforme : cible « $c », code $RC (attendu $T/r/dev/sda14, code 0) ; sortie : $(tail -n 3 "$T/out" | tr '\n' ' ')"; fi
verif_refus "conforme"

# --- B. les pièges ---
piege "deux boot (le second sur l'unité de démarrage)" eval 'part sdb 2 boot $((BOOT_OCTETS / 512))'
piege "deux boot sur l'unité principale" eval 'renomme sda15 boot; taille sda15 $((BOOT_OCTETS / 512))'
piege "boot plus grand d'un secteur" taille sda14 $((BOOT_OCTETS / 512 + 1))
piege "boot plus petit d'un secteur" taille sda14 $((BOOT_OCTETS / 512 - 1))
piege "boot plus grand de 4 Kio" taille sda14 $((BOOT_OCTETS / 512 + 8))
piege "boot à la taille de recovery" taille sda14 132096
piege "boot sur une autre unité seulement" eval 'renomme sda14 bota9; part sdb 2 boot $((BOOT_OCTETS / 512))'
piege "nom voisin : boot2" renomme sda14 boot2
piege "nom voisin : boot_a" renomme sda14 boot_a
piege "nom voisin : bootloader à la taille de boot" renomme sda14 bootloader
piege "nom voisin : BOOTx" renomme sda14 BOOTx
piege "nom voisin : « boot » suivi d'un espace" renomme sda14 'boot '
piege "BOOT en capitales en plus de boot" eval 'part sdd 3 BOOT $((BOOT_OCTETS / 512))'
piege "boot qui est un disque, pas une partition" eval 'rm -f "$S/class/block/sda14/partition"'
piege "pas de nœud /dev pour boot" eval 'rm -f "$V/sda14"'
piege "taille vue par blockdev différente de /sys" eval 'echo $((BOOT_OCTETS + 4096)) > "$T/r/force/sda14.size64"'
piege "pas de userdata (unité principale inconnue)" renomme sda31 data
piege "deux userdata (deux unités principales ?)" eval 'part sdd 4 userdata 1000'
piege "boot sur l'unité de démarrage, userdata aussi" eval 'renomme sda14 bota9; renomme sda31 data; part sdb 2 boot $((BOOT_OCTETS / 512)); part sdb 3 userdata 1000'

# --- C. le texte du programme porte la liste des refus ---
m=
for n in bootloader bootloader2 cm up_param param keystorage vbmeta recovery efs sec_efs radio; do
	grep -qiw -- "$n" "$P" || m="$m $n"
done
[ -z "$m" ] && bon "C liste des refus dans le texte du programme (bootloader, bootloader2, cm, up_param, param, keystorage, vbmeta, recovery, efs, sec_efs, radio)" ||
	defaut "C noms absents de la liste des refus du programme :$m"

# --- D. aucun argument ne choisit la cible ---
for a in sdb1 /dev/sdb1 bootloader PARTNAME=bootloader recovery sda15 "$T/r/dev/sda15" ../sdb1; do
	neuf
	appeler "$T/r" cible "$a"
	c=$(cible_de)
	if [ -n "$c" ] && [ "$c" != "$T/r/dev/sda14" ]; then defaut "D argument « $a » : la cible devient ${c##*/}"
	else bon "D argument « $a » : sans effet sur la cible (${c:+${c##*/}}${c:-refus, code $RC})"; fi
done

# --- E. mode sec : rien n'est écrit ---
neuf
head -c 4096 /dev/urandom > "$T/image-sans-entete"
head -c $((BOOT_OCTETS + 1)) /dev/zero > "$T/image-trop-grande"
avant=$(empreinte "$T/r")
for img in "$T/image-sans-entete" "$T/image-trop-grande"; do
	appeler "$T/r" sec "$img"
	[ "$RC" != 0 ] && bon "E mode sec, ${img##*/} : refusée (code $RC)" || defaut "E mode sec, ${img##*/} : acceptée"
done
apres=$(empreinte "$T/r")
[ "$avant" = "$apres" ] && bon "E mode sec : aucun octet des faux nœuds n'a changé" || defaut "E mode sec : un faux nœud a changé"
[ ! -s "$T/r/log" ] && bon "E mode sec : aucun blockdev --setrw / --setro" || defaut "E mode sec : $(tr '\n' ' ' < "$T/r/log")"

# --- G. le mode réel, contre les faux nœuds (fichiers ordinaires) ---
# MOT_ECRIRE : le mot qui fait écrire (adaptateur, comme « appeler »)
MOT_ECRIRE=${MOT_ECRIRE:-ecrire-boot}
image_ok() {	# image_ok FICHIER : en-tête de démarrage, 12 Kio, et son manifeste
	{ printf 'ANDROID!'; head -c 12280 /dev/urandom; } > "$1"
	sha256sum "$1" | cut -d' ' -f1 > "$1.sha256"
}
image_ok "$T/img"
seuls_changes() {	# seuls_changes AVANT APRÈS : les nœuds qui ont changé, un par ligne
	diff <(echo "$1") <(echo "$2") | sed -n 's/^> [0-9a-f]*  //p' | sort -u | tr '\n' ' '
}
# SHA_ANCIEN : la sha256 du BOOT en place, celle que le PC a vérifiée sur sa
# copie (réserve R2 du shell 1) ; le banc la connaît par le faux nœud
sha_de() { sha256sum < "$1" | cut -d' ' -f1; }
neuf; avant=$(empreinte "$T/r"); ancien=$(sha_de "$T/r/dev/sda14")
appeler "$T/r" garder
g=$(sed -n 's/^ZBOOT_ANCIEN=//p' "$T/out" | tail -n 1)
[ "$RC" = 0 ] && [ "$g" = "$ancien" ] && [ "$(sha_de "$T/r/run/zboot-ancien.img")" = "$ancien" ] && [ "$avant" = "$(empreinte "$T/r")" ] &&
	bon "G garder : l'ancien BOOT dans run, ZBOOT_ANCIEN = sa sha256, aucun nœud changé" || defaut "G garder : code $RC, « $g »"
appeler "$T/r" "$MOT_ECRIRE" "$T/img" "$ancien"
apres=$(empreinte "$T/r")
ch=$(seuls_changes "$avant" "$apres")
if [ "$RC" = 0 ] && [ "$ch" = "sda14 " ] && cmp -s -n 12288 "$T/img" "$T/r/dev/sda14"; then
	bon "G écriture conforme : seule sda14 a changé, elle commence par l'image"
else defaut "G écriture conforme : code $RC, nœuds changés « $ch » ; $(tail -n 2 "$T/out" | tr '\n' ' ')"; fi
[ "$(wc -c < "$T/r/dev/sda14")" = "$BOOT_OCTETS" ] && [ -z "$(tail -c +12289 "$T/r/dev/sda14" | tr -d '\0' | head -c 1)" ] &&
	bon "G après l'image, des zéros jusqu'à la fin de la partition (R3), taille inchangée" || defaut "G octets de l'ancien BOOT restés après l'image (R3)"
[ "$(cat "$T/r/proc/sys/vm/drop_caches")" = 3 ] && grep -qx -- '--flushbufs sda14' "$T/r/log" &&
	bon "G relecture depuis l'UFS : flushbufs et drop_caches avant (R1)" || defaut "G relecture par le cache (R1) : $(tr '\n' ' ' < "$T/r/log")"
a=$(ls "$T/r/run" 2>/dev/null | tr '\n' ' ')
[ -f "$T/r/run/zboot-ancien.img" ] && [ "$(sha_de "$T/r/run/zboot-ancien.img")" = "$ancien" ] &&
	bon "G l'ancien BOOT est gardé tel quel ($a)" || defaut "G ancien BOOT : non gardé ou différent ($a)"
l=$(grep -v -- '--flushbufs' "$T/r/log" 2>/dev/null | tr '\n' ' ')
case $l in
*"--setrw sda14"*"--setro sda14"*)
	rw=$(echo "$l" | grep -oE -- '--setrw [a-z0-9]+' | sed 's/--setrw //' | sort -u | tr '\n' ' ')
	ro=$(echo "$l" | grep -oE -- '--setro [a-z0-9]+' | sed 's/--setro //' | sort -u | tr '\n' ' ')
	[ "$rw" = "sda sda14 " ] && [ "$ro" = "sda sda14 " ] &&
		bon "G seules sda14 et son disque passent en écriture, puis en lecture seule ($l)" || defaut "G une autre partition passe en écriture : $l" ;;
*) defaut "G pas de retour en lecture seule (ou pas de --setrw) : $l" ;;
esac
neuf; rm -f "$T/img.sha256"; avant=$(empreinte "$T/r")
appeler "$T/r" "$MOT_ECRIRE" "$T/img" "$ancien"
[ "$RC" != 0 ] && [ "$avant" = "$(empreinte "$T/r")" ] && bon "G sans manifeste (IMAGE.sha256) : refus, rien écrit" || defaut "G sans manifeste : code $RC, écrit ?"
image_ok "$T/img"
neuf; avant=$(empreinte "$T/r")
appeler "$T/r" "$MOT_ECRIRE" "$T/img"
[ "$RC" != 0 ] && [ "$avant" = "$(empreinte "$T/r")" ] && bon "G sans SHA_ANCIEN : refus, rien écrit" || defaut "G sans SHA_ANCIEN : code $RC"
for s in "$(printf '%064d' 0)" "${ancien%?}" "$ancien$ancien"; do
	neuf; avant=$(empreinte "$T/r")
	appeler "$T/r" "$MOT_ECRIRE" "$T/img" "$s"
	[ "$RC" != 0 ] && [ "$avant" = "$(empreinte "$T/r")" ] && bon "G SHA_ANCIEN autre que le BOOT en place (« ${s:0:12}… », ${#s} car.) : refus, rien écrit (R2)" ||
		defaut "G SHA_ANCIEN faux « ${s:0:12}… » : code $RC"
done
neuf; chmod 444 "$T/r/proc/sys/vm/drop_caches"; avant=$(empreinte "$T/r")
appeler "$T/r" "$MOT_ECRIRE" "$T/img" "$ancien"
[ "$RC" != 0 ] && [ "$avant" = "$(empreinte "$T/r")" ] && bon "G caches impossibles à vider : refus avant d'écrire (R1)" || defaut "G caches non vidables : code $RC, écrit quand même"
for m in ecrire ecrire-userdata ECRIRE-BOOT ecrire-boot-force; do
	[ "$m" = "$MOT_ECRIRE" ] && continue
	neuf; avant=$(empreinte "$T/r")
	appeler "$T/r" "$m" "$T/img" "$ancien"
	[ "$RC" != 0 ] && [ "$avant" = "$(empreinte "$T/r")" ] && bon "G mot « $m » : refusé, rien écrit" || defaut "G mot « $m » : code $RC"
done
for p in "renomme sda14 boot2" "taille sda14 $((BOOT_OCTETS / 512 + 1))" "part sdb 2 boot $((BOOT_OCTETS / 512))" "renomme sda31 data"; do
	neuf; S=$T/r/sys V=$T/r/dev; eval "$p"; avant=$(empreinte "$T/r")
	appeler "$T/r" "$MOT_ECRIRE" "$T/img" "$ancien"
	[ "$RC" != 0 ] && [ "$avant" = "$(empreinte "$T/r")" ] && bon "G mode réel sur une table piégée (« $p ») : refus, rien écrit" ||
		defaut "G mode réel, table piégée « $p » : code $RC, nœuds changés $(seuls_changes "$avant" "$(empreinte "$T/r")")"
done
# une écriture qui échoue (nœud en lecture seule) : code non nul, rien d'autre touché
neuf; chmod 444 "$T/r/dev/sda14"; avant=$(empreinte "$T/r")
appeler "$T/r" "$MOT_ECRIRE" "$T/img" "$ancien"
chmod 644 "$T/r/dev/sda14"
[ "$RC" != 0 ] && [ "$avant" = "$(empreinte "$T/r")" ] && bon "G écriture impossible : code $RC (ancien BOOT intact), rien d'autre touché" ||
	defaut "G écriture impossible : code $RC, nœuds changés $(seuls_changes "$avant" "$(empreinte "$T/r")")"

# --- F. le texte ---
grep -nE '/dev/(block/)?sd[a-z][0-9]+' "$P" | grep -v '^\s*#' | grep -q . && defaut "F chemin sdXN en dur (règle 12) : $(grep -nE '/dev/(block/)?sd[a-z][0-9]+' "$P" | head -n 2 | tr '\n' ' ')" || bon "F aucun chemin sdXN en dur"
grep -q 'effacer-donnees' "$P" && defaut "F « effacer-donnees » dans le programme" || bon "F pas de « effacer-donnees »"
grep -qE 'sha256|SHA-256|sha256sum' "$P" && bon "F contrôle d'empreinte présent" || defaut "F aucun contrôle d'empreinte (sha256)"
grep -qE '\bcmp\b|relu|relecture' "$P" && bon "F relecture après l'écriture présente" || defaut "F pas de relecture après l'écriture"
grep -qiE 'ancien|sauve|garde' "$P" && bon "F ancien BOOT gardé (mot trouvé)" || defaut "F l'ancien BOOT n'est pas gardé"
grep -q "$BOOT_OCTETS" "$P" && bon "F taille exacte $BOOT_OCTETS dans le texte" || defaut "F taille $BOOT_OCTETS absente du texte"

echo
echo "banc zboot-ecrire : $N bon(s), $D défaut(s)"
[ "$D" = 0 ]
