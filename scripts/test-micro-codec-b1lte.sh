#!/bin/bash
# test-micro-codec-b1lte.sh : micro.sh face au codec.on de l'image 0.5.2, à vide
# (2026-12-11, branche micro-052). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic).
#
#   bash scripts/test-micro-codec-b1lte.sh      (WSL, quelques secondes)
#
# Une fausse racine (MICRO_R) ; doublures dans le PATH : sudo (note puis passe la
# commande), zacpm-b1lte (le mode suit les fichiers codec.* comme le vrai :
# off, puis on, puis read, sinon dry), journalctl (vide). On vérifie M1 (lecture
# de LDO18M) et les gardes de « lire » et « on » ; rien de plus.
#   a  0.5.1, aucun codec.*          : M1 en mode read, codec.read posé puis retiré
#   b  0.5.1, codec.on laissé         : ARRET, codec.on laissé tel quel (comme avant)
#   c  0.5.2, codec.on de l'image     : M1 en mode on, codec.on gardé, jamais retiré
#   d  0.5.2, codec.on en lien        : pas celui de l'image : ARRET
#   e  0.5.2, codec.on et codec.off   : ARRET, rien n'est lu
#   f  0.5.2, « lire » : la garde accepte le codec.on de l'image (mode on attendu)
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
S=$SRC/scripts/seance-materiel-05/micro.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-micro-codec.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
NOK=0 NKO=0
chk() { if eval "$2"; then NOK=$((NOK + 1)); echo "OK  $1"; else NKO=$((NKO + 1)); echo "KO  $1"; sed 's/^/      /' "$T/$3/sortie" | tail -n 12; fi; }
mkdir -p "$T/bin"
cat > "$T/bin/sudo" <<'EOF'
#!/bin/bash
[ "$1" = -v ] && exit 0
echo "sudo $*" >> "$ZC/appels"; exec "$@"
EOF
cat > "$T/bin/zacpm-b1lte" <<'EOF'
#!/bin/bash
Z=$ZC/r/etc/ztos
if [ -e "$Z/codec.off" ]; then m=off; elif [ -e "$Z/codec.on" ]; then m=on; elif [ -e "$Z/codec.read" ]; then m=read; else m=dry; fi
echo "zacpm $* ($m)" >> "$ZC/appels"
case $2 in
mode) echo "$m" ;;
etat)
	case $m in
	off) echo "codec coupe : rien n'est lu ni ecrit"; exit 4 ;;
	dry) echo "zacpm[dry]: CODEC SIMULATION : aucun acces materiel" ;;
	read) echo "zacpm[read]: CODEC LECTURE" ;;
	on) echo "zacpm[on]: CODEC ECRITURE" ;;
	esac
	echo "zacpm[$m]: LDO17M (0x56, ldo17) : lu 0xec (vsel 44, bits 7:6 = 3)"
	echo "zacpm[$m]: LDO18M (0x57, ldo18) : lu 0x28 (vsel 40, bits 7:6 = 0)"
	echo "zacpm[$m]: LDO18M ETEINT" ;;
*) exit 2 ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' > "$T/bin/journalctl"
chmod +x "$T/bin/"*

# cas NOM VERSION ETAPE [fichiers codec.* à poser, « lien » pour un lien]
cas() {
	local n=$1 v=$2 e=$3 f d=$T/$1; shift 3
	export ZC=$d
	mkdir -p "$d/home" "$d/r/etc/ztos" "$d/r/usr/lib" "$d/r/sys/module/snd_zrn_abox_b1lte/parameters"
	echo "VERSION_ID=\"$v\"" > "$d/r/usr/lib/os-release"
	echo 3 > "$d/r/sys/module/snd_zrn_abox_b1lte/parameters/mic_mode"
	[ "$e" != lire ] || echo 1 > "$d/r/sys/module/snd_zrn_abox_b1lte/parameters/mic_mode"
	echo 'up=0 mic=0 id=ffff' > "$d/r/sys/module/snd_zrn_abox_b1lte/parameters/codec_state"
	for f in "$@"; do
		if [ "$f" = lien ]; then ln -s /dev/null "$d/r/etc/ztos/codec.on"; else : > "$d/r/etc/ztos/$f"; fi
	done
	: > "$d/appels"
	# la référence de « lire » (exigée par on) et le codec éteint
	printf "codec_state : up=0 mic=0
== resultat : CONFORME
FIN
" > "$d/home/micro-lire.txt"
	echo "up=0 id=ffff mode=1" > "$d/r/sys/module/snd_zrn_abox_b1lte/parameters/mic_probe"
	PATH=$T/bin:$PATH HOME=$d/home MICRO_R=$d/r setsid -w timeout 30 bash "$S" "$e" < /dev/null > /dev/null 2>&1
	sleep 0.2
	cp "$d/home/micro-$e.txt" "$d/sortie" 2>/dev/null || : > "$d/sortie"
}
s() { grep -qF -- "$2" "$T/$1/sortie"; }
p() { grep -qF -- "$2" "$T/$1/appels"; }

echo "== micro.sh et le codec.on de l'image"
chk 'syntaxe' "bash -n '$S'" a
cas a 0.5.1 on
chk 'a  0.5.1 sans codec.* : M1 en mode read, LDO18M lu, codec.read retiré' "s a 'codec mode : read' && s a 'LDO18M : ETEINT' && p a 'touch $T/a/r/etc/ztos/codec.read' && p a 'rm -f $T/a/r/etc/ztos/codec.read' && [ ! -e '$T/a/r/etc/ztos/codec.read' ]" a
cas b 0.5.1 on codec.on
chk 'b  0.5.1, codec.on laissé par une séance : ARRET, rien lu, codec.on pas touché' "s b 'ARRET codec.on ou codec.off deja pose' && ! p b 'zacpm' && [ -f '$T/b/r/etc/ztos/codec.on' ]" b
cas c 0.5.2 on codec.on
chk 'c  0.5.2, codec.on de l image : M1 en mode on, LDO18M lu, rien posé ni retiré' "s c \"codec.on de l'image (0.5.2) : garde\" && s c 'codec mode : on' && s c 'LDO18M : ETEINT' && ! p c 'codec.read' && ! p c 'rm -f' && [ -f '$T/c/r/etc/ztos/codec.on' ]" c
cas d 0.5.2 on lien
chk 'd  0.5.2, codec.on en lien : pas celui de l image : ARRET' "s d 'ARRET codec.on ou codec.off deja pose'" d
cas e 0.5.2 on codec.on codec.off
chk 'e  0.5.2, codec.on et codec.off : ARRET, rien lu' "s e 'ARRET codec.off pose : rien n' && ! p e 'etat'" e
cas f 0.5.2 lire codec.on
chk 'f  0.5.2, lire : la garde accepte le codec.on de l image (mode on attendu)' "s f 'codec mode : on' && ! s f 'deja pose' && ! s f 'attendu dry' && [ -f '$T/f/r/etc/ztos/codec.on' ]" f
cas g 0.5.1 lire codec.on
chk 'g  0.5.1, lire avec un codec.on : ARRET (comme avant)' "s g 'ARRET un fichier micro.* ou codec.* est deja pose'" g
cas h 0.5.1 lire
chk 'h  0.5.1, lire sans codec.* : mode dry attendu et trouvé' "s h 'codec mode : dry' && ! s h 'attendu dry'" h

echo "== $NOK OK, $NKO KO (test-micro-codec)"
[ "$NKO" = 0 ]
