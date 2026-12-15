// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/telephone : l'appel. L'automate (ce que l'état du modem veut
 * dire pour la page), la sonnerie, l'écran d'appel en cours (maquette B2) et
 * d'appel entrant (B4), et « répondre par SMS ».
 *
 * Idées reprises de phone/ztphone.c de ztMETRO 0.5.3.3, lu en entier : un
 * appel composé ici n'est jamais « à décrocher » ; délais de grâce (composé
 * pas encore vu, réponse pas encore suivie) ; « appel terminé » une seconde ;
 * c'est l'appli qui sonne sur le S10 ; pas de tonalité locale pendant la
 * numérotation. Le code est à nous.
 *
 * Plus de lecture de l'état quatre fois par seconde : l'état est suivi par
 * inotify ; une minuterie n'est armée que pendant un délai de grâce (250 ms)
 * ou pour le chronomètre d'un appel affiché (1 s).
 *
 * B4 : « répondre », « ignorer » et « répondre par SMS… » sont ancrés en bas ;
 * le nom tient sur trois lignes au plus ; la zone (photo ou monogramme) prend
 * la hauteur qui reste, jamais celle des boutons.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <signal.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>
#include <pango/pangocairo.h>
#include "telephone.h"
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-function"
#include "zrnvibe.h"	/* en-tête du cœur, fonctions statiques : on n'en prend que trois */
#pragma GCC diagnostic pop

#define MARGE ZMC_MARGIN
#define FINI_MS		1000	/* « appel terminé » reste ce temps */
#define GRACE_COMPOSE_MS 3000	/* composé, pas encore dans l'état : pas un appel fini */
#define GRACE_REPONSE_MS 6000	/* après ce temps, une réponse restée sans effet resonne */
#define ROUGE		0xE51400
#define VERT		0x339933

/* ---- son ---------------------------------------------------------------------- */

static pid_t boucle_pid, vibe_pid;
static char boucle_son[80], vibe_joue[120];

void appel_son_arreter(void)
{
	vibe_stop(&vibe_pid);
	vibe_joue[0] = 0;
	if (boucle_pid > 0) {
		kill(-boucle_pid, SIGTERM);
		waitpid(boucle_pid, NULL, 0);
	}
	boucle_pid = 0;
	boucle_son[0] = 0;
}

static int volume_sonnerie(void)
{
	char p[512], l[160];
	int v = 70, x;
	snprintf(p, sizeof(p), "%s/.config/ztmetro/config", getenv("HOME") ? getenv("HOME") : "");
	FILE *f = fopen(p, "r");
	while (f && fgets(l, sizeof(l), f))
		if (sscanf(l, "ring_volume = %d", &x) == 1)
			v = x < 0 ? 0 : x > 100 ? 100 : x;
	if (f)
		fclose(f);
	return v;
}

static void jouer(const char *fichier, bool boucle)
{
	char chemin[512], vol[24];
	if (tel.rendu || (boucle && !strcmp(boucle_son, fichier)))
		return;
	if (boucle)
		appel_son_arreter();
	zt_ringtone_file(fichier, chemin, sizeof(chemin));
	if (!chemin[0])
		return;
	snprintf(vol, sizeof(vol), "%.2f", volume_sonnerie() / 100.0);
	pid_t p = fork();
	if (p == 0) {
		prctl(PR_SET_PDEATHSIG, SIGTERM);
		if (getppid() == 1)
			_exit(0);
		if (boucle)
			setpgid(0, 0);
		do {
			pid_t e = fork();
			if (e == 0) {
				prctl(PR_SET_PDEATHSIG, SIGTERM);
				execlp("pw-play", "pw-play", "--volume", vol, chemin, (char *)NULL);
				_exit(127);
			}
			int st = 0;
			if (e < 0 || waitpid(e, &st, 0) < 0 || st != 0)
				break;
		} while (boucle);
		_exit(0);
	}
	if (boucle && p > 0) {
		setpgid(p, p);
		boucle_pid = p;
		snprintf(boucle_son, sizeof(boucle_son), "%s", fichier);
	}
}

