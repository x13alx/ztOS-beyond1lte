// SPDX-License-Identifier: GPL-2.0
/*
 * kfake.c : fausse puce MAX77705 et faux noyau pour la simulation de la
 * marche 1 (docs/versions/052-max77705.md). Le code des pilotes est celui de
 * Linux 7.3.7 ; ici, seulement ce qui les entoure. Chaque règle du noyau qui
 * décide d'une écriture est reprise de 7.3.7, ligne citée :
 *
 * - regmap_update_bits : lit, calcule, n'écrit que si la valeur change
 *   (drivers/base/regmap/regmap.c l.3252-3283, bus i2c sans reg_update_bits) ;
 * - regmap_field_write : update_bits sur le masque du champ (regmap.c,
 *   regmap_field_update_bits_base) ;
 * - reg_base ajouté à l'adresse (regmap.c l.1628-1638) ;
 * - regmap-irq à l'ajout : tous les masques posés par update_bits, pas
 *   d'acquittement sans init_ack_masked, pas de wake_base
 *   (drivers/base/regmap/regmap-irq.c, regmap_add_irq_chip_fwnode, l.840-880
 *   de la fonction : boucle mask_buf, puis request_threaded_irq) ; demander
 *   une interruption fille démasque son bit (regmap_irq_enable puis
 *   regmap_irq_sync_unlock : update_bits(mask_base, mask_buf_def, mask_buf)) ;
 * - request_threaded_irq sur une ligne 0 ou négative : -EINVAL (pas de
 *   descripteur) ;
 * - i2c_match_id : comparaison du nom du client, tiré du compatible sans le
 *   préfixe du fabricant (drivers/i2c/i2c-core-base.c l.106-118) ;
 * - mfd : une cellule dont le compatible a un nœud fils désactivé n'est pas
 *   créée ; sans nœud, la cellule est créée sans of_node et se lie par son
 *   nom (drivers/mfd/mfd-core.c, mfd_add_device) ;
 * - power_supply : battery_info lu pour une BATTERY, -ENODEV/-ENOENT tolérés
 *   (drivers/power/supply/power_supply_core.c l.1783-1787), puis desc->init ;
 *   power_supply_get_battery_info : -ENOENT sans monitored-battery (l.743-745),
 *   champs absents à -EINVAL.
 */
#include "kfake.h"
#include <stdarg.h>

const char *sim_phase = "?";
static FILE *sim_out;

int sim_log(const char *fmt, ...)
{
	va_list ap;

	if (!sim_out)
		sim_out = stdout;
	va_start(ap, fmt);
	vfprintf(sim_out, fmt, ap);
	va_end(ap);
	return 0;
}

/* ---------- la fausse puce ---------- */
#define SIM_NADDR 4
static const unsigned short sim_addrs[SIM_NADDR] = { 0x66, 0x69, 0x36, 0x25 };
/*
 * Chaque registre porte un masque des bits connus : un relevé peut ne donner
 * qu'un champ (par exemple le mode de CNFG_00). Un bit inconnu vaut 0 dans la
 * fausse puce et la sortie le signale par « ? ».
 */
u16 sim_reg[SIM_NADDR][256];
u16 sim_kmask[SIM_NADDR][256];
bool sim_read_unknown[SIM_NADDR][256];
int sim_reads[SIM_NADDR][256];
u16 sim_rc[SIM_NADDR][256];	/* bits effacés par une lecture (registres d'interruption) */
void (*sim_write_hook)(unsigned short addr, unsigned int reg, unsigned int val);


struct sim_write sim_writes[512];
int sim_nwrites;

int sim_idx(unsigned short addr)
{
	for (int i = 0; i < SIM_NADDR; i++)
		if (sim_addrs[i] == addr)
			return i;
	return -1;
}

static u16 sim_full(unsigned short addr) { return addr == 0x36 ? 0xffff : 0xff; }

void sim_chip_reset(void)
{
	memset(sim_reg, 0, sizeof(sim_reg));
	memset(sim_kmask, 0, sizeof(sim_kmask));
	memset(sim_read_unknown, 0, sizeof(sim_read_unknown));
	memset(sim_reads, 0, sizeof(sim_reads));
	memset(sim_rc, 0, sizeof(sim_rc));
	sim_write_hook = NULL;
	sim_nwrites = 0;
	sim_nreqs = 0;
}

