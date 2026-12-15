#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte, 2026-12-14 (0.6, shell 16, lot 4 ; ligne 2.7,
# docs/etudes/etude-06-telephonie-son.md section 7). Notre code. Lu en entier
# avant de l'écrire : le pilote s6sy761 du 7.3.7 (556 l.), zrn-s6sy761.c de
# beyondx b05e159 (731 l.) et sec_ts.c de Samsung, y771 (3 251 l., arbre
# a412cfaf8 du S10) ; dans sec_ts_fn.c, l.1452-1542 et 5729-5738 seulement.
"""s6sy761: the S6SY771's ear detection, the call proximity of the Galaxy S10.

Samsung's own call proximity on this phone is the touch IC's, not the
sensor hub's: its device tree has support_ear_detect_mode, and sec_ts
(y771) writes ed_enable to register 0xEA (SEC_TS_SET_EAR_DETECT_MODE,
sec_ts.c l.995, sec_ts_fn.c l.1535), then reports the vendor status event
0x6A (STATUS_EVENT_VENDOR_PROXIMITY) on an input device of its own
(sec_ts.c l.1228-1236, l.2367-2370). beyondx proved it on the S10 5G
(docs/s10-5g/PROXIMITY.md, 2026-11-15): about twenty clean transitions,
touch kept working.

What this adds to the mainline driver, all of it idle until ear_detect is
written (no I2C write at probe, none from userspace reads):
  - ear_detect (rw, 0 or 1): 1 writes 0xEA = 1 (the value proven by
    beyondx; Samsung passes Android's value as is, sec_ts_fn.c l.1533);
    0 leaves low power first, then writes 0xEA = 0;
  - ear_lowpower (rw, 0 or 1, only with ear_detect): Samsung's
    sec_ts_set_lowpowermode (sec_ts.c l.2756-2830) as Samsung runs it when
    the screen goes off with ear detection on (input_close, l.2910-2911):
    0xBD (prox_power_off) 1 on the way in, 0 on the way out; 0xE4 =
    mode, 50 ms, read back, five tries; on the way in, 0x62 (clear the
    event stack); every finger let go. In touch mode the IC stops sensing
    with the panel off and "far" never comes (beyondx, call test of
    2026-11-15): this is what the call daemon uses after the screen is off;
  - ear_state (ro): the last raw value of event 0x6A, -1 if none;
  - "s6sy761 ear", an input device with SW_FRONT_PROXIMITY (1 = near).
    Raw values (beyondx, seen with the owner): touch mode 0 far, 1 near,
    2 touching; low power 4 near, 5 far. Samsung forwards the raw value
    (ABS_MT_CUSTOM) and lets Android decide;
  - in low power, coordinate events are dropped (Samsung drops them unless
    the IC is in touch mode, sec_ts.c l.1241-1251);
  - the IC reports its power state in vendor event 0x61 (sec_ts.c
    l.1204-1215: 2 touch, 5 low power, 6 sleep). If it falls to 6 while in
    low power (the panel went off after us), 0xE4 = 1 is written again, five
    times at most (beyondx, call test 3 of 2026-11-16);
  - the IC's own restart (status event INFO, BOOT_COMPLETE, data 0x20) and
    resume: 0xEA is written again, as Samsung's sec_ts_reinit does
    (l.993-1001), and low power again if it was on (l.956-966).

Applied only with OREILLE=1 (scripts/build-boot-b1lte.sh, shell 1): without
it the driver is mainline's (with patch-touch-events.py). Must run after
patch-touch-events.py. Idempotent: the marker below says it is there.
"""
from pathlib import Path
import re
import sys

MARK = 'ztos beyond1lte: ear detection (patch-s6sy761-oreille.py)'


