// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * zrecovery: what is read from the phone. Nothing here is written by hand:
 * the device tree the kernel was started with names the board and its chips,
 * /proc and /sys give the sizes, the installed system gives its own version.
 * A value that cannot be read is reported as such, never guessed.
 */
#include <ctype.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>
#include <linux/reboot.h>

#include "zr.h"

/* Reads a small file; returns its size, or -1. The buffer is always terminated. */
static long slurp(const char *dir, const char *name, char *buf, size_t size)
{
	char path[512];
	FILE *f;
	size_t n;

	buf[0] = 0;
	snprintf(path, sizeof(path), "%s%s", dir, name);
	f = fopen(path, "rb");
	if (!f)
		return -1;
	n = fread(buf, 1, size - 1, f);
	fclose(f);
	buf[n] = 0;
	return (long)n;
}

/* Copies what fits; a longer value is cut, never overflows. */
static void put(char *dst, size_t size, const char *src)
{
	size_t n = strlen(src);

	if (n >= size)
		n = size - 1;
	memcpy(dst, src, n);
	dst[n] = 0;
}

static void trim(char *s)
{
	size_t n = strlen(s);
	char *p = s;

	while (n && isspace((unsigned char)s[n - 1]))
		s[--n] = 0;
	while (isspace((unsigned char)*p))
		p++;
	memmove(s, p, strlen(p) + 1);
}

/* ---- chips: names for what the device tree and the buses announce ---- */

static const struct {
	const char *compatible;		/* found anywhere in a node's "compatible" */
	enum zr_info what;
	const char *name;
} dt_names[] = {
	{ "samsung,exynos9820-mali", ZR_I_GPU, "Arm Mali-G76 MP12" },
	{ "s2mps19", ZR_I_PMIC, "Samsung S2MPS19" },
	{ "maxim,max77705", ZR_I_CHARGER, "Maxim MAX77705" },
	{ "-ufs", ZR_I_STORAGE, "UFS" },	/* a UFS host: the kind of the data disk */
};

static const struct {
	const char *compatible;
	const char *name;
} soc_names[] = {
	{ "samsung,exynos9820", "Samsung Exynos 9820" },
};

static const struct {
	unsigned vendor, device;
	const char *name;
} pci_names[] = {
	{ 0x14e4, 0x4475, "Broadcom BCM4375" },
	{ 0x14e4, 0x4476, "Broadcom BCM4375" },
	{ 0x14e4, 0x4477, "Broadcom BCM4375" },
};

static const struct {
	const char *raw, *name;		/* as the storage device spells it, as people do */
} storage_brands[] = {
	{ "SAMSUNG", "Samsung" }, { "TOSHIBA", "Toshiba" }, { "KIOXIA", "Kioxia" },
	{ "SKHYNIX", "SK hynix" }, { "MICRON", "Micron" }, { "WDC", "Western Digital" },
};

/* A "compatible" property is a list of strings, each ended by a zero byte. */
static int compatible_has(const char *list, long size, const char *what, int whole)
{
	for (const char *p = list; p < list + size; p += strlen(p) + 1)
		if (whole ? !strcmp(p, what) : strstr(p, what) != NULL)
			return 1;
	return 0;
}

static void dt_walk(struct zr_sys *s, const char *dir, int depth)
{
	char list[256], path[512];
	struct dirent *e;
	long n = slurp(dir, "/compatible", list, sizeof(list));
	DIR *d;

	for (size_t i = 0; n > 0 && i < sizeof(dt_names) / sizeof(dt_names[0]); i++)
		if (compatible_has(list, n, dt_names[i].compatible, 0))
			put(s->dt[dt_names[i].what], sizeof(s->dt[0]), dt_names[i].name);
	if (depth > 6)
		return;
	d = opendir(dir);
	if (!d)
		return;
	while ((e = readdir(d))) {
		struct stat st;

		if (e->d_name[0] == '.')
			continue;
		snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
		if (!stat(path, &st) && S_ISDIR(st.st_mode))
			dt_walk(s, path, depth + 1);
	}
	closedir(d);
}

