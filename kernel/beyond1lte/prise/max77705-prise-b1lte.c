// SPDX-License-Identifier: GPL-2.0
/*
 * max77705-prise-b1lte : la prise USB-C de la MAX77705 (CCIC, 0x25) tenue par
 * le noyau, Galaxy S10 (beyond1lte). 0.6, ligne 3 (docs/versions/06-charge.md,
 * section 11), écrit pour ztOS beyond1lte le 2026-12-12 ; revu le 2026-12-14
 * (0.6, lot L6, shell 13 ; étude de la 0.6, ligne 1.4) : interruption,
 * reprise après un reset du CCIC, le chargeur réglé par la prise, la charge
 * rapide (PD fixe 9 V, AFC) dans l'ordre prouvé en séance.
 *
 * Notre code, sur le modèle lu en entier de B0 (drivers/usb/typec/max77705.c,
 * arbre e4852ec, « B0 l.N ») et de Samsung (ccic/max77705_usbc.c, _cc.c,
 * _pd.c ; « usbc.c:N », « pd.c:N »), pas un fichier repris.
 *
 * LECTURE : les registres d'état 0x00, 0x01, 0x06 à 0x0d et les masques 0x0e
 * à 0x11. Les registres d'interruption 0x02 à 0x05 s'effacent à la lecture :
 *  - avec l'interruption (reel, nœud avec « interrupts ») : lus tous les
 *    quatre, en une fois, par le fil de l'interruption seulement (B0
 *    l.1886-1924) ; il note SYSMsg (0x07) et PDMsg (0x0c), des messages
 *    qu'un suivant écrase ;
 *  - sans elle (dry, ou nœud sans « interrupts ») : seul UIC_INT (0x02) est
 *    lu, et seulement autour d'une commande de la boîte aux lettres (son
 *    bit 7 dit que la réponse est prête) ; la prise est relue toutes les 2 s.
 *
 * ÉCRITURES (mode=reel seulement ; en dry, « SIMULE » et rien d'écrit) :
 *  - les masques 0x0e à 0x11 : 0x04, 0x20, 0x00, 0xf0 (B0 l.123-126,
 *    1636-1644 ; Samsung usbc.c:1099-1103), seulement avec l'interruption,
 *    AVANT de la demander ; relus et gardés : des masques changés disent un
 *    reset du CCIC que SYSMsg n'a pas dit (B0 l.1748-1767) ;
 *  - la boîte aux lettres (0x21 à 0x41), quatre commandes, données vérifiées
 *    avant l'envoi (zp_permis), listées dans 06-charge.md, sections 11.5 et
 *    13 : FW_AUTOIBUS 0x57 [0x01] (le micrologiciel ne règle plus seul le
 *    courant d'entrée ; pd.c:1511), CURRENT_SRCCAP 0x30, SRCCAP_REQUEST 0x32
 *    [n] (offre fixe de 5 à 9 V, 15 W au plus), AFC 0x21 [0x46 | 0x08].
 * Jamais : le reset du CCIC (0x80), la mise à jour du micrologiciel (0xd0,
 * 0xd1), les offres PPS (0x3a, 0x3c), l'échange des rôles (0x37).
 *
 * RÔLE HÔTE (0.6, vague 2, lot 1, 2026-12-14 ; décision de x13alx : clé USB,
 * clavier ; paramètre hote, 0 par défaut : coupé ; reel avec l'interruption
 * seulement) : comme B0 (l.1634-1675, 611-700, 1256-1330), l'attache en
 * source permise au micrologiciel (SET_ALTMODE 0x55 [0x03] ; sans elle,
 * CCStat reste 0 devant un accessoire), sa VBUS automatique coupée
 * (FACTORY_TEST 0x54 [0x00]) ; quand nous sommes la source (CCStat 2),
 * VBUS demandé au chargeur du noyau (max77705_chargeur_b1lte_otg, par
 * symbol_get ; dix essais à 100 ms tant qu'il dit -EBUSY), D+/D- vers
 * l'USB (CTRL1_W 0x06 [0x09]) et le commutateur de rôle USB en hôte s'il
 * existe ; au détachement, VBUS coupé, rôle périphérique rendu. Sans le
 * commutateur (pas de lien dans l'arbre), VBUS seulement, et le journal le
 * dit : l'USB reste en gadget.
 *
 * MODE ALTERNÉ DISPLAYPORT (0.6, lot M5, 2026-12-14 ; paramètre dp, 0 par
 * défaut : coupé ; reel avec l'interruption seulement) : l'échange VDM que
 * le micrologiciel ne fait pas seul (B0 l.956-1220 ; Samsung
 * max77705_alternate.c, pas lu, cité par B0) : Discover Identity quand nous
 * sommes DFP et puits avec un contrat PD, puis, au fil des interruptions
 * VDM et PD, les réponses lues (GET_VDM_RESP 0x4b), Enter Mode et Configure
 * demandés (SET_VDM_REQ 0x48, trois requêtes fixées, zp_permis). L'état va
 * au lien DP (zdp-b1lte) par le contrat de kernel/beyond1lte/dp/
 * zdp-port-b1lte.h : zb1lte_dp_port_register_notifier(), exportée ici.
 *
 * LE CHARGEUR : la prise lui donne la « ligne » (max77705-chargeur-b1lte,
 * lot L5) : input_current_limit, constant_charge_current, voltage_max (la
 * tension de la source). Les règles de sécurité du chargeur la baissent ou
 * coupent la charge ; la prise ne les contourne jamais. En dry, rien n'est
 * donné au chargeur (« SIMULE chargeur »). Sans le chargeur du noyau : rien
 * n'est donné, et jamais de 9 V.
 *
 * CHARGE RAPIDE (paramètre rapide, 0 par défaut : coupée) : à chaque
 * branchement d'un chargeur dédié (DCP, AFC) ou d'une source PD qui offre
 * une tension fixe au-dessus de 5 V, une montée, dans l'ordre prouvé en
 * séance (2026-12-07, docs/etudes/etude-charge-rapide.md) : entrée du
 * chargeur à 500 mA, demande, VBADC (AFC) ou nouveau contrat (PD), puis la
 * ligne de la haute tension. Seulement batterie sous 38 °C (zchg, AFC_TRY)
 * et chargeur en bonne santé. Retour à 5 V : quand le chargeur n'est plus en
 * bonne santé (ses règles, dont son plafond de 50 °C), après 3 h
 * (hv_charging_total_time l.15849), et à la demande (voltage_max).
 *
 * Coupures : à la construction (sans le nœud typec@25, rien ne se lie) ; au
 * démarrage (rien ne le charge sans le témoin, liste noire pour udev) ;
 * mode=dry par défaut ; rapide=0 par défaut.
 */
#include <linux/bits.h>
#include <linux/completion.h>
#include <linux/delay.h>
#include <linux/devm-helpers.h>
#include <linux/i2c.h>
#include <linux/interrupt.h>
#include <linux/jiffies.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/notifier.h>
#include <linux/power_supply.h>
#include <linux/regmap.h>
#include <linux/spinlock.h>
#include <linux/thermal.h>
#include <linux/usb/role.h>
#include <linux/workqueue.h>

/* Registres (max77705.h de Samsung l.60-92 ; B0 l.46-64) */
#define ZP_HW_REV	0x00
#define ZP_FW_REV	0x01
#define ZP_UIC_INT	0x02	/* 0x02 à 0x05 : effacés à la lecture */
#define ZP_STATUS1	0x06	/* USBC_STATUS1 : VBADC 7:4 */
#define ZP_STATUS2	0x07	/* USBC_STATUS2 : SYSMsg */
#define ZP_BC_STATUS	0x08
#define ZP_FW_MINOR	0x09
#define ZP_CC_STATUS0	0x0a
#define ZP_CC_STATUS1	0x0b
#define ZP_PD_STATUS0	0x0c	/* PDMsg */
#define ZP_PD_STATUS1	0x0d
#define ZP_UIC_INT_M	0x0e
#define ZP_VDM_INT_M	0x11
#define ZP_OP_WRITE	0x21	/* opcode, puis les données */
#define ZP_OP_WRITE_END	0x41	/* écrit : la commande part (moins de 32 octets) */
#define ZP_OP_READ	0x51	/* écho de l'opcode, puis la réponse */
#define ZP_OP_READ_END	0x71
#define ZP_OP_LEN	32
#define ZP_NMASQUES	4

#define ZP_APCMDRES	BIT(7)	/* UIC_INT : réponse prête */
#define ZP_SYSMSG	BIT(6)	/* UIC_INT : message système (B0 l.68) */
#define ZP_PD_PDMSG	BIT(7)	/* PD_INT : message PD (B0 l.72) */
#define ZP_PD_PSRDY_I	BIT(6)	/* PD_INT : contrat prêt */

/* Masques posés avec l'interruption (B0 l.123-126 ; usbc.c:1099-1103) */
static const u8 zp_masques[ZP_NMASQUES] = { 0x04, 0x20, 0x00, 0xf0 };

/* SYSMsg : resets du CCIC (max77705.h l.376-384 ; B0 l.140-141) */
#define ZP_SYS_BOOT_WDT	0x03
#define ZP_SYS_BOOT_POR	0x05

/* PDMsg (max77705.h l.428-460 ; B0 l.144-153) */
#define ZP_PDM_SNK_PSRDY	0x01
#define ZP_PDM_SENDER_TIMEOUT	0x06
#define ZP_PDM_REJECT		0x12
#define ZP_PDM_NOT_SUPPORTED	0x13
#define ZP_PDM_HARDRESET_RECU	0x16
#define ZP_PDM_HARDRESET_ENVOI	0x19

/* Champs (max77705.h l.144-181, 297-312, 365-374) */
#define ZP_CCPINSTAT(v)	(((v) >> 6) & 3)	/* 1 CC1, 2 CC2 */
#define ZP_CCISTAT(v)	(((v) >> 4) & 3)	/* Rp : 1 défaut, 2 1,5 A, 3 3 A */
#define ZP_CCSTAT(v)	((v) & 7)		/* 1 : nous sommes le puits */
#define ZP_CHGTYP(v)	((v) & 3)		/* 1 SDP, 2 CDP, 3 DCP */
#define ZP_PRCHGTYP(v)	(((v) >> 3) & 7)
#define ZP_PSRDY	BIT(4)			/* PD_STATUS1 : contrat PD établi */
#define ZP_VBADC(v)	(((v) >> 4) & 0xf)

#define ZP_CC_PUITS	1
#define ZP_RP_1_5A	2
#define ZP_RP_3A	3
#define ZP_DCP		3

