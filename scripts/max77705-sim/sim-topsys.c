// SPDX-License-Identifier: GPL-2.0
/*
 * sim-topsys.c : banc du VRAI max77705-topsys-b1lte.c (0.6, parties A et B,
 * docs/versions/06-max77705-irq.md). Écrit pour ztOS beyond1lte,
 * 2026-12-12. Notre code.
 *
 * Fausse MAX77705 : INTSRC 0x22 (calculé), INTSRC_MASK 0x23 (bits 0-3,
 * tout masqué au départ, comme regmap-irq à l'ajout du domaine,
 * regmap-irq.c l.839-856 de 7.3.7), SYSTEM_INT 0x24 (s'efface à la
 * lecture), SYSTEM_INT_MASK 0x26 (0xdf, relevé). La source TOP est
 * pendante si 0x24 & ~0x26 ; la ligne gpa1-6 est basse si une source
 * démasquée dans 0x23 est pendante. Modèle du fil de regmap-irq : tant que
 * la ligne est basse, chaque source démasquée et pendante va à son
 * gestionnaire (regmap-irq.c l.511-540) ; 10 tours sans relâcher = tempête.
 */
#include "kfake-topsys.h"
#include <stdarg.h>

extern char **sim_param_mode;

/* la puce */
static unsigned int r23, r24, r26, chg_pend, usbc_pend;
static int lect24, ecr26, ecr_autres;
static char suite[512];	/* l'ordre des évènements : W26=xx, REQ1, ... */
/* le noyau */
static int online, psy_present, wake, wake_ms, uevents, notifs, irq_res;
static char dernier_uevent[64];
/* 0.6, lot L5 : le chargeur du noyau (faux), appelé par symbol_get */
static int appels_chargeur;
static void faux_chargeur(void) { appels_chargeur++; }
void (*sim_chargeur_sysovlo)(void);
static irq_handler_t gest[4];
static void *gest_data[4];
static struct notifier_block *notif;
static struct work_struct *travail;
static struct { void (*fn)(void *); void *data; } actions[32];
static int nactions, simule, verbeux;
static char regmap_bidon;

static void note(const char *s)
{
	if (strlen(suite) + strlen(s) + 2 < sizeof(suite)) {
		strcat(suite, s);
		strcat(suite, " ");
	}
}

void sim_msg(const char *niveau, const char *fmt, ...)
{
	char b[256];
	va_list a;

	va_start(a, fmt);
	vsnprintf(b, sizeof(b), fmt, a);
	va_end(a);
	if (!strncmp(b, "SIMULE", 6))
		simule++;
	if (verbeux)
		printf("    [%s] %s", niveau, b);
}

bool of_device_is_compatible(const struct device_node *np, const char *c)
{
	return np && np->compatible && !strcmp(np->compatible, c);
}

void *devm_kzalloc(struct device *d, size_t n, int gfp) { (void)d; (void)gfp; return calloc(1, n); }

int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data)
{
	(void)d;
	actions[nactions].fn = fn;
	actions[nactions++].data = data;
	return 0;
}

static void devm_tout_rendre(void)
{
	while (nactions > 0) {
		nactions--;
		actions[nactions].fn(actions[nactions].data);
	}
}

int devm_mutex_init(struct device *d, struct mutex *m) { (void)d; m->verrou = 0; return 0; }
void mutex_lock(struct mutex *m) { if (m->verrou++) { printf("ECHEC : verrou pris deux fois\n"); exit(1); } }
void mutex_unlock(struct mutex *m) { m->verrou--; }

struct regmap *dev_get_regmap(struct device *d, const char *name)
{
	(void)name;
	return d ? (struct regmap *)&regmap_bidon : NULL;
}

static unsigned int intsrc(void)
{
	return (chg_pend ? 1 : 0) | ((r24 & ~r26 & 0xff) ? 2 : 0) | (usbc_pend ? 8 : 0);
}

int regmap_read(struct regmap *m, unsigned int reg, unsigned int *val)
{
	(void)m;
	switch (reg) {
	case 0x22: *val = intsrc(); return 0;
	case 0x23: *val = r23; return 0;
	case 0x24: *val = r24; r24 = 0; lect24++; return 0;
	case 0x26: *val = r26; return 0;
	}
	printf("ECHEC : lecture de 0x66:0x%02x hors du topsys\n", reg);
	exit(1);
}

