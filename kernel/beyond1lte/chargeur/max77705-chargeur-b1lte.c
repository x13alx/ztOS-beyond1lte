// SPDX-License-Identifier: GPL-2.0
/*
 * max77705-chargeur-b1lte : le chargeur de la MAX77705 (adresse 0x69) du
 * Galaxy S10 (beyond1lte) tenu par le noyau. Ligne 2 de la 0.6 (charge par
 * le noyau ; docs/versions/06-charge.md, docs/reference/30 section 6).
 * Écrit pour ztOS beyond1lte, 2026-12-12. Notre code : il s'inspire du
 * pilote de Linux 7.3.7 (drivers/power/supply/max77705_charger.c, « L7 l.N »
 * ci-dessous) et de celui de Samsung (LineageOS
 * android_kernel_samsung_exynos9820 a412cfaf8,
 * drivers/battery_v2/max77705_charger.c, « mc.c:N »), sans reprendre ni
 * l'un ni l'autre.
 *
 * Ce que le pilote de 7.3.7 ne fait pas, et que celui-ci fait :
 *  - régulation de l'entrée à 4,6 V câble branché, 4,5 V sans câble, comme
 *    Samsung (mc.c:954-963 à l'initialisation, mc.c:1579-1581 et
 *    1595-1599 au branchement) ; 7.3.7 écrit 4,5 V toujours (L7 l.565) ;
 *  - chien de garde du chargeur gardé actif (mc.c:979) et relancé toutes
 *    les 20 s (WDTCLR, mc.c:227-232 ; période de wdt-pet.sh, en service
 *    depuis la 0.4) ; 7.3.7 le coupe (L7 l.574-575) ;
 *  - couper et reprendre la charge (charge_behaviour : inhibit-charge,
 *    auto) par le mode 4 / 5 de CNFG_00, comme Samsung
 *    (SEC_BAT_CHG_MODE_CHARGING_OFF, mc.c:1431-1435) et zchg ;
 *  - tension de fin réglable (constant_charge_voltage), bornée à
 *    4 000-4 350 mV ; codage de Samsung (mc.c:251-277) ;
 *  - courant d'entrée codé comme Samsung, mA / 25 - 1 (mc.c:582-615 ;
 *    zchg écrit 0x3b pour 1 500 mA) ; 7.3.7 donne 1 525 mA (écart E14) ;
 *  - état (« status ») juste quand la charge est coupée : 7.3.7 rend
 *    POWER_SUPPLY_CHARGE_TYPE_NONE (= 1 = « Charging ») dans un champ
 *    d'état (L7 l.206-209) ;
 *  - chien de garde échu (CHG_DTLS 0x0b) : réglages remis, comme Samsung
 *    (mc.c:355-363) ;
 *  - plafonds : entrée <= 3 000 mA, charge <= 2 350 mA, les valeurs que
 *    Samsung applique à ce téléphone sur une source Rp 3 A
 *    (sec_battery.c:7465-7475 : rp_current_rp3 0xbb8 = 3 000 et
 *    max_charging_current 0x92e = 2 350, releves/06-live.dts l.15891 et
 *    l.15895 ; décision de x13alx du 2026-12-12, Q3). Le pilote de Samsung
 *    borne l'entrée à 3 200 (mc.c:603). Le TA sans Rp 3 A reste à
 *    1 800 / 2 100 (l.15966-15967) : c'est la règle au-dessus (zchg) qui
 *    choisit la valeur ; le pilote ne fait que borner.
 *
 * Revu le 2026-12-14 (0.6, lot L5, shell 13 ; étude de la 0.6, ligne 1.3) :
 *  - le câble n'est plus sondé toutes les 2 s. En reel, l'interruption CHG
 *    du cœur (source 0 du contrat, docs/versions/06-max77705-irq.md 3.2) :
 *    le fil lit CHG_INT (0xb0, que la lecture efface) et lance un tour tout
 *    de suite. CHG_INT_MASK (0xb1) n'est PAS écrit : relevé à 0x1a, CHGIN
 *    (bit 6) y est déjà ouvert ; un masque qui le ferme est journalisé. En
 *    dry, l'interruption n'est pas demandée (la demander démasque la source
 *    au cœur : une écriture) et 0xb0 n'est jamais lu ;
 *  - un tour toutes les 10 s reste : le chien de garde du chargeur doit
 *    être relancé (toutes les 20 s), et les températures n'ont pas
 *    d'interruption ;
 *  - les règles de sécurité de zchg sont ici (zc_regles), une coupure par
 *    règle (paramètres r_*), températures lues dans les zones thermiques
 *    « sonde-bat-thermal », « sonde-chg-thermal », « sonde-usb-thermal »
 *    (zsondes-b1lte, lot L3), tension dans la jauge du noyau ;
 *  - SYSOVLO (topsys, lot L4) : charge coupée jusqu'au retrait du câble
 *    (max77705_chargeur_b1lte_sysovlo, appelée par le module topsys).
 *
 * 0.6, vague 2, lot 1 (2026-12-14, décision de x13alx : la prise a aussi le
 * rôle hôte) : l'OTG, VBUS fourni à un accessoire (clé USB, clavier).
 * max77705_chargeur_b1lte_otg(), appelée par la prise (symbol_get), ajoute
 * les bits OTG et BOOST au mode (5 -> 0xf, 4 -> 0xe) et les retire, comme
 * B0 (drivers/power/supply/max77705_charger.c, arbre e4852ec, l.103-147,
 * lu en entier). Refusé si une alimentation est branchée (CHGIN_OK, B0), si
 * la batterie est hors de 0 à 50 °C ou ses sondes illisibles (notre règle).
 * Les tours gardent les bits ; le retrait du pilote et l'arrêt du téléphone
 * les coupent (B0 l.165-176, 868-874 : un redémarrage avec le boost allumé
 * ne repart pas). OTG_ILIM (CNFG_02 bits 7:6) n'est pas écrit : relevé à
 * 01, 900 mA, la valeur que B0 écrit (l.663). En dry : « SIMULE ».
 *
 * Ce qu'il ne fait PAS, volontairement (un seul propriétaire par puce, le
 * moins d'écritures possible) :
 *  - aucune écriture au cœur, à la jauge, à la prise ;
 *  - CHG_INT_MASK jamais écrit ;
 *  - CHG_EN (bit 7 de CNFG_09) jamais écrit : relevé à 0 câble branché,
 *    charge en marche (docs/versions/052-max77705.md, 9.3) ;
 *  - les réglages déjà égaux à ceux de Samsung dans le relevé (CHGPROT,
 *    CV 4 350 mV, B2SOVRC 5,6 A, RECYCLE_EN, UNOILIM, FMBST…) ne sont pas
 *    réécrits ; ils sont contrôlés à la sonde, et un écart est journalisé
 *    (et corrigé en mode reel pour CHGPROT, WDTEN, CV, B2SOVRC seulement).
 *
 * Coupures (principe 5) :
 *  - à la construction : sans MAX77705_CHG=1, aucun nœud, le module ne se
 *    lie à rien ;
 *  - au démarrage : mode=dry par défaut. En dry, AUCUNE écriture à la
 *    puce : chaque écriture est calculée et journalisée « SIMULE », les
 *    lectures sont vraies. mode=reel seulement par le service
 *    zchgnoyau-b1lte, si le témoin /var/lib/ztos/chgnoyau.on existe et que
 *    /var/lib/ztos/chgnoyau.off n'existe pas (« off » l'emporte toujours ;
 *    rien sur la ligne de commande, figée, ni dans /etc, en lecture seule
 *    en forme B : décision de x13alx du 2026-12-12, Q2) ;
 *  - au retrait du module (reel) : charge reprise (mode 5), chien de garde
 *    laissé actif et plus relancé : sans relance, le chargeur revient seul
 *    à ses réglages sûrs.
 *
 * Toute écriture matérielle de ce fichier est listée dans
 * docs/versions/06-charge.md, section 4, pour l'accord de x13alx (règle 11).
 */
#include <linux/devm-helpers.h>
#include <linux/i2c.h>
#include <linux/interrupt.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/power_supply.h>
#include <linux/regmap.h>
#include <linux/sysfs.h>
#include <linux/thermal.h>
#include <linux/workqueue.h>

