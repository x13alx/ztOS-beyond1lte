// SPDX-License-Identifier: GPL-2.0
/*
 * sim.c : banc du Bluetooth tenu par le noyau (ligne 3 de la 0.5.2,
 * docs/versions/052-bluetooth.md, §3.3). Fait tourner le VRAI code de
 * Linux 7.3.7 (extrait.c, produit par scripts/bt-sim/extraire.py, et
 * exynos-usi.c entier) contre de faux registres partis du relevé du
 * 2026-12-12 sous BOOT #97 (releves/forme-b-052/C-console.log, section
 * 1b-bt-lire.txt, l.1805-1866 ; hors Git, aucun identifiant), et l'arbre
 * matériel de CETTE branche compilé avec BT=1 (dt-gen.h, produit par
 * scripts/test-bt-sim-b1lte.sh avec cpp, dtc et fdtget).
 *
 * Ce qui est reproduit ici, et non pris dans 7.3.7, est ce qui relie les
 * pilotes entre eux ; chaque pas est cité par sa ligne :
 *   pinctrl core      drivers/pinctrl/core.c l.1323-1380 (pinmux d'abord,
 *                     pinconf ensuite)
 *   gpiolib           drivers/gpio/gpiolib.c l.5025-5080 (configure_flags),
 *                     l.3195-3250 (direction_output_nonotify),
 *                     l.3088-3135 (raw_commit), l.2909 (gpio_set_bias)
 *   irq               kernel/irq/irqdomain.c l.913-1003 (mappage : le type
 *                     est seulement noté, l.1001), kernel/irq/manage.c
 *                     l.1582 (request_resources), l.1726 (__irq_set_trigger),
 *                     l.1773 (irq_startup), kernel/irq/chip.c l.254-290
 *   serial core       drivers/tty/serial/serial_core.c l.183-195
 *                     (update_mctrl), 206-240 (line_settings), 308-345
 *                     (port_startup), 1663-1715 (set_termios), 1922-1930,
 *                     1954-1966, 2793-2825 (init_termios), configure_port
 *   tty, serdev       drivers/tty/tty_port.c l.529-548, 780-806 ;
 *                     drivers/tty/serdev/serdev-ttyport.c l.95-185
 *   hci_serdev        drivers/bluetooth/hci_serdev.c l.114-135, 178-215,
 *                     302-372
 *   regmap            drivers/base/regmap/regmap.c, _regmap_update_bits :
 *                     écrit seulement si la valeur change
 *
 * Deux passages : les registres non relevés (le port, en reset sous #97 ;
 * FLTCON de gpa2) partent à 0, puis à 0xffffffff. Un bit qui finit pareil
 * dans les deux est « établi » ; les autres dépendent de l'état inconnu.
 * Les EINT de gpa2 (CON, MASK, PEND) sont relevés depuis la séance 052-2.
 *
 * Sortie : chaque écriture (« ECRIT »), puis l'état final comparé aux listes
 * A et B du document (« OK » / « KO » / « ECART »), relue par le script.
 * Écrit pour ztOS beyond1lte, 2026-12-12.
 */
#include "kfake.h"
#include <stdarg.h>

/* ======================= registres ======================= */
struct reg {
	uintptr_t a;
	const char *nom;
	u32 v;
	bool connu;	/* relevé le 2026-12-12 */
	u32 auto0;	/* bits qui retombent seuls (UFCON : remises à zéro des files) */
	bool w1c;	/* écrire 1 efface (UINTP, EINT_PEND) : rien n'est gardé */
	u32 v0;		/* valeur au début de la phase */
	int ecrit;	/* écritures dans la phase */
	bool vu;	/* déjà écrit depuis le début du passage : valeur d'avant connue */
};
static struct reg regs[] = {
	/* relevé, l.1810-1863 */
	{ 0x10821000, "SW_CONF", 0x00000001, true },
	{ 0x108400c4, "USI_CON", 0x00000001, true },
	{ 0x108400c8, "USI_OPTION", 0x00000001, true },
	{ 0x158500a0, "gpq0 CON", 0x02220000, true },
	{ 0x158500a4, "gpq0 DAT", 0x00000070, true },
	{ 0x158500a8, "gpq0 PUD", 0x03331111, true },
	{ 0x158500ac, "gpq0 DRV", 0x02002222, true },
	{ 0x15850040, "gpa2 CON", 0x000f0000, true },
	{ 0x15850044, "gpa2 DAT", 0x00000014, true },
	{ 0x15850048, "gpa2 PUD", 0x11101111, true },
	{ 0x1585004c, "gpa2 DRV", 0x00000000, true },
	{ 0x104300c0, "gpg2 CON", 0x00000000, true },
	{ 0x104300c4, "gpg2 DAT", 0x0000000c, true },
	{ 0x104300c8, "gpg2 PUD", 0x01110111, true },
	{ 0x104300cc, "gpg2 DRV", 0x00000000, true },
	{ 0x104300d0, "gpg2 CONPDN", 0x00002aaa, true },
	{ 0x104300d4, "gpg2 PUDPDN", 0x01111111, true },
	{ 0x15c30100, "gpm8 CON", 0x00000000, true },
	{ 0x15c30104, "gpm8 DAT", 0x00000000, true },
	{ 0x15c30108, "gpm8 PUD", 0x00000001, true },
	{ 0x15c3010c, "gpm8 DRV", 0x00000002, true },
	{ 0x15c30180, "gpm12 CON", 0x00000002, true },
	{ 0x15c30184, "gpm12 DAT", 0x00000001, true },
	{ 0x15c30188, "gpm12 PUD", 0x00000000, true },
	{ 0x15c3018c, "gpm12 DRV", 0x00000002, true },
	{ 0x15c301a0, "gpm13 CON", 0x00000002, true },
	{ 0x15c301a4, "gpm13 DAT", 0x00000001, true },
	{ 0x15c301a8, "gpm13 PUD", 0x00000000, true },
	{ 0x15c301ac, "gpm13 DRV", 0x00000002, true },
	{ 0x15c30720, "gpm8 EINT_CON", 0, true },
	{ 0x15c30820, "gpm8 EINT_FLTCON", 0, true },
	{ 0x15c30920, "gpm8 EINT_MASK", 1, true },
	{ 0x15c30a20, "gpm8 EINT_PEND", 0, true, 0, true },
	{ 0x15c30730, "gpm12 EINT_CON", 0, true },
	{ 0x15c30830, "gpm12 EINT_FLTCON", 0, true },
	{ 0x15c30930, "gpm12 EINT_MASK", 1, true },
	{ 0x15c30a30, "gpm12 EINT_PEND", 0, true, 0, true },
	{ 0x15c30734, "gpm13 EINT_CON", 0, true },
	{ 0x15c30834, "gpm13 EINT_FLTCON", 0, true },
	{ 0x15c30934, "gpm13 EINT_MASK", 1, true },
	{ 0x15c30a34, "gpm13 EINT_PEND", 0, true, 0, true },
	/* relevé de la séance 052-2, étape 1 (BOOT #97, 2026-12-12 11:48),
	 * releve-bt-complement-b1lte.sh de 26f248c ; brut hors Git :
	 * releves/052-releves-2/putty-20261212-114503.log l.1151-1153.
	 * EINT_CON : gpa2-4 (Power) type 4 (deux fronts), gpa2-3 type 0 ;
	 * EINT_MASK : tout masqué sauf gpa2-4 ; aucune attente. */
	{ 0x15850708, "gpa2 EINT_CON", 0x00040000, true },	/* 052-2 */
	{ 0x15850908, "gpa2 EINT_MASK", 0x000000ef, true },	/* 052-2 */
	{ 0x15850a08, "gpa2 EINT_PEND", 0x00000000, true, 0, true },	/* 052-2 */
	/* non relevés : FLTCON de gpa2 (le script ne le lit pas ; jamais écrit
	 * par le banc) et le port (USI en reset sous #97) */
	{ 0x15850808, "gpa2 EINT_FLTCON", 0, false },
	{ 0x10840000, "ULCON", 0, false },
	{ 0x10840004, "UCON", 0, false },
	{ 0x10840008, "UFCON", 0, false, 0x6 },
	{ 0x1084000c, "UMCON", 0, false },
	{ 0x10840010, "UTRSTAT", 0, false },
	{ 0x10840028, "UBRDIV", 0, false },
	{ 0x1084002c, "UFRACVAL", 0, false },
	{ 0x10840030, "UINTP", 0, false, 0, true },
	{ 0x10840034, "UINTSP", 0, false },
	{ 0x10840038, "UINTM", 0, false },
};
#define NREGS ARRAY_SIZE(regs)
static struct reg *reg_de(uintptr_t a)
{
	for (size_t i = 0; i < NREGS; i++)
		if (regs[i].a == a)
			return &regs[i];
	return NULL;
}

