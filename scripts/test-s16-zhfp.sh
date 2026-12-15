#!/bin/bash
# test-s16-zhfp : banc de zhfp, la passerelle mains libres (shell 16, suite 1 ;
# docs/versions/06-s16-zhfp.md). Natif, dans WSL, sans root, < 20 s : compile
# zhfp et son banc (applis/zhfp/tests/zhfp-banc.c), puis lance le banc sous
# dbus-run-session. Avec --san : compilés avec ASan et UBSan.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
SAN=
[ "${1:-}" = --san ] && SAN="-fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all"
[ -n "${SAN_FLAGS:-}" ] && SAN=$SAN_FLAGS
command -v dbus-run-session >/dev/null || { echo "dbus-run-session absent"; echo "== 0 OK, 1 KO"; exit 1; }
if pkg-config --exists libsystemd 2>/dev/null; then
	cflags=$(pkg-config --cflags libsystemd); libs=$(pkg-config --libs libsystemd)
else	# même repli que test-applis-bt.sh : en-têtes de la racine arm64, lib du poste
	racine="${ZT_RACINE_ARM64:-$HOME/src/b1-image/root}"
	mkdir -p "$T/inc/systemd"; cp "$racine"/usr/include/systemd/*.h "$T/inc/systemd/"
	cflags="-I$T/inc"; libs=$(ls /usr/lib/"$(uname -m)"-linux-gnu/libsystemd.so.0)
fi
# shellcheck disable=SC2086
gcc -std=gnu11 -O1 -g -Wall -Wextra -Werror $SAN $cflags -o "$T/zhfp" "$SRC/applis/zhfp/zhfp.c" $libs &&
	gcc -std=gnu11 -O1 -g -Wall -Wextra -Werror $SAN $cflags -o "$T/banc" "$SRC/applis/zhfp/tests/zhfp-banc.c" $libs \
	|| { echo "KO  compilation"; echo "== 0 OK, 1 KO"; exit 1; }
mkdir -p "$T/d/run"
echo 65 > "$T/d/capacite"
# le faux « zson-bt-appel » : note ses arguments, rend le code de voie.code
cat > "$T/d/voie" <<'EOF'
#!/bin/sh
d=$(dirname "$0")
echo "$*" >> "$d/voie.log"
sleep "$(cat "$d/voie.delai" 2>/dev/null || echo 0)"
exit "$(cat "$d/voie.code" 2>/dev/null || echo 0)"
EOF
chmod +x "$T/d/voie"
dbus-run-session -- "$T/banc" "$T/zhfp" "$T/d"
code=$?
[ "$code" = 0 ] || { echo "---- journal de zhfp ----"; cat "$T/d/zhfp.log"; }
exit "$code"
