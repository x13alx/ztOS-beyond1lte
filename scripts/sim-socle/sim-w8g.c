// SPDX-License-Identifier: GPL-2.0-only
/*
 * sim-w8g.c : simulation de l'écriture W8g du socle, les demandes de
 * fréquence du G3D par l'ACPM (docs/versions/06-socle.md section 23), sur le
 * modèle de sim-w8.c. VRAI code, inclus sans modification :
 *   - ACPM_C, DVFS_C : exynos-acpm.c et exynos-acpm-dvfs.c de Linux 7.3.7
 *     après scripts/patch-acpm-exynos9820.py ;
 *   - PILOTE_C : notre kernel/beyond1lte/cpufreq/zt_g3d_exynos9820.c (sonde,
 *     table, contrôle de la table OPP, changeset du nœud du GPU, horloge).
 * Modèle : la SRAM de l'APM (canaux du relevé, fvmap du G3D, domaine 10, avec
 * les niveaux lus sur le téléphone), PLL_G3D, un APM qui règle PLL_G3D au
 * plus près, le nœud du GPU (propriétés « clocks » et
 * « operating-points-v2 ») et le geste du cœur des horloges et de panfrost
 * (devfreq) : arrondi par determine_rate, rien si le débit ne change pas.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "kstub-acpm.h"

#define SRAM_PHYS	0x02039000ULL
#define SRAM_SIZE	0x30000
#define INITDATA	0x7000
#define CHANS		0x5f0c
#define NCHANS		11
#define FVMAP		0x29000
#define QLEN		4
#define PLL_G3D		0x1a240140ULL
#define PH_FIXE		0x11		/* phandle de l'horloge fixe « g3d » */
#define PH_G3D		0x51
#define PH_OPP		0x52

static u32 sram[SRAM_SIZE / 4], pll_g3d;
static const char *etape_nom = "-";
static int n_ecrit, n_faute, n_sonnette, n_req;
static bool apm_muet;
static s64 horloge;

static void etape(const char *e) { etape_nom = e; printf("== %s\n", e); }
static bool dans_sram(const void *a) { return (const char *)a >= (const char *)sram && (const char *)a < (const char *)sram + SRAM_SIZE; }
static unsigned int off(const void *a) { return (unsigned int)((const char *)a - (const char *)sram); }
static u32 *mot(unsigned int o) { return &sram[o / 4]; }
static void faute(const char *m) { n_faute++; printf("FAUTE  %s  [%s]\n", m, etape_nom); }

void sim_log(const char *niveau, const char *fmt, ...)
{
	va_list ap;

	printf("%-6s ", niveau);
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
}
int dev_err_probe(const void *dev, int err, const char *fmt, ...)
{
	(void)dev;
	printf("REFUS  (%d) %s", err, fmt);
	return err;
}
ktime_t ktime_get(void) { horloge += 20000; return horloge; }
u32 sim_readl(const void *a) { return *(const u32 *)a; }

struct file { unsigned int rear, front, base; };
static struct file ftx[NCHANS], frx[NCHANS];
static bool permis(unsigned int o)
{
	return (o >= ftx[0].base && o < ftx[0].base + 16 * QLEN) || o == ftx[0].front || o == frx[0].rear;
}
void sim_writel(u32 v, void *a)
{
	if (!dans_sram(a)) { faute("écriture hors de la SRAM (PLL_G3D ?)"); return; }
	if (!permis(off(a)))
		faute("écriture hors de la file du canal 0");
	n_ecrit++;
	*(u32 *)a = v;
}
void sim_copie_vers(void *to, const u32 *from, size_t n)
{
	size_t i;

	if (!dans_sram(to) || !permis(off(to))) { faute("message hors de la file du canal 0"); return; }
	n_ecrit += n;
	for (i = 0; i < n; i++)
		((u32 *)to)[i] = from[i];
}

/* --- SRAM : canaux comme sim-w8, fvmap du G3D (domaine 10) --- */
static const u32 lv_g3d[][2] = { {702,681},{676,668},{650,662},{598,656},{572,650},{433,625},{377,612},
	{325,587},{260,568},{200,568},{156,543},{100,537} };