static u32 remplissage;		/* valeur des registres non relevés */
static int bavard = 1;		/* journal des écritures (passage 1 seulement) */
static const char *phase = "-", *acteur = "-";
static int nko, hors_carte;

void sim_dit(const char *niveau, const char *fmt, ...)
{
	va_list ap;

	if (!bavard)
		return;
	printf("   noyau (%s) : ", niveau);
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	if (fmt[strlen(fmt) - 1] != '\n')
		printf("\n");
}

static void note(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void note(const char *fmt, ...)
{
	va_list ap;

	if (!bavard)
		return;
	printf("   . ");
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
}

u32 sim_lire(uintptr_t a)
{
	struct reg *r = reg_de(a);

	if (!r) {
		printf("KO lecture hors carte : 0x%08lx\n", (unsigned long)a);
		hors_carte++;
		return 0;
	}
	return r->v;
}

void sim_ecrire(uintptr_t a, u32 v)
{
	struct reg *r = reg_de(a);
	u32 av;

	if (!r) {
		printf("KO ecriture hors carte : 0x%08lx <- 0x%08x [%s, %s]\n", (unsigned long)a, v, phase, acteur);
		hors_carte++;
		return;
	}
	av = r->v;
	r->ecrit++;
	bool connu_avant = r->connu || r->vu;
	r->vu = true;
	if (r->w1c) {
		if (bavard)
			printf("ECRIT %s %-28s 0x%08lx %-17s ecrit 0x%08x (1 = efface l'attente ; rien n'est garde) [%s]\n",
			       phase, acteur, (unsigned long)a, r->nom, v, r->connu ? "" : "non releve");
		return;
	}
	r->v = v & ~r->auto0;
	if (bavard) {
		char avant[24];

		if (connu_avant)
			snprintf(avant, sizeof(avant), "0x%08x", av);
		else
			snprintf(avant, sizeof(avant), "?(non releve)");
		printf("ECRIT %s %-28s 0x%08lx %-17s %-13s -> 0x%08x  bits changes 0x%08x%s\n",
		       phase, acteur, (unsigned long)a, r->nom, avant, r->v,
		       connu_avant ? av ^ r->v : 0, connu_avant ? "" : " (avant inconnu)");
		if (r->auto0 && (v & r->auto0))
			printf("      (UFCON ecrit 0x%08x : les bits %#x retombent seuls, files remises a zero)\n", v, v & r->auto0);
	}
}

static void regs_init(u32 fill)
{
	static u32 orig[NREGS];
	static bool pris;

	if (!pris) {
		for (size_t i = 0; i < NREGS; i++)
			orig[i] = regs[i].v;
		pris = true;
	}
	remplissage = fill;
	for (size_t i = 0; i < NREGS; i++) {
		regs[i].v = regs[i].connu ? orig[i] : fill;
		regs[i].ecrit = 0;
		regs[i].vu = false;
	}
}
static void debut_phase(const char *p)
{
	phase = p;
	for (size_t i = 0; i < NREGS; i++) {
		regs[i].v0 = regs[i].v;
		regs[i].ecrit = 0;
	}
	if (bavard)
		printf("\n== phase %s\n", p);
}

/* ======================= arbre matériel (dt-gen.h) ======================= */
struct gen_node { const char *chemin; int parent; };
struct gen_prop { int noeud; const char *nom; int lon; const unsigned char *val; };
#include "dt-gen.h"
static struct device_node noeuds[GEN_NN];

static u32 be32(const unsigned char *p) { return (u32)p[0] << 24 | (u32)p[1] << 16 | (u32)p[2] << 8 | p[3]; }

static void dt_init(void)
{
	for (int i = 0; i < GEN_NN; i++) {
		const char *c = gen_noeuds[i].chemin, *s = strrchr(c, '/');
		static char *noms[GEN_NN];

		noms[i] = strdup(s ? s + 1 : c);
		noeuds[i].full_name = noms[i];
		noeuds[i].name = strndup(noms[i], strcspn(noms[i], "@"));
		if (gen_noeuds[i].parent >= 0) {
			struct device_node *p = &noeuds[gen_noeuds[i].parent], **q = &p->child;

			noeuds[i].parent = p;
			while (*q)
				q = &(*q)->sibling;
			*q = &noeuds[i];
		}
	}
	for (int i = GEN_NP - 1; i >= 0; i--) {
		struct property *pr = calloc(1, sizeof(*pr));

		pr->name = gen_props[i].nom;
		pr->length = gen_props[i].lon;
		pr->value = gen_props[i].val;
		pr->next = noeuds[gen_props[i].noeud].properties;
		noeuds[gen_props[i].noeud].properties = pr;
	}
}
static struct device_node *dt_noeud(const char *chemin)
{
	for (int i = 0; i < GEN_NN; i++)
		if (!strcmp(gen_noeuds[i].chemin, chemin))
			return &noeuds[i];
	printf("KO noeud absent du DTB : %s\n", chemin);
	nko++;
	return NULL;
}
static struct device_node *dt_phandle(u32 ph)
{
	for (int i = 0; i < GEN_NN; i++) {
		struct property *p = of_find_property(&noeuds[i], "phandle", NULL);

		if (p && p->length == 4 && be32(p->value) == ph)
			return &noeuds[i];
	}
	return NULL;
}

struct property *of_find_property(const struct device_node *np, const char *name, int *len)
{
	for (struct property *p = np ? np->properties : NULL; p; p = p->next)
		if (!strcmp(p->name, name)) {
			if (len)
				*len = p->length;
			return p;
		}
	return NULL;
}
/* drivers/of/property.c : -EINVAL absent, -ENODATA vide, -EOVERFLOW trop court */
int of_property_read_u32(const struct device_node *np, const char *name, u32 *v)
{
	struct property *p = of_find_property(np, name, NULL);

	if (!p)
		return -EINVAL;
	if (!p->length)
		return -ENODATA;
	if (p->length < 4)
		return -EOVERFLOW;
	*v = be32(p->value);
	return 0;
}
int device_property_read_u8_array(struct device *d, const char *n, u8 *v, size_t c)
{
	struct property *p = of_find_property(d->of_node, n, NULL);

	if (!p)
		return -EINVAL;
	if ((size_t)p->length < c)
		return -EOVERFLOW;
	memcpy(v, p->value, c);
	return 0;
}
const char *of_prop_next_string(struct property *prop, const char *cur)
{
	const char *b, *e;

	if (!prop)
		return NULL;
	b = prop->value;
	e = b + prop->length;
	if (!cur)
		return prop->length ? b : NULL;
	cur += strlen(cur) + 1;
	return cur < e ? cur : NULL;
}
int of_property_count_strings(const struct device_node *np, const char *name)
{
	struct property *p = of_find_property(np, name, NULL);
	int n = 0;

	if (!p)
		return -EINVAL;
	for (const char *s = of_prop_next_string(p, NULL); s; s = of_prop_next_string(p, s))
		n++;
	return n;
}
int of_property_read_string_index(const struct device_node *np, const char *name, int i, const char **s)
{
	struct property *p = of_find_property(np, name, NULL);
	int n = 0;

	for (const char *c = of_prop_next_string(p, NULL); c; c = of_prop_next_string(p, c))
		if (n++ == i) {
			*s = c;
			return 0;
		}
	return -ENODATA;
}
int of_get_child_count(const struct device_node *np)
{
	int n = 0;

	for (struct device_node *c = np->child; c; c = c->sibling)
		n++;
	return n;
}
int of_alias_get_id(const struct device_node *np, const char *stem)
{
	struct device_node *al = dt_noeud("/aliases");

	for (struct property *p = al ? al->properties : NULL; p; p = p->next) {
		size_t l = strlen(stem);
		char chemin[256];

		if (strncmp(p->name, stem, l) || !p->name[l])
			continue;
		snprintf(chemin, sizeof(chemin), "%.*s", p->length, (const char *)p->value);
		for (int i = 0; i < GEN_NN; i++)
			if (&noeuds[i] == np && !strcmp(gen_noeuds[i].chemin, chemin))
				return atoi(p->name + l);
	}
	return -ENODEV;
}
/* of_match_node : la compatibilité la plus précise du nœud l'emporte
 * (drivers/of/base.c, __of_device_is_compatible) */
const struct of_device_id *of_match_node(const struct of_device_id *m, const struct device_node *np)
{
	struct property *p = of_find_property(np, "compatible", NULL);

	for (const char *s = of_prop_next_string(p, NULL); s; s = of_prop_next_string(p, s))
		for (const struct of_device_id *x = m; x->compatible[0]; x++)
			if (!strcmp(x->compatible, s))
				return x;
	return NULL;
}

/* ======================= horloges, ressources ======================= */
struct clk *clk_get(struct device *d, const char *id)
{
	struct device_node *np = d->of_node;
	struct property *p = of_find_property(np, "clock-names", NULL);
	int n = 0;

	for (const char *s = of_prop_next_string(p, NULL); s; s = of_prop_next_string(p, s), n++)
		if (id && !strcmp(s, id)) {
			struct property *c = of_find_property(np, "clocks", NULL);
			struct device_node *h = dt_phandle(be32((const unsigned char *)c->value + 4 * n));
			u32 f = 0;
			struct clk *k = calloc(1, sizeof(*k));

			of_property_read_u32(h, "clock-frequency", &f);
			k->nom = h->full_name;
			k->taux = f;
			return k;
		}
	return ERR_PTR(-ENOENT);
}
int devm_clk_bulk_get(struct device *d, int n, struct clk_bulk_data *c)
{
	for (int i = 0; i < n; i++) {
		c[i].clk = clk_get(d, c[i].id);
		if (IS_ERR(c[i].clk))
			return PTR_ERR(c[i].clk);
	}
	return 0;
}
static void res_de(struct platform_device *p)
{
	struct property *r = of_find_property(p->dev.of_node, "reg", NULL);
	struct property *i = of_find_property(p->dev.of_node, "interrupts", NULL);

	p->res[0].start = be32(r->value);
	p->res[0].end = p->res[0].start + be32((const unsigned char *)r->value + 4) - 1;
	p->res[0].flags = IORESOURCE_MEM;
	p->irq = i ? (int)be32((const unsigned char *)i->value + 4) + 32 : -ENXIO;	/* SPI n -> GIC n+32 */
}
struct resource *platform_get_resource(struct platform_device *p, unsigned int type, unsigned int n)
{
	(void)type;
	return n ? NULL : &p->res[0];
}
int platform_get_irq(struct platform_device *p, unsigned int n)
{
	(void)n;
	return p->irq;
}
void __iomem *devm_ioremap_resource(struct device *d, struct resource *r)
{
	(void)d;
	note("ioremap %#llx-%#llx", (unsigned long long)r->start, (unsigned long long)r->end);
	return (void __iomem *)(uintptr_t)r->start;
}
void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int n)
{
	return devm_ioremap_resource(&p->dev, platform_get_resource(p, IORESOURCE_MEM, n));
}

