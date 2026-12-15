// SPDX-License-Identifier: GPL-2.0
/*
 * zsondes-b1lte : les trois sondes de température (batterie, chargeur,
 * prise USB) du Galaxy S10 (beyond1lte), lues par le noyau sur l'ADC du SoC
 * (0x15c40000). Lot L3 de la 0.6 (docs/versions/06-sondes.md ; étude
 * docs/etudes/etude-06-socle-securite-charge-veille-memoire.md, ligne 1.3).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Pourquoi : la zone « batterie-thermal » du noyau lit le registre TEMP de la
 * jauge, figé à 27,8 °C sur ce téléphone ; son arrêt à 60 °C ne peut pas se
 * déclencher. Les vraies sondes sont des thermistances sur l'ADC du SoC,
 * lues jusqu'ici par devmem dans zchg et zbatt. Ce module les donne au cœur
 * thermique : une zone par sonde, et le point critique à 60 °C sur la vraie
 * température de la batterie (exynos9820-beyond1lte-sondes.dtsi).
 *
 * Notre code. Modèles lus en entier avant de l'écrire, aucun repris :
 *  - Samsung (LineageOS android_kernel_samsung_exynos9820 a412cfaf8),
 *    drivers/iio/adc/exynos_adc.c, 1 176 lignes, « ea.c:N » ci-dessous.
 *    La variante du 9820 est « samsung,exynos-adc-v3 » (ea.c:626-627 ;
 *    releves/06-live.dts l.12610). Ses registres (ea.c:70-80) :
 *      CON1 0x00, CON2 0x04, DAT 0x08 (drapeau bit 31, ea.c:129 ; valeur
 *      bits 11:0, ea.c:138), DAT_SUM 0x0c, INT_EN 0x10, INT_ST 0x14.
 *    Elle n'est PAS compatible avec « samsung,exynos7-adc » de Linux 7.3.7 :
 *    v3 lit la valeur en 0x08 (ea.c:552), exynos7 en 0x0c (ea.c:341, la
 *    lecture v1 que la variante exynos7 garde, ea.c:593-601).
 *  - Samsung, drivers/battery_v2/sec_adc.c, 506 lignes, « sa.c:N » : cinq
 *    conversions, la plus haute et la plus basse écartées, moyenne des
 *    autres (sa.c:173-207, adc_check_count = 5, 06-live.dts l.15776) ;
 *    table bornée à ses deux bouts (sa.c:315-321), interpolation linéaire
 *    entre deux points (sa.c:337-340).
 *  - Notre zchg (kernel/beyond1lte/zchg-b1lte.sh, lire_adc et lire_ntc),
 *    en service depuis la 0.4.5 : c'est SA séquence d'écritures que ce
 *    module refait, pas celle de Samsung (voir « Écritures »).
 *
 * Canaux (06-live.dts l.15926-15927, io-channels du nœud batterie) :
 *   batterie 4 (« adc-temp »), chargeur 3 (« adc-chg-temp »), prise USB 1
 *   (« adc-usb-temp »). Tables : l.15761-15766, recopiées plus bas.
 *
 * Écritures (règle 11). Une conversion, c'est quatre accès, ceux de zchg
 * (lire_adc), classe A de l'étude (« en service chez nous ») :
 *   1. CON2 : bits 3:0 <- canal, le reste relu et gardé ;
 *   2. CON1 : bit 0 <- 1 (départ), le reste relu et gardé ;
 *   3. DAT : lu jusqu'au drapeau (bit 31) ;
 *   4. INT_ST <- 1 (acquittement).
 * Rien d'autre n'est écrit : ni la remise à zéro de CON1 (bits 2 puis 1,
 * ea.c:521-525), ni le temps de conversion (CON2 bits 6:4 <- 6, ea.c:527),
 * ni INT_EN (ea.c:531, 543). Samsung les écrit à chaque lecture ; nous ne
 * les avons jamais écrits, et les sondes sont justes depuis la 0.4.5 avec
 * l'état que S-Boot laisse. Sans INT_EN il n'y a pas d'interruption : la fin
 * de la conversion est lue au drapeau. Ce n'est pas une boucle de fond : le
 * module ne lit que lorsqu'on lui demande une température.
 *
 * Différence voulue avec zchg : le noyau est mille fois plus rapide que
 * devmem. zchg relit DAT plusieurs millisecondes après le départ ; ici la
 * première lecture suit le départ de moins d'une microseconde, et pourrait
 * prendre un drapeau resté de la conversion précédente (ce qui efface le
 * drapeau n'est pas documenté : non prouvé). Donc : si le drapeau est levé
 * juste après le départ, il est compté (« perimes » dans l'attribut etat)
 * et le module attend ZS_ATTENTE_PERIME_US (20 ms) avant de lire la valeur.
 * S'il est baissé, il dit bien la fin de cette conversion. Le banc joue les
 * quatre cas possibles ; la mesure sur le téléphone dira lequel est le vrai.
 *
 * Coupures :
 *  - à la construction : sans le dtsi, aucun nœud, le module ne se lie à
 *    rien ;
 *  - au chargement : mode=dry par défaut. En dry, AUCUNE écriture : les
 *    registres sont lus et journalisés, les quatre accès d'une conversion
 *    sont journalisés « SIMULE », aucune zone n'est enregistrée ;
 *  - mode=reel : les zones sont enregistrées. Tant que zchg ou zbatt lisent
 *    l'ADC par devmem, ce module ne doit PAS être en reel : le verrou
 *    /run/adc.lock des scripts n'existe pas pour le noyau, et deux
 *    propriétaires se voleraient le canal.
 *
 * Bouts de table : comme Samsung, une valeur plus chaude que le premier
 * point vaut 90,0 °C et une plus froide que le dernier −20,0 °C. Une
 * thermistance en court-circuit donne donc 90 °C et l'arrêt du téléphone :
 * c'est le sens sûr. Une conversion qui n'aboutit pas (drapeau jamais levé)
 * n'est pas une température : -EIO, le cœur thermique garde la dernière.
 */