static void pose_canal(unsigned int c, struct file tx, struct file rx, u32 qlen, u32 mlen, u32 poll)
{
	u32 *d = mot(CHANS + 72 * c);

	d[0] = c; d[4] = tx.rear; d[5] = tx.front; d[6] = tx.base;
	d[10] = rx.rear; d[11] = rx.front; d[12] = rx.base;
	d[13] = qlen; d[14] = mlen; d[17] = poll;
	ftx[c] = tx; frx[c] = rx;
}

static void modele(void)
{
	unsigned int c, n = 0, k, orv = 0x700, dom = 10;

	memset(sram, 0, sizeof(sram));
	*mot(INITDATA + 8) = CHANS;
	*mot(INITDATA + 24) = NCHANS;
	for (c = 0; c < NCHANS; c++) {
		unsigned int b = 0x7808 + 0x90 * n++;

		pose_canal(c, (struct file){ b, b + 4, b + 8 }, (struct file){ b + 0x48, b + 0x4c, b + 0x50 },
			   QLEN, 16, c != 3);
	}
	*mot(FVMAP + 24 * dom) = ARRAY_SIZE(lv_g3d) << 8;
	*mot(FVMAP + 24 * dom + 8) = 10;		/* niveau init : 156 MHz */
	*mot(FVMAP + 24 * dom + 20) = orv;
	for (k = 0; k < ARRAY_SIZE(lv_g3d); k++) {
		*mot(FVMAP + orv + 8 * k) = lv_g3d[k][0] * 1000;
		*mot(FVMAP + orv + 8 * k + 4) = lv_g3d[k][1] * 1000;
	}
	pll_g3d = 0x80600412;			/* relevé : 156 MHz */
	apm_muet = false;
}

/* le PLL au plus près (M, P, S), comme le ferait le micrologiciel */
static u32 code_pll(unsigned int khz)
{
	unsigned int p, s, m, best = 0, err = ~0u;

	for (p = 1; p < 64; p++)
		for (s = 0; s < 4; s++) {
			m = (khz * (p << s) + 13000) / 26000;
			if (m && m < 1024) {
				unsigned int f = 26000 * m / (p << s), e = f > khz ? f - khz : khz - f;

				if (e < err) { err = e; best = 1U << 31 | m << 16 | p << 8 | s; }
			}
		}
	return best;
}

static void apm(void)
{
	u32 rear = *mot(ftx[0].rear), front = *mot(ftx[0].front), *m, *rep, f;

	while (rear != front) {
		m = mot(ftx[0].base + 16 * rear);
		n_req++;
		printf("APM    canal 0 : w0=0x%08x w1=0x%08x w2=0x%08x w3=0x%08x : domaine %u, %u kHz\n",
		       m[0], m[1], m[2], m[3], m[0] & 0xfff, m[1]);
		if (m[2] || m[3] || (m[0] & 0xfff) != 10 || (m[0] & 0xffc0f000))
			faute("requête inattendue (autre chose que FREQ_REQ du domaine 10, mot 3 à 0)");
		else
			pll_g3d = code_pll(m[1]);
		f = *mot(frx[0].front);
		rep = mot(frx[0].base + 16 * f);
		rep[0] = m[0]; rep[1] = m[1]; rep[2] = rep[3] = 0;
		*mot(frx[0].front) = (f + 1) % QLEN;
		rear = (rear + 1) % QLEN;
	}
	*mot(ftx[0].rear) = rear;
}

/* --- arbre : ACPM, nœud g3d, GPU, table OPP --- */
static struct device_node sram_n, acpm_n, g3d_n, gpu_n, opp_n, opp_c[8];
static u64 opp_hz[8];
static bool opp_volt[8];
static unsigned int n_opp;
static u32 gpu_clocks, gpu_opp;		/* 0 = absente */
static u32 cs_clocks, cs_opp, cs_retire;
static int cs_ops;
static struct property prop_clocks = { "clocks", PH_FIXE };
static struct platform_device acpm_pdev, g3d_pdev, gpu_pdev;
static struct device_driver acpm_drv, panfrost_drv;
static struct mbox_chan un_canal;

