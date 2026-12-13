// SPDX-License-Identifier: GPL-2.0
/*
 * banc-pwm : le VRAI drivers/pwm/pwm-samsung.c de Linux 7.3.7, compilé avec
 * kfake-pwm.h, contre un faux bloc PWM (10510000) dont on donne l'état de
 * départ. Marche 3 de la ligne 4 de la 0.5.2 (docs/versions/052-max77705.md,
 * section 14). Écrit pour ztOS beyond1lte, 2026-12-12. Notre code.
 *
 *   banc-pwm TCFG0 TCFG1 TCON TCNTB1 TCMPB1 < états
 *
 * Les cinq valeurs de départ (hexadécimal) : l'état du bloc quand le module
 * est chargé. Elles ne sont PAS relevées à ce jour (section 14) : le test
 * essaie les hypothèses (valeurs de remise à zéro du manuel : TCFG0 0x101,
 * le reste 0 ; et TCFG0 0, prédiviseur 1).
 * « états » : les lignes « PWM canal période rapport polarité marche » que
 * scripts/max77705-sim (scénario vibreur) écrit quand le pilote du vibreur
 * applique un état ; elles sont rejouées comme le cœur PWM le fait
 * (drivers/pwm/core.c l.621-731 : état invalide refusé, état égal ignoré,
 * puis ops->apply et pwm->state).
 *
 * Avant les états : la sonde (pwm_samsung_probe) sur le nœud de
 * exynos9820-beyond1lte-vibreur.dtsi (exynos4210-pwm, sortie 1 seule,
 * horloge « timers » 26 MHz), puis la demande du canal 1
 * (of_pwm_xlate_with_flags, core.c l.1042-1062 : pwm_request_from_chip,
 * ops->request ; période 48828, polarité normale).
 *
 * Sortie : « ECRIT pwm+OFF NOM ancien -> nouveau [phase] » par écriture,
 * « REEL » (période et rapport effectifs), « KO »/« OK » par vérification,
 * « BILAN banc-pwm : N KO » ; code 1 au moindre KO.
 */
#include <stdarg.h>
#include "kfake-pwm.h"

static u32 regs[0x1000 / 4];
static const char *phase = "?";
static int nko;
static struct pwm_chip *the_chip;
static unsigned long osc = 26000000;	/* oscclk : exynos9820.dtsi l.139-144 */

static struct { u32 off, old, val; const char *phase; } ecr[256];
static int necr;

static const char *nom(u32 off)
{
	switch (off) {
	case 0x00: return "TCFG0";
	case 0x04: return "TCFG1";
	case 0x08: return "TCON";
	case 0x0c: return "TCNTB0";
	case 0x10: return "TCMPB0";
	case 0x18: return "TCNTB1";
	case 0x1c: return "TCMPB1";
	default: return "AUTRE";
	}
}

u32 readl(const volatile void __iomem *a)
{
	return *(const volatile u32 *)a;
}

void writel(u32 v, volatile void __iomem *a)
{
	u32 off = (u32)((const volatile u8 *)a - (const volatile u8 *)regs);

	printf("ECRIT  pwm+0x%02x %-6s 0x%08x -> 0x%08x   [%s]\n", off, nom(off), regs[off / 4], v, phase);
	if (necr < 256)
		ecr[necr++] = (typeof(ecr[0])){ off, regs[off / 4], v, phase };
	regs[off / 4] = v;
}

void sim_msg(const char *niveau, const char *fmt, ...)
{
	va_list ap;

	if (!strcmp(niveau, "dbg"))
		return;
	printf("  pilote (%s) : ", niveau);
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
}

const struct of_device_id *of_match_node(const struct of_device_id *m, const struct device_node *np)
{
	for (; m->compatible[0]; m++)
		if (!strcmp(m->compatible, np->compatible))
			return m;
	return NULL;
}

void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int i)
{
	(void)p; (void)i;
	return regs;
}

static struct clk timers = { "timers", 0 };

struct clk *devm_clk_get_enabled(struct device *d, const char *id)
{
	(void)d;
	if (strcmp(id, "timers"))
		return ERR_PTR(-ENOENT);
	timers.rate = osc;
	return &timers;
}