int regmap_write(struct regmap *m, unsigned int reg, unsigned int val)
{
	char s[16];

	(void)m;
	if (reg != 0x26) {
		ecr_autres++;
		return 0;
	}
	r26 = val & 0xff;
	ecr26++;
	snprintf(s, sizeof(s), "W26=%02x", r26);
	note(s);
	return 0;
}

/* regmap-irq : demander une source la démasque dans 0x23, la rendre la remasque */
static void rendre_irq(void *data)
{
	int i = (int)(long)data;

	gest[i] = NULL;
	r23 |= 1u << i;
	note("FREE");
}

static void sim_demande(int i, irq_handler_t h, void *data)
{
	char s[8];

	gest[i] = h;
	gest_data[i] = data;
	r23 &= ~(1u << i);
	snprintf(s, sizeof(s), "REQ%d", i);
	note(s);
}

int platform_get_irq(struct platform_device *p, unsigned int n) { (void)p; (void)n; return irq_res; }

int devm_request_threaded_irq(struct device *d, int irq, irq_handler_t h, irq_handler_t t,
			      unsigned long flags, const char *name, void *data)
{
	(void)h; (void)name;
	if (irq < 0 || irq > 3 || gest[irq] || !(flags & IRQF_ONESHOT) || !t)
		return -EBUSY;
	sim_demande(irq, t, data);
	return devm_add_action_or_reset(d, rendre_irq, (void *)(long)irq);
}

int enable_irq_wake(int irq) { (void)irq; wake++; return 0; }
int disable_irq_wake(int irq) { (void)irq; wake--; return 0; }
int devm_device_init_wakeup(struct device *d) { (void)d; return 0; }
void pm_wakeup_event(struct device *d, unsigned int ms) { (void)d; wake_ms = ms; }

static void annule_travail(void *data) { ((struct work_struct *)data)->annule = true; travail = NULL; }

int devm_work_autocancel(struct device *d, struct work_struct *w, work_func_t fn)
{
	w->fn = fn;
	w->en_attente = 0;
	w->annule = false;
	travail = w;
	return devm_add_action_or_reset(d, annule_travail, w);
}

bool schedule_work(struct work_struct *w) { if (w->en_attente) return false; w->en_attente = 1; return true; }

static void sim_travaux(void)
{
	while (travail && travail->en_attente) {
		travail->en_attente = 0;
		travail->fn(travail);
	}
}

static const struct power_supply_desc desc_chg = { .name = "max77705-charger" };
static struct power_supply psy_chg = { .desc = &desc_chg };

struct power_supply *power_supply_get_by_name(const char *name)
{
	return psy_present && !strcmp(name, "max77705-charger") ? &psy_chg : NULL;
}
void power_supply_put(struct power_supply *p) { (void)p; }
int power_supply_get_property(struct power_supply *p, enum power_supply_property pp,
			      union power_supply_propval *v)
{
	(void)p; (void)pp;
	v->intval = online;
	return 0;
}
int power_supply_reg_notifier(struct notifier_block *nb) { notif = nb; return 0; }
void power_supply_unreg_notifier(struct notifier_block *nb) { if (notif == nb) notif = NULL; }

int kobject_uevent_env(struct kobject *k, int action, char *envp[])
{
	(void)k;
	if (action == KOBJ_CHANGE && envp[0]) {
		uevents++;
		snprintf(dernier_uevent, sizeof(dernier_uevent), "%s", envp[0]);
	}
	return 0;
}
void sysfs_notify(struct kobject *k, const char *dir, const char *attr) { (void)k; (void)dir; if (!strcmp(attr, "sysovlo")) notifs++; }

int sysfs_emit(char *buf, const char *fmt, ...)
{
	va_list a;
	int n;

	va_start(a, fmt);
	n = vsnprintf(buf, 64, fmt, a);
	va_end(a);
	return n;
}