void *devm_kzalloc(struct device *d, size_t n, gfp_t g) { (void)d; (void)g; return calloc(1, n); }
void *devm_kcalloc(struct device *d, size_t n, size_t s, gfp_t g) { (void)d; (void)g; return calloc(n, s); }
void __iomem *devm_ioremap(struct device *d, u64 phys, u64 taille)
{
	(void)d;
	if (phys >= SRAM_PHYS && phys + taille <= SRAM_PHYS + SRAM_SIZE)
		return (char *)sram + (phys - SRAM_PHYS);
	if (phys == PLL_G3D && taille == 4)
		return &pll_g3d;
	faute("ioremap d'une zone inconnue");
	return NULL;
}
void devm_iounmap(struct device *d, void __iomem *p) { (void)d; (void)p; }
int devm_add_action_or_reset(struct device *d, void (*f)(void *), void *data) { (void)d; (void)f; (void)data; return 0; }
void *devres_alloc(void (*rel)(struct device *, void *), size_t n, gfp_t g) { (void)rel; (void)g; return calloc(1, n); }
void devres_add(struct device *d, void *res) { (void)d; (void)res; }
void devres_free(void *res) { free(res); }
static struct platform_device clk_pdev;
struct platform_device *platform_device_register_data(struct device *p, const char *n, int id, const void *data, size_t size)
{ (void)p; (void)n; (void)id; (void)data; (void)size; return &clk_pdev; }
void platform_device_unregister(struct platform_device *p) { (void)p; }
void platform_device_put(struct platform_device *p) { (void)p; }
int devm_of_platform_populate(struct device *d) { (void)d; return 0; }
struct platform_device *of_find_device_by_node(struct device_node *np)
{ return np == &acpm_n ? &acpm_pdev : np == &gpu_n ? &gpu_pdev : NULL; }
struct device_link *device_link_add(struct device *c, struct device *s, u32 f) { static struct device_link l; (void)c; (void)s; (void)f; return &l; }
void put_device(struct device *d) { (void)d; }
bool try_module_get(struct module *m) { (void)m; return true; }
void module_put(struct module *m) { (void)m; }
struct device_node *of_parse_phandle(const struct device_node *np, const char *prop, int i)
{
	if (i)
		return NULL;
	if (!strcmp(prop, "shmem"))
		return np->shmem;
	if (np == &g3d_n && !strcmp(prop, "ztos,gpu"))
		return &gpu_n;
	if (np == &g3d_n && !strcmp(prop, "ztos,opp-table"))
		return &opp_n;
	return NULL;
}
int of_address_to_resource(struct device_node *np, int i, struct resource *r)
{
	if (!np || i || !np->taille)
		return -EINVAL;
	r->start = np->base;
	r->end = np->base + np->taille - 1;
	return 0;
}
void of_node_put(struct device_node *np) { (void)np; }
int of_property_read_u32(const struct device_node *np, const char *prop, u32 *v)
{
	unsigned int i;

	for (i = 0; i < ARRAY_SIZE(np->props) && np->props[i].nom; i++)
		if (!strcmp(np->props[i].nom, prop)) { *v = np->props[i].v[0]; return 0; }
	return -EINVAL;
}
int of_property_read_u64(const struct device_node *np, const char *prop, u64 *v)
{
	unsigned int k;

	for (k = 0; k < n_opp; k++)
		if (np == &opp_c[k] && !strcmp(prop, "opp-hz")) { *v = opp_hz[k]; return 0; }
	return -EINVAL;
}
bool of_device_is_compatible(const struct device_node *np, const char *c) { return np->compatible && !strcmp(np->compatible, c); }
bool of_property_present(const struct device_node *np, const char *prop)
{
	unsigned int k;

	if (np == &gpu_n && !strcmp(prop, "operating-points-v2"))
		return gpu_opp;
	for (k = 0; k < n_opp; k++)
		if (np == &opp_c[k] && !strcmp(prop, "opp-microvolt"))
			return opp_volt[k];
	return false;
}
struct property *of_find_property(const struct device_node *np, const char *name, int *len)
{
	(void)len;
	return np == &gpu_n && !strcmp(name, "clocks") && gpu_clocks ? &prop_clocks : NULL;
}
int of_count_phandle_with_args(const struct device_node *np, const char *prop, const char *cells) { (void)np; (void)prop; (void)cells; return -ENOENT; }
int of_cpu_node_to_id(struct device_node *np) { (void)np; return -ENODEV; }

