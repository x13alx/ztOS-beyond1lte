// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * zrecovery, image variant: the same screens, drawn into files instead of the
 * phone's panel, with sample data and scripted touches and key presses. Used
 * on the build machine to check the screens against the mock-ups, and to make
 * the pictures of the documentation.
 *
 *   zrecovery-image screens DIR WIDTH HEIGHT   DIR/<lang>/<n>-<name>.ppm, six languages
 *   zrecovery-image scenario                   walks through the screens, checks each step
 *   zrecovery-image bench WIDTH HEIGHT         time to draw one screen again
 *   zrecovery-image work DIR WIDTH HEIGHT      the screens new in recovery 1.2, six languages
 *   zrecovery-image sys ROOT SYSTEM STATE FILE what zr-sys.c reads under ROOT (a tree of sample files),
 *                                              printed, and the device screen drawn into FILE.ppm;
 *                                              SYSTEM and STATE may be ""
 *   zrecovery-image job ROOT WHAT [annuler]    the long action started for real under ROOT (test hooks),
 *                                              followed, and called off while it waits for the PC;
 *                                              WHAT console-on / console-off: the console's hook, followed
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#include "zr.h"

extern const uint8_t _binary_zrecovery_zpol_start[], _binary_zrecovery_zpol_end[];

/* ---- sample system ---- */

static int trace[32], traced;

static void sample_action(void *ctx, enum zr_action a)
{
	(void)ctx;
	if (traced < 32)
		trace[traced++] = a;
}

static int sample_info(void *ctx, enum zr_info what, enum zr_lang lang, char *buf, size_t size)
{
	(void)ctx;
	switch (what) {
	case ZR_I_BRAND: snprintf(buf, size, "Samsung"); break;
	case ZR_I_MODEL: snprintf(buf, size, "Galaxy S10"); break;
	case ZR_I_VARIANT: snprintf(buf, size, "SM-G973F"); break;
	case ZR_I_CODENAME: snprintf(buf, size, "beyond1lte"); break;
	/* never a real serial number or IMEI in a picture */
	case ZR_I_SERIAL:
	case ZR_I_IMEI: snprintf(buf, size, "%s", zr_tr(lang, "[lu sur l'appareil]")); break;
	case ZR_I_CPU: snprintf(buf, size, "Samsung Exynos 9820"); break;
	case ZR_I_GPU: snprintf(buf, size, "Arm Mali-G76 MP12"); break;
	case ZR_I_MEMORY_GB: snprintf(buf, size, "8"); break;
	case ZR_I_STORAGE: snprintf(buf, size, "%s", zr_tr(lang, "[marque] [référence] · UFS · [capacité réelle]")); break;
	case ZR_I_PMIC: snprintf(buf, size, "Samsung S2MPS19"); break;
	case ZR_I_CHARGER: snprintf(buf, size, "Maxim MAX77705"); break;
	case ZR_I_WIFI:
	case ZR_I_BT: snprintf(buf, size, "Broadcom BCM4375"); break;
	case ZR_I_MODEM: snprintf(buf, size, "Samsung S5000AP · LTE"); break;
	/* recovery 1.3: the values of the copy of radio of 2026-11-21 and of sessions 1 and 4 (revision) */
	case ZR_I_MODEM_FW: snprintf(buf, size, "G973FXXSGHWC2"); break;
	case ZR_I_BOARD_REV: snprintf(buf, size, "0xaa (%s)", zr_tr(lang, "valeur de ztOS")); break;
	case ZR_I_MODEM_PARTS: snprintf(buf, size, "radio 50 · efs 20 · sec_efs 20 · cpefs 6"); break;
	case ZR_I_NV: snprintf(buf, size, "%s", zr_tr(lang, "pas encore faite")); break;
	default: return 0;
	}
	return 1;
}

static size_t sample_log(void *ctx, enum zr_log_tab tab, const struct zr_log_line **lines)
{
	static const struct zr_log_line kernel[] = {
		{ "[ 0.000] Linux version 7.3.7-ztos-0.5.2", 0 }, { "[ 0.412] exynos9820: clocks ready", 0 },
		{ "[ 1.214] ufshcd: partitions found", 0 }, { "[ 1.630] s2mps19: 27 outputs", 0 },
		{ "[ 2.031] max77705: revision read", 0 }, { "[ 2.455] panfrost: Mali-G76 ready", 0 },
		{ "[ 3.102] brcmfmac: firmware loaded", 0 }, { "[ 3.870] hci_uart_bcm: firmware loaded", 0 },
		{ "[ 4.216] zrn-abox: sound card ready", 0 }, { "[ 5.402] zrn-modem: online", 0 },
		{ "[ 6.008] zrn-modem: SIM read", 0 }, { "[ 7.331] systemd: graphical target", 0 },
		{ "[ 9.118] ztmetro: slow start (2.1 s)", 1 }, { "[ 9.640] ztmetro: home screen shown", 0 },
		{ "[12.204] zsleepd: nothing keeps it awake", 0 }, { "[48.917] kernel: shutdown requested", 0 },
		{ "[49.350] systemd: clean shutdown", 0 }, { "[50.022] reboot: recovery", 0 },
	};
	static const struct zr_log_line system[] = {
		{ "systemd[1]: Reached target graphical.target", 0 }, { "ztmetro[412]: home screen shown", 0 },
	};

	/* a log longer than the screen, to scroll through */
	static struct zr_log_line longer[18 + 60];
	static char more[60][48];

	(void)ctx;
	if (tab == ZR_LOG_KERNEL) {
		memcpy(longer, kernel, sizeof(kernel));
		for (int i = 0; i < 60; i++) {
			snprintf(more[i], sizeof(more[i]), "[%2d.%03d] sample: line %d of 60", 51 + i / 10, i * 97 % 1000, i + 1);
			longer[18 + i] = (struct zr_log_line){ more[i], 0 };
		}
		*lines = longer;
		return 18 + 60;
	}
	if (tab == ZR_LOG_SYSTEM) {
		*lines = system;
		return sizeof(system) / sizeof(system[0]);
	}
	*lines = NULL;
	return 0;
}

static enum zr_job sample_state;
static const char *sample_line = "";

static enum zr_job sample_job(void *ctx, char *line, size_t size)
{
	(void)ctx;
	snprintf(line, size, "%s", sample_line);
	return sample_state;
}

static enum zr_data sample_data_state = ZR_DATA_VALID;