/* Opcodes (max77705.h de Samsung l.549-575 ; muic : étude de la charge rapide) */
#define ZP_OP_AFC		0x21	/* COMMAND_AFC_RESULT_READ */
#define ZP_OP_CURRENT_SRCCAP	0x30
#define ZP_OP_SRCCAP_REQUEST	0x32
#define ZP_OP_FW_AUTOIBUS	0x57
#define ZP_OP_SET_VDM_REQ	0x48	/* max77705.h ; B0 l.180 */
#define ZP_OP_FACTORY_TEST	0x54	/* B0 l.174 */
#define ZP_OP_SET_ALTMODE	0x55	/* B0 l.177 */
#define ZP_OP_CTRL1_W		0x06	/* B0 l.176 */
#define ZP_VBUS_AUTO_OFF	0x00	/* FACTORY_TEST : VBUS du micrologiciel coupé (usbc.c:251-262) */
#define ZP_ALTMODE_SRC_VDM	0x03	/* SET_ALTMODE : Source_Capabilities et VDM (B0 l.208) */
#define ZP_MUIC_COM_USB		0x09	/* CTRL1 : D+/D- vers la PHY USB (B0 l.206) */
#define ZP_CC_SOURCE		2	/* CCStat : nous sommes la source */
#define ZP_VBUS_ESSAIS		10	/* B0 l.264-265 */
#define ZP_VBUS_REESSAI_MS	100
#define ZP_VBUS_RETOUR_MS	760	/* après un hard reset en source (pd.c:1232 ; B0 l.262) */
#define ZP_PDM_VBUS_OFF		0x18	/* PDMsg (B0 l.150-153) */
#define ZP_PDM_PRSWAP_SRCTOSWAP	0x1a
#define ZP_PDM_PRSWAP_SWAPTOSNK	0x1b
#define ZP_OP_GET_VDM_RESP	0x4b	/* B0 l.181 */
#define ZP_AUTOIBUS_AT_OFF	0x01	/* pd.c:459-460 : fw on, auto off */
#define ZP_AFC_9V		0x46	/* étude de la charge rapide, section 2 */
#define ZP_AFC_5V		0x08
#define ZP_REQ_TX_NG		0xfe	/* SRCCAP_REQUEST : pas envoyée, à refaire */
#define ZP_REQ_NOT_READY	0xff	/* (pd.c:173-198 ; B0 l.217-218) */

/* Réponse de CURRENT_SRCCAP (pd.c:825-829 ; B0 l.221-223) */
#define ZP_SRCCAP_SEL(v)	(((v) >> 3) & 7)
#define ZP_SRCCAP_NUM(v)	((v) & 7)
#define ZP_MAX_PDO		7

/* PDO de la norme USB PD : type 31:30 (0 = fixe), tension 19:10 par 50 mV,
 * courant 9:0 par 10 mA */
#define ZP_PDO_FIXE(p)	((((p) >> 30) & 3) == 0)
#define ZP_PDO_MV(p)	((int)(((p) >> 10) & 0x3ff) * 50)
#define ZP_PDO_MA(p)	((int)((p) & 0x3ff) * 10)

/* Valeurs de Samsung (mA, mV, mW), releves/06-live.dts */
#define ZP_USB_IN	475	/* current_group_12 (câbles 1, 4) l.16039 */
#define ZP_USB_CHG	550	/* l.16040 */
#define ZP_CDP_IN	1500	/* current_group_3 (câbles 5, 0x20) l.15985 */
#define ZP_CDP_CHG	1500
#define ZP_TA_IN	1800	/* default_input_current l.15966 */
#define ZP_TA_CHG	2100	/* default_charging_current l.15967 */
#define ZP_RP2_MA	1500	/* rp_current_rp2 l.15890 */
#define ZP_RP3_IN	3000	/* rp_current_rp3 l.15891 */
#define ZP_MAX_CHG	2350	/* max_charging_current l.15895 */
#define ZP_HV_IN	1650	/* current_group_4 (9V_TA, 6 à 8) l.15991 */
#define ZP_HV_CHG	2350	/* l.15992 */
#define ZP_PRE_HV_IN	500	/* pre_afc_input_current l.15905 */
#define ZP_HV_DUREE_MS	(3 * 3600 * 1000)	/* hv_charging_total_time l.15849 */
#define ZP_PD_MW	15000	/* pd_charging_charge_power l.15894 */
#define ZP_PD_MV_MAX	9000	/* max_input_voltage l.15907 */
#define ZP_PD_MA_MAX	3000	/* max_input_current l.15908 */
#define ZP_PD_MW_JEU	250	/* 5 V 3 A et 9 V 1,67 A : les mêmes 15 W (B0 l.1384-1390) */
#define ZP_T_RAPIDE	380	/* batterie, 0,1 °C : 9 V seulement en dessous (zchg AFC_TRY) */

/* Repli quand la source décroche (B0 l.236-246, 895-918) : 100 mA de moins
 * si le chargeur change 4 fois en 5 s, jusqu'à 500 mA ; sans contrat PD */
#define ZP_REPLI_MA	100
#define ZP_REPLI_EVTS	4
#define ZP_REPLI_FEN_MS	5000
#define ZP_REPLI_STABLE_MS 2000	/* après une nouvelle limite : le chargeur s'y pose */
#define ZP_SUR_MA	500
#define ZP_DONNE_CALME_MS 1000	/* après zp_donner : les changements du chargeur sont les nôtres */

/* Resets du CCIC : 4 reprises par minute au plus, puis la prise est tenue
 * sûre une minute (B0 l.266-268, 1706-1745) */
#define ZP_REPRISES	4
#define ZP_REPRISE_FEN_MS 60000

#define ZP_PD_ESSAIS	3	/* demandes PD par branchement (B0 l.259) */
#define ZP_PD_RECUL_MS	60000	/* après un hard reset suivant notre demande (B0 l.261) */

#define ZP_TOUR_MS	2000	/* sans interruption seulement */
#define ZP_CMD_ESSAIS	150	/* 150 x 20 ms : 3 s (OPCODE_WAIT_TIMEOUT, max77705.h:507) */
#define ZP_CMD_MS	3000
#define ZP_NEVTS	16

/* Mode alterné DisplayPort (B0 l.74-84, 185-219 ; linux/usb/pd_vdo.h,
 * typec_dp.h de 7.3.7) */
#define ZP_VDM_ID		BIT(0)	/* VDM_INT : Discover Identity */
#define ZP_VDM_SVIDS		BIT(1)
#define ZP_VDM_MODES		BIT(2)
#define ZP_VDM_ENTER		BIT(3)
#define ZP_PD_DP_ATTENTION	BIT(4)	/* PD_INT */
#define ZP_PD_DP_CONFIGURE	BIT(3)
#define ZP_PD_DP_STATUS		BIT(2)
#define ZP_PD_DFP		BIT(7)	/* PD_STATUS1 : nous sommes DFP */
#define ZP_R_IDENTITE		0x01	/* sélecteurs de GET_VDM_RESP (max77705.h l.589-596) */
#define ZP_R_SVIDS		0x02
#define ZP_R_MODES		0x03
#define ZP_R_ENTREE		0x04
#define ZP_R_ATTENTION		0x06
#define ZP_R_DP_ETAT		0x10
#define ZP_R_DP_CONF		0x11
#define ZP_VDM_REP_LEN		30	/* sélecteur, en-tête PD (2), en-tête VDM, VDO */
#define ZP_VDM_REP_HDR		3
#define ZP_VDM_REP_VDO		7
#define ZP_SID_PD		0xff00	/* USB_SID_PD, pd_vdo.h l.514 */
#define ZP_SID_DP		0xff01	/* USB_TYPEC_DP_SID, typec_dp.h l.8 */
#define ZP_VDM_HDR(svid, pos, cmd)	(((u32)(svid) << 16) | BIT(15) | ((pos) << 8) | (cmd))
#define ZP_REQ_IDENTITE		ZP_VDM_HDR(ZP_SID_PD, 0, 1)	/* CMD_DISCOVER_IDENT */
#define ZP_REQ_ENTREE_DP	ZP_VDM_HDR(ZP_SID_DP, 1, 4)	/* CMD_ENTER_MODE */
#define ZP_REQ_CONF_DP		ZP_VDM_HDR(ZP_SID_DP, 1, 0x11)	/* DP_CMD_CONFIGURE */
#define ZP_REQ_OCTET(n)		((n) | (1 << 3))	/* nombre d'objets, type ACK (B0 l.200) */
#define ZP_CONF_UFP_D		(2 | BIT(2))	/* UFP_U en UFP_D, signalisation DP 1.3 (B0 l.205) */
#define ZP_CMDT(vdo)		(((vdo) >> 6) & 3)	/* PD_VDO_CMDT ; 2 = NAK */
#define ZP_VID(vdo)		((vdo) >> 16)
#define ZP_CAP_UFP_D(cap)	((cap) & 1)	/* DP_CAP_CAPABILITY : UFP_D, ou les deux */
#define ZP_CAP_BROCHES(cap)	(((cap) & BIT(6)) ? ((cap) >> 16) & 0xff : ((cap) >> 8) & 0xff)
#define ZP_ETAT_CON_UFP_D	BIT(1)	/* DP_STATUS_CON_UFP_D */
#define ZP_ETAT_HPD		BIT(7)	/* DP_STATUS_HPD_STATE */
#define ZP_ETAT_IRQ_HPD		BIT(8)	/* DP_STATUS_IRQ_HPD */
#define ZP_BROCHE_C		BIT(2)	/* DP_PIN_ASSIGN_C */
#define ZP_BROCHE_D		BIT(3)
#define ZP_BROCHE_E		BIT(4)
#define ZP_BROCHE_F		BIT(5)
/* le contrat, kernel/beyond1lte/dp/zdp-port-b1lte.h (mêmes valeurs, vérifié
 * par scripts/test-prise-b1lte.sh) */
#define ZP_DP_CONFIGURE		BIT(0)
#define ZP_DP_HPD		BIT(1)
#define ZP_DP_HPD_IRQ		BIT(2)
#define ZP_DP_QUATRE_VOIES	BIT(3)

#define ZP_CHARGEUR	"max77705-charger"
#define ZP_ZONE_BAT	"sonde-bat-thermal"

static char *mode = "dry";
module_param(mode, charp, 0444);
MODULE_PARM_DESC(mode, "dry (défaut : aucune commande envoyée, rien donné au chargeur, tout journalisé) ou reel");

static bool rapide;
module_param(rapide, bool, 0444);
MODULE_PARM_DESC(rapide, "charge rapide automatique, PD fixe 9 V ou AFC (0 par défaut : coupée)");

static bool hote;
module_param(hote, bool, 0444);
MODULE_PARM_DESC(hote, "rôle hôte : VBUS fourni par l'OTG du chargeur, rôle USB hôte (0 par défaut : coupé ; reel avec l'interruption seulement)");

/* dans max77705-chargeur-b1lte, s'il est chargé (symbol_get) */
int max77705_chargeur_b1lte_otg(bool on);

static bool dp;
module_param(dp, bool, 0444);
MODULE_PARM_DESC(dp, "mode alterné DisplayPort, échange VDM (0 par défaut : coupé ; reel avec l'interruption seulement)");

/* le contrat avec le lien DP (zdp-port-b1lte.h) */
static BLOCKING_NOTIFIER_HEAD(zp_dp_chaine);
static unsigned long zp_dp_etat;

/* Un évènement, tel que le fil de l'interruption l'a vu (B0 l.285-297) */
struct zp_ev {
	u8 uic, cc, pd, vdm, pdmsg, sysmsg;
};

