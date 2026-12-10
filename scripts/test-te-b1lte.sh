#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06
# test-te-b1lte : essai à vide de E1 et E2 de docs/etudes/etude-ecran-eteint.md
# (branche ecran-eteint-051, 0.5.1) : le déclenchement TE masqué écran éteint
# (te_off_dry) et après chaque image (te_idle_dry). Sans root, sans
# téléphone ; gcc de l'hôte, aucune construction du noyau.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   wsl -e bash scripts/test-te-b1lte.sh
#
#   A bx-decon.c, lu : les deux paramètres à 1 par défaut ; E1 à la fin de
#     bx_pipe_disable (trame noire, display off, puis masque) ; E2 seulement
#     après une prise réussie ; bx_bl_send rend l'état du masque trouvé ;
#     aucun writel nouveau (le masque passe par bx_hw_trigger_mask) ;
#   B simulation des registres : bx_chan, bx_hw_trigger_unmask,
#     bx_hw_trigger_mask, bx_hw_trigger_is_masked, bx_te_screen_off,
#     bx_te_idle, bx_program_pitch, bx_program_address, bx_wait_shadow_idle,
#     bx_flip_timed, bx_flip et bx_bl_send extraits TELS QUELS, compilés avec
#     des registres factices et un TE simulé (une trame part à chaque TE si le
#     déclenchement est actif et démasqué ; une demande de mise à jour est
#     prise au TE). Quatre cas (te_off_dry, te_idle_dry) ; phases : image
#     fixe, un niveau de luminosité, écran éteint, rallumé, 60 TE chacune.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
D=$SRC/kernel/beyond1lte/decon
C=$D/bx-decon.c
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (accepté : $r, attendu $a)"; ko=$((ko + 1)); fi
}
fn() { sed -n "/^static [a-z_ *0-9]* *$1(/,/^}/p" "$C"; }

echo "== A. bx-decon.c (lecture)"
attendu oui "te_off_dry=1 par défaut, paramètre déclaré" bash -c 'grep -qx "static bool bx_te_off_dry = true;" "$1" && grep -qF "module_param_named(te_off_dry, bx_te_off_dry, bool, 0644);" "$1"' _ "$C"
attendu oui "te_idle_dry=1 par défaut, paramètre déclaré" bash -c 'grep -qx "static bool bx_te_idle_dry = true;" "$1" && grep -qF "module_param_named(te_idle_dry, bx_te_idle_dry, bool, 0644);" "$1"' _ "$C"
d=$(fn bx_pipe_disable)
attendu oui "E1 : bx_pipe_disable : trame noire, display off, puis bx_te_screen_off (dans le même bloc)" bash -c 'awk "/bx_flip\(priv, priv->black_dma/{f=NR} /bx_panel_down\(priv\);/{p=NR} /bx_te_screen_off\(priv\);/{s=NR} END{exit !(f && p && s && f<p && p==s-1)}" <<<"$1"' _ "$d"
f=$(fn bx_flip_timed)
attendu oui "E2 : bx_te_idle seulement dans le « else » de la prise réussie" bash -c 'grep -A3 -F "flip did not latch within 50 ms" <<<"$1" | grep -qF "} else {" && grep -A4 -F "flip did not latch within 50 ms" <<<"$1" | grep -qF "bx_te_idle(priv);" && [ "$(grep -c "bx_te_idle(priv);" <<<"$1")" = 1 ]' _ "$f"
for g in bx_te_screen_off bx_te_idle; do
	b=$(fn $g)
	attendu oui "$g : simulation avant toute écriture, seule écriture bx_hw_trigger_mask" bash -c 'awk "/READ_ONCE\(bx_te_(off|idle)_dry\)/{d=NR} /bx_hw_trigger_mask\(priv\);/{m=NR} END{exit !(d && m && d<m)}" <<<"$1" && ! grep -q writel <<<"$1" && [ "$(grep -c "bx_hw_trigger_mask(priv);" <<<"$1")" = 1 ]' _ "$b"