/* pwm-tclk0 et pwm-tclk1 : absents du nœud */
struct clk *devm_clk_get(struct device *d, const char *id) { (void)d; (void)id; return ERR_PTR(-ENOENT); }
unsigned long clk_get_rate(struct clk *c) { return IS_ERR(c) ? 0 : c->rate; }

struct pwm_chip *devm_pwmchip_alloc(struct device *parent, unsigned int npwm, size_t sizeof_priv)
{
	struct pwm_chip *c = calloc(1, sizeof(*c));

	c->parent = parent;
	c->npwm = npwm;
	c->pwms = calloc(npwm, sizeof(*c->pwms));
	c->drvdata = calloc(1, sizeof_priv);
	for (unsigned int i = 0; i < npwm; i++) {
		c->pwms[i].hwpwm = i;
		c->pwms[i].chip = c;
	}
	return c;
}

int devm_pwmchip_add(struct device *d, struct pwm_chip *c) { (void)d; the_chip = c; return 0; }

static void check(bool ok, const char *fmt, ...)
{
	va_list ap;

	printf("%s ", ok ? "OK " : "KO ");
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	putchar('\n');
	if (!ok)
		nko++;
}

/* drivers/pwm/core.c l.602-619 et l.621-731 (sans forme d'onde) */
static int apply(struct pwm_device *pwm, const struct pwm_state *s)
{
	int err;

	if (s->enabled && (!s->period || s->duty_cycle > s->period))
		return -EINVAL;
	if (s->period == pwm->state.period && s->duty_cycle == pwm->state.duty_cycle &&
	    s->polarity == pwm->state.polarity && s->enabled == pwm->state.enabled &&
	    s->usage_power == pwm->state.usage_power)
		return 0;
	err = the_chip->ops->apply(the_chip, pwm, s);
	if (!err)
		pwm->state = *s;
	return err;
}