#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/device.h>
#include <linux/io.h>
#include <linux/iopoll.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/sysfs.h>
#include <linux/thermal.h>

#define ZS_CON1		0x00
#define ZS_CON2		0x04
#define ZS_DAT		0x08
#define ZS_INT_EN	0x10	/* lu seulement */
#define ZS_INT_ST	0x14

#define ZS_CON1_DEPART	0x00000001	/* ADC_CON_EN_START, ea.c:137 */
#define ZS_CON2_CANAL	0xf		/* ADC_V2_CON2_ACH_MASK, ea.c:126 */
#define ZS_DAT_DRAPEAU	0x80000000	/* ADC_V3_DAT_FLAG, ea.c:129 */
#define ZS_DAT_VALEUR	0xfff		/* ADC_DATX_MASK, ea.c:138 */

#define ZS_ATTENTE_PERIME_US	20000	/* drapeau déjà levé juste après le départ */
#define ZS_PAS_US	200
#define ZS_DELAI_US	100000	/* EXYNOS_ADC_TIMEOUT, 100 ms, ea.c:141 */
#define ZS_MESURES	5	/* battery,adc_check_count, 06-live.dts l.15776 */

#define ZS_POINTS	23

enum { ZS_BATTERIE, ZS_CHARGEUR, ZS_USB, ZS_NB };

/* battery,*temp_table_data, 0,1 °C, la même pour les trois (l.15762, 15764, 15766) */
static const s16 zs_dixiemes[ZS_POINTS] = {
	900, 850, 800, 750, 700, 650, 600, 550, 500, 450, 400, 350,
	300, 250, 200, 150, 100, 50, 0, -50, -100, -150, -200,
};

struct zs_desc {
	const char *nom;
	u8 canal;
	u16 brut[ZS_POINTS];	/* croissant : plus le brut est haut, plus il fait froid */
};

/* index = la cellule de thermal-sensors */
static const struct zs_desc zs_sondes[ZS_NB] = {
	[ZS_BATTERIE] = { "batterie", 4, {	/* battery,temp_table_adc, l.15761 */
		0x148, 0x17a, 0x1b5, 0x1f8, 0x249, 0x2a8, 0x314, 0x392,
		0x423, 0x4c8, 0x57f, 0x648, 0x724, 0x80a, 0x8f3, 0x979,
		0xabb, 0xb93, 0xc51, 0xcf9, 0xd8b, 0xe06, 0xe69 } },
	[ZS_CHARGEUR] = { "chargeur", 3, {	/* battery,chg_temp_table_adc, l.15765 */
		0x11a, 0x14d, 0x188, 0x1cc, 0x21d, 0x27c, 0x2e9, 0x363,
		0x3f8, 0x49e, 0x556, 0x61a, 0x6fb, 0x7db, 0x8d0, 0x9a2,
		0xa98, 0xb73, 0xc33, 0xce0, 0xd73, 0xdf2, 0xe59 } },
	[ZS_USB] = { "usb", 1, {		/* battery,usb_temp_table_adc, l.15763 */
		0x126, 0x15a, 0x198, 0x1e2, 0x237, 0x29b, 0x30c, 0x38f,
		0x422, 0x4c8, 0x57d, 0x644, 0x718, 0x7f7, 0x8d3, 0x9a9,
		0xa80, 0xb44, 0xbf4, 0xc8d, 0xd12, 0xd75, 0xdd8 } },
};

