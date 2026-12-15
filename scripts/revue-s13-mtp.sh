#!/bin/bash
# revue-s13-mtp.sh : banc de revue (shell 11) de zmtp-b1lte du shell 13.
# Fait tourner la VRAIE fonction « configuration » du script (copie sans son
# « case » final) sur un dossier personnel d'essai, et regarde le fichier de
# configuration d'umtprd qu'elle écrit. Rien n'est lancé : ni umtprd, ni
# systemctl, ni montage. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-14.
#
#   bash scripts/revue-s13-mtp.sh ZMTP_B1LTE
#   (ZMTP_B1LTE : le script à relire, par exemple tiré de la branche du
#   shell 13 par git show)
#
# Cas :
#   M1 dossiers ordinaires : quatre lignes storage, toutes « locked »
#   M2 un dossier « Musique » qui est un lien vers un dossier dont le chemin
#      porte un saut de ligne et des guillemets : une ligne « storage » de plus,
#      sans « locked », sur « / » ? (injection dans umtprd.conf)
set -u
S=${1:?script zmtp-b1lte}
T=$(mktemp -d) || exit 2
trap 'rm -rf -- "${T:?}"' EXIT
D=0 C=0
defaut() { D=$((D + 1)); echo "DEFAUT   $*"; }
conforme() { C=$((C + 1)); echo "CONFORME $*"; }
sed '/^case "\${1:-}:\$#" in/,$d' "$S" > "$T/zmtp.sh"
conf() {	# conf HOME : écrit la configuration dans $T/run, rend son contenu
	rm -rf -- "${T:?}/run"; mkdir -p "$T/run"
	( ZM_USER=$(id -un) ZM_HOME=$1 ZM_RUN=$T/run ZM_FFS=$T/ffs
	  . "$T/zmtp.sh" 2>/dev/null
	  dit() { :; }
	  configuration ) > /dev/null 2>&1
	cat "$T/run/umtprd.conf" 2>/dev/null
}

# M1
H=$T/h1; mkdir -p "$H/Musique" "$H/Images" "$H/Documents" "$H/Téléchargements"
c=$(conf "$H")
n=$(grep -c '^storage ' <<<"$c"); l=$(grep '^storage ' <<<"$c" | grep -c 'locked')
[ "$n" = 4 ] && [ "$l" = 4 ] && conforme "M1 quatre dossiers ordinaires : quatre « storage », tous locked" || defaut "M1 : $n storage, $l locked"

# M2
H=$T/h2; mkdir -p "$H/Images" "$H/Documents" "$H/Téléchargements"
p=$(printf 'a\nstorage "')
q='" "racine" "rw"'
mkdir -p "$H/$p/$q"
ln -s "$H/$p/$q" "$H/Musique"
c=$(conf "$H")
if grep -q '^storage "/" "racine" "rw"' <<<"$c"; then
	defaut "M2 injection : un lien Musique vers « a<saut de ligne>storage \"/\" \"racine\" \"rw\" » ajoute la ligne : $(grep -n '^storage "/"' <<<"$c" | head -n 1)"
else
	conforme "M2 nom piégé (saut de ligne, guillemets) : aucune ligne injectée"
fi
echo "== $C CONFORME, $D DEFAUT"
[ "$D" = 0 ]
