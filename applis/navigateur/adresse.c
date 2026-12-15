// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : de ce qu'on tape à l'adresse ouverte ; les
 * moteurs de recherche ; l'hôte montré dans la barre ; le nettoyage des
 * textes venus des pages. Calcul pur, sans cœur ni cairo.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <ctype.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

#include "nav.h"

/* Question 1 de l'étude : DuckDuckGo par défaut (la maquette), les autres au
 * choix. Toutes en https. */
const struct nav_moteur nav_moteurs[] = {
	{ "DuckDuckGo", "https://duckduckgo.com/?q=%s", "https://duckduckgo.com/ac/?q=%s&type=list" },
	{ "Qwant", "https://www.qwant.com/?q=%s", "https://api.qwant.com/v3/suggest?q=%s" },
	{ "Startpage", "https://www.startpage.com/do/search?q=%s", NULL },
	{ "Ecosia", "https://www.ecosia.org/search?q=%s", "https://ac.ecosia.org/autocomplete?q=%s&type=list" },
	{ "Google", "https://www.google.com/search?q=%s", "https://suggestqueries.google.com/complete/search?client=firefox&q=%s" },
	{ "Bing", "https://www.bing.com/search?q=%s", "https://api.bing.com/osjson.aspx?query=%s" },
};
const int nav_n_moteurs = sizeof(nav_moteurs) / sizeof(nav_moteurs[0]);

int nav_moteur_par_nom(const char *nom)
{
	for (int i = 0; nom && i < nav_n_moteurs; i++)
		if (!strcasecmp(nav_moteurs[i].nom, nom))
			return i;
	return -1;
}

bool nav_encoder(const char *mots, char *sortie, size_t n)
{
	static const char hex[] = "0123456789ABCDEF";
	size_t k = 0;
	for (const unsigned char *p = (const unsigned char *)mots; *p; p++) {
		if (isalnum(*p) || strchr("-_.~", *p)) {
			if (k + 1 >= n)
				return false;
			sortie[k++] = (char)*p;
		} else if (*p == ' ') {
			if (k + 1 >= n)
				return false;
			sortie[k++] = '+';
		} else {
			if (k + 3 >= n)
				return false;
			sortie[k++] = '%';
			sortie[k++] = hex[*p >> 4];
			sortie[k++] = hex[*p & 15];
		}
	}
	if (n == 0)
		return false;
	sortie[k] = 0;
	return true;
}

/* le texte sans les blancs du début et de la fin, dans `t` */
static bool rogner(const char *s, char *t, size_t n)
{
	while (*s && isspace((unsigned char)*s))
		s++;
	size_t l = strlen(s);
	while (l && isspace((unsigned char)s[l - 1]))
		l--;
	if (l == 0 || l >= n)
		return false;
	memcpy(t, s, l);
	t[l] = 0;
	return true;
}

/* le schéma (« https »), s'il y en a un avant « : » ; 0 sinon */
static size_t schema(const char *s)
{
	size_t i = 0;
	if (!isalpha((unsigned char)s[0]))
		return 0;
	while (isalnum((unsigned char)s[i]) || s[i] == '+' || s[i] == '-' || s[i] == '.')
		i++;
	if (s[i] != ':')
		return 0;
	/* « hôte:8080 » ou « hôte:8080/chemin » : un port, pas un schéma */
	size_t c = strspn(s + i + 1, "0123456789");
	if (c > 0 && (s[i + 1 + c] == 0 || strchr("/?#", s[i + 1 + c])))
		return 0;
	return i;
}

static bool schema_permis(const char *s, size_t l)
{
	static const char *const permis[] = { "http", "https", "file", "about" };
	for (size_t i = 0; i < sizeof(permis) / sizeof(permis[0]); i++)
		if (strlen(permis[i]) == l && !strncasecmp(s, permis[i], l))
			return true;
	return false;
}

/* « hôte[:port][/chemin…] » : un nom avec un point, localhost, une adresse
 * IPv4 ; pas d'espace */
static bool ressemble_a_un_hote(const char *s)
{
	if (strpbrk(s, " \t"))
		return false;
	size_t l = strcspn(s, "/?#");
	char hote[256];
	if (l == 0 || l >= sizeof(hote))
		return false;
	memcpy(hote, s, l);
	hote[l] = 0;
	char *deux_points = strrchr(hote, ':');
	if (deux_points) {
		if (!deux_points[1] || strspn(deux_points + 1, "0123456789") != strlen(deux_points + 1))
			return false;	/* « mot:autre » n'est pas un port */
		*deux_points = 0;
	}
	if (!strcasecmp(hote, "localhost"))
		return true;
	if (!strchr(hote, '.') || hote[0] == '.' || hote[strlen(hote) - 1] == '.')
		return false;
	for (const char *p = hote; *p; p++)
		if (!isalnum((unsigned char)*p) && *p != '-' && *p != '.' && !((unsigned char)*p & 0x80))
			return false;
	return true;
}

