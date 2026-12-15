// SPDX-License-Identifier: GPL-2.0
/*
 * zmem-b1lte : rend à Linux la zone réservée « sec-rdx-bootdev » du Galaxy S10
 * (beyond1lte, SM-G973F), 173 Mio à 0x880000000. ztOS 0.6, ligne 14
 * (docs/versions/06-veille.md, partie M). Écrit pour ztOS beyond1lte par
 * x13alx, avec Claude (Anthropic), 2026-12-12.
 *
 * Pourquoi c'est sûr : cette zone ne sert qu'au vidage mémoire de Samsung
 * (RDX). Le noyau de Samsung lui-même la libère au démarrage quand le vidage
 * n'est pas demandé (drivers/samsung/sec_dump_sink.c,
 * sec_map_rdx_bootdev_region -> sec_free_rdx_bootdev, memblock_free puis
 * free_reserved_page page par page), et son arbre la marque « no-ship » (pas
 * réservée du tout dans les noyaux livrés). pulpoff/linux-beyond0lte la rend
 * aussi (README, « RAM » : reserved_mem_skip=sec_rdx_bootdev). Ni l'un ni
 * l'autre n'est repris ici : ce module est le nôtre.
 *
 * Contrat avec l'arbre (exynos9820-beyond1lte-mem.dtsi) : le nœud
 * /reserved-memory/sec-rdx-bootdev@880000000 est réservé SANS « no-map »
 * (comme chez Samsung) : ses pages sont dans la carte linéaire et marquées
 * réservées, donc rendables.
 *
 * Coupure : rien n'est fait si le module n'est pas chargé. Il n'est chargé
 * que par zmem-b1lte.service, et seulement si /var/lib/ztos/memoire.on
 * existe. Chargé à la main, il est en simulation (dry=1, défaut) : il vérifie
 * et dit ce qu'il rendrait, sans rien rendre. Une fois rendues, les pages
 * appartiennent à Linux jusqu'au prochain démarrage : il n'y a pas de retour
 * à chaud, et le module ne se décharge pas.
 *
 * Épreuve (0.6, shell 12, 2026-12-14 ; mesure demandée par
 * docs/etudes/etude-06-socle-securite-charge-veille-memoire.md, 1.6, section
 * 4) : avant d'être rendue, toute la zone est écrite avec un motif propre à
 * chaque page, relue, puis remise à zéro. Une seule page qui ne rend pas ce
 * qu'on y a écrit : refus, rien n'est rendu. En simulation, l'épreuve n'est
 * faite que sur demande (eprouve=1) : dry=1 seul ne touche à rien.
 *
 * Aucun registre n'est lu ni écrit ; seule la mémoire vive change de main.
 */

#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/mm.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_reserved_mem.h>
#include <linux/sizes.h>

#define ZMEM_NOEUD	"/reserved-memory/sec-rdx-bootdev@880000000"
#define ZMEM_BASE	0x880000000ULL
#define ZMEM_TAILLE	0x0ad00000ULL	/* 173 Mio, releves/06-live.dts et SAM exynos9820-rmem.dtsi */

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "1 (défaut) : vérifie et dit ce qui serait rendu, sans rien rendre ; 0 : rend la zone");

static bool eprouve;
module_param(eprouve, bool, 0444);
MODULE_PARM_DESC(eprouve, "avec dry=1 : 1 écrit, relit puis efface toute la zone, sans rien rendre (défaut 0) ; avec dry=0, la zone est toujours éprouvée avant d'être rendue");

static unsigned long rendu_kio;
module_param(rendu_kio, ulong, 0444);
MODULE_PARM_DESC(rendu_kio, "Kio rendus à Linux par ce chargement (lecture seule)");

/* Chaque page de [base, base + taille) existe, est dans la carte linéaire et
 * est encore réservée. Une seule page qui manque : refus, rien n'est rendu. */
static int zmem_verifier_pages(phys_addr_t base, phys_addr_t taille)
{
	unsigned long pfn, debut = PHYS_PFN(base), fin = PHYS_PFN(base + taille);

	for (pfn = debut; pfn < fin; pfn++) {
		if (!pfn_valid(pfn)) {
			pr_err("zmem-b1lte : page %#lx sans structure page : refus\n", pfn);
			return -EINVAL;
		}
		if (!PageReserved(pfn_to_page(pfn))) {
			pr_err("zmem-b1lte : page %#lx n'est plus réservée (déjà rendue ?) : refus\n", pfn);
			return -EBUSY;
		}
		if (!pfn_is_map_memory(pfn)) {
			pr_err("zmem-b1lte : page %#lx hors de la carte linéaire (no-map) : refus\n", pfn);
			return -EINVAL;
		}
	}
	return 0;
}

/* Motif de la page : dépend de la page et du mot, pour voir aussi deux pages
 * qui mèneraient à la même mémoire. */