/* Registres du chargeur, adresses absolues (max77705-private.h de 7.3.7,
 * l.85-109 : base 0xb0 ; Samsung mp.h:72-92). */
#define ZC_INT		0xb0	/* CHG_INT : effacé par la lecture ; lu par le fil d'interruption seul */
#define ZC_INT_MASK	0xb1	/* CHG_INT_MASK : lu à la sonde, jamais écrit */
#define ZC_INT_OK	0xb2	/* CHG_INT_OK */
#define ZC_DTLS_00	0xb3	/* CHG_DETAILS_00 */
#define ZC_DTLS_01	0xb4	/* CHG_DETAILS_01 */
#define ZC_CNFG_00	0xb7
#define ZC_CNFG_01	0xb8
#define ZC_CNFG_02	0xb9
#define ZC_CNFG_03	0xba
#define ZC_CNFG_04	0xbb
#define ZC_CNFG_05	0xbc
#define ZC_CNFG_06	0xbd
#define ZC_CNFG_07	0xbe
#define ZC_CNFG_09	0xc0
#define ZC_CNFG_12	0xc3

/* Champs (max77705_charger.h de Samsung, l.120-290 ; 7.3.7 l.159-181) */
#define ZC_CHGIN_OK	0x40		/* INT_OK bit 6 */
#define ZC_BATP_OK	0x04		/* INT_OK bit 2 */
#define ZC_CHGIN_DTLS	0x60		/* DTLS_00 bits 6:5 */
#define ZC_CHG_DTLS	0x0f		/* DTLS_01 bits 3:0 */
#define ZC_BAT_DTLS	0x70		/* DTLS_01 bits 6:4 */
#define ZC_MODE		0x0f		/* CNFG_00 bits 3:0 */
#define ZC_WDTEN	0x10		/* CNFG_00 bit 4 */
#define ZC_MODE_CHG	0x05		/* charge + buck (mp.h, MODE_5_BUCK_CHG_ON) */
#define ZC_MODE_BUCK	0x04		/* buck seul : charge coupée, USB alimente */
#define ZC_OTG_CTRL	0x0a		/* MODE bits 1 (OTG) et 3 (BOOST) : B0 max77705_charger.h l.54-65 */
#define ZC_BASE(m)	((m) & ZC_MODE & ~ZC_OTG_CTRL)	/* le mode sans l'OTG : 4 ou 5 */
#define ZC_CHG_CC	0x3f		/* CNFG_02 bits 5:0, mA / 50 */
#define ZC_CV		0x3f		/* CNFG_04 bits 5:0 */
#define ZC_B2SOVRC	0x0f		/* CNFG_05 bits 3:0 */
#define ZC_WDTCLR	0x03		/* CNFG_06 bits 1:0, 01 = relance */
#define ZC_CHGPROT	0x0c		/* CNFG_06 bits 3:2, 3 = déverrouillé */
#define ZC_CHGIN_ILIM	0x7f		/* CNFG_09 bits 6:0, mA / 25 - 1 */
#define ZC_VCHGIN	0x18		/* CNFG_12 bits 4:3 */
#define ZC_VCHGIN_4_6	0x08		/* REG 4,6 V, UVLO 4,8 V (mc.c:954-959) */
#define ZC_VCHGIN_4_5	0x00		/* REG 4,5 V, UVLO 4,7 V (mc.c:960-963) */

/* Valeurs de Samsung pour ce téléphone */
#define ZC_CV_MV	4350	/* battery,chg_float_voltage 0x10fe (06-live.dts l.15854) */
#define ZC_CV_MIN_MV	4000	/* bas du codage (mc.c:268) ; 4 150 = gonflement (l.15869) */
#define ZC_B2SOVRC_5_6	0x0c	/* chg_ocp_current 5 600 mA par défaut (mc.c:2382-2386, 724-737) */
#define ZC_ILIM_MAX_MA	3000	/* rp_current_rp3 (l.15891 ; sec_battery.c:7474-7475) */
#define ZC_ICHG_MAX_MA	2350	/* max_charging_current (l.15895 ; sec_battery.c:7475) */
#define ZC_I_MIN_MA	100	/* bas du codage (L7 MAX77705_CURRENT_CHGIN_MIN) */

#define ZC_TOUR_MS	10000	/* un tour : chien de garde, températures, règles */
#define ZC_IRQ_PAUSE_MS	200	/* sur interruption : un tour toutes les 200 ms au plus (R13-5) */
#define ZC_RELANCE	2	/* chien de garde : tous les 2 tours, 20 s */

/*
 * Règles de sécurité : seuils en dixièmes de degré, courants en mA, tensions
 * en mV. Valeurs de Samsung pour ce téléphone (nœud batterie de
 * releves/06-live.dts, « l.N »), celles que zchg applique depuis la 0.4
 * (kernel/beyond1lte/zchg-b1lte.sh, en-tête « VALEURS »).
 */
#define ZC_T_CHAUD	500	/* temp_high_threshold_normal l.15795 */
#define ZC_T_CHAUD_OK	480	/* temp_high_recovery_normal l.15796 */
#define ZC_T_FROID	0	/* temp_low_threshold_normal l.15797 */
#define ZC_T_FROID_OK	20	/* temp_low_recovery_normal l.15798 */
#define ZC_T_USB	700	/* temp_highlimit_threshold_normal l.15793 */
#define ZC_T_USB_OK	680	/* temp_highlimit_recovery_normal l.15794 */
#define ZC_T_GONFL	410	/* swelling_high_temp_block l.15855 */
#define ZC_T_GONFL_OK	390	/* swelling_high_temp_recov l.15856 */
#define ZC_GONFL_RECH	4000	/* swelling_high_rechg_voltage l.15870 */
#define ZC_GONFL_CV	4150	/* swelling_drop_float_voltage l.15869 */
#define ZC_GONFL_CC	1150	/* swelling_high_temp_current l.15864 */
#define ZC_T_FRAIS	150	/* swelling_low_temp_block_1st l.15857 */
#define ZC_T_FRAIS_OK	170	/* swelling_low_temp_recov_1st l.15858 */
#define ZC_FRAIS_CC	750	/* swelling_low_temp_current l.15861 */
#define ZC_T_FROID2	50	/* swelling_low_temp_block_2nd l.15859 */
#define ZC_T_FROID2_OK	70	/* swelling_low_temp_recov_2nd l.15860 */
#define ZC_FROID2_CC	330	/* swelling_low_temp_current_2nd l.15862 */
#define ZC_T_CHG	460	/* chg_high_temp l.15818 (haute tension seulement) */
#define ZC_T_CHG_OK	440	/* chg_high_temp_recovery l.15819 */
#define ZC_CHAUD_IN	1000	/* chg_input_limit_current l.15820 */
#define ZC_CHAUD_CC	1400	/* chg_charging_limit_current l.15821 */
#define ZC_T_CHG_MAX	500	/* NOTRE plafond en haute tension (condition de x13alx, 2026-12-07) */
#define ZC_T_MIX_BAT	420	/* mix_high_temp l.15838 */
#define ZC_T_MIX_CHG	500	/* mix_high_chg_temp l.15839 */
#define ZC_T_MIX_OK	390	/* mix_high_temp_recovery l.15840 */
#define ZC_MIX_IN	400	/* full_check_current_1st 350 l.15968 + 50 */
#define ZC_SOURCE_MV	5000	/* tension de la source sans annonce */
#define ZC_SOURCE_MAX_MV 9000	/* plafond l.15907 */
#define ZC_HAUTE_MV	6000	/* au-dessus : « haute tension » (9 V) */

#define ZC_ZONE_BAT	"sonde-bat-thermal"
#define ZC_ZONE_CHG	"sonde-chg-thermal"
#define ZC_ZONE_USB	"sonde-usb-thermal"
#define ZC_JAUGE	"max170xx_battery"

static char *mode = "dry";
module_param(mode, charp, 0444);
MODULE_PARM_DESC(mode, "dry (défaut : aucune écriture, tout journalisé) ou reel");