/* "Samsung Galaxy S10 (SM-G973F)": the maker, the model, the variant in brackets. */
static void dt_board(struct zr_sys *s)
{
	char dir[256], model[128], list[256], *open, *space;
	long n;

	snprintf(dir, sizeof(dir), "%s/proc/device-tree", s->root);
	if (slurp(dir, "/model", model, sizeof(model)) > 0) {
		open = strrchr(model, '(');
		if (open && strchr(open, ')')) {
			*strchr(open, ')') = 0;
			put(s->dt[ZR_I_VARIANT], sizeof(s->dt[0]), open + 1);
			*open = 0;
		}
		trim(model);
		space = strchr(model, ' ');
		if (space) {
			*space = 0;
			put(s->dt[ZR_I_MODEL], sizeof(s->dt[0]), space + 1);
		}
		put(s->dt[ZR_I_BRAND], sizeof(s->dt[0]), model);
	}
	n = slurp(dir, "/compatible", list, sizeof(list));
	if (n > 0) {
		const char *comma = strchr(list, ',');	/* first string: "maker,codename" */

		if (comma)
			put(s->dt[ZR_I_CODENAME], sizeof(s->dt[0]), comma + 1);
		for (size_t i = 0; i < sizeof(soc_names) / sizeof(soc_names[0]); i++)
			if (compatible_has(list, n, soc_names[i].compatible, 1))
				put(s->dt[ZR_I_CPU], sizeof(s->dt[0]), soc_names[i].name);
	}
	if (slurp(dir, "/serial-number", list, sizeof(list)) > 0) {
		trim(list);
		put(s->dt[ZR_I_SERIAL], sizeof(s->dt[0]), list);
	}
	dt_walk(s, dir, 0);
}

/* ---- sizes and buses ---- */

static int memory_gb(const struct zr_sys *s, char *buf, size_t size)
{
	char text[2048], *p;
	unsigned long kb;

	if (slurp(s->root, "/proc/meminfo", text, sizeof(text)) <= 0)
		return 0;
	p = strstr(text, "MemTotal:");
	if (!p || sscanf(p, "MemTotal: %lu kB", &kb) != 1 || !kb)
		return 0;
	/* the kernel keeps a little for itself: the fitted memory is the next whole gigabyte */
	snprintf(buf, size, "%lu", (kb + 1048575) / 1048576);
	return 1;
}

/* The disk that holds the partition named userdata (never a fixed sdXN). */
static int data_disk(const struct zr_sys *s, char *disk, size_t size)
{
	char dir[256], path[512], text[512];
	struct dirent *e;
	int found = 0;
	DIR *d;

	snprintf(dir, sizeof(dir), "%s/sys/class/block", s->root);
	d = opendir(dir);
	if (!d)
		return 0;
	while (!found && (e = readdir(d))) {
		size_t n;

		if (e->d_name[0] == '.')
			continue;
		snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
		if (slurp(path, "/uevent", text, sizeof(text)) <= 0 ||
		    (!strstr(text, "PARTNAME=userdata\n") && !strstr(text, "PARTNAME=USERDATA\n")))
			continue;
		n = strlen(e->d_name);
		while (n && isdigit((unsigned char)e->d_name[n - 1]))
			n--;
		if (n && n < size) {
			memcpy(disk, e->d_name, n);
			disk[n] = 0;
			found = 1;
		}
	}
	closedir(d);
	return found;
}

static int storage(const struct zr_sys *s, enum zr_lang lang, char *buf, size_t size)
{
	char disk[32], dir[256], vendor[64], model[64], sectors[32];
	const char *brand = vendor;
	unsigned long long n;

	if (!data_disk(s, disk, sizeof(disk)))
		return 0;
	snprintf(dir, sizeof(dir), "%s/sys/block/%s", s->root, disk);
	if (slurp(dir, "/device/vendor", vendor, sizeof(vendor)) <= 0 ||
	    slurp(dir, "/device/model", model, sizeof(model)) <= 0 || slurp(dir, "/size", sectors, sizeof(sectors)) <= 0)
		return 0;
	trim(vendor);
	trim(model);
	n = strtoull(sectors, NULL, 10);	/* 512-byte sectors, whatever the disk's own block size */
	if (!n)
		return 0;
	for (size_t i = 0; i < sizeof(storage_brands) / sizeof(storage_brands[0]); i++)
		if (!strcasecmp(vendor, storage_brands[i].raw))
			brand = storage_brands[i].name;
	snprintf(buf, size, "%s %s · %s%llu %s", brand, model, s->dt[ZR_I_STORAGE][0] ? "UFS · " : "",
		 (n * 512 + (1ULL << 29)) >> 30, zr_tr(lang, "Go"));
	return 1;
}

