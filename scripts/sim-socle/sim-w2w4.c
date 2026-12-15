// SPDX-License-Identifier: GPL-2.0-only
/*
 * sim-w2w4.c : simulation des commandes ACPM (W2) que le socle envoie au
 * PMIC S2MPS19 : masques d'interruption (W4), rails du tactile (W5) et du
 * micro (W6). VRAI code, inclus sans modification :
 *   - SEC_ACPM_C : notre drivers/mfd/sec-acpm.c (7.3.7 après
 *     scripts/patch-sec-s2mps19.py) : fonctions de bus de regmap, données du
 *     S2MPS19 (canal 2, SPEEDY 0) ;
 *   - ACPM_PMIC_C : drivers/firmware/samsung/exynos-acpm-pmic.c de 7.3.7 :
 *     codage des commandes.
 * acpm_do_xfer (exynos-acpm.c : file de la SRAM, sonnette) est remplacé par
 * un modèle du PMIC qui décode la commande et l'applique ; la file et la
 * sonnette sont celles de W2, déjà simulées (sim-w1w3, étape 3).
 * Les appels faits ici sont ceux que regmap fait sans cache (une commande
 * UPDATE par regmap_update_bits, regmap.c _regmap_update_bits), dans l'ordre
 * de regmap-irq.c (masquage à l'initialisation, puis démasquage du bit 0 du
 * bloc commun à la demande de l'interruption chaînée) et de
 * regulator_enable_regmap / regulator_disable_regmap.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 */
#include "kstub-pmic.h"
#include <stdarg.h>

/* --- modèle du PMIC : blocs « common » (type 0) et « pmic » (type 1) --- */
static u8 blk[2][256];
static int ncmd;

ktime_t ktime_get(void) { return 0; }

struct acpm_xfer;
void acpm_set_xfer(struct acpm_xfer *xfer, u32 *cmd, size_t cmdcnt, unsigned int chan, bool response);
int acpm_do_xfer(struct acpm_handle *handle, const struct acpm_xfer *xfer);

#include ACPM_PMIC_C	/* définit struct acpm_xfer par exynos-acpm.h */

void acpm_set_xfer(struct acpm_xfer *xfer, u32 *cmd, size_t cmdcnt, unsigned int chan, bool response)
{
	/* comme exynos-acpm.c : la réponse revient dans le même tampon */
	xfer->txd = cmd;
	xfer->txcnt = cmdcnt;
	xfer->acpm_chan_id = chan;
	if (response) {
		xfer->rxd = cmd;
		xfer->rxcnt = cmdcnt;
	}
}

static const char *const fn[] = { "READ", "WRITE", "UPDATE", "BULK_READ", "BULK_WRITE" };

int acpm_do_xfer(struct acpm_handle *handle, const struct acpm_xfer *x)
{
	u32 w0 = x->txd[0], w1 = x->txd[1];
	unsigned int type = FIELD_GET(ACPM_PMIC_TYPE, w0), reg = FIELD_GET(ACPM_PMIC_REG, w0);
	unsigned int sp = FIELD_GET(ACPM_PMIC_CHANNEL, w0), f = FIELD_GET(ACPM_PMIC_FUNC, w1);
	unsigned int v = FIELD_GET(ACPM_PMIC_VALUE, w1), m = FIELD_GET(ACPM_PMIC_MASK, w1);
	u8 avant;

	(void)handle;
	if (type > 1 || f > 4) {
		printf("REFUS  type %u fonction %u\n", type, f);
		x->rxd[1] = FIELD_PREP(ACPM_PMIC_RETURN, 2);
		return 0;
	}
	avant = blk[type][reg];
	switch (f) {
	case ACPM_PMIC_READ:
		x->rxd[1] = FIELD_PREP(ACPM_PMIC_VALUE, avant);
		break;
	case ACPM_PMIC_WRITE:
		blk[type][reg] = v;
		x->rxd[1] = 0;
		break;
	case ACPM_PMIC_UPDATE:
		blk[type][reg] = (avant & ~m) | (v & m);
		x->rxd[1] = 0;
		break;
	default:
		printf("REFUS  fonction en bloc non attendue\n");
		x->rxd[1] = FIELD_PREP(ACPM_PMIC_RETURN, 2);
		return 0;
	}
	ncmd++;
	printf("CMD    canal %u w0=0x%08x w1=0x%08x : %s %s 0x%02x valeur 0x%02x masque 0x%02x speedy %u : 0x%02x -> 0x%02x\n",
	       x->acpm_chan_id, w0, w1, fn[f], type ? "pmic" : "common", reg, v, m, sp, avant, blk[type][reg]);
	return 0;
}