/* changeset : noté, appliqué au modèle du nœud du GPU */
void of_changeset_init(struct of_changeset *c) { c->n = 0; cs_clocks = cs_opp = cs_retire = 0; }
void of_changeset_destroy(struct of_changeset *c) { (void)c; }
int of_changeset_remove_property(struct of_changeset *c, struct device_node *np, struct property *p)
{
	c->n++;
	if (np != &gpu_n || p != &prop_clocks) { faute("changeset : propriété inattendue retirée"); return -EINVAL; }
	cs_retire = 1;
	printf("CS     retire gpu « clocks » (0x%02x)\n", p->val);
	return 0;
}
int of_changeset_add_prop_u32(struct of_changeset *c, struct device_node *np, const char *name, u32 v)
{
	c->n++;
	if (np != &gpu_n) { faute("changeset : un autre nœud que le GPU"); return -EINVAL; }
	printf("CS     ajoute gpu « %s » = 0x%02x\n", name, v);
	if (!strcmp(name, "clocks"))
		cs_clocks = v;
	else if (!strcmp(name, "operating-points-v2"))
		cs_opp = v;
	else { faute("changeset : propriété inattendue"); return -EINVAL; }
	return 0;
}
int of_changeset_apply(struct of_changeset *c)
{
	if (cs_retire && gpu_clocks == PH_FIXE)
		gpu_clocks = 0;
	if (cs_clocks) {
		if (gpu_clocks) return -EEXIST;
		gpu_clocks = cs_clocks;
	}
	if (cs_opp)
		gpu_opp = cs_opp;
	cs_ops += c->n;
	printf("CS     appliqué : gpu clocks 0x%02x, operating-points-v2 0x%02x\n", gpu_clocks, gpu_opp);
	return 0;
}
int of_changeset_revert(struct of_changeset *c)
{
	(void)c;
	gpu_clocks = PH_FIXE;
	gpu_opp = 0;
	printf("CS     annulé : gpu clocks 0x%02x, operating-points-v2 absente\n", gpu_clocks);
	return 0;
}

/* horloges : le cœur réduit au geste de clk_set_rate */
static struct clk_hw *hw_g3d;
static const struct clk_ops *ops_g3d;	/* comme le cœur : init copié, hw->init remis à NULL */
static void *g3d_prive;
int devm_clk_hw_register(struct device *d, struct clk_hw *hw) { (void)d; hw_g3d = hw; ops_g3d = hw->init->ops; hw->init = NULL; return 0; }
struct clk_hw *of_clk_hw_simple_get(void *spec, void *data) { (void)spec; return data; }
int devm_of_clk_add_hw_provider(struct device *d, struct clk_hw *(*get)(void *, void *), void *data)
{ (void)d; (void)get; g3d_prive = data; return 0; }

struct mbox_chan *mbox_request_channel(struct mbox_client *cl, int index) { (void)cl; (void)index; return &un_canal; }
void mbox_client_txdone(struct mbox_chan *chan, int r) { (void)chan; (void)r; }
void mbox_free_channel(struct mbox_chan *chan) { (void)chan; }
int cpufreq_generic_frequency_table_verify(struct cpufreq_policy_data *p) { (void)p; return 0; }
int cpufreq_boost_set_sw(struct cpufreq_policy *p, int s) { (void)p; (void)s; return 0; }
int cpufreq_register_driver(struct cpufreq_driver *d) { (void)d; return 0; }
void cpufreq_unregister_driver(struct cpufreq_driver *d) { (void)d; }