static int wifi(const struct zr_sys *s, char *buf, size_t size)
{
	char dir[256], path[512], v[32], dv[32];
	struct dirent *e;
	int found = 0;
	DIR *d;

	snprintf(dir, sizeof(dir), "%s/sys/bus/pci/devices", s->root);
	d = opendir(dir);
	if (!d)
		return 0;
	while (!found && (e = readdir(d))) {
		unsigned vendor, device;

		if (e->d_name[0] == '.')
			continue;
		snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
		if (slurp(path, "/vendor", v, sizeof(v)) <= 0 || slurp(path, "/device", dv, sizeof(dv)) <= 0)
			continue;
		vendor = (unsigned)strtoul(v, NULL, 16);
		device = (unsigned)strtoul(dv, NULL, 16);
		for (size_t i = 0; i < sizeof(pci_names) / sizeof(pci_names[0]); i++)
			if (pci_names[i].vendor == vendor && pci_names[i].device == device) {
				snprintf(buf, size, "%s", pci_names[i].name);
				found = 1;
			}
	}
	closedir(d);
	return found;
}

/* ---- version ---- */

/* VERSION_ID="0.5.2-alpha" in os-release: the number, without the stage. */
static int system_version(const struct zr_sys *s, char *buf, size_t size)
{
	char text[2048], *p, *end;

	if (!s->system[0] || slurp(s->system, "/etc/os-release", text, sizeof(text)) <= 0)
		return 0;
	p = strstr(text, "\nVERSION_ID=");
	if (!p && !strncmp(text, "VERSION_ID=", 11))
		p = text - 1;
	if (!p)
		return 0;
	p += 12;
	if (*p == '"')
		p++;
	end = p;
	while (isdigit((unsigned char)*end) || *end == '.')
		end++;
	if (end == p || (size_t)(end - p) >= size)
		return 0;
	memcpy(buf, p, end - p);
	buf[end - p] = 0;
	return 1;
}

int zr_sys_remember(const struct zr_sys *s)
{
	char path[512], old[24];
	FILE *f;

	if (!s->state[0] || !s->from_system)
		return -1;
	if (slurp(s->state, "/last-version", old, sizeof(old)) > 0) {
		trim(old);
		if (!strcmp(old, s->version))
			return 0;		/* nothing new: nothing written */
	}
	snprintf(path, sizeof(path), "%s/last-version", s->state);
	f = fopen(path, "w");
	if (!f)
		return -1;
	fprintf(f, "%s\n", s->version);
	return fclose(f);
}

void zr_sys_init(struct zr_sys *s, const char *root, const char *system, const char *state)
{
	char text[128], *end;

	memset(s, 0, sizeof(*s));
	put(s->root, sizeof(s->root), root ? root : "");
	put(s->system, sizeof(s->system), system ? system : "");
	put(s->state, sizeof(s->state), state ? state : "");
	if (slurp(s->root, "/proc/sys/kernel/osrelease", text, sizeof(text)) > 0) {
		end = text;
		while (isdigit((unsigned char)*end) || *end == '.')
			end++;
		*end = 0;
		put(s->kernel, sizeof(s->kernel), text);
	}
	if (system_version(s, s->version, sizeof(s->version))) {
		s->from_system = 1;
	} else if (s->state[0] && slurp(s->state, "/last-version", text, sizeof(text)) > 0) {
		trim(text);
		end = text;
		while (isdigit((unsigned char)*end) || *end == '.')
			end++;
		if (end != text && !*end)	/* only a version number is believed */
			put(s->version, sizeof(s->version), text);
	}
	dt_board(s);
}

static int sys_info(void *ctx, enum zr_info what, enum zr_lang lang, char *buf, size_t size)
{
	const struct zr_sys *s = ctx;

	switch (what) {
	case ZR_I_MEMORY_GB: return memory_gb(s, buf, size);
	case ZR_I_STORAGE: return storage(s, lang, buf, size);
	case ZR_I_WIFI: return wifi(s, buf, size);
	case ZR_I_IMEI:		/* asked of the modem, which the recovery does not start yet */
	case ZR_I_BT:		/* answered by the chip itself, once its driver is in the kernel */
	case ZR_I_MODEM:
		return 0;
	default:
		if (what >= ZR_I_COUNT || !s->dt[what][0])
			return 0;
		snprintf(buf, size, "%s", s->dt[what]);
		return 1;
	}
}

