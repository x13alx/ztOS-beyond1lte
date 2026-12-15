// SPDX-License-Identifier: GPL-2.0-only
/*
 * banc-b0.c: the model, pulpoff/linux-beyond0lte e4852ec
 * drivers/gpu/drm/tiny/exynos9820-dp.c (in service on the S10e), compiled
 * from the reference tree OUTSIDE this repository (nothing of it is copied
 * here) against the same kstub.h and fakehw.c, and driven through the same
 * calls as banc-zdp.c. Written for ztOS by x13alx, with Claude (Anthropic),
 * 2026-12-12, ztOS 0.6 (line 13, marche D3 simulated).
 *
 *   banc-b0 d3|d3-hbr <log>
 */
#include "exynos9820-dp.c"

void fk_reset(FILE *f);
extern int fk_sink_no_hbr2;

/* the S10e port driver's report: alt mode configured, HPD high, two lanes */
int max77705_dp_register_notifier(struct notifier_block *nb)
{
	/* as blocking_notifier_chain_register(): 0, after one call with the state */
	nb->notifier_call(nb, MAX77705_DP_CONFIGURED | MAX77705_DP_HPD, NULL);
	return 0;
}

void max77705_dp_unregister_notifier(struct notifier_block *nb) { }

int main(int argc, char **argv)
{
	const char *s = argc > 2 ? argv[1] : "";
	FILE *f = argc > 2 ? fopen(argv[2], "w") : NULL;
	static struct platform_device pd;
	struct e9820_dp *dp;
	int ret;

	if (!f || (strcmp(s, "d3") && strcmp(s, "d3-hbr")))
		return 2;
	fk_reset(f);
	fk_sink_no_hbr2 = !strcmp(s, "d3-hbr");
	if (e9820_dp_probe(&pd))
		return 1;
	dp = platform_get_drvdata(&pd);
	fprintf(f, "== allumage\n");
	ret = e9820_dp_power_on(dp);
	fprintf(f, "== entrainement\n");
	ret = ret ?: e9820_dp_train(dp);
	fprintf(f, "== mire\n");
	ret = ret ?: e9820_dp_video(dp, true, true, &e9820_dp_bist_mode);
	fprintf(f, "== extinction\n");
	e9820_dp_power_off(dp);
	fprintf(f, "RESULTAT %d rate %d lanes %u\n", ret, dp->link_rate, dp->lanes);
	return ret ? 1 : 0;
}