/* le banc */
static struct device_node np_coeur = { "maxim,max77705" }, np_autre = { "maxim,max77843" };
static struct device_node np_ts = { "ztos,max77705-topsys-b1lte" };
static struct device coeur;
static struct platform_device pdev;
static int echecs;

#define VERIF(c, ...) do { if (!(c)) { echecs++; printf("  ECHEC l.%d : ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

static const char *attr(const char *nom)
{
	static char b[64];
	const struct attribute_group *g = sim_pilote->driver.dev_groups[0];
	int i;

	for (i = 0; g->attrs[i]; i++) {
		struct device_attribute *da = container_of(g->attrs[i], struct device_attribute, attr);

		if (!strcmp(g->attrs[i]->name, nom)) {
			da->show(&pdev.dev, da, b);
			b[strcspn(b, "\n")] = 0;
			return b;
		}
	}
	return "?";
}

static void cable(int v)
{
	online = v;
	if (notif)
		notif->notifier_call(notif, PSY_EVENT_PROP_CHANGED, &psy_chg);
	sim_travaux();
}

/* le fil de regmap-irq : rend le nombre de tours, -1 si tempête */
static int ligne(void)
{
	int tour, i;

	for (tour = 0; tour < 10; tour++) {
		unsigned int st = intsrc() & ~r23 & 0xf;

		if (!st)
			return tour;
		for (i = 0; i < 4; i++)
			if (st & (1u << i) && gest[i])
				gest[i](i, gest_data[i]);
	}
	return -1;
}

static irqreturn_t prise_bonne(int irq, void *d) { (void)irq; (void)d; usbc_pend = 0; return IRQ_HANDLED; }
static irqreturn_t prise_muette(int irq, void *d) { (void)irq; (void)d; return IRQ_HANDLED; }

static int sonde(const char *m, struct device_node *parent, int psy, int en_ligne)
{
	static char mbuf[16];

	r23 = 0x0f; r24 = 0; r26 = 0xdf; chg_pend = usbc_pend = 0;
	lect24 = ecr26 = ecr_autres = 0; suite[0] = 0;
	wake = wake_ms = uevents = notifs = 0; dernier_uevent[0] = 0;
	memset(gest, 0, sizeof(gest)); notif = NULL; travail = NULL; nactions = 0; simule = 0;
	irq_res = 1; psy_present = psy; online = en_ligne;
	coeur.of_node = parent;
	memset(&pdev, 0, sizeof(pdev));
	pdev.dev.parent = &coeur;
	pdev.dev.of_node = &np_ts;
	snprintf(mbuf, sizeof(mbuf), "%s", m);
	*sim_param_mode = mbuf;
	int r = sim_pilote->probe(&pdev);

	if (r)
		devm_tout_rendre();
	else
		sim_travaux();
	return r;
}