#include ACPM_C
#include DVFS_C

int mbox_send_message(struct mbox_chan *chan, void *mssg)
{
	const struct exynos_mbox_msg *m = mssg;

	(void)chan;
	n_sonnette++;
	printf("SONNE  canal %u (INTGR0 = 0x%08x)  [%s]\n", m->chan_id, (1U << m->chan_id) << 16, etape_nom);
	if (!apm_muet)
		apm();
	return 0;
}
const void *of_device_get_match_data(const struct device *dev) { (void)dev; return &acpm_exynos9820; }
int acpm_pmic_read_reg(struct acpm_handle *h, unsigned int c, u8 t, u8 r, u8 ch, u8 *b) { (void)h; (void)c; (void)t; (void)r; (void)ch; (void)b; return -ENOSYS; }
int acpm_pmic_bulk_read(struct acpm_handle *h, unsigned int c, u8 t, u8 r, u8 ch, u8 n, u8 *b) { (void)h; (void)c; (void)t; (void)r; (void)ch; (void)n; (void)b; return -ENOSYS; }
int acpm_pmic_write_reg(struct acpm_handle *h, unsigned int c, u8 t, u8 r, u8 ch, u8 v) { (void)h; (void)c; (void)t; (void)r; (void)ch; (void)v; return -ENOSYS; }
int acpm_pmic_bulk_write(struct acpm_handle *h, unsigned int c, u8 t, u8 r, u8 ch, u8 n, const u8 *b) { (void)h; (void)c; (void)t; (void)r; (void)ch; (void)n; (void)b; return -ENOSYS; }
int acpm_pmic_update_reg(struct acpm_handle *h, unsigned int c, u8 t, u8 r, u8 ch, u8 v, u8 m) { (void)h; (void)c; (void)t; (void)r; (void)ch; (void)v; (void)m; return -ENOSYS; }
int acpm_pmic_read_reg_exynos9820(struct acpm_handle *h, unsigned int c, u8 t, u8 r, u8 ch, u8 *b) { (void)h; (void)c; (void)t; (void)r; (void)ch; (void)b; return -ENOSYS; }
int acpm_pmic_write_reg_exynos9820(struct acpm_handle *h, unsigned int c, u8 t, u8 r, u8 ch, u8 v) { (void)h; (void)c; (void)t; (void)r; (void)ch; (void)v; return -ENOSYS; }
int acpm_pmic_update_reg_exynos9820(struct acpm_handle *h, unsigned int c, u8 t, u8 r, u8 ch, u8 v, u8 m) { (void)h; (void)c; (void)t; (void)r; (void)ch; (void)v; (void)m; return -ENOSYS; }
int acpm_tmu_init(struct acpm_handle *h, unsigned int c) { (void)h; (void)c; return -ENOSYS; }
int acpm_tmu_read_temp(struct acpm_handle *h, unsigned int c, u8 tz, int *t) { (void)h; (void)c; (void)tz; (void)t; return -ENOSYS; }
int acpm_tmu_set_threshold(struct acpm_handle *h, unsigned int c, u8 tz, const u8 t[8], size_t n) { (void)h; (void)c; (void)tz; (void)t; (void)n; return -ENOSYS; }
int acpm_tmu_set_interrupt_enable(struct acpm_handle *h, unsigned int c, u8 tz, u8 i) { (void)h; (void)c; (void)tz; (void)i; return -ENOSYS; }
int acpm_tmu_tz_control(struct acpm_handle *h, unsigned int c, u8 tz, bool e) { (void)h; (void)c; (void)tz; (void)e; return -ENOSYS; }
int acpm_tmu_clear_tz_irq(struct acpm_handle *h, unsigned int c, u8 tz) { (void)h; (void)c; (void)tz; return -ENOSYS; }
int acpm_tmu_suspend(struct acpm_handle *h, unsigned int c) { (void)h; (void)c; return -ENOSYS; }
int acpm_tmu_resume(struct acpm_handle *h, unsigned int c) { (void)h; (void)c; return -ENOSYS; }