static enum zr_data sample_data(void *ctx)
{
	(void)ctx;
	return sample_data_state;
}

/* the journal of the work: what zflash says while it copies the system; sample_wl_more lines more when it grows */
static int sample_wl_more;

static size_t sample_worklog(void *ctx, const struct zr_log_line **lines)
{
	static const char *const head[] = {
		"== reinstall 09:41:02", "zflash: debut, mode ufs, tranches de 256 Mio, ports 5560/5561",
		"zflash: cible /dev/sda25 (5976883200 octets)", "zflash: pret : en attente du PC (scripts/flash-userdata.sh ou flash-systeme.sh)",
		"zflash: MANIFEST 2818572288 11 -> OK manifeste : 2818572288 octets, 11 tranches, cible /dev/sda25 (5976883200 octets)",
	};
	static struct zr_log_line out[5 + 12 + 2 * 40];
	static char more[12 + 2 * 40][96];
	int n = 0, k = 0;

	(void)ctx;
	for (size_t i = 0; i < sizeof(head) / sizeof(head[0]); i++)
		out[n++] = (struct zr_log_line){ head[i], 0 };
	for (int i = 0; i < 11; i++, k++) {
		snprintf(more[k], sizeof(more[k]), "zflash: HASH %d -> HASH %d 5f0c...%02d diff", i, i, i);
		out[n++] = (struct zr_log_line){ more[k], 0 };
	}
	snprintf(more[k], sizeof(more[k]), "zflash: WIPE0 : tranche 0 mise a zero sur /dev/sda25");
	out[n++] = (struct zr_log_line){ more[k++], 0 };
	/* tranches 1 to 5 written, the sixth on its way (the pictures: "6 / 11"); the scenario makes it longer */
	for (int i = 1; i <= 5 + 4 * sample_wl_more && i <= 40; i++) {
		snprintf(more[k], sizeof(more[k]), "zflash: tranche %d : ecriture sur /dev/sda25 a %d Mio", i, i * 256);
		out[n++] = (struct zr_log_line){ more[k++], 0 };
		snprintf(more[k], sizeof(more[k]), "zflash: WRITE %d -> WRITE %d 9a1e...%02d ok", i, i, i);
		out[n++] = (struct zr_log_line){ more[k++], 0 };
	}
	*lines = out;
	return (size_t)n;
}

static int sample_battery(void *ctx, int *percent, int *ma)
{
	(void)ctx;
	*percent = 78;
	*ma = -310;
	return 1;
}

/* the serial console of ztOS, as the data would say; and whether the last change failed */
static enum zr_console sample_console_state = ZR_CONSOLE_OFF;
static int sample_console_failed;

static enum zr_console sample_console(void *ctx, int *failed)
{
	(void)ctx;
	*failed = sample_console_failed;
	return sample_console_state;
}

static const struct zr_ops sample = {
	.info = sample_info, .log = sample_log, .action = sample_action, .job = sample_job, .battery = sample_battery,
	.data = sample_data, .worklog = sample_worklog, .console = sample_console,
	.version = "0.5.2", .version_from_system = 1, .kernel = "7.3.7",
};

/* ---- screens to files ---- */

static int write_ppm(const struct zr_canvas *c, const char *path)
{
	FILE *f = fopen(path, "wb");

	if (!f)
		return -1;
	fprintf(f, "P6\n%d %d\n255\n", c->w, c->h);
	for (size_t i = 0; i < (size_t)c->w * c->h; i++) {
		const unsigned char rgb[3] = { c->px[i] >> 16, c->px[i] >> 8, c->px[i] };

		fwrite(rgb, 1, 3, f);
	}
	return fclose(f);
}

static int screens(const char *dir, int w, int h)
{
	static const char *const codes[ZR_LANGS] = { "en", "fr", "de", "it", "es", "pt" };
	static const char *const names[] = { "1-langue", "2-avertissement", "3-accueil", "4-confirmation", "5-journaux", "6-appareil" };
	struct zr_canvas c;
	struct zr_ui ui;
	char path[512];

	if (zr_canvas_init(&c, w, h))
		return 1;
	mkdir(dir, 0755);
	for (int l = 0; l < ZR_LANGS; l++) {
		snprintf(path, sizeof(path), "%s/%s", dir, codes[l]);
		mkdir(path, 0755);
		for (int s = ZR_S_LANG; s <= ZR_S_DEVICE; s++) {
			zr_ui_init(&ui, &sample);
			ui.lang = l;
			ui.screen = s;
			if (s == ZR_S_CONFIRM) {	/* the word, two letters short: the button is still off */
				const char *word = zr_tr(l, "effacer");

				snprintf(ui.word, sizeof(ui.word), "%.*s", (int)strlen(word) - 2, word);
			}
			zr_ui_draw(&ui, &c, 0);
			zr_ui_draw(&ui, &c, 1000);	/* once the screen has come in */
			snprintf(path, sizeof(path), "%s/%s/%s.ppm", dir, codes[l], names[s]);
			if (write_ppm(&c, path)) {
				perror(path);
				return 1;
			}
		}
	}
	printf("IMAGES_OK : %d images %dx%d\n", ZR_LANGS * 6, w, h);
	return 0;
}

/*
 * The screens of recovery 1.2, in the six languages, DIR/<lang>/<name>.ppm:
 * the reinstallation's confirmation (switch on, off, no data found), the
 * follow-up screen (waiting with "cancel", cancelling, copying, done, reset,
 * failed), the journal of the work, the device screen.
 */