/* valeur relevée sur une partie des bits seulement */
void sim_set_part(unsigned short addr, unsigned int reg, u16 val, u16 mask)
{
	int i = sim_idx(addr);

	sim_reg[i][reg] = (sim_reg[i][reg] & ~mask) | (val & mask);
	sim_kmask[i][reg] |= mask;
}

void sim_set(unsigned short addr, unsigned int reg, u16 val) { sim_set_part(addr, reg, val, sim_full(addr)); }
u16 sim_get(unsigned short addr, unsigned int reg) { return sim_reg[sim_idx(addr)][reg]; }
u16 sim_known_mask(unsigned short addr, unsigned int reg) { return sim_kmask[sim_idx(addr)][reg]; }

static int sim_bus_read(unsigned short addr, unsigned int reg, unsigned int *val, int w16)
{
	int i = sim_idx(addr);

	if (i < 0 || reg > 0xff)
		return -ENXIO;
	sim_reads[i][reg]++;
	if (sim_kmask[i][reg] != sim_full(addr))
		sim_read_unknown[i][reg] = true;
	*val = w16 ? sim_reg[i][reg] : (sim_reg[i][reg] & 0xff);
	sim_reg[i][reg] &= ~sim_rc[i][reg];
	return 0;
}

/* « 0x52 », « ?0x00 » (rien de connu) ou « 0x05/0f » (bits 0x0f connus) */
const char *sim_fmt_old(unsigned short addr, u16 v, u16 kmask)
{
	static char buf[4][24];
	static int n;
	char *b = buf[n++ & 3];
	int w = addr == 0x36 ? 4 : 2;

	if (kmask == sim_full(addr))
		snprintf(b, 24, "0x%0*x", w, v);
	else if (!kmask)
		snprintf(b, 24, "?0x%0*x", w, v);
	else
		snprintf(b, 24, "0x%0*x/%0*x", w, v, w, kmask);
	return b;
}

static int sim_bus_write(unsigned short addr, unsigned int reg, unsigned int val, int w16)
{
	int i = sim_idx(addr);
	struct sim_write *w;

	if (i < 0 || reg > 0xff)
		return -ENXIO;
	val &= w16 ? 0xffff : 0xff;
	if (sim_nwrites < (int)ARRAY_SIZE(sim_writes)) {
		w = &sim_writes[sim_nwrites++];
		w->addr = addr;
		w->reg = reg;
		w->old = sim_reg[i][reg];
		w->oldmask = sim_kmask[i][reg];
		w->val = val;
		w->phase = sim_phase;
	}
	sim_log("ECRIT  0x%02x:0x%02x  %-12s -> 0x%0*x   [%s]\n", addr, reg,
		sim_fmt_old(addr, sim_reg[i][reg], sim_kmask[i][reg]), w16 ? 4 : 2, val, sim_phase);
	sim_reg[i][reg] = val;
	sim_kmask[i][reg] = sim_full(addr);
	if (sim_write_hook)
		sim_write_hook(addr, reg, val);
	return 0;
}

/* ---------- arbre matériel ---------- */
static const struct sim_prop *sim_find_prop(const struct device_node *np, const char *name)
{
	if (!np)
		return NULL;
	for (int i = 0; i < np->nprops; i++)
		if (!strcmp(np->props[i].name, name))
			return &np->props[i];
	return NULL;
}

int of_property_read_u32(const struct device_node *np, const char *name, u32 *v)
{
	const struct sim_prop *p = sim_find_prop(np, name);

	if (!p)
		return -EINVAL;
	*v = p->v[0];
	return 0;
}

int of_property_read_s32(const struct device_node *np, const char *name, s32 *v)
{
	return of_property_read_u32(np, name, (u32 *)v);
}

int fwnode_property_read_u32(const struct fwnode_handle *f, const char *name, u32 *v)
{
	return of_property_read_u32(f, name, v);
}

int of_get_available_child_count(const struct device_node *np) { return np->nchildren; }

/* ---------- mémoire, travaux ---------- */
void *devm_kzalloc(struct device *d, size_t n, int f) { (void)d; (void)f; return calloc(1, n); }
void *devm_kcalloc(struct device *d, size_t n, size_t s, int f) { (void)d; (void)f; return calloc(n, s); }
void *devm_kmemdup(struct device *d, const void *p, size_t n, int f)
{
	void *q = devm_kzalloc(d, n, f);

	memcpy(q, p, n);
	return q;
}


struct sim_action sim_actions[16];
int sim_nactions;