/* Une coupure par règle (principe 5) : 1 (défaut) la règle joue, 0 non. */
#define ZC_REGLE(n, d) \
	static bool n = true; \
	module_param(n, bool, 0444); \
	MODULE_PARM_DESC(n, d " (1 par défaut ; 0 : règle coupée)")
ZC_REGLE(r_sante, "batterie trop chaude ou trop froide, sonde illisible : charge coupée");
ZC_REGLE(r_usb, "prise USB à 70 °C : charge coupée");
ZC_REGLE(r_gonflement, "batterie tiède (41 °C) : coupure, puis recharge à 4 150 mV");
ZC_REGLE(r_froid, "batterie fraîche ou froide : 750 puis 330 mA");
ZC_REGLE(r_chg9v, "chargeur chaud en haute tension : 1 000 / 1 400 mA, coupure à 50 °C");
ZC_REGLE(r_mix, "batterie 42 °C et chargeur 50 °C : entrée 400 mA");
ZC_REGLE(r_sysovlo, "surtension système : charge coupée jusqu'au retrait du câble");

enum { ZC_BAT_BON, ZC_BAT_SURCHAUFFE, ZC_BAT_FROID };
enum { ZC_G_AUCUN, ZC_G_ARRET, ZC_G_RECHARGE };

/* Ce que les règles lisent à chaque tour, câble branché */
struct zc_entrees {
	bool t_ok;		/* les trois sondes lues */
	int tb, tc, tu;		/* batterie, chargeur, prise USB, dixièmes de degré */
	int vb;			/* tension de la batterie, mV, ou -1 */
};

#define ZC_NREG		(ZC_CNFG_12 - ZC_CNFG_00 + 1)

struct zc {
	struct device *dev;
	struct regmap *rm;
	struct power_supply *psy;
	struct delayed_work tour;
	struct mutex lock;
	bool reel;
	int irq;		/* source CHG du cœur, ou 0 */
	int cable;		/* -1 inconnu, 0, 1 */
	unsigned int n;		/* tours */
	unsigned int relances, echus, n_irq;
	unsigned long tour_t;	/* jiffies du dernier tour */
	/* la ligne : ce que demande celui qui connaît la source (la prise, ou
	 * les valeurs trouvées à la sonde), bornée par les plafonds */
	int ligne_in_ma, ligne_cc_ma, ligne_cv_mv;
	bool ligne_coupee;	/* charge_behaviour = inhibit-charge */
	int source_mv;		/* tension annoncée de la source (voltage_max) */
	/* état des règles */
	bool ntc, usb_chaud, chglim, chgmax, mix, sysovlo;
	int bat, gonfl, froid;
	struct zc_entrees e;	/* dernières entrées lues */
	/* consignes : la ligne après les règles ; remises si le chien de garde échoit */
	int ilim_ma, ichg_ma, cv_mv;
	bool coupee;
	bool mode_refuse;	/* mode ni 4 ni 5 déjà journalisé */
	bool otg;		/* VBUS fourni (bits OTG et BOOST) */
	unsigned int n_otg;
	int simule[ZC_NREG];	/* dry : dernière valeur journalisée par registre, ou -1 */
};

/* Appelée par max77705-topsys-b1lte, par symbol_get : aucune dépendance
 * déclarée entre les deux modules (le topsys se charge sans nous). */
void max77705_chargeur_b1lte_sysovlo(void);
/* Appelée par max77705-prise-b1lte, de même (rôle hôte) */
int max77705_chargeur_b1lte_otg(bool on);

/* L'instance (une seule puce), pour max77705_chargeur_b1lte_sysovlo */
static struct zc *zc_un;
static DEFINE_MUTEX(zc_un_verrou);

static int zc_lit(struct zc *c, unsigned int reg, unsigned int *v)
{
	int r = regmap_read(c->rm, reg, v);

	if (r)
		dev_err(c->dev, "lecture 0x%02x impossible (%d)\n", reg, r);
	return r;
}

/*
 * La seule porte d'écriture vers la puce. Lit l'octet, calcule le nouveau ;
 * rien si égal ; en dry, journalise « SIMULE » et n'écrit pas ; en reel,
 * écrit, relit, et refuse un écart (-EIO).
 */
static int zc_maj(struct zc *c, unsigned int reg, unsigned int masque,
		  unsigned int val, const char *pourquoi)
{
	unsigned int avant, apres, relu;
	int r;

	r = zc_lit(c, reg, &avant);
	if (r)
		return r;
	apres = (avant & ~masque) | (val & masque);
	if (apres == avant) {
		if (reg >= ZC_CNFG_00 && reg <= ZC_CNFG_12)
			c->simule[reg - ZC_CNFG_00] = -1;
		return 0;
	}
	if (!c->reel) {
		/* un tour toutes les 10 s : la même écriture simulée n'est
		 * journalisée qu'une fois, tant que sa valeur ne change pas */
		if (reg >= ZC_CNFG_00 && reg <= ZC_CNFG_12) {
			if (c->simule[reg - ZC_CNFG_00] == (int)apres)
				return 0;
			c->simule[reg - ZC_CNFG_00] = apres;
		}
		dev_info(c->dev, "SIMULE 0x69:0x%02x 0x%02x -> 0x%02x (%s)\n",
			 reg, avant, apres, pourquoi);
		return 0;
	}
	r = regmap_write(c->rm, reg, apres);
	if (r) {
		dev_err(c->dev, "ECRIT 0x69:0x%02x refusé (%d, %s)\n", reg, r, pourquoi);
		return r;
	}
	r = zc_lit(c, reg, &relu);
	if (r)
		return r;
	dev_info(c->dev, "ECRIT 0x69:0x%02x 0x%02x -> 0x%02x relu 0x%02x (%s)\n",
		 reg, avant, apres, relu, pourquoi);
	/* WDTCLR (bits 1:0) s'efface seul : il n'est pas comparé */
	if ((relu & masque & ~(reg == ZC_CNFG_06 ? ZC_WDTCLR : 0)) !=
	    (apres & masque & ~(reg == ZC_CNFG_06 ? ZC_WDTCLR : 0)))
		return -EIO;
	return 0;
}

/* Codages de Samsung */
static unsigned int zc_code_cv(int mv)
{
	/* mc.c:263-269 : <= 4 200 mV, (mV - 4 000) / 50 ; au-delà, (mV - 4 200) / 10 + 4 */
	return mv <= 4200 ? (mv - 4000) / 50 : (mv - 4200) / 10 + 4;
}

static int zc_mv_cv(unsigned int code)
{
	code &= ZC_CV;
	return code <= 4 ? 4000 + code * 50 : 4200 + (code - 4) * 10;
}

static unsigned int zc_code_ilim(int ma)
{
	return ma / 25 - 1;	/* mc.c:582-615 ; 1 500 -> 0x3b */
}

static int zc_ma_ilim(unsigned int code)
{
	code &= ZC_CHGIN_ILIM;
	return code < 3 ? ZC_I_MIN_MA : (code + 1) * 25;
}

static int zc_regle_vchgin(struct zc *c, bool cable)
{
	return zc_maj(c, ZC_CNFG_12, ZC_VCHGIN, cable ? ZC_VCHGIN_4_6 : ZC_VCHGIN_4_5,
		      cable ? "entrée 4,6 V, câble" : "entrée 4,5 V, sans câble");
}

static int zc_relance(struct zc *c)
{
	int r;

	if (!c->reel)
		return 0;
	/* écriture FORCÉE (regmap_write_bits) : le relevé du 2026-12-12 lit déjà
	 * WDTCLR = 01 (CNFG_06 0xbd), et regmap_update_bits n'écrit pas un octet
	 * égal : la relance n'aurait jamais lieu (trouvé par le banc). Samsung
	 * et zchg écrivent à chaque fois (mc.c:227-232, i2cset). */
	r = regmap_write_bits(c->rm, ZC_CNFG_06, ZC_WDTCLR, 0x01);
	if (!r)
		c->relances++;
	else
		dev_err(c->dev, "relance du chien de garde refusée (%d)\n", r);
	return r;
}