static int work(const char *dir, int w, int h)
{
	static const char *const codes[ZR_LANGS] = { "en", "fr", "de", "it", "es", "pt" };
	static const struct {
		const char *name, *line;
		enum zr_screen screen;
		enum zr_job state;
		enum zr_data data;
		int reinstall, keep, cancelling;
		long now;
		enum zr_console console;
		int console_failed;
	} shots[] = {
		{ "4-confirmation-garder", "", ZR_S_CONFIRM, ZR_JOB_NONE, ZR_DATA_VALID, 1, 1, 0, 1000, ZR_CONSOLE_OFF, 0 },
		{ "4-confirmation-effacer", "", ZR_S_CONFIRM, ZR_JOB_NONE, ZR_DATA_VALID, 1, 0, 0, 1000, ZR_CONSOLE_OFF, 0 },
		{ "4-confirmation-sans-donnees", "", ZR_S_CONFIRM, ZR_JOB_NONE, ZR_DATA_NONE, 1, 1, 0, 1000, ZR_CONSOLE_OFF, 0 },
		{ "6-appareil", "", ZR_S_DEVICE, ZR_JOB_NONE, ZR_DATA_VALID, 0, 1, 0, 1000, ZR_CONSOLE_OFF, 0 },
		{ "7-suivi-attente", "attente", ZR_S_WORK, ZR_JOB_RUNNING, ZR_DATA_VALID, 1, 1, 0, 2400, ZR_CONSOLE_OFF, 0 },
		{ "7-suivi-annulation", "attente", ZR_S_WORK, ZR_JOB_RUNNING, ZR_DATA_VALID, 1, 1, 1, 2400, ZR_CONSOLE_OFF, 0 },
		{ "7-suivi-copie", "ecriture 6 11", ZR_S_WORK, ZR_JOB_RUNNING, ZR_DATA_VALID, 1, 1, 0, 2900, ZR_CONSOLE_OFF, 0 },
		{ "7-suivi-termine", "", ZR_S_WORK, ZR_JOB_DONE, ZR_DATA_VALID, 1, 1, 0, 3000, ZR_CONSOLE_OFF, 0 },
		{ "7-suivi-remise-a-zero", "effacement", ZR_S_WORK, ZR_JOB_RUNNING, ZR_DATA_VALID, 0, 1, 0, 3300, ZR_CONSOLE_OFF, 0 },
		{ "7-suivi-echec", "", ZR_S_WORK, ZR_JOB_FAILED, ZR_DATA_VALID, 1, 1, 0, 3000, ZR_CONSOLE_OFF, 0 },
		{ "8-journal-travail", "ecriture 6 11", ZR_S_WORKLOG, ZR_JOB_RUNNING, ZR_DATA_VALID, 1, 1, 0, 2900, ZR_CONSOLE_OFF, 0 },
		/* the serial console of ztOS on the home screen */
		{ "3-accueil-console-eteinte", "", ZR_S_HOME, ZR_JOB_NONE, ZR_DATA_VALID, 0, 1, 0, 1000, ZR_CONSOLE_OFF, 0 },
		{ "3-accueil-console-allumee", "", ZR_S_HOME, ZR_JOB_NONE, ZR_DATA_VALID, 0, 1, 0, 1000, ZR_CONSOLE_ON, 0 },
		{ "3-accueil-console-modification", "", ZR_S_HOME, ZR_JOB_NONE, ZR_DATA_VALID, 0, 1, 0, 1000, ZR_CONSOLE_BUSY, 0 },
		{ "3-accueil-console-refus", "", ZR_S_HOME, ZR_JOB_NONE, ZR_DATA_VALID, 0, 1, 0, 1000, ZR_CONSOLE_OFF, 1 },
		{ "3-accueil-console-jamais-demarre", "", ZR_S_HOME, ZR_JOB_NONE, ZR_DATA_VALID, 0, 1, 0, 1000, ZR_CONSOLE_NEVER_STARTED, 0 },
	};
	const size_t count = sizeof(shots) / sizeof(shots[0]);
	struct zr_canvas c;
	struct zr_ui ui;
	char path[512];

	if (zr_canvas_init(&c, w, h))
		return 1;
	mkdir(dir, 0755);
	for (int l = 0; l < ZR_LANGS; l++) {
		snprintf(path, sizeof(path), "%s/%s", dir, codes[l]);
		mkdir(path, 0755);
		for (size_t i = 0; i < count; i++) {
			zr_ui_init(&ui, &sample);
			ui.lang = l;
			ui.screen = shots[i].screen;
			ui.reinstall = shots[i].reinstall;
			ui.data = shots[i].data;
			ui.keep_data = shots[i].keep;
			ui.cancelling = shots[i].cancelling;
			ui.follow = 1;
			if (shots[i].screen == ZR_S_CONFIRM) {	/* the word, two letters short */
				const char *word = zr_tr(l, "installer");

				snprintf(ui.word, sizeof(ui.word), "%.*s", (int)strlen(word) - 2, word);
			}
			sample_state = shots[i].state;
			sample_line = shots[i].line;
			sample_console_state = shots[i].console;
			sample_console_failed = shots[i].console_failed;
			zr_ui_draw(&ui, &c, 0);
			zr_ui_draw(&ui, &c, shots[i].now);
			snprintf(path, sizeof(path), "%s/%s/%s.ppm", dir, codes[l], shots[i].name);
			if (write_ppm(&c, path)) {
				perror(path);
				return 1;
			}
		}
	}
	sample_state = ZR_JOB_NONE;
	sample_line = "";
	sample_console_state = ZR_CONSOLE_OFF;
	sample_console_failed = 0;
	printf("IMAGES_OK : %zu images %dx%d\n", ZR_LANGS * count, w, h);
	return 0;
}

/* ---- scenario ---- */

static int failed;
static struct zr_canvas sc;
static struct zr_ui su;

static void check(const char *what, int ok)
{
	printf("  %s %s\n", ok ? "ok  " : "FAIL", what);
	failed += !ok;
}

static long clock_ms;

/* Draws once everything has stopped moving. */
static void settle(void)
{
	zr_ui_draw(&su, &sc, clock_ms);
	clock_ms += 1000;
	zr_ui_draw(&su, &sc, clock_ms);
}

static const struct zr_hot *target(int id)
{
	settle();
	for (int i = 0; i < su.hots; i++)
		if (su.hot[i].id == id)
			return &su.hot[i];
	check("a touch target is missing", 0);
	return &su.hot[0];
}

static int has_target(int id)
{
	settle();
	for (int i = 0; i < su.hots; i++)
		if (su.hot[i].id == id)
			return 1;
	return 0;
}

static void touch_id(int id)
{
	const struct zr_hot *h = target(id);
	const float x = h->x + h->w / 2, y = h->y + h->h / 2;

	zr_ui_event(&su, ZR_EV_PRESS, x, y);
	zr_ui_event(&su, ZR_EV_RELEASE, x, y);
	settle();
}

static void key(enum zr_event ev)
{
	settle();
	zr_ui_event(&su, ev, 0, 0);
	settle();
}

static uint32_t sum(void)
{
	uint32_t s = 0;

	for (size_t i = 0; i < (size_t)sc.w * sc.h; i++)
		s = s * 31 + sc.px[i];
	return s;
}