int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data)
{
	(void)d;
	sim_actions[sim_nactions].fn = fn;
	sim_actions[sim_nactions++].data = data;
	return 0;
}

static struct workqueue_struct sim_wq;
struct workqueue_struct *devm_alloc_ordered_workqueue(struct device *d, const char *fmt, int fl, ...)
{ (void)d; (void)fmt; (void)fl; return &sim_wq; }
int devm_work_autocancel(struct device *d, struct work_struct *w, void (*f)(struct work_struct *))
{ (void)d; w->func = f; return 0; }
int devm_delayed_work_autocancel(struct device *d, struct delayed_work *w, void (*f)(struct work_struct *))
{ (void)d; w->work.func = f; return 0; }
/* les travaux tournent tout de suite : la simulation suit leurs écritures */
bool queue_work(struct workqueue_struct *q, struct work_struct *w) { (void)q; w->func(w); return true; }
bool schedule_work(struct work_struct *w) { w->func(w); return true; }
bool schedule_delayed_work(struct delayed_work *w, unsigned long delay)
{ (void)delay; w->work.func(&w->work); return true; }

/* ---------- regmap ---------- */
struct regmap *devm_regmap_init_i2c(struct i2c_client *c, const struct regmap_config *cfg)
{
	struct regmap *m = calloc(1, sizeof(*m));

	m->addr = c->addr;
	m->cfg = cfg;
	return m;
}

static bool sim_in_table(const struct regmap_access_table *t, unsigned int reg)
{
	if (!t)
		return true;
	for (unsigned int i = 0; i < t->n_no_ranges; i++)
		if (reg >= t->no_ranges[i].range_min && reg <= t->no_ranges[i].range_max)
			return false;
	if (!t->n_yes_ranges)
		return true;
	for (unsigned int i = 0; i < t->n_yes_ranges; i++)
		if (reg >= t->yes_ranges[i].range_min && reg <= t->yes_ranges[i].range_max)
			return true;
	return false;
}

int regmap_read(struct regmap *m, unsigned int reg, unsigned int *val)
{
	if (m->cfg->max_register && reg > m->cfg->max_register)
		return -EIO;
	if (!sim_in_table(m->cfg->rd_table, reg))
		return -EIO;
	return sim_bus_read(m->addr, reg + m->cfg->reg_base, val, m->cfg->val_bits == 16);
}

/*
 * Ce que le pilote IMPOSE, écriture faite ou non : update_bits n'écrit pas
 * quand la valeur est déjà la bonne, et nos bits non relevés valent 0 dans la
 * fausse puce. La comparaison avec Samsung se fait donc sur ces demandes.
 */
struct sim_req sim_reqs[512];
int sim_nreqs;

static void sim_request(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val)
{
	if (sim_nreqs < (int)ARRAY_SIZE(sim_reqs))
		sim_reqs[sim_nreqs++] = (struct sim_req){ m->addr, reg + m->cfg->reg_base,
							  mask & 0xffff, val & mask & 0xffff };
}

static int sim_raw_write(struct regmap *m, unsigned int reg, unsigned int val)
{
	if (m->cfg->max_register && reg > m->cfg->max_register)
		return -EIO;
	if (!sim_in_table(m->cfg->wr_table, reg))
		return -EIO;
	return sim_bus_write(m->addr, reg + m->cfg->reg_base, val, m->cfg->val_bits == 16);
}

int regmap_write(struct regmap *m, unsigned int reg, unsigned int val)
{
	sim_request(m, reg, m->cfg->val_bits == 16 ? 0xffff : 0xff, val);
	return sim_raw_write(m, reg, val);
}

static int sim_update_bits(struct regmap *m, unsigned int reg, unsigned int mask,
			   unsigned int val, bool force)
{
	unsigned int orig, tmp;
	int ret = regmap_read(m, reg, &orig);

	sim_request(m, reg, mask, val);
	if (ret)
		return ret;
	tmp = (orig & ~mask) | (val & mask);
	if (force || tmp != orig)
		return sim_raw_write(m, reg, tmp);
	return 0;
}

int regmap_update_bits(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val)
{ return sim_update_bits(m, reg, mask, val, false); }
int regmap_write_bits(struct regmap *m, unsigned int reg, unsigned int mask, unsigned int val)
{ return sim_update_bits(m, reg, mask, val, true); }

