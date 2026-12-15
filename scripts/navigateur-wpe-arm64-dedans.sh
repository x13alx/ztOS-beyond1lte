#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# La partie de scripts/navigateur-wpe-arm64.sh qui tourne DANS la racine
# arm64 (chroot, qemu) : compilation de la couche WPE et de l'appli avec elle,
# puis l'essai. Ne se lance pas seul. Écrit pour ztOS beyond1lte, 2026-12-14.
set -u
cd /tmp/zt || exit 2
: > bilan.txt
PKG="wpe-webkit-2.0 wpe-platform-2.0 wpe-platform-headless-2.0 cairo pangocairo glib-2.0"
if ! pkg-config --exists $PKG 2> pkg.log; then
	echo "KO  pkg-config ne trouve pas : $(cat pkg.log)" >> bilan.txt
	echo "== 0 OK, 1 KO" >> bilan.txt
	exit 1
fi
echo "OK  pkg-config : wpe-webkit-2.0 $(pkg-config --modversion wpe-webkit-2.0), wpe-platform-2.0 $(pkg-config --modversion wpe-platform-2.0)" >> bilan.txt
CF="-std=c11 -D_GNU_SOURCE -O1 -g -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -Inav -Icore -Icommun $(pkg-config --cflags $PKG)"
LIBS="$(pkg-config --libs $PKG) -lm"
ok=1 ko=0

# l'appli entière, avec la couche WPE à la place du moteur factice (objets
# seulement : le cœur n'est pas lié ici, c'est l'étape d'image qui le fait)
: > appli.log
for f in nav/*.c; do
	case $f in nav/vueweb-factice.c) continue ;; esac
	gcc $CF -c "$f" -o "${f%.c}.o" >> appli.log 2>&1 || echo "ÉCHEC $f" >> appli.log
done
av=$(grep -c "warning:" appli.log)
if grep -q "ÉCHEC\|error:" appli.log; then
	echo "KO  l'appli avec vueweb-wpe.c ne compile pas (appli.log)" >> bilan.txt; ko=$((ko + 1))
else
	echo "OK  l'appli avec vueweb-wpe.c compile en arm64 ($av avertissement(s))" >> bilan.txt; ok=$((ok + 1))
fi
grep "warning:\|error:" appli.log | sed 's#^#    #' | head -20 >> bilan.txt

# l'essai de la couche
if gcc $CF nav/essais/wpe/essai-vueweb-wpe.c nav/vueweb-wpe.c nav/adresse.c -o essai $LIBS > essai-cc.log 2>&1; then
	echo "OK  essai-vueweb-wpe lié contre libWPEWebKit-2.0" >> bilan.txt; ok=$((ok + 1))
else
	echo "KO  essai-vueweb-wpe ne se lie pas (essai-cc.log)" >> bilan.txt; ko=$((ko + 1))
	grep "error" essai-cc.log | head -10 | sed 's#^#    #' >> bilan.txt
	echo "== $ok OK, $ko KO" >> bilan.txt
	exit 1
fi

# qemu : pas de JIT, rendu logiciel ; l'isolation des processus web ne tient
# pas dans un espace de noms d'utilisateur imbriqué ici (le téléphone l'a)
# le serveur local (http et https), 127.0.0.1 seulement
PORT=18731
python3 nav/essais/wpe/serveur-essai.py $PORT /tmp/zt/essai.crt /tmp/zt/essai.key /tmp/zt > serveur.log 2>&1 &
serveur=$!
for i in $(seq 100); do [ -s /tmp/zt/serveur.pret ] && break; sleep 0.2; done
[ -s /tmp/zt/serveur.pret ] || { echo "NOTE serveur local absent ($(tail -1 serveur.log)) : essais du serveur sautés" >> bilan.txt; PORT=0; }
debut=$(date +%s)
env HOME=/tmp/zt/h XDG_RUNTIME_DIR=/tmp/zt/rt ESSAI_DONNEES=/tmp/zt/h/donnees ESSAI_CACHE=/tmp/zt/h/cache \
	ESSAI_PAGES=/tmp/zt/pages ESSAI_PORT=$PORT ZT_NAV_DELAI_S=15 \
	WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1 LIBGL_ALWAYS_SOFTWARE=1 JSC_useJIT=0 \
	timeout -k 10 1500 ./essai > essai.log 2>&1
code=$?
fin=$(date +%s)
kill $serveur 2>/dev/null
grep -E "^(OK|KO) " essai.log | sed 's#^#    #' >> bilan.txt
r=$(grep "^== essai-vueweb-wpe" essai.log)
if [ "$code" = 0 ]; then
	echo "OK  essai-vueweb-wpe : ${r#== essai-vueweb-wpe : } en $((fin - debut)) s" >> bilan.txt; ok=$((ok + 1))
else
	echo "KO  essai-vueweb-wpe : code $code, ${r:-pas de bilan} en $((fin - debut)) s (essai.log)" >> bilan.txt; ko=$((ko + 1))
	grep -vE "^(OK|KO) " essai.log | tail -15 | sed 's#^#    #' >> bilan.txt
fi
echo "== $ok OK, $ko KO" >> bilan.txt
