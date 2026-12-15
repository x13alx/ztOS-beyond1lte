// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, les horloges du noyau (etude-06-horloge.md 3.2).
 *
 *   alarmes   : CLOCK_REALTIME_ALARM, échéance absolue, annulée si l'heure
 *               saute (TFD_TIMER_CANCEL_ON_SET) : on recalcule ;
 *   minuteurs : CLOCK_BOOTTIME_ALARM, échéance absolue : compte la veille,
 *               ne voit pas les sauts d'heure ;
 *   repli     : CLOCK_REALTIME et CLOCK_BOOTTIME si le noyau refuse les
 *               horloges *_ALARM (pas de CAP_WAKE_ALARM, pas de RTC de
 *               réveil). Le service marche, mais ne sort pas d'une veille.
 *
 * Aucune écriture matérielle ici : ni /dev/rtc0, ni wakealarm. La
 * programmation de la RTC est l'affaire du noyau (règle 11, étude § 4).
 *
 * Variante de banc (-DZA_BANC) : l'heure murale est décalée par un fichier,
 * le boot_id, le dossier du fuseau et les témoins d'heure sûre sont
 * remplaçables par l'environnement. Rien de cela n'est compilé dans le
 * programme de l'image.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/timerfd.h>
#include <time.h>
#include <unistd.h>

#include "zalarmd.h"

#ifdef ZA_BANC
static long long decalage;	/* secondes ajoutées à l'heure murale */

static const char *banc(const char *nom, const char *defaut)
{
	const char *v = getenv(nom);

	return v && *v ? v : defaut;
}

/* relit le décalage (ZALARMD_BANC_DECALAGE) : le banc s'en sert pour faire sauter l'heure */
void za_banc_relit(void)
{
	const char *chemin = getenv("ZALARMD_BANC_DECALAGE");
	FILE *f = chemin ? fopen(chemin, "r") : NULL;
	long long v = 0;

	if (f) {
		if (fscanf(f, "%lld", &v) != 1)
			v = 0;
		fclose(f);
	}
	decalage = v;
}
#else
#define decalage 0LL
#define banc(nom, defaut) (defaut)
void za_banc_relit(void)
{
}
#endif

long long za_maintenant(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_REALTIME, &ts);
	return (long long)ts.tv_sec + decalage;
}

long long za_boot_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_BOOTTIME, &ts);
	return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/* l'identifiant de ce démarrage du noyau ; "" s'il ne se lit pas */
void za_boot_id(char *out, size_t taille)
{
	FILE *f = fopen(banc("ZALARMD_BANC_BOOTID", "/proc/sys/kernel/random/boot_id"), "r");

	out[0] = 0;
	if (!f)
		return;
	if (fgets(out, (int)taille, f))
		out[strcspn(out, "\r\n")] = 0;
	else
		out[0] = 0;
	fclose(f);
}

/*
 * Ouvre la minuterie des alarmes (murale) ou celle des minuteurs.
 * *reveille : vrai si elle peut sortir le téléphone de la veille.
 */
static int refus_alarme;	/* errno du dernier refus d'une horloge *_ALARM */

int za_minuterie_ouvre(bool murale, bool *reveille)
{
	int fd = timerfd_create(murale ? CLOCK_REALTIME_ALARM : CLOCK_BOOTTIME_ALARM,
				TFD_NONBLOCK | TFD_CLOEXEC);

	*reveille = fd >= 0;
	if (fd < 0)
		refus_alarme = errno;
	if (fd < 0)
		fd = timerfd_create(murale ? CLOCK_REALTIME : CLOCK_BOOTTIME,
				    TFD_NONBLOCK | TFD_CLOEXEC);
	return fd;
}

/*
 * Arme sur une échéance absolue : secondes d'heure murale, ou millisecondes
 * de CLOCK_BOOTTIME. 0 désarme. Une échéance passée sonne tout de suite.
 */
int za_minuterie_arme(int fd, bool murale, long long echeance)
{
	struct itimerspec its = { 0 };
	int drapeaux = TFD_TIMER_ABSTIME;

	if (murale) {
		drapeaux |= TFD_TIMER_CANCEL_ON_SET;
		if (echeance) {
			echeance -= decalage;
			its.it_value.tv_sec = echeance > 1 ? (time_t)echeance : 1;
		}
	} else if (echeance) {
		if (echeance < 1)
			echeance = 1;
		its.it_value.tv_sec = (time_t)(echeance / 1000);
		its.it_value.tv_nsec = (long)(echeance % 1000) * 1000000;
	}
	return timerfd_settime(fd, drapeaux, &its, NULL);
}

/*
 * L'heure est-elle sûre ? timesyncd a synchronisé pendant ce démarrage, ou
 * zclock-b1lte a pris l'heure de la RTC et l'a jugée plausible
 * (etat=regle dans /run/zclock-b1lte ; etude-alarme.md § 2).
 */
bool za_heure_sure(void)
{
	char ligne[128];
	bool sure = false;
	FILE *f;

	if (access(banc("ZALARMD_BANC_SYNC", "/run/systemd/timesync/synchronized"), F_OK) == 0)
		return true;
	f = fopen(banc("ZALARMD_BANC_ZCLOCK", "/run/zclock-b1lte"), "r");
	while (f && fgets(ligne, sizeof(ligne), f))
		if (!strcmp(ligne, "etat=regle\n"))
			sure = true;
	if (f)
		fclose(f);
	return sure;
}