struct regmap_field *devm_regmap_field_alloc(struct device *d, struct regmap *m, struct reg_field f)
{
	struct regmap_field *rf = devm_kzalloc(d, sizeof(*rf), 0);

	rf->map = m;
	rf->reg = f.reg;
	rf->shift = f.lsb;
	rf->mask = GENMASK(f.msb, f.lsb);
	return rf;
}

int regmap_field_read(struct regmap_field *f, unsigned int *val)
{
	unsigned int v;
	int ret = regmap_read(f->map, f->reg, &v);

	if (ret)
		return ret;
	*val = (v & f->mask) >> f->shift;
	return 0;
}

int regmap_field_write(struct regmap_field *f, unsigned int val)
{
	return regmap_update_bits(f->map, f->reg, f->mask, (val << f->shift) & f->mask);
}

struct regmap *dev_get_regmap(struct device *d, const char *name) { (void)d; (void)name; return NULL; }

/* ---------- interruptions ---------- */
#define SIM_VIRQ_STRIDE 32
struct sim_irqchip { struct regmap_irq_chip_data d; struct irq_domain dom; };
static struct sim_irqchip sim_chips[4];
static int sim_nchips;


struct sim_handler sim_handlers[16];
int sim_nhandlers;

/*
 * La ligne IRQB du cœur (gpa1-6, active basse, niveau : interrupts <6 8>).
 * Modèle : elle est basse tant qu'une source en attente (INTSRC 0x22) n'est
 * pas masquée dans INTSRC_MASK (0x23, 1 = masqué). C'est la règle sur
 * laquelle reposent le pilote de Samsung (a412cfaf8 max77705-irq.c l.448-468 :
 * INTSRC_MASK |= 0xF, puis request_threaded_irq IRQF_TRIGGER_LOW) et le cœur
 * de 7.3.7 (mask_base seul, aucun pilote de la prise). sim_src_ungated est
 * l'hypothèse contraire, pour mesurer ce qui arriverait si elle était fausse.
 * Ni l'un ni l'autre n'est relevé : c'est le scénario qui les pose.
 */
u8 sim_src_pending, sim_src_ungated;
struct sim_line_evt sim_line_evts[16];
int sim_nline_evts, sim_line_handler_runs, sim_line_handler_writes;

bool sim_line_low(void)
{
	u8 m = sim_get(0x66, 0x23) & 0x0f;

	return (sim_src_pending & (((u8)~m & 0x0f) | sim_src_ungated)) != 0;
}

static void sim_line_note(const char *quoi)
{
	bool low = sim_line_low();

	if (sim_nline_evts < (int)ARRAY_SIZE(sim_line_evts)) {
		sim_line_evts[sim_nline_evts].quoi = quoi;
		sim_line_evts[sim_nline_evts++].low = low;
	}
	sim_log("LIGNE  gpa1-6 %-5s  INTSRC_MASK 0x%02x, en attente 0x%02x  [%s]\n",
		low ? "BASSE" : "haute", sim_get(0x66, 0x23), sim_src_pending, quoi);
}

/*
 * Ce que ferait la ligne basse au moment où l'interruption est demandée :
 * regmap_irq_thread (regmap-irq.c l.470-553) lit status_base, garde les bits
 * non masqués (l.511), n'acquitte que s'il en reste (l.513-516), et rend
 * IRQ_NONE s'il n'a rien traité (l.549-552). Un tour suffit : la ligne ne
 * change pas, les suivants sont identiques ; le noyau coupe l'interruption
 * après 100 000 dont 99 900 non traitées (kernel/irq/spurious.c l.360-372).
 */
static void sim_line_thread_once(struct regmap_irq_chip_data *d)
{
	const struct regmap_irq_chip *chip = d->chip;
	unsigned int st = 0;
	int w0 = sim_nwrites;

	sim_line_handler_runs++;
	sim_phase = "regmap_irq_thread (ligne basse)";
	regmap_read(d->map, chip->status_base, &st);
	st &= ~d->mask_buf;
	if (st && chip->ack_base)
		regmap_write(d->map, chip->ack_base, st);
	sim_line_handler_writes += sim_nwrites - w0;
	sim_log("LIGNE  regmap_irq_thread : INTSRC & ~masque = 0x%02x -> %s\n", st,
		st ? "IRQ_HANDLED" : "IRQ_NONE (la ligne reste basse : tempête, puis « nobody cared »)");
	sim_phase = "sonde du cœur";
}