/* Le mode voulu : 5 (charge) ou 4 (coupée), plus OTG et BOOST si VBUS est
 * fourni (0xf, 0xe ; B0 l.103-110) */
static unsigned int zc_mode(const struct zc *c)
{
	return (c->coupee ? ZC_MODE_BUCK : ZC_MODE_CHG) | (c->otg ? ZC_OTG_CTRL : 0);
}

/* 4 ou 5, avec les deux bits de l'OTG ou sans aucun ; jamais un autre mode */
static bool zc_mode_permis(unsigned int c0)
{
	unsigned int b = ZC_BASE(c0), o = c0 & ZC_OTG_CTRL;

	return (b == ZC_MODE_CHG || b == ZC_MODE_BUCK) && (o == 0 || o == ZC_OTG_CTRL);
}

/*
 * Les consignes vers la puce. Charge coupée : le mode 4 seulement (on coupe
 * d'abord, comme zchg). Sinon tension de fin, entrée, charge, puis le mode 5.
 * Jamais depuis un autre mode que 4 ou 5 (0 : tout coupé ; les modes OTG).
 */
static int zc_consignes(struct zc *c, const char *quand)
{
	unsigned int c0;
	int r;

	r = zc_lit(c, ZC_CNFG_00, &c0);
	if (r)
		return r;
	if (!zc_mode_permis(c0)) {
		if (!c->mode_refuse)
			dev_err(c->dev, "mode 0x%x : ni 4 ni 5 (avec ou sans OTG), rien n'est écrit (%s)\n",
				c0 & ZC_MODE, quand);
		c->mode_refuse = true;
		return -EBUSY;
	}
	c->mode_refuse = false;
	if (c->coupee)
		return zc_maj(c, ZC_CNFG_00, ZC_MODE, zc_mode(c), quand);
	r = zc_maj(c, ZC_CNFG_04, ZC_CV, zc_code_cv(c->cv_mv), quand);
	r = r ?: zc_maj(c, ZC_CNFG_09, ZC_CHGIN_ILIM, zc_code_ilim(c->ilim_ma), quand);
	r = r ?: zc_maj(c, ZC_CNFG_02, ZC_CHG_CC, c->ichg_ma / 50, quand);
	r = r ?: zc_maj(c, ZC_CNFG_00, ZC_MODE, zc_mode(c), quand);
	return r;
}

/* Remet tout (sonde, chien de garde échu) */
static int zc_applique(struct zc *c, const char *quand)
{
	int r;

	r = zc_maj(c, ZC_CNFG_06, ZC_CHGPROT, ZC_CHGPROT, quand);
	r = r ?: zc_maj(c, ZC_CNFG_00, ZC_WDTEN, ZC_WDTEN, quand);
	r = r ?: zc_maj(c, ZC_CNFG_05, ZC_B2SOVRC, ZC_B2SOVRC_5_6, quand);
	r = r ?: zc_consignes(c, quand);
	return r;
}

static bool zc_haute(const struct zc *c)
{
	return c->source_mv > ZC_HAUTE_MV;
}

static bool zc_sante_bonne(const struct zc *c)
{
	return !c->ntc && !c->usb_chaud && c->bat == ZC_BAT_BON;
}

/* La ligne, abaissée par l'état des règles : les consignes. Les règles ne
 * font que baisser un courant, baisser la tension de fin, ou couper. */
static void zc_calcule(struct zc *c)
{
	int in = c->ligne_in_ma, cc = c->ligne_cc_ma, cv = c->ligne_cv_mv;

	if (c->chglim) {
		in = min(in, ZC_CHAUD_IN);
		cc = min(cc, ZC_CHAUD_CC);
	}
	if (c->gonfl == ZC_G_RECHARGE) {
		cc = min(cc, ZC_GONFL_CC);
		cv = min(cv, ZC_GONFL_CV);
	} else if (c->froid == 2) {
		cc = min(cc, ZC_FROID2_CC);
	} else if (c->froid == 1) {
		cc = min(cc, ZC_FRAIS_CC);
	}
	if (c->mix)
		in = min(in, ZC_MIX_IN);
	c->ilim_ma = max(in, ZC_I_MIN_MA);
	c->ichg_ma = max(cc, ZC_I_MIN_MA);
	c->cv_mv = cv;
	c->coupee = c->ligne_coupee || !zc_sante_bonne(c) || c->gonfl == ZC_G_ARRET ||
		    c->chgmax || c->sysovlo;
}

/*
 * Les règles, câble branché : l'état suit les entrées, avec les reprises
 * (hystérésis). L'ordre et les seuils sont ceux de zchg (sa boucle, points
 * 1 à 5), qui suit sec_battery.c de Samsung. Écarts avec zchg en mode
 * « reel », voulus : la charge reprend seule quand la condition est passée
 * (comme Samsung et comme zchg en mode « on »), sans attendre un
 * rebranchement ; au 2e palier du froid, 330 mA (Samsung) au lieu d'un arrêt.
 * Rend vrai si l'état a changé.
 */
static bool zc_regles(struct zc *c, const struct zc_entrees *e)
{
	bool ntc = c->ntc, usb = c->usb_chaud, lim = c->chglim, max9 = c->chgmax, mix = c->mix;
	int bat = c->bat, gonfl = c->gonfl, froid = c->froid;
	bool sortie;

	c->e = *e;
	/* 1. santé : sondes illisibles, prise USB, batterie */
	c->ntc = r_sante && !e->t_ok;
	if (!r_usb || !e->t_ok)
		c->usb_chaud = r_usb && c->usb_chaud;
	else
		c->usb_chaud = e->tu >= ZC_T_USB || (c->usb_chaud && e->tu > ZC_T_USB_OK);
	/* sortie d'un état « sonde » ou « prise » dans une bande de reprise :
	 * comme Samsung (sec_battery.c l.2878-2881), trop chaud si la batterie
	 * est encore au-dessus de la reprise, trop froid sinon */
	sortie = (ntc || usb) && !c->ntc && !c->usb_chaud;
	if (!r_sante) {
		c->bat = ZC_BAT_BON;
	} else if (e->t_ok) {
		if (e->tb >= ZC_T_CHAUD)
			c->bat = ZC_BAT_SURCHAUFFE;
		else if (e->tb <= ZC_T_FROID)
			c->bat = ZC_BAT_FROID;
		else if (e->tb <= ZC_T_CHAUD_OK && e->tb >= ZC_T_FROID_OK)
			c->bat = ZC_BAT_BON;
		else if (sortie)
			c->bat = e->tb > ZC_T_CHAUD_OK ? ZC_BAT_SURCHAUFFE : ZC_BAT_FROID;
	}
	/* 2. gonflement chaud, 3. froid : seulement en bonne santé */
	if (!r_gonflement)
		c->gonfl = ZC_G_AUCUN;
	if (!r_froid)
		c->froid = 0;
	if (e->t_ok && zc_sante_bonne(c)) {
		if (r_gonflement) {
			if (c->gonfl == ZC_G_AUCUN && e->tb >= ZC_T_GONFL)
				c->gonfl = ZC_G_ARRET;
			else if (c->gonfl != ZC_G_AUCUN && e->tb <= ZC_T_GONFL_OK)
				c->gonfl = ZC_G_AUCUN;
			else if (c->gonfl == ZC_G_ARRET && e->vb >= 0 && e->vb < ZC_GONFL_RECH)
				c->gonfl = ZC_G_RECHARGE;
		}
		if (r_froid && c->gonfl == ZC_G_AUCUN) {
			if (e->tb <= ZC_T_FROID2 && c->froid != 2)
				c->froid = 2;
			else if (e->tb <= ZC_T_FRAIS && c->froid == 0)
				c->froid = 1;
			else if (e->tb >= ZC_T_FRAIS_OK && c->froid != 0)
				c->froid = 0;
			else if (e->tb >= ZC_T_FROID2_OK && c->froid == 2)
				c->froid = 1;
		}
	}
	/* 4. chargeur en haute tension : limite à 46 °C, notre plafond à 50 °C */
	if (!r_chg9v) {
		c->chglim = false;
		c->chgmax = false;
	} else if (e->t_ok) {
		if (!c->chgmax && zc_haute(c) && e->tc >= ZC_T_CHG_MAX)
			c->chgmax = true;
		else if (c->chgmax && e->tc <= ZC_T_CHG_OK)
			c->chgmax = false;
		if (!zc_haute(c))
			c->chglim = false;
		else if (!c->chglim && e->tc >= ZC_T_CHG)
			c->chglim = true;
		else if (c->chglim && e->tc <= ZC_T_CHG_OK)
			c->chglim = false;
	}
	/* 5. mix : batterie et chargeur chauds ensemble */
	if (!r_mix)
		c->mix = false;
	else if (e->t_ok) {
		if (!c->mix && e->tb >= ZC_T_MIX_BAT && e->tc >= ZC_T_MIX_CHG)
			c->mix = true;
		else if (c->mix && e->tb <= ZC_T_MIX_OK)
			c->mix = false;
	}
	if (!r_sysovlo)
		c->sysovlo = false;
	zc_calcule(c);
	if (ntc == c->ntc && usb == c->usb_chaud && bat == c->bat && gonfl == c->gonfl &&
	    froid == c->froid && lim == c->chglim && max9 == c->chgmax && mix == c->mix)
		return false;
	dev_info(c->dev,
		 "règles : sondes %s, prise %s, batterie %d, gonflement %d, froid %d, chargeur %s%s, mix %d ; batterie %d, chargeur %d, prise %d (0,1 °C), %d mV ; consignes %d / %d mA, %d mV, charge %s\n",
		 c->ntc ? "illisibles" : "lues", c->usb_chaud ? "chaude" : "bonne", c->bat,
		 c->gonfl, c->froid, c->chglim ? "limité" : "libre", c->chgmax ? ", au plafond" : "",
		 c->mix, e->tb, e->tc, e->tu, e->vb, c->ilim_ma, c->ichg_ma, c->cv_mv,
		 c->coupee ? "coupée" : "permise");
	return true;
}