struct zp {
	struct device *dev;
	struct regmap *rm;
	struct power_supply *psy;
	struct delayed_work tour;
	struct delayed_work hv_fin;	/* 3 h de haute tension */
	struct delayed_work reprise;	/* après la minute tenue sûre */
	struct mutex lock;
	bool reel;
	/* interruption */
	int irq;
	bool irq_pret;
	struct completion cmd_fin;
	spinlock_t ev_verrou;
	struct zp_ev evs[ZP_NEVTS];
	unsigned int ev_tete, ev_n;
	bool ev_perdu;
	u8 masques[ZP_NMASQUES];	/* relus après la pose */
	/* resets du CCIC */
	unsigned int reprises;
	unsigned long reprise_debut;
	bool tenue;			/* tenue sûre : 500 mA, pas de 9 V */
	/* dernier état lu */
	bool lu;
	unsigned int cc0, bc, pd1, s1;
	/* contrat PD (lu par CURRENT_SRCCAP) */
	bool pd, offres_lues;
	u32 pdo[ZP_MAX_PDO];
	unsigned int npdo, sel, demande, pd_essais;
	unsigned long pd_recul;
	/* 9 V obtenu par l'AFC ; la haute tension est zp_hv (AFC, ou contrat
	 * PD sur une offre fixe au-dessus de 5 V) */
	bool afc9, montee_faite;
	bool hv_compte;			/* les 3 h de haute tension comptent */
	int vise_mv;
	/* ce qui est publié */
	bool online;
	int usb_type, in_ma, chg_ma;
	/* repli */
	int plafond_ma;			/* 0 : la source n'a jamais décroché */
	unsigned int repli_evts;
	unsigned long repli_debut, repli_stable;
	atomic_t chg_evts;
	struct notifier_block nb;
	/* ce qui a été donné au chargeur (ou simulé) */
	int donne_in, donne_chg, donne_mv;
	unsigned long donne_t;		/* jiffies du dernier changement donné au chargeur */
	/* rôle hôte */
	struct delayed_work vbus;
	struct usb_role_switch *role;
	bool vbus_on, hote_dit, hote_role, source_vue;
	unsigned int vbus_essais;
	/* mode alterné DisplayPort, oublié au débranchement */
	u8 vdm_attente, pd_dp_attente;
	bool dp_demande, dp_svid, dp_entre, dp_conf, dp_hpd;
	u8 dp_broches, dp_broche;
	u16 dp_vid, dp_pid;
	unsigned int cmds;		/* commandes envoyées (reel) ou simulées (dry) */
};

/* Lecture : états, interruptions, masques, réponse */
static const struct regmap_range zp_lisibles[] = {
	regmap_reg_range(ZP_HW_REV, ZP_VDM_INT_M),
	regmap_reg_range(ZP_OP_READ, ZP_OP_READ_END),
};
static const struct regmap_access_table zp_lecture = {
	.yes_ranges = zp_lisibles,
	.n_yes_ranges = ARRAY_SIZE(zp_lisibles),
};
/* Écriture : les masques et la boîte aux lettres seulement (B0 l.377-382) */
static const struct regmap_range zp_ecrivables[] = {
	regmap_reg_range(ZP_UIC_INT_M, ZP_VDM_INT_M),
	regmap_reg_range(ZP_OP_WRITE, ZP_OP_WRITE_END),
};
static const struct regmap_access_table zp_ecriture = {
	.yes_ranges = zp_ecrivables,
	.n_yes_ranges = ARRAY_SIZE(zp_ecrivables),
};
static const struct regmap_config zp_regmap = {
	.name = "max77705-prise",
	.reg_bits = 8,
	.val_bits = 8,
	.max_register = ZP_OP_READ_END,
	.rd_table = &zp_lecture,
	.wr_table = &zp_ecriture,
	.cache_type = REGCACHE_NONE,
};

/* Offre acceptable : fixe, 5 à 9 V */
static bool zp_pdo_ok(u32 p)
{
	return ZP_PDO_FIXE(p) && ZP_PDO_MV(p) >= 5000 && ZP_PDO_MV(p) <= ZP_PD_MV_MAX;
}

/* Courant d'entrée pour une offre : son courant, borné à 15 W et 3 A ; 0
 * pour une offre à 0 mV (une source hostile ou défaillante : jamais de
 * division par zéro ; revue du shell 11, R13-1) */
static int zp_pdo_in_ma(u32 p)
{
	if (ZP_PDO_MV(p) == 0)
		return 0;
	return min3(ZP_PDO_MA(p), ZP_PD_MW * 1000 / ZP_PDO_MV(p), ZP_PD_MA_MAX);
}

static u32 zp_le32(const u8 *b)
{
	return b[0] | b[1] << 8 | b[2] << 16 | (u32)b[3] << 24;
}

static void zp_mets32(u8 *b, u32 v)
{
	b[0] = v;
	b[1] = v >> 8;
	b[2] = v >> 16;
	b[3] = v >> 24;
}

/*
 * Commandes permises, données vérifiées ; tout le reste est refusé avant
 * d'atteindre la puce (B0 l.398-452).
 */
static bool zp_permis(struct zp *p, u8 op, const u8 *d, size_t n)
{
	switch (op) {
	case ZP_OP_FW_AUTOIBUS:
		return n == 1 && d[0] == ZP_AUTOIBUS_AT_OFF;
	case ZP_OP_CURRENT_SRCCAP:
		return n == 0;
	case ZP_OP_SRCCAP_REQUEST:
		return n == 1 && d[0] >= 1 && d[0] <= p->npdo && zp_pdo_ok(p->pdo[d[0] - 1]);
	case ZP_OP_AFC:
		return n == 1 && (d[0] == ZP_AFC_9V || d[0] == ZP_AFC_5V) &&
		       ZP_CHGTYP(p->bc) == ZP_DCP && !p->pd;
	case ZP_OP_FACTORY_TEST:
		return hote && n == 1 && d[0] == ZP_VBUS_AUTO_OFF;
	case ZP_OP_SET_ALTMODE:
		return hote && n == 1 && d[0] == ZP_ALTMODE_SRC_VDM;
	case ZP_OP_CTRL1_W:
		return hote && n == 1 && d[0] == ZP_MUIC_COM_USB;
	case ZP_OP_GET_VDM_RESP:
		return dp && n == 1 && d[0] >= ZP_R_IDENTITE && d[0] <= ZP_R_DP_CONF;
	case ZP_OP_SET_VDM_REQ:
		/* trois requêtes, fixées (B0 l.428-440) : identité, entrée en mode
		 * DP, configuration avec une seule affectation de broches C à F */
		if (!dp)
			return false;
		if (n == 5 && d[0] == ZP_REQ_OCTET(1))
			return zp_le32(&d[1]) == ZP_REQ_IDENTITE || zp_le32(&d[1]) == ZP_REQ_ENTREE_DP;
		return n == 9 && d[0] == ZP_REQ_OCTET(2) && zp_le32(&d[1]) == ZP_REQ_CONF_DP &&
		       d[5] == ZP_CONF_UFP_D && d[6] >= ZP_BROCHE_C && d[6] <= ZP_BROCHE_F &&
		       !(d[6] & (d[6] - 1)) && !d[7] && !d[8];
	default:
		return false;
	}
}

/* La réponse : par l'interruption (le fil voit APCmdRes), sinon en
 * interrogeant UIC_INT (avant la demande de l'interruption, ou sans elle) */
static int zp_attendre(struct zp *p)
{
	unsigned int v, i;

	if (p->irq_pret)
		return wait_for_completion_timeout(&p->cmd_fin, msecs_to_jiffies(ZP_CMD_MS)) ? 0 : -ETIMEDOUT;
	for (i = 0; i < ZP_CMD_ESSAIS; i++) {
		if (!regmap_read(p->rm, ZP_UIC_INT, &v) && (v & ZP_APCMDRES))
			return 0;
		msleep(20);
	}
	return -ETIMEDOUT;
}

/*
 * Une commande de la boîte aux lettres (usbc.c:1883-1960 ; B0 l.480-547) :
 * [opcode, données] écrits à 0x21, 0x41 écrit, attente de la réponse, écho
 * et réponse lus à 0x51. Sans interruption, UIC_INT est lu d'abord (efface
 * une ancienne réponse). En dry : « SIMULE », rien d'écrit, -EAGAIN.
 */
static int zp_cmd(struct zp *p, u8 op, const u8 *d, size_t n, u8 *rep, size_t rn, const char *pourquoi)
{
	u8 buf[1 + ZP_OP_LEN];
	unsigned int v;
	int r;

	if (n > ZP_OP_LEN - 1 || rn > ZP_OP_LEN)
		return -EMSGSIZE;
	if (!zp_permis(p, op, d, n)) {
		dev_err(p->dev, "commande 0x%02x refusée (%s)\n", op, pourquoi);
		return -EPERM;
	}
	p->cmds++;
	if (!p->reel) {
		dev_info(p->dev, "SIMULE 0x25 commande 0x%02x %*ph (%s)\n", op, (int)n, d, pourquoi);
		return -EAGAIN;
	}
	buf[0] = op;
	if (n)
		memcpy(&buf[1], d, n);
	if (p->irq_pret)
		reinit_completion(&p->cmd_fin);
	r = (p->irq_pret ? 0 : regmap_read(p->rm, ZP_UIC_INT, &v)) ?:
	    regmap_bulk_write(p->rm, ZP_OP_WRITE, buf, n + 1) ?:
	    regmap_write(p->rm, ZP_OP_WRITE_END, 0);
	if (r) {
		dev_err(p->dev, "ECRIT 0x25 commande 0x%02x refusée (%d, %s)\n", op, r, pourquoi);
		return r;
	}
	r = zp_attendre(p);
	if (r) {
		dev_warn(p->dev, "commande 0x%02x : pas de réponse en 3 s (%s)\n", op, pourquoi);
		/* une réponse tardive terminerait l'attente de la suivante (B0 l.520-530) */
		if (p->irq_pret) {
			msleep(50);
			reinit_completion(&p->cmd_fin);
		}
		return r;
	}
	r = regmap_bulk_read(p->rm, ZP_OP_READ, buf, rn + 1);
	if (r)
		return r;
	if (buf[0] != op) {
		dev_warn(p->dev, "commande 0x%02x : écho 0x%02x\n", op, buf[0]);
		return -EIO;
	}
	if (rn)
		memcpy(rep, &buf[1], rn);
	dev_info(p->dev, "ECRIT 0x25 commande 0x%02x %*ph -> %*ph (%s)\n", op, (int)n, d, (int)rn, rep, pourquoi);
	return 0;
}

/* ---------- le chargeur du noyau ---------- */

static struct power_supply *zp_chargeur(void)
{
	return power_supply_get_by_name(ZP_CHARGEUR);
}

static bool zp_chargeur_la(void)
{
	struct power_supply *c = zp_chargeur();

	if (c)
		power_supply_put(c);
	return c;
}

/* Santé du chargeur : bonne, ou ses règles demandent moins (chaud, froid,
 * surtension, plafond en haute tension) ; absent ou illisible : pas bonne */
static bool zp_chargeur_bon(void)
{
	struct power_supply *c = zp_chargeur();
	union power_supply_propval v;
	bool bon;

	if (!c)
		return false;
	bon = !power_supply_get_property(c, POWER_SUPPLY_PROP_HEALTH, &v) &&
	      v.intval == POWER_SUPPLY_HEALTH_GOOD;
	power_supply_put(c);
	return bon;
}

/*
 * Donne au chargeur la ligne : entrée, charge (mA), tension de la source
 * (mV). Seulement ce qui change ; en dry, « SIMULE chargeur » et rien. Rend
 * -ENODEV sans le chargeur du noyau.
 */