int devm_regmap_add_irq_chip(struct device *dev, struct regmap *map, int irq, int irq_flags,
			     int irq_base, const struct regmap_irq_chip *chip,
			     struct regmap_irq_chip_data **data)
{
	struct sim_irqchip *c;
	int ret;

	(void)irq_flags; (void)irq_base;
	if (chip->num_regs <= 0)
		return -EINVAL;
	c = &sim_chips[sim_nchips];
	memset(c, 0, sizeof(*c));
	c->d.map = map;
	c->d.chip = chip;
	c->d.np = dev->of_node;
	for (int i = 0; i < chip->num_irqs; i++)
		c->d.mask_buf_def |= chip->irqs[i].mask;
	c->d.mask_buf = c->d.mask_buf_def;
	/* regmap-irq.c : masques posés à l'ajout, par update_bits (l.839-856),
	 * AVANT request_threaded_irq (l.952) */
	if (chip->mask_base == 0x23)
		sim_line_note("sonde du cœur, avant le masque");
	if (chip->mask_base) {
		ret = regmap_update_bits(map, chip->mask_base, c->d.mask_buf_def, c->d.mask_buf);
		if (ret)
			return ret;
	}
	if (chip->mask_base == 0x23)
		sim_line_note("masque écrit (regmap-irq.c l.851-855)");
	/* init_ack_masked non posé par nos pilotes : pas d'acquittement ici */
	if (irq <= 0) {
		sim_log("  err: Failed to request IRQ %d for %s: %d\n", irq, chip->name, -EINVAL);
		return -EINVAL;
	}
	if (chip->mask_base == 0x23) {
		sim_line_note("request_threaded_irq (regmap-irq.c l.952)");
		if (sim_line_low())
			sim_line_thread_once(&c->d);
	}
	/* request_threaded_irq(irq, …) : si la ligne vient d'une autre puce
	 * regmap-irq (le chargeur sur la source CHG du cœur), elle y est démasquée */
	sim_unmask_virq(irq);
	c->d.virq_base = 1000 + SIM_VIRQ_STRIDE * sim_nchips;
	c->dom.d = &c->d;
	sim_nchips++;
	*data = &c->d;
	return 0;
}

struct irq_domain *regmap_irq_get_domain(struct regmap_irq_chip_data *d)
{
	return &container_of(d, struct sim_irqchip, d)->dom;
}

int regmap_irq_get_virq(struct regmap_irq_chip_data *d, int irq) { return d->virq_base + irq; }

/* virq d'un nœud : « interrupts » relu dans la puce mère (interrupt-parent) */
int sim_of_irq(struct device_node *np)
{
	const struct sim_prop *p = sim_find_prop(np, "interrupts");

	if (!p)
		return -ENXIO;
	if (!np->irq_parent)
		return 77;	/* ligne du SoC (gpa1-6) : numéro arbitraire */
	for (int i = 0; i < sim_nchips; i++)
		if (sim_chips[i].d.np == np->irq_parent)
			return sim_chips[i].d.virq_base + (int)p->v[0];
	return -EPROBE_DEFER;
}

int devm_request_threaded_irq(struct device *dev, int irq, irq_handler_t h, irq_handler_t t,
			      unsigned long flags, const char *name, void *data)
{
	(void)dev; (void)h; (void)flags;
	if (irq <= 0)
		return -EINVAL;
	sim_unmask_virq(irq);
	sim_handlers[sim_nhandlers].virq = irq;
	sim_handlers[sim_nhandlers].fn = t;
	sim_handlers[sim_nhandlers].data = data;
	sim_handlers[sim_nhandlers++].name = name;
	return 0;
}

void sim_unmask_virq(int irq)
{
	for (int i = 0; i < sim_nchips; i++) {
		struct regmap_irq_chip_data *d = &sim_chips[i].d;
		int hw = irq - d->virq_base;

		if (hw >= 0 && hw < d->chip->num_irqs) {
			/* regmap_irq_enable puis regmap_irq_sync_unlock */
			d->mask_buf &= ~d->chip->irqs[hw].mask;
			if (d->chip->mask_base)
				regmap_update_bits(d->map, d->chip->mask_base,
						   d->mask_buf_def, d->mask_buf);
		}
	}
}

/* ---------- i2c, plate-forme ---------- */
static struct i2c_driver *sim_i2c_drivers[8];
static int sim_ni2c;
static struct platform_driver *sim_pdrivers[8];
static int sim_npdrv;