static const int installer[] = { 7, 25, 11, 4, 0, 18, 18, 2, 3 };	/* i n s t a l l e r, French keyboard */

/* from home, the reinstall tile, the word: the confirmation ready to go */
static void to_reinstall(enum zr_data data)
{
	sample_data_state = data;
	touch_id(4);
	for (int i = 0; i < 9; i++)
		touch_id(200 + installer[i]);
}

/* recovery 1.2: the switch "keep my data", cancelling while waiting for the PC, the journal of the work */
static void scenario_12(void)
{
	zr_ui_init(&su, &sample);
	su.lang = ZR_FR;
	su.screen = ZR_S_HOME;
	sample_state = ZR_JOB_NONE;
	sample_line = "";

	/* the switch */
	traced = 0;
	to_reinstall(ZR_DATA_VALID);
	check("valid data: the switch 'garder mes données' is offered, on", su.data == ZR_DATA_VALID && has_target(4) && su.keep_data);
	sample_state = ZR_JOB_RUNNING;
	sample_line = "attente";
	touch_id(2);
	check("switch left on: reinstallation keeping the data", traced == 1 && trace[0] == ZR_ACT_REINSTALL && su.screen == ZR_S_WORK);
	sample_state = ZR_JOB_NONE;
	su.screen = ZR_S_HOME;
	traced = 0;
	to_reinstall(ZR_DATA_VALID);
	touch_id(4);
	check("one touch turns it off", !su.keep_data && !traced);
	touch_id(4);
	touch_id(4);
	check("and on and off again", !su.keep_data);
	{
		uint32_t off;

		settle();
		off = sum();
		touch_id(4);
		check("the screen says something else once it is on again", sum() != off);
		touch_id(4);
	}
	sample_state = ZR_JOB_RUNNING;
	touch_id(2);
	check("switch turned off: reinstallation erasing the data, asked once", traced == 1 && trace[0] == ZR_ACT_REINSTALL_FRESH);
	sample_state = ZR_JOB_NONE;
	su.screen = ZR_S_HOME;
	traced = 0;
	to_reinstall(ZR_DATA_NONE);
	check("no ztOS data: no switch", !has_target(4));
	sample_state = ZR_JOB_RUNNING;
	touch_id(2);
	check("and the data are created, never erased", traced == 1 && trace[0] == ZR_ACT_REINSTALL);
	sample_state = ZR_JOB_NONE;
	su.screen = ZR_S_HOME;
	traced = 0;
	to_reinstall(ZR_DATA_UNKNOWN);
	check("data unreadable: no switch either", !has_target(4));
	sample_state = ZR_JOB_RUNNING;
	touch_id(2);
	check("and nothing is erased", traced == 1 && trace[0] == ZR_ACT_REINSTALL);
	sample_state = ZR_JOB_NONE;
	su.screen = ZR_S_HOME;
	traced = 0;
	touch_id(5);
	check("the reset has no switch", su.screen == ZR_S_CONFIRM && !su.reinstall && !has_target(4));
	touch_id(1);

	/* cancelling */
	traced = 0;
	to_reinstall(ZR_DATA_VALID);
	sample_state = ZR_JOB_RUNNING;
	sample_line = "attente";
	touch_id(2);
	traced = 0;
	check("waiting for the PC: 'annuler' is offered", has_target(5) && has_target(4));
	touch_id(5);
	check("'annuler' asks the system once", traced == 1 && trace[0] == ZR_ACT_CANCEL && su.cancelling);
	check("then the button is gone, the screen stays", !has_target(5) && su.screen == ZR_S_WORK);
	touch_id(4);
	touch_id(4);
	check("still no button after a look at the journal", !has_target(5) && traced == 1);
	sample_state = ZR_JOB_CANCELLED;
	settle();
	check("called off: home again", su.screen == ZR_S_HOME && !su.cancelling);
	sample_state = ZR_JOB_NONE;
	traced = 0;
	to_reinstall(ZR_DATA_VALID);
	sample_state = ZR_JOB_RUNNING;
	sample_line = "attente";
	touch_id(2);
	check("a new reinstallation can be called off again", has_target(5));
	sample_line = "verification";
	check("once the PC has sent its list: no 'annuler'", !has_target(5));
	sample_line = "ecriture 1 11";
	check("while it writes: no 'annuler'", !has_target(5));

	/* the journal of the work */
	sample_wl_more = 4;	/* longer than its box */
	traced = 0;
	touch_id(4);
	check("the ring opens the journal of the work, on its last lines",
	      su.screen == ZR_S_WORKLOG && su.scroll_max > 0 && su.scroll == su.scroll_max && su.follow);
	check("its own ring is there, and the log box", has_target(4) && has_target(3));
	check("the work goes on: nothing asked of the system", !traced);
	{
		const struct zr_hot *box = target(3);
		const float x = box->x + 50, y = box->y + 40;
		float was;

		zr_ui_event(&su, ZR_EV_PRESS, x, y);
		zr_ui_event(&su, ZR_EV_DRAG, x, y + 200);
		zr_ui_event(&su, ZR_EV_RELEASE, x, y + 200);
		settle();
		check("dragging down goes back up the journal, and stops following", su.scroll == su.scroll_max - 200 && !su.follow);
		was = su.scroll;
		sample_wl_more = 6;
		settle();
		check("it grows: the view stays where the finger left it", su.scroll == was && su.scroll_max > was + 200);
		zr_ui_event(&su, ZR_EV_PRESS, x, y + 200);
		zr_ui_event(&su, ZR_EV_DRAG, x, y - 9000);
		zr_ui_event(&su, ZR_EV_RELEASE, x, y - 9000);
		settle();
		check("back at the end, it follows again", su.follow && su.scroll == su.scroll_max);
		was = su.scroll_max;
		sample_wl_more = 8;
		settle();
		check("and keeps to the last line as it grows", su.scroll == su.scroll_max && su.scroll_max > was);
		sample_wl_more = 0;
	}
	check("no rest while the work goes on, even on the journal", !zr_ui_rest(&su, clock_ms + ZR_REST_MS + 1000) && !su.asleep);
	key(ZR_EV_SELECT);
	while (su.hot[su.focus].id != 3)
		key(ZR_EV_DOWN);
	key(ZR_EV_SELECT);
	key(ZR_EV_UP);
	check("power on the box, volume up: the keys scroll the journal", su.scrolling && su.scroll < su.scroll_max && !su.follow);
	key(ZR_EV_SELECT);
	while (su.hot[su.focus].id != 4)
		key(ZR_EV_DOWN);
	key(ZR_EV_SELECT);
	check("the ring, with the keys: back to the mark and the step", su.screen == ZR_S_WORK && !traced);
	sample_state = ZR_JOB_DONE;
	touch_id(4);
	check("once done, the journal is still there", su.screen == ZR_S_WORKLOG);
	touch_id(4);
	check("and the ring comes back to 'redémarrer'", su.screen == ZR_S_WORK && has_target(1));
	sample_state = ZR_JOB_NONE;
	sample_line = "";
	sample_data_state = ZR_DATA_VALID;
}

