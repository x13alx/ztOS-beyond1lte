#!/bin/bash
# test-zreset-b1lte : zreset (remise à zéro des données, depuis la recovery),
# contre une fausse racine de ztOS dans un dossier temporaire. Sans root, sans
# téléphone. Écrit pour ztOS beyond1lte, 2026-12-11.
#
#   scripts/test-zreset-b1lte.sh
#
# Contrôles : usage ; simulation qui ne touche à rien ; exécution qui efface
# exactement ce que la liste dit et rien d'autre ; chaque garde (chemins
# interdits, « .. », liens symboliques, racine qui n'est pas ztOS, liste absente
# ou fautive) refuse AVANT toute suppression. Sortie : OK / KO, puis ZRESET_TEST_OK.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
Z=$SRC/kernel/beyond1lte/recovery/zreset.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/zreset.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
export ZRESET_RUN=$T/run
mkdir -p "$ZRESET_RUN"
ko=0
ok() { echo "OK $*"; }
bad() { echo "KO $*"; ko=1; }

racine() { # fabrique une fausse racine neuve dans $T/r
	chmod -R u+w "$T/r" 2> /dev/null || true
	find "$T/r" -mindepth 0 -delete 2> /dev/null || true
	mkdir -p "$T/r/etc/skel/.config/ztmetro" "$T/r/home/metro/Photos" "$T/r/var/lib/zrn-passcode" \
		"$T/r/var/lib/NetworkManager" "$T/r/etc/NetworkManager/system-connections" \
		"$T/r/usr/local/lib/ztos/origine" "$T/r/usr/bin" "$T/r/var/log/journal/abc"
	printf 'NAME="ztOS"\nID=ztos\nVERSION_ID="0.5.2-alpha"\n' > "$T/r/etc/os-release"
	echo tuiles > "$T/r/etc/skel/.config/ztmetro/tiles"
	echo photo > "$T/r/home/metro/Photos/a.jpg"; echo perso > "$T/r/home/metro/.config-perso"
	echo coffre > "$T/r/var/lib/zrn-passcode/vault.img"
	echo wifi > "$T/r/etc/NetworkManager/system-connections/maison.nmconnection"
	echo bail > "$T/r/var/lib/NetworkManager/bail"; echo j > "$T/r/var/log/journal/abc/system.journal"
	echo "metro:MOTDEPASSECHANGE" > "$T/r/etc/shadow"; echo "metro:ORIGINE" > "$T/r/usr/local/lib/ztos/origine/shadow"
	echo binaire > "$T/r/usr/bin/ztmetro"
	cat > "$T/r/usr/local/lib/ztos/remise-a-zero.liste" <<'L'
# ce que la remise à zéro efface (exemple de l'essai)
squelette /home/metro 1000:1000
efface /var/lib/zrn-passcode
vide /etc/NetworkManager/system-connections
vide /var/lib/NetworkManager
vide /var/log/journal
restaure /usr/local/lib/ztos/origine/shadow /etc/shadow
efface /var/lib/jamais-cree
L
}
empreinte() { (cd "$T/r" && find . -type f -o -type l -o -type d | sort | while read -r f; do [ -f "$f" ] && sha256sum "$f" || echo "d $f"; done) | sha256sum; }

racine
rc=0; "$Z" > /dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] && ok "sans argument : usage, code 2" || bad "sans argument : code $rc"
rc=0; "$Z" effacer "$T/r" > /dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] && ok "mot inconnu : usage, code 2" || bad "mot inconnu : code $rc"

avant=$(empreinte)
s=$("$Z" simuler "$T/r" 2>&1) || true
[ "$(tail -n 1 <<<"$s")" = ZRESET_SIMULE ] && [ "$(empreinte)" = "$avant" ] && ok "simulation : dit tout, ne touche à rien" || bad "simulation : $s"
grep -q "efface /var/lib/zrn-passcode" <<<"$s" && grep -q "deja absent : /var/lib/jamais-cree" <<<"$s" && ok "simulation : chaque instruction annoncée" || bad "simulation : annonces"

