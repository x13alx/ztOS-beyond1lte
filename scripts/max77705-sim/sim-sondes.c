// SPDX-License-Identifier: GPL-2.0
/*
 * sim-sondes.c : banc du lot L3 de la 0.6 (docs/versions/06-sondes.md). Fait
 * tourner le VRAI kernel/beyond1lte/chargeur/zsondes-b1lte.c contre un faux
 * ADC, une fausse horloge et un faux cœur thermique. Écrit pour ztOS
 * beyond1lte, 2026-12-14. Notre code.
 *
 * Le faux ADC suit ce que le pilote de Samsung dit de la variante v3
 * (a412cfaf8, drivers/iio/adc/exynos_adc.c l.70-80, 129, 138, 478-490,
 * 546-561) : CON2 bits 3:0 = canal, CON1 bit 0 = départ, DAT = drapeau
 * (bit 31) et valeur (bits 11:0), INT_ST acquitté par l'écriture de 1.
 * Ce que le pilote de Samsung ne dit pas, c'est ce qui EFFACE le drapeau :
 * le banc joue les quatre modèles possibles (au départ, à l'acquittement,
 * à la lecture de DAT, jamais), et le module doit rendre la bonne sonde
 * dans les quatre.
 *
 * Usage : sim-sondes            les scénarios, « OK|KO … » puis le bilan
 *         sim-sondes table      « sonde brut dixièmes » pour tout brut 0..4095
 */
#include "kfake-sondes.h"
#include <stdarg.h>

#define R_CON1		0x00
#define R_CON2		0x04
#define R_DAT		0x08
#define R_INT_EN	0x10
#define R_INT_ST	0x14
#define DRAPEAU		0x80000000u

enum modele { EFFACE_DEPART, EFFACE_ACQUIT, COLLANT, EFFACE_LECTURE };
static const char * const nom_modele[] = { "effacé au départ", "effacé à l'acquittement", "jamais effacé",
	"effacé par la lecture de DAT" };

/* ---------- faux ADC ---------- */
static u8 plage[0x100];			/* l'adresse seule sert */
static u32 reg[0x100 / 4];
static enum modele modele;
static unsigned long sim_us;		/* fausse horloge */
static unsigned long latence_us;	/* durée d'une conversion */
static bool jamais;			/* la conversion n'aboutit pas */
static long fin_us = -1;		/* fin de la conversion en cours */
static unsigned int canal_en_cours;
static int brut_fixe[16];		/* valeur du canal */
static int suite[16][8], nsuite[16], isuite[16];	/* ou une suite de valeurs */

struct ecriture { unsigned int off; u32 avant, apres; };
static struct ecriture ecr[100000];
static int necr;
static unsigned long nlect_dat;

static unsigned int decalage(const void *a)
{
	long o = (const u8 *)a - plage;

	if (o < 0 || o >= (long)sizeof(plage) || (o & 3)) {
		printf("KO accès hors de la plage de l'ADC\n");
		exit(2);
	}
	return o;
}

static void avance(void)
{
	int v;
	unsigned int c = canal_en_cours;

	if (fin_us < 0 || jamais || (long)sim_us < fin_us)
		return;
	if (nsuite[c]) {
		v = suite[c][isuite[c] % nsuite[c]];
		isuite[c]++;
	} else {
		v = brut_fixe[c];
	}
	reg[R_DAT / 4] = DRAPEAU | (v & 0xfff);
	fin_us = -1;
}

u32 readl(const void __iomem *a)
{
	unsigned int o = decalage(a);

	avance();
	if (o == R_DAT) {
		u32 v = reg[o / 4];

		nlect_dat++;
		if (modele == EFFACE_LECTURE)
			reg[o / 4] &= ~DRAPEAU;
		return v;
	}
	return reg[o / 4];
}

void writel(u32 v, void __iomem *a)
{
	unsigned int o = decalage(a);

	avance();
	if (necr < (int)(sizeof(ecr) / sizeof(ecr[0])))
		ecr[necr++] = (struct ecriture){ o, reg[o / 4], v };
	switch (o) {
	case R_CON1:
		reg[o / 4] = v;
		if (v & 1) {
			canal_en_cours = reg[R_CON2 / 4] & 0xf;
			fin_us = sim_us + latence_us;
			if (modele == EFFACE_DEPART)
				reg[R_DAT / 4] &= ~DRAPEAU;
		}
		break;
	case R_INT_ST:
		if ((v & 1) && modele == EFFACE_ACQUIT)
			reg[R_DAT / 4] &= ~DRAPEAU;
		break;
	default:
		reg[o / 4] = v;
	}
}