static u64 zmem_motif(unsigned long pfn, unsigned int mot)
{
	return ((u64)pfn * 0x9e3779b97f4a7c15ULL) ^ (0xa5a5a5a5a5a5a5a5ULL + mot);
}

/* Écrit toute la zone, la relit, puis l'efface. Les pages sont réservées et
 * dans la carte linéaire (zmem_verifier_pages l'a vérifié) : personne d'autre
 * ne s'en sert. */
static int zmem_eprouver(phys_addr_t base, phys_addr_t taille)
{
	unsigned long pfn, debut = PHYS_PFN(base), fin = PHYS_PFN(base + taille);
	unsigned int i;
	u64 *p;

	for (pfn = debut; pfn < fin; pfn++) {
		p = page_address(pfn_to_page(pfn));
		for (i = 0; i < PAGE_SIZE / sizeof(u64); i++)
			p[i] = zmem_motif(pfn, i);
		if (!(pfn & 0x3ff))
			cond_resched();
	}
	for (pfn = debut; pfn < fin; pfn++) {
		p = page_address(pfn_to_page(pfn));
		for (i = 0; i < PAGE_SIZE / sizeof(u64); i++) {
			if (p[i] != zmem_motif(pfn, i)) {
				pr_err("zmem-b1lte : page %#lx, mot %u : relu %#llx, écrit %#llx : refus\n",
				       pfn, i, (unsigned long long)p[i],
				       (unsigned long long)zmem_motif(pfn, i));
				return -EIO;
			}
		}
		if (!(pfn & 0x3ff))
			cond_resched();
	}
	for (pfn = debut; pfn < fin; pfn++) {
		clear_page(page_address(pfn_to_page(pfn)));
		if (!(pfn & 0x3ff))
			cond_resched();
	}
	return 0;
}

/* Rend les pages par blocs alignés aussi gros que possible : 173 Mio, soit
 * 44 288 pages, en quelques dizaines d'appels. */
static unsigned long zmem_rendre(phys_addr_t base, phys_addr_t taille)
{
	unsigned long pfn = PHYS_PFN(base), fin = PHYS_PFN(base + taille), n = 0;

	while (pfn < fin) {
		unsigned int ordre = MAX_PAGE_ORDER;

		while (ordre && (!IS_ALIGNED(pfn, 1UL << ordre) || pfn + (1UL << ordre) > fin))
			ordre--;
		free_reserved_pages(pfn_to_page(pfn), ordre);
		pfn += 1UL << ordre;
		n += 1UL << ordre;
		cond_resched();
	}
	return n;
}

static int __init zmem_init(void)
{
	struct device_node *np;
	struct reserved_mem *rm;
	int err;

	np = of_find_node_by_path(ZMEM_NOEUD);
	if (!np) {
		pr_err("zmem-b1lte : %s absent de l'arbre : rien à rendre\n", ZMEM_NOEUD);
		return -ENODEV;
	}
	if (of_property_read_bool(np, "no-map")) {
		pr_err("zmem-b1lte : %s porte no-map (ancien arbre) : rien à rendre\n", ZMEM_NOEUD);
		of_node_put(np);
		return -EINVAL;
	}
	rm = of_reserved_mem_lookup(np);
	of_node_put(np);
	if (!rm) {
		pr_err("zmem-b1lte : %s non réservé par le noyau : refus\n", ZMEM_NOEUD);
		return -ENODEV;
	}
	if (rm->base != ZMEM_BASE || rm->size != ZMEM_TAILLE) {
		pr_err("zmem-b1lte : zone %pa + %pa, attendu %#llx + %#llx : refus\n",
		       &rm->base, &rm->size, ZMEM_BASE, ZMEM_TAILLE);
		return -EINVAL;
	}
	err = zmem_verifier_pages(rm->base, rm->size);
	if (err)
		return err;

	if (!dry || eprouve) {
		err = zmem_eprouver(rm->base, rm->size);
		if (err)
			return err;
		pr_info("zmem-b1lte : zone éprouvée : %llu Kio écrits, relus, effacés\n",
			(unsigned long long)rm->size / SZ_1K);
	}
	if (dry) {
		pr_info("zmem-b1lte : simulation : rendrait %llu Kio (%pa + %pa) ; rien n'est rendu\n",
			(unsigned long long)rm->size / SZ_1K, &rm->base, &rm->size);
		return 0;
	}
	rendu_kio = zmem_rendre(rm->base, rm->size) * (PAGE_SIZE / SZ_1K);
	pr_info("zmem-b1lte : %lu Kio rendus à Linux (%pa + %pa, sec-rdx-bootdev)\n",
		rendu_kio, &rm->base, &rm->size);
	return 0;
}
module_init(zmem_init);
/* Pas de module_exit : des pages rendues ne se reprennent pas. */

MODULE_DESCRIPTION("ztOS beyond1lte : zone réservée sec-rdx-bootdev rendue à Linux");
MODULE_AUTHOR("x13alx, avec Claude (Anthropic)");
MODULE_LICENSE("GPL");