/* Câble retiré : l'état des règles repart de zéro, la source de 5 V */
static void zc_sans_cable(struct zc *c)
{
	if (c->sysovlo)
		dev_info(c->dev, "câble retiré : coupure de la surtension système levée\n");
	c->ntc = c->usb_chaud = c->chglim = c->chgmax = c->mix = c->sysovlo = false;
	c->bat = ZC_BAT_BON;
	c->gonfl = ZC_G_AUCUN;
	c->froid = 0;
	c->source_mv = ZC_SOURCE_MV;
	zc_calcule(c);
}

static bool zc_temp(const char *zone, int *dixiemes)
{
	struct thermal_zone_device *tz = thermal_zone_get_zone_by_name(zone);
	int t;

	if (IS_ERR(tz) || thermal_zone_get_temp(tz, &t))
		return false;
	*dixiemes = t / 100;
	return true;
}

/*
 * Les entrées des règles. Appelée sous c->lock : ni les zones de zsondes ni
 * « voltage_now » de la jauge ne rappellent ce pilote (seul « status » de la
 * jauge le fait, power_supply_am_i_supplied, et il n'est pas lu ici).
 */
static void zc_lire_entrees(struct zc_entrees *e)
{
	union power_supply_propval v;
	struct power_supply *j;

	e->tb = e->tc = e->tu = 0;
	e->t_ok = zc_temp(ZC_ZONE_BAT, &e->tb);
	e->t_ok = zc_temp(ZC_ZONE_CHG, &e->tc) && e->t_ok;
	e->t_ok = zc_temp(ZC_ZONE_USB, &e->tu) && e->t_ok;
	e->vb = -1;
	j = power_supply_get_by_name(ZC_JAUGE);
	if (j) {
		if (!power_supply_get_property(j, POWER_SUPPLY_PROP_VOLTAGE_NOW, &v))
			e->vb = v.intval / 1000;
		power_supply_put(j);
	}
}

static void zc_tour(struct work_struct *w)
{
	struct zc *c = container_of(to_delayed_work(w), struct zc, tour);
	struct zc_entrees e;
	unsigned int ok, d1;
	bool change = false;
	int cable;

	mutex_lock(&c->lock);
	WRITE_ONCE(c->tour_t, jiffies);
	if (!zc_lit(c, ZC_INT_OK, &ok)) {
		/* pendant l'OTG, CHGIN est notre propre VBUS (B0 l.48-50) : pas
		 * une alimentation */
		cable = c->otg ? 0 : !!(ok & ZC_CHGIN_OK);
		if (cable != c->cable) {
			dev_info(c->dev, "câble %s\n", cable ? "branché" : "retiré");
			c->cable = cable;
			zc_regle_vchgin(c, cable);
			if (!cable)
				zc_sans_cable(c);
			change = true;
		}
	}
	/* chien de garde échu : CHG_DTLS 0x0b (mc.c:202-215), réglages remis
	 * comme Samsung (mc.c:355-363) */
	if (!zc_lit(c, ZC_DTLS_01, &d1) && (d1 & ZC_CHG_DTLS) == 0x0b) {
		c->echus++;
		dev_warn(c->dev, "chien de garde du chargeur échu (%u), réglages remis\n", c->echus);
		zc_applique(c, "chien de garde échu");
		change = true;
	}
	if (c->cable == 1) {
		zc_lire_entrees(&e);
		change |= zc_regles(c, &e);
	} else if (c->sysovlo) {
		zc_sans_cable(c);	/* surtension signalée sans câble : rien à couper */
	}
	zc_consignes(c, "règles");
	if (c->n++ % ZC_RELANCE == 0)
		zc_relance(c);
	mutex_unlock(&c->lock);
	if (change)
		power_supply_changed(c->psy);
	schedule_delayed_work(&c->tour, msecs_to_jiffies(ZC_TOUR_MS));
}

/* Le fil de l'interruption CHG (reel seulement) : CHG_INT lu, donc effacé,
 * puis un tour tout de suite. Rien d'autre n'est fait ici. */
static irqreturn_t zc_irq(int irq, void *d)
{
	struct zc *c = d;
	unsigned int v;

	unsigned long fin, delai = 0;

	mutex_lock(&c->lock);
	if (!zc_lit(c, ZC_INT, &v))
		c->n_irq++;
	mutex_unlock(&c->lock);
	/* une source faible dont l'AICL oscille : pas de rafale de tours ; le
	 * délai vise toujours la même échéance (dernier tour + 200 ms), une
	 * suite d'interruptions ne le repousse pas (revue du shell 11, R13-5) */
	fin = READ_ONCE(c->tour_t) + msecs_to_jiffies(ZC_IRQ_PAUSE_MS);
	if (time_before(jiffies, fin))
		delai = fin - jiffies;
	mod_delayed_work(system_percpu_wq, &c->tour, delai);
	return IRQ_HANDLED;
}

/**
 * max77705_chargeur_b1lte_sysovlo - surtension système vue par le topsys
 *
 * Appelée par max77705-topsys-b1lte quand SYSOVLO tombe (0x66:0x24 bit 5).
 * La charge est coupée (mode 4) jusqu'au retrait du câble : Samsung
 * (max77705_charger.c l.2330-2355 : chgin 0, puis l'état « surtension »
 * jusqu'au débranchement) ; décision Q2 de x13alx du 2026-12-12, portée de zchg
 * au noyau par l'étude de la 0.6. Sans câble, ou règle coupée : rien.
 */
void max77705_chargeur_b1lte_sysovlo(void)
{
	struct zc *c;

	mutex_lock(&zc_un_verrou);
	c = zc_un;
	if (c && r_sysovlo) {
		mutex_lock(&c->lock);
		c->sysovlo = true;
		mutex_unlock(&c->lock);
		dev_warn(c->dev, "surtension système (SYSOVLO) : charge coupée jusqu'au retrait du câble\n");
		mod_delayed_work(system_percpu_wq, &c->tour, 0);
	}
	mutex_unlock(&zc_un_verrou);
}
EXPORT_SYMBOL_GPL(max77705_chargeur_b1lte_sysovlo);