int i2c_add_driver(struct i2c_driver *d) { sim_i2c_drivers[sim_ni2c++] = d; return 0; }
int platform_driver_register(struct platform_driver *d) { sim_pdrivers[sim_npdrv++] = d; return 0; }

const struct i2c_device_id *i2c_client_get_device_id(const struct i2c_client *c)
{
	const struct i2c_driver *drv = to_i2c_driver(c->dev.driver);
	const struct i2c_device_id *id = drv->id_table;

	if (!id)
		return NULL;
	for (; id->name[0]; id++)
		if (!strcmp(c->name, id->name))
			return id;
	return NULL;
}

static bool sim_of_match(const struct of_device_id *t, const char *compat)
{
	if (!t || !compat)
		return false;
	for (; t->compatible[0]; t++)
		if (!strcmp(t->compatible, compat))
			return true;
	return false;
}

/* tous les pilotes i2c qui reconnaissent le nœud, dans l'ordre d'inscription ;
 * un refus -ENODEV passe au suivant (drivers/base/dd.c, really_probe) */
int sim_i2c_probe_node(struct i2c_client *c, const char *only)
{
	int ret = -ENODEV;
	const char *comma = strchr(c->dev.of_node->compatible, ',');

	snprintf(c->name, sizeof(c->name), "%s", comma ? comma + 1 : c->dev.of_node->compatible);
	c->dev.name = c->name;
	c->irq = sim_of_irq(c->dev.of_node);
	if (c->irq == -ENXIO)
		c->irq = 0;
	if (c->irq == -EPROBE_DEFER)
		return -EPROBE_DEFER;
	for (int i = 0; i < sim_ni2c; i++) {
		struct i2c_driver *d = sim_i2c_drivers[i];

		if (!sim_of_match(d->driver.of_match_table, c->dev.of_node->compatible))
			continue;
		if (only && strcmp(only, d->driver.name))
			continue;
		c->dev.driver = &d->driver;
		sim_log("  sonde i2c 0x%02x par « %s »\n", c->addr, d->driver.name);
		ret = d->probe(c);
		sim_log("  -> %d\n", ret);
		if (ret != -ENODEV)
			return ret;
	}
	return ret;
}

int platform_get_irq(struct platform_device *p, unsigned int n)
{
	int irq = -ENXIO;

	(void)n;
	if (p->dev.of_node)
		irq = sim_of_irq(p->dev.of_node);
	if (irq < 0)
		sim_log("  err_probe(%d): IRQ index 0 not found\n", irq);
	return irq;
}

static int sim_platform_probe(struct platform_device *p)
{
	for (int i = 0; i < sim_npdrv; i++) {
		struct platform_driver *d = sim_pdrivers[i];
		const struct platform_device_id *id = NULL;
		bool ok = false;

		if (p->dev.of_node)
			ok = sim_of_match(d->driver.of_match_table, p->dev.of_node->compatible);
		if (!ok && d->id_table)
			for (id = d->id_table; id->name[0]; id++)
				if (!strcmp(id->name, p->name)) {
					ok = true;
					break;
				}
		if (!ok && !strcmp(d->driver.name, p->name))
			ok = true;
		if (!ok)
			continue;
		if (id && !id->name[0])
			id = NULL;
		p->id_entry = id;
		p->dev.driver = &d->driver;
		sim_log("  sonde plate-forme « %s » par « %s »\n", p->name, d->driver.name);
		int ret = d->probe(p);

		sim_log("  -> %d\n", ret);
		return ret;
	}
	sim_log("  plate-forme « %s » : aucun pilote\n", p->name);
	return -ENODEV;
}

int devm_mfd_add_devices(struct device *dev, int id, const struct mfd_cell *cells, int n,
			 void *mem, int irq_base, struct irq_domain *dom)
{
	(void)id; (void)mem; (void)irq_base; (void)dom;
	for (int i = 0; i < n; i++) {
		struct platform_device *p = calloc(1, sizeof(*p));
		bool disabled = false;

		p->name = cells[i].name;
		p->dev.name = cells[i].name;
		p->dev.parent = dev;
		if (dev->of_node && cells[i].of_compatible)
			for (int j = 0; j < dev->of_node->nchildren; j++) {
				struct device_node *np = dev->of_node->children[j];

				if (np->compatible && !strcmp(np->compatible, cells[i].of_compatible)) {
					if (sim_find_prop(np, "disabled"))
						disabled = true;
					else
						p->dev.of_node = np;
				}
			}
		if (disabled) {
			sim_log("  cellule « %s » : nœud désactivé, non créée\n", p->name);
			continue;
		}
		sim_platform_probe(p);
	}
	return 0;
}