static int zp_donner(struct zp *p, int in, int chg, int mv, const char *pourquoi)
{
	union power_supply_propval v;
	struct power_supply *c;
	int r = 0;

	if (in == p->donne_in && chg == p->donne_chg && mv == p->donne_mv)
		return 0;
	if (!p->reel) {
		dev_info(p->dev, "SIMULE chargeur : entrée %d mA, charge %d mA, source %d mV (%s)\n",
			 in, chg, mv, pourquoi);
		p->donne_in = in;
		p->donne_chg = chg;
		p->donne_mv = mv;
		return 0;
	}
	c = zp_chargeur();
	if (!c)
		return -ENODEV;
	/* la source d'abord : les règles de la haute tension la lisent */
	if (mv != p->donne_mv) {
		v.intval = mv * 1000;
		r = power_supply_set_property(c, POWER_SUPPLY_PROP_VOLTAGE_MAX, &v);
	}
	if (!r && in != p->donne_in) {
		v.intval = in * 1000;
		r = power_supply_set_property(c, POWER_SUPPLY_PROP_INPUT_CURRENT_LIMIT, &v);
	}
	if (!r && chg != p->donne_chg) {
		v.intval = chg * 1000;
		r = power_supply_set_property(c, POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT, &v);
	}
	power_supply_put(c);
	if (r) {
		dev_err(p->dev, "chargeur : ligne %d / %d mA, %d mV refusée (%d, %s)\n", in, chg, mv, r, pourquoi);
		p->donne_in = p->donne_chg = p->donne_mv = -1;	/* redonner au prochain tour */
		return r;
	}
	dev_info(p->dev, "chargeur : entrée %d mA, charge %d mA, source %d mV (%s)\n", in, chg, mv, pourquoi);
	WRITE_ONCE(p->donne_t, jiffies);
	p->donne_in = in;
	p->donne_chg = chg;
	p->donne_mv = mv;
	return 0;
}

/* ---------- PD ---------- */

/* Le contrat PD : liste des offres et offre en cours (pd.c:825-829) */
static int zp_lire_offres(struct zp *p)
{
	u8 rep[1 + 4 * ZP_MAX_PDO];
	unsigned int i, n;
	int r;

	r = zp_cmd(p, ZP_OP_CURRENT_SRCCAP, NULL, 0, rep, sizeof(rep), "contrat PD : offres de la source");
	if (r)
		return r;
	n = min_t(unsigned int, ZP_SRCCAP_NUM(rep[0]), ZP_MAX_PDO);
	for (i = 0; i < n; i++)
		p->pdo[i] = rep[1 + 4 * i] | rep[2 + 4 * i] << 8 | rep[3 + 4 * i] << 16 | (u32)rep[4 + 4 * i] << 24;
	p->npdo = n;
	p->sel = ZP_SRCCAP_SEL(rep[0]);
	if (p->sel > n)
		p->sel = 0;
	for (i = 0; i < n; i++)
		dev_info(p->dev, "offre %u%s : 0x%08x, %s %d mV %d mA\n", i + 1, i + 1 == p->sel ? " (en cours)" : "",
			 p->pdo[i], ZP_PDO_FIXE(p->pdo[i]) ? "fixe" : "autre", ZP_PDO_MV(p->pdo[i]), ZP_PDO_MA(p->pdo[i]));
	return 0;
}

/* La meilleure offre fixe jusqu'à mv, à 15 W au plus ; à égalité, la plus
 * haute tension (moins de courant dans le câble ; B0 l.1370-1397) */
static unsigned int zp_meilleure(struct zp *p, int mv_max)
{
	unsigned int i, best = 0;
	int best_mw = 0, best_mv = 0;

	for (i = 0; i < p->npdo; i++) {
		u32 o = p->pdo[i];
		int mv, mw;

		if (!zp_pdo_ok(o) || ZP_PDO_MV(o) > mv_max)
			continue;
		mv = ZP_PDO_MV(o);
		mw = mv * zp_pdo_in_ma(o) / 1000;
		if (mw > best_mw + ZP_PD_MW_JEU || (mw + ZP_PD_MW_JEU >= best_mw && mv > best_mv)) {
			best_mw = max(mw, best_mw);
			best_mv = mv;
			best = i + 1;
		}
	}
	return best;
}

/* L'offre en cours, si elle est acceptable : fixe ET de 5 à 9 V (revue du
 * shell 11, R13-1 : une offre en cours à 0 mV ou à 20 V, annoncée par une
 * source hostile, n'est jamais prise ; le courant de Rp reste) */
static bool zp_sel_fixe(struct zp *p)
{
	return p->pd && p->sel && p->sel <= p->npdo && zp_pdo_ok(p->pdo[p->sel - 1]);
}

/* Haute tension : contrat PD au-dessus de 5 V, ou 9 V de l'AFC */
static bool zp_hv(struct zp *p)
{
	if (zp_sel_fixe(p))
		return ZP_PDO_MV(p->pdo[p->sel - 1]) > 5000;
	return !p->pd && p->afc9;
}

/* ---------- la source ---------- */

/*
 * Le choix de Samsung pour la source vue (06-charge.md, 11.2). Rend online,
 * le type et les deux courants (mA).
 */
static void zp_choix(struct zp *p, bool *online, int *type, int *in, int *chg)
{
	bool puits = ZP_CCSTAT(p->cc0) == ZP_CC_PUITS;
	unsigned int rp = ZP_CCISTAT(p->cc0);

	*online = false;
	*type = POWER_SUPPLY_USB_TYPE_UNKNOWN;
	*in = 0;
	*chg = 0;
	switch (ZP_CHGTYP(p->bc)) {
	case 1:
		*type = POWER_SUPPLY_USB_TYPE_SDP;
		*in = ZP_USB_IN;
		*chg = ZP_USB_CHG;
		break;
	case 2:
		*type = POWER_SUPPLY_USB_TYPE_CDP;
		*in = ZP_CDP_IN;
		*chg = ZP_CDP_CHG;
		break;
	case 3:
		*type = POWER_SUPPLY_USB_TYPE_DCP;
		*in = ZP_TA_IN;
		*chg = ZP_TA_CHG;
		break;
	default:
		if (!puits)
			return;		/* rien de branché, ou nous sommes la source */
		*type = POWER_SUPPLY_USB_TYPE_C;
		*in = ZP_USB_IN;
		*chg = ZP_USB_CHG;
		break;
	}
	*online = true;
	if (puits && rp == ZP_RP_3A) {
		*in = ZP_RP3_IN;
		*chg = ZP_MAX_CHG;
	} else if (puits && rp == ZP_RP_1_5A) {
		*in = ZP_RP2_MA;
		*chg = ZP_RP2_MA;
	}
	if (p->afc9 && !p->pd) {	/* AFC 9 V : câble 9V_TA */
		*in = ZP_HV_IN;
		*chg = ZP_HV_CHG;
	}
	if (puits && (p->pd1 & ZP_PSRDY)) {
		*type = POWER_SUPPLY_USB_TYPE_PD;
		if (zp_sel_fixe(p)) {
			*in = zp_pdo_in_ma(p->pdo[p->sel - 1]);
			*chg = ZP_MAX_CHG;
		}
	}
	/* sans contrat PD, la source qui a décroché garde son plafond */
	if (p->plafond_ma && !(p->pd1 & ZP_PSRDY))
		*in = min(*in, p->plafond_ma);
	if (p->tenue)
		*in = min(*in, ZP_SUR_MA);
}

/* VBADC : seules les plages citées (étude de la charge rapide, section 2,
 * d'après max77705-muic.h l.49-59) : 2 = 4,5 à 5,5 V ; 5, 6, 7 = 7,5 à
 * 8,5, 8,5 à 9,5, 9,5 à 10,5 V. Le milieu de la plage ; sinon -ENODATA. */
static int zp_vbadc_uv(unsigned int code, int *uv)
{
	switch (code) {
	case 2: *uv = 5000000; return 0;
	case 5: *uv = 8000000; return 0;
	case 6: *uv = 9000000; return 0;
	case 7: *uv = 10000000; return 0;
	default: return -ENODATA;
	}
}

static int zp_lire(struct zp *p)
{
	unsigned int cc0, bc, pd1, s1;
	int r;

	r = regmap_read(p->rm, ZP_CC_STATUS0, &cc0) ?: regmap_read(p->rm, ZP_BC_STATUS, &bc) ?:
	    regmap_read(p->rm, ZP_PD_STATUS1, &pd1) ?: regmap_read(p->rm, ZP_STATUS1, &s1);
	if (r)
		return r;
	p->cc0 = cc0;
	p->bc = bc;
	p->pd1 = pd1;
	p->s1 = s1;
	p->lu = true;
	return 0;
}

static const char *const zp_nom_type[] = {
	[POWER_SUPPLY_USB_TYPE_UNKNOWN] = "aucune",
	[POWER_SUPPLY_USB_TYPE_SDP] = "SDP",
	[POWER_SUPPLY_USB_TYPE_DCP] = "DCP",
	[POWER_SUPPLY_USB_TYPE_CDP] = "CDP",
	[POWER_SUPPLY_USB_TYPE_C] = "Type-C",
	[POWER_SUPPLY_USB_TYPE_PD] = "PD",
};

static const char *zp_nom(int t)
{
	return t >= 0 && t < (int)ARRAY_SIZE(zp_nom_type) && zp_nom_type[t] ? zp_nom_type[t] : "?";
}

static void zp_dp_avertir(struct zp *p, bool irq);
static void zp_vbus_couper(struct zp *p, const char *pourquoi);

/* Débranché : contrat, offres, 9 V, repli, mode DP oubliés ; le recul PD reste */
static void zp_oublier(struct zp *p)
{
	if (p->dp_entre)
		dev_info(p->dev, "DisplayPort : partenaire parti\n");
	p->vdm_attente = p->pd_dp_attente = 0;
	p->dp_demande = p->dp_svid = p->dp_entre = p->dp_conf = p->dp_hpd = false;
	p->dp_broches = p->dp_broche = 0;
	p->dp_vid = p->dp_pid = 0;
	zp_dp_avertir(p, false);
	if (p->hv_compte)
		cancel_delayed_work(&p->hv_fin);
	p->hv_compte = false;
	p->pd = false;
	p->npdo = 0;
	p->sel = 0;
	p->demande = 0;
	p->pd_essais = 0;
	p->afc9 = false;
	p->montee_faite = false;
	p->vise_mv = 5000;
	p->offres_lues = false;
	p->plafond_ma = 0;
	p->repli_evts = 0;
}

/* À appeler sous le verrou : relit, suit le contrat PD, publie ; vrai si
 * ce qui est publié a changé */