/* regmap : _regmap_update_bits (regmap.c) lit, calcule, et n'écrit que si
 * la valeur change (ni force_write ni cache ici : syscon sans cache) */
int regmap_read(struct regmap *m, unsigned int reg, unsigned int *val)
{
	*val = sim_lire(m->base + reg);
	return 0;
}
int regmap_write(struct regmap *m, unsigned int reg, unsigned int val)
{
	sim_ecrire(m->base + reg, val);
	return 0;
}
int regmap_update_bits(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val)
{
	unsigned int orig, tmp;

	regmap_read(m, reg, &orig);
	tmp = (orig & ~mask) | (val & mask);
	if (tmp != orig)
		regmap_write(m, reg, tmp);
	else
		note("regmap_update_bits %#lx : %#x deja en place, aucune ecriture", (unsigned long)(m->base + reg), orig);
	return 0;
}
struct regmap *syscon_regmap_lookup_by_phandle_args(struct device_node *np, const char *prop, int n, unsigned int *args)
{
	struct property *p = of_find_property(np, prop, NULL);
	struct device_node *s;
	struct regmap *m;

	if (!p)
		return ERR_PTR(-ENODEV);
	s = dt_phandle(be32(p->value));
	for (int i = 0; i < n; i++)
		args[i] = be32((const unsigned char *)p->value + 4 + 4 * i);
	m = calloc(1, sizeof(*m));
	m->base = be32(of_find_property(s, "reg", NULL)->value);
	return m;
}

/* ======================= irq ======================= */
static struct irq_data irqs[512];
static int nirq = 100;	/* numéros virtuels du banc */
struct irq_data *irq_get_irq_data(unsigned int irq)
{
	for (size_t i = 0; i < ARRAY_SIZE(irqs); i++)
		if (irqs[i].irq == irq)
			return &irqs[i];
	return NULL;
}
static struct irq_data *irq_neuf(void)
{
	for (size_t i = 0; i < ARRAY_SIZE(irqs); i++)
		if (!irqs[i].irq) {
			irqs[i].irq = nirq++;
			return &irqs[i];
		}
	abort();
}
unsigned int irq_get_trigger_type(unsigned int irq) { struct irq_data *d = irq_get_irq_data(irq); return d ? d->type : 0; }
int irq_set_chip_data(unsigned int irq, void *d) { irq_get_irq_data(irq)->chip_data = d; return 0; }
void irq_set_chip_and_handler(unsigned int irq, const struct irq_chip *c, irq_flow_handler_t h) { (void)h; irq_get_irq_data(irq)->chip = (struct irq_chip *)c; }
void handle_edge_irq(struct irq_desc *d) { (void)d; }
void handle_level_irq(struct irq_desc *d) { (void)d; }
int generic_handle_domain_irq(struct irq_domain *d, unsigned int hw) { (void)d; (void)hw; return 0; }
/* kernel/irq/irqdomain.c, irq_domain_xlate_twocell */
int irq_domain_xlate_twocell(struct irq_domain *d, struct device_node *c, const u32 *spec, unsigned int n,
			     unsigned long *hw, unsigned int *type)
{
	(void)d; (void)c;
	if (n < 2)
		return -EINVAL;
	*hw = spec[0];
	*type = spec[1] & IRQ_TYPE_SENSE_MASK;
	return 0;
}
struct irq_domain *irq_domain_create_linear(struct fwnode_handle *fw, unsigned int size, const struct irq_domain_ops *ops, void *host)
{
	struct irq_domain *d = calloc(1, sizeof(*d));

	(void)fw;
	d->ops = ops;
	d->host_data = host;
	d->size = size;
	return d;
}
/* le GIC n'est pas simulé : on note la ligne activée */
static int gic_actives;
unsigned int irq_of_parse_and_map(struct device_node *np, int idx)
{
	struct property *p = of_find_property(np, "interrupts", NULL);
	struct irq_data *d;

	if (!p || p->length < 12 * (idx + 1))
		return 0;
	d = irq_neuf();
	d->hwirq = be32((const unsigned char *)p->value + 12 * idx + 4);	/* SPI */
	return d->irq;
}
void irq_set_chained_handler_and_data(unsigned int irq, irq_flow_handler_t h, void *data)
{
	(void)h; (void)data;
	gic_actives++;	/* compté, résumé à la fin de la phase (GIC hors simulation) */
}
/* kernel/irq/irqdomain.c l.913-1003 : nouveau mappage, le type est seulement
 * noté (irqd_set_trigger_type, l.1001), rien n'est écrit */