/* simple-mfd-i2c (drivers/mfd/simple-mfd-i2c.c l.126 et l.91-98) : regmap
 * 8/8 sans accès, puis les cellules max77705-battery et max77705-hwmon */
int sim_simple_mfd_probe(struct i2c_client *c)
{
	static const struct mfd_cell cells[] = {
		{ .name = "max77705-battery" },
		{ .name = "max77705-hwmon" },
	};

	sim_log("  sonde i2c 0x%02x par « simple-mfd-i2c »\n", c->addr);
	return devm_mfd_add_devices(&c->dev, PLATFORM_DEVID_AUTO, cells, 2, NULL, 0, NULL);
}

/* remise à zéro du faux noyau entre deux scénarios (les pilotes restent inscrits) */
void sim_kernel_reset(void)
{
	sim_npsys = 0;
	sim_nchips = 0;
	sim_nhandlers = 0;
	sim_nactions = 0;
	sim_nline_evts = 0;
	sim_line_handler_runs = 0;
	sim_line_handler_writes = 0;
}

/* ---------- alimentation ---------- */
struct power_supply *sim_psys[8];
int sim_npsys;

void power_supply_changed(struct power_supply *p) { (void)p; }

int power_supply_get_battery_info(struct power_supply *psy, struct power_supply_battery_info **info)
{
	struct device_node *np = psy->dev.of_node;
	const struct sim_prop *p = sim_find_prop(np, "monitored-battery");
	struct power_supply_battery_info *bi;
	u32 v;

	if (!p && psy->dev.parent)
		p = sim_find_prop(psy->dev.parent->of_node, "monitored-battery");
	if (!p || !p->ref)
		return -ENOENT;
	bi = calloc(1, sizeof(*bi));
	bi->voltage_max_design_uv = -EINVAL;
	bi->voltage_min_design_uv = -EINVAL;
	bi->charge_full_design_uah = -EINVAL;
	bi->charge_term_current_ua = -EINVAL;
	bi->constant_charge_current_max_ua = -EINVAL;
	bi->constant_charge_voltage_max_uv = -EINVAL;
	if (!of_property_read_u32(p->ref, "voltage-max-design-microvolt", &v))
		bi->voltage_max_design_uv = v;
	if (!of_property_read_u32(p->ref, "voltage-min-design-microvolt", &v))
		bi->voltage_min_design_uv = v;
	if (!of_property_read_u32(p->ref, "charge-full-design-microamp-hours", &v))
		bi->charge_full_design_uah = v;
	if (!of_property_read_u32(p->ref, "constant-charge-current-max-microamp", &v))
		bi->constant_charge_current_max_ua = v;
	*info = bi;
	return 0;
}

struct power_supply *devm_power_supply_register(struct device *d, const struct power_supply_desc *desc,
						const struct power_supply_config *cfg)
{
	struct power_supply *psy = calloc(1, sizeof(*psy));
	int rc;

	psy->desc = desc;
	psy->drv_data = cfg ? cfg->drv_data : NULL;
	psy->supplied_to = cfg ? cfg->supplied_to : NULL;
	psy->num_supplicants = cfg ? cfg->num_supplicants : 0;
	psy->dev.parent = d;
	psy->dev.of_node = cfg ? cfg->fwnode : NULL;
	psy->dev.name = desc->name;
	if (desc->type == POWER_SUPPLY_TYPE_BATTERY) {
		rc = power_supply_get_battery_info(psy, &psy->battery_info);
		if (rc && rc != -ENODEV && rc != -ENOENT)
			return ERR_PTR(rc);
	}
	if (desc->init) {
		rc = desc->init(psy);
		if (rc)
			return ERR_PTR(rc);
	}
	sim_log("  alimentation « %s » inscrite\n", desc->name);
	sim_psys[sim_npsys++ & 7] = psy;
	return psy;
}

/* ---------- entrée, PWM, régulateur, voyants ---------- */
struct input_dev *sim_last_input;

struct input_dev *devm_input_allocate_device(struct device *d)
{
	(void)d;
	return calloc(1, sizeof(struct input_dev));
}

