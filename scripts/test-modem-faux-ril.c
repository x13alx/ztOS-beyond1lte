/*
 * test-modem-faux-ril : une fausse libsec-ril.so pour essayer rild-lite sur
 * le PC (scripts/test-modem-b1lte.sh). Écrit pour ztOS beyond1lte,
 * 2026-12-04. Aucun vrai identifiant : toutes les valeurs « secrètes »
 * commencent par FAUX- (l'essai les cherche dans le journal).
 *
 * Mêmes structures que rild-lite.c (AOSP ril.h, version multi-SIM). Chaque
 * demande est notée, une ligne « REQ [adresse composée] », dans le fichier
 * $FAUX_RIL_LOG. Réponses :
 *   11, 38, 39, 105, 125   une chaîne FAUX-… ; 38 avec un entier : la même,
 *                          300 ms plus tard (le client sera parti)
 *   98                     quatre chaînes (IMEI, IMEISV, ESN, MEID)
 *   9                      un appel, numéro FAUX-NUMERO-9
 *   22                     opérateur public : OPERATEUR-PUBLIC, OP, 00101
 *   59                     un écran du mode service, FAUX-SERVICE-59
 *   990 (chaînes)          message 1003 avec la PDU donnée
 *   991                    messages 1006 (USSD), 11000 (Samsung), 1009 (signal)
 *   992                    une réponse interne (sans jeton) FAUX-INTERNE
 *   993                    message 1001 (rild-lite demande alors 9 lui-même)
 *   autres                 sans données
 * Ajouté le 2026-12-04 (marche M8, commande « imei » de zcell) : si le
 * fichier $FAUX_RIL_LOG.sans98 existe, 98 répond l'erreur 6
 * (REQUEST_NOT_SUPPORTED) ; si $FAUX_RIL_LOG.eteint existe, 38, 39 et 98
 * répondent l'erreur 1 (RADIO_NOT_AVAILABLE). Lus à chaque demande.
 */
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef void *RIL_Token;
typedef struct {
	int version;
	void (*onRequest)(int req, void *data, size_t len, RIL_Token t, int socket_id);
	int (*onStateRequest)(int socket_id);
	int (*supports)(int req);
	void (*onCancel)(RIL_Token t);
	const char *(*getVersion)(void);
} RIL_RadioFunctions;
struct RIL_Env {
	void (*OnRequestComplete)(RIL_Token t, int e, void *resp, size_t len);
	void (*OnUnsolicitedResponse)(int unsol, const void *data, size_t len, int socket_id);
	void *(*RequestTimedCallback)(void (*cb)(void *), void *param, const void *rel);
	void (*OnRequestAck)(RIL_Token t);
};
typedef struct { char *address; int clir; void *uusInfo; } RIL_Dial;
typedef struct {
	int state, index, toa; char isMpty, isMT, als, isVoice, isVoicePrivacy;
	char *number; int numberPresentation; char *name; int namePresentation;
	void *uusInfo;
} RIL_Call;

static const struct RIL_Env *env;

static void note(int req, const char *extra)
{
	const char *f = getenv("FAUX_RIL_LOG");
	FILE *o = f ? fopen(f, "a") : NULL;
	if (!o)
		return;
	fprintf(o, "%d%s%s\n", req, extra ? " " : "", extra ? extra : "");
	fclose(o);
}

static void done(RIL_Token t, const char *s)
{
	env->OnRequestComplete(t, 0, (void *)s, strlen(s) + 1);
}

static void *later(void *t)
{
	usleep(300000);
	done(t, "FAUX-IMEI-38-TARD");
	return NULL;
}

/* $FAUX_RIL_LOG.SUFFIX existe-t-il ? */
static int flag(const char *suffix)
{
	const char *f = getenv("FAUX_RIL_LOG");
	char p[4096];
	if (!f || snprintf(p, sizeof(p), "%s.%s", f, suffix) >= (int)sizeof(p))
		return 0;
	return access(p, F_OK) == 0;
}