static unsigned int irq_mappe(struct irq_domain *dom, struct device_node *ctl, const u32 *spec, int n)
{
	unsigned long hw;
	unsigned int type;
	struct irq_data *d;

	if (dom->ops->xlate(dom, ctl, spec, n, &hw, &type))
		return 0;
	if (dom->virq[hw])
		return dom->virq[hw];
	d = irq_neuf();
	d->hwirq = hw;
	d->domain = dom;
	dom->virq[hw] = d->irq;
	dom->ops->map(dom, d->irq, hw);	/* exynos_eint_irq_map, 7.3.7 */
	d->type = type;			/* l.1001 */
	note("irq_create_fwspec_mapping : hwirq %lu -> irq %u, type %u noté (aucune écriture, irqdomain.c l.1001)", hw, d->irq, type);
	return d->irq;
}
unsigned int irq_create_mapping(struct irq_domain *dom, irq_hw_number_t hw)
{
	u32 spec[2] = { hw, IRQ_TYPE_NONE };

	return irq_mappe(dom, NULL, spec, 2);
}
int of_irq_get_byname(struct device_node *np, const char *name)
{
	struct property *n = of_find_property(np, "interrupt-names", NULL), *in = of_find_property(np, "interrupts", NULL);
	struct property *ip = of_find_property(np, "interrupt-parent", NULL);
	struct device_node *par;
	struct samsung_pin_bank;
	int i = 0;
	u32 spec[2];

	for (const char *s = of_prop_next_string(n, NULL); s; s = of_prop_next_string(n, s), i++)
		if (!strcmp(s, name))
			break;
	if (!in || !ip)
		return -EINVAL;
	par = dt_phandle(be32(ip->value));
	spec[0] = be32((const unsigned char *)in->value + 8 * i);
	spec[1] = be32((const unsigned char *)in->value + 8 * i + 4);
	extern struct irq_domain *sim_domaine_de(struct device_node *);
	return irq_mappe(sim_domaine_de(par), par, spec, 2);
}
/* kernel/irq/manage.c, __setup_irq : l.1582 irq_request_resources, l.1726
 * __irq_set_trigger si IRQF_TRIGGER_*, l.1773 irq_startup ; chip.c
 * l.254-290 : sans irq_startup ni irq_enable, irq_enable démasque */
static int setup_irq(unsigned int irq, unsigned long flags, const char *n)
{
	struct irq_data *d = irq_get_irq_data(irq);
	int r;

	if (!d || !d->chip) {
		/* une ligne du GIC (le port) : hors simulation */
		gic_actives++;
		note("request_irq %u (%s) : ligne du GIC, SPI %d, ACTIVÉE (hors simulation)", irq, n, (int)irq - 32);
		return 0;
	}
	acteur = "irq: request_irq";
	if (d->chip->irq_request_resources && (r = d->chip->irq_request_resources(d)))
		return r;
	if (flags & IRQF_TRIGGER_MASK) {
		r = d->chip->irq_set_type(d, flags & IRQF_TRIGGER_MASK);
		if (r)
			return r;
		d->type = flags & IRQF_TRIGGER_MASK;
	}
	d->chip->irq_unmask(d);
	note("request_irq %u (%s) : ressources, type, démasquage faits", irq, n);
	return 0;
}
int request_irq(unsigned int irq, irq_handler_t h, unsigned long f, const char *n, void *data)
{
	(void)h; (void)data;
	return setup_irq(irq, f, n);
}
int devm_request_irq(struct device *d, unsigned int irq, irq_handler_t h, unsigned long f, const char *n, void *data)
{
	(void)d;
	return request_irq(irq, h, f, n, data);
}

/* ======================= le code de 7.3.7 ======================= */
/* exynos-usi.c entier ; le reste extrait (extraire.py) */
#include "exynos-usi.c"
#include "pinctrl-samsung.h"
#include "pinctrl-exynos.h"
#include <linux/serial_s3c.h>
static const struct uart_ops s3c64xx_serial_ops, apple_s5l_serial_ops;
static irqreturn_t s3c64xx_serial_handle_irq(int irq, void *id) { (void)irq; (void)id; return IRQ_HANDLED; }
static void s3c24xx_serial_tx_chars(struct s3c24xx_uart_port *ourport);
static int s3c24xx_serial_request_dma(struct s3c24xx_uart_port *p);
static unsigned int s3c24xx_serial_get_mctrl(struct uart_port *port) { (void)port; return TIOCM_CAR | TIOCM_DSR | TIOCM_CTS; }
#define S3C24XX_SERIAL_CONSOLE NULL	/* le port 1 n'est pas la console */
static int bcm_set_diag(struct hci_dev *h, bool e) { (void)h; (void)e; return 0; }	/* jamais appelé ici */
/* la table DMI de hci_bcm.c (l.899) ne vise que des PC x86 : sur ARM il n'y a
 * pas de DMI, dmi_first_match rend NULL ; elle n'est pas reprise */
static const struct dmi_system_id bcm_broken_irq_dmi_table[] = { { 0 } };
/* jamais appelés dans ce banc : Apple et ACPI hors de notre config
 * (x86_apple_machine faux, has_acpi_companion faux), le reste est le trafic */
static int bcm_apple_get_resources(struct bcm_device *d) { (void)d; return -ENODEV; }
static int bcm_acpi_probe(struct bcm_device *d) { (void)d; return -EINVAL; }
static int bcm_close(struct hci_uart *hu) { (void)hu; return 0; }
static int bcm_flush(struct hci_uart *hu) { (void)hu; return 0; }
static int bcm_recv(struct hci_uart *hu, const void *d, int n) { (void)hu; (void)d; return n; }
static int bcm_enqueue(struct hci_uart *hu, struct sk_buff *s) { (void)hu; (void)s; return 0; }
static struct sk_buff *bcm_dequeue(struct hci_uart *hu) { (void)hu; return NULL; }
int hci_uart_register_device(struct hci_uart *hu, const struct hci_uart_proto *p);
#include "extrait.c"
static void s3c24xx_serial_tx_chars(struct s3c24xx_uart_port *ourport) { (void)ourport; }
static int s3c24xx_serial_request_dma(struct s3c24xx_uart_port *p) { (void)p; return -1; }
static const struct uart_ops s3c64xx_serial_ops = {
	.pm = s3c24xx_serial_pm,
	.get_mctrl = s3c24xx_serial_get_mctrl,
	.set_mctrl = s3c24xx_serial_set_mctrl,
	.startup = s3c64xx_serial_startup,
	.set_termios = s3c24xx_serial_set_termios,
	.type = s3c24xx_serial_type,
	.config_port = s3c24xx_serial_config_port,
};
static const struct uart_ops apple_s5l_serial_ops;

/* ======================= pinctrl : contrôleurs ======================= */
struct ctl {
	const char *chemin;
	const struct samsung_pin_bank_data *bancs;
	int nbancs;
	struct samsung_pinctrl_drv_data d;
	struct pinctrl_dev pctl;
	struct samsung_pmx_func fonctions[256];
	int nfonctions;
	struct device dev;
};
static struct ctl ctls[] = {
	{ "/soc@0/pinctrl@15850000", exynos990_pin_banks0, ARRAY_SIZE(exynos990_pin_banks0) },	/* samsung,exynos990-pinctrl */
	{ "/soc@0/pinctrl@10430000", exynos9820_pin_banks5, ARRAY_SIZE(exynos9820_pin_banks5) },	/* exynos9820, pinctrl5 */
	{ "/soc@0/pinctrl@15c30000", exynos9820_pin_banks2, ARRAY_SIZE(exynos9820_pin_banks2) },	/* exynos9820, pinctrl2 */
};

/* samsung_pinctrl_get_soc_data (pinctrl-samsung.c l.1186-1258) et
 * samsung_pinctrl_register (l.919-983) : bancs, broches, groupes, fonctions.
 * Aucune écriture dans ces deux fonctions. */
