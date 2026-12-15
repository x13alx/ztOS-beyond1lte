/*
 * test-son-endurance.c : l'endurance du chemin d'appel du pilote du son, en
 * simulation (0.6, shell 14, suite 2, lot 2). Compilé par
 * scripts/test-son-endurance-b1lte.sh avec la section « chemin d'appel » de
 * snd-zrn-abox-b1lte.c, extraite telle quelle (appel.c) et ses constantes
 * (const.h). Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
 * 2026-12-14, branche 06-s14-son.
 *
 * Mille appels pris et raccrochés, tirés au hasard avec une graine fixe :
 * sortie au début (écouteur, haut-parleur, casque Bluetooth), bascules
 * pendant l'appel (vers et depuis le casque compris), capture ouverte avant
 * certains appels (elle cède au décroché). Le pilote fait pour de bon (mode
 * réel) sur de faux registres (ABOX, CMU, broches) et de faux DSP, micros,
 * flux. Après chaque appel : chaque registre rendu à sa valeur d'avant
 * l'appel (et d'avant la capture), aucun DMA d'appel ouvert, WDMA4 arrêté,
 * micros éteints, contrôles du DSP de l'appel à Off, aucune voie posée.
 */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <string.h>
#include <errno.h>
typedef unsigned int u32;
static void muet(const char *f, ...) { (void)f; }
#define ZLOG "snd-zrn-abox-b1lte: "
#define __iomem
#define pr_info(...) muet(__VA_ARGS__)
#define pr_warn(...) muet(__VA_ARGS__)
#define module_param(a, b, c)
#define module_param_cb(a, b, c, d)
#define MODULE_PARM_DESC(a, b)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define BIT(n) (1U << (n))
#define DIV_ROUND_CLOSEST(a, b) (((a) + (b) / 2) / (b))
#define CALL_BYTES 16384
#define CALL_PERIOD_BYTES 1280
struct kernel_param { int x; };
struct kernel_param_ops { int (*set)(const char *, const struct kernel_param *); int (*get)(char *, const struct kernel_param *); };
static int param_get_int(char *b, const struct kernel_param *k) { (void)b; (void)k; return 0; }
static int kstrtobool(const char *s, bool *r) { if (*s == '1') { *r = true; return 0; } if (*s == '0') { *r = false; return 0; } return -EINVAL; }
#include "const.h"

static bool booted = true, seance_son = true;
static int vss_cp = 1, call_on, call_rate = 48000;
static char rbuf[CALL_BYTES], wbuf[CALL_BYTES];
static void *call_r = rbuf, *call_w = wbuf;

/* --- les faux matériels, avec leur état */
static u32 faux_sfr[0x4000 / 4], faux_cmu[0x2000 / 4], faux_pins[0x100 / 4];
static unsigned char *sfr = (unsigned char *)faux_sfr;
static unsigned char *cmu = (unsigned char *)faux_cmu, *pins = (unsigned char *)faux_pins;
static u32 *faux_bloc(void *p)
{
	unsigned char *c = p;
	if (c >= sfr && c < sfr + sizeof(faux_sfr)) return &faux_sfr[(c - sfr) / 4];
	if (c >= cmu && c < cmu + sizeof(faux_cmu)) return &faux_cmu[(c - cmu) / 4];
	if (c >= pins && c < pins + sizeof(faux_pins)) return &faux_pins[(c - pins) / 4];
	return NULL;
}
static u32 readl(void *p) { u32 *m = faux_bloc(p); return m ? *m : 0; }
static int hors_bloc;
static void writel(u32 v, void *p) { u32 *m = faux_bloc(p); if (m) *m = v; else hors_bloc++; }
static void *ioremap(unsigned long pa, int n) { (void)pa; (void)n; return rbuf; }
static void iounmap(void *p) { (void)p; }

