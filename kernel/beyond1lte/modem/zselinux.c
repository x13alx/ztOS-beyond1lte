// SPDX-License-Identifier: GPL-2.0
/*
 * ztOS beyond1lte, voie V2 du modem (docs/etudes/etude-modem.md, section 17) :
 * libzselinux.so, chargé par LD_PRELOAD dans servicemanager et
 * vndservicemanager d'Evolution X, et dans eux seuls.
 *
 * Pourquoi. Notre noyau a binder (BINDER=1) mais pas SELinux : l'activer
 * sélectionne NETWORK_SECMARK, qui change struct sk_buff, et les modules de
 * la racine installée ne seraient plus sûrs. Or le servicemanager d'Android
 * exige SELinux en deux endroits, lus dans son binaire et dans le noyau :
 *
 * 1. Au démarrage (Access::Access) : « Check failed:
 *    selinux_status_open(true) >= 0 » et « Check failed:
 *    getcon(&mThisProcessContext) == 0 ». Sans selinuxfs, il s'arrête.
 * 2. À chaque appel : il devient gestionnaire de contexte par
 *    BINDER_SET_CONTEXT_MGR_EXT avec FLAT_BINDER_FLAG_TXN_SECURITY_CTX ; le
 *    noyau joint alors à chaque transaction le contexte de l'appelant
 *    (drivers/android/binder.c, security_secid_to_secctx), et sans LSM cette
 *    fonction rend -EOPNOTSUPP : la transaction échoue (BR_FAILED_REPLY).
 *
 * Ce que fait ce fichier. Les onze fonctions de libselinux que
 * servicemanager importe répondent « permis » (aucune politique n'existe
 * ici, et le seul client est notre RIL) ; ioctl refuse
 * BINDER_SET_CONTEXT_MGR_EXT (EINVAL), ce qui fait retomber libbinder sur
 * BINDER_SET_CONTEXT_MGR, sans contexte demandé au noyau : le contexte de
 * l'appelant est alors pris par getpidcon, qui est ici. Tout autre ioctl
 * passe tel quel.
 *
 * Rien n'est installé : le fichier est posé par modem.sh dans la racine
 * Android de zmodem-b1lte (/data/zril), pour la durée de l'essai.
 */
#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <unistd.h>
#include <linux/android/binder.h>

#define EXPORTE __attribute__((visibility("default")))

static char poignee;	/* une adresse non nulle pour les « handles » */

static void dit_une_fois(void)
{
	static int fait;

	if (fait)
		return;
	fait = 1;
	fprintf(stderr, "# zselinux: faux libselinux actif (pid %d)\n", getpid());
}

static int contexte(char **con, const char *valeur)
{
	*con = strdup(valeur);
	return *con ? 0 : -1;
}

EXPORTE int selinux_status_open(int fallback)
{
	(void)fallback;
	dit_une_fois();
	return 0;
}

EXPORTE int selinux_status_updated(void)
{
	return 0;
}

/* union selinux_callback : une union de pointeurs, passée comme un pointeur */
EXPORTE void selinux_set_callback(int type, void *cb)
{
	(void)type;
	(void)cb;
}

EXPORTE int selinux_log_callback(int type, const char *fmt, ...)
{
	(void)type;
	(void)fmt;
	return 0;
}

EXPORTE int selinux_vendor_log_callback(int type, const char *fmt, ...)
{
	(void)type;
	(void)fmt;
	return 0;
}

EXPORTE int getcon(char **con)
{
	dit_une_fois();
	return contexte(con, "u:r:servicemanager:s0");
}

EXPORTE int getpidcon(pid_t pid, char **con)
{
	(void)pid;
	return contexte(con, "u:r:ztos:s0");
}

EXPORTE void freecon(char *con)
{
	free(con);
}

EXPORTE int selinux_check_access(const char *scon, const char *tcon,
				 const char *tclass, const char *perm, void *aux)
{
	(void)scon;
	(void)tcon;
	(void)tclass;
	(void)perm;
	(void)aux;
	return 0;
}

EXPORTE int selabel_lookup(void *handle, char **con, const char *key, int type)
{
	(void)handle;
	(void)key;
	(void)type;
	return contexte(con, "u:object_r:ztos_service:s0");
}

EXPORTE void selabel_close(void *handle)
{
	(void)handle;
}

EXPORTE void *selinux_android_service_context_handle(void)
{
	return &poignee;
}

EXPORTE void *selinux_android_vendor_service_context_handle(void)
{
	return &poignee;
}

/* bionic : int ioctl(int, int, ...) */
EXPORTE int ioctl(int fd, int req, ...)
{
	va_list ap;
	void *arg;

	va_start(ap, req);
	arg = va_arg(ap, void *);
	va_end(ap);
	if ((unsigned int)req == (unsigned int)BINDER_SET_CONTEXT_MGR_EXT) {
		fprintf(stderr, "# zselinux: BINDER_SET_CONTEXT_MGR_EXT refuse (EINVAL), libbinder retombe sur BINDER_SET_CONTEXT_MGR\n");
		errno = EINVAL;
		return -1;
	}
	return (int)syscall(__NR_ioctl, fd, (unsigned int)req, arg);
}