done
attendu oui "bx_hw_trigger_is_masked : une lecture seulement" bash -c 'b=$(sed -n "/^static bool bx_hw_trigger_is_masked(/,/^}/p" "$1"); grep -qF "readl_relaxed(priv->decon + DECON_HW_SW_TRIG_CONTROL) & DECON_HW_TRIG_MASK_DECON" <<<"$b" && ! grep -q writel <<<"$b"' _ "$C"
s=$(fn bx_bl_send)
attendu oui "bx_bl_send : état du masque lu après la simulation, démasque seulement s'il ne l'était pas" bash -c 'awk "/bx_bl_dry/{d=NR} /was_masked = bx_hw_trigger_is_masked\(priv\);/{w=NR} /if \(!was_masked\)/{u=NR} END{exit !(d && w && u && d<w && w<u)}" <<<"$1" && grep -A1 -F "if (!was_masked)" <<<"$1" | grep -qF "bx_hw_trigger_unmask(priv);"' _ "$s"
attendu oui "aucun writel nouveau dans le module (8, comme avant E1 et E2)" test "$(grep -c "writel_relaxed(" "$C")" = 8

echo "== B. simulation des registres (fonctions extraites de bx-decon.c)"
for g in bx_chan bx_hw_trigger_unmask bx_hw_trigger_mask bx_hw_trigger_is_masked bx_te_screen_off bx_te_idle \
	 bx_program_pitch bx_program_address bx_wait_shadow_idle bx_flip_timed bx_flip bx_bl_send; do
	fn "$g" > "$T/$g.c"
	attendu oui "extraction de $g" test -s "$T/$g.c"
done
cat > "$T/s.c" <<'EOF'
#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <stdlib.h>
#include <errno.h>
typedef uint32_t u32;
typedef uint16_t u16;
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
#define SHADOW_POLL_US 250
#define SHADOW_TIMEOUT_US 50000
#define DECON_MAX_WIN 6
#include "bx-pitch.h"
static const u32 bx_idma_offset[DECON_MAX_WIN] = { 0x1000, 0x6000, 0x2000, 0x5000, 0x3000, 0x4000 };
static unsigned char regs[0x20000];
#define R(o) (*(volatile u32 *)(regs + (o)))
static int frames, writes70, bad70;
static u32 last70;
/* one TE: a frame goes out if the trigger is on and not masked; a pending
 * shadow update is taken with it */
static void te(void)
{
	u32 t = R(DECON_HW_SW_TRIG_CONTROL);
	if ((t & DECON_HW_TRIG_EN) && !(t & DECON_HW_TRIG_MASK_DECON)) {
		frames++;
		R(DECON_SHADOW_REG_UPDATE_REQ) = 0;
	}
}
#define __iomem
#define readl_relaxed(a) (*(volatile u32 *)(a))
#define writel_relaxed(v, a) do { \
	long o_ = (long)((unsigned char *)(a) - regs); u32 v_ = (v); \
	if (o_ == DECON_HW_SW_TRIG_CONTROL) { writes70++; \
		bad70 += !!((v_ ^ last70) & ~(DECON_HW_TRIG_EN | DECON_HW_TRIG_MASK_DECON)); last70 = v_; } \
	*(volatile u32 *)(a) = v_; } while (0)
#define readl_poll_timeout(addr, val, cond, s, t) ({ int r_ = -ETIMEDOUT; \
	for (int i_ = 0; i_ < 4; i_++) { (val) = readl_relaxed(addr); if (cond) { r_ = 0; break; } te(); } r_; })
