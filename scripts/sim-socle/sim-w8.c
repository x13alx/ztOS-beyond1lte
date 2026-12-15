// SPDX-License-Identifier: GPL-2.0-only
/*
 * sim-w8.c : simulation de l'écriture W8 du socle, les demandes de fréquence
 * des trois grappes par l'ACPM (docs/versions/06-socle.md section 19).
 * VRAI code, inclus sans modification :
 *   - ACPM_C : drivers/firmware/samsung/exynos-acpm.c de Linux 7.3.7 après
 *     scripts/patch-acpm-exynos9820.py (sonde, table des canaux, numéro de
 *     séquence, file de la SRAM, attente de la réponse) ;
 *   - DVFS_C : exynos-acpm-dvfs.c, même correctif (le message du 9820) ;
 *   - PILOTE_C : notre kernel/beyond1lte/cpufreq/zt_cpufreq_exynos9820.c
 *     (sonde, table, bornes, demande, relecture du PLL).
 * Modèle : la SRAM de l'APM (table des 11 canaux telle que relevée le
 * 2026-12-14, files, fvmap avec les niveaux lus sur le téléphone), les PLL
 * des grappes, et un APM qui consomme la file à chaque sonnette, change le
 * PLL et répond. Chaque écriture du noyau est notée ; une écriture ailleurs
 * que dans la file du canal 0 est une faute.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "kstub-acpm.h"

#define SRAM_PHYS	0x02039000ULL
#define SRAM_SIZE	0x30000
#define INITDATA	0x7000
#define CHANS		0x5f0c		/* relevé du 2026-12-14 */
#define NCHANS		11
#define FVMAP		0x29000
#define QLEN		4		/* modèle : la vraie longueur n'est pas relevée */

static u32 sram[SRAM_SIZE / 4];
static struct { u64 phys; u32 val; const char *nom; } pll[] = {
	{ 0x1d020160, 0, "PLL_CPUCL0" }, { 0x1d021008, 0, "MUX_PLL_CPUCL0" },
	{ 0x1d020100, 0, "APLL_CPUCL0" }, { 0x1d030120, 0, "PLL_CPUCL1" },
	{ 0x1d120120, 0, "PLL_CPUCL2" },
};
static const char *etape_nom = "-";
static int n_ecrit, n_faute, n_sonnette, n_req, n_req_inattendue;
static bool apm_muet, pll_fige;
static s64 horloge;

static void etape(const char *e) { etape_nom = e; printf("== %s\n", e); }
static bool dans_sram(const void *a) { return (const char *)a >= (const char *)sram && (const char *)a < (const char *)sram + SRAM_SIZE; }
static unsigned int off(const void *a) { return (unsigned int)((const char *)a - (const char *)sram); }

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
	va_list ap;

	(void)dev;
	printf("REFUS  (%d) ", err);
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	return err;
}
ktime_t ktime_get(void) { horloge += 20000; return horloge; }

u32 sim_readl(const void *a) { return *(const u32 *)a; }

/* les seules écritures permises au noyau : la file du canal 0 */
static bool permis(unsigned int o);

void sim_writel(u32 v, void *a)
{
	if (!dans_sram(a)) {
		printf("FAUTE  ecriture hors de la SRAM (un PLL ?) : 0x%08x  [%s]\n", v, etape_nom);
		n_faute++;
		return;
	}
	n_ecrit++;
	printf("ECRIT  SRAM+0x%05x : 0x%08x -> 0x%08x%s  [%s]\n", off(a), *(u32 *)a, v,
	       permis(off(a)) ? "" : "  HORS DE LA FILE DU CANAL 0", etape_nom);
	if (!permis(off(a)))
		n_faute++;
	*(u32 *)a = v;
}

void sim_copie_vers(void *to, const u32 *from, size_t n)
{
	size_t i;

	if (!dans_sram(to) || !permis(off(to)) || !permis(off(to) + 4 * (n - 1))) {
		printf("FAUTE  message ecrit hors de la file du canal 0  [%s]\n", etape_nom);
		n_faute++;
		return;
	}
	n_ecrit += n;
	printf("FILE   SRAM+0x%05x :", off(to));
	for (i = 0; i < n; i++) {
		printf(" w%zu=0x%08x", i, from[i]);
		((u32 *)to)[i] = from[i];
	}
	printf("  [%s]\n", etape_nom);
}