static char *mode = "dry";
module_param(mode, charp, 0444);
MODULE_PARM_DESC(mode, "dry (défaut : aucune écriture, aucune zone) ou reel");

struct zs;

struct zs_zone {
	struct zs *zs;
	unsigned int i;
};

struct zs {
	struct device *dev;
	void __iomem *base;
	struct mutex verrou;
	bool reel;
	struct zs_zone zone[ZS_NB];
	/* compteurs et dernières valeurs, sous le verrou */
	unsigned long conversions, echecs, perimes;
	int brut[ZS_NB];	/* dernier brut moyen, -1 jamais lu */
	int dixiemes[ZS_NB];
};

/* brut (0..4095) -> 0,1 °C */
static int zs_brut_vers_dixiemes(const struct zs_desc *d, int brut)
{
	unsigned int k;

	if (brut <= d->brut[0])
		return zs_dixiemes[0];
	if (brut >= d->brut[ZS_POINTS - 1])
		return zs_dixiemes[ZS_POINTS - 1];
	for (k = 1; k < ZS_POINTS; k++)
		if (brut <= d->brut[k])
			break;
	/* d->brut[k - 1] < brut <= d->brut[k] */
	return zs_dixiemes[k - 1] +
		(zs_dixiemes[k] - zs_dixiemes[k - 1]) * (brut - d->brut[k - 1]) /
		(d->brut[k] - d->brut[k - 1]);
}

/* une conversion du canal ; le verrou est tenu. Rend le brut, ou une erreur. */
static int zs_convertir(struct zs *zs, unsigned int canal)
{
	u32 c1, c2, d;
	int ret;

	c2 = readl(zs->base + ZS_CON2);
	writel((c2 & ~ZS_CON2_CANAL) | canal, zs->base + ZS_CON2);
	c1 = readl(zs->base + ZS_CON1);
	writel(c1 | ZS_CON1_DEPART, zs->base + ZS_CON1);

	/*
	 * Drapeau levé tout de suite après le départ : il est resté de la
	 * conversion d'avant (ni le départ ni l'acquittement ne l'ont
	 * effacé) et ne dira pas la fin de celle-ci. On attend alors
	 * ZS_ATTENTE_PERIME_US, bien plus qu'une conversion, avant de lire.
	 */
	if (readl(zs->base + ZS_DAT) & ZS_DAT_DRAPEAU) {
		zs->perimes++;
		usleep_range(ZS_ATTENTE_PERIME_US, ZS_ATTENTE_PERIME_US + ZS_PAS_US);
	}
	ret = readl_poll_timeout(zs->base + ZS_DAT, d, d & ZS_DAT_DRAPEAU,
				 ZS_PAS_US, ZS_DELAI_US);
	/* acquitté dans les deux cas, comme lire_adc de zchg */
	writel(1, zs->base + ZS_INT_ST);

	zs->conversions++;
	if (ret) {
		zs->echecs++;
		return -EIO;
	}
	return d & ZS_DAT_VALEUR;
}

/* cinq conversions, la plus haute et la plus basse écartées : brut et 0,1 °C */
static int zs_lire(struct zs *zs, unsigned int i, int *brut, int *dixiemes)
{
	const struct zs_desc *d = &zs_sondes[i];
	int k, v, somme = 0, haut = INT_MIN, bas = INT_MAX;

	mutex_lock(&zs->verrou);
	for (k = 0; k < ZS_MESURES; k++) {
		v = zs_convertir(zs, d->canal);
		if (v < 0) {
			mutex_unlock(&zs->verrou);
			dev_warn_ratelimited(zs->dev, "%s : conversion %d sans drapeau en %d ms\n",
					     d->nom, k + 1, ZS_DELAI_US / 1000);
			return v;
		}
		somme += v;
		haut = max(haut, v);
		bas = min(bas, v);
	}
	v = (somme - haut - bas) / (ZS_MESURES - 2);
	zs->brut[i] = v;
	zs->dixiemes[i] = zs_brut_vers_dixiemes(d, v);
	if (brut)
		*brut = v;
	if (dixiemes)
		*dixiemes = zs->dixiemes[i];
	mutex_unlock(&zs->verrou);
	return 0;
}