/* recovery 1.2: the serial console of ztOS, its switch on the home screen */
static void scenario_console(void)
{
	static const enum zr_console no_switch[] = { ZR_CONSOLE_BUSY, ZR_CONSOLE_NO_DATA, ZR_CONSOLE_NEVER_STARTED, ZR_CONSOLE_UNKNOWN };

	zr_ui_init(&su, &sample);
	su.lang = ZR_FR;
	su.screen = ZR_S_HOME;
	sample_console_state = ZR_CONSOLE_OFF;
	sample_console_failed = 0;
	traced = 0;
	check("console off: its switch is there", has_target(8));
	touch_id(8);
	check("touched: the console asked on, once", traced == 1 && trace[0] == ZR_ACT_CONSOLE_ON);
	check("the knob stays where the data say until they say otherwise", su.console_shown == ZR_CONSOLE_OFF && !zr_ui_busy(&su, clock_ms));
	sample_console_state = ZR_CONSOLE_BUSY;
	check("being changed: no switch", !has_target(8));
	check("and the screen is drawn again until it is read", zr_ui_busy(&su, clock_ms + 5000));
	{	/* the keys go through the targets only: none of them is the console */
		int found = 0;

		settle();
		for (int i = 0; i < su.hots; i++)
			found |= su.hot[i].id == 8;
		check("nor by the keys", !found && su.hots == 8);
	}
	zr_ui_init(&su, &sample);
	su.lang = ZR_FR;
	su.screen = ZR_S_HOME;
	sample_console_state = ZR_CONSOLE_OFF;
	settle();
	sample_console_state = ZR_CONSOLE_ON;
	zr_ui_draw(&su, &sc, clock_ms);
	check("read on: the knob slides", su.console_shown == ZR_CONSOLE_ON && zr_ui_busy(&su, clock_ms + 60));
	settle();
	check("and comes to rest", !zr_ui_busy(&su, clock_ms));
	traced = 0;
	touch_id(8);
	check("touched: the console asked off, once", traced == 1 && trace[0] == ZR_ACT_CONSOLE_OFF);
	for (size_t i = 0; i < sizeof(no_switch) / sizeof(no_switch[0]); i++) {
		sample_console_state = no_switch[i];
		traced = 0;
		check(i == 0 ? "busy: nothing to touch" : i == 1 ? "no data: nothing to touch" :
		      i == 2 ? "ztOS never started on the data: nothing to touch" : "unreadable: nothing to touch",
		      !has_target(8) && !traced);
	}
	sample_console_state = ZR_CONSOLE_OFF;
	sample_console_failed = 1;
	check("a refused change: the switch is still there, to try again", has_target(8));
	sample_console_failed = 0;
	/* the keys: from the USB shell, down to the console, then the device information */
	zr_ui_init(&su, &sample);
	su.lang = ZR_FR;
	su.screen = ZR_S_HOME;
	settle();
	su.focus_shown = 1;
	su.focus = 6;
	key(ZR_EV_DOWN);
	check("volume down from the USB shell: the console", su.hot[su.focus].id == 8);
	key(ZR_EV_DOWN);
	check("then the device information, still the last entry", su.hot[su.focus].id == 7 && su.focus == su.hots - 1);
	/* every language, the longest state: the device row still clear of the notes at the bottom */
	for (int l = 0; l < ZR_LANGS; l++) {
		const enum zr_console st[] = { ZR_CONSOLE_ON, ZR_CONSOLE_NEVER_STARTED };
		int fits = 1;

		for (int k = 0; k < 2; k++) {
			const struct zr_hot *d;

			zr_ui_init(&su, &sample);
			su.lang = l;
			su.screen = ZR_S_HOME;
			sample_console_state = st[k];
			d = target(7);
			fits &= d->y + d->h + 8 <= 823 - 20 - (2 * 12 * zr_line(ZR_REGULAR) + 4);	/* the two notes */
		}
		check(zr_lang_names[l], fits);
	}
	sample_console_state = ZR_CONSOLE_OFF;
}

