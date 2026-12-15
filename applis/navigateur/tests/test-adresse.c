// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur/tests : ce qu'on tape devient une adresse ou une
 * recherche ; l'hôte de la barre ; le nettoyage des textes venus des pages ;
 * les schémas dangereux jamais ouverts. Calcul pur.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "nav.h"
#include "essai.h"

/* le nom de fichier d'un téléchargement, dans un dossier d'essai */
static void essai_chemins(void)
{
	char d[512], c[1024], f[1100];
	const char *h = getenv("HOME");
	snprintf(d, sizeof(d), "%s/telech-essai", h ? h : ".");
	mkdir(d, 0700);
	snprintf(f, sizeof(f), "%s/rapport.pdf", d);
	remove(f);
	verifie(nav_chemin_telechargement(d, "rapport.pdf", c, sizeof(c)) && !strcmp(c + strlen(d), "/rapport.pdf"), "téléchargement : le nom proposé");
	FILE *x = fopen(f, "w");
	if (x)
		fclose(x);
	verifie(nav_chemin_telechargement(d, "rapport.pdf", c, sizeof(c)) && !strcmp(c + strlen(d), "/rapport (1).pdf"),
		"un fichier du même nom existe : « rapport (1).pdf », rien d'écrasé");
	remove(f);
	verifie(nav_chemin_telechargement(d, "../../.bashrc", c, sizeof(c)) && !strcmp(c + strlen(d), "/bashrc"),
		"« ../../.bashrc » : ni remontée de dossier, ni fichier caché");
	verifie(nav_chemin_telechargement(d, "a/b\\c:d.txt", c, sizeof(c)) && !strcmp(c + strlen(d), "/b_c_d.txt"),
		"séparateurs de dossier et « : » neutralisés");
	verifie(nav_chemin_telechargement(d, "", c, sizeof(c)) && !strcmp(c + strlen(d), "/téléchargement"), "aucun nom proposé : « téléchargement »");
	verifie(nav_chemin_telechargement(d, "n\x01om\n.txt", c, sizeof(c)) && !strchr(c, '\n') && !strchr(c, '\x01'), "caractères de contrôle ôtés");
	verifie(!nav_chemin_telechargement(d, "rapport.pdf", c, 10), "chemin trop long pour la sortie : refus");
	rmdir(d);
}

static int donne(const char *saisie, const char *attendu)
{
	char a[NAV_ADRESSE_MAX];
	return nav_adresse_de_saisie(saisie, 0, a, sizeof(a)) && !strcmp(a, attendu);
}

static int hote(const char *adresse, const char *attendu)
{
	char h[256];
	nav_hote(adresse, h, sizeof(h));
	return !strcmp(h, attendu);
}

static int propre(const char *texte, size_t n, const char *attendu)
{
	char s[256];
	nav_nettoyer(s, n, texte);
	return !strcmp(s, attendu);
}