static int zs_get_temp(struct thermal_zone_device *tz, int *temp)
{
	struct zs_zone *z = thermal_zone_device_priv(tz);
	int dixiemes, ret;

	ret = zs_lire(z->zs, z->i, NULL, &dixiemes);
	if (ret)
		return ret;
	*temp = dixiemes * 100;
	return 0;
}

static const struct thermal_zone_device_ops zs_ops = {
	.get_temp = zs_get_temp,
};

/* ce que les lectures ont donné, sans lancer de conversion */
static ssize_t etat_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct zs *zs = dev_get_drvdata(dev);
	unsigned int i;
	int n;

	mutex_lock(&zs->verrou);
	n = sysfs_emit(buf, "mode %s\nconversions %lu\nechecs %lu\nperimes %lu\n",
		       zs->reel ? "reel" : "dry", zs->conversions, zs->echecs, zs->perimes);
	for (i = 0; i < ZS_NB; i++) {
		if (zs->brut[i] < 0)
			n += sysfs_emit_at(buf, n, "%s canal %u : jamais lu\n",
					   zs_sondes[i].nom, zs_sondes[i].canal);
		else
			n += sysfs_emit_at(buf, n, "%s canal %u : brut %d, %d (0,1 C)\n",
					   zs_sondes[i].nom, zs_sondes[i].canal,
					   zs->brut[i], zs->dixiemes[i]);
	}
	mutex_unlock(&zs->verrou);
	return n;
}
static DEVICE_ATTR_RO(etat);

/*
 * brut4, brut3, brut1 : le brut du canal (cinq conversions, comme une zone),
 * pour zchg et zbatt tant qu'ils existent. Leur lire_adc lit ce fichier au
 * lieu de piloter l'ADC par devmem : un seul propriétaire de l'ADC, et leurs
 * règles ne changent pas. En dry : -ENODATA, ils gardent devmem.
 */
static ssize_t zs_brut_show(struct device *dev, unsigned int i, char *buf)
{
	struct zs *zs = dev_get_drvdata(dev);
	int brut, ret;

	if (!zs->reel)
		return -ENODATA;
	ret = zs_lire(zs, i, &brut, NULL);
	if (ret)
		return ret;
	return sysfs_emit(buf, "%d\n", brut);
}

static ssize_t brut4_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	return zs_brut_show(dev, ZS_BATTERIE, buf);
}
static DEVICE_ATTR_RO(brut4);

static ssize_t brut3_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	return zs_brut_show(dev, ZS_CHARGEUR, buf);
}
static DEVICE_ATTR_RO(brut3);

static ssize_t brut1_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	return zs_brut_show(dev, ZS_USB, buf);
}
static DEVICE_ATTR_RO(brut1);

static struct attribute *zs_attrs[] = {
	&dev_attr_etat.attr,
	&dev_attr_brut4.attr,
	&dev_attr_brut3.attr,
	&dev_attr_brut1.attr,
	NULL
};

static const struct attribute_group zs_groupe = {
	.attrs = zs_attrs,
};

/* dry : les quatre accès d'une conversion, calculés sur les valeurs lues */
static void zs_simuler(struct zs *zs, u32 c1, u32 c2)
{
	unsigned int i;

	for (i = 0; i < ZS_NB; i++)
		dev_info(zs->dev,
			 "SIMULE %s : CON2 0x%08x -> 0x%08x, CON1 0x%08x -> 0x%08x, DAT lu jusqu'au bit 31, INT_ST <- 1\n",
			 zs_sondes[i].nom, c2, (c2 & ~ZS_CON2_CANAL) | zs_sondes[i].canal,
			 c1, c1 | ZS_CON1_DEPART);
}

