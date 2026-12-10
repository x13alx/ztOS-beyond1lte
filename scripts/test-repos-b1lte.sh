#!/bin/bash
# test-repos-b1lte : essai rapide (< 30 s) de l'état de repos C2 du S10
# (kernel/beyond1lte/repos : zrepos-b1lte.c et zrepos-seq.h ; option REPOS de
# build-boot ; scripts/seance-repos/repos.sh). Écrit pour ztOS beyond1lte,
# 2026-12-06, branche repos-051 (docs/etudes/etude-repos.md, section 5 : marche R0).
# Sans root, rien sur le téléphone, aucune construction de BOOT.
#
#   scripts/test-repos-b1lte.sh
#
# A : source : dry=1 et cpus=0x04 par défaut ; une seule écriture matérielle
#     (writel_relaxed, dans zr_wr), après la liste blanche et après
#     « if (!dry) » ; pas de psci_cpu_suspend_enter, pas d'idle-states dans
#     nos DT, ni SICD, ni CPD, ni hotplug, ni enter_s2idle, ni .owner sur les
#     pilotes cpuidle ; cœur 0 refusé.
# B : valeurs : le DT relevé (06-live.dts : PSCI, latences, MCT, mct-map)
#     contre les nombres du module ; les tables de Samsung (SAM a412cfa :
#     CPU_INFORM, C2 = 1, porte du MCT), si SAM est lisible.
# C : simulation : zrepos-seq.h TEL QUEL, compilé par le gcc du PC contre un
#     modèle des registres (PMU, BID, MCT) : pour chaque cœur 0 à 7, les
#     écritures de core_off puis core_on, comparées une à une à celles que
#     donnent les tables core00_off à core21_on de Samsung, rejouées sur le
#     même modèle ; attente GRP1 effacée seulement si elle est là ; garde du
#     GRP2 ; liste blanche exacte (tous les décalages balayés) ; écriture
#     hors liste refusée ; MCT : armement, -ETIME si l'heure est passée,
#     écriture non confirmée comptée ; cœur PMU tiré du MPIDR.
# D : compilation de l'objet sur 7.3.7 (W=1, sans avertissement), si une
#     sortie préparée existe (OUT_REPOS, défaut ~/src/capteurs-05/out-hub ;
#     jamais out-b1, l'arbre des BOOT).
# E : choix_repos de build-boot (extrait tel quel) et ses appels.
# F : repos.sh : syntaxe, choix_masque, choix_duree, porte_mct (extraits tels
#     quels), garde-fous présents.
# Variables : DTS, SAM, LINUX, OUT_REPOS.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
D=$SRC/kernel/beyond1lte/repos
C=$D/zrepos-b1lte.c
H=$D/zrepos-seq.h
BB=$SRC/scripts/build-boot-b1lte.sh
RS=$SRC/scripts/seance-repos/repos.sh
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
LINUX=${LINUX:-$HOME/src/capteurs-h2/linux-7.3.7}
OUT_REPOS=${OUT_REPOS:-$HOME/src/capteurs-05/out-hub}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }

# A : source
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
vrai "A2 cpus=0x04 par défaut (R3 : cœur 2 seul)" grep -qx 'static unsigned int cpus = 0x04;' "$C"
egal "A3 writel : une seule fois, dans zr_wr" "zr_wr" \
	"$(awk '/^static .*\(/ { f = $0 } /writel|iowrite|__raw_write/ { sub(/\(.*/, "", f); sub(/.* /, "", f); print f }' "$C" "$H" | sort -u | paste -sd' ')"
corps=$(sed -n '/^static void zr_wr(/,/^}/p' "$C")
egal "A4 zr_wr : liste blanche, puis « if (!dry) », puis writel" "if (!zr_ecritu|if (!dry) {|writel_relaxed" \
	"$(printf '%s\n' "$corps" | grep -E 'zr_ecriture_permise|if \(!dry\)|writel_relaxed' | tr -d '\t' | cut -c1-14 | paste -sd'|')"
vrai "A5 aucune écriture dans l'en-tête autrement que par zr_wr" \
	test -z "$(grep -nE 'writel|iowrite|__raw_write' "$H")"
vrai "A6 pas de psci_cpu_suspend_enter (bit 30 : adresse de reprise nulle)" \
	test -z "$(grep -hE 'psci_cpu_suspend_enter\(' "$C" "$H" | grep -vE '^\s*(\*|/\*|//)')"
vrai "A7 ni SICD, ni CPD, ni hotplug, ni alarme, ni enter_s2idle" \
	test -z "$(grep -niE 'sicd_try|cpd_try|INFORM_CPD|INFORM_SICD|hotplug|alarm|enter_s2idle' "$C" "$H" | grep -v '^\S*:[0-9]*:\s*\*\|//\|no CPD, no SICD\|without SICD')"