int main(int argc, char **argv)
{
	static struct device_node np = { "samsung,exynos4210-pwm", { 1 }, 1 };	/* vibreur.dtsi */
	static struct platform_device pdev = { { &np, NULL, NULL } };
	u32 depart[5], tcon0, tcfg1_0, presc;
	unsigned int canal, pol, en, n = 0;
	unsigned long long per, duty;
	struct pwm_device *pwm;
	char ligne[256];
	int ret;

	setvbuf(stdout, NULL, _IONBF, 0);
	if (argc != 6) {
		fprintf(stderr, "usage : banc-pwm TCFG0 TCFG1 TCON TCNTB1 TCMPB1 < états\n");
		return 2;
	}
	for (int i = 0; i < 5; i++)
		depart[i] = (u32)strtoul(argv[i + 1], NULL, 16);
	regs[0x00 / 4] = depart[0];
	regs[0x04 / 4] = depart[1];
	regs[0x08 / 4] = depart[2];
	regs[0x18 / 4] = depart[3];
	regs[0x1c / 4] = depart[4];
	tcon0 = depart[2];
	tcfg1_0 = depart[1];
	presc = depart[0] & 0xff;
	printf("DÉPART TCFG0 0x%08x TCFG1 0x%08x TCON 0x%08x TCNTB1 0x%08x TCMPB1 0x%08x (prédiviseur 0 : %u)\n",
	       depart[0], depart[1], depart[2], depart[3], depart[4], presc);

	phase = "sonde";
	ret = sim_pwm_driver->probe(&pdev);
	check(ret == 0 && the_chip, "sonde : pwm-samsung lié (%d)", ret);
	if (ret || !the_chip)
		return 1;
	check(necr == 1 && ecr[0].off == 0x08 && (ecr[0].old ^ ecr[0].val) == (BIT(10) & ~ecr[0].old),
	      "sonde : une écriture, TCON bit 10 seul posé (inverseur de la sortie 1, l.578-580)");

	phase = "demande du canal 1";
	pwm = &the_chip->pwms[1];	/* pwms = <&vib_pwm 1 48828 0> */
	ret = the_chip->ops->request(the_chip, pwm);
	pwm->flags |= BIT(PWMF_REQUESTED);
	pwm->args.period = 48828;
	pwm->args.polarity = PWM_POLARITY_NORMAL;
	check(ret == 0, "demande du canal 1 acceptée (sortie déclarée) (%d)", ret);
	check(the_chip->ops->request(the_chip, &the_chip->pwms[0]) == -EINVAL,
	      "canal 0 refusé (sortie non déclarée)");
	check(necr == 1, "demande : aucune écriture");

	while (fgets(ligne, sizeof(ligne), stdin)) {
		struct pwm_state s = { 0 };

		if (sscanf(ligne, "PWM %u %llu %llu %u %u", &canal, &per, &duty, &pol, &en) != 5)
			continue;
		n++;
		snprintf(ligne, sizeof(ligne), "état %u : %llu/%llu ns, %s", n, duty, per, en ? "marche" : "arrêt");
		phase = strdup(ligne);
		check(canal == 1, "%s : canal 1", phase);
		s.period = per;
		s.duty_cycle = duty;
		s.polarity = pol ? PWM_POLARITY_INVERSED : PWM_POLARITY_NORMAL;
		s.enabled = en;
		ret = apply(pwm, &s);
		check(ret == 0, "%s : appliqué (%d)", phase, ret);
		if (en) {
			u32 tcnt = regs[0x18 / 4], tcmp = regs[0x1c / 4];
			double tic = 1e9 * (presc + 1) / (double)osc;

			printf("REEL   %s : TCNTB1 %u, TCMPB1 %u, tic %.4f ns, période %.0f ns (%.2f kHz, moteur %.1f Hz), "
			       "rapport %.0f ns (%.1f %%)\n", phase, tcnt, tcmp, tic, (tcnt + 1) * tic,
			       1e6 / ((tcnt + 1) * tic), 1e9 / ((tcnt + 1) * tic) / 128, (tcnt - tcmp) * tic,
			       100.0 * (tcnt - tcmp) / (tcnt + 1));
			check(regs[0x08 / 4] & BIT(8), "%s : TCON START du canal 1 (bit 8)", phase);
			check(regs[0x08 / 4] & BIT(11), "%s : TCON AUTORELOAD du canal 1 (bit 11)", phase);
		} else {
			check(!(regs[0x08 / 4] & BIT(11)), "%s : TCON AUTORELOAD retiré (le canal s'arrête au bout de la période)", phase);
		}
	}
	check(n >= 1, "au moins un état rejoué (%u)", n);

	/* ce que le pilote touche, au total */
	{
		bool seuls = true, tcon_ok = true, tcfg1_ok = true;

		for (int i = 0; i < necr; i++) {
			if (ecr[i].off != 0x04 && ecr[i].off != 0x08 && ecr[i].off != 0x18 && ecr[i].off != 0x1c)
				seuls = false;
			if (ecr[i].off == 0x08 && ((ecr[i].old ^ ecr[i].val) & ~0xf00u))
				tcon_ok = false;
			if (ecr[i].off == 0x04 && ((ecr[i].old ^ ecr[i].val) & ~0xf0u))
				tcfg1_ok = false;
		}
		check(seuls, "registres écrits : TCFG1, TCON, TCNTB1, TCMPB1 seulement (jamais TCFG0 ni un autre canal)");
		check(tcon_ok, "TCON : seuls les bits 8 à 11 (canal 1) changent ; canaux 0, 2, 3, 4 intacts (départ 0x%08x)", tcon0);
		check(tcfg1_ok, "TCFG1 : seuls les bits 4 à 7 (diviseur du canal 1) changent (départ 0x%08x)", tcfg1_0);
		check((regs[0x04 / 4] & 0xf0) == 0, "TCFG1 : diviseur du canal 1 à 1/1 (variante s5p64x0, div_base 0)");
		check(regs[0x00 / 4] == depart[0], "TCFG0 jamais écrit : le prédiviseur reste celui trouvé (0x%08x)", depart[0]);
	}
	printf("\nBILAN banc-pwm : %d KO\n", nko);
	return nko ? 1 : 0;
}
