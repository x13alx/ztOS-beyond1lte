#!/bin/bash
# test-rotation-b1lte : essai rapide (< 10 s) de la rotation automatique de
# ztMETRO (correctif 0042, core/ztrotate.h). Écrit pour ztOS beyond1lte,
# 2026-12-06 (docs/materiel/rotation-b1lte.md). Sans root, rien sur le téléphone.
#
#   scripts/test-rotation-b1lte.sh
#
# A : texte : core/ztrotate.h tiré de 0042 n'écrit nulle part (aucun « w »,
#     aucun O_WRONLY ni O_RDWR) ; la mise en marche demande le fichier
#     /etc/ztos/rotation.on ET le périphérique bcm4775-accel.
# B : le vrai core/ztrotate.h, compilé par le gcc du PC, contre un faux
#     /sys/bus/iio et un faux /etc (-DZT_HW_ROOT) mis en lecture seule :
#     arrêt sans le fichier, sans le périphérique, ou avec un autre nom ;
#     marche avec les deux ; échelle et matrice de montage lues ; décisions
#     (droit, côtés, à plat, tête en bas, entre les zones, chute) ; délai de
#     600 ms ; une réponse qui change remet le délai à zéro.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
P=$SRC/devices/samsung-beyond1lte/patches/ztmetro/0042-rotation.patch
T=$(mktemp -d)
trap 'chmod -R u+w "${T:?}"; rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }

# l'en-tête tel que 0042 le crée
mkdir -p "$T/core"
awk '/^\+\+\+ b\/core\/ztrotate.h/{on=1; next} on && /^@@/{next} on && /^diff |^--- /{on=0} on{print substr($0,2)}' "$P" > "$T/core/ztrotate.h"
H=$T/core/ztrotate.h

# A
vrai "A1 l'en-tête est tiré de 0042" grep -q '^#define ZTROTATE_H' "$H"
vrai "A2 aucune ouverture en écriture" bash -c '! grep -nE "fopen\([^)]*\"[wa]|O_WRONLY|O_RDWR|fprintf\(f|fwrite|write\(" "$1"' _ "$H"
vrai "A3 le fichier d'activation" grep -qF '#define ZT_ROT_SWITCH	ZT_HW_ROOT "/etc/ztos/rotation.on"' "$H"
vrai "A4 le nom du périphérique du hub" grep -qF '#define ZT_ROT_NAME	"bcm4775-accel"' "$H"
vrai "A5 ztmetro.c : la minuterie seulement si la rotation est là" \
	grep -qF '	if (server.rot_on) {' "$P"
vrai "A6 ztmetro.c : la tuile sans la rotation reste pâle" \
	grep -qF '(q == Q_ROTATION && !server->rot_on)' "$P"

# B : faux matériel
HW=$T/hw
cat > "$T/t.c" <<'C'
#include "core/ztrotate.h"
#include <stdlib.h>
static int ok, ko;
static void eq(const char *n, long a, long b) {
	if (a == b) { printf("OK  %s\n", n); ok++; }
	else { printf("KO  %s : attendu %ld, obtenu %ld\n", n, b, a); ko++; }
}
#define G 9.80665
static int dec(double x, double y, double z) { double a[3] = { x, y, z }; return zt_rot_decide(a, true); }
static double rad(double d) { return d * M_PI / 180.0; }
int main(int argc, char **argv) {
	struct zt_rot r;
	const char *cas = argc > 1 ? argv[1] : "";
	if (strcmp(cas, "ouvre") == 0) {
		bool on = zt_rot_open(&r);
		printf("%d %g %g %g %g\n", on, r.scale, r.mount[0], r.mount[1], r.mount[3]);
		return 0;
	}
	if (strcmp(cas, "lit") == 0) {
		double a[3];
		if (!zt_rot_open(&r) || !zt_rot_sample(&r, a)) { puts("rien"); return 0; }
		printf("%.3f %.3f %.3f %d\n", a[0], a[1], a[2], zt_rot_decide(a, r.scale > 0));
		return 0;
	}
	/* décisions */
	eq("B-d1 droit", dec(0, G, 0), ZT_ORIENT_UP);
	eq("B-d2 bord gauche en bas", dec(G, 0, 0), ZT_ORIENT_LEFT);
	eq("B-d3 bord droit en bas", dec(-G, 0, 0), ZT_ORIENT_RIGHT);
	eq("B-d4 à plat sur la table", dec(0, 0, G), -1);
	eq("B-d5 à plat, écran vers le sol", dec(0, 0, -G), -1);
	eq("B-d6 tête en bas", dec(0, -G, 0), -1);
	eq("B-d7 45° : entre les zones", dec(G * sin(rad(45)), G * cos(rad(45)), 0), -1);
	eq("B-d8 29° : encore droit", dec(G * sin(rad(29)), G * cos(rad(29)), 0), ZT_ORIENT_UP);
	eq("B-d9 61° : sur le côté gauche", dec(G * sin(rad(61)), G * cos(rad(61)), 0), ZT_ORIENT_LEFT);
	eq("B-d10 119° : encore sur le côté droit", dec(G * sin(rad(-119)), G * cos(rad(-119)), 0), ZT_ORIENT_RIGHT);
	eq("B-d11 121° : vers la tête en bas, rien", dec(G * sin(rad(121)), G * cos(rad(121)), 0), -1);
	eq("B-d12 incliné de 50° vers soi, droit", dec(0, G * cos(rad(50)), G * sin(rad(50))), ZT_ORIENT_UP);
	eq("B-d13 incliné de 70° : trop à plat", dec(0, G * cos(rad(70)), G * sin(rad(70))), -1);
	eq("B-d14 chute (2 m/s²)", dec(2, 0, 0), -1);
	eq("B-d15 secousse (20 m/s²)", dec(20, 0, 0), -1);
	{ double a[3] = { 3, 0, 0 }; eq("B-d16 sans échelle : la direction seule", zt_rot_decide(a, false), ZT_ORIENT_LEFT); }
	eq("B-d17 tout à zéro", dec(0, 0, 0), -1);
	/* délai */
	memset(&r, 0, sizeof(r)); r.current = ZT_ORIENT_UP; r.candidate = -1; r.scale = 1;
	double L[3] = { G, 0, 0 }, U[3] = { 0, G, 0 }, F[3] = { 0, 0, G }, R[3] = { -G, 0, 0 };
	eq("B-s1 côté gauche à 0 ms : pas encore", zt_rot_feed(&r, L, 1000), 0);
	eq("B-s2 à 400 ms : pas encore", zt_rot_feed(&r, L, 1400), 0);
	eq("B-s3 à plat à 500 ms : ne remet pas à zéro", zt_rot_feed(&r, F, 1500), 0);
	eq("B-s4 à 600 ms : tourne", zt_rot_feed(&r, L, 1600), 1);
	eq("B-s5 tourné vers la gauche", r.current, ZT_ORIENT_LEFT);
	eq("B-s6 encore à gauche : rien", zt_rot_feed(&r, L, 1800), 0);
	eq("B-s7 droit 300 ms", (zt_rot_feed(&r, U, 2000), zt_rot_feed(&r, U, 2300)), 0);
	eq("B-s8 puis côté droit : délai remis à zéro", zt_rot_feed(&r, R, 2400), 0);
	eq("B-s9 côté droit 500 ms : pas encore", zt_rot_feed(&r, R, 2900), 0);
	eq("B-s10 côté droit 600 ms : tourne", zt_rot_feed(&r, R, 3000), 1);
	eq("B-s11 tourné vers la droite", r.current, ZT_ORIENT_RIGHT);
	eq("B-s12 un aller-retour de 200 ms ne tourne pas",
	   (zt_rot_feed(&r, U, 4000), zt_rot_feed(&r, R, 4200), zt_rot_feed(&r, U, 4400), zt_rot_feed(&r, U, 4900)), 0);
	eq("B-s13 toujours à droite", r.current, ZT_ORIENT_RIGHT);
	printf("== %d OK, %d KO (C)\n", ok, ko);
	return ko != 0;
}
C
if ! gcc -std=gnu11 -Wall -Wextra -Werror -O2 -DZT_HW_ROOT="\"$HW\"" -I"$T" -o "$T/t" "$T/t.c" -lm 2> "$T/gcc.log"; then
	KO "B0 compilation de core/ztrotate.h (-Wall -Wextra -Werror)"; sed 's/^/    /' "$T/gcc.log"