vrai "A8 pilotes cpuidle sans .owner (rmmod possible en dry=1)" \
	test -z "$(sed -n '/^static struct cpuidle_driver pilotes/,/^};/p' "$C" | grep -n '\.owner')"
vrai "A9 cœur 0 et bits au-delà de 7 refusés (cpus & ~0xfe)" grep -qF 'if (!cpus || (cpus & ~0xfeU)) {' "$C"
vrai "A10 dry=0 exige suspend_enter et resume" grep -qF 'if (!dry && (!suspend_fn || !resume_fn)) {' "$C"
vrai "A11 dry=0 : arrêt si porte fermée, MCT arrêté ou pas 26 MHz ±1" \
	grep -qF 'if (!porte || !(tcon & ZR_TCON_START) || mct_hz < 25000000 || mct_hz > 27000000) {' "$C"
vrai "A12 le MCT n'est jamais démarré par le module (aucune écriture de START)" \
	test -z "$(grep -n 'ZR_TCON_START' "$C" "$H" | grep -vE 'define|tcon & ZR_TCON_START')"
vrai "A13 dry=1 : C2-sim est WFI, sans TIMER_STOP" \
	bash -c 'sed -n "/if (dry) {/,/} else {/p" "$1" | grep -q "s->enter = zr_entre_wfi;"' _ "$C"
vrai "A14 aucun idle-states dans nos DT (cpuidle-psci resterait sans état)" \
	test -z "$(grep -ln 'idle-states\|cpu-idle-states' "$SRC"/kernel/beyond1lte/*.dts* 2>/dev/null)"
vrai "A15 lecture de la porte avant toute lecture du MCT (ioremap du MCT seulement si elle passe)" \
	bash -c 'grep -A5 "porte = zr_porte(&gate);" "$1" | grep -q "if (porte)" && grep -q "^		mct = ioremap(ZR_MCT_PHYS" "$1"' _ "$C"

# B : valeurs
if [ -r "$DTS" ]; then
	l=$(sed -n '/^\t\tidle-states {/,/^\t\t};/p' "$DTS")
	egal "B1 DT : psci-suspend-param 0x10000 (trois états)" "0x10000 0x10000 0x10000" \
		"$(grep -o 'arm,psci-suspend-param = <0x[0-9a-f]*>' <<<"$l" | grep -o '0x[0-9a-f]*' | paste -sd' ')"
	dt=$(paste -d' ' <(grep -o 'entry-latency-us = <0x[0-9a-f]*>' <<<"$l" | grep -o '0x[0-9a-f]*') \
		<(grep -o 'exit-latency-us = <0x[0-9a-f]*>' <<<"$l" | grep -o '0x[0-9a-f]*') \
		<(grep -o 'min-residency-us = <0x[0-9a-f]*>' <<<"$l" | grep -o '0x[0-9a-f]*') |
		while read -r a b c; do echo "$((a)) + $((b)),$((c))"; done | paste -sd'|')
	mo=$(grep -oE '\.exit_latency = [0-9]+ \+ [0-9]+, \.target_residency = [0-9]+' "$C" | sed 's/.exit_latency = //; s/ .target_residency = //' | paste -sd'|')
	egal "B2 latences (entrée + sortie, résidence) = DT, petits, moyens, gros" "$dt" "$mo"
	vrai "B3 DT : psci smc, cpu_suspend 0xc4000001" \
		bash -c 'grep -A3 "^	psci {" "$1" | grep -q "method = \"smc\"" && grep -A4 "^	psci {" "$1" | grep -q "cpu_suspend = <0xc4000001>"' _ "$DTS"
	vrai "B4 module : 0xC4000001 et 0x10000" bash -c 'grep -q "PSCI_CPU_SUSPEND	0xC4000001" "$1" && grep -q "PSCI_C2_ETAT		0x10000" "$1"' _ "$C"
	m=$(sed -n '/^	mct@10040000 {/,/^	};/p' "$DTS")
	vrai "B5 DT : MCT à 0x10040000, taille 0x800" grep -q 'reg = <0x00 0x10040000 0x800>;' <<<"$m"
	egal "B6 DT : mct-map, G0 et G1 = SPI 466 et 467" "466 467" \
		"$(grep -o 'interrupt-map = <[^>]*>' <<<"$m" | tr -d '<>' | awk '{ printf "%d %d", strtonum($6), strtonum($11) }')"
	vrai "B7 module : SPI 466, MCT 0x10040000 et 0x800" \
		bash -c 'grep -q "spec.param\[1\] = 466;" "$1" && grep -q "ZR_MCT_PHYS		0x10040000UL" "$2" && grep -q "ZR_MCT_TAILLE		0x800" "$2"' _ "$C" "$H"
	vrai "B8 DT : huit CPU, petits 0-3, moyens 4-5, gros 6-7 (idle-states 0x49, 0x4b, 0x4d)" \
		test "$(grep -o 'cpu-idle-states = <0x4[9bd]>' "$DTS" | grep -o '0x4.' | paste -sd' ')" = "0x49 0x49 0x49 0x49 0x4b 0x4b 0x4d 0x4d"