/* --- ce que sec-acpm.c référence sans que la simulation l'appelle --- */
const void *device_get_match_data(struct device *dev) { (void)dev; return NULL; }
void *devm_kzalloc(struct device *d, size_t n, gfp_t g) { (void)d; (void)g; return calloc(1, n); }
int dev_err_probe(struct device *d, int e, const char *f, ...) { (void)d; (void)f; return e; }
void *dev_err_cast_probe(struct device *d, const void *p, const char *f, ...) { (void)d; (void)f; return (void *)p; }
void *dev_err_ptr_probe(struct device *d, int e, const char *f, ...) { (void)d; (void)f; return ERR_PTR(e); }
struct regmap *devm_regmap_init(struct device *d, const struct regmap_bus *b, void *c, const struct regmap_config *cfg)
{ (void)d; (void)b; (void)c; (void)cfg; return NULL; }
int regmap_attach_dev(struct device *d, struct regmap *m, const struct regmap_config *c) { (void)d; (void)m; (void)c; return 0; }
int platform_get_irq(struct platform_device *p, unsigned int n) { (void)p; (void)n; return 1; }
bool device_property_read_bool(struct device *d, const char *n) { (void)d; (void)n; return false; }
int devm_device_init_wakeup(struct device *d) { (void)d; return 0; }
struct acpm_handle *devm_acpm_get_by_node(struct device *d, struct device_node *n) { (void)d; (void)n; return NULL; }
const struct dev_pm_ops sec_pmic_pm_ops;
int sec_pmic_probe(struct device *d, int t, unsigned int irq, struct regmap *r, struct i2c_client *c)
{ (void)d; (void)t; (void)irq; (void)r; (void)c; return 0; }
void sec_pmic_shutdown(struct device *d) { (void)d; }

#include SEC_ACPM_C

/* regmap sans cache : regmap_update_bits -> bus->reg_update_bits */
static struct acpm_ops ops;
static struct acpm_handle handle = { .ops = &ops };
static struct sec_pmic_acpm_shared_bus_context shared;
static struct sec_pmic_acpm_bus_context ctx_common = { .shared = &shared, .type = SEC_PMIC_ACPM_ACCESSTYPE_COMMON };
static struct sec_pmic_acpm_bus_context ctx_pmic = { .shared = &shared, .type = SEC_PMIC_ACPM_ACCESSTYPE_PMIC };

static int update(struct sec_pmic_acpm_bus_context *c, unsigned int reg, unsigned int mask, unsigned int val)
{
	return sec_pmic_acpm_regmap_bus.reg_update_bits(c, reg, mask, val);
}

static void etape(const char *e) { printf("== %s\n", e); }

/* état de départ : « fichier » de lignes « common|pmic REG VALEUR » */
static void charge(const char *f)
{
	FILE *fp = fopen(f, "r");
	char b[16];
	unsigned int r, v;

	if (!fp) { perror(f); exit(2); }
	while (fscanf(fp, "%15s %x %x", b, &r, &v) == 3)
		blk[strcmp(b, "common") ? 1 : 0][r & 0xff] = v;
	fclose(fp);
}

int main(int argc, char **argv)
{
	const struct sec_pmic_acpm_platform_data *pd = &s2mps19_data;
	int i;

	if (argc != 2) { fprintf(stderr, "usage : sim-w2w4 ETAT\n"); return 2; }
	charge(argv[1]);
	ops.pmic.read_reg = acpm_pmic_read_reg;
	ops.pmic.bulk_read = acpm_pmic_bulk_read;
	ops.pmic.write_reg = acpm_pmic_write_reg;
	ops.pmic.bulk_write = acpm_pmic_bulk_write;
	ops.pmic.update_reg = acpm_pmic_update_reg;
	shared.acpm = &handle;
	shared.acpm_chan_id = pd->acpm_chan_id;
	shared.speedy_channel = pd->speedy_channel;
	printf("donnees s2mps19 : canal ACPM %u, SPEEDY %u, cache common %d pmic %d (0 = aucun)\n",
	       pd->acpm_chan_id, pd->speedy_channel, pd->regmap_cfg_common->cache_type, pd->regmap_cfg_pmic->cache_type);

	etape("W4a masquage, puce commune (regmap-irq, init)");
	update(&ctx_common, S2MPS19_COMMON_INT_MASK, 0xff, 0xff);
	etape("W4b masquage, puce pmic chainee (regmap-irq, init)");
	for (i = 0; i < S2MPS19_PMIC_NUM_INT_REGS; i++)
		update(&ctx_pmic, S2MPS19_PMIC_INT1M + i, 0xff, 0xff);
	etape("W4c demasquage du bit PMIC commun (demande de l'interruption chainee)");
	update(&ctx_common, S2MPS19_COMMON_INT_MASK, 0xff, 0xfe);

	etape("W5 tactile on : LDO19M puis LDO27M (regulator_enable_regmap)");
	update(&ctx_pmic, S2MPS19_PMIC_L19CTRL, S2MPS19_LDO_ENABLE_MASK, 0x80);
	update(&ctx_pmic, S2MPS19_PMIC_L27CTRL, S2MPS19_LDO_ENABLE_MASK, 0xc0);
	etape("W5 tactile off : LDO27M puis LDO19M (regulator_disable_regmap)");
	update(&ctx_pmic, S2MPS19_PMIC_L27CTRL, S2MPS19_LDO_ENABLE_MASK, 0);
	update(&ctx_pmic, S2MPS19_PMIC_L19CTRL, S2MPS19_LDO_ENABLE_MASK, 0);
	etape("W6 micro on, off : LDO18M");
	update(&ctx_pmic, S2MPS19_PMIC_L18CTRL, S2MPS19_LDO_ENABLE_MASK, 0xc0);
	update(&ctx_pmic, S2MPS19_PMIC_L18CTRL, S2MPS19_LDO_ENABLE_MASK, 0);
	printf("== fin, %d commandes\n", ncmd);
	return 0;
}