else
	OK "B0 compilation de core/ztrotate.h (-Wall -Wextra -Werror)"
	while read -r l; do
		case $l in OK*) ok=$((ok+1)); echo "$l" ;; KO*) ko=$((ko+1)); echo "$l" ;; esac
	done < <("$T/t")
	D=$HW/sys/bus/iio/devices
	ouvre() { chmod -R a-w "$HW" 2>/dev/null; "$T/t" ouvre; chmod -R u+w "$HW" 2>/dev/null; }
	lit() { chmod -R a-w "$HW" 2>/dev/null; "$T/t" lit; chmod -R u+w "$HW" 2>/dev/null; }
	egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
	mkdir -p "$HW"
	egal "B-o1 rien du tout : arrêt" 0 "$(ouvre | cut -d' ' -f1)"
	mkdir -p "$D/iio:device0" "$D/iio:device3"
	echo bcm4775-accel > "$D/iio:device3/name"
	egal "B-o2 le périphérique sans le fichier d'activation : arrêt" 0 "$(ouvre | cut -d' ' -f1)"
	rm -rf "${D:?}/iio:device3"
	mkdir -p "$HW/etc/ztos"; : > "$HW/etc/ztos/rotation.on"
	echo bcm4775-light > "$D/iio:device0/name"
	egal "B-o3 le fichier sans le périphérique (autre nom) : arrêt" 0 "$(ouvre | cut -d' ' -f1)"
	mkdir -p "$D/iio:device3"; echo bcm4775-accel > "$D/iio:device3/name"
	egal "B-o4 les deux : marche, sans échelle ni matrice" "1 0 1 0 0" "$(ouvre)"
	echo 0.002394202 > "$D/iio:device3/in_accel_scale"
	echo "0, 1, 0; -1, 0, 0; 0, 0, 1" > "$D/iio:device3/in_accel_mount_matrix"
	egal "B-o5 échelle et matrice lues" "1 0.0023942 0 1 -1" "$(ouvre)"
	# la puce dit +4096 sur son y ; la matrice en fait +x : bord gauche en bas
	echo 0 > "$D/iio:device3/in_accel_x_raw"; echo 4096 > "$D/iio:device3/in_accel_y_raw"; echo 0 > "$D/iio:device3/in_accel_z_raw"
	egal "B-o6 lecture : 4096 pas = 9,807 m/s², matrice appliquée, gauche" "9.807 0.000 0.000 1" "$(lit)"
	rm "$D/iio:device3/in_accel_mount_matrix"
	egal "B-o7 sans matrice : identité, droit" "0.000 9.807 0.000 0" "$(lit)"
	rm "$D/iio:device3/in_accel_z_raw"
	egal "B-o8 un axe illisible : pas de lecture" "rien" "$(lit)"
	rm "$HW/etc/ztos/rotation.on"
	egal "B-o9 fichier d'activation ôté : arrêt" 0 "$(ouvre | cut -d' ' -f1)"
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