static void on_request(int req, void *data, size_t len, RIL_Token t, int socket_id)
{
	(void)socket_id;
	note(req, req == 10 && data ? ((RIL_Dial *)data)->address : NULL);
	if ((req == 38 || req == 39 || req == 98) && flag("eteint")) {
		env->OnRequestComplete(t, 1, NULL, 0);	/* RADIO_NOT_AVAILABLE */
		return;
	}
	if (req == 98 && flag("sans98")) {
		env->OnRequestComplete(t, 6, NULL, 0);	/* REQUEST_NOT_SUPPORTED */
		return;
	}
	switch (req) {
	case 11: done(t, "FAUX-IMSI-11"); return;
	case 38:
		if (len) {
			pthread_t th;
			pthread_create(&th, NULL, later, t);
			pthread_detach(th);
			return;
		}
		done(t, "FAUX-IMEI-38");
		return;
	case 39: done(t, "FAUX-IMEISV-39"); return;
	case 105: done(t, "FAUX-AUTH-105"); return;
	case 125: done(t, "FAUX-AUTH-125"); return;
	case 98: {
		char *v[4] = { "FAUX-IMEI-98", "FAUX-SV-98", "FAUX-ESN-98", "FAUX-MEID-98" };
		env->OnRequestComplete(t, 0, v, sizeof(v));
		return;
	}
	case 9: {
		static RIL_Call c = { .state = 0, .index = 1, .isVoice = 1, .number = "FAUX-NUMERO-9" };
		RIL_Call *v[1] = { &c };
		env->OnRequestComplete(t, 0, v, sizeof(v));
		return;
	}
	case 22: {
		char *v[3] = { "OPERATEUR-PUBLIC", "OP", "00101" };
		env->OnRequestComplete(t, 0, v, sizeof(v));
		return;
	}
	case 59: {
		static const char screen[] = "\x08\x01\x00\x20  FAUX-SERVICE-59 ";
		env->OnRequestComplete(t, 0, (void *)screen, sizeof(screen) - 1);
		return;
	}
	case 990:
		env->OnRequestComplete(t, 0, NULL, 0);
		if (len >= sizeof(char *) && ((char **)data)[0])
			env->OnUnsolicitedResponse(1003, ((char **)data)[0], strlen(((char **)data)[0]) + 1, 0);
		return;
	case 991: {
		env->OnRequestComplete(t, 0, NULL, 0);
		char *ussd[2] = { "0", "FAUX-USSD-1006" };
		env->OnUnsolicitedResponse(1006, ussd, sizeof(ussd), 0);
		static const char oem[] = "FAUX-OEM-11000";
		env->OnUnsolicitedResponse(11000, oem, sizeof(oem), 0);
		int sig[4] = { 17, 99, -1, -1 };
		env->OnUnsolicitedResponse(1009, sig, sizeof(sig), 0);
		return;
	}
	case 992:
		done(NULL, "FAUX-INTERNE");
		env->OnRequestComplete(t, 0, NULL, 0);
		return;
	case 993:
		env->OnRequestComplete(t, 0, NULL, 0);
		env->OnUnsolicitedResponse(1001, NULL, 0, 0);
		return;
	}
	env->OnRequestComplete(t, 0, NULL, 0);
}

static int state(int socket_id) { (void)socket_id; return 10; }
static int supports(int req) { (void)req; return 1; }
static void cancel(RIL_Token t) { (void)t; }
static const char *version(void) { return "faux-ril (essai ztOS)"; }

static const RIL_RadioFunctions funcs = { 12, on_request, state, supports, cancel, version };

/* comme la libsec-ril.so d'Evolution X : enregistre un service au démarrage
 * (correctif 0005, V1) ; sans la définition de rild-lite, rien n'est appelé */
extern int AServiceManager_addService(void *binder, const char *instance) __attribute__((weak));

const RIL_RadioFunctions *RIL_Init(const struct RIL_Env *e, int argc, char **argv)
{
	{
		const char *f = getenv("FAUX_RIL_LOG");
		FILE *o = f ? fopen(f, "a") : NULL;
		if (o) {
			fprintf(o, "addService=%d\n", AServiceManager_addService ? AServiceManager_addService(NULL, "faux/slot1") : -1);
			fclose(o);
		}
	}
	(void)argc;
	(void)argv;
	env = e;
	return &funcs;
}