else SAUTE "B1-B8 DT relevé illisible ($DTS)"; fi
sam() { git -C "$SAM" show "a412cfa:drivers/soc/samsung/cal-if/$1" 2>/dev/null; }
if [ -n "$(sam exynos9820/flexpmu_cal_cpu_exynos9820.h | head -1)" ]; then
	egal "B9 SAM : CPU_INFORM 0x15860000 + 0x0860 + 4 × cœur" "0x0860 0x0864 0x0868 0x086c 0x0870 0x0874 0x0878 0x087c" \
		"$(sam exynos9820/flexpmu_cal_powermode_exynos9820.h | grep -o 'PMUCAL_CPU_INFORM([0-7], 0x15860000, 0x0[0-9a-f]*)' | grep -o '0x0[0-9a-f]*)' | tr -d ')' | paste -sd' ')"
	vrai "B10 SAM : CPU_INFORM_C2 = 1" bash -c 'grep -q "#define CPU_INFORM_C2[[:space:]]*(1)"' <<<"$(sam exynos9820/flexpmu_cal_define_exynos9820.h)"
	egal "B11 SAM : porte du MCT, CMU_PERIS + 0x202c ; MANUAL 20, CG_VAL 21, AUTO 28" "0x202c 21 20 28" \
		"$(sam exynos9820/cmucal-sfr.c | grep -E 'SFR\(CLK_CON_GAT_GOUT_BLK_PERIS_UID_MCT_IPCLKPORT_PCLK,|SFR_ACCESS\(CLK_CON_GAT_GOUT_BLK_PERIS_UID_MCT_IPCLKPORT_PCLK_' | grep -oE ', (0x202c|[0-9]+), ' | head -4 | tr -d ', ' | paste -sd' ')"
	egal "B12 SAM : 16 tables core00_on à core21_off (8 cœurs)" 16 \
		"$(sam exynos9820/flexpmu_cal_cpu_exynos9820.h | sed '/^#else/q' | grep -cE '^struct pmucal_seq core(0[0-3]|[12][01])_o(n|ff)\[\]')"
else SAUTE "B9-B12 SAM illisible ($SAM)"; fi