static int dma_ouverts;		/* RDMA4 et WDMA2 : OPEN moins CLOSE */
static int ipc_send(const u32 *w, int n) { (void)w; (void)n; return 0; }
static int dma_msg(u32 ipc, u32 ch, u32 type, u32 a, u32 b, u32 c)
{
	(void)ipc; (void)ch; (void)a; (void)b; (void)c;
	if (type == PCM_PLTDAI_OPEN) dma_ouverts++;
	if (type == PCM_PLTDAI_CLOSE) dma_ouverts--;
	return 0;
}
static bool rt_on, vi_on, mics_on, cap_ouverte;
static int amps_on;
static void rt_for_call(bool on) { rt_on = on; }
static void vi_start(void) { vi_on = true; }
static void vi_stop(void) { vi_on = false; }
static void amps_power(bool on) { if (!on) amps_on = 0; }
static void amps_apply(void) { amps_on = 1; }
static int config_msg(u32 type, u32 a, u32 b) { (void)type; (void)a; (void)b; return 0; }
/* les contrôles du DSP de l'appel : leur dernier état */
static char ctl_vpcmin[8] = "Off", ctl_wdma1[8] = "Off", ctl_rdma6[8] = "Off";
static int comp_set_enum(const char *n, const char *x)
{
	if (!strcmp(n, "VPCMIN_DAI0_EN")) snprintf(ctl_vpcmin, sizeof(ctl_vpcmin), "%s", x);
	if (!strcmp(n, "WDMA1_EN")) snprintf(ctl_wdma1, sizeof(ctl_wdma1), "%s", x);
	if (!strcmp(n, "RDMA6_EN")) snprintf(ctl_rdma6, sizeof(ctl_rdma6), "%s", x);
	return 0;
}
static int call_mics(bool on, bool hp) { (void)hp; if (on && (mics_on || cap_ouverte)) return -EBUSY; mics_on = on; return 0; }
static int call_mics_gain(bool hp) { (void)hp; return 0; }
static int call_mic_bits(void) { return 32; }
static unsigned int call_graph_wait(void) { return 1000; }
/* la capture : à l'ouverture, NSRC0 sur UAIF0 et SIFM0 vers WDMA (comme
 * cap_open) ; cap_ecarte la ferme et rend ces deux registres */
static u32 cap_r1, cap_s0;
static int captures_ecartees;
static void capture_ouvre(void)
{
	cap_r1 = faux_sfr[ABOX_ROUTE_CTRL1 / 4];
	cap_s0 = faux_sfr[ABOX_SPUM_CTRL0 / 4];
	faux_sfr[ABOX_ROUTE_CTRL1 / 4] = (cap_r1 & ~0xfU) | 8;
	faux_sfr[ABOX_SPUM_CTRL0 / 4] = cap_s0 & ~BIT(7);
	mics_on = true;
	cap_ouverte = true;
}
static int cap_ecarte(bool real, int *k)
{
	(void)k;
	if (!real || !cap_ouverte)
		return 0;
	mics_on = false;
	faux_sfr[ABOX_ROUTE_CTRL1 / 4] = (faux_sfr[ABOX_ROUTE_CTRL1 / 4] & ~0xfU) | (cap_r1 & 0xf);
	if (cap_s0 & BIT(7))
		faux_sfr[ABOX_SPUM_CTRL0 / 4] |= BIT(7);
	cap_ouverte = false;
	captures_ecartees++;
	return 1;
}
static int param_set_int(const char *s, const struct kernel_param *k);
#define memset(p, v, n) ((void)(v), (void)(n), (p))

#include "appel.c"

static int param_set_int(const char *s, const struct kernel_param *k) { (void)k; call_speaker = atoi(s); return 0; }

/* un générateur à nous (graine fixe, mêmes tirages partout) */
static unsigned long long graine = 20261214ULL;
static unsigned hasard(unsigned n)
{
	graine = graine * 6364136223846793005ULL + 1442695040888963407ULL;
	return (unsigned)(graine >> 33) % n;
}

static void parle(int v)
{
	char b[4];
	snprintf(b, sizeof(b), "%d", v);
	call_speaker_ops.set(b, NULL);
}