static void ctl_init(struct ctl *c)
{
	struct device_node *np = dt_noeud(c->chemin);
	struct samsung_pinctrl_drv_data *d = &c->d;
	struct pinctrl_pin_desc *pins;
	unsigned int base = 0, n = 0, cnt;
	uintptr_t virt = be32(of_find_property(np, "reg", NULL)->value);

	c->dev.nom = c->chemin;
	c->dev.of_node = np;
	d->dev = &c->dev;
	d->virt_base = (void __iomem *)virt;
	d->nr_banks = c->nbancs;
	d->pin_banks = calloc(c->nbancs, sizeof(*d->pin_banks));
	for (int i = 0; i < c->nbancs; i++) {
		const struct samsung_pin_bank_data *bd = &c->bancs[i];
		struct samsung_pin_bank *b = &d->pin_banks[i];

		b->type = bd->type;
		b->pctl_offset = bd->pctl_offset;
		b->nr_pins = bd->nr_pins;
		b->eint_func = bd->eint_func;
		b->eint_type = bd->eint_type;
		b->eint_mask = bd->eint_mask;
		b->eint_offset = bd->eint_offset;
		b->eint_num = bd->eint_num;
		b->eint_con_offset = bd->eint_con_offset;
		b->eint_mask_offset = bd->eint_mask_offset;
		b->eint_pend_offset = bd->eint_pend_offset;
		b->eint_fltcon_offset = bd->eint_fltcon_offset;
		b->name = bd->name;
		b->pin_base = base;
		b->pctl_base = d->virt_base;
		b->eint_base = d->virt_base;
		b->drvdata = d;
		/* samsung_banks_node_get (l.1146-1182) : « <banc>-gpio-bank » ou « <banc> » */
		for (struct device_node *ch = np->child; ch; ch = ch->sibling) {
			char nb[20];

			snprintf(nb, sizeof(nb), "%s-gpio-bank", bd->name);
			if ((!strcmp(ch->name, nb) || !strcmp(ch->name, bd->name)) &&
			    of_find_property(ch, "gpio-controller", NULL))
				b->fwnode = &ch->fwnode;
		}
		if (!b->fwnode)
			note("%s : pas de nœud pour le banc %s (le noyau le signale aussi)", c->chemin, bd->name);
		b->gpio_chip = samsung_gpiolib_chip;
		b->gpio_chip.data = b;
		b->gpio_chip.label = b->name;
		base += b->nr_pins;
	}
	d->nr_pins = base;
	pins = calloc(base, sizeof(*pins));
	for (int i = 0; i < c->nbancs; i++)
		for (int p = 0; p < d->pin_banks[i].nr_pins; p++, n++) {
			char *nm = malloc(PIN_NAME_LENGTH);

			snprintf(nm, PIN_NAME_LENGTH, "%s-%d", d->pin_banks[i].name, p);
			pins[n].number = n;
			pins[n].name = nm;
		}
	d->pctl.pins = pins;
	d->pctl.npins = base;
	d->pin_groups = samsung_pinctrl_create_groups(&c->dev, d, &cnt);
	d->nr_groups = cnt;
	for (struct device_node *ch = np->child; ch; ch = ch->sibling)
		if (samsung_pinctrl_create_function(&c->dev, d, ch, &c->fonctions[c->nfonctions]) > 0)
			c->nfonctions++;
	d->pmx_functions = c->fonctions;
	d->nr_functions = c->nfonctions;
	samsung_pud_value_init(d);
	c->pctl.dev = &c->dev;
	c->pctl.drvdata = d;
}
static struct ctl *ctl_de(struct device_node *n)
{
	for (; n; n = n->parent)
		for (size_t i = 0; i < ARRAY_SIZE(ctls); i++)
			if (ctls[i].d.dev && ctls[i].dev.of_node == n)
				return &ctls[i];
	return NULL;
}
static struct samsung_pin_bank *banc_de(struct device_node *n)
{
	struct ctl *c = ctl_de(n);

	for (unsigned int i = 0; c && i < c->d.nr_banks; i++)
		if (c->d.pin_banks[i].fwnode == &n->fwnode)
			return &c->d.pin_banks[i];
	return NULL;
}
struct irq_domain *sim_domaine_de(struct device_node *n)
{
	struct samsung_pin_bank *b = banc_de(n);

	return b ? b->irq_domain : NULL;
}

/* pinctrl core : pinctrl_bind_pins -> pinctrl_select_state("default")
 * -> pinctrl_commit_state (core.c l.1323) : toutes les fonctions (pinmux)
 * d'abord, dans l'ordre des réglages (l.1341), puis toutes les
 * configurations (l.1364). Les réglages viennent de dt_node_to_map
 * (samsung_dt_node_to_map, 7.3.7) pour chaque phandle de pinctrl-0. */
static void pinctrl_defaut(struct device_node *np)
{
	struct property *p = of_find_property(np, "pinctrl-0", NULL);
	struct { struct ctl *c; struct pinctrl_map m; } reglages[64];
	int nr = 0;

	acteur = "pinctrl core (default)";
	for (int i = 0; p && i < p->length / 4; i++) {
		struct device_node *etat = dt_phandle(be32((const unsigned char *)p->value + 4 * i));
		struct ctl *c = ctl_de(etat);
		struct pinctrl_map *map;
		unsigned int n;

		samsung_dt_node_to_map(&c->pctl, etat, &map, &n);
		note("état %s (%s) : %u réglages", etat->full_name, c->chemin, n);
		for (unsigned int k = 0; k < n; k++) {
			reglages[nr].c = c;
			reglages[nr++].m = map[k];
		}
	}
	for (int pass = 0; pass < 2; pass++)
		for (int i = 0; i < nr; i++) {
			struct ctl *c = reglages[i].c;
			struct pinctrl_map *m = &reglages[i].m;
			const char *grp = m->type == PIN_MAP_TYPE_MUX_GROUP ? m->data.mux.group : m->data.configs.group_or_pin;
			unsigned int g, f;

			for (g = 0; g < c->d.nr_groups && strcmp(c->d.pin_groups[g].name, grp); g++)
				;
			if (g == c->d.nr_groups) {
				printf("KO groupe %s introuvable\n", grp);
				nko++;
				continue;
			}
			if (pass == 0 && m->type == PIN_MAP_TYPE_MUX_GROUP) {
				for (f = 0; f < c->d.nr_functions && strcmp(c->d.pmx_functions[f].name, m->data.mux.function); f++)
					;
				acteur = "pinctrl: set_mux";
				samsung_pinmux_set_mux(&c->pctl, f, g);
			} else if (pass == 1 && m->type == PIN_MAP_TYPE_CONFIGS_GROUP) {
				acteur = "pinctrl: pin_config_group_set";
				samsung_pinconf_group_set(&c->pctl, g, m->data.configs.configs, m->data.configs.num_configs);
			}
		}
}

/* ======================= gpiolib ======================= */
struct gpio_desc { struct samsung_pin_bank *b; unsigned int off; unsigned long flags; const char *nom; };
int gpiochip_generic_request(struct gpio_chip *gc, unsigned int off)
{
	/* pinctrl_gpio_request -> pinmux_request_gpio -> pin_request :
	 * comptes seulement ; samsung_pinmux_ops n'a ni strict ni
	 * gpio_request_enable (pinctrl-samsung.c l.429-434) */
	(void)gc; (void)off;
	return 0;
}
void gpiochip_generic_free(struct gpio_chip *gc, unsigned int off) { (void)gc; (void)off; }
int gpiochip_lock_as_irq(struct gpio_chip *gc, unsigned int off) { (void)gc; (void)off; return 0; }
/* devm_gpiod_get_optional -> gpiod_find_and_request : lit « <con>-gpios »,
 * gpiod_request, puis gpiod_configure_flags (gpiolib.c l.5025) */
struct gpio_desc *devm_gpiod_get_optional(struct device *d, const char *con, enum gpiod_flags fl)
{
	char nom[64];
	struct property *p;
	struct gpio_desc *g;
	int r;