static bool zp_maj(struct zp *p)
{
	bool online;
	int type, in, chg;

	if (zp_lire(p)) {
		dev_err_ratelimited(p->dev, "lecture de la prise impossible\n");
		return false;
	}
	if (ZP_CCSTAT(p->cc0) != ZP_CC_PUITS && ZP_CHGTYP(p->bc) == 0) {
		zp_oublier(p);
	} else if (!(p->pd1 & ZP_PSRDY)) {
		p->pd = false;
		p->offres_lues = false;
	} else if (!p->offres_lues && ZP_CCSTAT(p->cc0) == ZP_CC_PUITS) {
		/* contrat PD nouveau (PSRDY ; pd.c:1492-1550) : les offres, une
		 * fois par contrat (en dry : une commande SIMULE, pas une par tour) */
		p->offres_lues = true;
		p->pd = !zp_lire_offres(p);
		if (p->pd && p->demande && p->demande == p->sel)
			dev_info(p->dev, "contrat : offre %u, %d mV\n", p->sel, ZP_PDO_MV(p->pdo[p->sel - 1]));
		p->demande = 0;
	}
	zp_choix(p, &online, &type, &in, &chg);
	if (online == p->online && type == p->usb_type && in == p->in_ma && chg == p->chg_ma)
		return false;
	dev_info(p->dev, "prise : %s, %s, Rp %u, BC %u/%u, PD %s, VBADC %u, CC%u%s : entrée %d mA, charge %d mA (Samsung)\n",
		 online ? "source branchée" : "rien", zp_nom(type), ZP_CCISTAT(p->cc0), ZP_CHGTYP(p->bc),
		 ZP_PRCHGTYP(p->bc), p->pd1 & ZP_PSRDY ? "prêt" : "non", ZP_VBADC(p->s1), ZP_CCPINSTAT(p->cc0),
		 zp_hv(p) ? ", haute tension" : "", in, chg);
	if (online != p->online)
		p->repli_stable = jiffies + msecs_to_jiffies(ZP_REPLI_STABLE_MS);
	p->online = online;
	p->usb_type = type;
	p->in_ma = in;
	p->chg_ma = chg;
	return true;
}

/* La tension de la source pour le chargeur (mV) */
static int zp_source_mv(struct zp *p)
{
	if (zp_sel_fixe(p))
		return ZP_PDO_MV(p->pdo[p->sel - 1]);
	return !p->pd && p->afc9 ? 9000 : 5000;
}

/* ---------- haute tension ---------- */

/*
 * Tension visée : 9 V ou 5 V. PD : la meilleure offre fixe jusqu'à cette
 * tension ; DCP sans PD : AFC. Montée dans l'ordre prouvé en séance : entrée
 * du chargeur à 500 mA d'abord, puis la demande, puis la ligne de la haute
 * tension (pour l'AFC ici, pour le PD au contrat suivant).
 */
static int zp_viser(struct zp *p, int mv)
{
	u8 d, rep[2];
	unsigned int best;
	int r;

	if (mv != 5000 && mv != 9000)
		return -EINVAL;
	if (!p->online)
		return -ENODEV;
	if (mv == 9000 && p->tenue)
		return -EPERM;
	if (mv == 9000 && p->reel && !zp_chargeur_la())
		return -ENODEV;		/* sans le chargeur du noyau, jamais de 9 V */
	if (p->pd) {
		best = zp_meilleure(p, mv);
		if (!best)
			return -ENOENT;
		if (best == p->sel) {
			p->vise_mv = mv;
			return 0;
		}
		if (mv == 9000 && (p->pd_essais >= ZP_PD_ESSAIS || time_before(jiffies, p->pd_recul)))
			return -EAGAIN;
		/* l'ordre prouvé en séance pour l'AFC, gardé pour le PD : 500 mA
		 * avant de monter (B0 : le plus petit des deux contrats) */
		if (ZP_PDO_MV(p->pdo[best - 1]) > zp_source_mv(p))
			zp_donner(p, min3(p->in_ma, zp_pdo_in_ma(p->pdo[best - 1]), ZP_PRE_HV_IN), p->chg_ma,
				  zp_source_mv(p), "avant la demande PD");
		d = best;
		if (mv == 9000)
			p->pd_essais++;
		r = zp_cmd(p, ZP_OP_SRCCAP_REQUEST, &d, 1, rep, 1,
			   mv == 9000 ? "demande PD jusqu'à 9 V, 15 W" : "demande PD 5 V");
		if (r == -EAGAIN && !p->reel)
			return 0;	/* dry : simulée */
		if (r)
			return r;
		if (rep[0] == ZP_REQ_TX_NG || rep[0] == ZP_REQ_NOT_READY)
			return -EAGAIN;	/* pas envoyée : à redemander */
		if (rep[0])
			return -EIO;
		p->vise_mv = mv;
		p->demande = best;
		p->pd = false;		/* relire le contrat au prochain PSRDY */
		p->offres_lues = false;
		return 0;
	}
	if (ZP_CHGTYP(p->bc) != ZP_DCP)
		return -EOPNOTSUPP;	/* ni PD ni chargeur dédié : 5 V seulement */
	if (mv == 9000)
		zp_donner(p, ZP_PRE_HV_IN, p->chg_ma, 5000, "avant la demande AFC (pre_afc_input_current)");
	d = mv == 9000 ? ZP_AFC_9V : ZP_AFC_5V;
	r = zp_cmd(p, ZP_OP_AFC, &d, 1, rep, 2, mv == 9000 ? "AFC 9 V" : "AFC 5 V");
	if (r == -EAGAIN && !p->reel)
		return 0;
	if (r)
		return r;
	/* résultat rep[0] = 0 exigé ; VBADC de la réponse, ou de USBC_STATUS1
	 * s'il y vaut 0 (comme Samsung, étude section 2) ; 9 V si 5 à 7 */
	if (!rep[1]) {
		unsigned int s1;

		if (!regmap_read(p->rm, ZP_STATUS1, &s1))
			rep[1] = ZP_VBADC(s1);
	}
	p->afc9 = mv == 9000 && !rep[0] && rep[1] >= 5 && rep[1] <= 7;
	dev_info(p->dev, "AFC %d V : résultat %u, VBADC %u : %s\n", mv / 1000, rep[0], rep[1],
		 p->afc9 ? "9 V" : "5 V");
	p->vise_mv = p->afc9 ? 9000 : 5000;
	if (mv == 9000 && !p->afc9) {
		/* pas reconnu comme 9 V, mais la tension a monté : 5 V redemandé
		 * (zchg : afc_5v « vbadc sans succes ») */
		if (rep[1] >= 5) {
			d = ZP_AFC_5V;
			zp_cmd(p, ZP_OP_AFC, &d, 1, rep, 2, "AFC 5 V, après un 9 V non reconnu");
		}
		return -EIO;
	}
	return 0;
}

/* Les 3 h de haute tension : comptent dès que la haute tension est là,
 * annulées dès qu'elle n'y est plus */
static void zp_compter_hv(struct zp *p)
{
	if (zp_hv(p) && !p->hv_compte) {
		p->hv_compte = true;
		mod_delayed_work(system_percpu_wq, &p->hv_fin, msecs_to_jiffies(ZP_HV_DUREE_MS));
	} else if (!zp_hv(p) && p->hv_compte) {
		p->hv_compte = false;
		cancel_delayed_work(&p->hv_fin);
	}
}

/* Après une demande : relire, publier, donner la nouvelle ligne au chargeur */
static void zp_apres(struct zp *p, const char *pourquoi)
{
	zp_maj(p);
	if (p->online)
		zp_donner(p, p->in_ma, p->chg_ma, zp_source_mv(p), pourquoi);
	zp_compter_hv(p);
}

static bool zp_batterie_froide_assez(int *t)
{
	struct thermal_zone_device *tz = thermal_zone_get_zone_by_name(ZP_ZONE_BAT);
	int m;

	if (IS_ERR(tz) || thermal_zone_get_temp(tz, &m))
		return false;
	*t = m / 100;
	return *t < ZP_T_RAPIDE;
}

/* La montée automatique (rapide=1), une fois par branchement */
static void zp_rapide(struct zp *p)
{
	bool possible;
	int t = 0, r;

	if (!rapide || !p->online || zp_hv(p) || p->montee_faite || p->tenue)
		return;
	possible = p->pd ? zp_meilleure(p, 9000) && ZP_PDO_MV(p->pdo[zp_meilleure(p, 9000) - 1]) > 5000
			 : ZP_CHGTYP(p->bc) == ZP_DCP && !(p->pd1 & ZP_PSRDY);
	if (!possible)
		return;
	p->montee_faite = true;
	if (!zp_batterie_froide_assez(&t)) {
		dev_info(p->dev, "charge rapide : non tentée, batterie %d (0,1 °C) ou sonde illisible\n", t);
		return;
	}
	if (!zp_chargeur_bon()) {
		dev_info(p->dev, "charge rapide : non tentée, chargeur absent ou pas en bonne santé\n");
		return;
	}
	r = zp_viser(p, 9000);
	dev_info(p->dev, "charge rapide : %s (%d)\n", r ? "refusée" : p->reel ? "demandée" : "simulée", r);
	zp_apres(p, "charge rapide");
}

/* Retour à 5 V : le chargeur n'est plus en bonne santé */
static void zp_garde(struct zp *p)
{
	if (!zp_hv(p) || zp_chargeur_bon())
		return;
	dev_warn(p->dev, "chargeur pas en bonne santé (ses règles) : retour à 5 V\n");
	zp_viser(p, 5000);
	zp_apres(p, "retour à 5 V, règle du chargeur");
}

static void zp_hv_fin(struct work_struct *w)
{
	struct zp *p = container_of(to_delayed_work(w), struct zp, hv_fin);

	mutex_lock(&p->lock);
	if (zp_hv(p)) {
		dev_info(p->dev, "3 h en haute tension (hv_charging_total_time) : retour à 5 V jusqu'au débranchement\n");
		zp_viser(p, 5000);
		zp_apres(p, "3 h de haute tension");
	}
	mutex_unlock(&p->lock);
	power_supply_changed(p->psy);
}

/* ---------- repli ---------- */

/* Le chargeur change (ses interruptions CHGIN, ses règles) : compté ; 4
 * fois en 5 s sans contrat PD, la source décroche (B0 l.895-918) */
static void zp_repli(struct zp *p)
{
	unsigned int n = atomic_xchg(&p->chg_evts, 0);

	if (!n || !p->online || (p->pd1 & ZP_PSRDY) || p->in_ma <= ZP_SUR_MA ||
	    time_before(jiffies, p->repli_stable))
		return;
	if (!p->repli_evts || time_after(jiffies, p->repli_debut + msecs_to_jiffies(ZP_REPLI_FEN_MS))) {
		p->repli_debut = jiffies;
		p->repli_evts = 0;
	}
	p->repli_evts += n;
	if (p->repli_evts < ZP_REPLI_EVTS)
		return;
	p->plafond_ma = max(p->in_ma - ZP_REPLI_MA, ZP_SUR_MA);
	p->repli_evts = 0;
	p->repli_stable = jiffies + msecs_to_jiffies(ZP_REPLI_STABLE_MS);
	dev_info(p->dev, "la source décroche à %d mA : entrée plafonnée à %d mA jusqu'au débranchement\n",
		 p->in_ma, p->plafond_ma);
}

static int zp_notif(struct notifier_block *nb, unsigned long evt, void *data)
{
	struct zp *p = container_of(nb, struct zp, nb);
	struct power_supply *psy = data;

	if (evt != PSY_EVENT_PROP_CHANGED || !psy || !psy->desc || !psy->desc->name ||
	    strcmp(psy->desc->name, ZP_CHARGEUR))
		return NOTIFY_DONE;
	/* nos propres écritures (zp_donner : jusqu'à trois propriétés, chacune
	 * un changement, notifié plus tard par le cœur) ne sont pas des
	 * décrochages de la source (revue du shell 11, R13-7) */
	if (time_before(jiffies, READ_ONCE(p->donne_t) + msecs_to_jiffies(ZP_DONNE_CALME_MS)))
		return NOTIFY_OK;
	atomic_inc(&p->chg_evts);
	mod_delayed_work(system_percpu_wq, &p->tour, 0);
	return NOTIFY_OK;
}

/* ---------- interruption, resets du CCIC ---------- */