/* L'OTG, sous c->lock */
static int zc_otg(struct zc *c, bool on)
{
	struct zc_entrees e;
	unsigned int ok;
	int r;

	if (on == c->otg)
		return 0;
	if (on) {
		r = zc_lit(c, ZC_INT_OK, &ok);
		if (r)
			return r;
		if (ok & ZC_CHGIN_OK) {
			dev_info(c->dev, "OTG refusé : une alimentation est branchée (CHGIN)\n");
			return -EBUSY;
		}
		zc_lire_entrees(&e);
		if (!e.t_ok || e.tb >= ZC_T_CHAUD || e.tb <= ZC_T_FROID) {
			dev_warn(c->dev, "OTG refusé : batterie %d (0,1 °C)%s\n", e.tb,
				 e.t_ok ? "" : ", sondes illisibles");
			return -EPERM;
		}
	}
	c->otg = on;
	r = zc_consignes(c, on ? "OTG : VBUS fourni (bits OTG et BOOST, B0)" : "OTG : VBUS coupé");
	if (r && on) {
		c->otg = false;
		zc_consignes(c, "OTG refusé par la puce : retiré");
		return r;
	}
	if (on) {
		c->n_otg++;
		zc_sans_cable(c);
		c->cable = 0;
	}
	dev_info(c->dev, "OTG %s\n", on ? "allumé : VBUS fourni à l'accessoire" : "éteint");
	return r;
}

/**
 * max77705_chargeur_b1lte_otg - VBUS pour un accessoire (rôle hôte)
 * @on: fournir VBUS, ou le couper
 *
 * Appelée par max77705-prise-b1lte (symbol_get), quand la prise est la
 * source (CCStat 2) et le rôle hôte permis. 0 ; -ENODEV sans le chargeur ;
 * -EBUSY si une alimentation est branchée (à redemander : son VBUS peut
 * mettre du temps à tomber, B0 l.611-615) ; -EPERM si la batterie le
 * défend.
 */
int max77705_chargeur_b1lte_otg(bool on)
{
	struct zc *c;
	int r = -ENODEV;

	mutex_lock(&zc_un_verrou);
	c = zc_un;
	if (c) {
		mutex_lock(&c->lock);
		r = zc_otg(c, on);
		mutex_unlock(&c->lock);
		mod_delayed_work(system_percpu_wq, &c->tour, 0);
	}
	mutex_unlock(&zc_un_verrou);
	return r;
}
EXPORT_SYMBOL_GPL(max77705_chargeur_b1lte_otg);

static int zc_status(struct zc *c, int *v)
{
	unsigned int c0, d1, ok;
	int r;

	r = zc_lit(c, ZC_INT_OK, &ok) ?: zc_lit(c, ZC_CNFG_00, &c0) ?: zc_lit(c, ZC_DTLS_01, &d1);
	if (r)
		return r;
	if (!(ok & ZC_CHGIN_OK) || c->otg) {	/* OTG : CHGIN est notre VBUS */
		*v = POWER_SUPPLY_STATUS_DISCHARGING;
		return 0;
	}
	if (ZC_BASE(c0) != ZC_MODE_CHG) {
		*v = POWER_SUPPLY_STATUS_NOT_CHARGING;
		return 0;
	}
	/* CHG_DTLS (max77705-private.h de 7.3.7 l.189-192) : 0 pré-charge,
	 * 1 courant constant, 2 tension constante, 3 fin (top-off), 4 fini ;
	 * 3 et 4 = plein, comme L7 l.221-224 */
	switch (d1 & ZC_CHG_DTLS) {
	case 0x0: case 0x1: case 0x2:
		*v = POWER_SUPPLY_STATUS_CHARGING;
		break;
	case 0x3: case 0x4:
		*v = POWER_SUPPLY_STATUS_FULL;
		break;
	default:
		*v = POWER_SUPPLY_STATUS_NOT_CHARGING;
		break;
	}
	return 0;
}

static int zc_health(struct zc *c, int *v)
{
	unsigned int ok, d0, d1;
	int r;

	r = zc_lit(c, ZC_INT_OK, &ok) ?: zc_lit(c, ZC_DTLS_00, &d0) ?: zc_lit(c, ZC_DTLS_01, &d1);
	if (r)
		return r;
	if ((d1 & ZC_CHG_DTLS) == 0x0b) {
		*v = POWER_SUPPLY_HEALTH_WATCHDOG_TIMER_EXPIRE;
		return 0;
	}
	/* entrée : CHGIN_DTLS 2 = surtension (L7 l.264-266, mc.c:385) ; SYSOVLO */
	if (((ok & ZC_CHGIN_OK) && ((d0 & ZC_CHGIN_DTLS) >> 5) == 2) || c->sysovlo) {
		*v = POWER_SUPPLY_HEALTH_OVERVOLTAGE;
		return 0;
	}
	/* notre plafond en haute tension (chargeur à 50 °C) : la prise le lit
	 * pour revenir à 5 V (lot L6) */
	if (c->chgmax) {
		*v = POWER_SUPPLY_HEALTH_HOT;
		return 0;
	}
	/* sondes illisibles (zsondes-b1lte absent ou en dry) : la charge est
	 * coupée, et cela se voit (revue du shell 11, R13-2) */
	if (c->ntc) {
		*v = POWER_SUPPLY_HEALTH_UNSPEC_FAILURE;
		return 0;
	}
	/* nos règles : prise ou batterie trop chaude, batterie trop froide */
	if (c->usb_chaud || c->bat == ZC_BAT_SURCHAUFFE) {
		*v = POWER_SUPPLY_HEALTH_OVERHEAT;
		return 0;
	}
	if (c->bat == ZC_BAT_FROID) {
		*v = POWER_SUPPLY_HEALTH_COLD;
		return 0;
	}
	switch ((d1 & ZC_BAT_DTLS) >> 4) {	/* mc.c:313-334 */
	case 0x0: *v = POWER_SUPPLY_HEALTH_NO_BATTERY; break;
	case 0x2: *v = POWER_SUPPLY_HEALTH_DEAD; break;
	case 0x5: *v = POWER_SUPPLY_HEALTH_OVERVOLTAGE; break;
	case 0x1: case 0x3: case 0x4: *v = POWER_SUPPLY_HEALTH_GOOD; break;
	default: *v = POWER_SUPPLY_HEALTH_UNSPEC_FAILURE; break;
	}
	return 0;
}

static const enum power_supply_property zc_props[] = {
	POWER_SUPPLY_PROP_ONLINE,
	POWER_SUPPLY_PROP_PRESENT,
	POWER_SUPPLY_PROP_STATUS,
	POWER_SUPPLY_PROP_HEALTH,
	POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR,
	POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT,
	POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT,
	POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE,
	POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE_MAX,
	POWER_SUPPLY_PROP_VOLTAGE_MAX,
	POWER_SUPPLY_PROP_MODEL_NAME,
	POWER_SUPPLY_PROP_MANUFACTURER,
};

static int zc_get(struct power_supply *psy, enum power_supply_property p,
		  union power_supply_propval *v)
{
	struct zc *c = power_supply_get_drvdata(psy);
	unsigned int x;
	int r = 0;

	mutex_lock(&c->lock);
	switch (p) {
	case POWER_SUPPLY_PROP_ONLINE:
		r = zc_lit(c, ZC_INT_OK, &x);
		v->intval = !c->otg && (x & ZC_CHGIN_OK);
		break;
	case POWER_SUPPLY_PROP_PRESENT:
		r = zc_lit(c, ZC_INT_OK, &x);
		v->intval = !!(x & ZC_BATP_OK);
		break;
	case POWER_SUPPLY_PROP_STATUS:
		r = zc_status(c, &v->intval);
		break;
	case POWER_SUPPLY_PROP_HEALTH:
		r = zc_health(c, &v->intval);
		break;
	case POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR:
		r = zc_lit(c, ZC_CNFG_00, &x);
		v->intval = ZC_BASE(x) == ZC_MODE_CHG ? POWER_SUPPLY_CHARGE_BEHAVIOUR_AUTO
							 : POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE;
		break;
	case POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT:
		r = zc_lit(c, ZC_CNFG_09, &x);
		v->intval = zc_ma_ilim(x) * 1000;
		break;
	case POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT:
		r = zc_lit(c, ZC_CNFG_02, &x);
		v->intval = (x & ZC_CHG_CC) * 50 * 1000;
		break;
	case POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE:
		r = zc_lit(c, ZC_CNFG_04, &x);
		v->intval = zc_mv_cv(x) * 1000;
		break;
	case POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE_MAX:
		v->intval = ZC_CV_MV * 1000;
		break;
	case POWER_SUPPLY_PROP_VOLTAGE_MAX:	/* tension annoncée de la source */
		v->intval = c->source_mv * 1000;
		break;
	case POWER_SUPPLY_PROP_MODEL_NAME:
		v->strval = "MAX77705";
		break;
	case POWER_SUPPLY_PROP_MANUFACTURER:
		v->strval = "Maxim";
		break;
	default:
		r = -EINVAL;
	}
	mutex_unlock(&c->lock);
	return r;
}