	snprintf(nom, sizeof(nom), "%s-gpios", con);
	p = of_find_property(d->of_node, nom, NULL);
	if (!p)
		return NULL;
	g = calloc(1, sizeof(*g));
	g->b = banc_de(dt_phandle(be32(p->value)));
	g->off = be32((const unsigned char *)p->value + 4);
	g->nom = con;
	if (be32((const unsigned char *)p->value + 8) & 1)	/* GPIO_ACTIVE_LOW */
		g->flags |= 1;
	acteur = con;
	g->b->gpio_chip.request(&g->b->gpio_chip, g->off);
	/* gpiod_set_transitory -> PIN_CONFIG_PERSIST_STATE : set_config
	 * (samsung_gpio_set_config, 7.3.7) répond -ENOTSUPP, ignoré */
	r = g->b->gpio_chip.set_config(&g->b->gpio_chip, g->off, pinconf_to_config_packed(PIN_CONFIG_PERSIST_STATE, 1));
	note("gpiod %s (%s-%u) : PERSIST_STATE -> %d (rien d'écrit)", con, g->b->name, g->off, r);
	if (fl & 2) {	/* GPIOD_FLAGS_BIT_DIR_OUT : gpiod_direction_output_nonotify */
		int v = !!(fl & 4);

		if (g->flags & 1)
			v = !v;
		r = g->b->gpio_chip.set_config(&g->b->gpio_chip, g->off, pinconf_to_config_packed(PIN_CONFIG_DRIVE_PUSH_PULL, 0));
		note("gpiod %s : DRIVE_PUSH_PULL -> %d (rien d'écrit) ; gpio_set_bias : aucun drapeau, rien", con, r);
		acteur = "gpiolib: direction_output";
		g->b->gpio_chip.direction_output(&g->b->gpio_chip, g->off, v);
	}
	return g;
}
/* gpiod_set_value_cansleep -> gpiod_set_value_nocheck -> gc->set */
void gpiod_set_value_cansleep(struct gpio_desc *g, int v)
{
	if (!g)
		return;
	if (g->flags & 1)
		v = !v;
	acteur = g->nom;
	note("gpiod_set_value_cansleep %s (%s-%u) <- %d", g->nom, g->b->name, g->off, v);
	acteur = "gpiolib: set";
	g->b->gpio_chip.set(&g->b->gpio_chip, g->off, v);
}
int gpiod_to_irq(const struct gpio_desc *g) { (void)g; return -ENXIO; }
int devm_regulator_bulk_get(struct device *d, int n, struct regulator_bulk_data *s)
{
	(void)d; (void)s;
	note("regulators vbat, vddio : absents du nœud, régulateurs factices (aucune écriture)");
	return n ? 0 : 0;
}
void device_init_wakeup(struct device *d, bool on) { (void)d; note("device_init_wakeup(%d) : rien d'écrit (le PMU n'est touché qu'en veille)", on); }
void pm_runtime_enable(struct device *d) { (void)d; note("pm_runtime_enable ; zbt-b1lte écrit « on » dans power/control : jamais de bcm_suspend_device"); }

/* ======================= tty, serial core, serdev ======================= */
struct uart_state { struct uart_port *port; int pm; struct ktermios t; bool init; };
static struct uart_state etat_port;
static struct uart_port *le_port;
/* serial_core.c l.2793-2825 */
int uart_register_driver(struct uart_driver *d)
{
	d->state = &etat_port;
	return 0;
}
/* uart_change_pm (serial_core.c) : appelle ops->pm seulement si l'état change */
static void change_pm(int n)
{
	if (etat_port.pm != n) {
		acteur = n ? "serial core: pm(OFF)" : "serial core: pm(ON)";
		le_port->ops->pm(le_port, n, etat_port.pm);
		etat_port.pm = n;
	}
}
static void update_mctrl(unsigned int set, unsigned int clear)	/* l.183-192 */
{
	unsigned int old = le_port->mctrl;

	le_port->mctrl = (old & ~clear) | set;
	if (old != le_port->mctrl) {
		acteur = "serial core: set_mctrl";
		le_port->ops->set_mctrl(le_port, le_port->mctrl);
	}
}
/* uart_add_one_port -> serial_core_add_one_port (pm_state UNDEFINED) ->
 * uart_configure_port : config_port, pm(ON), set_mctrl(mctrl & DTR),
 * uart_rs485_config (rs485 absent : rien), pm(OFF) hors console ; puis
 * serdev_tty_port_register : le contrôleur serdev et son appareil
 * « bluetooth » sont créés, sans pilote tant que hci_uart n'est pas chargé */
int uart_add_one_port(struct uart_driver *d, struct uart_port *p)
{
	(void)d;
	le_port = p;
	p->state = &etat_port;
	etat_port.port = p;
	etat_port.pm = -1;
	acteur = "serial core: config_port";
	p->ops->config_port(p, UART_CONFIG_TYPE);
	if (p->type == PORT_UNKNOWN)
		return 0;
	change_pm(0);
	acteur = "serial core: set_mctrl";
	p->mctrl &= TIOCM_DTR;
	p->ops->set_mctrl(p, p->mctrl);
	change_pm(3);
	note("serdev : contrôleur et appareil « bluetooth » enregistrés ; pas de pilote (hci_uart non chargé)");
	return 0;
}
/* uart_get_baud_rate (serial_core.c) : c_ospeed dans [min, max] */
unsigned int uart_get_baud_rate(struct uart_port *p, struct ktermios *t, const struct ktermios *o, unsigned int min, unsigned int max)
{
	(void)p; (void)o;
	if (t->c_ospeed >= min && t->c_ospeed <= max)
		return t->c_ospeed;
	return 9600;
}
/* uart_change_line_settings, l.206-240 */
static void line_settings(const struct ktermios *old)
{
	acteur = "samsung_tty: set_termios";
	le_port->ops->set_termios(le_port, &etat_port.t, old);
}
/* tty_set_termios -> uart_set_termios, l.1663-1715 */
static void tty_set_termios(struct ktermios *n)
{
	struct ktermios old = etat_port.t;
	unsigned int mask = IGNBRK | BRKINT | IGNPAR | PARMRK | INPCK;

	etat_port.t = *n;
	if (!((n->c_cflag ^ old.c_cflag) | (n->c_ospeed ^ old.c_ospeed) | (n->c_ispeed ^ old.c_ispeed) |
	      ((n->c_iflag ^ old.c_iflag) & mask))) {
		note("uart_set_termios : rien de changé, rien d'écrit (l.1693-1698)");
		return;
	}
	line_settings(&old);
}
/* ttyport_open (serdev-ttyport.c l.95-145) -> uart_open -> tty_port_open
 * (tty_port.c l.780-806) -> uart_port_activate -> uart_startup(init_hw =
 * false) -> uart_port_startup (l.308-345) ; puis tty_port_block_til_ready
 * sans filp : C_BAUD, donc tty_port_raise_dtr_rts (tty_port.c l.542-546)
 * -> uart_dtr_rts -> uart_port_dtr_rts(true) (l.197-203, 1922-1930) ;
 * enfin ttyport_open règle 8 bits, CRTSCTS, CLOCAL (l.127-138) */
static int serdev_ouvre(void)
{
	struct ktermios k;

	/* init_termios : B9600 | CS8 | CREAD | HUPCL | CLOCAL, 9600 (l.2823-2825) */
	memset(&etat_port.t, 0, sizeof(etat_port.t));
	etat_port.t.c_cflag = B9600 | CS8 | CREAD | HUPCL | CLOCAL;
	etat_port.t.c_ispeed = etat_port.t.c_ospeed = 9600;
	change_pm(0);
	acteur = "samsung_tty: startup";
	if (le_port->ops->startup(le_port))
		return -EIO;
	line_settings(NULL);
	if (etat_port.t.c_cflag & CBAUD)
		update_mctrl(TIOCM_DTR | TIOCM_RTS, 0);
	k = etat_port.t;
	k.c_iflag &= ~(IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON);
	k.c_oflag &= ~OPOST;
	k.c_lflag &= ~(ECHO | ECHONL | ICANON | ISIG | IEXTEN);
	k.c_cflag &= ~(CSIZE | PARENB);
	k.c_cflag |= CS8 | CRTSCTS | CLOCAL;
	note("ttyport_open : 8 bits, CRTSCTS, CLOCAL");
	tty_set_termios(&k);
	return 0;
}
/* ttyport_set_baudrate (l.159-171) : c_cflag sans CBAUD + vitesse codée */
unsigned int serdev_device_set_baudrate(struct serdev_device *s, unsigned int speed)
{
	struct ktermios k = etat_port.t;

	(void)s;
	note("serdev_device_set_baudrate(%u)", speed);
	k.c_cflag = (k.c_cflag & ~CBAUD) | BOTHER;
	k.c_ispeed = k.c_ospeed = speed;
	tty_set_termios(&k);
	return speed;
}
bool hci_uart_has_flow_control(struct hci_uart *hu) { return hu->serdev != NULL; }	/* hci_ldisc.c l.322-326 */
struct sk_buff *__hci_cmd_sync(struct hci_dev *h, u16 op, u32 len, const void *p, u32 t)
{
	static struct sk_buff s;