# C : simulation, zrepos-seq.h tel quel contre un modèle
cat > "$T/modele.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <errno.h>
typedef uint32_t u32; typedef uint64_t u64; typedef int64_t s64;
#include "zrepos-seq.h"
static u32 reg[3][0x2000 / 4];
static const char *nom[3] = { "PMU", "BID", "MCT" };
static int trace = 1, refus, wstat_muet;
static u64 cnt, pas = 1;
static u32 zr_rd(enum zr_blk b, u32 off)
{
	if (b == ZR_MCT && off == ZR_MCT_G_CNT_L) { u32 v = (u32)cnt; cnt += pas; return v; }
	if (b == ZR_MCT && off == ZR_MCT_G_CNT_U) return (u32)(cnt >> 32);
	return reg[b][off / 4];
}
static void zr_wr(enum zr_blk b, u32 off, u32 v)
{
	if (!zr_ecriture_permise(b, off)) { refus++; return; }
	if (trace) printf("%s 0x%04x 0x%08x\n", nom[b], off, v);
	if (b == ZR_BID && off == ZR_GRP1_CLEAR) { reg[b][ZR_GRP1_PEND / 4] &= ~v; return; }
	if (b == ZR_BID && off == ZR_GRP2_CLEAR) { reg[b][ZR_GRP2_PEND / 4] &= ~v; return; }
	if (b == ZR_MCT && (off == ZR_MCT_G_WSTAT || off == ZR_MCT_G_INT_CSTAT)) { reg[b][off / 4] &= ~v; return; }
	reg[b][off / 4] = v;
	if (b == ZR_MCT && !wstat_muet) {
		if (off == ZR_MCT_G_COMP0_L) reg[b][ZR_MCT_G_WSTAT / 4] |= ZR_WSTAT_COMP0_L;
		if (off == ZR_MCT_G_COMP0_U) reg[b][ZR_MCT_G_WSTAT / 4] |= ZR_WSTAT_COMP0_U;
		if (off == ZR_MCT_G_TCON) reg[b][ZR_MCT_G_WSTAT / 4] |= ZR_WSTAT_TCON;
	}
}
static int zr_attend(enum zr_blk b, u32 off, u32 bit) { return (reg[b][off / 4] & bit) ? 0 : -1; }
static void neuf(void) { memset(reg, 0, sizeof(reg)); reg[ZR_BID][ZR_GRP1_PEND / 4] = 0xffff; reg[ZR_BID][ZR_GRP2_PEND / 4] = 0xff; }
int main(int argc, char **argv)
{
	(void)argc;
	const char *q = argv[1];
	unsigned int c, b, off;
	if (!strcmp(q, "seq")) {	/* core_off puis core_on d'un cœur, état neuf */
		c = atoi(argv[2]); neuf();
		zr_coeur_eteint(c, 0); printf("--\n"); zr_coeur_allume(c, 0);
	} else if (!strcmp(q, "pend0")) {	/* rien en attente : aucun effacement */
		memset(reg, 0, sizeof(reg)); zr_coeur_eteint(3, 0);
	} else if (!strcmp(q, "garde")) {	/* cœur 1 en C2, son bit GRP2 perdu ; cœur 2 entre */
		memset(reg, 0, sizeof(reg)); trace = 0;
		u32 r = zr_coeur_eteint(2, 0x02);
		printf("rendu 0x%02x GRP2 0x%02x\n", r, reg[ZR_BID][ZR_GRP2_ENABLE / 4]);
		reg[ZR_BID][ZR_GRP2_ENABLE / 4] = 0x04;	/* le bit du cœur 1 de nouveau perdu */
		r = zr_coeur_allume(2, 0x02);
		printf("rendu 0x%02x GRP2 0x%02x\n", r, reg[ZR_BID][ZR_GRP2_ENABLE / 4]);
	} else if (!strcmp(q, "permis")) {	/* tous les décalages, liste des permis */
		for (b = 0; b < 3; b++)
			for (off = 0; off < (b == 0 ? 0x8000u : b == 1 ? 0x1000u : 0x800u); off += 4)
				if (zr_ecriture_permise(b, off)) printf("%s 0x%04x\n", nom[b], off);
	} else if (!strcmp(q, "refus")) {	/* écritures hors liste : refusées, rien d'écrit */
		trace = 0; memset(reg, 0, sizeof(reg));
		zr_wr(ZR_PMU, 0x0880, 1); zr_wr(ZR_PMU, 0x1004, 1); zr_wr(ZR_BID, 0x0108, 1); zr_wr(ZR_BID, 0x0204, 1); zr_wr(ZR_MCT, 0x0300, 1); zr_wr(ZR_MCT, 0x0100, 1);
		printf("refus %d PMU880 %u STATUS %u BID108 %u MCT100 %u\n", refus, reg[0][0x880 / 4], reg[0][0x1004 / 4], reg[1][0x108 / 4], reg[2][0x100 / 4]);
	} else if (!strcmp(q, "mct")) {	/* armement : pas, cycles, muet */
		unsigned int mal = 0; int r;
		pas = strtoull(argv[2], 0, 0); wstat_muet = atoi(argv[4]); trace = 0;
		memset(reg, 0, sizeof(reg)); cnt = 0xfffffff0ull; reg[2][ZR_MCT_G_TCON / 4] = ZR_TCON_START; reg[2][ZR_MCT_G_INT_CSTAT / 4] = 1;
		r = zr_mct_arme(strtoull(argv[3], 0, 0), &mal);
		printf("ret %d mal %u TCON 0x%x ENB 0x%x CSTAT 0x%x COMP 0x%08x%08x\n", r, mal, reg[2][ZR_MCT_G_TCON / 4],
		       reg[2][ZR_MCT_G_INT_ENB / 4], reg[2][ZR_MCT_G_INT_CSTAT / 4], reg[2][ZR_MCT_G_COMP0_U / 4], reg[2][ZR_MCT_G_COMP0_L / 4]);
	} else if (!strcmp(q, "core")) {
		printf("%u\n", zr_core(strtoull(argv[2], 0, 0), strtoul(argv[3], 0, 0)));
	}
	return refus ? 3 : 0;
}
EOF
if gcc -Wall -Wextra -Werror -Wno-unused-function -I"$D" -o "$T/modele" "$T/modele.c" 2> "$T/cc.txt"; then
	OK "C1 zrepos-seq.h compilé tel quel (gcc -Wall -Wextra -Werror)"
	# séquences attendues : les tables de Samsung rejouées sur le même modèle
	# (état neuf : tout à 0, GRP1_PEND 0xffff, GRP2_PEND 0xff ; CPU_INFORM en premier)
	if [ -n "$(sam exynos9820/flexpmu_cal_cpu_exynos9820.h | head -1)" ]; then
		sam exynos9820/flexpmu_cal_cpu_exynos9820.h | sed '/^#else/q' > "$T/cpu.h"
		for c in 0 1 2 3 4 5 6 7; do
			# tables de Samsung par grappe : core00-03, core10-11, core20-21
			n=$(printf %02d $((c < 4 ? c : c < 6 ? 10 + c - 4 : 20 + c - 6)))
			awk -v c="$c" -v n="$n" '
			function v(x) { return strtonum(x) }
			function bits(s) { gsub(/[()]/, "", s); split(s, p, "<<"); return v(p[1]) * 2 ^ v(p[2]) }
			function ecrit(base, off, val,  k) { k = base "/" off; printf "%s 0x%04x 0x%08x\n", (base == 0x15860000 ? "PMU" : "BID"), off, val
				if (off == 0x010c) r[base "/" 0x0108] = and(r[base "/" 0x0108], compl(val))
				else if (off == 0x020c) r[base "/" 0x0208] = and(r[base "/" 0x0208], compl(val))
				else r[k] = val }
			BEGIN { r[0x15870000 "/" 0x0108] = 0xffff; r[0x15870000 "/" 0x0208] = 0xff }
			$0 ~ "^struct pmucal_seq core" n "_(on|off)\\[\\]" { t = ($0 ~ /_off/) ? "off" : "on"; s[t] = ""; dans = t; next }
			dans != "" && /^};/ { dans = ""; next }
			dans != "" && /PMUCAL_SEQ_DESC/ { s[dans] = s[dans] $0 "\n" }
			END {
				ecrit(0x15860000, 0x0860 + 4 * c, 1); joue(s["off"]); print "--"
				ecrit(0x15860000, 0x0860 + 4 * c, 0); joue(s["on"])
			}
			function joue(txt,  n, L, i, f, base, off, m, val, pb, po, pm) {
				n = split(txt, L, "\n")
				for (i = 1; i <= n; i++) {
					if (L[i] == "") continue
					sub(/.*PMUCAL_SEQ_DESC\(/, "", L[i]); sub(/\),?[[:space:]]*$/, "", L[i])
					split(L[i], f, /,[[:space:]]*/)
					base = v(f[3]); off = v(f[4]); m = bits(f[5]); val = bits(f[6])
					if (f[1] == "PMUCAL_WRITE") ecrit(base, off, or(and(r[base "/" off], compl(m)), val))
					else if (f[1] == "PMUCAL_CLEAR_PEND") { pb = v(f[7]); po = v(f[8]); pm = bits(f[9])
						if (and(r[pb "/" po], pm)) ecrit(base, off, val) }
					else print "INCONNU " f[1]
				}
			}' "$T/cpu.h" > "$T/sam$c.txt"
			"$T/modele" seq "$c" > "$T/zr$c.txt"
			if [ -s "$T/sam$c.txt" ] && cmp -s "$T/sam$c.txt" "$T/zr$c.txt"; then
				OK "C2.$c cœur $c : core_off et core_on = tables core${n}_off / core${n}_on de Samsung ($(grep -vc -- -- "$T/zr$c.txt") écritures)"
			else KO "C2.$c cœur $c : écart avec Samsung"; diff "$T/sam$c.txt" "$T/zr$c.txt" | head -20; fi
		done
	else SAUTE "C2 SAM illisible : tables de Samsung non rejouées"; fi
	egal "C3 cœur 2, ordre exact (INFORM, GRP2_EN, GRP1 bit 2 et bit 10, INT_EN ; puis l'inverse)" \
		"PMU 0x0868 0x00000001|BID 0x0200 0x00000004|BID 0x010c 0x00000004|BID 0x010c 0x00000400|PMU 0x1144 0x00000008|--|PMU 0x0868 0x00000000|BID 0x0200 0x00000000|BID 0x020c 0x00000004|PMU 0x1144 0x00000000" \
		"$("$T/modele" seq 2 | paste -sd'|')"
	egal "C4 rien en attente : aucun effacement GRP1" "PMU 0x086c 0x00000001|BID 0x0200 0x00000008|PMU 0x11c4 0x00000008" \
		"$("$T/modele" pend0 | paste -sd'|')"
	egal "C5 garde : bit du cœur 1 (en C2) remis à l'entrée et à la sortie du cœur 2" "rendu 0x02 GRP2 0x06|rendu 0x02 GRP2 0x02" \
		"$("$T/modele" garde | paste -sd'|')"
	egal "C6 liste blanche exacte (PMU INFORM et INT_EN, BID 10c 200 20c, MCT 200 204 240 244 248 24c)" \
		"PMU 0x0860|PMU 0x0864|PMU 0x0868|PMU 0x086c|PMU 0x0870|PMU 0x0874|PMU 0x0878|PMU 0x087c|PMU 0x1044|PMU 0x10c4|PMU 0x1144|PMU 0x11c4|PMU 0x1344|PMU 0x13c4|PMU 0x1544|PMU 0x15c4|BID 0x010c|BID 0x0200|BID 0x020c|MCT 0x0200|MCT 0x0204|MCT 0x0240|MCT 0x0244|MCT 0x0248|MCT 0x024c" \
		"$("$T/modele" permis | paste -sd'|')"
	egal "C7 écritures hors liste : 6 refusées, aucune faite" "refus 6 PMU880 0 STATUS 0 BID108 0 MCT100 0" \
		"$("$T/modele" refus)"
	tout=1
	for c in 0 1 2 3 4 5 6 7; do "$T/modele" seq "$c" > /dev/null || tout=0; done
	vrai "C8 aucune écriture refusée dans les séquences des 8 cœurs" test "$tout" = 1
	# MCT : compteur à 0xfffffff0 (passage du mot haut), 1 par lecture
	egal "C9 MCT : armé 5200 cycles plus loin (200 us), COMP0 et INT_ENB, rien de refusé" \
		"ret 0 mal 0 TCON 0x101 ENB 0x1 CSTAT 0x0 COMP 0x0000000100001440" "$("$T/modele" mct 1 5200 0)"
	r=$("$T/modele" mct 100000 10 0)
	egal "C10 MCT : heure passée pendant l'armement -> -ETIME (-62), comparateur et interruption coupés" \
		"ret -62 TCON 0x100 ENB 0x0" "$(awk '{ print $1, $2, $5, $6, $7, $8 }' <<<"$r")"
	egal "C11 MCT : statut d'écriture jamais venu -> 4 écritures comptées" "ret 0 mal 4" \
		"$("$T/modele" mct 1 5200 1 | awk '{ print $1, $2, $3, $4 }')"
	egal "C12 cœur PMU : A55 et A75 (Aff1), M4 (Samsung 0x53, 6 + Aff0)" "0 2 3 5 6 7" \
		"$(for a in "0x81000000 0x41" "0x81000200 0x41" "0x81000300 0x41" "0x81000500 0x41" "0x80000100 0x53" "0x80000101 0x53"; do "$T/modele" core $a; done | paste -sd' ')"
