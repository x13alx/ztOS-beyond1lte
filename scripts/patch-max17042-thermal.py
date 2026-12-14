#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-13
# (lot « BOOT de sécurité », docs/etudes/etude-surchauffe.md point 3,
# décision de x13alx). Notre code.
"""max17042: the gauge as a DT thermal sensor, for a critical trip.

Linux 7.3.7 registers the battery's thermal zone in the power_supply core
(power_supply_core.c l.1682-1705) with thermal_tripless_zone_device_register:
no trip, so the kernel never shuts down on battery heat. Our gauge node gets
#thermal-sensor-cells (exynos9820-beyond1lte-max77705.dtsi) and a DT zone
with a critical trip; this registers the gauge as that zone's sensor.

The read is the one power_supply already does (max17042_get_temperature,
register TEMP, tenths of a degree -> milli degrees, as power_supply_read_temp
l.1659-1676); nothing is written. Only when the node has
#thermal-sensor-cells (MAX77705=1); otherwise nothing changes. A failure to
register is a warning, the gauge itself still probes.

Applied to every profile, so that the source tree stays the same.
Idempotent (marker below).
"""
from pathlib import Path
import sys

MARK = 'ztos beyond1lte: DT thermal zone'
path = Path(sys.argv[1]) / 'drivers/power/supply/max17042_battery.c'
s = path.read_text()
if MARK in s:
    print('patch-max17042-thermal: already applied')
    sys.exit(0)

edits = [
    ('#include <linux/regmap.h>\n',
     '#include <linux/regmap.h>\n#include <linux/thermal.h>\n'),
    ('static int max17042_get_status(struct max17042_chip *chip, int *status)\n',
     '''/* ztos beyond1lte: DT thermal zone (scripts/patch-max17042-thermal.py) */
static int max17042_tz_get_temp(struct thermal_zone_device *tz, int *temp)
{
	struct max17042_chip *chip = thermal_zone_device_priv(tz);
	int ret, t;

	ret = max17042_get_temperature(chip, &t);
	if (ret)
		return ret;
	*temp = t * 100;
	return 0;
}

static const struct thermal_zone_device_ops max17042_tz_ops = {
	.get_temp = max17042_tz_get_temp,
};

static int max17042_get_status(struct max17042_chip *chip, int *status)
'''),
    ('''	if (IS_ERR(chip->battery))
		return dev_err_probe(dev, PTR_ERR(chip->battery),
				     "failed: power supply register\\n");
''', '''	if (IS_ERR(chip->battery))
		return dev_err_probe(dev, PTR_ERR(chip->battery),
				     "failed: power supply register\\n");

	/* ztos beyond1lte: DT thermal zone, critical trip on the battery */
	if (of_property_present(dev->of_node, "#thermal-sensor-cells")) {
		struct thermal_zone_device *tzd;

		tzd = devm_thermal_of_zone_register(dev, 0, chip, &max17042_tz_ops);
		if (IS_ERR(tzd))
			dev_warn(dev, "battery thermal zone not registered (%ld)\\n",
				 PTR_ERR(tzd));
		else
			dev_info(dev, "battery thermal zone registered\\n");
	}
'''),
]
for old, new in edits:
    if s.count(old) != 1:
        sys.exit('patch-max17042-thermal: no unique match in ' + str(path) + ': ' + old.strip()[:60])
    s = s.replace(old, new)
path.write_text(s)
print('patch-max17042-thermal: applied')
