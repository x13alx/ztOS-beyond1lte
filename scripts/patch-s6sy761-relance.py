#!/usr/bin/env python3
# Écrit pour ztOS beyond1lte, 2026-12-14 (0.6, shell 16, lot 5). Notre code.
# Lu en entier avant : s6sy761.c du 7.3.7 (556 l.) et sec_ts.c de Samsung,
# y771 (3 251 l., arbre a412cfaf8 du S10) ; le chemin est sec_ts_irq_thread
# (l.1524-1553) -> sec_ts_read_event (l.1062-1522), cas l.1165-1177, qui
# appelle sec_ts_unlocked_release_all_finger (l.2529-2577), sec_ts_reinit
# (l.910-1002) puis SENSE_ON.
"""s6sy761: sense again when the touch IC restarts on its own.

The S6SY771 has a watchdog: when it restarts by itself it sends the status
event INFO / BOOT_COMPLETE with data 0x20 and comes back with sensing off
and its touch functions reset. Samsung's sec_ts (y771) handles it in
sec_ts_read_event (sec_ts.c l.1165-1177): every finger let go, then
sec_ts_reinit (l.910-1002, which writes the touch functions with
sec_ts_set_touch_function, l.945) and SENSE_ON (l.1174). The mainline
driver ignores every status event: after such a restart the screen stops
answering touches until the next open of the input device.

This adds the same steps, with the writes the mainline driver already makes
at probe and open, and only them:
  - every finger let go (no contact stays pressed);
  - register 0x30 (touch functions) = S6SY761_MASK_TOUCH, as
    s6sy761_power_on does (Samsung: its touch_functions, l.945);
  - command 0x10 (SENSE_ON), only if the input device is open, as
    s6sy761_input_open and s6sy761_resume do (Samsung: always, l.1174; its
    input closed means the IC is off or in low power anyway);
  - a counter, "restarts" in sysfs (read only), and one warning per restart.
Samsung's other reinit steps (charger mode, cover, grip, noise, sponge,
brush, touchable area) have no counterpart in this driver and are not
added. Ear detection (patch-s6sy761-oreille.py) restores itself from the
same event; the hook runs after the event's own handling, so the order is
Samsung's: reinit, then SENSE_ON.

Applied only with RELANCE=1 (scripts/build-boot-b1lte.sh, shell 1). Must
run after patch-touch-events.py; before or after patch-s6sy761-oreille.py.
Idempotent: the marker below says it is there.
"""
from pathlib import Path
import sys

MARK = 'ztos beyond1lte: IC restart (patch-s6sy761-relance.py)'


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
    sys.exit('patch-s6sy761-relance: run patch-touch-events.py first')

edits = []

edits.append(('#define S6SY761_APPLICATION_MODE\t0xe4\n',
              '#define S6SY761_APPLICATION_MODE\t0xe4\n'
              '/* ztos beyond1lte: IC restart (patch-s6sy761-relance.py) */\n'
              '#define S6SY761_INFO_RESTARTED\t\t0x20 /* BOOT_COMPLETE data, sec_ts.c l.1168 */\n'))

edits.append(('\tu16 devid;\n',
              '\tunsigned int restarts;\t/* the IC restarted on its own */\n\tu16 devid;\n'))

HOOK = k('''
/* Samsung sec_ts.c l.1165-1177: the IC restarted on its own */
static void s6sy761_restarted(struct s6sy761_data *sdata, u8 *event)
{
        struct i2c_client *c = sdata->client;
        int i, fn, on = 0;

        if (((event[0] >> 2) & 0xf) != S6SY761_EVENT_INFO ||
            event[1] != S6SY761_INFO_BOOT_COMPLETE || event[2] != S6SY761_INFO_RESTARTED)
                return;
        sdata->restarts++;
        for (i = 0; i < sdata->tx_channel; i++) {
                input_mt_slot(sdata->input, i);
                input_mt_report_slot_inactive(sdata->input);
        }
        input_sync(sdata->input);
        fn = i2c_smbus_write_word_data(c, S6SY761_TOUCH_FUNCTION, S6SY761_MASK_TOUCH);
        scoped_guard(mutex, &sdata->input->mutex) {
                if (input_device_enabled(sdata->input))
                        on = i2c_smbus_write_byte(c, S6SY761_SENSE_ON);
                else
                        on = 1;
        }
        dev_warn(&c->dev, "IC restarted on its own (%u): touch function %d, sense on %s\\n",
                 sdata->restarts, fn, on == 1 ? "not needed (closed)" : on ? "failed" : "0");
}

static ssize_t restarts_show(struct device *dev, struct device_attribute *attr, char *buf)
{
        struct s6sy761_data *sdata = dev_get_drvdata(dev);

        return sysfs_emit(buf, "%u\\n", READ_ONCE(sdata->restarts));
}
static DEVICE_ATTR_RO(restarts);

''')
edits.append(('static void s6sy761_handle_events(struct s6sy761_data *sdata, u8 n_events)\n',
              HOOK + 'static void s6sy761_handle_events(struct s6sy761_data *sdata, u8 n_events)\n'))

# after the switch of handle_events: the event's own handling first
edits.append(('\t\tdefault:\n\t\t\tbreak;\n\t\t}\n\t}\n}\n',
              '\t\tdefault:\n\t\t\tbreak;\n\t\t}\n'
              '\t\tif (event_id == S6SY761_EVENT_ID_STATUS)\n'
              '\t\t\ts6sy761_restarted(sdata, event);\n'
              '\t}\n}\n'))

edits.append(('\tNULL\n};\nATTRIBUTE_GROUPS(s6sy761_sysfs);\n',
              '\t&dev_attr_restarts.attr,\n\tNULL\n};\nATTRIBUTE_GROUPS(s6sy761_sysfs);\n'))

for old, new in edits:
    if s.count(old) != 1:
        sys.exit('patch-s6sy761-relance: no unique match for ' + repr(old[:60]))
    s = s.replace(old, new)
if s.count(MARK) != 1:
    sys.exit('patch-s6sy761-relance: marker not found once')
path.write_text(s)