int main(int argc, char **argv)
{
	u32 base_sfr[sizeof(faux_sfr) / 4], base_cmu[sizeof(faux_cmu) / 4], base_pins[sizeof(faux_pins) / 4];
	int n = argc > 1 ? atoi(argv[1]) : 1000, i, j, ko = 0, bt = 0, bascules = 0, vers_bt = 0, depuis_bt = 0;

	call_mode = 2;
	call_voies = 1;
	call_bt = 1;
	call_amp_mask = 2;
	/* des registres « comme trouvés », tous différents de ce qu'un appel écrit */
	for (i = 0; i < (int)(sizeof(faux_sfr) / 4); i++)
		faux_sfr[i] = 0xa5000000u | (u32)i * 0x9e37u;
	for (i = 0; i < (int)(sizeof(faux_cmu) / 4); i++)
		faux_cmu[i] = 0x10000000u | (u32)i * 0x1234u;
	for (i = 0; i < (int)(sizeof(faux_pins) / 4); i++)
		faux_pins[i] = 0x00330000u | (u32)i;
	faux_sfr[ABOX_SPUS_CTRL5 / 4] = 0x00000a53;	/* le convertisseur du flux 4 : 3 */
	for (i = 0; i < n; i++) {
		int depart = (int)hasard(3), b = (int)hasard(4), avant;
		const char *quoi = NULL;

		memcpy(base_sfr, faux_sfr, sizeof(base_sfr));
		memcpy(base_cmu, faux_cmu, sizeof(base_cmu));
		memcpy(base_pins, faux_pins, sizeof(base_pins));
		if (hasard(5) == 0)
			capture_ouvre();
		parle(depart);
		bt += depart == 2;
		call_ops.set("1", NULL);
		for (j = 0; j < b; j++) {
			int v = (int)hasard(3);

			avant = call_speaker;
			parle(v);
			if (v != avant) {
				bascules++;
				vers_bt += v == 2;
				depuis_bt += avant == 2;
			}
		}
		call_ops.set("0", NULL);
		if (memcmp(base_sfr, faux_sfr, sizeof(base_sfr)) || memcmp(base_cmu, faux_cmu, sizeof(base_cmu)) ||
		    memcmp(base_pins, faux_pins, sizeof(base_pins))) {
			for (j = 0; j < (int)(sizeof(faux_sfr) / 4); j++)
				if (base_sfr[j] != faux_sfr[j]) {
					printf("appel %d : sfr+%04x vaut %08x, %08x avant l'appel\n", i, j * 4, faux_sfr[j], base_sfr[j]);
					break;
				}
			for (j = 0; j < (int)(sizeof(faux_cmu) / 4); j++)
				if (base_cmu[j] != faux_cmu[j]) {
					printf("appel %d : cmu+%04x vaut %08x, %08x avant l'appel\n", i, j * 4, faux_cmu[j], base_cmu[j]);
					break;
				}
			for (j = 0; j < (int)(sizeof(faux_pins) / 4); j++)
				if (base_pins[j] != faux_pins[j]) {
					printf("appel %d : pins+%04x vaut %08x, %08x avant l'appel\n", i, j * 4, faux_pins[j], base_pins[j]);
					break;
				}
			quoi = "registres pas rendus";
		} else if (dma_ouverts) {
			quoi = "DMA d'appel encore ouvert";
		} else if (vi_on || mics_on || cap_ouverte) {
			quoi = "WDMA4, micros ou capture encore là";
		} else if (strcmp(ctl_vpcmin, "Off") || strcmp(ctl_wdma1, "Off") || strcmp(ctl_rdma6, "Off")) {
			quoi = "contrôle du DSP de l'appel pas à Off";
		} else if (call_on || voie.on || voie.bt || voie.mics) {
			quoi = "appel ou voie encore posés";
		} else if (hors_bloc) {
			quoi = "écriture hors des registres connus";
		}
		if (quoi) {
			printf("KO appel %d (départ %d, %d bascule(s)) : %s\n", i, depart, b, quoi);
			if (++ko > 5)
				break;
		}
	}
	printf("appels %d, partis au casque %d, bascules %d (vers le casque %d, depuis %d), captures écartées %d\n",
	       i, bt, bascules, vers_bt, depuis_bt, captures_ecartees);
	printf("RESULTAT %s\n", ko ? "KO" : "OK");
	return ko ? 1 : 0;
}