/* --- modèle de la SRAM : descripteurs de canaux (72 octets), files, fvmap --- */
static u32 *mot(unsigned int o) { return &sram[o / 4]; }
struct file { unsigned int rear, front, base; };
static struct file file_ap_tx[NCHANS], file_ap_rx[NCHANS];	/* décalages dans la SRAM */

static bool permis(unsigned int o)
{
	const struct file *t = &file_ap_tx[0], *r = &file_ap_rx[0];

	/* message dans la file d'envoi, front de l'envoi, rear de la réception */
	return (o >= t->base && o < t->base + 16 * QLEN) || o == t->front || o == r->rear;
}

static void pose_canal(unsigned int c, struct file tx, struct file rx, u32 qlen, u32 mlen, u32 poll)
{
	u32 *d = mot(CHANS + 72 * c);

	d[0] = c;
	d[4] = tx.rear; d[5] = tx.front; d[6] = tx.base;	/* rx_* de l'APM = envoi de l'AP */
	d[10] = rx.rear; d[11] = rx.front; d[12] = rx.base;	/* tx_* de l'APM = réception de l'AP */
	d[13] = qlen; d[14] = mlen; d[17] = poll;
	file_ap_tx[c] = tx;
	file_ap_rx[c] = rx;
}

/* niveaux lus sur le téléphone (journal du noyau, zacpm[dvfs-on], MHz/mV) */
static const u32 lv_little[][2] = { {2106,1206},{2002,1137},{1950,1093},{1846,1050},{1742,1000},{1586,918},
	{1456,868},{1300,818},{1157,775},{1053,743},{949,712},{806,675},{650,631},{546,612},{442,581},
	{351,556},{247,537},{182,537},{130,537} };
static const u32 lv_mid[][2] = { {2400,1112},{2314,1056},{2210,1006},{2106,956},{2002,918},{1898,893},
	{1794,850},{1690,818},{1586,793},{1508,781},{1404,756},{1222,725},{1066,681},{962,662},{845,650},
	{754,631},{650,606},{507,587},{377,581} };
static const u32 lv_big[][2] = { {3016,1300},{2912,1287},{2808,1125},{2730,1093},{2600,1056},{2530,1018},
	{2470,987},{2340,931},{2236,906},{2080,868},{1976,837},{1820,793},{1664,768},{1560,743},{1456,718},
	{1378,706},{1248,687},{1144,675},{1040,643},{936,637},{819,618},{728,606},{624,600},{520,587} };

static void pose_fvmap(unsigned int dom, const u32 lv[][2], unsigned int n, unsigned int init, unsigned int orv)
{
	u32 *h = mot(FVMAP + 24 * dom);
	unsigned int k;

	h[0] = n << 8;
	h[2] = init;
	h[5] = orv;
	for (k = 0; k < n; k++) {
		*mot(FVMAP + orv + 8 * k) = lv[k][0] * 1000;
		*mot(FVMAP + orv + 8 * k + 4) = lv[k][1] * 1000;
	}
}

static u32 code_pll(unsigned int khz)
{
	unsigned int p;

	for (p = 1; p <= 8; p++)
		if (khz * p % 26000 == 0)
			return 1U << 31 | (khz * p / 26000) << 16 | p << 8;
	return 0;
}

static u32 *pll_de(u64 phys)
{
	unsigned int i;

	for (i = 0; i < ARRAY_SIZE(pll); i++)
		if (pll[i].phys == phys)
			return &pll[i].val;
	return NULL;
}

