#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-04
# test-pitch-b1lte : essai à vide du pas de ligne de bx-decon (branche
# affichage-pitch). Sans root, sans téléphone ; gcc de l'hôte (pas de qemu).
#
# Lancement (WSL, depuis la racine du dépôt) :
#   wsl -e bash scripts/test-pitch-b1lte.sh [--module]
#
#   A bx-pitch.h compilé sur l'hôte : IDMA_SRC_SIZE pour 5760 (0x0be005a0,
#     celui de S-Boot) et 5888 (0x0be005c0), refus hors des bornes du DT
#     (src_f_w = <16 65534 1>) ;
#   B le cisaillement rejoué : une image de 1472 pixels de large lue comme
#     l'IDMA la lit (largeur pleine = IDMA_SRC_SIZE) ; 1440 donne le défaut
#     vu sur le téléphone (32 pixels de plus par ligne), la valeur calculée
#     donne l'image exacte ;
#   C simulation des registres : bx_program_pitch, bx_program_address,
#     bx_hw_trigger_unmask et bx_chan extraits TELS QUELS de bx-decon.c,
#     compilés avec des registres factices ; suite de flips 5760, 5888,
#     5888, noir, 5888 en pitch_dry=1 (aucune écriture d'IDMA_SRC_SIZE, un
#     journal par valeur) puis pitch_dry=0 (écrite seulement quand elle
#     change, avant la base, avant la demande de mise à jour) ;
#   D bx-decon.c, lu : pitch_dry=1 par défaut, une seule écriture
#     d'IDMA_SRC_SIZE, contrôle atomique déclaré, trame noire au pas du
#     panneau, valeur de S-Boot lue à la sonde ;
#   E (--module seulement) le module compilé contre l'arbre déjà configuré
#     (~/src/b1-build/linux-7.3.7/out-b1, compilation croisée, quelques
#     secondes ; rien d'autre n'est recompilé) ;
#   F (version corrective de la 0.5, décision de x13alx du 2026-12-06) :
#     pitch_dry=0 d'office dans l'image, le module gardant pitch_dry=1 par
#     défaut (D) : zpitch-b1lte.service et controle_pitch, extrait TEL QUEL
#     de layer.sh, sur une racine posée puis sur des pièges ; appels avec
#     arrêt dans layer.sh et build-b1lte-image.sh.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
D=$SRC/kernel/beyond1lte/decon
C=$D/bx-decon.c
H=$D/bx-pitch.h
MODULE=
case "${1:-}" in
'') ;;
--module) MODULE=1 ;;
*) echo "option inconnue : $1 (--module)" >&2; exit 2 ;;
esac
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (accepté : $r, attendu $a)"; ko=$((ko + 1)); fi
}
command -v gcc >/dev/null || { echo "gcc absent"; exit 1; }

echo "== A. bx-pitch.h"
cat > "$T/a.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
typedef unsigned int u32;
#include "bx-pitch.h"
int main(int argc, char **argv)
{
	for (int i = 1; i + 3 < argc; i += 4)
		printf("%08x\n", bx_src_size(strtoul(argv[i], 0, 0), strtoul(argv[i + 1], 0, 0),
					     strtoul(argv[i + 2], 0, 0), strtoul(argv[i + 3], 0, 0)));
	return 0;
}
EOF
gcc -std=c99 -Wall -Wextra -Werror -I"$D" -o "$T/a" "$T/a.c"
taille() { "$T/a" "$@"; }
attendu oui "5760 (1440 px) : 0be005a0, la valeur de S-Boot" test "$(taille 5760 4 1440 3040)" = 0be005a0
attendu oui "5888 (1472 px, llvmpipe) : 0be005c0" test "$(taille 5888 4 1440 3040)" = 0be005c0
attendu oui "6144 (1536 px) : 0be00600" test "$(taille 6144 4 1440 3040)" = 0be00600
attendu oui "65534 px (borne src_f_w) : accepté" test "$(taille $((65534 * 4)) 4 1440 3040)" = 0be0fffe
attendu oui "65535 px : refusé" test "$(taille $((65535 * 4)) 4 1440 3040)" = 00000000
attendu oui "5756 (1439 px, plus étroit que l'écran) : refusé" test "$(taille 5756 4 1440 3040)" = 00000000
attendu oui "5762 (pas un nombre entier de pixels) : refusé" test "$(taille 5762 4 1440 3040)" = 00000000
attendu oui "cpp 0 : refusé" test "$(taille 5760 0 1440 3040)" = 00000000
attendu oui "hauteur 8191 (au-delà de src_f_h) : refusée" test "$(taille 5760 4 1440 8191)" = 00000000
attendu oui "largeur dans [15:0], hauteur dans [29:16]" test "$(taille 5888 4 1440 3040)" = "$(printf '%04x%04x' 3040 1472)"

