/* SPDX-License-Identifier: GPL-2.0 */
/*
 * kfake-prise.h : ce qui manque à kfake.h et kfake-chargeur.h pour faire
 * tourner NOTRE pilote de la prise USB-C (kernel/beyond1lte/prise/
 * max77705-prise-b1lte.c) sur le PC. 0.6, ligne 3, 2026-12-12. Inclus après
 * kfake-chargeur.h (mutex, paramètre, travail différé tour par tour),
 * seulement par scripts/test-prise-b1lte.sh.
 */
#pragma once

/* power_supply.h de 7.3.7 l.207-221 (valeurs du noyau) */
enum power_supply_usb_type {
	POWER_SUPPLY_USB_TYPE_UNKNOWN = 0,
	POWER_SUPPLY_USB_TYPE_SDP,
	POWER_SUPPLY_USB_TYPE_DCP,
	POWER_SUPPLY_USB_TYPE_CDP,
	POWER_SUPPLY_USB_TYPE_ACA,
	POWER_SUPPLY_USB_TYPE_C,
	POWER_SUPPLY_USB_TYPE_PD,
};

#define dev_err_ratelimited(d, ...) dev_err(d, __VA_ARGS__)

/*
 * devm_delayed_work_autocancel du noyau annule le travail au retrait ; celui
 * de kfake.c ne fait que poser la fonction. Ici : la fonction, et une action
 * de retrait qui annule le tour en attente (zc_sim_cancel, banc).
 */
int zp_sim_autocancel(struct device *d, struct delayed_work *w, void (*f)(struct work_struct *));
#define devm_delayed_work_autocancel(d, w, f) zp_sim_autocancel((d), (w), (f))

/* minmax.h, unaligned (sans les contrôles de type du noyau) */
#define min(a, b) ((a) < (b) ? (a) : (b))
#define max(a, b) ((a) > (b) ? (a) : (b))
#define min3(a, b, c) min(min(a, b), c)
#define min_t(t, a, b) min((t)(a), (t)(b))

/* regmap_bulk_* du noyau : registre par registre (8 bits), mêmes tables */
static inline int regmap_bulk_write(struct regmap *m, unsigned int reg, const void *v, size_t n)
{
	const u8 *b = v;

	for (size_t i = 0; i < n; i++) {
		int r = regmap_write(m, reg + i, b[i]);

		if (r)
			return r;
	}
	return 0;
}
static inline int regmap_bulk_read(struct regmap *m, unsigned int reg, void *v, size_t n)
{
	u8 *b = v;

	for (size_t i = 0; i < n; i++) {
		unsigned int x;
		int r = regmap_read(m, reg + i, &x);

		if (r)
			return r;
		b[i] = x;
	}
	return 0;
}

/* ---- 0.6, lot L6 (2026-12-14) : interruption, chargeur, temps ---- */
/* completion : l'attente demande au banc de jouer l'interruption si la
 * ligne est levée (APCmdRes posé par le faux CCIC), comme la puce */
struct completion { int fait; };
static inline void init_completion(struct completion *c) { c->fait = 0; }
static inline void reinit_completion(struct completion *c) { c->fait = 0; }
static inline void complete(struct completion *c) { c->fait = 1; }
unsigned long wait_for_completion_timeout(struct completion *c, unsigned long t);

typedef struct { int verrou; } spinlock_t;
#define spin_lock_init(l) ((l)->verrou = 0)
#define spin_lock_irqsave(l, f) do { (f) = 0; (l)->verrou++; } while (0)
#define spin_unlock_irqrestore(l, f) do { (void)(f); (l)->verrou--; } while (0)

typedef struct { int v; } atomic_t;
#define atomic_set(a, x) ((a)->v = (x))
#define atomic_inc(a) ((a)->v++)
static inline int atomic_xchg(atomic_t *a, int x) { int o = a->v; a->v = x; return o; }

/* le temps : réglé par le banc */
extern unsigned long jiffies;
#define time_after(a, b) ((long)((b) - (a)) < 0)
#define time_before(a, b) time_after(b, a)
#define cancel_delayed_work(w) zc_sim_cancel(w)

/* le chargeur du noyau et ses notifications : le banc les fournit */
struct notifier_block { int (*notifier_call)(struct notifier_block *, unsigned long, void *); };
#define PSY_EVENT_PROP_CHANGED 0
#define NOTIFY_DONE 0
#define NOTIFY_OK 1
int power_supply_set_property(struct power_supply *p, enum power_supply_property pp,
			      const union power_supply_propval *v);
int power_supply_reg_notifier(struct notifier_block *nb);
void power_supply_unreg_notifier(struct notifier_block *nb);
#ifndef IRQ_NONE
#define IRQ_NONE 0
#endif

/* ---- 0.6, lot M5 (2026-12-14) : la chaîne de notification du contrat DP ---- */
struct blocking_notifier_head { struct notifier_block *nb[4]; int n; };
#define BLOCKING_NOTIFIER_HEAD(nom) struct blocking_notifier_head nom = { { 0 }, 0 }
static inline int blocking_notifier_chain_register(struct blocking_notifier_head *h, struct notifier_block *nb)
{
	if (h->n >= 4)
		return -ENOMEM;
	h->nb[h->n++] = nb;
	return 0;
}
static inline int blocking_notifier_chain_unregister(struct blocking_notifier_head *h, struct notifier_block *nb)
{
	for (int i = 0; i < h->n; i++)
		if (h->nb[i] == nb) {
			h->nb[i] = h->nb[--h->n];
			return 0;
		}
	return -ENOENT;
}
static inline int blocking_notifier_call_chain(struct blocking_notifier_head *h, unsigned long v, void *data)
{
	for (int i = 0; i < h->n; i++)
		h->nb[i]->notifier_call(h->nb[i], v, data);
	return 0;
}

/* ---- 0.6, vague 2, lot 1 (2026-12-14) : rôle hôte ---- */
/* l'OTG du chargeur, pris par symbol_get : un faux, posé par le banc */
#define symbol_get(x)	(sim_##x)
#define symbol_put(x)	((void)0)
extern int (*sim_max77705_chargeur_b1lte_otg)(bool on);
/* le commutateur de rôle USB (linux/usb/role.h de 7.3.7) : le banc */
enum usb_role { USB_ROLE_NONE, USB_ROLE_HOST, USB_ROLE_DEVICE };
struct usb_role_switch;
struct usb_role_switch *usb_role_switch_get(struct device *dev);
int usb_role_switch_set_role(struct usb_role_switch *sw, enum usb_role role);
void usb_role_switch_put(struct usb_role_switch *sw);