/* ---- logs of the last start ---- */

/*
 * Where each tab reads. The kernel keeps the previous start's console and
 * its last words in memory that survives a restart (pstore); the system tab
 * waits for ztOS to leave a text log of its own.
 */
static const char *const log_files[ZR_LOG_TABS][3] = {
	[ZR_LOG_KERNEL] = { "/sys/fs/pstore/console-ramoops-0" },
	[ZR_LOG_SYSTEM] = { NULL },
	[ZR_LOG_CRASH] = { "/sys/fs/pstore/dmesg-ramoops-0", "/sys/fs/pstore/dmesg-ramoops-1", "/sys/fs/pstore/pmsg-ramoops-0" },
};

#define LOG_MAX (512 * 1024)

/* Identifiers never leave the phone through a log: serial numbers and 15-digit numbers are blanked. */
static void blank_identifiers(char *text)
{
	static const char *const keys[] = { "serialno=", "serial_number=", "serial-number=", "imei=", "IMEI=" };

	for (size_t k = 0; k < sizeof(keys) / sizeof(keys[0]); k++)
		for (char *p = text; (p = strstr(p, keys[k])); )
			for (p += strlen(keys[k]); *p && !isspace((unsigned char)*p); p++)
				*p = '*';
	for (char *p = text; *p; p++) {
		size_t n = 0;

		while (isdigit((unsigned char)p[n]))
			n++;
		if (n == 15 && (p == text || !isalnum((unsigned char)p[-1])))
			memset(p, '*', n);
		if (n)
			p += n - 1;
	}
}

static int worrying(const char *line)
{
	static const char *const words[] = { "panic", "Oops", "BUG:", "error", "Error", "failed", "timed out" };

	for (size_t i = 0; i < sizeof(words) / sizeof(words[0]); i++)
		if (strstr(line, words[i]))
			return 1;
	return 0;
}

static size_t sys_log(void *ctx, enum zr_log_tab tab, const struct zr_log_line **lines)
{
	struct zr_sys *s = ctx;
	size_t used = 0, count = 0, n = 0;
	char *text;

	*lines = NULL;
	if (tab >= ZR_LOG_TABS)
		return 0;
	if (s->log_read[tab]) {
		*lines = s->log_lines[tab];
		return s->log_count[tab];
	}
	s->log_read[tab] = 1;
	text = malloc(LOG_MAX + 1);
	if (!text)
		return 0;
	for (int i = 0; i < 3 && log_files[tab][i] && used < LOG_MAX; i++) {
		long got = slurp(s->root, log_files[tab][i], text + used, LOG_MAX + 1 - used);

		if (got > 0) {
			used += (size_t)got;
			if (text[used - 1] != '\n' && used < LOG_MAX)
				text[used++] = '\n';
		}
	}
	text[used] = 0;
	if (!used) {
		free(text);
		return 0;
	}
	blank_identifiers(text);
	for (size_t i = 0; i < used; i++) {
		if ((unsigned char)text[i] < 0x20 && text[i] != '\n')
			text[i] = ' ';		/* nothing but text reaches the screen */
		count += text[i] == '\n';
	}
	s->log_text[tab] = text;
	s->log_lines[tab] = calloc(count ? count : 1, sizeof(struct zr_log_line));
	if (!s->log_lines[tab])
		return 0;
	for (char *p = text, *nl; (nl = strchr(p, '\n')); p = nl + 1) {
		*nl = 0;
		if (*p)
			s->log_lines[tab][n++] = (struct zr_log_line){ p, worrying(p) };
	}
	s->log_count[tab] = n;
	*lines = s->log_lines[tab];
	return n;
}

/* ---- actions ---- */

/*
 * Restart and power off go straight to the kernel, which writes the mode the
 * boot loader reads (reboot-mode node of our device tree: "recovery",
 * "download"). The USB shell and the copy of the logs are done by the
 * recovery image's own scripts, in /etc/zrecovery.
 */
static pid_t hook_start(const struct zr_sys *s, const char *name, const char *arg)
{
	char path[256];
	pid_t pid;

	snprintf(path, sizeof(path), "%s/etc/zrecovery/%s", s->root, name);
	pid = fork();
	if (!pid) {
		execl(path, name, arg, (char *)NULL);
		_exit(127);
	}
	return pid;
}