#include PILOTE_C

/* --- arbre de exynos9820-beyond1lte-dvfs.dtsi, valeurs passées par le script --- */
static void prop(struct device_node *n, const char *nom, u32 v)
{
	unsigned int i;

	for (i = 0; n->props[i].nom; i++)
		;
	n->props[i].nom = nom;
	n->props[i].v[0] = v;
}

static void arbre(char **v, int nv)
{
	int k;

	memset(&g3d_n, 0, sizeof(g3d_n));
	g3d_n.name = "g3d";
	g3d_n.phandle = PH_G3D;
	prop(&g3d_n, "ztos,acpm-channel", strtoul(v[0], NULL, 0));
	prop(&g3d_n, "ztos,fvmap", strtoul(v[1], NULL, 0));
	prop(&g3d_n, "ztos,domain", strtoul(v[2], NULL, 0));
	prop(&g3d_n, "ztos,pll", strtoul(v[3], NULL, 0));
	prop(&g3d_n, "ztos,floor-khz", strtoul(v[4], NULL, 0));
	prop(&g3d_n, "ztos,max-khz", strtoul(v[5], NULL, 0));
	memset(&opp_n, 0, sizeof(opp_n));
	opp_n.compatible = "operating-points-v2";
	opp_n.phandle = PH_OPP;
	n_opp = 0;
	for (k = 6; k < nv && n_opp < 8; k++) {
		opp_hz[n_opp] = strtoull(v[k], NULL, 0);
		opp_volt[n_opp] = false;
		opp_n.enfants[n_opp] = &opp_c[n_opp];
		n_opp++;
	}
	sram_n.base = SRAM_PHYS;
	sram_n.taille = SRAM_SIZE;
	acpm_n.shmem = &sram_n;
	acpm_pdev.dev.of_node = &acpm_n;
	acpm_pdev.dev.driver = &acpm_drv;
	g3d_pdev.dev.parent = &acpm_pdev.dev;
	g3d_pdev.dev.of_node = &g3d_n;
	gpu_pdev.dev.of_node = &gpu_n;
	gpu_pdev.dev.driver = NULL;
	gpu_clocks = PH_FIXE;
	gpu_opp = 0;
}

static void modele_pll_156(void) { pll_g3d = 0x80600412; }

static void bilan(const char *nom)
{
	printf("BILAN  %s : ecritures %d, sonnettes %d, requetes %d, fautes %d\n", nom, n_ecrit, n_sonnette, n_req, n_faute);
	n_ecrit = n_sonnette = n_req = n_faute = 0;
}

/* le geste de panfrost (dev_pm_opp_set_rate -> clk_set_rate) */
static int demande(unsigned long hz)
{
	const struct clk_ops *o = hw_g3d ? ops_g3d : NULL;
	struct clk_rate_request rq = { hz };
	unsigned long cur;
	int r = 0;

	if (!o) { faute("horloge non enregistrée"); return -ENODEV; }
	cur = o->recalc_rate(hw_g3d, 0);
	o->determine_rate(hw_g3d, &rq);
	if (rq.rate != cur)
		r = o->set_rate(hw_g3d, rq.rate, 0);
	printf("REQ    %lu kHz -> arrondi %lu kHz : code %d, horloge %lu kHz, PLL_G3D %u kHz\n", hz / 1000, rq.rate / 1000, r,
	       o->recalc_rate(hw_g3d, 0) / 1000, zt_dvfs_pll_khz(pll_g3d));
	return r;
}

static int sonde(const char *quoi)
{
	int r;

	hw_g3d = NULL;
	r = zt_g3d_probe(&g3d_pdev);
	printf("SONDE  %s : %d, gpu clocks 0x%02x, operating-points-v2 0x%02x\n", quoi, r, gpu_clocks, gpu_opp);
	return r;
}