int main(int argc, char **argv)
{
	int r, t;

	verbeux = argc > 1 && !strcmp(argv[1], "-v");

	printf("S1 dry, cable branche puis retire : rien ecrit, 0x24 jamais lu, TOP masque\n");
	r = sonde("dry", &np_coeur, 1, 1);
	VERIF(!r, "sonde %d", r);
	VERIF(r23 == 0x0f && !gest[1], "0x23 = 0x%02x", r23);
	VERIF(!strcmp(attr("masque"), "0xff") && simule >= 2, "masque %s simule %d", attr("masque"), simule);
	cable(0);
	VERIF(!strcmp(attr("arme"), "1") && !strcmp(attr("masque"), "0xdf"), "arme %s masque %s", attr("arme"), attr("masque"));
	r24 = 0x20;
	VERIF(ligne() == 0, "la ligne bouge en dry");
	devm_tout_rendre();
	VERIF(!ecr26 && !ecr_autres && !lect24 && r26 == 0xdf && !wake, "ecritures %d/%d lectures 0x24 %d", ecr26, ecr_autres, lect24);

	printf("S2 reel, cable branche : 0x26 0xdf -> 0xff AVANT la demande de TOP, reveil, non arme\n");
	r = sonde("reel", &np_coeur, 1, 1);
	VERIF(!r, "sonde %d", r);
	VERIF(!strcmp(suite, "W26=ff REQ1 "), "ordre « %s »", suite);
	VERIF(r26 == 0xff && r23 == 0x0d && wake == 1, "0x26 0x%02x 0x23 0x%02x wake %d", r26, r23, wake);
	VERIF(!strcmp(attr("arme"), "0") && !strcmp(attr("mode"), "reel"), "arme %s", attr("arme"));

	printf("S3 cable retire : SYSOVLO arme (0xdf) ; rebranche : reste arme\n");
	cable(0);
	VERIF(r26 == 0xdf && !strcmp(attr("arme"), "1"), "0x26 0x%02x", r26);
	cable(1);
	VERIF(r26 == 0xdf && ecr26 == 2, "0x26 0x%02x ecritures %d", r26, ecr26);

	printf("S4 SYSOVLO (avec SYSUVLO) : lu une fois, reveil 5 s, publie, remasque, ligne relachee\n");
	r24 = 0x30;
	sim_chargeur_sysovlo = faux_chargeur;
	appels_chargeur = 0;
	t = ligne();
	VERIF(t == 1 && lect24 == 1 && r24 == 0, "tours %d lectures %d", t, lect24);
	VERIF(wake_ms == 5000 && uevents == 1 && notifs == 1 && !strcmp(dernier_uevent, "MAX77705_TOPSYS=SYSOVLO"),
	      "reveil %d uevent %d « %s »", wake_ms, uevents, dernier_uevent);
	VERIF(r26 == 0xff && !strcmp(attr("arme"), "0") && !strcmp(attr("sysovlo"), "1") && !strcmp(attr("sysint"), "0x30"),
	      "0x26 0x%02x sysovlo %s sysint %s", r26, attr("sysovlo"), attr("sysint"));
	VERIF(!ecr_autres, "ecriture hors 0x26 (chargeur ?)");
	VERIF(appels_chargeur == 1, "chargeur du noyau appele %d fois (attendu 1, lot L5)", appels_chargeur);
	sim_chargeur_sysovlo = NULL;

	printf("S5 autres bits seuls (SYSUVLO, TSHDN, TM, BSTEN) : masques, rien livre, rien publie\n");
	r24 = 0xd8;
	VERIF(ligne() == 0 && uevents == 1, "livre");
	r24 = 0;

	printf("S6 contrat : prise (index 3) qui lit ses registres : pas de tempete ; muette : tempete\n");
	sim_demande(3, prise_bonne, NULL);
	usbc_pend = 1;
	VERIF(ligne() == 1, "prise bonne");
	gest[3] = prise_muette;
	usbc_pend = 1;
	VERIF(ligne() == -1, "pas de tempete detectee");
	usbc_pend = 0;
	rendre_irq((void *)3L);

	printf("S7 retrait : 0x26 remis a 0xdf, TOP remasque, reveil rendu, notifieur retire\n");
	devm_tout_rendre();
	VERIF(r26 == 0xdf && r23 == 0x0f && !wake && !notif, "0x26 0x%02x 0x23 0x%02x wake %d", r26, r23, wake);

	printf("S8 reel sans cable : 0xff puis 0xdf, arme\n");
	r = sonde("reel", &np_coeur, 1, 0);
	VERIF(!r && !strcmp(suite, "W26=ff REQ1 W26=df ") && !strcmp(attr("arme"), "1"), "ordre « %s »", suite);
	devm_tout_rendre();

	printf("S9 chargeur absent : rien n'est arme\n");
	r = sonde("reel", &np_coeur, 0, 0);
	VERIF(!r && r26 == 0xff && !strcmp(attr("arme"), "0"), "0x26 0x%02x", r26);
	devm_tout_rendre();
	VERIF(r26 == 0xdf, "retrait");

	printf("S10 mode invalide, parent etranger : refus, rien ecrit\n");
	r = sonde("vrai", &np_coeur, 1, 1);
	VERIF(r == -EINVAL && !ecr26 && r23 == 0x0f, "mode invalide %d", r);
	r = sonde("reel", &np_autre, 1, 1);
	VERIF(r == -ENODEV && !ecr26 && r23 == 0x0f, "parent %d", r);

	if (echecs) {
		printf("ECHEC : %d verification(s)\n", echecs);
		return 1;
	}
	printf("OK : 10 scenarios\n");
	return 0;
}