/*
 * Les propriétés écrivables règlent la LIGNE (ce que la source permet, ce que
 * l'utilisateur veut) ; les règles la baissent ou coupent. Ce qui va à la
 * puce : les consignes (zc_calcule, zc_consignes).
 */
static int zc_set(struct power_supply *psy, enum power_supply_property p,
		  const union power_supply_propval *v)
{
	struct zc *c = power_supply_get_drvdata(psy);
	int ma = v->intval / 1000, r = 0;

	mutex_lock(&c->lock);
	switch (p) {
	case POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR:
		if (v->intval != POWER_SUPPLY_CHARGE_BEHAVIOUR_AUTO &&
		    v->intval != POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE)
			r = -EINVAL;
		else
			c->ligne_coupee = v->intval == POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE;
		break;
	case POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT:
		if (ma < ZC_I_MIN_MA || ma > ZC_ILIM_MAX_MA)
			r = -ERANGE;
		else
			c->ligne_in_ma = ma - ma % 25;
		break;
	case POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT:
		if (ma < ZC_I_MIN_MA || ma > ZC_ICHG_MAX_MA)
			r = -ERANGE;
		else
			c->ligne_cc_ma = ma - ma % 50;
		break;
	case POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE:
		if (ma < ZC_CV_MIN_MV || ma > ZC_CV_MV)	/* ici des mV */
			r = -ERANGE;
		else
			c->ligne_cv_mv = zc_mv_cv(zc_code_cv(ma));
		break;
	case POWER_SUPPLY_PROP_VOLTAGE_MAX:	/* ici des mV ; dit par la prise */
		if (ma < ZC_SOURCE_MV || ma > ZC_SOURCE_MAX_MV)
			r = -ERANGE;
		else
			c->source_mv = ma;
		break;
	default:
		r = -EINVAL;
	}
	if (!r) {
		zc_calcule(c);
		r = zc_consignes(c, "propriété écrite");
	}
	mutex_unlock(&c->lock);
	if (!r)
		power_supply_changed(psy);
	return r;
}

static int zc_writeable(struct power_supply *psy, enum power_supply_property p)
{
	return p == POWER_SUPPLY_PROP_CHARGE_BEHAVIOUR ||
	       p == POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT ||
	       p == POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT ||
	       p == POWER_SUPPLY_PROP_CONSTANT_CHARGE_VOLTAGE ||
	       p == POWER_SUPPLY_PROP_VOLTAGE_MAX;
}

static const struct power_supply_desc zc_desc = {
	.name = "max77705-charger",
	.type = POWER_SUPPLY_TYPE_USB,
	.properties = zc_props,
	.num_properties = ARRAY_SIZE(zc_props),
	.get_property = zc_get,
	.set_property = zc_set,
	.property_is_writeable = zc_writeable,
	.charge_behaviours = BIT(POWER_SUPPLY_CHARGE_BEHAVIOUR_AUTO) |
			     BIT(POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE),
};

static const struct regmap_config zc_regmap = {
	.reg_bits = 8,
	.val_bits = 8,
	.max_register = 0xc8,	/* SAFEOUT_CTRL */
};

/* Ce qui est trouvé à la sonde, journalisé tel quel (lecture seule) */
static void zc_journal(struct zc *c)
{
	static const struct { unsigned int reg; const char *nom; } t[] = {
		{ ZC_INT_MASK, "INT_MASK" },
		{ ZC_INT_OK, "INT_OK" }, { ZC_DTLS_00, "DTLS_00" }, { ZC_DTLS_01, "DTLS_01" },
		{ ZC_CNFG_00, "CNFG_00" }, { ZC_CNFG_01, "CNFG_01" }, { ZC_CNFG_02, "CNFG_02" },
		{ ZC_CNFG_03, "CNFG_03" }, { ZC_CNFG_04, "CNFG_04" }, { ZC_CNFG_05, "CNFG_05" },
		{ ZC_CNFG_06, "CNFG_06" }, { ZC_CNFG_07, "CNFG_07" }, { ZC_CNFG_09, "CNFG_09" },
		{ ZC_CNFG_12, "CNFG_12" },
	};
	unsigned int v;

	for (unsigned int i = 0; i < ARRAY_SIZE(t); i++)
		if (!zc_lit(c, t[i].reg, &v))
			dev_info(c->dev, "trouvé %s (0x%02x) = 0x%02x\n", t[i].nom, t[i].reg, v);
}

/* L'état des règles, en une ligne, pour les essais et le suivi */
static ssize_t regles_show(struct device *dev, struct device_attribute *a, char *buf)
{
	struct zc *c = dev_get_drvdata(dev);
	ssize_t n;

	mutex_lock(&c->lock);
	n = sysfs_emit(buf,
		       "mode=%s otg=%d cable=%d source_mv=%d sondes=%d tb=%d tc=%d tu=%d vb=%d ntc=%d usb=%d bat=%d gonflement=%d froid=%d chglim=%d chgmax=%d mix=%d sysovlo=%d ligne=%d/%d/%d/%d consignes=%d/%d/%d/%d irq=%u relances=%u echus=%u\n",
		       c->reel ? "reel" : "dry", c->otg, c->cable, c->source_mv, c->e.t_ok, c->e.tb,
		       c->e.tc, c->e.tu, c->e.vb, c->ntc, c->usb_chaud, c->bat, c->gonfl,
		       c->froid, c->chglim, c->chgmax, c->mix, c->sysovlo, c->ligne_in_ma,
		       c->ligne_cc_ma, c->ligne_cv_mv, c->ligne_coupee, c->ilim_ma, c->ichg_ma,
		       c->cv_mv, c->coupee, c->n_irq, c->relances, c->echus);
	mutex_unlock(&c->lock);
	return n;
}
static DEVICE_ATTR_RO(regles);

static struct attribute *zc_attrs[] = { &dev_attr_regles.attr, NULL };
static const struct attribute_group zc_groupe = { .attrs = zc_attrs };

static void zc_retrait(void *d)
{
	struct zc *c = d;

	mutex_lock(&zc_un_verrou);
	if (zc_un == c)
		zc_un = NULL;
	mutex_unlock(&zc_un_verrou);
	cancel_delayed_work_sync(&c->tour);
	mutex_lock(&c->lock);
	/* OTG coupé (B0 l.165-176 : pas de boost sans propriétaire) ; charge
	 * reprise SAUF si une règle la coupe (batterie chaude, prise chaude,
	 * SYSOVLO… : plus aucune règle ne tourne après nous ; revue du shell 11,
	 * R13-3) ; le chien de garde reste actif, plus relancé : à son échéance
	 * la puce revient à ses défauts */
	c->otg = false;
	if (c->coupee && !c->ligne_coupee)
		zc_maj(c, ZC_CNFG_00, ZC_MODE, ZC_MODE_BUCK, "retrait du pilote : charge laissée coupée (une règle), OTG coupé");
	else
		zc_maj(c, ZC_CNFG_00, ZC_MODE, ZC_MODE_CHG, "retrait du pilote, charge reprise, OTG coupé");
	dev_info(c->dev, "retrait : %u relances, %u échéances du chien de garde, %u interruptions\n",
		 c->relances, c->echus, c->n_irq);
	mutex_unlock(&c->lock);
}