int main(int argc, char **argv)
{
	static const unsigned long montee[] = { 200000000, 260000000, 325000000, 377000000, 433000000, 572000000 };
	unsigned int k;
	int r;

	if (argc < 8) { fprintf(stderr, "usage : sim-w8g CANAL FVMAP DOMAINE PLL PLANCHER MAXIMUM OPP_HZ...\n"); return 2; }
	setvbuf(stdout, NULL, _IOLBF, 0);
	arbre(argv + 1, argc - 1);
	modele();

	etape("1 sonde de l'ACPM");
	r = acpm_probe(&acpm_pdev);
	printf("SONDE  acpm : %d\n", r);
	bilan("sonde-acpm");

	etape("2 sonde du pilote G3D, ecrire=0, panfrost pas encore charge");
	ecrire = false;
	if (sonde("g3d"))
		return 1;
	printf("TABLE  g3d depart %u kHz, niveaux :", ((struct zt_g3d *)platform_get_drvdata(&g3d_pdev))->cur);
	for (k = 0; k < ((struct zt_g3d *)platform_get_drvdata(&g3d_pdev))->lv.n; k++)
		printf(" %u", ((struct zt_g3d *)platform_get_drvdata(&g3d_pdev))->lv.khz[k] / 1000);
	printf("\n");
	bilan("sonde-g3d");

	etape("3 essai a blanc : panfrost monte jusqu'a 572 MHz puis redescend");
	for (k = 0; k < ARRAY_SIZE(montee); k++)
		demande(montee[k]);
	demande(156000000);
	bilan("a-blanc");

	etape("3b ecrire=0 -> 1 par sysfs : le niveau simule est envoye (revue du shell 13, defaut 3)");
	demande(260000000);
	n_ecrit = n_sonnette = n_req = 0;
	sim_param_set_ecrire("1");
	printf("RESYNC g3d horloge %u kHz, PLL_G3D %u kHz\n", ((struct zt_g3d *)platform_get_drvdata(&g3d_pdev))->cur,
	       zt_dvfs_pll_khz(pll_g3d));
	bilan("resync");
	ecrire = false;
	demande(156000000);
	modele_pll_156();
	bilan("resync-fin");

	etape("4 retrait du module : le noeud du GPU redevient celui de l'arbre");
	zt_g3d_remove(&g3d_pdev);
	bilan("retrait");

	etape("5 ecrire=1 : chaque niveau en montant, puis retour a 156 MHz");
	ecrire = true;
	if (sonde("g3d"))
		return 1;
	for (k = 0; k < ARRAY_SIZE(montee); k++)
		demande(montee[k]);
	demande(156000000);
	bilan("ecrire");

	etape("6 au-dela du maximum : 700 MHz demandes, 702 MHz impose");
	demande(700000000);
	r = ops_g3d->set_rate(hw_g3d, 702000000, 0);
	printf("FORCE  702000 kHz : code %d\n", r);
	r = ops_g3d->set_rate(hw_g3d, 400000000, 0);
	printf("FORCE  400000 kHz : code %d\n", r);
	bilan("au-dela");

	etape("7 l'APM ne repond pas");
	apm_muet = true;
	demande(325000000);
	apm_muet = false;
	bilan("apm-muet");
	zt_g3d_remove(&g3d_pdev);

	etape("8 panfrost deja lie au GPU");
	modele();
	acpm_probe(&acpm_pdev);
	gpu_pdev.dev.driver = &panfrost_drv;
	sonde("g3d");
	gpu_pdev.dev.driver = NULL;
	bilan("gpu-lie");

	etape("9 une OPP hors de la table du micrologiciel (400 MHz)");
	opp_hz[1] = 400000000;
	sonde("g3d");
	opp_hz[1] = 200000000;
	bilan("opp-inconnue");

	etape("10 une OPP avec une tension");
	opp_volt[2] = true;
	sonde("g3d");
	opp_volt[2] = false;
	bilan("opp-tension");

	etape("11 PLL_G3D au depart hors de la table (702 MHz, au-dessus du maximum)");
	pll_g3d = code_pll(702000);
	sonde("g3d");
	bilan("pll-haut");
	printf("== fin\n");
	return 0;
}