#define wmb() do { } while (0)
#define READ_ONCE(x) (x)
#define lockdep_assert_held(l) do { } while (0)
#define dev_info(d, ...) printf("LOG " __VA_ARGS__)
#define dev_info_ratelimited(d, ...) printf("LOG " __VA_ARGS__)
#define dev_err_ratelimited(d, ...) printf("ERR " __VA_ARGS__)
#define drm_err_ratelimited(d, ...) printf("ERR " __VA_ARGS__)
#define dev_dbg(d, ...) do { } while (0)
#define ktime_get() 0
typedef long ktime_t;
struct bx_flip_times { ktime_t start, programmed, end; };
struct device;
struct backlight_device { struct { int brightness; } props; };
struct bx_decon {
	struct { struct device *dev; } drm;
	void *decon, *dma;
	unsigned int win, chan;
	u32 src_size, src_size_dry;
	bool te_idle_said;
	struct backlight_device *bl;
	unsigned int bl_forced;
	int lock;
};
static bool bx_pitch_dry = true, bx_bl_dry, bx_te_off_dry, bx_te_idle_dry;
#define BX_AOR_BRIGHTEST 0x0014
#define BX_AOR_DARKEST 0x0BC9
static u16 bx_bl_aor(struct bx_decon *p) { (void)p; return 0x0100; }
static int bx_bl_wait_frame_out(struct bx_decon *p) { (void)p; return 0; }
static int bx_panel_brightness(struct bx_decon *p, u16 aor) { (void)p; printf("PKT B1 %04x\n", aor); return 0; }
#include "bx_chan.c"
#include "bx_hw_trigger_unmask.c"
#include "bx_hw_trigger_mask.c"
#include "bx_hw_trigger_is_masked.c"
#include "bx_te_screen_off.c"
#include "bx_te_idle.c"
#include "bx_program_pitch.c"
#include "bx_program_address.c"
#include "bx_wait_shadow_idle.c"
#include "bx_flip_timed.c"
#include "bx_flip.c"
#include "bx_bl_send.c"
static void phase(const char *n, int f0)
{
	for (int i = 0; i < 60; i++)
		te();
	printf("PHASE %s trames %d trig %08x\n", n, frames - f0, R(DECON_HW_SW_TRIG_CONTROL));
}
int main(int argc, char **argv)
{
	struct backlight_device bl = { { 300 } };
	struct bx_decon p = { .decon = regs, .dma = regs + 0x10000, .win = 5, .chan = 0, .bl = &bl };
	int f;
	if (argc < 3)
		return 2;
	bx_te_off_dry = atoi(argv[1]);
	bx_te_idle_dry = atoi(argv[2]);
	R(DECON_HW_SW_TRIG_CONTROL) = last70 = 0x00001281;	/* S-Boot + uniLoader: on, unmasked */
	p.src_size = BX_SRC_SIZE_PANEL_T;
	f = frames; if (bx_flip(&p, 0xd0000000u, BX_SRC_SIZE_PANEL_T)) printf("ERR flip\n"); phase("image", f);
	f = frames; bx_bl_send(&p, false); phase("luminosite", f);
	f = frames; if (bx_flip(&p, 0xd1000000u, BX_SRC_SIZE_PANEL_T)) printf("ERR flip\n");
	printf("DISPLAY_OFF\n"); bx_te_screen_off(&p); phase("eteint", f);
	f = frames; if (bx_flip(&p, 0xd2000000u, BX_SRC_SIZE_PANEL_T)) printf("ERR flip\n"); phase("rallume", f);
	f = frames; bx_bl_send(&p, false); phase("luminosite2", f);
	printf("ECRITURES70 %d HORS_MASQUE %d\n", writes70, bad70);
	return 0;
}
EOF
sed -i 's/BX_SRC_SIZE_PANEL_T/(IDMA_SRC_HEIGHT(PANEL_H) | IDMA_SRC_WIDTH(PANEL_W))/g' "$T/s.c"
attendu oui "compilation (gcc de l'hôte, -Werror)" gcc -std=gnu99 -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -Werror -I"$D" -I"$T" -o "$T/s" "$T/s.c"
for cas in "1 1" "0 1" "1 0" "0 0"; do if [ -x "$T/s" ]; then "$T/s" $cas; fi > "$T/r${cas// /}"; done	# sans binaire : fichiers vides, les contrôles disent KO
for c in 11 01 10 00; do
	attendu oui "cas te_off_dry=${c:0:1} te_idle_dry=${c:1:1} : chaque image prise, aucune erreur" bash -c '! grep -q "^ERR" "$1"' _ "$T/r$c"
	attendu oui "cas $c : écritures de HW_SW_TRIG_CONTROL limitées aux bits 0 et 4" grep -qE "^ECRITURES70 [0-9]+ HORS_MASQUE 0$" "$T/r$c"
	attendu oui "cas $c : le niveau de luminosité part (PKT B1)" test "$(grep -c '^PKT B1 0100' "$T/r$c")" = 2