echo "== B. le cisaillement rejoué"
cat > "$T/b.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
typedef unsigned int u32;
#include "bx-pitch.h"
#define W 1440
#define H 3040
/* buffer of PITCH bytes a line, pixel (x, y) = y << 16 | x; DECON reads W
 * pixels a line, lines F_W pixels apart (F_W = IDMA_SRC_SIZE[15:0]);
 * prints the first pixel of line 1 and line 100 as shown, and 0/1: exact */
int main(int argc, char **argv)
{
	if (argc != 3)
		return 2;
	u32 pitch = strtoul(argv[1], 0, 0), f_w = strtoul(argv[2], 0, 0);
	u32 stride = pitch / 4, *buf = malloc((size_t)stride * H * 4);
	int exact = 1;
	for (u32 y = 0; y < H; y++)
		for (u32 x = 0; x < stride; x++)
			buf[y * stride + x] = y << 16 | x;
	for (u32 y = 0; y < H; y++)
		for (u32 x = 0; x < W; x++) {
			size_t i = (size_t)y * f_w + x;
			u32 v = i < (size_t)stride * H ? buf[i] : 0xffffffff;
			if (v != (y << 16 | x))
				exact = 0;
		}
	size_t l1 = f_w, l100 = (size_t)100 * f_w;
	printf("%u:%u %u:%u %d\n", buf[l1] >> 16, buf[l1] & 0xffff, buf[l100] >> 16, buf[l100] & 0xffff, exact);
	free(buf);
	return 0;
}
EOF
gcc -std=c99 -O2 -Wall -Wextra -Werror -I"$D" -o "$T/b" "$T/b.c"
attendu oui "5888 lu à 1440 (avant) : la ligne 1 commence au pixel 1440 de la ligne 0 (32 px de retard par ligne)" \
	test "$("$T/b" 5888 1440)" = "0:1440 97:1216 0"
attendu oui "5888 lu à la largeur de bx_src_size (1472) : image exacte" test "$("$T/b" 5888 $((0x$(taille 5888 4 1440 3040) & 0xffff)))" = "1:0 100:0 1"
attendu oui "5760 lu à 1440 : image exacte (fbcon, inchangé)" test "$("$T/b" 5760 1440)" = "1:0 100:0 1"

echo "== C. simulation des registres (fonctions extraites de bx-decon.c)"
fn() { sed -n "/^static [a-z_ *]*$1(/,/^}/p" "$C"; }
for f in bx_chan bx_hw_trigger_unmask bx_program_pitch bx_program_address; do
	fn "$f" > "$T/$f.c"
	attendu oui "extraction de $f" test -s "$T/$f.c"