bool nav_est_adresse(const char *saisie)
{
	char t[NAV_ADRESSE_MAX];
	if (!rogner(saisie, t, sizeof(t)))
		return false;
	size_t l = schema(t);
	if (l)
		return schema_permis(t, l) && (strncmp(t + l, "://", 3) == 0 || !strncasecmp(t, "about:", 6));
	return ressemble_a_un_hote(t);
}

bool nav_adresse_de_saisie(const char *saisie, int moteur, char *sortie, size_t n)
{
	char t[NAV_ADRESSE_MAX], mots[NAV_ADRESSE_MAX * 3];
	if (!rogner(saisie, t, sizeof(t)))
		return false;
	if (nav_est_adresse(t)) {
		int r = schema(t) ? snprintf(sortie, n, "%s", t) : snprintf(sortie, n, "https://%s", t);
		return r > 0 && (size_t)r < n;
	}
	if (moteur < 0 || moteur >= nav_n_moteurs)
		moteur = 0;
	if (!nav_encoder(t, mots, sizeof(mots)))
		return false;
	const char *modele = nav_moteurs[moteur].recherche, *trou = strstr(modele, "%s");
	int r = snprintf(sortie, n, "%.*s%s%s", (int)(trou - modele), modele, mots, trou + 2);
	return r > 0 && (size_t)r < n;
}

void nav_hote(const char *adresse, char *sortie, size_t n)
{
	if (n == 0)
		return;
	const char *p = strstr(adresse, "://");
	if (!p || strncasecmp(adresse, "http", 4)) {
		nav_nettoyer(sortie, n, adresse);
		return;
	}
	p += 3;
	const char *arobase = strchr(p, '@'), *fin = p + strcspn(p, "/?#");
	if (arobase && arobase < fin)
		p = arobase + 1;	/* « nom:mot@hôte » : jamais le nom ni le mot de passe */
	if (!strncasecmp(p, "www.", 4) && p + 4 < fin)
		p += 4;
	size_t l = (size_t)(fin - p);
	char h[NAV_ADRESSE_MAX];
	if (l >= sizeof(h))
		l = sizeof(h) - 1;
	memcpy(h, p, l);
	h[l] = 0;
	for (char *c = h; *c; c++)
		*c = (char)tolower((unsigned char)*c);
	nav_nettoyer(sortie, n, h);
}

static int hexa(int c)
{
	return isdigit(c) ? c - '0' : isxdigit(c) ? (tolower(c) - 'a' + 10) : -1;
}

int nav_lien_externe(const char *adresse, char *numero, size_t n)
{
	int sorte;
	const char *p;
	if (!strncasecmp(adresse, "tel:", 4)) {
		sorte = NAV_LIEN_TEL;
		p = adresse + 4;
	} else if (!strncasecmp(adresse, "sms:", 4)) {
		sorte = NAV_LIEN_SMS;
		p = adresse + 4;
	} else if (!strncasecmp(adresse, "smsto:", 6)) {
		sorte = NAV_LIEN_SMS;
		p = adresse + 6;
	} else {
		return NAV_LIEN_AUCUN;
	}
	if (n < 2)
		return NAV_LIEN_AUCUN;
	while (*p == '/')
		p++;	/* « tel://… » */
	size_t o = 0, chiffres = 0;
	/* le numéro s'arrête aux paramètres (« ;ext= », « ?body= », « , ») */
	for (; *p && !strchr(";?,&", *p); p++) {
		int c = (unsigned char)*p;
		if (c == '%' && hexa((unsigned char)p[1]) >= 0 && hexa((unsigned char)p[2]) >= 0) {
			c = hexa((unsigned char)p[1]) * 16 + hexa((unsigned char)p[2]);
			p += 2;
		}
		bool garde = isdigit(c) || (c == '+' && o == 0) || (sorte == NAV_LIEN_TEL && (c == '*' || c == '#'));
		if (!garde) {
			if (strchr(" -.()", c))
				continue;	/* séparateurs d'écriture : ignorés */
			return NAV_LIEN_AUCUN;	/* une lettre, un caractère de contrôle : pas un numéro */
		}
		if (o + 1 >= n)
			return NAV_LIEN_AUCUN;
		numero[o++] = (char)c;
		chiffres += isdigit(c) != 0;
	}
	numero[o] = 0;
	if (chiffres < 3 || chiffres > 21) {
		numero[0] = 0;
		return NAV_LIEN_AUCUN;
	}
	return sorte;
}

