// SPDX-License-Identifier: GPL-2.0
/*
 * snd-zrn-abox-b1lte: mainline's Cirrus Logic DSP support (cs_dsp, GPL-2.0),
 * built into the module from the kernel's own source (no CONFIG_CS_DSP here),
 * plus zrn_cs_dsp_load_coeff: a tuning (.bin) into a booted core, as stock
 * cirrus-cal.c's cs35l41_load_config (dsp_calibrate); cs_dsp keeps
 * cs_dsp_load_coeff static. From omonullos-beyondx b05e159,
 * audio/beyondx/build.sh l.64-77 (the same function, appended there to a copy).
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-11-24, ztOS 0.4.
 */
#include "drivers/firmware/cirrus/cs_dsp.c"

int zrn_cs_dsp_load_coeff(struct cs_dsp *dsp, const struct firmware *fw, const char *file);
int zrn_cs_dsp_load_coeff(struct cs_dsp *dsp, const struct firmware *fw, const char *file)
{
	int ret;

	mutex_lock(&dsp->pwr_lock);
	ret = cs_dsp_load_coeff(dsp, fw, file);
	mutex_unlock(&dsp->pwr_lock);
	return ret;
}