static void sonnerie_choisie(char *out, size_t n)
{
	char p[512], l[80], trouve[512];
	snprintf(out, n, "%s", ZT_RING_DEFAULT);
	snprintf(p, sizeof(p), "%s/.config/ztmetro/ringtone", getenv("HOME") ? getenv("HOME") : "");
	FILE *f = fopen(p, "r");
	if (f && fgets(l, sizeof(l), f)) {
		l[strcspn(l, "\r\n")] = 0;
		if (l[0] && strspn(l, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.") == strlen(l))
			snprintf(out, n, "%s", l);
	}
	if (f)
		fclose(f);
	zt_ringtone_file(out, trouve, sizeof(trouve));
	if (!trouve[0])
		snprintf(out, n, "%s", ZT_RING_DEFAULT);	/* une sonnerie disparue : celle par défaut */
}

/* Sonne et vibre pendant un appel entrant, se tait sinon (la tonalité de
 * retour d'appel vient du réseau, par le chemin de l'appel). */
static void son_suivre(void)
{
	if (strcmp(tel.a.etat, "incoming") || tel.rendu) {
		appel_son_arreter();
		return;
	}
	char fichier[80], motif[40], cle[120];
	int sonne, silencieux;
	sonnerie_choisie(fichier, sizeof(fichier));
	jouer(fichier, true);
	vibe_config_load(&sonne, &silencieux, motif, sizeof(motif));
	bool vibrer = strcmp(motif, "off") && (volume_sonnerie() ? sonne : silencieux);
	if (!vibrer) {
		vibe_stop(&vibe_pid);
		vibe_joue[0] = 0;
		return;
	}
	snprintf(cle, sizeof(cle), "%s %s", motif, fichier);
	if (strcmp(cle, vibe_joue) || vibe_pid <= 0) {
		vibe_stop(&vibe_pid);
		vibe_pid = vibe_start(motif, fichier, false);
		snprintf(vibe_joue, sizeof(vibe_joue), "%s", cle);
	}
}

/* ---- l'automate --------------------------------------------------------------- */

bool appel_en_cours(void)
{
	return tel.a.etat[0] && strcmp(tel.a.etat, "idle");
}

static bool page_bouge(void)
{
	return zmc.anim_active || zmc.slide_active || zmc.swiping || zmc.spring;
}

static int page_voulue = -1;

static void aller(int page)
{
	page_voulue = page;
}

static void poser(void)
{
	if (tel.rendu || page_bouge())
		return;
	if (page_voulue >= 0 && zmc.page != page_voulue) {
		int p = page_voulue;
		page_voulue = -1;
		zmc_go(p, p == P_APPEL ? 1 : -1);
		return;
	}
	page_voulue = -1;
	zmc_redraw();
}

static void tick(void);

/* Une urgence composée ici attend le modem (zmodemd le redémarre, puis
 * l'appel part au plus 70 s après) : le modem n'est pas en ligne et l'état
 * ne montre pas d'appel. */
#define URGENCE_ATTENTE_MS 72000	/* zmodemd : 60 s sans modem, plus 10 après « en ligne » */
static bool urgence_attend_modem(void)
{
	const struct appel *a = &tel.a;
	return a->urgence && a->compose_ici && !a->en_cours && tel.m.present &&
		strcmp(tel.m.modem, "en ligne") && (!tel.m.appel[0] || !strcmp(tel.m.appel, "idle")) &&
		zmc_now_ms() - a->compose_ms < URGENCE_ATTENTE_MS;
}

/* La seule minuterie : armée seulement quand quelque chose doit arriver. */
static void minuterie(void)
{
	struct appel *a = &tel.a;
	uint32_t ms = zmc_now_ms();
	int voulu = 0;
	if (a->fini || (a->compose_ici && !a->vu_modem && ms - a->compose_ms < GRACE_COMPOSE_MS + 300) ||
			(a->repondu_ici && !a->en_cours && ms - a->repondu_ms < GRACE_REPONSE_MS + 300))
		voulu = 250;
	else if (urgence_attend_modem())
		voulu = 1000;	/* pour finir l'attente à 72 s si rien ne vient */
	else if (!strcmp(a->etat, "active") && zmc.page == P_APPEL)
		voulu = 1000;	/* le chronomètre */
	static int arme = -1;
	if (voulu != arme) {
		arme = voulu;
		zmc_every(voulu, voulu ? tick : NULL);
	}
}

static void fiche_trouver(void)
{
	struct appel *a = &tel.a;
	memset(&a->fiche, 0, sizeof(a->fiche));
	if (a->numero[0])
		zct_contact_du_numero(tel.t, a->numero, &a->fiche);
	char graine[24];
	snprintf(graine, sizeof(graine), "id:%lld", (long long)a->fiche.id);
	/* une personne connue garde sa couleur ; un inconnu, une couleur tirée pour cet appel */
	zc_couleur_tirer(&a->couleur, a->fiche.id ? zc_graine_texte(graine) : zc_graine_hasard());
}

static void commence(void)
{
	struct appel *a = &tel.a;
	a->decroche = 0;
	a->en_cours = a->repondu_ici = false;
	a->urgence = zct_urgence_carte(a->numero, &tel.m);
	if (zmc.page != P_APPEL)
		a->depuis = zmc.page == P_NUMERO ? tel.numero_depuis : zmc.page == P_REPONSES ? P_CLAVIER : zmc.page;
	fiche_trouver();
	aller(P_APPEL);
}

/* Comment l'appel a fini : le mot de call_result (zmodemd, shell 15 ;
 * docs/materiel/contrat-reseau.md) donne la phrase, le son et le temps où
 * l'écran reste. Un mot inconnu se lit comme « ended ». */
static const struct fin {
	const char *mot, *cle, *son;
	uint32_t ms;
} fins[] = {
	{ "busy", "busy", "Busy.wav", 2500 },
	{ "rejected", "call declined", "Busy.wav", 2500 },
	{ "noanswer", "no answer", NULL, 2500 },
	{ "unassigned", "number not in service", "Disconnct.wav", 2500 },
	{ "drop", "call dropped", "Calldrop.wav", 2500 },
};

static const struct fin *fin_de(const char *mot)
{
	for (size_t i = 0; i < sizeof(fins) / sizeof(fins[0]); i++)
		if (mot && !strcmp(mot, fins[i].mot))
			return &fins[i];
	return NULL;	/* ended, vide, ou inconnu : une fin ordinaire */
}

const char *appel_fin_phrase(const char *mot)
{
	const struct fin *f = fin_de(mot);
	return f ? f->cle : "call ended";
}

static const char *fin_son(const char *mot)
{
	const struct fin *f = fin_de(mot);
	return f ? f->son : NULL;
}

static uint32_t fin_ms(const char *mot)
{
	const struct fin *f = fin_de(mot);
	return f ? f->ms : FINI_MS;
}

static void termine(const char *resultat)
{
	struct appel *a = &tel.a;
	appel_son_arreter();
	snprintf(a->resultat, sizeof(a->resultat), "%s", resultat ? resultat : "");
	/* Les sons de fin (sons de ztMETRO, corrigés par 0130 et 0132) : occupé et
	 * refusé, la tonalité d'occupation (un appel refusé la donne aussi sur le
	 * réseau) ; numéro non attribué, les trois tons montants « numéro non en
	 * service » (Disconnct.wav, mesuré par 0132) ; appel coupé, Calldrop.wav ;
	 * fin ordinaire et pas de réponse : rien (0132 : pas de son à chaque fin). */
	const char *son = fin_son(a->resultat);
	if (son)
		jouer(son, false);
	if (a->muet)
		zct_modem_dire(NULL, "mute off");	/* le prochain appel ne commence pas muet */
	a->fini = true;
	a->fini_ms = zmc_now_ms();
	a->muet = a->haut_parleur = a->pave = a->sms_verrouille = false;
	a->compose_ici = a->en_cours = a->repondu_ici = a->vu_modem = a->modem_repos = false;
	a->decroche = 0;
	snprintf(a->etat, sizeof(a->etat), "idle");
	zct_ranger(tel.t, NULL);	/* la ligne de l'appel est déposée : au journal */
	telephone_recharger();
}

/* Ce que l'état du modem veut dire pour l'appel de cette page. */
static const char *vu(const char *etat)
{
	struct appel *a = &tel.a;
	if (!strcmp(etat, "incoming")) {
		if (a->compose_ici || a->en_cours)
			return "active";
		if (a->repondu_ici && zmc_now_ms() - a->repondu_ms < GRACE_REPONSE_MS)
			return "active";
		a->repondu_ici = false;
	}
	return etat;
}

static void tick(void)
{
	appel_suivre();
}

void appel_suivre(void)
{
	struct appel *a = &tel.a;
	char maintenant[12];
	while (waitpid(-1, NULL, WNOHANG) > 0) {
	}
	zct_modem_lire(&tel.m, NULL);
	snprintf(maintenant, sizeof(maintenant), "%s", tel.m.appel[0] ? tel.m.appel : "idle");
	bool modem_occupe = strcmp(maintenant, "idle") != 0;

	if (a->fini) {
		if (!modem_occupe)
			a->modem_repos = true;
		if (a->modem_repos && modem_occupe) {
			a->fini = false;	/* un nouvel appel, pendant « appel terminé » */
			a->numero[0] = 0;
		} else if (zmc_now_ms() - a->fini_ms < fin_ms(a->resultat)) {
			minuterie();
			poser();
			return;
		} else if (a->modem_repos) {
			a->fini = false;
			a->numero[0] = 0;
			/* --urgence (par-dessus le verrouillage, 0413) : l'appel fini, le
			 * clavier d'urgence se ferme et le verrouillage revient */
			if (tel.ecran_appel_seul || tel.urgence_seule) {
				zmc_every(0, NULL);
				tel.quitte = true;
				zmc_quit();
				return;
			}
			aller(a->depuis);
			minuterie();
			poser();
			return;
		} else {
			a->fini = false;	/* raccroché ici, le modem l'a encore : l'appel n'est pas fini */
		}
	}
	if (modem_occupe)
		a->vu_modem = true;
	if (a->compose_ici && !a->vu_modem && zmc_now_ms() - a->compose_ms < GRACE_COMPOSE_MS) {
		minuterie();
		poser();
		return;
	}
	if (urgence_attend_modem()) {
		/* zmodemd redémarre le modem pour cette urgence et publie call=idle le
		 * temps du démarrage (défaut signalé au shell 15) : l'appel n'est pas
		 * fini, l'écran reste « appel d'urgence… » */
		minuterie();
		poser();
		return;
	}
	bool avant = appel_en_cours();
	snprintf(a->etat, sizeof(a->etat), "%s", vu(maintenant));
	if (tel.m.appel_numero[0] && strcmp(a->numero, tel.m.appel_numero)) {
		snprintf(a->numero, sizeof(a->numero), "%s", tel.m.appel_numero);
		fiche_trouver();
	}
	if (!avant && appel_en_cours()) {
		commence();
	} else if (avant && !appel_en_cours()) {
		termine(tel.m.appel_resultat);
		minuterie();
		poser();
		return;
	}
	if (!strcmp(maintenant, "active"))
		a->en_cours = true;
	if (!strcmp(a->etat, "active") && !a->decroche)
		a->decroche = time(NULL);
	if (!strcmp(a->etat, "incoming"))
		a->decroche = 0;
	if (appel_en_cours() && page_voulue < 0 && zmc.page != P_APPEL && !page_bouge())
		aller(P_APPEL);
	son_suivre();
	minuterie();
	poser();
}

void appel_debut_etat(void)
{
	struct appel *a = &tel.a;
	zct_modem_lire(&tel.m, NULL);
	snprintf(a->etat, sizeof(a->etat), "%s", tel.m.appel[0] ? tel.m.appel : "idle");
	snprintf(a->numero, sizeof(a->numero), "%s", tel.m.appel_numero);
	if (!strcmp(a->etat, "active"))
		a->en_cours = true;
	if (appel_en_cours()) {
		a->depuis = P_CLAVIER;
		a->urgence = zct_urgence_carte(a->numero, &tel.m);
		fiche_trouver();
	}
	son_suivre();
}

void appel_compose(const char *numero)
{
	struct appel *a = &tel.a;
	appel_son_arreter();	/* une urgence par-dessus un appel qui sonnait */
	a->fini = false;	/* une urgence pendant « appel terminé » */
	a->muet = a->haut_parleur = a->pave = false;
	snprintf(a->numero, sizeof(a->numero), "%s", numero);
	snprintf(a->etat, sizeof(a->etat), "dialing");
	a->compose_ici = true;
	a->vu_modem = false;
	a->compose_ms = zmc_now_ms();
	zmc_haptic("click");
	commence();
	minuterie();
	poser();
}

/* ---- répondre par SMS --------------------------------------------------------- */

static bool verrouille(void)
{
	char p[300];
	const char *run = getenv("XDG_RUNTIME_DIR");
	if (run)
		snprintf(p, sizeof(p), "%s/ztmetro-call-locked", run);
	else
		snprintf(p, sizeof(p), "/run/user/%u/ztmetro-call-locked", (unsigned)getuid());
	return access(p, F_OK) == 0;
}

static void envoyer_reponse(int i)
{
	struct appel *a = &tel.a;
	char jeton[24];
	if (i < 0 || i >= tel.n_reponses || !zct_composable(a->numero))
		return;
	const char *texte = ZT_(tel.reponses[i]);
	bool avec_jeton = tel.m.sms_jeton;
	int64_t id = 0;
	if (zct_message_preparer(tel.t, a->numero, texte, avec_jeton ? jeton : NULL, &id) != ZCT_OK) {
		snprintf(tel.envoi_note, sizeof(tel.envoi_note), "%s", ZT_("Not sent."));
		return;
	}
	if (!zct_modem_sms(NULL, a->numero, texte, avec_jeton ? jeton : NULL)) {
		if (avec_jeton)
			zct_message_verdict(tel.t, jeton, false);
		snprintf(tel.envoi_note, sizeof(tel.envoi_note), "%s", ZT_("Modem unavailable. Not sent."));
		return;
	}
	zct_modem_dire(NULL, "hangup");
	snprintf(tel.envoi_note, sizeof(tel.envoi_note), "%s", ZT_("Sent."));
	termine("ended");
	aller(P_APPEL);
}

/* ---- actions de l'appel ------------------------------------------------------ */

void appel_activer(int action, int arg)
{
	struct appel *a = &tel.a;
	if (a->fini && action != ACT_REPONSE)
		return;
	switch (action) {
	case ACT_REPONDRE:
		appel_son_arreter();
		a->repondu_ici = true;
		a->repondu_ms = zmc_now_ms();
		snprintf(a->etat, sizeof(a->etat), "active");	/* à l'écran tout de suite ; la sonnerie ne reprend pas */
		if (!a->decroche)
			a->decroche = time(NULL);
		zct_modem_dire(NULL, "answer");
		zmc_haptic("click");
		break;
	case ACT_IGNORER:
	case ACT_RACCROCHER:
		zct_modem_dire(NULL, "hangup");
		zmc_haptic("click");
		termine("ended");	/* tout de suite : le modem suit */
		break;
	case ACT_PAR_SMS:
		if (!a->numero[0] || !zct_composable(a->numero))
			break;	/* numéro masqué : la ligne le dit, rien à faire */
		tel.envoi_note[0] = 0;
		zmc_go(P_REPONSES, 1);
		break;
	case ACT_REPONSE:
		if (arg == 100) {
			/* « écrire… » : Messages, seulement déverrouillé */
			if (verrouille()) {
				a->sms_verrouille = true;
				snprintf(tel.envoi_note, sizeof(tel.envoi_note), "%s", ZT_("Unlock to write a text reply"));
				break;
			}
			zct_modem_dire(NULL, "hangup");
			appel_son_arreter();
			const char *argv[] = { "ztmessages", a->numero, NULL };
			if (!tel.rendu)
				zc_lancer(argv);
			termine("ended");
			break;
		}
		envoyer_reponse(arg);
		break;
	case ACT_HAUT_PARLEUR:
		a->haut_parleur = !a->haut_parleur;
		zct_modem_dire(NULL, a->haut_parleur ? "speaker on" : "speaker off");
		break;
	case ACT_MUET:
		a->muet = !a->muet;
		zct_modem_dire(NULL, a->muet ? "mute on" : "mute off");
		break;
	case ACT_PAVE_APPEL:
		a->pave = !a->pave;
		break;
	}
	minuterie();
}

/* ---- dessin -------------------------------------------------------------------- */

static void rgb(cairo_t *cr, uint32_t c)
{
	cairo_set_source_rgb(cr, ((c >> 16) & 255) / 255.0, ((c >> 8) & 255) / 255.0, (c & 255) / 255.0);
}

#define NOM_CORPS 40.0
#define NOM_LIGNE 48.0

/* Le nom, trois lignes au plus, points de suspension au-delà. Rend le nombre de lignes. */
static int nom_mesurer(cairo_t *cr, const char *nom, double l, PangoLayout **sortie)
{
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *fd = pango_font_description_from_string(FONT_LIGHT);
	pango_font_description_set_absolute_size(fd, NOM_CORPS * PANGO_SCALE);
	pango_layout_set_font_description(pl, fd);
	pango_font_description_free(fd);
	pango_layout_set_width(pl, (int)(l * PANGO_SCALE));
	pango_layout_set_wrap(pl, PANGO_WRAP_WORD_CHAR);
	pango_layout_set_height(pl, -3);
	pango_layout_set_ellipsize(pl, PANGO_ELLIPSIZE_END);
	pango_layout_set_text(pl, nom, -1);
	int n = pango_layout_get_line_count(pl);
	if (sortie)
		*sortie = pl;
	else
		g_object_unref(pl);
	return n < 1 ? 1 : n > 3 ? 3 : n;
}

/* Ce que B4 empile au-dessus de la zone. */
#define HAUT_ETAT	30.0
#define SOUS_NOM	8.0
#define LIGNE_NUMERO	30.0
#define BOUTON_H	58.0
#define SMS_H		48.0
#define ZONE_MIN	96.0

double appel_zone_h(double h, int lignes, double bas_securite)
{
	double haut = 22 + HAUT_ETAT + lignes * NOM_LIGNE + SOUS_NOM + LIGNE_NUMERO + 12;
	double bas = h - bas_securite - 16 - SMS_H - 8 - BOUTON_H - 14;
	double z = bas - haut;
	return z >= ZONE_MIN ? z : 0;
}

static const char *type_affiche(const char *type)
{
	return !strcmp(type, "domicile") ? "home" : !strcmp(type, "travail") ? "work" :
		!strcmp(type, "autre") ? "other" : "mobile";
}

static void zone(cairo_t *cr, double x, double y, double l, double h)
{
	struct appel *a = &tel.a;
	cairo_surface_t *photo = a->fiche.photo[0] ?
		photo_contact(tel.t, a->fiche.photo, (int)(l * (zmc.scale > 0 ? zmc.scale : 1))) : NULL;
	if (photo) {
		cairo_save(cr);
		cairo_rectangle(cr, x, y, l, h);
		cairo_clip(cr);
		double cote = l > h ? l : h;
		zmc_picture(cr, photo, x + (l - cote) / 2, y + (h - cote) / 2, cote);
		cairo_restore(cr);
		return;
	}
	char lettres[16] = "";
	if (a->fiche.id && !zc_initiales(lettres, sizeof(lettres), a->fiche.prenom, a->fiche.nom))
		zc_initiales(lettres, sizeof(lettres), a->fiche.affichage, "");
	if (lettres[0])
		zc_monogramme(cr, lettres, &a->couleur, x, y, l, h);
	else
		zc_couleur_peindre(cr, &a->couleur, x, y, l, h);
}

/* La colonne du texte et des boutons. Au téléphone : toute la largeur. En deux
 * volets (tablette, zc_colonnes) : celle de droite ; la zone de la personne
 * prend la colonne de gauche sur toute la hauteur (étude 3.3, « Tablette »). */
static double col_x = MARGE, col_l = 328, zone_l;
static bool deux_volets;

static void colonnes(void)
{
	struct zc_colonnes k;
	zc_colonnes(&k);
	deux_volets = k.deux;
	col_x = deux_volets ? k.x2 : MARGE;
	col_l = deux_volets ? k.l2 - MARGE : zmc.width - 2 * MARGE;
	zone_l = deux_volets ? k.x2 - 12 : zmc.width;
}

/* Le haut de l'écran : l'état, le nom, « type · numéro ». Rend où il s'arrête. */
static double entete(cairo_t *cr, const char *etat_cle, int *lignes)
{
	struct appel *a = &tel.a;
	double l = col_l, y = 22;
	char t[160];
	snprintf(t, sizeof(t), "%s", ZT_(etat_cle));
	if (tel.m.operateur[0] && !a->urgence)
		snprintf(t + strlen(t), sizeof(t) - strlen(t), " · %s", tel.m.operateur);
	if (a->urgence)
		rgb(cr, ROUGE);
	else
		zmc_accent(cr);
	zmc_text_line_raw(cr, t, FONT_REGULAR, 15, col_x, y, l);
	y += HAUT_ETAT;
	const char *nom = a->fiche.id ? a->fiche.affichage : a->numero[0] ? a->numero : ZT_("Unknown number");
	PangoLayout *pl;
	int n = nom_mesurer(cr, nom, l, &pl);
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_move_to(cr, col_x, y);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
	y += n * NOM_LIGNE + SOUS_NOM;
	if (lignes)
		*lignes = n;
	cairo_set_source_rgb(cr, 0.65, 0.65, 0.65);
	if (a->sms_verrouille)
		snprintf(t, sizeof(t), "%s", ZT_("Unlock to write a text reply"));
	else if (a->fiche.id)
		snprintf(t, sizeof(t), "%s · %s", ZT_(type_affiche(a->fiche.type)), a->numero);
	else if (a->urgence)
		snprintf(t, sizeof(t), "%s", ZT_("emergency number"));
	else
		snprintf(t, sizeof(t), "%s", a->numero[0] ? ZT_("not in People") : ZT_("hidden number"));
	zmc_text_line_raw(cr, t, FONT_REGULAR, 17, col_x, y, l);
	return y + LIGNE_NUMERO;
}

static void barre(cairo_t *cr, double x, double y, double l, double h, uint32_t fond, const char *cle,
		double corps, int action)
{
	rgb(cr, fond);
	cairo_rectangle(cr, x, y, l, h);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_centred(cr, cle, FONT_SEMILIGHT, corps, x + l / 2, y + (h - corps * 1.3) / 2);
	zmc_add_hit(x, y, l, h, action, 0);
}

static double dessiner_entrant(cairo_t *cr)
{
	struct appel *a = &tel.a;
	double l = col_l, H = zmc.height;
	int lignes = 1;
	double y = entete(cr, a->urgence ? "emergency call" : "incoming call", &lignes);
	double bas = H - zmc.safe_bottom - 16;
	double sms_y = bas - SMS_H, boutons_y = sms_y - 8 - BOUTON_H;
	double z = appel_zone_h(H, lignes, zmc.safe_bottom);
	if (deux_volets)
		zone(cr, 0, 0, zone_l, H);
	else if (z > 0)
		zone(cr, 0, y + 12, zmc.width, boutons_y - 14 - (y + 12));
	double moitie = (l - 8) / 2;
	barre(cr, col_x, boutons_y, moitie, BOUTON_H, VERT, "answer", 22, ACT_REPONDRE);
	barre(cr, col_x + moitie + 8, boutons_y, moitie, BOUTON_H, 0x404040, "ignore", 22, ACT_IGNORER);
	/* toujours visible ; un numéro masqué ne peut pas recevoir de SMS, la ligne le dit */
	bool possible = a->numero[0] && zct_composable(a->numero);
	barre(cr, col_x, sms_y, l, SMS_H, 0x262626, possible ? "reply by text…" : "hidden number: no text reply", 18,
		ACT_PAR_SMS);
	return H;
}

static void tuile(cairo_t *cr, double x, double y, double c, const char *picto, const char *cle, bool actif, int action)
{
	if (actif)
		zmc_accent(cr);
	else
		cairo_set_source_rgb(cr, 0.16, 0.16, 0.16);
	cairo_rectangle(cr, x, y, c, c);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_set_line_width(cr, 2.4);
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
	double cx = x + c / 2, cy = y + c * 0.40, s = c * 0.16;
	if (!strcmp(picto, "hp")) {
		cairo_move_to(cr, cx - s, cy - s * 0.45);
		cairo_line_to(cr, cx - s * 0.4, cy - s * 0.45);
		cairo_line_to(cr, cx + s * 0.3, cy - s);
		cairo_line_to(cr, cx + s * 0.3, cy + s);
		cairo_line_to(cr, cx - s * 0.4, cy + s * 0.45);
		cairo_line_to(cr, cx - s, cy + s * 0.45);
		cairo_close_path(cr);
		cairo_stroke(cr);
		cairo_arc(cr, cx + s * 0.4, cy, s * 0.9, -0.7, 0.7);
		cairo_stroke(cr);
	} else if (!strcmp(picto, "muet")) {
		cairo_rectangle(cr, cx - s * 0.35, cy - s, s * 0.7, s * 1.3);
		cairo_stroke(cr);
		cairo_arc(cr, cx, cy + s * 0.1, s * 0.75, 0, M_PI);
		cairo_stroke(cr);
		cairo_move_to(cr, cx, cy + s * 0.85);
		cairo_line_to(cr, cx, cy + s * 1.2);
		cairo_stroke(cr);
		cairo_move_to(cr, cx - s, cy - s);
		cairo_line_to(cr, cx + s, cy + s);
		cairo_stroke(cr);
	} else {
		for (int i = 0; i < 9; i++) {
			cairo_arc(cr, cx + (i % 3 - 1) * s * 0.8, cy + (i / 3 - 1) * s * 0.8, s * 0.16, 0, 2 * M_PI);
			cairo_fill(cr);
		}
	}
	zmc_text_centred(cr, cle, FONT_REGULAR, 13, cx, y + c * 0.66);
	zmc_add_hit(x, y, c, c, action, 0);
}

static double dessiner_en_cours(cairo_t *cr)
{
	struct appel *a = &tel.a;
	double l = col_l, H = zmc.height;
	const char *cle = a->fini ? appel_fin_phrase(a->resultat) : !strcmp(a->etat, "active") ? (a->urgence ? "emergency call" : "on a call") :
		a->urgence ? "emergency call…" : "calling…";
	double y = entete(cr, cle, NULL);
	if (!strcmp(a->etat, "active") && a->decroche && !a->fini) {
		long s = (long)(time(NULL) - a->decroche);
		char t[24];
		if (s >= 3600)
			snprintf(t, sizeof(t), "%ld:%02ld:%02ld", s / 3600, s / 60 % 60, s % 60);
		else
			snprintf(t, sizeof(t), "%ld:%02ld", s / 60, s % 60);
		zmc_accent(cr);
		zmc_text_raw(cr, t, FONT_LIGHT, 30, col_x, y, 0);
	}
	if (a->fini)
		return H;
	double bas = H - zmc.safe_bottom - 16, fin_y = bas - 58;
	double c = (l - 16) / 3;
	double tuiles_y = fin_y - 14 - c;
	if (a->pave) {
		const char *touches = "123456789*0#";
		double kh = 50, kw = (l - 8) / 3, haut = tuiles_y - 12 - 4 * kh - 12;
		if (haut < y + 40)
			haut = y + 40;
		for (int i = 0; i < 12; i++) {
			double x = col_x + i % 3 * (kw + 4), ky = haut + i / 3 * (kh + 4);
			char k[2] = { touches[i], 0 };
			cairo_set_source_rgb(cr, 0.16, 0.16, 0.16);
			cairo_rectangle(cr, x, ky, kw, kh);
			cairo_fill(cr);
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_centred(cr, k, FONT_LIGHT, 28, x + kw / 2, ky + 7);
			zmc_add_hit(x, ky, kw, kh, ACT_TOUCHE, touches[i]);
		}
	}
	if (deux_volets) {
		zone(cr, 0, 0, zone_l, H);
	} else if (!a->pave && tuiles_y - (y + 50) > 80) {
		/* la zone de la personne, au-dessus des tuiles, s'il y a la place */
		zone(cr, 0, y + 50, zmc.width, tuiles_y - 14 - (y + 50));
	}
	/* B2 : ce qui marche seulement (question 3 de l'étude) : haut-parleur, muet, clavier */
	tuile(cr, col_x, tuiles_y, c, "hp", "speaker", a->haut_parleur, ACT_HAUT_PARLEUR);
	tuile(cr, col_x + c + 8, tuiles_y, c, "muet", "mute", a->muet, ACT_MUET);
	tuile(cr, col_x + 2 * (c + 8), tuiles_y, c, "pave", a->pave ? "hide keypad" : "keypad", a->pave, ACT_PAVE_APPEL);
	if (deux_volets)
		barre(cr, col_x, fin_y, l, 58, ROUGE, "end call", 22, ACT_RACCROCHER);
	else
		barre(cr, 0, fin_y, zmc.width, 58, ROUGE, "end call", 22, ACT_RACCROCHER);
	return H;
}

double appel_dessiner(cairo_t *cr)
{
	colonnes();
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	if (!strcmp(tel.a.etat, "incoming") && !tel.a.fini)
		return dessiner_entrant(cr);
	return dessiner_en_cours(cr);
}

double reponses_dessiner(cairo_t *cr)
{
	double y = zmc_header(cr, "reply by text");
	char t[120];
	for (int i = 0; i < tel.n_reponses; i++)
		y = zmc_entry(cr, y, tel.reponses[i], "send, and decline the call", ACT_REPONSE, i);
	snprintf(t, sizeof(t), "%s", ZT_(verrouille() ? "unlock first" : "opens Messages, and declines the call"));
	y = zmc_entry(cr, y, "write…", t, ACT_REPONSE, 100);
	if (tel.envoi_note[0]) {
		zmc_accent(cr);
		y += zmc_text_raw(cr, tel.envoi_note, FONT_REGULAR, 14, MARGE, y + 6, zmc.width - 2 * MARGE) + 12;
	}
	return y + 24;
}