static char *zc_fournit[] = { ZC_JAUGE };

/*
 * Veille : la relance toutes les 20 s s'arrête pendant la veille ; une
 * relance juste avant (le chien de garde repart de zéro), et au réveil un
 * tour tout de suite, avec sa relance (n remis à 0) et le contrôle de
 * l'échéance (réglages remis). C'est ce que faisait zveille-b1lte (« kick »
 * avant la veille et au réveil, i2cset 0x69:0xbd), repris par le noyau, qui
 * tient seul 0x69 (docs/versions/06-charge.md, section 10).
 */
static int zc_veille(struct device *dev)
{
	struct zc *c = dev_get_drvdata(dev);

	cancel_delayed_work_sync(&c->tour);
	mutex_lock(&c->lock);
	zc_relance(c);
	mutex_unlock(&c->lock);
	dev_dbg(dev, "veille : relance faite, tours arrêtés\n");
	return 0;
}

static int zc_reveil(struct device *dev)
{
	struct zc *c = dev_get_drvdata(dev);

	mutex_lock(&c->lock);
	c->n = 0;
	mutex_unlock(&c->lock);
	schedule_delayed_work(&c->tour, 0);
	return 0;
}

static DEFINE_SIMPLE_DEV_PM_OPS(zc_pm, zc_veille, zc_reveil);

static int zc_sonde(struct i2c_client *i2c)
{
	struct device *dev = &i2c->dev;
	struct power_supply_config cfg = {};
	unsigned int c0, x;
	struct zc *c;
	int r;

	c = devm_kzalloc(dev, sizeof(*c), GFP_KERNEL);
	if (!c)
		return -ENOMEM;
	c->dev = dev;
	c->cable = -1;
	c->source_mv = ZC_SOURCE_MV;
	for (int i = 0; i < ZC_NREG; i++)
		c->simule[i] = -1;
	if (!strcmp(mode, "reel"))
		c->reel = true;
	else if (strcmp(mode, "dry"))
		return dev_err_probe(dev, -EINVAL, "mode=%s inconnu (dry ou reel)\n", mode);
	mutex_init(&c->lock);
	i2c_set_clientdata(i2c, c);

	c->rm = devm_regmap_init_i2c(i2c, &zc_regmap);
	if (IS_ERR(c->rm))
		return PTR_ERR(c->rm);

	dev_info(dev, "mode %s\n", c->reel ? "reel" : "dry (aucune écriture)");
	zc_journal(c);

	/* départ : les valeurs trouvées deviennent les valeurs voulues, sauf la
	 * tension de fin, qui est celle de Samsung */
	r = zc_lit(c, ZC_CNFG_00, &c0);
	if (r)
		return r;
	/* un mode 4 trouvé n'est pas un choix de l'utilisateur : zchg ou S-Boot
	 * ont pu couper pour la température ; nos règles décident (reprise seule,
	 * décision de x13alx ; revue du shell 11, R13-4) */
	c->ligne_coupee = false;
	if (ZC_BASE(c0) == ZC_MODE_BUCK)
		dev_info(dev, "charge trouvée coupée (mode 4) : nos règles décident de la reprise\n");
	if (!zc_mode_permis(c0))
		return dev_err_probe(dev, -EBUSY, "mode 0x%x trouvé : ni 4 ni 5, rien n'est pris\n",
				     c0 & ZC_MODE);
	if (c0 & ZC_OTG_CTRL)
		dev_warn(dev, "OTG trouvé allumé, sans propriétaire : coupé par les premières consignes\n");
	r = zc_lit(c, ZC_CNFG_09, &x);
	if (r)
		return r;
	c->ligne_in_ma = clamp_val(zc_ma_ilim(x), ZC_I_MIN_MA, ZC_ILIM_MAX_MA);
	r = zc_lit(c, ZC_CNFG_02, &x);
	if (r)
		return r;
	c->ligne_cc_ma = clamp_val((int)(x & ZC_CHG_CC) * 50, ZC_I_MIN_MA, ZC_ICHG_MAX_MA);
	c->ligne_cv_mv = ZC_CV_MV;
	zc_calcule(c);
	if (!(r_sante && r_usb && r_gonflement && r_froid && r_chg9v && r_mix && r_sysovlo))
		dev_warn(dev, "règle(s) coupée(s) : sante %d, usb %d, gonflement %d, froid %d, chg9v %d, mix %d, sysovlo %d\n",
			 r_sante, r_usb, r_gonflement, r_froid, r_chg9v, r_mix, r_sysovlo);
	if (!zc_lit(c, ZC_INT_MASK, &x) && (x & ZC_CHGIN_OK))
		dev_warn(dev, "CHG_INT_MASK 0x%02x : CHGIN masqué, le câble ne sera vu qu'au tour (10 s)\n", x);

	r = zc_applique(c, "sonde");
	if (r)
		return dev_err_probe(dev, r, "réglages de départ refusés\n");

	cfg.drv_data = c;
	cfg.fwnode = dev_fwnode(dev);
	/* E17 : le chargeur fournit la batterie (la jauge de 7.3.7,
	 * « max170xx_battery », max17042_battery.c), pour que son « status »
	 * suive notre « online » (power_supply_am_i_supplied) au lieu de
	 * « Unknown » */
	cfg.supplied_to = zc_fournit;
	cfg.num_supplicants = ARRAY_SIZE(zc_fournit);
	c->psy = devm_power_supply_register(dev, &zc_desc, &cfg);
	if (IS_ERR(c->psy))
		return PTR_ERR(c->psy);

	r = devm_delayed_work_autocancel(dev, &c->tour, zc_tour);
	if (r)
		return r;
	r = devm_add_action_or_reset(dev, zc_retrait, c);
	if (r)
		return r;
	r = devm_device_add_group(dev, &zc_groupe);
	if (r)
		return r;
	/* l'interruption CHG du cœur : en reel seulement (la demander démasque
	 * la source au cœur, 0x66:0x23 bit 0, par regmap-irq) */
	c->irq = i2c->irq > 0 ? i2c->irq : 0;
	if (!c->reel) {
		dev_info(dev, "SIMULE : interruption CHG non demandée (ligne %d), 0xb0 jamais lu\n", c->irq);
	} else if (!c->irq) {
		dev_warn(dev, "pas d'interruption dans l'arbre : le câble ne sera vu qu'au tour (10 s)\n");
	} else {
		r = devm_request_threaded_irq(dev, c->irq, NULL, zc_irq, IRQF_ONESHOT,
					      "max77705-chargeur", c);
		if (r)
			return dev_err_probe(dev, r, "interruption CHG refusée\n");
	}
	mutex_lock(&zc_un_verrou);
	zc_un = c;
	mutex_unlock(&zc_un_verrou);
	/* premier tour tout de suite : câble, 4,6 / 4,5 V, première relance */
	schedule_delayed_work(&c->tour, 0);
	return 0;
}

/* Arrêt ou redémarrage : le boost coupé d'abord (B0 l.868-874 : avec lui
 * allumé, le téléphone ne repart pas) */
static void zc_arret(struct i2c_client *i2c)
{
	struct zc *c = i2c_get_clientdata(i2c);

	if (!c)
		return;
	mutex_lock(&c->lock);
	if (c->otg) {
		c->otg = false;
		zc_maj(c, ZC_CNFG_00, ZC_OTG_CTRL, 0, "arrêt du téléphone : OTG coupé");
	}
	mutex_unlock(&c->lock);
}

static const struct of_device_id zc_of[] = {
	{ .compatible = "ztos,max77705-chargeur-b1lte" },
	{ }
};
MODULE_DEVICE_TABLE(of, zc_of);

static struct i2c_driver zc_driver = {
	.driver = {
		.name = "max77705-chargeur-b1lte",
		.of_match_table = zc_of,
		.pm = pm_sleep_ptr(&zc_pm),
	},
	.probe = zc_sonde,
	.shutdown = zc_arret,
};
module_i2c_driver(zc_driver);

MODULE_DESCRIPTION("ztOS beyond1lte : chargeur de la MAX77705 tenu par le noyau");
MODULE_LICENSE("GPL");