def k(block):
    """Kernel indentation: every 8 leading spaces become a tab."""
    out = []
    for line in block.split('\n'):
        n = len(line) - len(line.lstrip(' '))
        out.append('\t' * (n // 8) + ' ' * (n % 8) + line[n:])
    return '\n'.join(out)


path = Path(sys.argv[1]) / 'drivers/input/touchscreen/s6sy761.c'
s = path.read_text()
if MARK in s:
    sys.exit(0)
if '#define S6SY761_MASK_LEFT_EVENTS\t0x1f' not in s:
    sys.exit('patch-s6sy761-oreille: run patch-touch-events.py first')

edits = []

# 1. registers and event codes
edits.append(('#define S6SY761_APPLICATION_MODE\t0xe4\n',
              '#define S6SY761_APPLICATION_MODE\t0xe4\n' + k('''
/* ztos beyond1lte: ear detection (patch-s6sy761-oreille.py); Samsung sec_ts.h (y771) */
#define S6SY761_PROX_POWER_OFF          0xbd /* SEC_TS_CMD_PROX_POWER_OFF */
#define S6SY761_SET_EAR_DETECT          0xea /* SEC_TS_SET_EAR_DETECT_MODE */
#define S6SY761_VENDOR_STATE            0x61 /* SEC_TS_VENDOR_STATE_CHANGED */
#define S6SY761_VENDOR_PROXIMITY        0x6a /* STATUS_EVENT_VENDOR_PROXIMITY */
#define S6SY761_STATE_SLEEP             0x06 /* power state "sleep" in 0x61 */
#define S6SY761_BOOT_WATCHDOG           0x20 /* BOOT_COMPLETE data: IC restarted */
#define S6SY761_EAR_TRIES               5
#define S6SY761_EAR_KICKS               5
''')))

# 2. state
edits.append(('\tu16 devid;\n\tu8 tx_channel;\n};\n',
              '\tu16 devid;\n\tu8 tx_channel;\n' + k('''
        /* ear detection: ear_lock orders sysfs, resume and the IRQ thread */
        struct mutex ear_lock;
        struct input_dev *ear;
        u8 ear_mode;            /* written to 0xEA; 0: off, nothing written */
        u8 ear_lp;              /* 1: low power, only the ear is sensed */
        u8 ear_kicks;           /* 0xE4 = 1 written again since ear_lp was set */
        int ear_raw;            /* last 0x6A value, -1: none yet */
};
''')))

# 3. coordinates dropped in low power
edits.append(('\tif (unlikely(!(event[0] & S6SY761_MASK_TID)))\n\t\treturn;\n',
              '\tif (unlikely(!(event[0] & S6SY761_MASK_TID)) || sdata->ear_lp)\n\t\treturn;\n'))

# 4. status events, before handle_events
EAR_CORE = k('''
/*
 * ztos beyond1lte: ear detection. Raw 0x6A values (beyondx, 2026-11-15):
 * touch mode 0 far, 1 near, 2 touching; low power 4 near, 5 far.
 */
static bool s6sy761_ear_near(u8 v)
{
        if (v & 4)
                return !(v & 1);
        return v != 0;
}

static void s6sy761_ear_report(struct s6sy761_data *sdata, bool near)
{
        input_report_switch(sdata->ear, SW_FRONT_PROXIMITY, near);
        input_sync(sdata->ear);
}

static void s6sy761_ear_release_all(struct s6sy761_data *sdata)
{
        int i;

        for (i = 0; i < sdata->tx_channel; i++) {
                input_mt_slot(sdata->input, i);
                input_mt_report_slot_inactive(sdata->input);
        }
        input_sync(sdata->input);
}

/* Samsung sec_ts_set_lowpowermode (sec_ts.c l.2756-2830); ear_lock held */
static int s6sy761_ear_set_lp(struct s6sy761_data *sdata, u8 on)
{
        struct i2c_client *c = sdata->client;
        u8 mode = on ? S6SY761_APP_LOW_POWER : S6SY761_APP_NORMAL;
        int ret, i, got = -1;

        ret = i2c_smbus_write_byte_data(c, S6SY761_PROX_POWER_OFF, on);
        if (ret)        /* Samsung logs it and goes on (l.766-768) */
                dev_warn(&c->dev, "ear: prox_power_off %u: %d\\n", on, ret);
        for (i = 0; i < S6SY761_EAR_TRIES; i++) {
                ret = i2c_smbus_write_byte_data(c, S6SY761_APPLICATION_MODE, mode);
                if (ret)
                        return ret;
                msleep(50);
                got = i2c_smbus_read_byte_data(c, S6SY761_APPLICATION_MODE);
                if (got == mode)
                        break;
        }
        if (got != mode) {
                dev_warn(&c->dev, "ear: power mode %u, read back %d\\n", mode, got);
                return got < 0 ? got : -EIO;
        }
        if (on) {
                ret = i2c_smbus_write_byte(c, S6SY761_CLEAR_EVENT_STACK);
                if (ret)
                        return ret;
        }
        sdata->ear_lp = on;
        sdata->ear_kicks = 0;
        s6sy761_ear_release_all(sdata);
        return 0;
}

/* the IC came back (its own restart, or resume): as Samsung's sec_ts_reinit */
static void s6sy761_ear_restore(struct s6sy761_data *sdata)
{
        struct i2c_client *c = sdata->client;
        int ret;

        if (!sdata->ear_mode)
                return;
        ret = i2c_smbus_write_byte_data(c, S6SY761_SET_EAR_DETECT, sdata->ear_mode);
        if (!ret && sdata->ear_lp) {
                ret = i2c_smbus_write_byte_data(c, S6SY761_APPLICATION_MODE,
                                                S6SY761_APP_LOW_POWER);
                msleep(50);
        }
        dev_info(&c->dev, "ear: mode %u again%s: %d\\n", sdata->ear_mode,
                 sdata->ear_lp ? ", low power" : "", ret);
}

/* status events (eid 1); ear_lock held. Off: ignored, as mainline. */
static void s6sy761_ear_status(struct s6sy761_data *sdata, u8 *event)
{
        u8 stype = (event[0] >> 2) & 0xf;
        int ret;

        if (!sdata->ear_mode)
                return;
        if (stype == S6SY761_EVENT_INFO && event[1] == S6SY761_INFO_BOOT_COMPLETE &&
            event[2] == S6SY761_BOOT_WATCHDOG) {
                s6sy761_ear_restore(sdata);
                return;
        }
        if (stype != S6SY761_EVENT_VENDOR_INFO)
                return;
        if (event[1] == S6SY761_VENDOR_STATE && event[2] == S6SY761_STATE_SLEEP &&
            sdata->ear_lp && sdata->ear_kicks < S6SY761_EAR_KICKS) {
                sdata->ear_kicks++;
                ret = i2c_smbus_write_byte_data(sdata->client, S6SY761_APPLICATION_MODE,
                                                S6SY761_APP_LOW_POWER);
                dev_info(&sdata->client->dev, "ear: low power again (panel off): %d, %u\\n",
                         ret, sdata->ear_kicks);
                return;
        }
        if (event[1] != S6SY761_VENDOR_PROXIMITY)
                return;
        if (sdata->ear_raw != event[2])
                dev_dbg(&sdata->client->dev, "ear: %u\\n", event[2]);
        sdata->ear_raw = event[2];
        s6sy761_ear_report(sdata, s6sy761_ear_near(event[2]));
}

''')
edits.append(('static void s6sy761_handle_events(struct s6sy761_data *sdata, u8 n_events)\n',
              EAR_CORE + 'static void s6sy761_handle_events(struct s6sy761_data *sdata, u8 n_events)\n'))
edits.append(('\t\tcase S6SY761_EVENT_ID_STATUS:\n\t\t\tbreak;\n',
              '\t\tcase S6SY761_EVENT_ID_STATUS:\n\t\t\ts6sy761_ear_status(sdata, event);\n\t\t\tbreak;\n'))

# 5. the IRQ thread handles events under ear_lock
edits.append(('\ts6sy761_handle_events(sdata, n_events +  1);\n',
              '\tmutex_lock(&sdata->ear_lock);\n'
              '\ts6sy761_handle_events(sdata, n_events +  1);\n'
              '\tmutex_unlock(&sdata->ear_lock);\n'))

# 6. sysfs
EAR_SYSFS = k('''
static ssize_t ear_detect_show(struct device *dev, struct device_attribute *attr, char *buf)
{
        struct s6sy761_data *sdata = dev_get_drvdata(dev);

        return sysfs_emit(buf, "%u\\n", sdata->ear_mode);
}

/* 0 or 1 only: 1 is the value proven on this IC (beyondx) */
static ssize_t ear_detect_store(struct device *dev, struct device_attribute *attr,
                                const char *buf, size_t count)
{
        struct s6sy761_data *sdata = dev_get_drvdata(dev);
        u8 val;
        int ret;

        if (kstrtou8(buf, 0, &val) || val > 1)
                return -EINVAL;
        guard(mutex)(&sdata->ear_lock);
        if (!val && sdata->ear_lp) {
                ret = s6sy761_ear_set_lp(sdata, 0);
                if (ret)
                        return ret;
        }
        ret = i2c_smbus_write_byte_data(sdata->client, S6SY761_SET_EAR_DETECT, val);
        dev_info(dev, "ear: detection %u: %d\\n", val, ret);
        if (ret)
                return ret;
        sdata->ear_mode = val;
        sdata->ear_raw = -1;
        s6sy761_ear_report(sdata, false);
        return count;
}
static DEVICE_ATTR_RW(ear_detect);

static ssize_t ear_lowpower_show(struct device *dev, struct device_attribute *attr, char *buf)
{
        struct s6sy761_data *sdata = dev_get_drvdata(dev);

        return sysfs_emit(buf, "%u\\n", sdata->ear_lp);
}

/* low power is for the ear only (Samsung: lowpower_mode || ed_enable) */
static ssize_t ear_lowpower_store(struct device *dev, struct device_attribute *attr,
                                  const char *buf, size_t count)
{
        struct s6sy761_data *sdata = dev_get_drvdata(dev);
        u8 val;
        int ret;

        if (kstrtou8(buf, 0, &val) || val > 1)
                return -EINVAL;
        guard(mutex)(&sdata->ear_lock);
        if (val && !sdata->ear_mode)
                return -EPERM;
        if (val == sdata->ear_lp)
                return count;
        ret = s6sy761_ear_set_lp(sdata, val);
        dev_info(dev, "ear: low power %u: %d\\n", val, ret);
        return ret ? ret : count;
}
static DEVICE_ATTR_RW(ear_lowpower);

static ssize_t ear_state_show(struct device *dev, struct device_attribute *attr, char *buf)
{
        struct s6sy761_data *sdata = dev_get_drvdata(dev);

        return sysfs_emit(buf, "%d\\n", READ_ONCE(sdata->ear_raw));
}
static DEVICE_ATTR_RO(ear_state);

''')
edits.append(('static struct attribute *s6sy761_sysfs_attrs[] = {\n\t&dev_attr_devid.attr,\n',
              EAR_SYSFS + 'static struct attribute *s6sy761_sysfs_attrs[] = {\n\t&dev_attr_devid.attr,\n'
              '\t&dev_attr_ear_detect.attr,\n\t&dev_attr_ear_lowpower.attr,\n\t&dev_attr_ear_state.attr,\n'))

# 7. probe: lock and the second input device, before the IRQ
edits.append(('\terr = input_register_device(sdata->input);\n\tif (err)\n\t\treturn err;\n\n'
              '\terr = devm_request_threaded_irq(',
              '\terr = input_register_device(sdata->input);\n\tif (err)\n\t\treturn err;\n' + k('''
        err = devm_mutex_init(&client->dev, &sdata->ear_lock);
        if (err)
                return err;
        sdata->ear_raw = -1;
        sdata->ear = devm_input_allocate_device(&client->dev);
        if (!sdata->ear)
                return -ENOMEM;
        sdata->ear->name = "s6sy761 ear";
        sdata->ear->id.bustype = BUS_I2C;
        input_set_capability(sdata->ear, EV_SW, SW_FRONT_PROXIMITY);
        err = input_register_device(sdata->ear);
        if (err)
                return err;
''') + '\n\terr = devm_request_threaded_irq('))

# 8. resume: ear mode again, touch mode (the IC was powered on again)
edits.append(('\tenable_irq(sdata->client->irq);\n\n\tguard(mutex)(&sdata->input->mutex);\n',
              '\tenable_irq(sdata->client->irq);\n' + k('''
        scoped_guard(mutex, &sdata->ear_lock) {
                sdata->ear_lp = 0;
                sdata->ear_kicks = 0;
                s6sy761_ear_restore(sdata);
        }
''') + '\n\tguard(mutex)(&sdata->input->mutex);\n'))

for old, new in edits:
    if s.count(old) != 1:
        sys.exit('patch-s6sy761-oreille: no unique match for ' + repr(old[:60]))
    s = s.replace(old, new)
if s.count(MARK) != 1 or re.search(r'^ {2,}\S', s, re.M):
    sys.exit('patch-s6sy761-oreille: result not as expected (marker, indentation)')
path.write_text(s)