done
cat > "$T/c.c" <<'EOF'
#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
typedef uint32_t u32;
typedef uint64_t dma_addr_t;
#define BIT(n) (1u << (n))
#define PANEL_W 1440
#define PANEL_H 3040
#define DECON_SHADOW_REG_UPDATE_REQ	0x0060
#define  DECON_SHADOW_REQ_WIN(win)	BIT(win)
#define DECON_HW_SW_TRIG_CONTROL	0x0070
#define  DECON_HW_TRIG_EN		BIT(0)
#define  DECON_HW_TRIG_MASK_DECON	BIT(4)
#define IDMA_IN_BASE_ADDR_Y		0x0040
#define DECON_MAX_WIN 6
#include "bx-pitch.h"
#define BX_SRC_SIZE_PANEL	(IDMA_SRC_HEIGHT(PANEL_H) | IDMA_SRC_WIDTH(PANEL_W))
static const u32 bx_idma_offset[DECON_MAX_WIN] = { 0x1000, 0x6000, 0x2000, 0x5000, 0x3000, 0x4000 };
/* fake register space: DECON at 0x00000, DPU_DMA at 0x10000 */
static unsigned char regs[0x20000];
#define __iomem
#define readl_relaxed(a) (*(volatile u32 *)(a))
#define writel_relaxed(v, a) do { \
	long o_ = (long)((unsigned char *)(a) - regs); \
	printf("W %05lx %08x\n", o_, (u32)(v)); *(volatile u32 *)(a) = (v); } while (0)
#define wmb() printf("wmb\n")
#define READ_ONCE(x) (x)
#define dev_info(d, ...) printf("LOG " __VA_ARGS__)
#define dev_dbg(d, ...) do { } while (0)
struct device;
struct bx_decon {
	struct { struct device *dev; } drm;
	void *decon, *dma;
	unsigned int win, chan;
	u32 src_size, src_size_dry;
};
static bool bx_pitch_dry;
#include "bx_chan.c"
#include "bx_hw_trigger_unmask.c"
#include "bx_program_pitch.c"
#include "bx_program_address.c"
int main(int argc, char **argv)
{
	struct bx_decon p = { .decon = regs, .dma = regs + 0x10000, .win = 5, .chan = 0 };
	bx_pitch_dry = argc > 1 && !strcmp(argv[1], "dry");
	/* S-Boot's state */
	*(u32 *)(regs + 0x10000 + 0x1000 + IDMA_SRC_SIZE) = BX_SRC_SIZE_PANEL;
	p.src_size = BX_SRC_SIZE_PANEL;
	u32 seq[] = { 5760, 5888, 5888, 0 /* black */, 5888 };
	for (unsigned i = 0; i < sizeof(seq) / sizeof(seq[0]); i++) {
		u32 s = seq[i] ? bx_src_size(seq[i], 4, PANEL_W, PANEL_H) : BX_SRC_SIZE_PANEL;
		printf("FLIP %u\n", seq[i] ? seq[i] : 5760);
		bx_program_address(&p, 0xd0000000u + i * 0x1000000u, s);
		*(u32 *)(regs + DECON_SHADOW_REG_UPDATE_REQ) = 0;	/* latched at TE */
	}
	printf("FINAL %08x\n", *(u32 *)(regs + 0x10000 + 0x1000 + IDMA_SRC_SIZE));
	return 0;
}
EOF
gcc -std=gnu99 -Wall -Wextra -Wno-unused-parameter -Werror -I"$D" -I"$T" -o "$T/c" "$T/c.c"
"$T/c" dry > "$T/dry"
"$T/c" reel > "$T/reel"
src_ecrit() { grep -c '^W 11010 ' "$1" || true; }
attendu oui "dry : IDMA_SRC_SIZE (0x11010) jamais écrit" test "$(src_ecrit "$T/dry")" = 0
attendu oui "dry : valeur finale celle de S-Boot (0be005a0)" grep -qx 'FINAL 0be005a0' "$T/dry"
attendu oui "dry : un seul journal pour 0be005c0, vu trois fois" test "$(grep -c '^LOG pitch: would write IDMA_SRC_SIZE 0be005c0' "$T/dry")" = 1
attendu oui "dry : la base est écrite à chaque flip (5)" test "$(grep -c '^W 11040 ' "$T/dry")" = 5
attendu oui "réel : IDMA_SRC_SIZE écrit 3 fois (5888, noir 5760, 5888)" test "$(src_ecrit "$T/reel")" = 3
attendu oui "réel : valeurs écrites 0be005c0, 0be005a0, 0be005c0" \
	test "$(grep '^W 11010 ' "$T/reel" | cut -d' ' -f3 | tr '\n' ' ')" = "0be005c0 0be005a0 0be005c0 "
