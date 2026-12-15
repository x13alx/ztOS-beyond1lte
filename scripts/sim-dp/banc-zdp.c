// SPDX-License-Identifier: GPL-2.0-only
/*
 * banc-zdp.c: our zdp-b1lte.c, compiled as is on the host against kstub.h
 * and fakehw.c (scripts/test-sim-dp-d3.sh). Written for ztOS by x13alx, with
 * Claude (Anthropic), 2026-12-12, ztOS 0.6 (line 13, marche D3 simulated).
 *
 *   banc-zdp sonde1|sonde0|refus1|lire|d3|d3-hbr <log>
 */
#include "zdp-b1lte.c"

void fk_reset(FILE *f);
extern unsigned long fk_count;
extern int fk_sink_no_hbr2;

static struct zdp *sonde(void)
{
	static struct platform_device pd;

	if (zdp_probe(&pd))
		return NULL;
	return platform_get_drvdata(&pd);
}

int main(int argc, char **argv)
{
	const char *s = argc > 2 ? argv[1] : "";
	FILE *f = argc > 2 ? fopen(argv[2], "w") : NULL;
	char buf[96];
	struct zdp *dp;
	int ret = 0;

	if (!f)
		return 2;
	fk_reset(f);
	if (!strcmp(s, "sonde1") || !strcmp(s, "sonde0")) {
		zdp_dry = s[5] - '0';
		dp = sonde();
		fprintf(f, "ACCES %lu\n", fk_count);
		return dp ? 0 : 1;
	}
	if (!strcmp(s, "refus1")) {		/* dry=1: every entry point */
		zdp_dry = 1;
		dp = sonde();
		zdp_port_event(&dp->nb, ZDP_PORT_CONFIGURED | ZDP_PORT_HPD | ZDP_PORT_HPD_IRQ, NULL);
		ret |= zdp_power_on(dp) != -EPERM;
		ret |= zdp_read_only(dp, buf, sizeof(buf)) != -EPERM;
		ret |= zdp_b1lte_stream_on(&dp->bridge, &zdp_bist_mode) != -EPERM;
		ret |= zdp_detect(&dp->bridge, NULL) != connector_status_disconnected;
		ret |= zdp_edid_read(&dp->bridge, NULL) != NULL;
		zdp_hpd_work(&dp->hpd_work);
		zdp_link_work(&dp->link_work.work);
		fprintf(f, "ACCES %lu\n", fk_count);
		return ret;
	}
	if (!strcmp(s, "lire")) {
		zdp_dry = 2;
		dp = sonde();
		ret = zdp_read_only(dp, buf, sizeof(buf));
		ret |= zdp_power_on(dp) != -EPERM;
		fprintf(f, "ACCES %lu\n", fk_count);
		return ret;
	}
	if (!strcmp(s, "d3") || !strcmp(s, "d3-hbr")) {
		fk_sink_no_hbr2 = !strcmp(s, "d3-hbr");
		zdp_dry = 0;
		dp = sonde();
		zdp_port_event(&dp->nb, ZDP_PORT_CONFIGURED | ZDP_PORT_HPD, NULL);
		fprintf(f, "== allumage\n");
		ret = zdp_power_on(dp);
		fprintf(f, "== entrainement\n");
		ret = ret ?: zdp_train(dp);
		fprintf(f, "== mire\n");
		ret = ret ?: zdp_video(dp, true, true, &zdp_bist_mode);
		fprintf(f, "== extinction\n");
		zdp_power_off(dp);
		fprintf(f, "RESULTAT %d rate %d lanes %u\n", ret, dp->link_rate, dp->lanes);
		return ret ? 1 : 0;
	}
	return 2;
}