static void modele(void)
{
	unsigned int c, n = 0;
	struct file tx, rx;

	memset(sram, 0, sizeof(sram));
	*mot(INITDATA + 8) = CHANS;
	*mot(INITDATA + 24) = NCHANS;
	for (c = 0; c < NCHANS; c++) {
		if (c == 3) {		/* files hors de la SRAM, pas de scrutation */
			tx = (struct file){ 0xa5900080, 0xa5900084, 0xa5900088 };
			rx = (struct file){ 0xa5900090, 0xa5900094, 0xa5900098 };
			pose_canal(c, tx, rx, 0, 0, 0);
		} else if (c == 7 || c == 8) {	/* messages de 2 mots */
			tx = (struct file){ 0x3054 + 0x30 * (c - 7), 0x3058 + 0x30 * (c - 7), 0x305c + 0x30 * (c - 7) };
			rx = (struct file){ 0x3068 + 0x30 * (c - 7), 0x306c + 0x30 * (c - 7), 0x3070 + 0x30 * (c - 7) };
			pose_canal(c, tx, rx, 1, 8, 1);
		} else {
			unsigned int b = 0x7808 + 0x90 * n++;

			tx = (struct file){ b, b + 4, b + 8 };
			rx = (struct file){ b + 0x48, b + 0x4c, b + 0x50 };
			pose_canal(c, tx, rx, QLEN, 16, !(c == 5 || c == 6));
		}
	}
	/* fvmap : niveau init = celui de S-Boot (1 053, 1 222, 1 378 MHz) */
	pose_fvmap(2, lv_little, ARRAY_SIZE(lv_little), 9, 0x400);
	pose_fvmap(3, lv_mid, ARRAY_SIZE(lv_mid), 11, 0x500);
	pose_fvmap(4, lv_big, ARRAY_SIZE(lv_big), 15, 0x600);
	/* PLL : valeurs relevées le 2026-12-14 (442, 507, 520 MHz) */
	*pll_de(0x1d020160) = 0;
	*pll_de(0x1d021008) = 1;		/* l'APLL fait tourner les petits cœurs */
	*pll_de(0x1d020100) = 0xa0cc0312;
	*pll_de(0x1d030120) = 0xa0750311;
	*pll_de(0x1d120120) = 0xa0f00312;
	apm_muet = pll_fige = false;
}

/* --- l'APM : à chaque sonnette, il vide la file, règle le PLL et répond --- */
static void apm(unsigned int c)
{
	const struct file *t = &file_ap_tx[c], *r = &file_ap_rx[c];
	u32 rear = *mot(t->rear), front = *mot(t->front), *m, *rep, f;

	while (rear != front) {
		m = mot(t->base + 16 * rear);
		n_req++;
		printf("APM    canal %u : w0=0x%08x w1=0x%08x w2=0x%08x w3=0x%08x : domaine %u, %u kHz, sequence %u\n",
		       c, m[0], m[1], m[2], m[3], m[0] & 0xfff, m[1], (m[0] >> 16) & 0x3f);
		if (c != 0 || m[2] != 0 || m[3] != 0 || (m[0] & 0xfff) < 2 || (m[0] & 0xfff) > 4 || (m[0] & 0xffc0f000)) {
			printf("FAUTE  requete inattendue (autre chose que FREQ_REQ, mot 3 a 0, domaines 2 a 4)\n");
			n_req_inattendue++;
		} else if (!pll_fige) {
			u64 a = (m[0] & 0xfff) == 2 ? 0x1d020100 : (m[0] & 0xfff) == 3 ? 0x1d030120 : 0x1d120120;

			*pll_de(a) = code_pll(m[1]);
		}
		f = *mot(r->front);
		rep = mot(r->base + 16 * f);
		rep[0] = m[0]; rep[1] = m[1]; rep[2] = 0; rep[3] = 0;
		*mot(r->front) = (f + 1) % QLEN;
		rear = (rear + 1) % QLEN;
	}
	*mot(t->rear) = rear;
}

/* --- ce que le vrai code appelle --- */
static struct device_node cpu_n[8], sram_n, acpm_n, dvfs_n, grappe_n[3];
static struct device_driver acpm_drv;
static struct platform_device acpm_pdev, dvfs_pdev, clk_pdev;
static struct mbox_chan un_canal;
static struct cpufreq_driver *pilote;