/* Masques, puis FW_AUTOIBUS : à la sonde et après un reset (usbc.c:2870-2925) */
static int zp_init_puce(struct zp *p)
{
	int r;
	u8 d = ZP_AUTOIBUS_AT_OFF;

	if (p->irq) {
		if (!p->reel) {
			dev_info(p->dev, "SIMULE 0x25 masques 0x0e-0x11 <- %*ph\n", ZP_NMASQUES, zp_masques);
		} else {
			r = regmap_bulk_write(p->rm, ZP_UIC_INT_M, zp_masques, ZP_NMASQUES) ?:
			    regmap_bulk_read(p->rm, ZP_UIC_INT_M, p->masques, ZP_NMASQUES);
			if (r)
				return r;
			dev_info(p->dev, "ECRIT 0x25 masques 0x0e-0x11 <- %*ph, relus %*ph\n",
				 ZP_NMASQUES, zp_masques, ZP_NMASQUES, p->masques);
		}
	}
	r = zp_cmd(p, ZP_OP_FW_AUTOIBUS, &d, 1, NULL, 0, "courant d'entrée réglé par le noyau seul");
	if (r && !(r == -EAGAIN && !p->reel))
		return r;
	/* le rôle hôte (B0 l.1650-1675) : VBUS du micrologiciel coupé, attache
	 * en source permise */
	if (hote && p->irq) {
		d = ZP_VBUS_AUTO_OFF;
		r = zp_cmd(p, ZP_OP_FACTORY_TEST, &d, 1, NULL, 0, "rôle hôte : VBUS du micrologiciel coupé");
		if (r && !(r == -EAGAIN && !p->reel))
			return r;
		d = ZP_ALTMODE_SRC_VDM;
		r = zp_cmd(p, ZP_OP_SET_ALTMODE, &d, 1, NULL, 0, "rôle hôte : attache en source permise");
		if (r && !(r == -EAGAIN && !p->reel))
			return r;
	}
	return 0;
}

static void zp_tenir(struct zp *p, const char *pourquoi)
{
	dev_err(p->dev, "%s : prise tenue sûre une minute (entrée %d mA, pas de haute tension)\n",
		pourquoi, ZP_SUR_MA);
	p->tenue = true;
	zp_oublier(p);
	mod_delayed_work(system_percpu_wq, &p->reprise, msecs_to_jiffies(ZP_REPRISE_FEN_MS));
}

/* Reset du CCIC (SYSMsg, ou masques changés) : tout est à refaire, 4 fois
 * par minute au plus (B0 l.1711-1745) */
static void zp_reprendre(struct zp *p, const char *quoi)
{
	if (!p->reprises || time_after(jiffies, p->reprise_debut + msecs_to_jiffies(ZP_REPRISE_FEN_MS))) {
		p->reprise_debut = jiffies;
		p->reprises = 0;
	}
	if (p->reprises >= ZP_REPRISES) {
		if (!p->tenue)
			zp_tenir(p, "CCIC remis à zéro trop souvent");
		return;
	}
	p->reprises++;
	dev_warn(p->dev, "CCIC : %s, réinitialisation\n", quoi);
	zp_oublier(p);		/* le micrologiciel a tout oublié */
	if (zp_init_puce(p)) {
		zp_tenir(p, "CCIC non réinitialisé");
		return;
	}
	if (p->tenue) {
		dev_info(p->dev, "CCIC réinitialisé : la prise reprend\n");
		p->tenue = false;
	}
}

static void zp_reprise(struct work_struct *w)
{
	struct zp *p = container_of(to_delayed_work(w), struct zp, reprise);

	mutex_lock(&p->lock);
	if (p->tenue)
		zp_reprendre(p, "après la minute tenue sûre");
	mutex_unlock(&p->lock);
	mod_delayed_work(system_percpu_wq, &p->tour, 0);
}

static bool zp_masques_perdus(struct zp *p)
{
	u8 m[ZP_NMASQUES];

	if (!p->irq_pret || regmap_bulk_read(p->rm, ZP_UIC_INT_M, m, ZP_NMASQUES) ||
	    !memcmp(m, p->masques, ZP_NMASQUES))
		return false;
	dev_warn(p->dev, "masques %*ph au lieu de %*ph\n", ZP_NMASQUES, m, ZP_NMASQUES, p->masques);
	return true;
}

/* Un évènement : SYSMsg et PDMsg (lus par le fil) */
static void zp_evenement(struct zp *p, const struct zp_ev *e)
{
	p->vdm_attente |= e->vdm & (ZP_VDM_ID | ZP_VDM_SVIDS | ZP_VDM_MODES | ZP_VDM_ENTER);
	p->pd_dp_attente |= e->pd & (ZP_PD_DP_STATUS | ZP_PD_DP_CONFIGURE | ZP_PD_DP_ATTENTION);
	if ((e->uic & ZP_SYSMSG) && (e->sysmsg == ZP_SYS_BOOT_WDT || e->sysmsg == ZP_SYS_BOOT_POR))
		zp_reprendre(p, e->sysmsg == ZP_SYS_BOOT_WDT ? "reset du chien de garde" : "reset à la mise sous tension");
	if (!(e->pd & ZP_PD_PDMSG))
		return;
	switch (e->pdmsg) {
	case ZP_PDM_REJECT:
	case ZP_PDM_NOT_SUPPORTED:
		if (p->demande) {
			dev_info(p->dev, "demande de l'offre %u refusée par la source\n", p->demande);
			p->demande = 0;
			p->vise_mv = zp_source_mv(p);
		}
		break;
	case ZP_PDM_VBUS_OFF:
	case ZP_PDM_PRSWAP_SRCTOSWAP:
	case ZP_PDM_PRSWAP_SWAPTOSNK:
		zp_vbus_couper(p, "message PD");	/* B0 l.1625-1629 */
		break;
	case ZP_PDM_HARDRESET_RECU:
	case ZP_PDM_HARDRESET_ENVOI:
	case ZP_PDM_SENDER_TIMEOUT:
		/* en source : VBUS coupé puis rendu après 760 ms (pd.c:1221-1270 ;
		 * B0 l.1546-1556) */
		if (p->vbus_on) {
			zp_vbus_couper(p, "hard reset");
			p->vbus_essais = 0;
			mod_delayed_work(system_percpu_wq, &p->vbus, msecs_to_jiffies(ZP_VBUS_RETOUR_MS));
		}
		/* un hard reset juste après notre demande : la source ne l'a pas
		 * aimée ; plus de demande pendant une minute (B0 l.1561-1590) */
		if (p->demande) {
			dev_warn(p->dev, "hard reset après la demande de l'offre %u\n", p->demande);
			p->pd_recul = jiffies + msecs_to_jiffies(ZP_PD_RECUL_MS);
		}
		p->pd = false;
		p->offres_lues = false;
		p->demande = 0;
		p->afc9 = false;
		p->vise_mv = 5000;
		break;
	default:
		break;
	}
}

/*
 * Le fil de l'interruption USBC du cœur (source 3 du contrat). Lire les
 * quatre registres d'interruption les efface (Samsung max77705-irq.c
 * :339-341) ; une commande en attente est terminée ici ; SYSMsg et PDMsg
 * sont lus tout de suite, avant qu'un message suivant les écrase. Le reste
 * est fait par le tour (B0 l.1886-1924).
 */
static irqreturn_t zp_irq(int irq, void *data)
{
	struct zp *p = data;
	struct zp_ev e = { };
	unsigned long f;
	unsigned int v;
	u8 i[4];

	if (regmap_bulk_read(p->rm, ZP_UIC_INT, i, sizeof(i)))
		return IRQ_NONE;
	if (i[0] & ZP_APCMDRES)
		complete(&p->cmd_fin);
	e.uic = i[0] & ~ZP_APCMDRES;
	e.cc = i[1];
	e.pd = i[2];
	e.vdm = i[3];
	if (!e.uic && !e.cc && !e.pd && !e.vdm)
		return IRQ_HANDLED;
	if ((e.uic & ZP_SYSMSG) && !regmap_read(p->rm, ZP_STATUS2, &v))
		e.sysmsg = v;
	if ((e.pd & ZP_PD_PDMSG) && !regmap_read(p->rm, ZP_PD_STATUS0, &v))
		e.pdmsg = v;
	spin_lock_irqsave(&p->ev_verrou, f);
	if (p->ev_n < ZP_NEVTS) {
		p->evs[(p->ev_tete + p->ev_n) % ZP_NEVTS] = e;
		p->ev_n++;
	} else {
		p->ev_perdu = true;
	}
	spin_unlock_irqrestore(&p->ev_verrou, f);
	mod_delayed_work(system_percpu_wq, &p->tour, 0);
	return IRQ_HANDLED;
}

static bool zp_prendre_ev(struct zp *p, struct zp_ev *e)
{
	unsigned long f;
	bool pris = false;

	spin_lock_irqsave(&p->ev_verrou, f);
	if (p->ev_n) {
		*e = p->evs[p->ev_tete];
		p->ev_tete = (p->ev_tete + 1) % ZP_NEVTS;
		p->ev_n--;
		pris = true;
	}
	spin_unlock_irqrestore(&p->ev_verrou, f);
	return pris;
}

/* ---------- rôle hôte (vague 2, lot 1) ---------- */

/* VBUS par l'OTG du chargeur ; -ENODEV sans lui */
static int zp_otg(struct zp *p, bool on)
{
	int (*f)(bool) = symbol_get(max77705_chargeur_b1lte_otg);
	int r;

	if (!f)
		return -ENODEV;
	r = f(on);
	symbol_put(max77705_chargeur_b1lte_otg);
	return r;
}

static void zp_role(struct zp *p, bool hote_role)
{
	u8 d = ZP_MUIC_COM_USB;

	if (hote_role == p->hote_role)
		return;
	p->hote_role = hote_role;
	if (hote_role)
		zp_cmd(p, ZP_OP_CTRL1_W, &d, 1, NULL, 0, "rôle hôte : D+/D- vers l'USB");
	if (!p->role) {
		if (hote_role)
			dev_info(p->dev, "rôle hôte : pas de commutateur de rôle USB dans l'arbre, l'USB reste en gadget (VBUS seulement)\n");
		return;
	}
	usb_role_switch_set_role(p->role, hote_role ? USB_ROLE_HOST : USB_ROLE_DEVICE);
	dev_info(p->dev, "rôle USB : %s\n", hote_role ? "hôte" : "périphérique");
}

static void zp_vbus_couper(struct zp *p, const char *pourquoi)
{
	cancel_delayed_work(&p->vbus);
	if (!p->vbus_on)
		return;
	if (zp_otg(p, false))
		dev_err(p->dev, "VBUS : arrêt refusé par le chargeur (%s)\n", pourquoi);
	else
		dev_info(p->dev, "VBUS coupé (%s)\n", pourquoi);
	p->vbus_on = false;
}

/* Un essai : VBUS si nous sommes la source ; -EBUSY (un VBUS d'avant qui
 * tombe) : redemandé, dix fois au plus (B0 l.664-700) */