/*
 * Le réveil depuis la veille, tel qu'il est vraiment (etude-06-horloge.md
 * 3.2, vague 2 lot 3). Trois conditions, toutes nécessaires :
 *  1. les horloges *_ALARM ouvertes (CAP_WAKE_ALARM : l'unité la demande,
 *     AmbientCapabilities ; le gestionnaire de la session l'a, relevé 7.5) ;
 *  2. une RTC qui sait programmer une alarme (fichier wakealarm de rtc0 :
 *     zrtc-b1lte en mode alarme, puis rtc-s5m avec le socle) ;
 *  3. cette RTC autorisée à réveiller (power/wakeup = enabled).
 * Rien n'est lu dans la RTC elle-même : ni l'heure, ni wakealarm (une lecture
 * de l'heure de la RTC est une écriture RUDR au PMIC) ; seulement la
 * présence du fichier et le texte de power/wakeup, tenu par le noyau.
 * Rend "alarm", "sans-droit", "sans-rtc" ou "rtc-sans-reveil".
 */
const char *za_reveil_etat(bool horloges_alarme)
{
	return za_reveil_etat_dans(banc("ZALARMD_BANC_RTC", "/sys/class/rtc/rtc0"), horloges_alarme);
}

/* la même, pour une RTC donnée (essais) */
const char *za_reveil_etat_dans(const char *rtc, bool horloges_alarme)
{
	static const char *const reveils[] = { "device/power/wakeup", "power/wakeup" };
	char chemin[256], ligne[32];

	if (!horloges_alarme)
		return "sans-droit";
	snprintf(chemin, sizeof(chemin), "%s/wakealarm", rtc);
	if (access(chemin, F_OK) != 0)
		return "sans-rtc";
	for (unsigned i = 0; i < sizeof(reveils) / sizeof(reveils[0]); i++) {
		FILE *f;

		snprintf(chemin, sizeof(chemin), "%s/%s", rtc, reveils[i]);
		f = fopen(chemin, "r");
		if (!f)
			continue;
		if (fgets(ligne, sizeof(ligne), f) && !strncmp(ligne, "enabled", 7)) {
			fclose(f);
			return "alarm";
		}
		fclose(f);
	}
	return "rtc-sans-reveil";
}

/* la phrase du journal pour un état du réveil (jamais de silence) */
const char *za_reveil_phrase(const char *etat)
{
	if (!strcmp(etat, "alarm"))
		return "réveil depuis la veille : prêt (horloges d'alarme, rtc0 capable de réveiller)";
	if (!strcmp(etat, "sans-droit"))
		return refus_alarme == EPERM
			? "réveil depuis la veille : IMPOSSIBLE, CAP_WAKE_ALARM refusée ; les alarmes sonnent "
			  "téléphone éveillé seulement"
			: "réveil depuis la veille : IMPOSSIBLE, horloges d'alarme refusées par le noyau ; "
			  "les alarmes sonnent téléphone éveillé seulement";
	if (!strcmp(etat, "sans-rtc"))
		return "réveil depuis la veille : IMPOSSIBLE, aucune RTC capable d'une alarme (rtc0/wakealarm "
		       "absent) ; les alarmes sonnent téléphone éveillé seulement";
	return "réveil depuis la veille : IMPOSSIBLE, rtc0 n'est pas autorisée à réveiller (power/wakeup) ; "
	       "les alarmes sonnent téléphone éveillé seulement";
}

/*
 * Un appel est-il en cours ? « call= » dans l'état publié par le démon du
 * modem (comm/comm.h de ztMETRO : modem_value) : vide ou « idle », non.
 * Un appel passe avant l'alarme (décision de x13alx, etude-interface.md 8.2).
 */
const char *za_etat_modem(void)
{
	return banc("ZALARMD_BANC_MODEM", "/run/ztoscorenetworking/status");
}

bool za_appel_en_cours(void)
{
	const char *chemins[] = { za_etat_modem(), "/run/zrn-modem/status" };
	char ligne[160];

	for (unsigned i = 0; i < sizeof(chemins) / sizeof(chemins[0]); i++) {
		FILE *f = fopen(chemins[i], "r");
		bool appel = false;

		if (!f)
			continue;
		while (fgets(ligne, sizeof(ligne), f))
			if (!strncmp(ligne, "call=", 5)) {
				ligne[strcspn(ligne, "\r\n")] = 0;
				appel = ligne[5] && strcmp(ligne + 5, "idle");
			}
		fclose(f);
		return appel;
	}
	return false;
}

/* le dossier où le fuseau du système est posé (lien « localtime ») */
const char *za_dossier_fuseau(void)
{
	return banc("ZALARMD_BANC_ETC", "/etc");
}

/*
 * Le fuseau du système a changé : la libc relit /etc/localtime à tzset()
 * quand TZ n'est pas posée. Au banc, le nom du fuseau est lu dans le fichier
 * « fuseau » du dossier surveillé.
 */
void za_fuseau_relit(void)
{
#ifdef ZA_BANC
	char chemin[512], nom[128] = "";
	FILE *f;

	snprintf(chemin, sizeof(chemin), "%s/fuseau", za_dossier_fuseau());
	f = fopen(chemin, "r");
	if (f) {
		if (fgets(nom, sizeof(nom), f))
			nom[strcspn(nom, "\r\n")] = 0;
		fclose(f);
	}
	if (nom[0])
		setenv("TZ", nom, 1);
#endif
	tzset();
}