static int zs_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct resource *res;
	struct clk *clk;
	struct zs *zs;
	unsigned int i, nb = 0;
	u32 c1, c2;
	int ret;

	if (strcmp(mode, "dry") && strcmp(mode, "reel"))
		return dev_err_probe(dev, -EINVAL, "mode « %s » refusé (dry ou reel)\n", mode);

	zs = devm_kzalloc(dev, sizeof(*zs), GFP_KERNEL);
	if (!zs)
		return -ENOMEM;
	zs->dev = dev;
	zs->reel = !strcmp(mode, "reel");
	for (i = 0; i < ZS_NB; i++)
		zs->brut[i] = -1;
	ret = devm_mutex_init(dev, &zs->verrou);
	if (ret)
		return ret;
	platform_set_drvdata(pdev, zs);

	/*
	 * devm_ioremap, pas devm_ioremap_resource : la plage n'est pas marquée
	 * occupée, /dev/mem reste ouvert aux relevés (comme notre TMU).
	 */
	res = platform_get_resource(pdev, IORESOURCE_MEM, 0);
	if (!res || resource_size(res) < ZS_INT_ST + 4)
		return dev_err_probe(dev, -EINVAL, "reg absent ou trop court\n");
	zs->base = devm_ioremap(dev, res->start, resource_size(res));
	if (!zs->base)
		return -ENOMEM;

	/*
	 * Horloge « gate_adcif » (06-live.dts l.12615-12616) : facultative.
	 * Aujourd'hui aucun pilote d'horloge ne la tient et la porte est
	 * ouverte (les lectures par devmem marchent). Le jour où le socle la
	 * tient, il suffit de la nommer dans le nœud.
	 */
	clk = devm_clk_get_optional_enabled(dev, "gate_adcif");
	if (IS_ERR(clk))
		return dev_err_probe(dev, PTR_ERR(clk), "horloge gate_adcif\n");

	c1 = readl(zs->base + ZS_CON1);
	c2 = readl(zs->base + ZS_CON2);
	dev_info(dev, "mode %s ; CON1 0x%08x, CON2 0x%08x, DAT 0x%08x, INT_EN 0x%08x, INT_ST 0x%08x%s\n",
		 zs->reel ? "reel" : "dry", c1, c2, readl(zs->base + ZS_DAT),
		 readl(zs->base + ZS_INT_EN), readl(zs->base + ZS_INT_ST),
		 clk ? ", horloge tenue" : ", pas d'horloge dans le nœud");

	ret = devm_device_add_group(dev, &zs_groupe);
	if (ret)
		return ret;

	if (!zs->reel) {
		zs_simuler(zs, c1, c2);
		dev_info(dev, "dry : aucune écriture, aucune zone enregistrée\n");
		return 0;
	}

	for (i = 0; i < ZS_NB; i++) {
		struct thermal_zone_device *tzd;
		int dixiemes;

		zs->zone[i].zs = zs;
		zs->zone[i].i = i;
		/* une sonde dont la première lecture échoue n'a pas de zone */
		ret = zs_lire(zs, i, NULL, &dixiemes);
		if (ret) {
			dev_err(dev, "%s : première lecture impossible, pas de zone\n",
				zs_sondes[i].nom);
			continue;
		}
		tzd = devm_thermal_of_zone_register(dev, i, &zs->zone[i], &zs_ops);
		if (IS_ERR(tzd)) {
			dev_err(dev, "%s : zone non enregistrée (%ld)\n",
				zs_sondes[i].nom, PTR_ERR(tzd));
			continue;
		}
		dev_info(dev, "%s : canal %u, brut %d, %d (0,1 C)\n", zs_sondes[i].nom,
			 zs_sondes[i].canal, zs->brut[i], dixiemes);
		nb++;
	}
	if (!nb)
		return dev_err_probe(dev, -ENODEV, "aucune zone enregistrée\n");
	return 0;
}

static const struct of_device_id zs_of_match[] = {
	{ .compatible = "ztos,exynos9820-sondes" },
	{ }
};
MODULE_DEVICE_TABLE(of, zs_of_match);

static struct platform_driver zs_driver = {
	.driver = {
		.name = "zsondes-b1lte",
		.of_match_table = zs_of_match,
	},
	.probe = zs_probe,
};
module_platform_driver(zs_driver);

MODULE_DESCRIPTION("Sondes de température du Galaxy S10 sur l'ADC de l'Exynos 9820 (ztOS)");
MODULE_LICENSE("GPL");