else KO "C1 compilation du modèle"; head -20 "$T/cc.txt"; fi

# D : objet noyau
if [ -f "$OUT_REPOS/include/generated/autoconf.h" ] && grep -q '^CONFIG_CPU_IDLE=y' "$OUT_REPOS/.config"; then
	mkdir -p "$T/m"; cp "$C" "$H" "$D/Kbuild" "$T/m/"
	if make -s -C "$LINUX" O="$OUT_REPOS" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
		zrepos-b1lte.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/zrepos-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "D objet compilé sur 7.3.7, W=1, sans avertissement"
	else KO "D compilation"; head -20 "$T/cc.txt"; fi
else SAUTE "D sortie préparée absente ($OUT_REPOS)"; fi

# E : choix_repos de build-boot, tel quel
sed -n '/^# >>> repos$/,/^# <<< repos$/p' "$BB" > "$T/choix.sh"
if [ -s "$T/choix.sh" ]; then
	# shellcheck source=/dev/null
	. "$T/choix.sh"
	egal "E1 REPOS vide ou 0 : 0 (BOOT de tous les jours)" "0 0 0" \
		"$(choix_repos "" root) $(choix_repos 0 root) $(choix_repos 0 man)"
	egal "E2 REPOS=1 root : 1" 1 "$(choix_repos 1 root)"
	vrai "E3 REPOS=1 hors root, REPOS=2, REPOS=oui : refusés" \
		bash -c '. "$1"; ! choix_repos 1 man 2>/dev/null && ! choix_repos 1 rescue1 2>/dev/null && ! choix_repos 2 root 2>/dev/null && ! choix_repos oui root 2>/dev/null' _ "$T/choix.sh"
	vrai "E4 build-boot : choix_repos appelé avec arrêt" grep -qx 'RE=$(choix_repos "${REPOS:-0}" "$PROFILE") || exit 1' "$BB"
	vrai "E5 build-boot : module dans OUT/NOM.essai, jamais dans l'initramfs" \
		bash -c 'grep -q "ESSAI_MODS=\"\$ESSAI_MODS zrepos-b1lte.ko\"" "$1" && grep -qxF "	grep -q '"'"'zrepos'"'"' \"\$LIST\" && { echo \"root : module de repos dans l'"'"'initramfs\" >&2; exit 1; }" "$1"' _ "$BB"
	vrai "E6 build-boot : modinfo exige dry=1 et cpus=0x04 par défaut, sans dépendance ni alias" \
		bash -c 'grep -q "grep -q '"'"'^dry:1 (default): '"'"'" "$1" && grep -q "default 0x04" "$1"' _ "$BB"
	vrai "E7 build-boot : REPOS ne touche ni au DT ni à la configuration" \
		test -z "$(grep -nE '\$RE|REPOS' "$BB" | grep -E 'dtsi|scripts/config|olddefconfig|\.config|printf')"
	vrai "E8 build-boot : syntaxe (bash -n)" bash -n "$BB"
	egal "E9 modinfo du module : descriptions de dry et cpus (texte du source)" \
		'"1 (default): read and log only, both states are WFI; 0: real C2"|"mask of the CPUs given C2, cpu0 excluded (default 0x04: core 2)"' \
		"$(grep -oE 'MODULE_PARM_DESC\((dry|cpus), "[^"]*"' "$C" | sed -E 's/^[^,]*, //' | paste -sd'|')"
else KO "E extraction de choix_repos ratée"; fi

# F : repos.sh
# F0 : mesure_mct, le vrai, contre un faux devmem qui compte à HZ sur l'horloge
# monotone, lent et irrégulier comme un téléphone chargé
sed -n '/^# >>> repos-mct$/,/^# <<< repos-mct$/p' "$RS" > "$T/mct.sh"
mkdir -p "$T/fb"
printf '#!/bin/sh\nexec "$@"\n' > "$T/fb/sudo"
printf '#!/bin/sh\nsleep 0.0$(( $$ %% 9 ))\npython3 -I -c "import time; print(hex(time.monotonic_ns() * ${FAUX_HZ:-26000000} // 10**9 & 0xffffffff))"\n' > "$T/fb/devmem"
chmod +x "$T/fb/sudo" "$T/fb/devmem"
# l'ancien calcul, sur le même faux : faux de plusieurs %
a=$(PATH=$T/fb:$PATH devmem 0x10040100 32); sleep 1; b=$(PATH=$T/fb:$PATH devmem 0x10040100 32); v=$(((b - a) & 0xffffffff))
m=$(. "$T/mct.sh"; PATH=$T/fb:$PATH mesure_mct); hz=$(sed -n 's/^mediane //p' <<<"$m")
vrai "F0a mesure_mct : 26 MHz à 2 % près malgré des lectures lentes (ancien calcul : $v Hz)" test "${hz:-0}" -ge 25480000 -a "${hz:-0}" -le 26520000
vrai "F0b mesure_mct : trois mesures, temps mesuré et incertitude affichés" test "$(grep -c 'en 1\.[0-9]* s : [0-9]* Hz (incertitude' <<<"$m")" = 3
m=$(. "$T/mct.sh"; FAUX_HZ=28068437 PATH=$T/fb:$PATH mesure_mct); hz=$(sed -n 's/^mediane //p' <<<"$m")
vrai "F0c mesure_mct : un vrai 28,07 MHz reste vu hors tolérance" test "${hz:-0}" -gt 26520000
# F0e : wdt_vu, le vrai : faux dmesg qui ne dit « wdt: alive » qu'à 65 s de marche
sed -n '/^# >>> repos-wdt$/,/^# <<< repos-wdt$/p' "$RS" > "$T/wdt.sh"
printf '#!/bin/sh
read u < "$FAUX_UP"; u=${u%%%%.*}; [ "$u" -lt "${FAUX_ALIVE:-65}" ] || echo "zboot| wdt: alive, 12 reloads"
' > "$T/fb/dmesg"
printf '#!/bin/sh
read u < "$FAUX_UP"; echo "$((${u%%%%.*} + 5)).00" > "$FAUX_UP"
' > "$T/fb/sleep"; chmod +x "$T/fb/dmesg" "$T/fb/sleep"
wdt() { echo "$1.00" > "$T/up"; (. "$T/wdt.sh"; FAUX_UP=$T/up FAUX_ALIVE=${2:-65} REPOS_UPTIME=$T/up PATH=$T/fb:$PATH wdt_vu); }
wdt 60 > "$T/w.txt"; r=$?
vrai "F0e wdt_vu : lancé à 60 s de marche, attend la ligne (venue à 65 s)" test "$r" = 0 -a "$(cut -d. -f1 "$T/up")" = 65 -a -s "$T/w.txt"
wdt 300 > "$T/w.txt"; r=$?
vrai "F0f wdt_vu : ligne déjà là, aucune attente" test "$r" = 0 -a ! -s "$T/w.txt"
wdt 60 9999 > /dev/null; r=$?
vrai "F0g wdt_vu : jamais de ligne : échec à 120 s de marche, pas avant" test "$r" = 1 -a "$(cut -d. -f1 "$T/up")" = 120
sed -n '/^# >>> repos-retours$/,/^# <<< repos-retours$/p' "$RS" > "$T/ret.sh"
jr() { (. "$T/ret.sh"; juge_retours "$@"); }
vrai "F0h juge_retours : le téléphone (172 sur 25156, 0xC4000001) : toléré" bash -c '. "$1"; juge_retours 172 -1006632959 25156 | grep -q "6 pour mille"' _ "$T/ret.sh"
vrai "F0i juge_retours : aucun retour : rien à dire" jr 0 0 25156
vrai "F0j juge_retours : plus de 5 % des entrées : écart" bash -c '. "$1"; ! juge_retours 1300 -1006632959 25156 > /dev/null' _ "$T/ret.sh"
vrai "F0k juge_retours : autre valeur rendue (refus PSCI -3) : écart, même une seule fois" bash -c '. "$1"; ! juge_retours 1 -3 25156 > /dev/null' _ "$T/ret.sh"
vrai "F0l juge_retours : des retours sans aucune entrée : écart" bash -c '. "$1"; ! juge_retours 3 -1006632959 0 > /dev/null' _ "$T/ret.sh"
vrai "F0m repos.sh : c2_returned jugé par juge_retours, plus exigé à 0" bash -c 'grep -q "j=\$(juge_retours" "$1" && grep -q "^for f in bid_lost mct_late_events mct_ecrit_mal refus; do" "$1"' _ "$RS"
vrai "F0d repos.sh : médiane exigée dans 26 MHz ± 2 %" grep -qF '[ "$hz" -ge 25480000 ] && [ "$hz" -le 26520000 ]' "$RS"
vrai "F1 repos.sh : syntaxe (bash -n)" bash -n "$RS"
sed -n '/^# >>> repos-choix$/,/^# <<< repos-choix$/p' "$RS" > "$T/rs.sh"
if [ -s "$T/rs.sh" ]; then
	# shellcheck source=/dev/null
	. "$T/rs.sh"
	egal "F2 masques acceptés (R3, R4, R5), défaut 0x04" "0x04 0x04 0x0c 0x0e 0x3e 0xfe" \
		"$(choix_masque) $(choix_masque 0x04) $(choix_masque 0x0c) $(choix_masque 0x0e) $(choix_masque 0x3e) $(choix_masque 0xfe)"
	n=0
	for m in 0x01 0x05 0xff 0x0d 4 0x4 0x00 "0x04;" x; do choix_masque "$m" > /dev/null 2>&1 && n=$((n + 1)); done
	egal "F3 masques refusés (cœur 0, 0xff, forme non exacte)" 0 "$n"
	egal "F4 durées : défaut 600 ; 60 et 7200 acceptés" "600 60 7200" "$(choix_duree) $(choix_duree 60) $(choix_duree 7200)"
	n=0
	for d in 59 7201 0 060 1e3 -60 600s ""; do [ -z "$d" ] && continue; choix_duree "$d" > /dev/null 2>&1 && n=$((n + 1)); done
	egal "F5 durées refusées" 0 "$n"
	egal "F6 porte_mct (ra_get_gate) : manuelle ouverte, manuelle fermée, auto, toujours" "1 0 0 1" \
		"$(porte_mct 0x00300000) $(porte_mct 0x00100000) $(porte_mct 0x10000000) $(porte_mct 0x00000000)"
else KO "F extraction des fonctions de repos.sh ratée"; fi
vrai "F7 la porte est lue avant le MCT, arrêt si elle est fermée" \
	bash -c 'a=$(grep -n "lis 0x1002202c" "$1" | cut -d: -f1); b=$(grep -n "lis 0x10040" "$1" | head -1 | cut -d: -f1); [ -n "$a" ] && [ "$a" -lt "$b" ] && grep -q "porte du MCT fermee" "$1"' _ "$RS"
vrai "F8 devmem seulement à deux arguments (lecture)" \
	test -z "$(grep -nE 'devmem [^ ]+ 32 [^ ]' "$RS")"
vrai "F9 dry=0 seulement après accord, une seule fois" \
	bash -c 'a=$(grep -n "^accord " "$1" | cut -d: -f1); b=$(grep -n "^sudo insmod .*dry=0 cpus" "$1" | cut -d: -f1); [ "$(grep -c "^sudo insmod .*dry=0" "$1")" = 1 ] && [ -n "$a" ] && [ "$a" -lt "$b" ]' _ "$RS"
vrai "F10 rien ne crée /run/zboot.nopet ; câble, batterie, wdt contrôlés" \
	bash -c '! grep -qE "(touch|>) */run/zboot.nopet" "$1" && grep -q "/run/zbatt/online" "$1" && grep -q "wdt: alive" "$1"' _ "$RS"
vrai "F11 ~/repos.txt, terminé par FIN" bash -c 'grep -q "^SORTIE=\$HOME/repos.txt$" "$1" && grep -q "echo FIN" "$1"' _ "$RS"
vrai "F12 empreintes et version du noyau vérifiées avant tout insmod" \
	bash -c 'a=$(grep -n "sha256sum -c SHA256SUMS" "$1" | cut -d: -f1); b=$(grep -n "vermagic" "$1" | head -1 | cut -d: -f1); c=$(grep -n "sudo insmod" "$1" | head -1 | cut -d: -f1); [ "$a" -lt "$c" ] && [ "$b" -lt "$c" ]' _ "$RS"
vrai "F13 repère du BOOT d'essai unique, puis séance, avant le dossier et tout insmod" \
	bash -c 'o=$(grep -nE "zboot..essai=051. /proc/cmdline .. stop|zseance-b1lte prendre repos .. stop|^cd ..ESSAI|^sudo insmod" "$1" | cut -d: -f2 | cut -c1-9 | head -4 | paste -sd,); [ "$o" = "grep -qw ,sh /usr/l,cd \"\$ESSA,sudo insm" ]' _ "$RS"

echo "== $ok OK, $ko KO (test-repos-b1lte, $saute sautés)"
[ "$ko" = 0 ]