void *devm_kzalloc(struct device *d, size_t n, gfp_t g) { (void)d; (void)g; return calloc(1, n); }
void *devm_kcalloc(struct device *d, size_t n, size_t s, gfp_t g) { (void)d; (void)g; return calloc(n, s); }
void __iomem *devm_ioremap(struct device *d, u64 phys, u64 taille)
{
	(void)d;
	if (phys >= SRAM_PHYS && phys + taille <= SRAM_PHYS + SRAM_SIZE)
		return (char *)sram + (phys - SRAM_PHYS);
	if (pll_de(phys))
		return pll_de(phys);
	printf("FAUTE  ioremap d'une zone inconnue 0x%llx\n", (unsigned long long)phys);
	n_faute++;
	return NULL;
}
int devm_add_action_or_reset(struct device *d, void (*f)(void *), void *data) { (void)d; (void)f; (void)data; return 0; }
void *devres_alloc(void (*rel)(struct device *, void *), size_t n, gfp_t g) { (void)rel; (void)g; return calloc(1, n); }
void devres_add(struct device *d, void *res) { (void)d; (void)res; }
void devres_free(void *res) { free(res); }
struct platform_device *platform_device_register_data(struct device *p, const char *name, int id, const void *data, size_t size)
{ (void)p; (void)id; (void)data; (void)size; printf("INFO   appareil d'horloges ACPM declare : « %s » (aucun pilote ne s'y lie)\n", name); return &clk_pdev; }
void platform_device_unregister(struct platform_device *p) { (void)p; }
void platform_device_put(struct platform_device *p) { (void)p; }
int devm_of_platform_populate(struct device *d) { (void)d; return 0; }
struct platform_device *of_find_device_by_node(struct device_node *np) { return np == &acpm_n ? &acpm_pdev : NULL; }
struct device_link *device_link_add(struct device *c, struct device *s, u32 f) { static struct device_link l; (void)c; (void)s; (void)f; return &l; }
void put_device(struct device *d) { (void)d; }
bool try_module_get(struct module *m) { (void)m; return true; }
void module_put(struct module *m) { (void)m; }
struct device_node *of_parse_phandle(const struct device_node *np, const char *prop, int i)
{
	if (!strcmp(prop, "shmem"))
		return i == 0 ? np->shmem : NULL;
	if (!strcmp(prop, "cpus"))
		return i < np->ncpus ? np->cpus[i] : NULL;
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
		if (!strcmp(np->props[i].nom, prop)) {
			*v = np->props[i].v[0];
			return 0;
		}
	return -EINVAL;
}
int of_count_phandle_with_args(const struct device_node *np, const char *prop, const char *cells)
{ (void)cells; return strcmp(prop, "cpus") ? -ENOENT : np->ncpus; }
int of_cpu_node_to_id(struct device_node *np) { return np ? np->cpu : -ENODEV; }
struct mbox_chan *mbox_request_channel(struct mbox_client *cl, int index) { (void)cl; (void)index; return &un_canal; }
void mbox_client_txdone(struct mbox_chan *chan, int r) { (void)chan; (void)r; }
void mbox_free_channel(struct mbox_chan *chan) { (void)chan; }
int cpufreq_generic_frequency_table_verify(struct cpufreq_policy_data *p) { (void)p; return 0; }
int cpufreq_boost_set_sw(struct cpufreq_policy *p, int s) { (void)p; (void)s; return 0; }
int cpufreq_register_driver(struct cpufreq_driver *d) { pilote = d; return 0; }
static struct cpufreq_policy pol[3];
struct cpufreq_policy *cpufreq_cpu_get(unsigned int cpu) { return &pol[cpu < 4 ? 0 : cpu < 6 ? 1 : 2]; }
void cpufreq_cpu_put(struct cpufreq_policy *p) { (void)p; }
void cpufreq_unregister_driver(struct cpufreq_driver *d) { (void)d; pilote = NULL; }

#include ACPM_C
#include DVFS_C

/* la sonnette : celle de exynos-mailbox.c, simulée dans sim-w1w3 (INTGR0 = bit du canal << 16) */
int mbox_send_message(struct mbox_chan *chan, void *mssg)
{
	const struct exynos_mbox_msg *m = mssg;

	(void)chan;
	n_sonnette++;
	printf("SONNE  canal %u (INTGR0 0x15900008 = 0x%08x)  [%s]\n", m->chan_id, (1U << m->chan_id) << 16, etape_nom);
	if (!apm_muet)
		apm(m->chan_id);
	return 0;
}
const void *of_device_get_match_data(const struct device *dev) { (void)dev; return &acpm_exynos9820; }

/* protocoles PMIC et TMU : dans la table des opérations, jamais appelés ici */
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

/* --- l'arbre matériel : exynos9820-beyond1lte-dvfs.dtsi, valeurs passées par le script --- */
static void prop(struct device_node *n, const char *nom, u32 v)
{
	unsigned int i;

	for (i = 0; n->props[i].nom; i++)
		;
	n->props[i].nom = nom;
	n->props[i].v[0] = v;
}