static void zp_vbus_essai(struct zp *p)
{
	int r;

	if (p->vbus_on || ZP_CCSTAT(p->cc0) != ZP_CC_SOURCE || p->tenue)
		return;
	r = zp_otg(p, true);
	if (!r) {
		p->vbus_on = true;
		dev_info(p->dev, "VBUS fourni à l'accessoire (OTG du chargeur)\n");
		zp_role(p, true);
		return;
	}
	if (r == -EBUSY && ++p->vbus_essais < ZP_VBUS_ESSAIS) {
		mod_delayed_work(system_percpu_wq, &p->vbus, msecs_to_jiffies(ZP_VBUS_REESSAI_MS));
		return;
	}
	dev_warn(p->dev, "VBUS non fourni (%d, %u essais)\n", r, p->vbus_essais);
}

static void zp_vbus_travail(struct work_struct *w)
{
	struct zp *p = container_of(to_delayed_work(w), struct zp, vbus);

	mutex_lock(&p->lock);
	if (zp_lire(p) == 0)
		zp_vbus_essai(p);
	mutex_unlock(&p->lock);
}

/* À chaque tour : au passage en source, VBUS et rôle hôte (B0 l.1300-1310 :
 * à l'attache seulement ; ensuite, la reprise différée seule le rend) ;
 * plus source : VBUS coupé, rôle rendu. En dry, ou sans hote : rien, dit
 * une fois par branchement. */
static void zp_hote(struct zp *p)
{
	bool source = ZP_CCSTAT(p->cc0) == ZP_CC_SOURCE, nouvelle = source && !p->source_vue;

	p->source_vue = source;

	if (!hote || !p->reel || !p->irq_pret) {
		if (source && !p->hote_dit)
			dev_info(p->dev, "%s : accessoire vu (nous sommes la source), ni VBUS ni rôle hôte\n",
				 !hote ? "hote=0" : "SIMULE");
		p->hote_dit = source;
		return;
	}
	if (source) {
		if (nouvelle && !p->vbus_on) {
			p->vbus_essais = 0;
			zp_vbus_essai(p);
		}
		return;
	}
	zp_vbus_couper(p, "plus la source");
	zp_role(p, false);
}

/* ---------- mode alterné DisplayPort (lot M5) ---------- */

/* Le contrat, déclaré comme dans kernel/beyond1lte/dp/zdp-port-b1lte.h :
 * la prise se construit seule (build-boot copie son dossier), l'en-tête du
 * DP n'y est pas ; l'essai compare les deux */
int zb1lte_dp_port_register_notifier(struct notifier_block *nb);
void zb1lte_dp_port_unregister_notifier(struct notifier_block *nb);

int zb1lte_dp_port_register_notifier(struct notifier_block *nb)
{
	int r = blocking_notifier_chain_register(&zp_dp_chaine, nb);

	if (!r)
		nb->notifier_call(nb, READ_ONCE(zp_dp_etat), NULL);
	return r;
}
EXPORT_SYMBOL_GPL(zb1lte_dp_port_register_notifier);

void zb1lte_dp_port_unregister_notifier(struct notifier_block *nb)
{
	blocking_notifier_chain_unregister(&zp_dp_chaine, nb);
}
EXPORT_SYMBOL_GPL(zb1lte_dp_port_unregister_notifier);

/* L'état vers le lien DP : à chaque changement, et à chaque IRQ_HPD (B0
 * l.973-985) ; appelé depuis le tour, qui peut dormir */
static void zp_dp_avertir(struct zp *p, bool irq)
{
	unsigned long e = (p->dp_conf ? ZP_DP_CONFIGURE : 0) | (p->dp_hpd ? ZP_DP_HPD : 0) |
			  (p->dp_broche & (ZP_BROCHE_C | ZP_BROCHE_E) ? ZP_DP_QUATRE_VOIES : 0);

	if (e == READ_ONCE(zp_dp_etat) && !irq)
		return;
	WRITE_ONCE(zp_dp_etat, e);
	blocking_notifier_call_chain(&zp_dp_chaine, e | (irq ? ZP_DP_HPD_IRQ : 0), NULL);
}

static int zp_vdm_req(struct zp *p, u32 hdr, int nvdo, u32 vdo, const char *pourquoi)
{
	u8 b[9], rep[8];
	int r;

	b[0] = ZP_REQ_OCTET(1 + nvdo);
	zp_mets32(&b[1], hdr);
	if (nvdo)
		zp_mets32(&b[5], vdo);
	r = zp_cmd(p, ZP_OP_SET_VDM_REQ, b, 5 + 4 * nvdo, rep, sizeof(rep), pourquoi);
	if (r && r != -EAGAIN)
		dev_warn(p->dev, "requête VDM %08x : %d\n", hdr, r);
	return r;
}

/* Une réponse VDM lue ; un NAK du partenaire passe aussi (B0 l.1051-1053) */
static int zp_vdm_rep(struct zp *p, u8 id, u8 *r)
{
	int e = zp_cmd(p, ZP_OP_GET_VDM_RESP, &id, 1, r, ZP_VDM_REP_LEN, "réponse VDM");

	if (e)
		return e;
	if (r[0] != id)
		return -EIO;
	if (ZP_CMDT(zp_le32(&r[ZP_VDM_REP_HDR])) == 2) {
		dev_info(p->dev, "VDM %02x : NAK\n", id);
		return -EAGAIN;
	}
	return 0;
}

static u32 zp_vdo(const u8 *r, int i)
{
	return zp_le32(&r[ZP_VDM_REP_VDO + 4 * i]);
}

/* Quatre voies d'abord (C, E, puis D), comme B0 par défaut (l.1065-1080) */
static u8 zp_dp_choisir(u8 broches)
{
	static const u8 ordre[] = { ZP_BROCHE_C, ZP_BROCHE_E, ZP_BROCHE_D };

	for (unsigned int i = 0; i < ARRAY_SIZE(ordre); i++)
		if (broches & ordre[i])
			return ordre[i];
	return 0;
}

/* Status Update et Attention : la configuration à demander, HPD (B0 l.1082-1111) */
static void zp_dp_etat_recu(struct zp *p, u32 etat)
{
	bool hpd = etat & ZP_ETAT_HPD;

	if (!p->dp_svid)
		return;
	if ((etat & ZP_ETAT_CON_UFP_D) && !p->dp_broche) {
		p->dp_broche = zp_dp_choisir(p->dp_broches);
		if (!p->dp_broche) {
			dev_warn(p->dev, "DisplayPort : aucune affectation de broches utilisable dans %02x\n", p->dp_broches);
			return;
		}
		dev_info(p->dev, "DisplayPort : configuration, broches %c\n", 'A' + __builtin_ctz(p->dp_broche));
		zp_vdm_req(p, ZP_REQ_CONF_DP, 1, ZP_CONF_UFP_D | (p->dp_broche << 8), "DisplayPort : configuration");
	}
	if (hpd != p->dp_hpd || (etat & ZP_ETAT_IRQ_HPD)) {
		dev_info(p->dev, "DisplayPort : HPD %s%s\n", hpd ? "haut" : "bas", etat & ZP_ETAT_IRQ_HPD ? " (IRQ)" : "");
		p->dp_hpd = hpd;
		zp_dp_avertir(p, etat & ZP_ETAT_IRQ_HPD);
	}
}

static void zp_dp_reponse(struct zp *p, u8 id)
{
	u8 r[ZP_VDM_REP_LEN];
	u32 cap;

	if (zp_vdm_rep(p, id, r))
		return;
	switch (id) {
	case ZP_R_IDENTITE:
		p->dp_vid = zp_vdo(r, 0) & 0xffff;
		p->dp_pid = zp_vdo(r, 2) >> 16;
		dev_info(p->dev, "partenaire %04x:%04x\n", p->dp_vid, p->dp_pid);
		break;
	case ZP_R_SVIDS:
		/* deux SVID par VDO, la moitié haute d'abord, jusqu'à un zéro */
		for (int i = 0; i < 10 && !p->dp_svid; i++) {
			u16 svid = zp_vdo(r, i / 2) >> (i & 1 ? 0 : 16);

			if (!svid)
				break;
			p->dp_svid = svid == ZP_SID_DP;
		}
		dev_info(p->dev, "SVID du partenaire : DisplayPort %s\n", p->dp_svid ? "oui" : "non");
		break;
	case ZP_R_MODES:
		if (!p->dp_svid || ZP_VID(zp_le32(&r[ZP_VDM_REP_HDR])) != ZP_SID_DP)
			break;
		cap = zp_vdo(r, 0);
		if (ZP_CAP_UFP_D(cap))
			p->dp_broches = ZP_CAP_BROCHES(cap);
		dev_info(p->dev, "mode DisplayPort %08x : broches %02x\n", cap, p->dp_broches);
		if (p->dp_broches && !p->dp_entre)
			zp_vdm_req(p, ZP_REQ_ENTREE_DP, 0, 0, "DisplayPort : entrée dans le mode");
		break;
	case ZP_R_ENTREE:
		if (ZP_VID(zp_le32(&r[ZP_VDM_REP_HDR])) != ZP_SID_DP)
			break;
		p->dp_entre = true;
		dev_info(p->dev, "DisplayPort : mode entré\n");
		break;
	case ZP_R_DP_ETAT:
	case ZP_R_ATTENTION:
		zp_dp_etat_recu(p, zp_vdo(r, 0));
		break;
	case ZP_R_DP_CONF:
		if (!p->dp_broche)
			break;
		p->dp_conf = true;
		dev_info(p->dev, "DisplayPort configuré, broches %c, %d voies\n", 'A' + __builtin_ctz(p->dp_broche),
			 p->dp_broche & (ZP_BROCHE_C | ZP_BROCHE_E) ? 4 : 2);
		zp_dp_avertir(p, false);
		break;
	}
}

/*
 * Le mode alterné, à chaque tour (reel, dp=1, avec l'interruption) :
 * Discover Identity une fois, quand nous sommes puits et DFP avec un contrat
 * PD (le micrologiciel ne le fait pas alors, pd.c:1328-1331 ; B0
 * l.1027-1042), puis les réponses dans l'ordre de l'échange (B0 l.1180-1199).
 */
static void zp_dp(struct zp *p)
{
	u8 v = p->vdm_attente, d = p->pd_dp_attente;

	p->vdm_attente = p->pd_dp_attente = 0;
	if (!dp || !p->reel || !p->irq_pret || p->tenue)
		return;
	if (p->pd && !p->dp_demande && !p->dp_entre && ZP_CCSTAT(p->cc0) == ZP_CC_PUITS &&
	    (p->pd1 & ZP_PD_DFP)) {
		p->dp_demande = true;
		zp_vdm_req(p, ZP_REQ_IDENTITE, 0, 0, "DisplayPort : découverte (Discover Identity)");
	}
	if (v & ZP_VDM_ID)
		zp_dp_reponse(p, ZP_R_IDENTITE);
	if (v & ZP_VDM_SVIDS)
		zp_dp_reponse(p, ZP_R_SVIDS);
	if (v & ZP_VDM_MODES)
		zp_dp_reponse(p, ZP_R_MODES);
	if (v & ZP_VDM_ENTER)
		zp_dp_reponse(p, ZP_R_ENTREE);
	if (d & ZP_PD_DP_STATUS)
		zp_dp_reponse(p, ZP_R_DP_ETAT);
	if (d & ZP_PD_DP_CONFIGURE)
		zp_dp_reponse(p, ZP_R_DP_CONF);
	if (d & ZP_PD_DP_ATTENTION)
		zp_dp_reponse(p, ZP_R_ATTENTION);
}

/* ---------- le tour ---------- */