void usleep_range(unsigned long bas, unsigned long haut)
{
	(void)haut;
	sim_us += bas;
}

bool sim_delai_passe(unsigned long *depuis, unsigned long pas_us, unsigned long delai_us)
{
	if (*depuis >= delai_us)
		return true;
	*depuis += pas_us;
	sim_us += pas_us;
	return false;
}

/* ---------- faux noyau ---------- */
struct platform_driver *sim_pilote;
extern char **sim_param_mode;

static int nsimule, nmsg_err, nmsg_warn;
static bool bavard;

void sim_msg(const char *niveau, const char *fmt, ...)
{
	char b[512];
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(b, sizeof(b), fmt, ap);
	va_end(ap);
	if (strstr(b, "SIMULE"))
		nsimule++;
	if (!strcmp(niveau, "err"))
		nmsg_err++;
	if (!strcmp(niveau, "warn"))
		nmsg_warn++;
	if (bavard)
		printf("  [%s] %s", niveau, b);
}

void *devm_kzalloc(struct device *d, size_t n, int f)
{
	(void)d; (void)f;
	return calloc(1, n);
}

void __iomem *devm_ioremap(struct device *d, unsigned long start, unsigned long taille)
{
	(void)d; (void)start; (void)taille;
	return plage;
}

struct resource *platform_get_resource(struct platform_device *p, unsigned int type, unsigned int n)
{
	(void)type;
	return (p->sans_reg || n) ? NULL : &p->res;
}

static int verrou_faux;	/* prise deux fois, ou rendue sans être prise */
int devm_mutex_init(struct device *d, struct mutex *m) { (void)d; m->tenu = 0; return 0; }
void mutex_lock(struct mutex *m) { if (m->tenu) verrou_faux++; m->tenu = 1; }
void mutex_unlock(struct mutex *m) { if (!m->tenu) verrou_faux++; m->tenu = 0; }

struct clk *devm_clk_get_optional_enabled(struct device *d, const char *id)
{
	(void)d; (void)id;
	return NULL;	/* pas d'horloge dans notre nœud */
}

struct thermal_zone_device { void *priv; const struct thermal_zone_device_ops *ops; bool la; };
static struct thermal_zone_device zones[3];
static int zone_refusee = -1;

void *thermal_zone_device_priv(struct thermal_zone_device *tz) { return tz->priv; }

struct thermal_zone_device *devm_thermal_of_zone_register(struct device *d, int id, void *data,
							   const struct thermal_zone_device_ops *ops)
{
	(void)d;
	if (id < 0 || id > 2 || id == zone_refusee)
		return ERR_PTR(-ENODEV);
	zones[id] = (struct thermal_zone_device){ data, ops, true };
	return &zones[id];
}

static const struct attribute_group *groupe;
int devm_device_add_group(struct device *d, const struct attribute_group *g)
{
	(void)d;
	groupe = g;
	return 0;
}

int sysfs_emit(char *buf, const char *fmt, ...)
{
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = vsnprintf(buf, 4096, fmt, ap);
	va_end(ap);
	return n;
}

int sysfs_emit_at(char *buf, int at, const char *fmt, ...)
{
	va_list ap;
	int n;

	va_start(ap, fmt);
	n = vsnprintf(buf + at, 4096 - at, fmt, ap);
	va_end(ap);
	return n;
}

/* ---------- le banc ---------- */
static struct platform_device pdev;
static int nko, nscen;
static char etat[4096];