static void arbre(char **v)
{
	static const char *const noms[] = { "little", "mid", "big" };
	static const int premier[] = { 0, 4, 6 }, nb[] = { 4, 2, 2 };
	unsigned int g, i;

	memset(&dvfs_n, 0, sizeof(dvfs_n));
	memset(grappe_n, 0, sizeof(grappe_n));
	for (i = 0; i < 8; i++)
		cpu_n[i].cpu = i;
	sram_n.base = SRAM_PHYS;
	sram_n.taille = SRAM_SIZE;
	acpm_n.shmem = &sram_n;
	dvfs_n.name = "dvfs";
	prop(&dvfs_n, "ztos,acpm-channel", strtoul(v[0], NULL, 0));
	prop(&dvfs_n, "ztos,fvmap", strtoul(v[1], NULL, 0));
	for (g = 0; g < 3; g++) {
		struct device_node *n = &grappe_n[g];
		char **a = v + 2 + 7 * g;	/* domaine pll mux alt plancher plafond maximum */

		n->name = noms[g];
		prop(n, "ztos,domain", strtoul(a[0], NULL, 0));
		prop(n, "ztos,pll", strtoul(a[1], NULL, 0));
		if (strcmp(a[2], "-")) {
			prop(n, "ztos,pll-mux", strtoul(a[2], NULL, 0));
			prop(n, "ztos,pll-alt", strtoul(a[3], NULL, 0));
		}
		prop(n, "ztos,floor-khz", strtoul(a[4], NULL, 0));
		prop(n, "ztos,ceiling-khz", strtoul(a[5], NULL, 0));
		prop(n, "ztos,max-khz", strtoul(a[6], NULL, 0));
		for (i = 0; i < (unsigned int)nb[g]; i++)
			n->cpus[n->ncpus++] = &cpu_n[premier[g] + i];
		dvfs_n.enfants[g] = n;
	}
	acpm_pdev.dev.of_node = &acpm_n;
	acpm_pdev.dev.driver = &acpm_drv;
	dvfs_pdev.dev.parent = &acpm_pdev.dev;
	dvfs_pdev.dev.of_node = &dvfs_n;
}

/* --- le « cœur » cpufreq : une politique par grappe, comme cpufreq_online --- */

static int politiques(void)
{
	static const int premier[] = { 0, 4, 6 };
	unsigned int g, k;
	int r;

	for (g = 0; g < 3; g++) {
		memset(&pol[g], 0, sizeof(pol[g]));
		pol[g].cpu = premier[g];
		r = pilote->init(&pol[g]);
		if (r)
			return r;
		printf("TABLE  %s cpus 0x%02lx depart %u kHz, niveaux :", grappe_n[g].name, pol[g].cpus->bits, pol[g].cur);
		for (k = 0; pol[g].freq_table[k].frequency != CPUFREQ_TABLE_END; k++)
			printf(" %u%s", pol[g].freq_table[k].frequency / 1000,
			       pol[g].freq_table[k].flags & CPUFREQ_BOOST_FREQ ? "b" : "");
		printf("\n");
	}
	return 0;
}

/* demande le niveau k ; rend le code du pilote et l'affiche */
static int demande(unsigned int g, unsigned int k)
{
	unsigned int khz = pol[g].freq_table[k].frequency;
	int r = pilote->target_index(&pol[g], k);

	if (!r)
		pol[g].cur = khz;	/* comme cpufreq_freq_transition_end */
	printf("REQ    %s %u kHz : code %d, pilote %u kHz, PLL %u kHz\n", grappe_n[g].name, khz, r,
	       pilote->get(pol[g].cpu), zt_pll_khz(pol[g].driver_data));
	return r;
}

static unsigned int nb_niveaux(unsigned int g, bool avec_boost)
{
	unsigned int k, n = 0;

	for (k = 0; pol[g].freq_table[k].frequency != CPUFREQ_TABLE_END; k++)
		if (avec_boost || !(pol[g].freq_table[k].flags & CPUFREQ_BOOST_FREQ))
			n++;
	return n;
}

static void bilan(const char *nom)
{
	printf("BILAN  %s : ecritures %d, sonnettes %d, requetes %d, inattendues %d, fautes %d\n",
	       nom, n_ecrit, n_sonnette, n_req, n_req_inattendue, n_faute);
	n_ecrit = n_sonnette = n_req = n_req_inattendue = n_faute = 0;
}