	(void)h; (void)len; (void)t;
	if (op == 0xfc18)
		note("HCI vers la puce : 0xfc18 (vitesse de la puce) %u bit/s, par l'UART, aucun registre",
		     ((const struct bcm_update_uart_baud_rate *)p)->baud_rate);
	else
		note("HCI vers la puce : %#06x (%u octets), par l'UART, aucun registre", op, len);
	return &s;
}
int btbcm_initialize(struct hci_dev *h, bool *fw, bool a)
{
	(void)h; (void)a;
	note("btbcm_initialize : lecture de la version, puis brcm/BCM4362A2.hcd envoyé par HCI (aucun registre)");
	*fw = true;
	return 0;
}
int btbcm_finalize(struct hci_dev *h, bool *fw, bool a) { (void)h; (void)fw; (void)a; note("btbcm_finalize : HCI seulement"); return 0; }

/* ======================= scénarios ======================= */
static struct platform_device usi_pdev, uart_pdev;
static struct serdev_device bt_serdev;
static struct hci_dev bt_hdev = { .name = "hci0" };

int of_platform_populate(struct device_node *np, const void *m, const void *l, struct device *parent)
{
	struct device_node *s = NULL;

	(void)m; (void)l;
	for (struct device_node *c = np->child; c; c = c->sibling)
		if (!strcmp(c->name, "serial"))
			s = c;
	uart_pdev.name = "serial@10840000";
	uart_pdev.dev.nom = "10840000.serial";
	uart_pdev.dev.of_node = s;
	uart_pdev.dev.parent = parent;
	uart_pdev.dev.match_data = &exynos8895_serial_drv_data;	/* samsung,exynos8895-uart (l.2650) */
	res_de(&uart_pdev);
	note("of_platform_populate : %s", s->full_name);
	pinctrl_defaut(s);	/* really_probe -> pinctrl_bind_pins */
	acteur = "samsung_tty: probe";
	return s3c24xx_serial_probe(&uart_pdev);
}

/* A : le BOOT BT=1 démarre ; bt.on absent : rien de Bluetooth n'est chargé */
static int phase_a(void)
{
	int r;

	debut_phase("A");
	/* le CMGP sondé (samsung_pinctrl_probe) : rien d'écrit dans
	 * get_soc_data, register, gpiolib_register (pas de get_direction :
	 * les CON ne sont même pas lus) ; exynos_eint_wkup_init, 7.3.7 */
	acteur = "pinctrl CMGP: probe";
	ctl_init(&ctls[2]);
	r = exynos_eint_wkup_init(&ctls[2].d);
	note("exynos_eint_wkup_init (CMGP) -> %d ; eint_num après le CMGP : %d", r, eint_num);
	/* l'USI (exynos_usi_probe, 7.3.7) */
	usi_pdev.name = "usi@108400c0";
	usi_pdev.dev.nom = "108400c0.usi";
	usi_pdev.dev.of_node = dt_noeud("/soc@0/usi@108400c0");
	usi_pdev.dev.match_data = &exynos850_usi_data;	/* samsung,exynos850-usi */
	res_de(&usi_pdev);
	acteur = "exynos-usi: probe";
	r = exynos_usi_probe(&usi_pdev);
	note("exynos_usi_probe -> %d", r);
	return r;
}

/* B : bt.on ; zbt-b1lte charge bluetooth, btbcm, hci_uart : hci_bcm se lie
 * à l'appareil serdev « bluetooth » */
static struct bcm_device *bdev_b;
static int phase_b(void)
{
	struct hci_uart *hu;
	int r;

	debut_phase("B");
	bt_serdev.dev.nom = "serial0-0";
	bt_serdev.dev.of_node = dt_noeud("/soc@0/usi@108400c0/serial@10840000/bluetooth");
	bt_serdev.dev.parent = &uart_pdev.dev;
	bt_serdev.dev.match_data = NULL;	/* brcm,bcm4329-bt : sans .data (hci_bcm.c l.1586) */
	pinctrl_defaut(bt_serdev.dev.of_node);	/* really_probe -> pinctrl_bind_pins */
	acteur = "hci_bcm: serdev_probe";
	/* bcm_serdev_probe s'arrête sur hci_uart_register_device : on le
	 * remplace par sa reproduction (hci_serdev.c l.302-372), plus bas */
	r = bcm_serdev_probe(&bt_serdev);
	if (r)
		return r;
	bdev_b = serdev_device_get_drvdata(&bt_serdev);
	hu = &bdev_b->serdev_hu;
	note("bcm : oper_speed %u, init_speed %u, irq %d, irq_active_low %d", bdev_b->oper_speed, bdev_b->init_speed, bdev_b->irq, bdev_b->irq_active_low);
	/* hci_uart_register_device_priv : serdev_device_open, p->open */
	acteur = "serdev: open";
	if (serdev_ouvre())
		return -EIO;
	acteur = "hci_bcm: open";
	r = bcm_open(hu);
	if (r)
		return r;
	hu->proto = &bcm_proto;
	hu->hdev = &bt_hdev;
	/* hci_register_dev -> mise en marche -> hci_uart_open (PROTO_READY :
	 * rien, l.125-130) -> hci_uart_setup (l.178-215) */
	note("hci_uart_setup : vitesse initiale %u", hu->init_speed ? hu->init_speed : hu->proto->init_speed);
	serdev_device_set_baudrate(hu->serdev, hu->init_speed ? hu->init_speed : hu->proto->init_speed);
	if (hu->proto->set_baudrate && (hu->oper_speed ? hu->oper_speed : hu->proto->oper_speed)) {
		unsigned int s = hu->oper_speed ? hu->oper_speed : hu->proto->oper_speed;

		acteur = "hci_bcm: set_baudrate";
		if (!hu->proto->set_baudrate(hu, s))
			serdev_device_set_baudrate(hu->serdev, s);
	}
	acteur = "hci_bcm: setup";
	r = hu->proto->setup(hu);
	note("bcm_setup -> %d", r);
	return r;
}
/* hci_bcm.c l.1557 : bcm_serdev_probe finit par hci_uart_register_device ;
 * le banc le fait plus haut, dans l'ordre de hci_serdev.c */
int hci_uart_register_device(struct hci_uart *hu, const struct hci_uart_proto *p)
{
	(void)p;
	hu->serdev = &bt_serdev;
	return 0;
}

/* ======================= listes A et B (docs/versions/052-bluetooth.md §3.3) ======================= */
struct attendu { uintptr_t a; const char *id; u32 v; u32 masque; const char *quoi; };
/* « masque » : les bits que la liste fixe ; 0 = registre qui ne doit pas changer */
/* A2 : 0x2 avec scripts/patch-exynos-usi-option.py (décision de x13alx du
 * 2026-12-12, valeur de Samsung) ; 0x3 avec le pilote tel quel (PATCH_USI=0) */