int input_ff_create_memless(struct input_dev *i, void *data, int (*play)(struct input_dev *, void *, struct ff_effect *))
{
	(void)data;
	i->play = play;
	return 0;
}

int input_register_device(struct input_dev *i) { sim_last_input = i; return 0; }

int sim_npwm, sim_pwm_canal = -1;
struct pwm_state sim_pwm[32];

/*
 * « pwms » : une cellule (la période, arbre écrit à la main par sc_marche3),
 * ou quatre comme dans le DTB compilé (phandle, canal, période, drapeaux :
 * of_pwm_xlate_with_flags de drivers/pwm/core.c de 7.3.7, #pwm-cells = 3).
 */
struct pwm_device *devm_pwm_get(struct device *d, const char *con)
{
	const struct sim_prop *pp;
	struct pwm_device *p;

	(void)con;
	pp = d->of_node ? sim_find_prop(d->of_node, "pwms") : NULL;
	if (!pp)
		return ERR_PTR(-ENODEV);	/* of_pwm_get sans « pwms » */
	if (pp->n != 1 && pp->n != 4)
		return ERR_PTR(-EINVAL);
	p = calloc(1, sizeof(*p));
	p->args.period = pp->n == 1 ? pp->v[0] : pp->v[2];
	p->args.polarity = pp->n == 4 && (pp->v[3] & 1);	/* PWM_POLARITY_INVERTED */
	p->hwpwm = pp->n == 4 ? pp->v[1] : 1;
	sim_pwm_canal = (int)p->hwpwm;
	return p;
}

/* include/linux/pwm.h l.194-209 : l'état courant, puis période et polarité
 * de référence, rapport 0 */
void pwm_init_state(const struct pwm_device *p, struct pwm_state *s)
{
	*s = p->state;
	s->period = p->args.period;
	s->polarity = p->args.polarity;
	s->duty_cycle = 0;
}

/* drivers/pwm/core.c l.621-731 : un état égal au courant n'est pas appliqué */
int pwm_apply_might_sleep(struct pwm_device *p, const struct pwm_state *s)
{
	if (s->enabled && (!s->period || s->duty_cycle > s->period))
		return -EINVAL;
	if (s->period == p->state.period && s->duty_cycle == p->state.duty_cycle &&
	    s->polarity == p->state.polarity && s->enabled == p->state.enabled)
		return 0;
	sim_log("  pwm (SoC, hors puce) : période %llu ns, rapport %llu ns, %s\n",
		(unsigned long long)s->period, (unsigned long long)s->duty_cycle,
		s->enabled ? "marche" : "arrêt");
	printf("PWM %u %llu %llu %d %d\n", p->hwpwm, (unsigned long long)s->period,
	       (unsigned long long)s->duty_cycle, s->polarity, s->enabled ? 1 : 0);
	if (sim_npwm < 32)
		sim_pwm[sim_npwm++] = *s;
	p->state = *s;
	return 0;
}

/* include/linux/pwm.h l.456-469 */
void pwm_disable(struct pwm_device *p)
{
	struct pwm_state s = p->state;

	if (!s.enabled)
		return;
	s.enabled = false;
	pwm_apply_might_sleep(p, &s);
}

struct regulator *devm_regulator_get(struct device *d, const char *id)
{
	struct regulator *r = calloc(1, sizeof(*r));
	char name[48];

	snprintf(name, sizeof(name), "%s-supply", id);
	if (!d->of_node || !sim_find_prop(d->of_node, name)) {
		sim_log("  régulateur « %s » absent : régulateur factice (dummy)\n", id);
		r->name = "dummy";
	} else {
		r->name = id;
	}
	return r;
}

int regulator_enable(struct regulator *r) { sim_log("  régulateur %s : marche (hors puce)\n", r->name); return 0; }
int regulator_disable(struct regulator *r) { sim_log("  régulateur %s : arrêt (hors puce)\n", r->name); return 0; }

int devm_led_classdev_register_ext(struct device *d, struct led_classdev *l, struct led_init_data *i)
{ (void)d; (void)l; (void)i; return 0; }
int devm_led_classdev_multicolor_register_ext(struct device *d, struct led_classdev_mc *l, struct led_init_data *i)
{ (void)d; (void)l; (void)i; return 0; }
int led_mc_calc_color_components(struct led_classdev_mc *m, enum led_brightness b)
{
	for (unsigned int i = 0; i < m->num_colors; i++)
		m->subled_info[i].brightness = b;
	return 0;
}