static int scenario(void)
{
	if (zr_canvas_init(&sc, 390, 823))	/* the phone's proportions: 1440 x 3040 */
		return 1;
	zr_ui_init(&su, &sample);
	settle();
	check("starts on the language screen, in English", su.screen == ZR_S_LANG && su.lang == ZR_EN);
	touch_id(ZR_FR);
	check("touching Français selects it", su.lang == ZR_FR && su.screen == ZR_S_LANG);
	touch_id(100);
	check("OK opens the notice", su.screen == ZR_S_NOTICE);
	touch_id(1);
	check("'langue' goes back to the language screen", su.screen == ZR_S_LANG);
	touch_id(100);
	touch_id(2);
	check("'continuer' opens the home screen", su.screen == ZR_S_HOME);
	check("the USB shell is off when the recovery starts", !su.usb_shell);
	touch_id(6);
	check("the switch turns the USB shell on", su.usb_shell && traced == 1 && trace[0] == ZR_ACT_USB_SHELL_ON);
	touch_id(6);
	check("and off again", !su.usb_shell && trace[1] == ZR_ACT_USB_SHELL_OFF);
	touch_id(7);
	check("device information opens", su.screen == ZR_S_DEVICE);
	touch_id(2);
	check("and comes back", su.screen == ZR_S_HOME);
	touch_id(3);
	check("logs open on the kernel tab", su.screen == ZR_S_LOGS && su.tab == ZR_LOG_KERNEL);
	{	/* the log is longer than its box: finger, then keys */
		const struct zr_hot *box = target(3);
		const float x = box->x + 50, y = box->y + box->h - 20;
		uint32_t top = sum();

		check("the kernel log is longer than its box", su.scroll_max > 100 && su.scroll == 0);
		zr_ui_event(&su, ZR_EV_PRESS, x, y);
		zr_ui_event(&su, ZR_EV_DRAG, x, y - 150);
		zr_ui_event(&su, ZR_EV_RELEASE, x, y - 150);
		settle();
		check("dragging up scrolls the log by the same distance", su.scroll == 150 && sum() != top);
		zr_ui_event(&su, ZR_EV_PRESS, x, y);
		zr_ui_event(&su, ZR_EV_DRAG, x, y - 9000);
		zr_ui_event(&su, ZR_EV_RELEASE, x, y - 9000);
		settle();
		check("it stops at the end", su.scroll == su.scroll_max);
		zr_ui_event(&su, ZR_EV_PRESS, x, y - 300);
		zr_ui_event(&su, ZR_EV_DRAG, x, y + 9000);
		zr_ui_event(&su, ZR_EV_RELEASE, x, y + 9000);
		settle();
		check("and at the start, where the picture is the first one again", su.scroll == 0 && sum() == top);
		key(ZR_EV_SELECT);
		while (su.hot[su.focus].id != 3)
			key(ZR_EV_DOWN);
		key(ZR_EV_SELECT);
		check("power on the log box: the volume keys now scroll", su.scrolling);
		key(ZR_EV_DOWN);
		key(ZR_EV_DOWN);
		check("volume down twice: two steps down", su.scroll == 224);
		key(ZR_EV_UP);
		check("volume up: one step back", su.scroll == 112);
		key(ZR_EV_SELECT);
		key(ZR_EV_DOWN);
		check("power again: the keys move the focus again (to \"back\")", !su.scrolling && su.scroll == 112 && su.hot[su.focus].id == 2);
	}
	touch_id(12);
	check("the crash tab is selected, from its top", su.tab == ZR_LOG_CRASH && su.scroll == 0);
	{
		int copy = 0;

		for (int i = 0; i < su.hots; i++)
			copy |= su.hot[i].id == 1;
		check("no \"copy over USB\" any more on the logs screen (2026-12-14)", !copy);
	}
	touch_id(2);
	touch_id(5);
	check("reset opens the confirmation", su.screen == ZR_S_CONFIRM && !su.word[0]);
	traced = 0;
	touch_id(2);
	check("the action button does nothing without the word", su.screen == ZR_S_CONFIRM && !traced);
	/* French keyboard: a z e r t y u i o p / q s d f g h j k l m / w x c v b n */
	{
		static const int effacer[] = { 2, 13, 13, 0, 22, 2, 3 };
		static const int effacee[] = { 2, 13, 13, 0, 22, 2, 2 };

		for (int i = 0; i < 7; i++)
			touch_id(200 + effacee[i]);
		touch_id(2);
		check("a wrong word does nothing", !strcmp(su.word, "effacee") && su.screen == ZR_S_CONFIRM && !traced);
		touch_id(3);
		check("backspace removes a letter", !strcmp(su.word, "efface"));
		for (int i = 0; i < 7; i++)
			touch_id(3);
		check("backspace on an empty word is harmless", !su.word[0]);
		for (int i = 0; i < 7; i++)
			touch_id(200 + effacer[i]);
		touch_id(200);
		check("no more letters than the word has", !strcmp(su.word, "effacer"));
		touch_id(1);
		check("cancel leaves without acting, the word is forgotten", su.screen == ZR_S_HOME && !traced);
		touch_id(5);
		check("the confirmation starts empty again", !su.word[0]);
		for (int i = 0; i < 7; i++)
			touch_id(200 + effacer[i]);
		sample_state = ZR_JOB_RUNNING;
		sample_line = "effacement";
		touch_id(2);
		check("the full word, then the button: one reset asked, and its screen", traced == 1 && trace[0] == ZR_ACT_RESET && su.screen == ZR_S_WORK && !su.reinstall);
		check("no way out while it runs: the ring of the journal only", su.hots == 1 && su.hot[0].id == 4 && zr_ui_busy(&su, clock_ms));
		check("no 'cancel' during a reset", !has_target(5));
		sample_state = ZR_JOB_DONE;
		settle();
		check("once done, 'retour' and 'redémarrer' are offered, and the ring", su.hots == 3 && has_target(4));
		traced = 0;
		touch_id(1);
		check("'redémarrer' asks for a restart, once", traced == 1 && trace[0] == ZR_ACT_RESTART);
		touch_id(3);
		check("'retour' leads home", su.screen == ZR_S_HOME);
		/* reinstallation: its own word */
		traced = 0;
		touch_id(4);
		check("the reinstall tile opens its confirmation", su.screen == ZR_S_CONFIRM && su.reinstall);
		for (int i = 0; i < 7; i++)
			touch_id(200 + effacer[i]);
		touch_id(2);
		check("the reset word does not start a reinstallation", !traced && su.screen == ZR_S_CONFIRM);
		for (int i = 0; i < 9; i++)
			touch_id(3);
		{
			for (int i = 0; i < 9; i++)
				touch_id(200 + installer[i]);
		}
		sample_state = ZR_JOB_RUNNING;
		sample_line = "ecriture 3 23";
		touch_id(2);
		check("'installer', then the button: one reinstallation asked", traced == 1 && trace[0] == ZR_ACT_REINSTALL && su.screen == ZR_S_WORK && su.reinstall);
		check("no way out while it writes, and the mark is moving", su.hots == 1 && su.hot[0].id == 4 && zr_ui_busy(&su, clock_ms));
		sample_state = ZR_JOB_DONE;
		settle();
		check("installed: one button, 'redémarrer', and the ring", su.hots == 2 && has_target(1) && has_target(4));
		traced = 0;
		touch_id(1);
		check("which asks for a restart and nothing else", traced == 1 && trace[0] == ZR_ACT_RESTART && su.screen == ZR_S_WORK);
		sample_state = ZR_JOB_FAILED;
		settle();
		check("after a failure: 'journaux' and 'retour', and the ring", su.hots == 3);
		touch_id(3);
		check("'retour' leads home", su.screen == ZR_S_HOME);
		sample_state = ZR_JOB_NONE;
	}
	{	/* a finger that slides away does not press */
		const struct zr_hot *h = target(1);
		const float x = h->x + 10, y = h->y + 10;

		traced = 0;
		zr_ui_event(&su, ZR_EV_PRESS, x, y);
		zr_ui_draw(&su, &sc, clock_ms);
		check("a tile under the finger is marked", su.pressed >= 0 && su.hot[su.pressed].id == 1);
		zr_ui_event(&su, ZR_EV_DRAG, x + 60, y);
		zr_ui_event(&su, ZR_EV_RELEASE, x + 60, y);
		settle();
		check("sliding off a tile does not trigger it", !traced && su.pressed < 0);
	}
	{	/* motion: a screen comes in, then stands still, identical to a plain draw */
		uint32_t still, moving;

		settle();
		still = sum();
		touch_id(7);
		touch_id(2);			/* back on the home screen, settled */
		check("after the motion the screen is exactly the plain one", sum() == still && !zr_ui_busy(&su, clock_ms));
		zr_ui_event(&su, ZR_EV_PRESS, target(7)->x + 5, target(7)->y + 5);
		zr_ui_event(&su, ZR_EV_RELEASE, target(7)->x + 5, target(7)->y + 5);
		zr_ui_draw(&su, &sc, clock_ms);
		zr_ui_draw(&su, &sc, clock_ms + 60);
		moving = sum();
		check("a third of the way, the screen is still moving", zr_ui_busy(&su, clock_ms + 60));
		zr_ui_draw(&su, &sc, clock_ms + 180);
		check("180 ms later it has arrived", !zr_ui_busy(&su, clock_ms + 180) && sum() != moving);
		clock_ms += 1000;
		touch_id(2);
		touch_id(6);
		check("the switch says it is on", su.usb_shell);
		touch_id(6);
	}
	/* keys, from a fresh home screen: volume down, power = second tile */
	zr_ui_init(&su, &sample);
	su.lang = ZR_FR;
	su.screen = ZR_S_HOME;
	traced = 0;
	key(ZR_EV_SELECT);
	check("the first key press only shows the focus", su.focus_shown && !traced);
	key(ZR_EV_DOWN);
	key(ZR_EV_SELECT);
	check("volume down then power: power off", traced == 1 && trace[0] == ZR_ACT_POWEROFF);
	key(ZR_EV_UP);
	key(ZR_EV_SELECT);
	check("volume up then power: restart", traced == 2 && trace[1] == ZR_ACT_RESTART);
	key(ZR_EV_UP);
	check("the focus wraps to the last entry", su.hot[su.focus].id == 7);
	/* German: the word needs a letter outside a-z */
	zr_ui_init(&su, &sample);
	su.lang = ZR_DE;
	su.screen = ZR_S_CONFIRM;
	{
		static const int loschen[] = { 18, 19, 11, 22, 15, 2, 25 };	/* l ö s c h e n */

		for (int i = 0; i < 7; i++)
			touch_id(200 + loschen[i]);
		check("the German word can be typed on its keyboard", !strcmp(su.word, "löschen"));
	}
	/* every word must be typeable on its language's keyboard */
	for (int l = 0; l < ZR_LANGS; l++) {
		const char *w = zr_tr(l, "effacer");
		int ok = 1;

		zr_ui_init(&su, &sample);
		su.lang = l;
		su.screen = ZR_S_CONFIRM;
		settle();
		while (*w) {
			size_t n = 1;
			int found = 0;

			while ((w[n] & 0xc0) == 0x80)
				n++;
			for (int k = 0; k < 40 && !found; k++) {
				size_t before = strlen(su.word);

				for (int i = 0; i < su.hots; i++)
					if (su.hot[i].id == 200 + k) {
						zr_ui_event(&su, ZR_EV_PRESS, su.hot[i].x + 1, su.hot[i].y + 1);
						zr_ui_event(&su, ZR_EV_RELEASE, su.hot[i].x + 1, su.hot[i].y + 1);
						if (strlen(su.word) == before + n && !strncmp(su.word + before, w, n))
							found = 1;
						else if (strlen(su.word) > before)
							su.word[before] = 0;
					}
			}
			ok &= found;
			w += n;
		}
		check(zr_lang_names[l], ok && !strcmp(su.word, zr_tr(l, "effacer")));
	}
	scenario_12();
	scenario_console();
	printf(failed ? "SCENARIO_REFUS : %d\n" : "SCENARIO_OK\n", failed);
	return failed != 0;
}