attendu oui "réel : valeur finale 0be005c0" grep -qx 'FINAL 0be005c0' "$T/reel"
attendu oui "réel : aucun journal « would write »" bash -c '! grep -q "would write" "$1"' _ "$T/reel"
# ordre dans chaque flip : pas de ligne, puis base, puis barrière, puis demande de mise à jour
attendu oui "réel : dans chaque flip, IDMA_SRC_SIZE avant la base, la base avant wmb et la demande" \
	bash -c 'awk "/^FLIP/{if(n) exit 1; n=1; s=b=w=q=0; next} /^W 11010 /{if(b||w||q) exit 1; s=1} /^W 11040 /{b=NR} /^wmb/{if(!b) exit 1; w=NR} /^W 00060 /{if(!w) exit 1; q=NR; n=0} END{exit n}" "$1"' _ "$T/reel"
attendu oui "réel : fenêtre 5 demandée (00000020)" test "$(grep -c '^W 00060 00000020' "$T/reel")" = 5

echo "== D. bx-decon.c (lecture)"
code=$(grep -v '^[[:space:]]*\*' "$C" | grep -v '^[[:space:]]*/\*' | grep -v '^[[:space:]]*//')
attendu oui "pitch_dry=1 par défaut" grep -qx 'static bool bx_pitch_dry = true;' "$C"
attendu oui "pitch_dry : paramètre pitch_dry" grep -qF 'module_param_named(pitch_dry, bx_pitch_dry, bool, 0644);' "$C"
attendu oui "une seule écriture d'IDMA_SRC_SIZE, dans bx_program_pitch" \
	bash -c '[ "$(grep -cE "writel[a-z_]*[(][^;]*IDMA_SRC_SIZE" <<<"$1")" = 1 ] && grep -q "writel_relaxed(src_size, bx_chan(priv) + IDMA_SRC_SIZE);" <<<"$(sed -n "/^static void bx_program_pitch(/,/^}/p" "$2")"' _ "$code" "$C"
attendu oui "bx_program_pitch : la simulation avant l'écriture" \
	bash -c 'sed -n "/^static void bx_program_pitch(/,/^}/p" "$1" | awk "/bx_pitch_dry/{d=NR} /writel_relaxed/{w=NR} END{exit !(d && w && d<w)}"' _ "$C"
attendu oui "bx_program_address : le pas avant la base" \
	bash -c 'sed -n "/^static void bx_program_address(/,/^}/p" "$1" | awk "/bx_program_pitch/{p=NR} /IDMA_IN_BASE_ADDR_Y/{b=NR} END{exit !(p && b && p<b)}"' _ "$C"