static void zp_tour(struct work_struct *w)
{
	struct zp *p = container_of(to_delayed_work(w), struct zp, tour);
	struct zp_ev e;
	unsigned long f;
	bool change, perdu;

	mutex_lock(&p->lock);
	while (zp_prendre_ev(p, &e))
		zp_evenement(p, &e);
	spin_lock_irqsave(&p->ev_verrou, f);
	perdu = p->ev_perdu;
	p->ev_perdu = false;
	spin_unlock_irqrestore(&p->ev_verrou, f);
	if (perdu)
		dev_warn(p->dev, "évènements perdus : la prise est relue\n");
	if (zp_masques_perdus(p))
		zp_reprendre(p, "reset (masques changés)");
	zp_repli(p);
	change = zp_maj(p);
	if (p->online)
		zp_donner(p, p->in_ma, p->chg_ma, zp_source_mv(p), "source");
	zp_compter_hv(p);
	zp_garde(p);
	zp_rapide(p);
	zp_hote(p);
	zp_dp(p);
	mutex_unlock(&p->lock);
	if (change)
		power_supply_changed(p->psy);
	if (!p->irq_pret)
		schedule_delayed_work(&p->tour, msecs_to_jiffies(ZP_TOUR_MS));
}

/* ---------- alimentation ---------- */

static const enum power_supply_property zp_props[] = {
	POWER_SUPPLY_PROP_ONLINE,
	POWER_SUPPLY_PROP_USB_TYPE,
	POWER_SUPPLY_PROP_CURRENT_MAX,
	POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT_MAX,
	POWER_SUPPLY_PROP_VOLTAGE_MAX,
	POWER_SUPPLY_PROP_VOLTAGE_NOW,
	POWER_SUPPLY_PROP_MODEL_NAME,
	POWER_SUPPLY_PROP_MANUFACTURER,
};

static int zp_get(struct power_supply *psy, enum power_supply_property pr,
		  union power_supply_propval *v)
{
	struct zp *p = power_supply_get_drvdata(psy);
	int r = 0;

	mutex_lock(&p->lock);
	if (!p->lu && pr != POWER_SUPPLY_PROP_MODEL_NAME && pr != POWER_SUPPLY_PROP_MANUFACTURER) {
		r = -EAGAIN;
		goto fin;
	}
	switch (pr) {
	case POWER_SUPPLY_PROP_ONLINE:
		v->intval = p->online;
		break;
	case POWER_SUPPLY_PROP_USB_TYPE:
		v->intval = p->usb_type;
		break;
	case POWER_SUPPLY_PROP_CURRENT_MAX:
		v->intval = p->in_ma * 1000;
		break;
	case POWER_SUPPLY_PROP_CONSTANT_CHARGE_CURRENT_MAX:
		v->intval = p->chg_ma * 1000;
		break;
	case POWER_SUPPLY_PROP_VOLTAGE_MAX:
		v->intval = p->online ? zp_source_mv(p) * 1000 : 0;
		break;
	case POWER_SUPPLY_PROP_VOLTAGE_NOW:
		r = zp_vbadc_uv(ZP_VBADC(p->s1), &v->intval);
		break;
	case POWER_SUPPLY_PROP_MODEL_NAME:
		v->strval = "MAX77705 CCIC";
		break;
	case POWER_SUPPLY_PROP_MANUFACTURER:
		v->strval = "Maxim";
		break;
	default:
		r = -EINVAL;
	}
fin:
	mutex_unlock(&p->lock);
	return r;
}

/* voltage_max écrit : la tension visée, à la main (rapide=0) ou pour
 * redescendre ; les mêmes refus que la montée automatique */
static int zp_set(struct power_supply *psy, enum power_supply_property pr,
		  const union power_supply_propval *v)
{
	struct zp *p = power_supply_get_drvdata(psy);
	int r, t = 0, mv = v->intval / 1000;

	if (pr != POWER_SUPPLY_PROP_VOLTAGE_MAX)
		return -EINVAL;
	mutex_lock(&p->lock);
	/* à la main comme en automatique : chargeur en bonne santé, batterie
	 * sous 38 °C (revue du shell 11, R13-6 ; zchg AFC_TRY) */
	if (mv == 9000 && ((!zp_chargeur_bon() && p->reel) || !zp_batterie_froide_assez(&t)))
		r = -EPERM;
	else
		r = zp_viser(p, mv);
	if (!r)
		zp_apres(p, mv == 9000 ? "9 V demandé" : "5 V demandé");
	mutex_unlock(&p->lock);
	power_supply_changed(psy);
	return r;
}

static int zp_ecrivable(struct power_supply *psy, enum power_supply_property pr)
{
	return pr == POWER_SUPPLY_PROP_VOLTAGE_MAX;
}

static const struct power_supply_desc zp_desc = {
	.name = "max77705-prise",
	.type = POWER_SUPPLY_TYPE_USB,
	.usb_types = BIT(POWER_SUPPLY_USB_TYPE_UNKNOWN) | BIT(POWER_SUPPLY_USB_TYPE_SDP) |
		     BIT(POWER_SUPPLY_USB_TYPE_DCP) | BIT(POWER_SUPPLY_USB_TYPE_CDP) |
		     BIT(POWER_SUPPLY_USB_TYPE_C) | BIT(POWER_SUPPLY_USB_TYPE_PD),
	.properties = zp_props,
	.num_properties = ARRAY_SIZE(zp_props),
	.get_property = zp_get,
	.set_property = zp_set,
	.property_is_writeable = zp_ecrivable,
};

static void zp_sans_notif(void *d)
{
	struct zp *p = d;

	power_supply_unreg_notifier(&p->nb);
}

static void zp_retrait(void *d)
{
	struct zp *p = d;

	cancel_delayed_work_sync(&p->hv_fin);
	cancel_delayed_work_sync(&p->reprise);
	cancel_delayed_work_sync(&p->vbus);
	mutex_lock(&p->lock);
	/* l'interruption est déjà rendue (devm, ordre inverse) : on interroge */
	p->irq_pret = false;
	zp_vbus_couper(p, "retrait du pilote");
	zp_role(p, false);
	if (p->role)
		usb_role_switch_put(p->role);
	if (zp_hv(p)) {
		zp_viser(p, 5000);
		dev_info(p->dev, "retrait : retour à 5 V\n");
	}
	mutex_unlock(&p->lock);
}

static int zp_sonde(struct i2c_client *i2c)
{
	struct device *dev = &i2c->dev;
	struct power_supply_config cfg = {};
	unsigned int hw, fw, mi, m[ZP_NMASQUES], i;
	struct zp *p;
	int r;

	p = devm_kzalloc(dev, sizeof(*p), GFP_KERNEL);
	if (!p)
		return -ENOMEM;
	if (!strcmp(mode, "reel"))
		p->reel = true;
	else if (strcmp(mode, "dry"))
		return dev_err_probe(dev, -EINVAL, "mode=%s inconnu (dry ou reel)\n", mode);
	p->dev = dev;
	p->usb_type = POWER_SUPPLY_USB_TYPE_UNKNOWN;
	p->vise_mv = 5000;
	p->donne_in = p->donne_chg = p->donne_mv = -1;
	p->irq = i2c->irq > 0 ? i2c->irq : 0;
	mutex_init(&p->lock);
	spin_lock_init(&p->ev_verrou);
	init_completion(&p->cmd_fin);
	atomic_set(&p->chg_evts, 0);
	i2c_set_clientdata(i2c, p);

	p->rm = devm_regmap_init_i2c(i2c, &zp_regmap);
	if (IS_ERR(p->rm))
		return PTR_ERR(p->rm);

	r = regmap_read(p->rm, ZP_HW_REV, &hw) ?: regmap_read(p->rm, ZP_FW_REV, &fw) ?:
	    regmap_read(p->rm, ZP_FW_MINOR, &mi);
	for (i = 0; !r && i < ZP_NMASQUES; i++)
		r = regmap_read(p->rm, ZP_UIC_INT_M + i, &m[i]);
	if (r)
		return dev_err_probe(dev, r, "prise illisible\n");
	dev_info(dev, "CCIC : matériel 0x%02x, micrologiciel 0x%02x.0x%02x, masques trouvés %02x %02x %02x %02x ; mode %s, charge rapide %s, hôte %s, DisplayPort %s, interruption %d\n",
		 hw, fw, mi, m[0], m[1], m[2], m[3], p->reel ? "reel" : "dry (aucune commande envoyée)",
		 rapide ? "automatique" : "coupée", hote ? "permis" : "coupé", dp ? "permis" : "coupé", p->irq);

	/* masques et FW_AUTOIBUS, en interrogeant (la source USBC du cœur est
	 * encore masquée : la demande de l'interruption l'ouvre ; B0 l.2185-2196) */
	mutex_lock(&p->lock);
	r = zp_init_puce(p);
	mutex_unlock(&p->lock);
	if (r)
		return dev_err_probe(dev, r, "initialisation du CCIC refusée\n");

	cfg.drv_data = p;
	cfg.fwnode = dev_fwnode(dev);
	p->psy = devm_power_supply_register(dev, &zp_desc, &cfg);
	if (IS_ERR(p->psy))
		return PTR_ERR(p->psy);

	r = devm_delayed_work_autocancel(dev, &p->tour, zp_tour) ?:
	    devm_delayed_work_autocancel(dev, &p->hv_fin, zp_hv_fin) ?:
	    devm_delayed_work_autocancel(dev, &p->reprise, zp_reprise) ?:
	    devm_delayed_work_autocancel(dev, &p->vbus, zp_vbus_travail);
	if (r)
		return r;
	/* le commutateur de rôle USB, s'il est décrit (rôle hôte seulement) */
	if (hote && p->reel) {
		p->role = usb_role_switch_get(dev);
		if (IS_ERR(p->role)) {
			dev_warn(dev, "commutateur de rôle USB pas prêt (%ld) : VBUS seulement\n", PTR_ERR(p->role));
			p->role = NULL;
		}
	}
	r = devm_add_action_or_reset(dev, zp_retrait, p);
	if (r)
		return r;
	p->nb.notifier_call = zp_notif;
	r = power_supply_reg_notifier(&p->nb);
	if (r)
		dev_warn(dev, "pas de repli sur décrochage : notification refusée (%d)\n", r);
	else if ((r = devm_add_action_or_reset(dev, zp_sans_notif, p)))
		return r;

	if (!p->reel) {
		if (p->irq)
			dev_info(dev, "SIMULE : interruption USBC non demandée (ligne %d)\n", p->irq);
	} else if (p->irq) {
		r = devm_request_threaded_irq(dev, p->irq, NULL, zp_irq, IRQF_ONESHOT, "max77705-prise", p);
		if (r)
			return dev_err_probe(dev, r, "interruption USBC refusée\n");
		mutex_lock(&p->lock);
		p->irq_pret = true;
		mutex_unlock(&p->lock);
	}
	schedule_delayed_work(&p->tour, 0);
	return 0;
}

static const struct of_device_id zp_of[] = {
	{ .compatible = "ztos,max77705-prise-b1lte" },
	{ }
};
MODULE_DEVICE_TABLE(of, zp_of);

static struct i2c_driver zp_driver = {
	.driver = {
		.name = "max77705-prise-b1lte",
		.of_match_table = zp_of,
	},
	.probe = zp_sonde,
};
module_i2c_driver(zp_driver);

MODULE_DESCRIPTION("ztOS beyond1lte : prise USB-C de la MAX77705");
MODULE_LICENSE("GPL");