# chown vers 1000:1000 demande root : l'essai tourne sous l'utilisateur courant
sed -i "s/1000:1000/$(id -u):$(id -g)/" "$T/r/usr/local/lib/ztos/remise-a-zero.liste"
s=$("$Z" effacer-donnees "$T/r" 2>&1) || true
if [ "$(tail -n 1 <<<"$s")" = ZRESET_OK ] &&
   [ ! -e "$T/r/home/metro/Photos" ] && [ ! -e "$T/r/home/metro/.config-perso" ] &&
   [ "$(cat "$T/r/home/metro/.config/ztmetro/tiles")" = tuiles ] &&
   [ ! -e "$T/r/var/lib/zrn-passcode" ] &&
   [ -d "$T/r/etc/NetworkManager/system-connections" ] && [ -z "$(ls -A "$T/r/etc/NetworkManager/system-connections")" ] &&
   [ -d "$T/r/var/log/journal" ] && [ -z "$(ls -A "$T/r/var/log/journal")" ] &&
   [ "$(cat "$T/r/etc/shadow")" = "metro:ORIGINE" ]; then
	ok "exécution : dossier personnel refait, coffre et réseaux effacés, mot de passe d'origine"
else
	bad "exécution : $s"
fi
[ "$(cat "$T/r/usr/bin/ztmetro")" = binaire ] && [ -f "$T/r/etc/os-release" ] && [ -f "$T/r/etc/skel/.config/ztmetro/tiles" ] &&
	[ -f "$T/r/usr/local/lib/ztos/origine/shadow" ] && ok "exécution : le système est intact" || bad "exécution : système touché"

refuse() { # NOM : la liste préparée dans $T/r doit être refusée sans rien toucher
	local avant s
	avant=$(empreinte)
	s=$("$Z" effacer-donnees "$T/r" 2>&1) || true
	if [ "$(tail -n 1 <<<"$s")" = ZRESET_REFUS ] && [ "$(empreinte)" = "$avant" ]; then ok "refus, rien touché : $1"; else bad "pas refusé : $1 ($(tail -n 2 <<<"$s" | head -n 1))"; fi
}
L=usr/local/lib/ztos/remise-a-zero.liste
for l in "efface /" "efface /usr" "efface /etc" "vide /var/lib" "efface /home" "efface /efs" "efface /home/../usr/bin" \
	"efface home/metro" "efface /home/metro/*" "vide /usr/local/lib/ztos" "squelette /home/metro metro:metro" \
	"squelette /usr 0:0" "restaure /etc/shadow /etc/passwd" "restaure /usr/local/lib/ztos/origine/absent /etc/shadow" \
	"restaure /usr/local/lib/ztos/origine/shadow /etc" "formate /home/metro" "efface /home/metro trop d'elements"; do
	racine
	{ echo "efface /var/lib/zrn-passcode"; echo "$l"; } > "$T/r/$L"
	refuse "« $l » (après une ligne valable)"
done
racine; ln -s /usr "$T/r/var/lib/piege"; echo "efface /var/lib/piege/bin" > "$T/r/$L"; refuse "lien symbolique sur le chemin"
racine; ln -s ../usr/bin "$T/r/home/lien"; echo "vide /home/lien" > "$T/r/$L"; refuse "la cible est un lien symbolique"
racine; : > "$T/r/$L"; refuse "liste vide"
racine; find "$T/r/$L" -delete; refuse "liste absente"
racine; sed -i 's/ID=ztos/ID=arch/' "$T/r/etc/os-release"; refuse "la racine n'est pas ztOS"
s=$("$Z" effacer-donnees / 2>&1) || true; [ "$(tail -n 1 <<<"$s")" = ZRESET_REFUS ] && ok "refus : la racine du PC" || bad "racine / acceptée"

if [ "$ko" = 0 ]; then echo ZRESET_TEST_OK; else echo ZRESET_TEST_KO; exit 1; fi