#ifndef A2_ATTENDU
#define A2_ATTENDU 0x00000002
#endif
static const struct attendu liste_a[] = {
	{ 0x108400c4, "A1", 0x00000000, ~0u, "USI_CON : sort du reset" },
	{ 0x108400c8, "A2", A2_ATTENDU, ~0u, A2_ATTENDU == 2 ? "USI_OPTION : CLKREQ_ON seul, écrit entier (notre correctif, comme Samsung)" : "USI_OPTION : CLKREQ_ON, bit 0 laissé (pilote tel quel)" },
	{ 0x10821000, "-", 0x00000001, ~0u, "SW_CONF : aucune écriture (déjà UART)" },
	{ 0x158500a0, "A3", 0x02222222, ~0u, "gpq0 CON" },
	{ 0x158500a8, "A4", 0x03333333, ~0u, "gpq0 PUD" },
	{ 0x158500ac, "A5", 0x02000000, ~0u, "gpq0 DRV" },
	{ 0x10840038, "A6", 0x0000000f, ~0u, "UINTM : tout masqué" },
	{ 0x10840034, "A6", 0x0000000f, ~0u, "UINTSP" },
	{ 0x10840004, "A7", 0x000003c5, ~0u, "UCON : S5PV210_UCON_DEFAULT" },
	{ 0x10840008, "A8", 0x00000111, ~0u, "UFCON : 0x117 puis 0x111" },
};
static const struct attendu liste_b[] = {
	{ 0x15c30100, "B1", 0x00000001, ~0u, "gpm8 CON : sortie" },
	{ 0x15c30108, "B2", 0x00000000, ~0u, "gpm8 PUD" },
	{ 0x15c30104, "B3", 0x00000001, ~0u, "gpm8 DAT : 0 à la sonde, 1 à l'ouverture" },
	{ 0x104300c0, "B4", 0x00000001, ~0u, "gpg2 CON" },
	{ 0x104300c8, "B5", 0x01110110, ~0u, "gpg2 PUD" },
	{ 0x104300d0, "B6", 0x00002aab, ~0u, "gpg2 CONPDN" },
	{ 0x104300d4, "B7", 0x01111110, ~0u, "gpg2 PUDPDN" },
	{ 0x104300c4, "B8", 0x0000000d, ~0u, "gpg2 DAT : 0xc à la sonde, 0xd à l'ouverture" },
	{ 0x15850040, "B9", 0x000ff000, ~0u, "gpa2 CON : gpa2-3 en EINT" },
	{ 0x15850048, "-", 0x11101111, ~0u, "gpa2 PUD : inchangé" },
	/* depuis le relevé 052-2 : registres entiers (avant 0x00040000, 0xef) */
	{ 0x15850708, "B10", 0x00043000, ~0u, "gpa2 EINT_CON : bits 15-12 <- 3 (front montant), gpa2-4 (Power) gardé à 4" },
	{ 0x15850908, "B11", 0x000000e7, ~0u, "gpa2 EINT_MASK : bit 3 <- 0, gpa2-4 (Power) gardé démasqué" },
	/* B12, le port : la liste ne donnait pas de valeurs ; calculées à la
	 * main depuis samsung_tty.c (200 MHz, 3 000 000 bit/s, 8N1, CRTSCTS) */
	{ 0x10840000, "B12", 0x00000003, ~0u, "ULCON : 8N1" },
	{ 0x10840028, "B12", 0x00000003, ~0u, "UBRDIV : 200e6/3e6 = 66 ; 66/16 - 1" },
	{ 0x1084002c, "B12", 0x00000002, ~0u, "UFRACVAL : 66 & 15" },
	{ 0x1084000c, "B12", 0x00000011, 0x000000f1, "UMCON : AFC, RTS, seuil AFC à 0" },
	{ 0x10840004, "B12", 0x0000f3c5, ~0u, "UCON : réception par le processeur, délai 0xf" },
	{ 0x10840008, "B12", 0x00000131, ~0u, "UFCON : files remises à zéro, seuil de réception relevé (startup)" },
	{ 0x10840038, "B12", 0x0000000e, ~0u, "UINTM : réception démasquée" },
};

struct final { u32 v; bool ecrit; };
static void releve_final(struct final *f)
{
	for (size_t i = 0; i < NREGS; i++) {
		f[i].v = regs[i].v;
		f[i].ecrit = regs[i].ecrit > 0;
	}
}
/* compare deux passages (0 et 0xffffffff) à une liste ; tout registre qui
 * change hors de la liste, ou qui est écrit sans y être, est un écart */
static void compare(const char *nom, const struct attendu *l, size_t n, struct final *f0, struct final *f1, const u32 *debut0)
{
	printf("\n== comparaison, liste %s\n", nom);
	for (size_t i = 0; i < NREGS; i++) {
		const struct attendu *a = NULL;
		u32 etabli = ~(f0[i].v ^ f1[i].v);

		for (size_t k = 0; k < n; k++)
			if (l[k].a == regs[i].a)
				a = &l[k];
		if (regs[i].w1c) {
			if (f0[i].ecrit)
				printf("NOTE %s %-17s ecrit (1 = effacer) : %s\n", nom, regs[i].nom,
				       regs[i].a == 0x10840030 ? "A6, UINTP : attentes effacées" : "attente effacée");
			continue;
		}
		if (!a) {
			if (f0[i].v != debut0[i] || f0[i].ecrit) {
				printf("ECART %s hors liste : %-17s 0x%08lx avant 0x%08x apres 0x%08x (etablis 0x%08x)%s\n", nom,
				       regs[i].nom, (unsigned long)regs[i].a, debut0[i], f0[i].v, etabli,
				       f0[i].v == debut0[i] ? " : ecrit, valeur inchangée" : "");
			}
			continue;
		}
		if ((etabli & a->masque) != a->masque)
			printf("KO %s %s %-17s : bits 0x%08x dépendent de l'état inconnu\n", nom, a->id, regs[i].nom,
			       a->masque & ~etabli), nko++;
		else if ((f0[i].v & a->masque) != (a->v & a->masque))
			printf("KO %s %s %-17s : attendu 0x%08x (masque 0x%08x), obtenu 0x%08x\n", nom, a->id, regs[i].nom,
			       a->v, a->masque, f0[i].v), nko++;
		else
			printf("OK %s %s %-17s 0x%08lx = 0x%08x (masque 0x%08x) : %s%s\n", nom, a->id, regs[i].nom,
			       (unsigned long)regs[i].a, f0[i].v & a->masque, a->masque, a->quoi,
			       f0[i].ecrit ? "" : " [aucune écriture]");
		if (a->masque != ~0u && (etabli & ~a->masque) != ~a->masque && regs[i].connu == false)
			printf("   (%s : hors du masque, les bits 0x%08x restent ceux d'avant, non relevés)\n", regs[i].nom, ~etabli);
	}
}

static int passage(u32 fill, struct final *fa, struct final *fb, u32 *debut_a, u32 *debut_b)
{
	int r;

	regs_init(fill);
	memset(irqs, 0, sizeof(irqs));
	nirq = 100;
	eint_num = 0;
	memset(&usi_pdev, 0, sizeof(usi_pdev));
	memset(&uart_pdev, 0, sizeof(uart_pdev));
	memset(&bt_serdev, 0, sizeof(bt_serdev));
	memset(&etat_port, 0, sizeof(etat_port));
	memset(s3c24xx_serial_ports, 0, sizeof(s3c24xx_serial_ports));
	s3c24xx_uart_drv.state = NULL;
	probe_index = 0;
	for (size_t i = 0; i < ARRAY_SIZE(ctls); i++) {
		memset(&ctls[i].d, 0, sizeof(ctls[i].d));
		ctls[i].nfonctions = 0;
	}
	/* sous #97 : ALIVE et PERIC0 sont en service, le CMGP n'est pas déclaré */
	phase = "init";
	acteur = "#97 en service";
	ctl_init(&ctls[0]);
	ctl_init(&ctls[1]);
	r = exynos_eint_wkup_init(&ctls[0].d);	/* ALIVE, déjà fait sous #97 */
	if (bavard)
		printf("   . (#97) ALIVE : exynos_eint_wkup_init -> %d, eint_num %d ; aucune écriture attendue\n", r, eint_num);
	for (size_t i = 0; i < NREGS; i++)
		debut_a[i] = regs[i].v;
	gic_actives = 0;
	r = phase_a();
	if (bavard)
		printf("   . GIC : %d lignes activées en A (hors simulation)\n", gic_actives);
	releve_final(fa);
	if (r)
		return r;
	for (size_t i = 0; i < NREGS; i++)
		debut_b[i] = regs[i].v;
	gic_actives = 0;
	r = phase_b();
	if (bavard)
		printf("   . GIC : %d lignes activées en B (hors simulation)\n", gic_actives);
	releve_final(fb);
	return r;
}

int main(void)
{
	static struct final a0[NREGS], b0[NREGS], a1[NREGS], b1[NREGS];
	static u32 da0[NREGS], db0[NREGS], da1[NREGS], db1[NREGS];
	int r0, r1;

	setvbuf(stdout, NULL, _IOLBF, 0);
	dt_init();
	printf("== passage 1 : registres non relevés à 0x00000000\n");
	r0 = passage(0, a0, b0, da0, db0);
	bavard = 0;
	r1 = passage(0xffffffff, a1, b1, da1, db1);
	bavard = 1;
	printf("\n== passage 2 : registres non relevés à 0xffffffff (journal tu) : retours %d %d\n", r0, r1);
	if (r0 || r1)
		printf("KO une sonde a échoué : %d, %d\n", r0, r1), nko++;
	compare("A", liste_a, ARRAY_SIZE(liste_a), a0, a1, da0);
	compare("B", liste_b, ARRAY_SIZE(liste_b), b0, b1, db0);
	if (hors_carte)
		printf("KO %d accès hors de la carte des registres\n", hors_carte), nko++;
	printf("\nBILAN SIM : %d KO\n", nko);
	return nko ? 1 : 0;
}