attendu oui "contrôle atomique déclaré (.check = bx_pipe_check)" grep -qF '.check = bx_pipe_check,' "$C"
attendu oui "bx_pipe_check : décalage non nul refusé" bash -c 'sed -n "/^static int bx_pipe_check(/,/^}/p" "$1" | grep -q "fb->offsets\[0\]"' _ "$C"
attendu oui "bx_pipe_check : pas refusé par bx_src_size" bash -c 'sed -n "/^static int bx_pipe_check(/,/^}/p" "$1" | grep -qF "!bx_src_size(fb->pitches[0], fb->format->cpp[0], PANEL_W, PANEL_H)"' _ "$C"
attendu oui "bx_pipe_check : aucun accès aux registres" bash -c '! sed -n "/^static int bx_pipe_check(/,/^}/p" "$1" | grep -qE "readl|writel|bx_flip"' _ "$C"
attendu oui "trame noire au pas du panneau" grep -qF 'bx_flip(priv, priv->black_dma, BX_SRC_SIZE_PANEL)' "$C"
attendu oui "sonde : IDMA_SRC_SIZE de S-Boot lu (lecture seule)" grep -qF 'priv->src_size = readl_relaxed(bx_chan(priv) + IDMA_SRC_SIZE);' "$C"
attendu oui "bx-pitch.h inclus, IDMA_SRC_SIZE défini une seule fois" \
	bash -c 'grep -qx "#include \"bx-pitch.h\"" "$1" && ! grep -q "^#define IDMA_SRC_SIZE" "$1"' _ "$C"
attendu oui "registres cités (regs-dpp.h, dpp_reg.c, decon_core.c)" \
	bash -c 'grep -q "regs-dpp.h l.201-205" "$1" && grep -q "dpp_reg.c l.103-111" "$1" && grep -q "decon_core.c l.2240" "$2"' _ "$H" "$C"

if [ -n "$MODULE" ]; then
	echo "== E. module (compilation croisée, arbre déjà configuré)"
	K=${KTREE:-$HOME/src/b1-build/linux-7.3.7}
	if [ -f "$K/out-b1/Module.symvers" ]; then
		cp -r "$D" "$T/m"
		mkdir -p "$T/dp" && cp "$D/../dp/zdp-b1lte.h" "$T/dp/"	# 0.6 : bx-decon inclut ../dp/zdp-b1lte.h
		# comme build-boot-b1lte.sh (--decon) : backlight.ko, drm_dma_helper.ko, cec.ko
		# et drm_display_helper.ko (0.6 : drm_bridge_connector, sortie DP)
		# d'abord, dans la même commande que lui, pour que Module.symvers ait
		# leurs symboles (chaque construction de modules le réécrit avec les
		# siens seulement : après un BOOT root, il finit sur ceux du son)
		if ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- make -s -C "$K" O=out-b1 -j"$(nproc)" \
				drivers/gpu/drm/drm_dma_helper.ko drivers/video/backlight/backlight.ko \
				drivers/media/cec/core/cec.ko drivers/gpu/drm/display/drm_display_helper.ko > "$T/m.log" 2>&1 &&
			ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- make -s -C "$K" O=out-b1 M="$T/m" W=1 -j"$(nproc)" modules >> "$T/m.log" 2>&1; then
			attendu oui "bx-decon.ko compilé, sans avertissement" bash -c '! grep -q "warning:" "$1"' _ "$T/m.log"
			attendu oui "modinfo : paramètre pitch_dry" bash -c 'modinfo -p "$1" | grep -q "^pitch_dry:"' _ "$T/m/bx-decon.ko"
		else
			sed -n 1,30p "$T/m.log"; attendu oui "bx-decon.ko compilé" false
		fi
	else
		attendu oui "arbre $K/out-b1 configuré (Module.symvers)" false
	fi
fi