static void hook(const struct zr_sys *s, const char *name, const char *arg)
{
	const pid_t pid = hook_start(s, name, arg);

	if (pid > 0)
		waitpid(pid, NULL, 0);
}

/*
 * Reset and reinstallation: long, and done by the image's scripts, which hold
 * the checks (zreset with its list, zflash with its guards). The screens only
 * start them, after the typed word, and follow them.
 */
static void job_start(struct zr_sys *s, int reinstall)
{
	if (s->job_state == ZR_JOB_RUNNING)
		return;
	s->job_kind = reinstall;
	s->job_pid = hook_start(s, reinstall ? "reinstall" : "reset", NULL);
	s->job_state = s->job_pid > 0 ? ZR_JOB_RUNNING : ZR_JOB_FAILED;
}

static enum zr_job sys_job(void *ctx, char *line, size_t size)
{
	struct zr_sys *s = ctx;
	char text[4096], *last;
	int status;

	line[0] = 0;
	if (s->job_state == ZR_JOB_RUNNING && s->job_pid > 0 && waitpid((pid_t)s->job_pid, &status, WNOHANG) == s->job_pid) {
		s->job_state = WIFEXITED(status) && !WEXITSTATUS(status) ? ZR_JOB_DONE : ZR_JOB_FAILED;
		s->job_pid = 0;
	}
	if (s->job_state != ZR_JOB_NONE &&
	    slurp(s->root, s->job_kind ? "/run/zflash.journal" : "/run/zreset.journal", text, sizeof(text)) > 0) {
		trim(text);
		last = strrchr(text, '\n');
		blank_identifiers(text);
		put(line, size, last ? last + 1 : text);
	}
	return s->job_state;
}

static void sys_action(void *ctx, enum zr_action action)
{
	static const char *const names[] = {
		[ZR_ACT_RESTART] = "restart", [ZR_ACT_POWEROFF] = "poweroff", [ZR_ACT_DOWNLOAD] = "download",
		[ZR_ACT_USB_SHELL_ON] = "usb-shell on", [ZR_ACT_USB_SHELL_OFF] = "usb-shell off",
		[ZR_ACT_COPY_LOGS] = "copy-logs", [ZR_ACT_RESET] = "reset", [ZR_ACT_REINSTALL] = "reinstall",
	};
	struct zr_sys *s = ctx;

	if (s->dry) {
		char path[256];
		FILE *f;

		snprintf(path, sizeof(path), "%s/actions", s->root);
		f = fopen(path, "a");
		if (f) {
			fprintf(f, "%s\n", names[action]);
			fclose(f);
		}
		if (action == ZR_ACT_RESET || action == ZR_ACT_REINSTALL) {
			s->job_kind = action == ZR_ACT_REINSTALL;
			s->job_state = ZR_JOB_DONE;
		}
		return;
	}
	switch (action) {
	case ZR_ACT_RESTART:
		sync();
		syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, LINUX_REBOOT_CMD_RESTART, NULL);
		break;
	case ZR_ACT_POWEROFF:
		sync();
		syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, LINUX_REBOOT_CMD_POWER_OFF, NULL);
		break;
	case ZR_ACT_DOWNLOAD:
		sync();
		syscall(SYS_reboot, LINUX_REBOOT_MAGIC1, LINUX_REBOOT_MAGIC2, LINUX_REBOOT_CMD_RESTART2, "download");
		break;
	case ZR_ACT_USB_SHELL_ON: hook(s, "usb-shell", "on"); break;
	case ZR_ACT_USB_SHELL_OFF: hook(s, "usb-shell", "off"); break;
	case ZR_ACT_COPY_LOGS: hook(s, "copy-logs", NULL); break;
	case ZR_ACT_RESET: job_start(s, 0); break;
	case ZR_ACT_REINSTALL: job_start(s, 1); break;
	}
}

void zr_sys_ops(struct zr_sys *s, struct zr_ops *ops)
{
	ops->log = sys_log;
	ops->action = sys_action;
	ops->job = sys_job;
	ops->ctx = s;
	ops->info = sys_info;
	ops->version = s->version[0] ? s->version : NULL;
	ops->version_from_system = s->from_system;
	ops->kernel = s->kernel;
}
