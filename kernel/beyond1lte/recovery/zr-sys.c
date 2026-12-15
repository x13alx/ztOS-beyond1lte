// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * zrecovery: what is read from the phone. Nothing here is written by hand:
 * the device tree the kernel was started with names the board and its chips,
 * /proc and /sys give the sizes, the installed system gives its own version.
 * A value that cannot be read is reported as such, never guessed.
 */
#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <linux/i2c.h>
#include <linux/i2c-dev.h>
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

/*
 * Chips our tree reaches without a node of their own. The S2MPS19 is driven
 * through the ACPM (no node: only "root" adds its RTC), the MAX77705 by our
 * tools in user space on the bus 15d60000.i2c (zbatt.sh), so a search on
 * "compatible" finds neither in "recoveryram". Both are soldered on this board
 * (Samsung's tree, releves/06-live.dts: "samsung,s2mps19mfd",
 * "maxim,max77705"). Named only when the tree says the board is this one and,
 * if a node is given, that node is there and enabled.
 */
static const struct {
	const char *board;		/* a whole string of the root "compatible" */
	const char *node;		/* a node's name, or NULL */
	enum zr_info what;
	const char *name;
} board_chips[] = {
	{ "samsung,beyond1lte", NULL, ZR_I_PMIC, "Samsung S2MPS19" },
	{ "samsung,beyond1lte", "i2c@15d60000", ZR_I_CHARGER, "Maxim MAX77705" },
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

/* A node of that name anywhere below dir, without a status or with "okay". */
static int dt_has_node(const char *dir, const char *name, int depth)
{
	char path[512], status[32];
	struct dirent *e;
	int found = 0;
	DIR *d;

	if (depth > 6)
		return 0;
	d = opendir(dir);
	if (!d)
		return 0;
	while (!found && (e = readdir(d))) {
		struct stat st;
		long n;

		if (e->d_name[0] == '.')
			continue;
		snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
		if (stat(path, &st) || !S_ISDIR(st.st_mode))
			continue;
		if (!strcmp(e->d_name, name)) {
			n = slurp(path, "/status", status, sizeof(status));
			found = n <= 0 || !strcmp(status, "okay") || !strcmp(status, "ok");
		} else {
			found = dt_has_node(path, name, depth + 1);
		}
	}
	closedir(d);
	return found;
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
	n = slurp(dir, "/compatible", list, sizeof(list));
	for (size_t i = 0; n > 0 && i < sizeof(board_chips) / sizeof(board_chips[0]); i++)
		if (!s->dt[board_chips[i].what][0] && compatible_has(list, n, board_chips[i].board, 1) &&
		    (!board_chips[i].node || dt_has_node(dir, board_chips[i].node, 0)))
			put(s->dt[board_chips[i].what], sizeof(s->dt[0]), board_chips[i].name);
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
	s->usb_state = -2;	/* read from the hook when first asked */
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

/* ---- the modem (recovery 1.3), never started ---- */

/*
 * The partitions of the modem, by PARTNAME, with the sizes ztOS checks
 * (kernel/beyond1lte/zmodem-b1lte.sh, SIZES: copies of 2026-11-21, MANIFEST
 * 9/9). Their contents are never read here, except radio's table and
 * version block below.
 */
static const struct {
	const char *name;
	unsigned long long bytes;
} modem_parts[] = {
	{ "radio", 52428800ULL }, { "efs", 20971520ULL }, { "sec_efs", 20971520ULL }, { "cpefs", 6291456ULL },
};

/*
 * THE partition of that name (rule 12: by its name, never a fixed sdXN, and
 * its size): 1 found, dev = its node; 0 none; -1 more than one; -2 another
 * size.
 */
static int part_find(const struct zr_sys *s, const char *name, unsigned long long want, char *dev, size_t size,
		     unsigned long long *bytes)
{
	char dir[256], path[512], text[512], line[96], found[64] = "";
	struct dirent *e;
	int n = 0;
	DIR *d;

	*bytes = 0;
	snprintf(dir, sizeof(dir), "%s/sys/class/block", s->root);
	snprintf(line, sizeof(line), "\nPARTNAME=%s\n", name);
	d = opendir(dir);
	if (!d)
		return 0;
	while ((e = readdir(d))) {
		if (e->d_name[0] == '.')
			continue;
		snprintf(path, sizeof(path), "%s/%s", dir, e->d_name);
		text[0] = '\n';
		if (slurp(path, "/uevent", text + 1, sizeof(text) - 1) <= 0 || !strstr(text, line))
			continue;
		if (++n == 1)
			put(found, sizeof(found), e->d_name);
	}
	closedir(d);
	if (n != 1)
		return n ? -1 : 0;
	snprintf(path, sizeof(path), "%s/%s", dir, found);
	if (slurp(path, "/size", text, sizeof(text)) <= 0)
		return -2;
	*bytes = strtoull(text, NULL, 10) * 512ULL;	/* 512-byte sectors */
	if (*bytes != want)
		return -2;
	snprintf(dev, size, "%s/dev/%s", s->root, found);
	return 1;
}

static uint32_t le32(const unsigned char *p)
{
	return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24;
}

/* a field of 16 bytes: printable from its start, NUL-padded to its end, at least min characters */
static int field(const unsigned char *f, size_t min)
{
	size_t n = 0;

	while (n < 16 && f[n] > 0x20 && f[n] < 0x7f)
		n++;
	if (n < min || n == 16)
		return 0;
	for (size_t i = n; i < 16; i++)
		if (f[i])
			return 0;
	return 1;
}

#define TOC_HEAD	0x1000
#define MAIN_SCAN	(4u << 20)	/* the version block is 1.5 MiB into MAIN (0x17aa00 in radio, copy of 2026-11-21) */

/*
 * radio, read only: its table (entries of 32 bytes: name[12], offset, load
 * address, size, checksum, number; the same checks as lit_toc in
 * zmodemd/zmodem_boot.py), then the version block of the firmware, in 16-byte
 * fields near the start of MAIN:
 *   "REV0.3" | "G973FXXSGHWC2" | "G973F.001" | "SM-G973F" | "S5000AP_S_2020..."
 * The 5th field, "S5000AP_S_20200113_055234", is 25 characters: it runs over
 * its 16 bytes, and only its start (the name of the modem) is checked.
 * Only the firmware version and the name of the modem are kept.
 */
static void modem_read(struct zr_sys *s)
{
	static const char *const need[] = { "TOC", "BOOT", "MAIN", "VSS", "NV" };
	uint32_t pos[5] = { 0 }, adr[5] = { 0 }, len[5] = { 0 }, scan;
	unsigned char head[TOC_HEAD], *buf;
	unsigned long long bytes;
	char dev[256];
	int fd, seen = 0;

	s->modem_read = 1;
	s->cp_model[0] = s->cp_fw[0] = 0;
	if (part_find(s, "radio", modem_parts[0].bytes, dev, sizeof(dev), &bytes) != 1)
		return;
	fd = open(dev, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return;
	if (pread(fd, head, sizeof(head), 0) != (ssize_t)sizeof(head)) {
		close(fd);
		return;
	}
	for (int k = 0; k < 16; k++) {
		const unsigned char *e = head + 32 * k;
		char name[13];

		memcpy(name, e, 12);
		name[12] = 0;
		if (!name[0])
			break;
		for (int i = 0; i < 5; i++)
			if (!strcmp(name, need[i])) {
				pos[i] = le32(e + 12);
				adr[i] = le32(e + 16);
				len[i] = le32(e + 20);
				seen |= 1 << i;
			}
	}
	/* every entry there, loaded above BOOT, not empty, inside the partition (NV: its offset is not in radio) */
	for (int i = 0; i < 5; i++)
		if (!(seen & 1 << i) || adr[i] < adr[1] || !len[i] ||
		    (i != 4 && (unsigned long long)pos[i] + len[i] > modem_parts[0].bytes)) {
			close(fd);
			return;
		}
	scan = len[2] < MAIN_SCAN ? len[2] : MAIN_SCAN;
	buf = malloc(scan);
	if (buf && pread(fd, buf, scan, pos[2]) == (ssize_t)scan) {
		/* 16-byte fields, aligned in the partition */
		for (uint32_t o = (16 - pos[2] % 16) % 16; o + 5 * 16 <= scan; o += 16) {
			const unsigned char *f = buf + o;
			size_t m = 0;

			if (memcmp(f, "REV", 3) || !field(f, 4) || !field(f + 16, 6) || !field(f + 32, 3) ||
			    !memchr(f + 32, '.', 16) || memcmp(f + 48, "SM-", 3) || !field(f + 48, 4))
				continue;
			while (m < sizeof(s->cp_model) - 1 && isalnum(f[64 + m]))
				m++;
			if (m < 4 || f[64 + m] != '_')
				continue;
			put(s->cp_fw, sizeof(s->cp_fw), (const char *)f + 16);
			memcpy(s->cp_model, f + 64, m);
			s->cp_model[m] = 0;
			break;
		}
	}
	free(buf);
	close(fd);
}

/* "radio 50 · efs 20 · sec_efs 20 · cpefs 6" (MiB, said by the label), or what is wrong with one of them */
static int modem_parts_text(const struct zr_sys *s, enum zr_lang lang, char *buf, size_t size)
{
	size_t used = 0;

	buf[0] = 0;
	for (size_t i = 0; i < sizeof(modem_parts) / sizeof(modem_parts[0]); i++) {
		unsigned long long bytes;
		char dev[256], one[96];
		const int r = part_find(s, modem_parts[i].name, modem_parts[i].bytes, dev, sizeof(dev), &bytes);

		if (r == 1)
			snprintf(one, sizeof(one), "%s %llu", modem_parts[i].name, bytes >> 20);
		else if (r == 0)
			snprintf(one, sizeof(one), "%s %s", modem_parts[i].name, zr_tr(lang, "absente"));
		else if (r == -1)
			snprintf(one, sizeof(one), "%s %s", modem_parts[i].name, zr_tr(lang, "en double"));
		else
			snprintf(one, sizeof(one), "%s %s", modem_parts[i].name, zr_tr(lang, "taille inattendue"));
		if (used >= size)
			break;
		used += snprintf(buf + used, size - used, "%s%s", i ? " · " : "", one);
	}
	return 1;
}

/*
 * The board revision ztOS gives the modem: SYS_REV= in its launcher, read in
 * the installed system (0xaa, read on the phone in sessions 1 and 4 of
 * 2026-12-10 and 11 by revision.sh). The pins themselves are not read here.
 */
static int board_rev(const struct zr_sys *s, enum zr_lang lang, char *buf, size_t size)
{
	char text[16384];
	const char *p;

	if (!s->system[0] || slurp(s->system, "/usr/local/sbin/zmodemd-b1lte", text, sizeof(text)) <= 0)
		return 0;
	for (p = text; p; p = strchr(p, '\n') ? strchr(p, '\n') + 1 : NULL)
		if (!strncmp(p, "SYS_REV=0x", 10) && isxdigit((unsigned char)p[10]) && isxdigit((unsigned char)p[11]) &&
		    p[12] == '\n') {
			snprintf(buf, size, "0x%c%c (%s)", tolower((unsigned char)p[10]), tolower((unsigned char)p[11]),
				 zr_tr(lang, "valeur de ztOS"));
			return 1;
		}
	return 0;
}

static int zdata_code(const struct zr_sys *s, const char *word);

/*
 * The copy of NV (nv_data.bin, taken once from EFS by zmodemd copie-nv) is
 * in the data, var/lib/zmodem/nv: "zdata nv-etat" mounts them read-only and
 * looks only at the names and sizes, never at the bytes (they hold the IMEI).
 * Read once; again after a reset or a reinstallation.
 */
static int nv_state(struct zr_sys *s, enum zr_lang lang, char *buf, size_t size)
{
	const char *t;

	if (s->no_storage || s->job_state == ZR_JOB_RUNNING || s->console_pid > 0)
		return 0;
	if (!s->nv_read) {
		s->nv_code = zdata_code(s, "nv-etat");
		s->nv_read = s->nv_code != 2;	/* 2: another zdata at work: asked again at the next drawing */
	}
	switch (s->nv_code) {
	case 0: t = zr_tr(lang, "faite"); break;
	case 5: t = zr_tr(lang, "pas encore faite"); break;
	case 7: t = zr_tr(lang, "présente mais pas conforme : à examiner"); break;
	case 3: t = zr_tr(lang, "aucune donnée de ztOS"); break;
	case 6: t = zr_tr(lang, "ztOS n'a pas encore démarré sur ces données"); break;
	default: t = zr_tr(lang, "illisible"); break;
	}
	snprintf(buf, size, "%s", t);
	return 1;
}

static int sys_info(void *ctx, enum zr_info what, enum zr_lang lang, char *buf, size_t size)
{
	struct zr_sys *s = ctx;

	switch (what) {
	case ZR_I_MEMORY_GB: return memory_gb(s, buf, size);
	case ZR_I_STORAGE: return storage(s, lang, buf, size);
	case ZR_I_WIFI: return wifi(s, buf, size);
	case ZR_I_SERIAL:
		/*
		 * Section 15, point 4 (2026-12-12). Only Samsung's boot loader
		 * passes the serial number (on its command line, which uniLoader
		 * does not forward); x13alx's decision for 0.5.2: "not available",
		 * the uniLoader way in 0.6. A device tree that carries one is
		 * still believed.
		 */
		if (s->dt[ZR_I_SERIAL][0]) {
			snprintf(buf, size, "%s", s->dt[ZR_I_SERIAL]);
			return 1;
		}
		snprintf(buf, size, "%s", zr_tr(lang, "non disponible"));
		return 1;
	case ZR_I_IMEI:
		/* asked of the modem, which the recovery never starts */
		snprintf(buf, size, "%s", zr_tr(lang, "non disponible"));
		return 1;
	case ZR_I_BT:
		/*
		 * Bluetooth is a second function of the Wi-Fi chip (BCM4375: the
		 * Bluetooth firmware of this phone is bcm4375B1_*.hcd). The chip is
		 * named only when its Wi-Fi function was read on the PCIe bus, never
		 * from the device tree alone.
		 */
		if (!wifi(s, buf, size) || strcmp(buf, "Broadcom BCM4375")) {
			buf[0] = 0;
			return 0;
		}
		return 1;
	case ZR_I_MODEM:
		/*
		 * The LTE modem (CP) is inside the Exynos 9820 (the SM-G973F has no
		 * separate modem chip, unlike the 5G model's S5100): named only when
		 * the processor itself was recognised.
		 */
		if (strcmp(s->dt[ZR_I_CPU], "Samsung Exynos 9820"))
			return 0;
		/*
		 * recovery 1.3: its name as radio's version block gives it. The
		 * S5000AP of the Exynos 9820 is the LTE modem (the 5G of the
		 * SM-G977 is the separate S5100, absent here).
		 */
		if (!s->modem_read)
			modem_read(s);
		if (!strcmp(s->cp_model, "S5000AP"))
			snprintf(buf, size, "Samsung S5000AP · LTE");
		else
			snprintf(buf, size, "%s", zr_tr(lang, "intégré au processeur"));
		return 1;
	case ZR_I_MODEM_FW:
		if (!s->modem_read)
			modem_read(s);
		if (!s->cp_fw[0])
			return 0;
		snprintf(buf, size, "%s", s->cp_fw);
		return 1;
	case ZR_I_BOARD_REV:
		return board_rev(s, lang, buf, size);
	case ZR_I_MODEM_PARTS:
		return modem_parts_text(s, lang, buf, size);
	case ZR_I_NV:
		return nv_state(s, lang, buf, size);
	default:
		if (what >= ZR_I_COUNT || !s->dt[what][0])
			return 0;
		snprintf(buf, size, "%s", s->dt[what]);
		return 1;
	}
}

/* ---- battery ---- */

/*
 * The fuel gauge of the MAX77705 (address 0x36 on the bus 15d60000.i2c) is
 * read, never written: RepSOC (0x06, percent in the high byte) and AvgCurrent
 * (0x0b, signed, positive when charging, 0.3125 mA per unit: 1.5625 uV over
 * the 5 mOhm sense resistor of this phone, fg_resistor = 2 in its stock
 * tree). Same registers and scale as zbatt.sh. No
 * kernel driver holds the gauge in the recovery, so it is asked directly.
 * With a `root` (tests on the PC), the file <root>/batterie stands for it:
 * "78 -310" is 78 %, 310 mA drawn from the battery.
 */
static int gauge16(int fd, unsigned char reg, unsigned *value)
{
	unsigned char in[2];
	struct i2c_msg msgs[2] = {
		{ .addr = 0x36, .flags = 0, .len = 1, .buf = &reg },
		{ .addr = 0x36, .flags = I2C_M_RD, .len = 2, .buf = in },
	};
	struct i2c_rdwr_ioctl_data data = { .msgs = msgs, .nmsgs = 2 };

	if (ioctl(fd, I2C_RDWR, &data) != 2)
		return -1;
	*value = in[0] | (unsigned)in[1] << 8;
	return 0;
}

static int battery_read(const struct zr_sys *s, int *percent, int *ma)
{
	char dir[256], path[300];
	unsigned soc, cur;
	struct dirent *e;
	int fd = -1, ok;
	DIR *d;

	if (s->root[0]) {
		char text[32];

		return slurp(s->root, "/batterie", text, sizeof(text)) > 0 &&
		       sscanf(text, "%d %d", percent, ma) == 2 && *percent >= 0 && *percent <= 100;
	}
	snprintf(dir, sizeof(dir), "/sys/bus/platform/devices/15d60000.i2c");
	d = opendir(dir);
	if (!d)
		return 0;
	while (fd < 0 && (e = readdir(d)) != NULL)
		if (!strncmp(e->d_name, "i2c-", 4)) {
			snprintf(path, sizeof(path), "/dev/%s", e->d_name);
			fd = open(path, O_RDWR | O_CLOEXEC);
		}
	closedir(d);
	if (fd < 0)
		return 0;
	ok = !gauge16(fd, 0x06, &soc) && !gauge16(fd, 0x0b, &cur);
	close(fd);
	if (!ok)
		return 0;
	*percent = (int)(soc >> 8) + ((soc & 0xff) >= 0x80);
	if (*percent > 100)
		*percent = 100;
	*ma = (cur < 0x8000 ? (int)cur : (int)cur - 0x10000) * 3125 / 10000;
	return 1;
}

/* Asked at every picture, read at most once every 20 seconds. */
static int sys_battery(void *ctx, int *percent, int *ma)
{
	struct zr_sys *s = ctx;
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	if (!s->batt_at || t.tv_sec - s->batt_at >= 20) {
		s->batt_ok = battery_read(s, &s->batt_percent, &s->batt_ma);
		s->batt_at = t.tv_sec ? t.tv_sec : 1;
	}
	*percent = s->batt_percent;
	*ma = s->batt_ma;
	return s->batt_ok;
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

/*
 * Text of `used` bytes, ended by a newline, into lines (pointers into text,
 * which is changed in place): identifiers blanked, control characters made
 * spaces, empty lines left out. Returns the count; *out is NULL on failure.
 */
static size_t split_lines(char *text, size_t used, struct zr_log_line **out)
{
	size_t count = 0, n = 0;

	text[used] = 0;
	blank_identifiers(text);
	for (size_t i = 0; i < used; i++) {
		if ((unsigned char)text[i] < 0x20 && text[i] != '\n')
			text[i] = ' ';		/* nothing but text reaches the screen */
		count += text[i] == '\n';
	}
	*out = calloc(count ? count : 1, sizeof(struct zr_log_line));
	if (!*out)
		return 0;
	for (char *p = text, *nl; (nl = strchr(p, '\n')); p = nl + 1) {
		*nl = 0;
		if (*p)
			(*out)[n++] = (struct zr_log_line){ p, worrying(p) };
	}
	return n;
}

static size_t sys_log(void *ctx, enum zr_log_tab tab, const struct zr_log_line **lines)
{
	struct zr_sys *s = ctx;
	size_t used = 0;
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
	if (!used) {
		free(text);
		return 0;
	}
	s->log_text[tab] = text;
	s->log_count[tab] = split_lines(text, used, &s->log_lines[tab]);
	*lines = s->log_lines[tab];
	return s->log_count[tab];
}

/* ---- the journal of the work at hand ---- */

/*
 * What zflash and zdata say while they work (the hooks gather it in
 * /run/zrecovery-travail.log): its last 128 KiB, from the first whole line.
 * Asked at every picture, read again only when the file has changed size,
 * and at most twice a second.
 */
#define WORKLOG_MAX (128 * 1024)

static long ms_now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}

static size_t sys_worklog(void *ctx, const struct zr_log_line **lines)
{
	struct zr_sys *s = ctx;
	const long now = ms_now();
	char path[512], *text, *start;
	struct stat st;
	size_t used;
	FILE *f;

	*lines = s->wl_lines;
	if (s->wl_at && now - s->wl_at < 500)
		return s->wl_count;
	s->wl_at = now ? now : 1;
	snprintf(path, sizeof(path), "%s/run/zrecovery-travail.log", s->root);
	if (stat(path, &st) || st.st_size == s->wl_size)
		return s->wl_count;
	f = fopen(path, "rb");
	if (!f)
		return s->wl_count;
	text = malloc(WORKLOG_MAX + 2);
	if (!text) {
		fclose(f);
		return s->wl_count;
	}
	if (st.st_size > WORKLOG_MAX)
		fseek(f, (long)(st.st_size - WORKLOG_MAX), SEEK_SET);
	used = fread(text, 1, WORKLOG_MAX, f);
	fclose(f);
	start = text;
	if (st.st_size > WORKLOG_MAX) {		/* the first line is cut: left out */
		char *nl = memchr(text, '\n', used);

		start = nl ? nl + 1 : text + used;
	}
	used -= (size_t)(start - text);
	memmove(text, start, used);
	if (used && text[used - 1] != '\n')
		text[used++] = '\n';	/* a line still being written */
	free(s->wl_text);
	free(s->wl_lines);
	s->wl_text = text;
	s->wl_count = split_lines(text, used, &s->wl_lines);
	s->wl_size = (long)st.st_size;
	*lines = s->wl_lines;
	return s->wl_count;
}

/* ---- the data, before a reinstallation ---- */

/*
 * "zdata etat" says, reading two and sixteen bytes of userdata and nothing
 * else, whether it holds ztOS data: code 0 valid, 3 none; anything else, or
 * no storage, is "unknown", and the screen then offers no switch.
 */
/* zdata with one word, waited for; its code, -1 if it did not run to its end */
static int zdata_code(const struct zr_sys *s, const char *word)
{
	char path[256];
	int status;
	pid_t pid;

	snprintf(path, sizeof(path), "%s/bin/zdata", s->root);
	pid = fork();
	if (!pid) {
		const int null = open("/dev/null", O_RDWR);

		if (null >= 0) {
			dup2(null, 1);
			dup2(null, 2);
		}
		execl(path, "zdata", word, (char *)NULL);
		_exit(127);
	}
	if (pid < 0 || waitpid(pid, &status, 0) != pid || !WIFEXITED(status))
		return -1;
	return WEXITSTATUS(status);
}

static enum zr_data sys_data(void *ctx)
{
	const struct zr_sys *s = ctx;
	int code;

	if (s->no_storage)
		return ZR_DATA_UNKNOWN;
	code = zdata_code(s, "etat");
	return code == 0 ? ZR_DATA_VALID : code == 3 ? ZR_DATA_NONE : ZR_DATA_UNKNOWN;
}

/* ---- the serial console of ztOS ---- */

/*
 * Its state is the mark in the data, read by "zdata console-etat" (the data
 * mounted read-only, then unmounted; no lock changed): once, then again after
 * each change and after each reset or reinstallation. Never while one of them
 * runs: zdata and zflash have the partition then.
 */
static void console_reap(struct zr_sys *s, int wait)
{
	int status;
	pid_t r;

	if (s->console_pid <= 0)
		return;
	r = waitpid((pid_t)s->console_pid, &status, wait ? 0 : WNOHANG);
	if (!r)
		return;
	s->console_pid = 0;
	s->console_failed = r < 0 || !WIFEXITED(status) || WEXITSTATUS(status) != 0;
	s->console_read = 0;
}

static enum zr_console sys_console(void *ctx, int *failed)
{
	struct zr_sys *s = ctx;
	int code;

	*failed = 0;
	if (s->no_storage)
		return ZR_CONSOLE_UNKNOWN;
	console_reap(s, 0);
	if (s->console_pid > 0)
		return ZR_CONSOLE_BUSY;
	if (s->job_state == ZR_JOB_RUNNING)
		return ZR_CONSOLE_UNKNOWN;
	if (!s->console_read) {
		code = zdata_code(s, "console-etat");
		s->console_state = code == 0 ? ZR_CONSOLE_ON : code == 5 ? ZR_CONSOLE_OFF : code == 3 ? ZR_CONSOLE_NO_DATA :
				   code == 6 ? ZR_CONSOLE_NEVER_STARTED : ZR_CONSOLE_UNKNOWN;
		s->console_read = 1;
	}
	*failed = s->console_failed;
	return s->console_state;
}

/* the hook /etc/zrecovery/console, in the background: the screen says "being changed" meanwhile */
static pid_t hook_start(const struct zr_sys *s, const char *name, const char *arg);

static void console_set(struct zr_sys *s, int on)
{
	if (s->no_storage || s->console_pid > 0 || s->job_state == ZR_JOB_RUNNING)
		return;
	s->console_failed = 0;
	s->console_read = 0;
	s->console_pid = hook_start(s, "console", on ? "on" : "off");
	if (s->console_pid <= 0) {
		s->console_pid = 0;
		s->console_failed = 1;
	}
}

/* ---- actions ---- */

/*
 * Restart and power off go straight to the kernel, which writes the mode the
 * boot loader reads (reboot-mode node of our device tree: "recovery",
 * "download"). The USB shell is done by the recovery image's own script,
 * /etc/zrecovery/usb-shell, and read again after each change.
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

/* the hook's exit code; 127: it could not be started (absent), -1: no process */
static int hook(const struct zr_sys *s, const char *name, const char *arg)
{
	const pid_t pid = hook_start(s, name, arg);
	int status;

	if (pid <= 0 || waitpid(pid, &status, 0) != pid)
		return -1;
	return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

/*
 * 2026-12-14. The USB shell as its hook says: "usb-shell etat" gives 0 open,
 * 5 closed; anything else (127: no hook in this image) is "not available".
 * After a change, the state is read again: the switch shows what is, and a
 * change that did not take is said on its row.
 */
static int usb_read(const struct zr_sys *s)
{
	const int code = hook(s, "usb-shell", "etat");

	return code == 0 ? 1 : code == 5 ? 0 : -1;
}

static void usb_set(struct zr_sys *s, int on)
{
	const int code = hook(s, "usb-shell", on ? "on" : "off");

	s->usb_state = usb_read(s);
	s->usb_failed = code != 0 || s->usb_state != on;
}

static int sys_usb(void *ctx, int *failed)
{
	struct zr_sys *s = ctx;

	if (s->usb_state == -2)
		s->usb_state = s->dry ? s->usb_hint : usb_read(s);
	*failed = s->usb_failed;
	return s->usb_state;
}

/*
 * 2026-12-14. A reinstallation started from the PC (installer-depuis-pc.sh
 * runs the hook over the USB shell): the hook holds /run/zrecovery.encours
 * and has written "PID MODE" in /run/zrecovery.mode before anything else.
 * Ours is our child (job_pid); any other living one is from the PC. Its end
 * is read in the journal of the work: "== reinstall termine" after its start.
 */
static int ext_alive(long pid)
{
	char path[64];
	struct stat st;

	snprintf(path, sizeof(path), "/proc/%ld", pid);
	return pid > 0 && !stat(path, &st);
}

static void ext_watch(struct zr_sys *s)
{
	char text[128], mode[32], path[256];
	long pid = 0;
	struct stat st;

	if (s->job_state == ZR_JOB_RUNNING && s->ext_pid > 0) {
		char *log, *start, *end;
		long n;

		/* tests (dry): the hook "lives" as long as its lock is there */
		snprintf(path, sizeof(path), "%s/run/zrecovery.encours", s->root);
		if (s->dry ? !stat(path, &st) : ext_alive(s->ext_pid))
			return;
		/* gone: how it ended, from the journal of the work */
		log = malloc(1 << 20);
		n = log ? slurp(s->root, "/run/zrecovery-travail.log", log, 1 << 20) : 0;
		start = end = NULL;
		for (char *p = log; n > 0 && (p = strstr(p, "== reinstall ")); p++) {
			if (!strncmp(p, "== reinstall termine", 20))
				end = p;
			else
				start = p;
		}
		s->job_state = end && (!start || end > start) ? ZR_JOB_DONE : ZR_JOB_FAILED;
		s->ext_pid = 0;
		free(log);
		return;
	}
	if (s->job_state == ZR_JOB_RUNNING)
		return;		/* our own action: nothing else can hold the line */
	snprintf(path, sizeof(path), "%s/run/zrecovery.encours", s->root);
	if (stat(path, &st) || !S_ISDIR(st.st_mode))
		return;
	if (slurp(s->root, "/run/zrecovery.mode", text, sizeof(text)) <= 0 ||
	    sscanf(text, "%ld %31s", &pid, mode) != 2 || pid <= 0 || pid == s->job_pid)
		return;
	if (!s->dry && !ext_alive(pid))
		return;		/* a lock left by a hook that died: nothing to follow */
	s->ext_pid = pid;
	s->ext_mode = !strcmp(mode, "garder-donnees") ? 1 : 2;
	s->job_kind = 1;
	s->job_state = ZR_JOB_RUNNING;
	s->console_read = 0;	/* the data may change: read again afterwards */
	s->nv_read = 0;
}

static int sys_job_from_pc(void *ctx)
{
	struct zr_sys *s = ctx;

	ext_watch(s);
	return s->ext_mode;
}

/*
 * Reset and reinstallation: long, and done by the image's scripts, which hold
 * the checks (zdata with its guards, zflash with its guards). The screens only
 * start them, after the typed word, and follow them. The reinstallation is
 * always told what to do with the data, in so many words: "garder-donnees"
 * (kept if valid, created otherwise) or "effacer-donnees" (erased and created
 * again after the system), the second only when the screen announced it.
 */
static void job_start(struct zr_sys *s, enum zr_action action)
{
	if (s->job_state == ZR_JOB_RUNNING)
		return;
	console_reap(s, 1);	/* a change of the console still at work ends first: one zdata at a time */
	s->console_read = 0;	/* the data may change: the console is read again afterwards */
	s->console_failed = 0;
	s->nv_read = 0;		/* and the copy of NV */
	s->job_kind = action != ZR_ACT_RESET;
	s->ext_pid = 0;
	s->ext_mode = 0;	/* this one is ours */
	s->job_pid = action == ZR_ACT_RESET ? hook_start(s, "reset", NULL) :
		     hook_start(s, "reinstall", action == ZR_ACT_REINSTALL_FRESH ? "effacer-donnees" : "garder-donnees");
	s->job_state = s->job_pid > 0 ? ZR_JOB_RUNNING : ZR_JOB_FAILED;
}

/*
 * Calling the reinstallation off: a note for zflash, which looks for it
 * between two requests of the PC and stops (code 3, lock put back) only if
 * nothing has been written yet; otherwise it removes the note and goes on.
 */
static void job_cancel(struct zr_sys *s)
{
	char path[256];
	FILE *f;

	if (s->job_state != ZR_JOB_RUNNING || !s->job_kind || s->ext_pid > 0)
		return;		/* started from the PC: not this screen's to call off */
	snprintf(path, sizeof(path), "%s/run/zrecovery.annuler", s->root);
	f = fopen(path, "w");
	if (f) {
		fputs("annuler\n", f);
		fclose(f);
	}
}

static enum zr_job sys_job(void *ctx, char *line, size_t size)
{
	struct zr_sys *s = ctx;
	char text[4096], *last;
	int status;

	line[0] = 0;
	ext_watch(s);		/* a reinstallation from the PC, started or ended */
	if (s->job_state == ZR_JOB_RUNNING && s->job_pid > 0 && waitpid((pid_t)s->job_pid, &status, WNOHANG) == s->job_pid) {
		/* code 3 of the reinstallation: called off before anything was written */
		s->job_state = !WIFEXITED(status) ? ZR_JOB_FAILED : !WEXITSTATUS(status) ? ZR_JOB_DONE :
			       WEXITSTATUS(status) == 3 && s->job_kind ? ZR_JOB_CANCELLED : ZR_JOB_FAILED;
		s->job_pid = 0;
	}
	if (s->job_state != ZR_JOB_NONE &&
	    slurp(s->root, "/run/zrecovery.etape", text, sizeof(text)) > 0) {	/* the step, written by zflash and zdata */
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
		[ZR_ACT_RESET] = "reset", [ZR_ACT_REINSTALL] = "reinstall garder-donnees",
		[ZR_ACT_REINSTALL_FRESH] = "reinstall effacer-donnees", [ZR_ACT_CANCEL] = "cancel",
		[ZR_ACT_CONSOLE_ON] = "console on", [ZR_ACT_CONSOLE_OFF] = "console off",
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
		if (action == ZR_ACT_RESET || action == ZR_ACT_REINSTALL || action == ZR_ACT_REINSTALL_FRESH) {
			s->job_kind = action != ZR_ACT_RESET;
			s->job_state = ZR_JOB_DONE;
		}
		if (action == ZR_ACT_CONSOLE_ON || action == ZR_ACT_CONSOLE_OFF)
			s->console_read = 0;	/* read again from the sample tree */
		if (action == ZR_ACT_USB_SHELL_ON || action == ZR_ACT_USB_SHELL_OFF) {
			/* tests: ZR_ESSAI_USB=absent (no hook) or refus (the hook fails) */
			const char *e = getenv("ZR_ESSAI_USB");
			const int on = action == ZR_ACT_USB_SHELL_ON;

			if (s->usb_state == -2)
				s->usb_state = s->usb_hint;
			if (e && !strcmp(e, "absent"))
				s->usb_state = -1;
			else if (!e || strcmp(e, "refus"))
				s->usb_state = on;
			s->usb_failed = s->usb_state != on;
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
	case ZR_ACT_USB_SHELL_ON:
	case ZR_ACT_USB_SHELL_OFF:
		usb_set(s, action == ZR_ACT_USB_SHELL_ON);
		break;
	case ZR_ACT_RESET:
	case ZR_ACT_REINSTALL:
	case ZR_ACT_REINSTALL_FRESH:
		/* without storage there is nothing to erase or to write: say so, never "done" */
		if (s->no_storage) {
			s->job_kind = action != ZR_ACT_RESET;
			s->job_state = ZR_JOB_FAILED;
			break;
		}
		job_start(s, action);
		break;
	case ZR_ACT_CANCEL:
		job_cancel(s);
		break;
	case ZR_ACT_CONSOLE_ON:
	case ZR_ACT_CONSOLE_OFF:
		console_set(s, action == ZR_ACT_CONSOLE_ON);
		break;
	}
}

void zr_sys_ops(struct zr_sys *s, struct zr_ops *ops)
{
	ops->log = sys_log;
	ops->action = sys_action;
	ops->job = sys_job;
	ops->battery = sys_battery;
	ops->data = sys_data;
	ops->worklog = sys_worklog;
	ops->console = sys_console;
	ops->usb = sys_usb;
	ops->job_from_pc = sys_job_from_pc;
	ops->ctx = s;
	ops->info = sys_info;
	ops->version = s->version[0] ? s->version : NULL;
	ops->version_from_system = s->from_system;
	ops->kernel = s->kernel;
}