echo "== F. pitch_dry=0 d'office dans l'image (zpitch-b1lte, controle_pitch)"
L=$SRC/devices/samsung-beyond1lte/layer.sh
U=$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/zpitch-b1lte.service
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/couche.sh"
if grep -q '^controle_pitch()' "$T/couche.sh"; then
	# shellcheck disable=SC1091
	. "$T/couche.sh"
	racine() {	# racine DOSSIER : l'unité de la surcouche, liée comme le fait layer.sh
		mkdir -p "$1/etc/systemd/system/sysinit.target.wants" "$1/etc/modprobe.d" "$1/usr/lib/modprobe.d" "$1/etc/ztos"
		install -m644 "$U" "$1/etc/systemd/system/zpitch-b1lte.service"
		ln -sfT /etc/systemd/system/zpitch-b1lte.service "$1/etc/systemd/system/sysinit.target.wants/zpitch-b1lte.service"
	}
	pitch() { attendu "$3" "$1" controle_pitch "$2"; }
	racine "$T/p0"; pitch "F1 racine posée avec la vraie unité : acceptée" "$T/p0" oui
	p=$T/p1; racine "$p"; rm "$p/etc/systemd/system/zpitch-b1lte.service"
	pitch "F2 piège : unité absente" "$p" non
	p=$T/p2; racine "$p"; rm "$p/etc/systemd/system/sysinit.target.wants/zpitch-b1lte.service"
	pitch "F3 piège : unité non liée" "$p" non
	p=$T/p3; racine "$p"; sed -i 's/echo 0 >/echo 1 >/' "$p/etc/systemd/system/zpitch-b1lte.service"
	pitch "F4 piège : écrit 1 au lieu de 0" "$p" non
	p=$T/p4; racine "$p"; echo 'ExecStart=/bin/sh -c "echo 0 > /sys/module/bx_decon/parameters/bl_dry"' >> "$p/etc/systemd/system/zpitch-b1lte.service"
	pitch "F5 piège : une autre écriture ajoutée" "$p" non
	p=$T/p5; racine "$p"; : > "$p/etc/ztos/pitch.dry"
	pitch "F6 piège : /etc/ztos/pitch.dry dans l'image" "$p" non
	p=$T/p6; racine "$p"; echo "options bx_decon pitch_dry=0" > "$p/usr/lib/modprobe.d/bx.conf"
	pitch "F7 piège : pitch_dry dans /usr/lib/modprobe.d" "$p" non
	p=$T/p7; racine "$p"; mkdir -p "$p/usr/local/sbin"; echo 'echo 0 > /sys/module/bx_decon/parameters/pitch_dry' > "$p/usr/local/sbin/autre"
	pitch "F8 piège : un autre outil écrit parameters/pitch_dry" "$p" non
	p=$T/p8; racine "$p"; sed -i '/^ConditionPathExists=!/d' "$p/etc/systemd/system/zpitch-b1lte.service"
	pitch "F9 piège : sans la sortie /etc/ztos/pitch.dry" "$p" non
	p=$T/p9; racine "$p"; echo "# options bx_decon pitch_dry=0 (exemple)" > "$p/etc/modprobe.d/bx.conf"
	pitch "F10 pitch_dry en commentaire seulement : accepté" "$p" oui
else attendu oui "F extraction de controle_pitch" false; fi
attendu oui "F11 layer.sh : zpitch-b1lte lié dans sysinit.target" grep -qx 'want sysinit.target zpitch-b1lte' "$L"
attendu oui "F12 layer.sh : controle_pitch appelé, arrêt sur refus" \
	bash -c 'grep -A1 -x "controle_pitch \"\$R\" ||" "$1" | grep -q "^	die \"pitch : "' _ "$L"
attendu oui "F13 build-b1lte-image.sh : relu sur l'image finie, arrêt sur refus" \
	bash -c 'grep -A1 -x "controle_pitch \"\$R\" ||" "$1" | grep -q "^	die \"pitch : "' _ "$SRC/scripts/build-b1lte-image.sh"
attendu oui "F14 l'unité écrit le paramètre du module (pitch_dry, 0644)" \
	bash -c 'grep -qF "module_param_named(pitch_dry, bx_pitch_dry, bool, 0644);" "$1" && grep -qx "ExecStart=/bin/sh -c .echo 0 > /sys/module/bx_decon/parameters/pitch_dry." "$2"' _ "$C" "$U"
attendu oui "F15 layer.sh : syntaxe (bash -n)" bash -n "$L"

echo "---"
[ "$ko" = 0 ] && echo "TOUT OK ($ok contrôles)" || echo "$ko KO, $ok OK"
[ "$ko" = 0 ]