int main(int argc, char **argv)
{
	unsigned int g, k;
	int r;

	if (argc != 24) { fprintf(stderr, "usage : sim-w8 CANAL FVMAP puis 3 x (DOMAINE PLL MUX ALT PLANCHER PLAFOND MAXIMUM)\n"); return 2; }
	setvbuf(stdout, NULL, _IOLBF, 0);
	arbre(argv + 1);
	modele();

	etape("1 sonde de l'ACPM (vrai acpm_probe)");
	r = acpm_probe(&acpm_pdev);
	printf("SONDE  acpm : %d, %u canaux, scrutation des canaux 0, 2, 9 : %d %d %d ; canal 3 : %d\n", r,
	       ((struct acpm_info *)acpm_pdev.dev.drvdata)->num_chans,
	       ((struct acpm_info *)acpm_pdev.dev.drvdata)->chans[0].poll_completion,
	       ((struct acpm_info *)acpm_pdev.dev.drvdata)->chans[2].poll_completion,
	       ((struct acpm_info *)acpm_pdev.dev.drvdata)->chans[9].poll_completion,
	       ((struct acpm_info *)acpm_pdev.dev.drvdata)->chans[3].poll_completion);
	bilan("sonde-acpm");

	etape("2 sonde du pilote cpufreq, ecrire=0");
	ecrire = false;
	r = zt_probe(&dvfs_pdev);
	printf("SONDE  cpufreq : %d\n", r);
	if (r || politiques())
		return 1;
	bilan("sonde-cpufreq");

	etape("3 essai a blanc (ecrire=0) : chaque grappe au plafond puis au plancher");
	for (g = 0; g < 3; g++) {
		demande(g, nb_niveaux(g, false) - 1);
		demande(g, 0);
	}
	bilan("a-blanc");
	zt_remove(&dvfs_pdev);

	etape("4 ecrire=1 : chaque niveau sans boost, en montant, puis retour au plancher");
	ecrire = true;
	if (zt_probe(&dvfs_pdev) || politiques())
		return 1;
	for (g = 0; g < 3; g++) {
		for (k = 1; k < nb_niveaux(g, false); k++)
			demande(g, k);
		demande(g, 0);
	}
	bilan("ecrire");

	etape("5 boost (mode Performance) : la grappe big a son maximum, puis au plancher");
	demande(2, nb_niveaux(2, true) - 1);
	demande(2, 0);
	bilan("boost");

	etape("5b ecrire=0 -> 1 par sysfs : le niveau simule est envoye (revue du shell 13, defaut 3)");
	ecrire = false;
	demande(2, 1);		/* big simulé à 624 MHz, PLL resté à 520 */
	n_req = n_ecrit = n_sonnette = 0;
	sim_param_set_ecrire("1");
	printf("RESYNC big pilote %u kHz, PLL %u kHz\n", pilote->get(pol[2].cpu), zt_pll_khz(pol[2].driver_data));
	bilan("resync");
	sim_param_set_ecrire("1");	/* déjà à 1 : rien */
	bilan("resync-deja");
	demande(2, 0);

	etape("6 l'APM ne repond pas");
	apm_muet = true;
	demande(0, 3);
	apm_muet = false;
	bilan("apm-muet");

	etape("7 le PLL ne suit pas la demande");
	modele();		/* files remises à zéro, comme après un redémarrage */
	zt_remove(&dvfs_pdev);
	if (acpm_probe(&acpm_pdev) || zt_probe(&dvfs_pdev) || politiques())
		return 1;
	pll_fige = true;
	demande(1, 4);
	pll_fige = false;
	bilan("pll-fige");
	zt_remove(&dvfs_pdev);

	etape("8 au depart, un PLL hors de la table (1 300 MHz sur big : pas un niveau)");
	*pll_de(0x1d120120) = code_pll(1300000);
	r = zt_probe(&dvfs_pdev);
	printf("SONDE  cpufreq : %d, pilote %s\n", r, pilote ? "enregistre" : "absent");
	bilan("pll-inconnu");

	etape("9 fvmap illisible (niveaux non decroissants)");
	modele();
	*mot(FVMAP + 0x500 + 8 * 3) = 2400000;
	r = zt_probe(&dvfs_pdev);
	printf("SONDE  cpufreq : %d, pilote %s\n", r, pilote ? "enregistre" : "absent");
	bilan("fvmap-illisible");

	printf("== fin\n");
	return 0;
}