int main(void)
{
	char a[NAV_ADRESSE_MAX];

	verifie(donne("ztos.online", "https://ztos.online"), "un nom avec un point : https ajouté");
	verifie(donne("  ztos.online/a?b=c  ", "https://ztos.online/a?b=c"), "blancs autour retirés, chemin gardé");
	verifie(donne("http://192.168.1.1/", "http://192.168.1.1/"), "schéma http gardé tel quel");
	verifie(donne("localhost:8080/x", "https://localhost:8080/x"), "localhost et un port");
	verifie(donne("192.168.1.1", "https://192.168.1.1"), "une adresse IPv4");
	verifie(donne("about:blank", "about:blank"), "about:blank");
	verifie(donne("météo laval", "https://duckduckgo.com/?q=m%C3%A9t%C3%A9o+laval"), "des mots : recherche, UTF-8 encodé, espace en +");
	verifie(donne("wiki", "https://duckduckgo.com/?q=wiki"), "un mot sans point : recherche");
	verifie(donne("a&b=c#d", "https://duckduckgo.com/?q=a%26b%3Dc%23d"), "& = # encodés : ils ne sortent pas de la recherche");
	verifie(donne("mot:autre", "https://duckduckgo.com/?q=mot%3Aautre"), "« mot:autre » n'est pas un hôte avec port");
	verifie(donne("javascript:alert(1)", "https://duckduckgo.com/?q=javascript%3Aalert%281%29"), "javascript: jamais ouvert : cherché");
	verifie(donne("JavaScript://%0aalert(1)", "https://duckduckgo.com/?q=JavaScript%3A%2F%2F%250aalert%281%29"), "javascript:// en capitales : cherché");
	verifie(donne("data:text/html,<script>", "https://duckduckgo.com/?q=data%3Atext%2Fhtml%2C%3Cscript%3E"), "data: jamais ouvert : cherché");
	verifie(donne("vbscript:x", "https://duckduckgo.com/?q=vbscript%3Ax"), "vbscript: cherché");
	verifie(donne("blob:https://x.org/1", "https://duckduckgo.com/?q=blob%3Ahttps%3A%2F%2Fx.org%2F1"), "blob: cherché");
	verifie(!nav_adresse_de_saisie("   ", 0, a, sizeof(a)), "rien que des blancs : rien à ouvrir");
	verifie(!nav_adresse_de_saisie("", 0, a, sizeof(a)), "vide : rien à ouvrir");
	verifie(!nav_adresse_de_saisie("ztos.online", 0, a, 8), "sortie trop petite : refus, pas de débordement");
	{
		char long_[NAV_ADRESSE_MAX + 10];
		memset(long_, 'a', sizeof(long_) - 1);
		long_[sizeof(long_) - 1] = 0;
		verifie(!nav_adresse_de_saisie(long_, 0, a, sizeof(a)), "saisie plus longue que la limite : refus");
	}
	verifie(nav_adresse_de_saisie("chat", 3, a, sizeof(a)) && !strcmp(a, "https://www.ecosia.org/search?q=chat"), "le moteur choisi (Ecosia)");
	verifie(nav_adresse_de_saisie("chat", 99, a, sizeof(a)) && !strncmp(a, "https://duckduckgo.com/", 23), "moteur inconnu : DuckDuckGo");
	verifie(nav_moteur_par_nom("qwant") == 1 && nav_moteur_par_nom("inconnu") == -1, "moteur par son nom, sans casse");
	for (int i = 0; i < nav_n_moteurs; i++)
		if (strncmp(nav_moteurs[i].recherche, "https://", 8) || !strstr(nav_moteurs[i].recherche, "%s"))
			verifie(0, "un moteur sans https ou sans %s");
	verifie(1, "tous les moteurs en https, avec leur %s");

	verifie(hote("https://www.ztos.online/a?b", "ztos.online"), "hôte : www. retiré, chemin retiré");
	verifie(hote("https://nom:secret@banque.example/", "banque.example"), "hôte : jamais le nom ni le mot de passe");
	verifie(hote("HTTPS://ZTOS.Online", "ztos.online"), "hôte en minuscules");
	verifie(hote("about:blank", "about:blank"), "sans hôte : l'adresse entière");
	verifie(hote("https://www./", "www."), "« www. » seul n'est pas rogné à vide");
	verifie(nav_adresse_chiffree("HTTPS://x.org") && !nav_adresse_chiffree("http://x.org"), "https reconnu, http non");

	verifie(propre("Titre\nsur\tdeux\r\nlignes", 256, "Titre sur deux lignes"), "retours et tabulations : une espace");
	verifie(propre("a\xe2\x80\xa8" "b", 256, "a b"), "U+2028 (séparateur de ligne) : une espace");
	verifie(propre("a\xc2\x85" "b", 256, "a b"), "contrôle C1 (U+0085) : une espace");
	verifie(propre("bad\xff\xfe", 256, "bad??"), "UTF-8 invalide : « ? »");
	verifie(propre("\xc3\xa9t\xc3\xa9", 4, "\xc3\xa9t"), "coupé sans couper un caractère");
	verifie(propre("\xc0\xaf", 256, "??"), "suite trop longue (C0 AF) refusée");
	verifie(propre("  ", 256, ""), "blancs seuls : vide");

	{
		char num[48];
		verifie(nav_lien_externe("tel:+33 6 00-00.00.00", num, sizeof(num)) == NAV_LIEN_TEL && !strcmp(num, "+33600000000"),
			"tel: : numéro nettoyé (espaces, tirets, points)");
		verifie(nav_lien_externe("TEL://3615", num, sizeof(num)) == NAV_LIEN_TEL && !strcmp(num, "3615"), "TEL:// en capitales");
		verifie(nav_lien_externe("tel:*%2331%230600000000", num, sizeof(num)) == NAV_LIEN_TEL && !strcmp(num, "*#31#0600000000"),
			"tel: : * et # (encodé %23) gardés pour le clavier, jamais composés");
		verifie(nav_lien_externe("tel:0600000000;ext=12", num, sizeof(num)) == NAV_LIEN_TEL && !strcmp(num, "0600000000"),
			"tel: : les paramètres après « ; » laissés");
		verifie(nav_lien_externe("sms:+33600000000?body=Bonjour", num, sizeof(num)) == NAV_LIEN_SMS && !strcmp(num, "+33600000000"),
			"sms: : le texte proposé par la page n'est pas repris");
		verifie(nav_lien_externe("smsto:0600000000", num, sizeof(num)) == NAV_LIEN_SMS, "smsto:");
		verifie(nav_lien_externe("sms:0600*00", num, sizeof(num)) == NAV_LIEN_AUCUN, "sms: : une étoile n'est pas un numéro de message");
		verifie(nav_lien_externe("tel:06%0a--call", num, sizeof(num)) == NAV_LIEN_AUCUN, "tel: : un retour à la ligne encodé : refusé");
		verifie(nav_lien_externe("tel:--call 112", num, sizeof(num)) == NAV_LIEN_AUCUN, "tel: : une option glissée (lettres) : refusée");
		verifie(nav_lien_externe("tel:12", num, sizeof(num)) == NAV_LIEN_AUCUN, "tel: : moins de 3 chiffres : refusé");
		verifie(nav_lien_externe("tel:1234567890123456789012", num, sizeof(num)) == NAV_LIEN_AUCUN, "tel: : plus de 21 chiffres : refusé");
		verifie(nav_lien_externe("tel:+33+6", num, sizeof(num)) == NAV_LIEN_AUCUN, "tel: : un « + » ailleurs qu'en tête : refusé");
		verifie(nav_lien_externe("https://x.org/tel:123", num, sizeof(num)) == NAV_LIEN_AUCUN, "une adresse web n'est pas un lien externe");
		verifie(nav_lien_externe("tel:0600000000", num, 4) == NAV_LIEN_AUCUN, "sortie trop petite : refus, pas de débordement");
	}
	verifie(nav_texte_suivant(100) == 110 && nav_texte_suivant(200) == 80, "taille du texte : pas suivant, puis retour à 80");
	essai_chemins();
	return essai_fin("test-adresse");
}