static void verif(bool ok, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void verif(bool ok, const char *fmt, ...)
{
	va_list ap;

	printf("%s ", ok ? "OK" : "KO");
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
	if (!ok)
		nko++;
}

/* état de départ : CON1 et CON2 avec des bits hauts à garder (valeurs du banc,
 * pas un relevé : l'état laissé par S-Boot est une demande au shell 1) */
static void depart(const char *m, enum modele mo, unsigned long lat)
{
	static char tampon[16];

	memset(reg, 0, sizeof(reg));
	reg[R_CON1 / 4] = 0x00000002;
	reg[R_CON2 / 4] = 0x00000060;
	memset(zones, 0, sizeof(zones));
	memset(nsuite, 0, sizeof(nsuite));
	memset(isuite, 0, sizeof(isuite));
	memset(&pdev, 0, sizeof(pdev));
	pdev.res = (struct resource){ 0x15c40000, 0x15c400ff };
	necr = 0; nlect_dat = 0; sim_us = 0; fin_us = -1; jamais = false;
	nsimule = nmsg_err = nmsg_warn = 0; verrou_faux = 0; zone_refusee = -1; groupe = NULL;
	modele = mo; latence_us = lat;
	brut_fixe[4] = 0x724;	/* batterie : 30,0 °C, point de la table */
	brut_fixe[3] = 1899;	/* chargeur : entre 0x6fb (30,0) et 0x7db (25,0) : 27,5 */
	brut_fixe[1] = 0x644;	/* prise USB : 35,0 °C, point de la table */
	snprintf(tampon, sizeof(tampon), "%s", m);
	*sim_param_mode = tampon;
}

static int sonde(void) { return sim_pilote->probe(&pdev); }

static int temp(int i, int *t)
{
	if (!zones[i].la)
		return -ENODEV;
	return zones[i].ops->get_temp(&zones[i], t);
}

static const char *lire_etat(void)
{
	struct device_attribute *a = (struct device_attribute *)groupe->attrs[0];

	etat[0] = 0;
	a->show(&pdev.dev, a, etat);
	return etat;
}

/* toute écriture doit être l'une des trois permises (règle 11) */
static int ecritures_interdites(void)
{
	int i, n = 0;

	for (i = 0; i < necr; i++) {
		const struct ecriture *e = &ecr[i];
		bool ok = false;

		switch (e->off) {
		case R_CON2: ok = !((e->avant ^ e->apres) & ~0xfu); break;
		case R_CON1: ok = e->apres == (e->avant | 1); break;
		case R_INT_ST: ok = e->apres == 1; break;
		}
		if (!ok) {
			n++;
			printf("  écriture interdite : 0x%02x 0x%08x -> 0x%08x\n", e->off, e->avant, e->apres);
		}
	}
	return n;
}

static int ecritures_sur(unsigned int off)
{
	int i, n = 0;

	for (i = 0; i < necr; i++)
		n += ecr[i].off == off;
	return n;
}

static void sc_dry(void)
{
	int r;

	printf("--- S1 dry : aucune écriture, aucune zone\n");
	depart("dry", EFFACE_ACQUIT, 300);
	r = sonde();
	verif(r == 0, "S1.1 sonde acceptée (%d)", r);
	verif(necr == 0, "S1.2 aucune écriture à l'ADC (%d)", necr);
	verif(!zones[0].la && !zones[1].la && !zones[2].la, "S1.3 aucune zone enregistrée");
	verif(nsimule == 3, "S1.4 trois conversions journalisées SIMULE (%d)", nsimule);
	verif(strstr(lire_etat(), "mode dry") && strstr(etat, "batterie canal 4 : jamais lu"),
	      "S1.5 attribut etat : mode dry, jamais lu");
}

static void sc_mode_refuse(void)
{
	int r;

	printf("--- S2 mode inconnu refusé\n");
	depart("vrai", EFFACE_ACQUIT, 300);
	r = sonde();
	verif(r == -EINVAL && necr == 0, "S2.1 mode « vrai » : -EINVAL, aucune écriture (%d, %d)", r, necr);
	depart("reel", EFFACE_ACQUIT, 300);
	pdev.sans_reg = true;
	r = sonde();
	verif(r == -EINVAL && necr == 0, "S2.2 sans reg : -EINVAL, aucune écriture (%d, %d)", r, necr);
}

static void sc_reel(enum modele mo, unsigned long lat, const char *nom)
{
	int r, tb = 0, tc = 0, tu = 0, avant;

	printf("--- %s reel, drapeau %s, conversion de %lu us\n", nom, nom_modele[mo], lat);
	depart("reel", mo, lat);
	r = sonde();
	verif(r == 0 && zones[0].la && zones[1].la && zones[2].la, "%s.1 sonde acceptée, trois zones (%d)", nom, r);
	verif(necr == 45 && ecritures_sur(R_CON2) == 15 && ecritures_sur(R_CON1) == 15 && ecritures_sur(R_INT_ST) == 15,
	      "%s.2 à la sonde : 15 conversions, 3 écritures chacune (%d)", nom, necr);
	avant = necr;
	r = temp(0, &tb) | temp(1, &tc) | temp(2, &tu);
	verif(r == 0 && tb == 30000 && tc == 27500 && tu == 35000,
	      "%s.3 batterie 30,0, chargeur 27,5, prise 35,0 (%d %d %d)", nom, tb, tc, tu);
	verif(necr - avant == 45, "%s.4 une lecture = 5 conversions par sonde (%d écritures)", nom, necr - avant);
	verif(ecritures_interdites() == 0, "%s.5 que les trois écritures permises", nom);
	verif(reg[R_INT_EN / 4] == 0 && (reg[R_CON2 / 4] & ~0xfu) == 0x60 && (reg[R_CON1 / 4] & ~1u) == 0x2,
	      "%s.6 INT_EN intact, hauts de CON1 et CON2 gardés", nom);
	verif(verrou_faux == 0 && nmsg_err == 0 && nmsg_warn == 0, "%s.7 verrou juste, ni erreur ni alerte", nom);
	lire_etat();
	if (mo == COLLANT)
		verif(strstr(etat, "perimes 29") != NULL, "%s.8 drapeau périmé compté 29 fois sur 30", nom);
	else
		verif(strstr(etat, "perimes 0") != NULL, "%s.8 aucun drapeau périmé", nom);
	verif(strstr(etat, "batterie canal 4 : brut 1828, 300") && strstr(etat, "chargeur canal 3 : brut 1899, 275") &&
	      strstr(etat, "usb canal 1 : brut 1604, 350") && strstr(etat, "echecs 0"), "%s.9 attribut etat juste", nom);
}

static void sc_moyenne(void)
{
	int t = 0, r;

	printf("--- S6 cinq mesures, la plus haute et la plus basse écartées\n");
	depart("reel", EFFACE_ACQUIT, 300);
	r = sonde();
	suite[4][0] = 1828; suite[4][1] = 1828; suite[4][2] = 4095; suite[4][3] = 0; suite[4][4] = 1831;
	nsuite[4] = 5;
	r |= temp(0, &t);
	verif(r == 0 && strstr(lire_etat(), "batterie canal 4 : brut 1829, 300") && t == 30000,
	      "S6.1 deux mesures folles (4095 et 0) écartées : brut 1829, 30,0 (%d)", t);
}

static void sc_bouts(void)
{
	int t = 0, r;

	printf("--- S7 bouts de table et point critique\n");
	depart("reel", EFFACE_ACQUIT, 300);
	r = sonde();
	brut_fixe[4] = 0;
	r |= temp(0, &t);
	verif(r == 0 && t == 90000, "S7.1 batterie en court-circuit (brut 0) : 90,0, au-dessus du point critique (%d)", t);
	brut_fixe[4] = 4095;
	r |= temp(0, &t);
	verif(r == 0 && t == -20000, "S7.2 batterie absente (brut 4095) : -20,0 (%d)", t);
	brut_fixe[4] = 0x314;
	r |= temp(0, &t);
	verif(r == 0 && t == 60000, "S7.3 brut 0x314 : 60,0, le point critique (%d)", t);
	brut_fixe[4] = 0x315;
	r |= temp(0, &t);
	verif(r == 0 && t == 60000, "S7.4 brut 0x315 : encore 60,0 par troncature (%d)", t);
	brut_fixe[4] = 0x392;
	r |= temp(0, &t);
	verif(r == 0 && t == 55000, "S7.5 brut 0x392 : 55,0, sous le point critique (%d)", t);
	brut_fixe[1] = 0x29b;
	r |= temp(2, &t);
	verif(r == 0 && t == 65000, "S7.6 prise USB brut 0x29b : 65,0 (%d)", t);
}

static void sc_panne(void)
{
	int t = 12345, r, avant;

	printf("--- S8 conversion qui n'aboutit pas\n");
	depart("reel", EFFACE_ACQUIT, 300);
	jamais = true;
	r = sonde();
	verif(r == -ENODEV && !zones[0].la && !zones[1].la && !zones[2].la,
	      "S8.1 dès la sonde : aucune zone, -ENODEV (%d)", r);
	verif(necr == 9 && ecritures_sur(R_INT_ST) == 3 && ecritures_interdites() == 0,
	      "S8.2 une conversion par sonde, acquittée quand même (%d écritures)", necr);
	verif(sim_us >= 300000, "S8.3 100 ms attendues par conversion (%lu us)", sim_us);

	depart("reel", EFFACE_ACQUIT, 300);
	r = sonde();
	jamais = true;
	avant = necr;
	r |= temp(0, &t) == -EIO ? 0 : 1;
	verif(r == 0 && t == 12345, "S8.4 après la sonde : -EIO, pas de température inventée");
	verif(necr - avant == 3 && strstr(lire_etat(), "echecs 1") && verrou_faux == 0,
	      "S8.5 échec compté, verrou rendu, lecture arrêtée à la première conversion");
	jamais = false;
	r = temp(0, &t);
	verif(r == 0 && t == 30000, "S8.6 la lecture suivante reprend : 30,0 (%d)", t);
}

static void sc_zone_refusee(void)
{
	int r, t = 0;

	printf("--- S9 une zone refusée par le cœur thermique\n");
	depart("reel", EFFACE_ACQUIT, 300);
	zone_refusee = 1;
	r = sonde();
	verif(r == 0 && zones[0].la && !zones[1].la && zones[2].la, "S9.1 les deux autres zones restent (%d)", r);
	verif(temp(0, &t) == 0 && t == 30000, "S9.2 la batterie est lue (%d)", t);
}

/* lire un attribut par son nom : le retour de show, le texte dans etat[] */
static long attribut(const char *nom)
{
	struct attribute **a;

	for (a = groupe->attrs; *a; a++)
		if (!strcmp((*a)->name, nom)) {
			struct device_attribute *d = (struct device_attribute *)*a;

			etat[0] = 0;
			return d->show(&pdev.dev, d, etat);
		}
	return -ENOENT;
}

static void sc_bruts(void)
{
	long r;
	int avant;

	printf("--- S10 attributs brut4, brut3, brut1 (zchg et zbatt)\n");
	depart("dry", EFFACE_ACQUIT, 300);
	sonde();
	r = attribut("brut4");
	verif(r == -ENODATA && necr == 0, "S10.1 dry : -ENODATA, aucune écriture (%ld, %d)", r, necr);
	depart("reel", EFFACE_ACQUIT, 300);
	sonde();
	avant = necr;
	r = attribut("brut4");
	verif(r == 5 && !strcmp(etat, "1828\n"), "S10.2 reel, brut4 : 1828 (%ld)", r);
	r = attribut("brut3");
	verif(r == 5 && !strcmp(etat, "1899\n"), "S10.3 reel, brut3 : 1899 (%ld)", r);
	r = attribut("brut1");
	verif(r == 5 && !strcmp(etat, "1604\n"), "S10.4 reel, brut1 : 1604 (%ld)", r);
	verif(necr - avant == 45 && ecritures_interdites() == 0 && verrou_faux == 0,
	      "S10.5 cinq conversions par lecture, que les écritures permises");
	jamais = true;
	r = attribut("brut4");
	verif(r == -EIO, "S10.6 conversion en panne : -EIO, pas de valeur (%ld)", r);
	verif(attribut("brut2") == -ENOENT && attribut("brut0") == -ENOENT, "S10.7 pas d'attribut pour un autre canal");
}

static int table(void)
{
	static const char * const nom[] = { "batterie", "chargeur", "usb" };
	static const int canal[] = { 4, 3, 1 };
	int i, b, t;

	depart("reel", EFFACE_ACQUIT, 300);
	if (sonde())
		return 1;
	for (i = 0; i < 3; i++)
		for (b = 0; b < 4096; b++) {
			brut_fixe[canal[i]] = b;
			if (temp(i, &t) || t % 100)
				return 1;
			printf("%s %d %d\n", nom[i], b, t / 100);
		}
	return 0;
}

int main(int argc, char **argv)
{
	if (!sim_pilote) {
		printf("KO pilote non enregistré\n");
		return 1;
	}
	if (argc > 1 && !strcmp(argv[1], "table"))
		return table();
	bavard = argc > 1 && !strcmp(argv[1], "-v");

	sc_dry(); nscen++;
	sc_mode_refuse(); nscen++;
	sc_reel(EFFACE_ACQUIT, 300, "S3"); nscen++;
	sc_reel(EFFACE_DEPART, 300, "S4"); nscen++;
	sc_reel(COLLANT, 5000, "S5"); nscen++;
	sc_reel(EFFACE_LECTURE, 300, "S11"); nscen++;
	sc_moyenne(); nscen++;
	sc_bouts(); nscen++;
	sc_panne(); nscen++;
	sc_zone_refusee(); nscen++;
	sc_bruts(); nscen++;

	if (nko) {
		printf("KO : %d vérification(s) en échec\n", nko);
		return 1;
	}
	printf("OK : %d scenarios\n", nscen);
	return 0;
}