bool nav_chemin_telechargement(const char *dossier, const char *propose, char *sortie, size_t n)
{
	char nom[256], base[256], ext[64] = "";
	const char *p = propose ? strrchr(propose, '/') : NULL;
	nav_nettoyer(nom, 201, p ? p + 1 : propose ? propose : "");
	for (char *c = nom; *c; c++)
		if (*c == '\\' || *c == ':' || *c == '/')
			*c = '_';
	char *debut = nom;
	while (*debut == '.' || *debut == ' ')
		debut++;	/* ni fichier caché, ni « .. » */
	snprintf(base, sizeof(base), "%s", *debut ? debut : "téléchargement");
	char *point = strrchr(base, '.');
	if (point && point != base && strlen(point) < sizeof(ext)) {
		snprintf(ext, sizeof(ext), "%s", point);
		*point = 0;
	}
	for (int k = 0; k < 1000; k++) {
		int r = k ? snprintf(sortie, n, "%s/%s (%d)%s", dossier, base, k, ext)
			  : snprintf(sortie, n, "%s/%s%s", dossier, base, ext);
		if (r <= 0 || (size_t)r >= n)
			return false;
		if (access(sortie, F_OK) != 0)
			return true;
	}
	return false;
}

bool nav_adresse_chiffree(const char *adresse)
{
	return !strncasecmp(adresse, "https://", 8);
}

/* longueur de la suite UTF-8 qui commence en p (0 : invalide) */
static int utf8_long(const unsigned char *p)
{
	int l;
	if (p[0] < 0x80)
		return 1;
	if ((p[0] & 0xe0) == 0xc0 && p[0] >= 0xc2)
		l = 2;
	else if ((p[0] & 0xf0) == 0xe0)
		l = 3;
	else if ((p[0] & 0xf8) == 0xf0 && p[0] <= 0xf4)
		l = 4;
	else
		return 0;
	for (int i = 1; i < l; i++)
		if ((p[i] & 0xc0) != 0x80)
			return 0;
	return l;
}

void nav_nettoyer(char *sortie, size_t n, const char *texte)
{
	size_t k = 0;
	if (n == 0)
		return;
	const unsigned char *p = (const unsigned char *)texte;
	while (*p) {
		int l = utf8_long(p);
		if (l == 0) {
			if (k + 1 >= n)
				break;
			sortie[k++] = '?';
			p++;
			continue;
		}
		if (l == 1 && (*p < 0x20 || *p == 0x7f)) {
			if (k + 1 >= n)
				break;
			if (k == 0 || sortie[k - 1] != ' ')
				sortie[k++] = ' ';
			p++;
			continue;
		}
		/* U+2028, U+2029 (séparateurs de ligne) et les contrôles C1 : une espace */
		if ((l == 3 && p[0] == 0xe2 && p[1] == 0x80 && (p[2] == 0xa8 || p[2] == 0xa9)) ||
		    (l == 2 && p[0] == 0xc2 && p[1] < 0xa0)) {
			if (k + 1 >= n)
				break;
			if (k == 0 || sortie[k - 1] != ' ')
				sortie[k++] = ' ';
			p += l;
			continue;
		}
		if (k + (size_t)l >= n)
			break;
		memcpy(sortie + k, p, (size_t)l);
		k += (size_t)l;
		p += l;
	}
	while (k && sortie[k - 1] == ' ')
		k--;
	sortie[k] = 0;
}

void nav_reglages_defaut(struct nav_reglages *r)
{
	*r = (struct nav_reglages){
		.moteur = 0, .suggestions_moteur = false, .demarrage = NAV_DEMARRAGE_SESSION,
		.barre = NAV_BARRE_AUTO, .pisteurs = true, .publicites = false, .javascript = true,
		.mobile = true, .texte = 100, .historique_jours = 365,
	};
}

int nav_texte_suivant(int pour_cent)
{
	static const int pas[] = { 80, 90, 100, 110, 125, 150, 175, 200 };
	for (size_t i = 0; i < sizeof(pas) / sizeof(pas[0]); i++)
		if (pas[i] > pour_cent)
			return pas[i];
	return pas[0];
}