static int bench(int w, int h)
{
	struct timespec a, b;
	struct zr_canvas c;
	struct zr_ui ui;
	const int frames = 50;

	if (zr_canvas_init(&c, w, h))
		return 1;
	for (int s = ZR_S_LANG; s <= ZR_S_DEVICE; s++) {
		zr_ui_init(&ui, &sample);
		ui.lang = ZR_FR;
		ui.screen = s;
		zr_ui_draw(&ui, &c, 0);		/* the first draw also fills the characters */
		clock_gettime(CLOCK_MONOTONIC, &a);
		for (int i = 0; i < frames; i++)
			zr_ui_draw(&ui, &c, 1000 + i);
		clock_gettime(CLOCK_MONOTONIC, &b);
		printf("screen %d: %.1f ms per frame\n", s + 1,
		       ((b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6) / frames);
	}
	return 0;
}

static int sys(const char *root, const char *system, const char *state, const char *file)
{
	static const char *const names[ZR_I_COUNT] = {
		"brand", "model", "variant", "codename", "serial", "imei", "cpu", "gpu", "memory_gb",
		"storage", "pmic", "charger", "wifi", "bt", "modem", "modem_fw", "board_rev", "modem_parts", "nv",
	};
	static const char *const tabs[ZR_LOG_TABS] = { "kernel", "system", "crash" };
	const struct zr_log_line *lines;
	struct zr_ops ops = sample;
	struct zr_canvas c;
	struct zr_sys s;
	struct zr_ui ui;
	char buf[96];

	zr_sys_init(&s, root, system, state);
	s.dry = 1;		/* this tool never restarts the machine it runs on */
	zr_sys_ops(&s, &ops);
	printf("version=%s\nfrom_system=%d\nkernel=%s\n", ops.version ? ops.version : "", ops.version_from_system, ops.kernel);
	for (int i = 0; i < ZR_I_COUNT; i++)
		printf("%s=%s\n", names[i], ops.info(ops.ctx, i, ZR_FR, buf, sizeof(buf)) ? buf : "");
	{
		int percent = 0, ma = 0, ok = ops.battery(ops.ctx, &percent, &ma);

		printf("batterie=%s%d %% %d mA\n", ok ? "" : "non lue ", percent, ma);
	}
	printf("donnees=%d\n", ops.data(ops.ctx));
	{
		int failed;
		const enum zr_console cs = ops.console(ops.ctx, &failed);

		printf("console=%d\n", cs);
	}
	{
		size_t n = ops.worklog(ops.ctx, &lines);

		printf("travail=%zu\n", n);
		for (size_t i = 0; i < n; i++)
			printf("travail:%s%s\n", lines[i].warn ? "!" : " ", lines[i].text);
	}
	printf("remember=%d\n", zr_sys_remember(&s));
	for (int t = 0; t < ZR_LOG_TABS; t++) {
		size_t n = ops.log(ops.ctx, t, &lines);

		printf("log_%s=%zu\n", tabs[t], n);
		for (size_t i = 0; i < n; i++)
			printf("log_%s:%s%s\n", tabs[t], lines[i].warn ? "!" : " ", lines[i].text);
	}
	for (int a = ZR_ACT_RESTART; a <= ZR_ACT_RESET; a++)
		ops.action(ops.ctx, a);
	if (zr_canvas_init(&c, 780, 1688))
		return 1;
	zr_ui_init(&ui, &ops);
	ui.lang = ZR_FR;
	ui.screen = ZR_S_DEVICE;
	zr_ui_draw(&ui, &c, 0);
	zr_ui_draw(&ui, &c, 1000);
	snprintf(buf, sizeof(buf), "%s-appareil.ppm", file);
	if (write_ppm(&c, buf))
		return 1;
	ui.screen = ZR_S_HOME;
	zr_ui_draw(&ui, &c, 2000);
	zr_ui_draw(&ui, &c, 3000);
	snprintf(buf, sizeof(buf), "%s-accueil.ppm", file);
	return write_ppm(&c, buf) != 0;
}

/*
 * The long action for real, under ROOT: zr-sys.c starts ROOT/etc/zrecovery/
 * reinstall (or reset), a script of the test, follows its step and, with
 * "annuler", calls it off as soon as it waits for the PC. Prints what the
 * screen would see. Only these actions: this tool never restarts anything.
 */
static int job(const char *root, const char *what, int cancel)
{
	struct zr_ops ops = sample;
	struct zr_sys s;
	enum zr_job st = ZR_JOB_NONE;
	const struct zr_log_line *lines;
	char line[160] = "", seen[160] = "";
	size_t n;

	zr_sys_init(&s, root, "", "");
	zr_sys_ops(&s, &ops);
	/* the serial console: its state read, the hook started, followed until the state is read again */
	if (!strcmp(what, "console-on") || !strcmp(what, "console-off")) {
		const struct timespec t = { 0, 10 * 1000 * 1000 };
		int failed, busy = 0;
		enum zr_console cs = ops.console(ops.ctx, &failed);

		printf("console_avant=%d\n", cs);
		ops.action(ops.ctx, !strcmp(what, "console-on") ? ZR_ACT_CONSOLE_ON : ZR_ACT_CONSOLE_OFF);
		for (int i = 0; i < 1000; i++) {	/* at most 10 s */
			cs = ops.console(ops.ctx, &failed);
			if (cs != ZR_CONSOLE_BUSY)
				break;
			busy = 1;
			nanosleep(&t, NULL);
		}
		printf("occupe=%d\nconsole=%d\nrefus=%d\n", busy, cs, failed);
		return 0;
	}
	if (!strcmp(what, "reinstall"))
		ops.action(ops.ctx, ZR_ACT_REINSTALL);
	else if (!strcmp(what, "reinstall-fresh"))
		ops.action(ops.ctx, ZR_ACT_REINSTALL_FRESH);
	else if (!strcmp(what, "reset"))
		ops.action(ops.ctx, ZR_ACT_RESET);
	else
		return 2;
	for (int i = 0; i < 1000; i++) {	/* at most 10 s */
		const struct timespec t = { 0, 10 * 1000 * 1000 };

		st = ops.job(ops.ctx, line, sizeof(line));
		if (strcmp(line, seen)) {
			printf("etape=%s\n", line);
			snprintf(seen, sizeof(seen), "%s", line);
		}
		if (st != ZR_JOB_RUNNING)
			break;
		if (cancel && !strcmp(line, "attente")) {
			printf("annule\n");
			ops.action(ops.ctx, ZR_ACT_CANCEL);
			cancel = 0;
		}
		nanosleep(&t, NULL);
	}
	{
		const struct timespec t = { 0, 600 * 1000 * 1000 };	/* the journal is read again twice a second at most */

		nanosleep(&t, NULL);
	}
	n = ops.worklog(ops.ctx, &lines);
	printf("etat=%s\ntravail=%zu\n", st == ZR_JOB_DONE ? "termine" : st == ZR_JOB_FAILED ? "echec" :
	       st == ZR_JOB_CANCELLED ? "annule" : "en cours", n);
	for (size_t i = 0; i < n; i++)
		printf("travail: %s\n", lines[i].text);
	return 0;
}

int main(int argc, char **argv)
{
	if (zr_font_init(_binary_zrecovery_zpol_start, _binary_zrecovery_zpol_end - _binary_zrecovery_zpol_start)) {
		fprintf(stderr, "zrecovery: bad font data\n");
		return 1;
	}
	if (argc == 5 && !strcmp(argv[1], "work"))
		return work(argv[2], atoi(argv[3]), atoi(argv[4]));
	if (argc == 5 && !strcmp(argv[1], "screens"))
		return screens(argv[2], atoi(argv[3]), atoi(argv[4]));
	if (argc == 2 && !strcmp(argv[1], "scenario"))
		return scenario();
	if (argc == 6 && !strcmp(argv[1], "sys"))
		return sys(argv[2], argv[3], argv[4], argv[5]);
	if (argc == 4 && !strcmp(argv[1], "bench"))
		return bench(atoi(argv[2]), atoi(argv[3]));
	if ((argc == 4 || (argc == 5 && !strcmp(argv[4], "annuler"))) && !strcmp(argv[1], "job"))
		return job(argv[2], argv[3], argc == 5);
	fprintf(stderr, "usage: zrecovery-image screens DIR WIDTH HEIGHT | work DIR WIDTH HEIGHT | scenario | bench WIDTH HEIGHT\n"
		"       | sys ROOT SYSTEM STATE FILE | job ROOT reinstall|reinstall-fresh|reset [annuler]\n");
	return 2;
}