done
# 1 1 : comme la 0.5, une trame à chaque TE, les deux « would mask »
attendu oui "dry, dry : 60 trames ou plus par phase, écran éteint compris (comme la 0.5)" bash -c 'for p in image luminosite eteint rallume luminosite2; do n=$(sed -n "s/^PHASE $p trames \([0-9]*\) .*/\1/p" "$1"); [ "$n" -ge 60 ] || exit 1; done' _ "$T/r11"
attendu oui "dry, dry : jamais masqué en fin de phase (bit 4 à 0)" bash -c '! grep -E "^PHASE .* trig [0-9a-f]{6}[13579bdf][0-9a-f]$" "$1" | grep -q .' _ "$T/r11"
attendu oui "dry, dry : « would mask … screen is off » une fois, « after each frame » une fois" bash -c '[ "$(grep -c "would mask the TE trigger now the screen is off (te_off_dry=1)" "$1")" = 1 ] && [ "$(grep -c "would mask the TE trigger after each frame (te_idle_dry=1)" "$1")" = 1 ]' _ "$T/r11"
attendu oui "dry, dry : mêmes écritures de HW_SW_TRIG_CONTROL qu'en 0.5 (3 images, 2 niveaux : 3 + 2 × 2 = 7)" grep -qx "ECRITURES70 7 HORS_MASQUE 0" "$T/r11"
# 0 1 : E1 seul
attendu oui "E1 : écran éteint, au plus 1 trame (la trame noire), déclenchement masqué" bash -c '[ "$(sed -n "s/^PHASE eteint trames \([0-9]*\) .*/\1/p" "$1")" -le 1 ] && grep -qE "^PHASE eteint trames [0-9]+ trig 00001291$" "$1"' _ "$T/r01"
attendu oui "E1 : rallumé, démasqué par la première image, 60 trames (E2 en simulation)" bash -c '[ "$(sed -n "s/^PHASE rallume trames \([0-9]*\) .*/\1/p" "$1")" -ge 60 ] && grep -qE "^PHASE rallume trames [0-9]+ trig 00001281$" "$1"' _ "$T/r01"
attendu oui "E1 : écran allumé inchangé (60 trames par phase)" bash -c '[ "$(sed -n "s/^PHASE image trames \([0-9]*\) .*/\1/p" "$1")" -ge 60 ]' _ "$T/r01"
# 1 0 : E2 seul
for p in image rallume; do
	attendu oui "E2 : $p : une seule trame pour l'image, puis masqué" bash -c '[ "$(sed -n "s/^PHASE $2 trames \([0-9]*\) .*/\1/p" "$1")" = 1 ] && grep -qE "^PHASE $2 trames 1 trig 00001291$" "$1"' _ "$T/r10" "$p"
done
attendu oui "E2 : un niveau de luminosité ne rouvre pas le déclenchement (0 trame, masqué)" bash -c 'grep -qx "PHASE luminosite trames 0 trig 00001291" "$1" && grep -qx "PHASE luminosite2 trames 0 trig 00001291" "$1"' _ "$T/r10"
attendu oui "E2 : écran éteint, 1 trame (la noire), masqué même avec te_off_dry=1" grep -qx "PHASE eteint trames 1 trig 00001291" "$T/r10"
# 0 0 : les deux
attendu oui "E1 + E2 : au plus une trame par image, aucune en luminosité, masqué partout" bash -c '[ "$(grep -cE "^PHASE (image|rallume|eteint) trames 1 trig 00001291$" "$1")" = 3 ] && [ "$(grep -cE "^PHASE luminosite2? trames 0 trig 00001291$" "$1")" = 2 ]' _ "$T/r00"

echo "---"
if [ "$ko" -eq 0 ]; then echo "TOUT OK ($ok contrôles)"; else echo "$ko KO, $ok OK"; exit 1; fi
