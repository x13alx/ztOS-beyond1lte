#!/bin/bash
# test-zmem-b1lte.sh : banc à vide du module zmem-b1lte
# (kernel/beyond1lte/memoire/zmem-b1lte.c), 0.6, ligne 1.6 (mémoire : zone
# sec-rdx-bootdev rendue à Linux). Sur le PC, sans téléphone, sans noyau :
# le module est compilé tel quel contre de faux en-têtes (cc natif), la
# mémoire de la zone est un tampon, les pages rendues sont notées.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
# Lancement (WSL, racine du dépôt) : bash scripts/test-zmem-b1lte.sh
# Durée : quelques secondes.
#
#   A source et arbre : dry=1 par défaut, pas de module_exit, aucun accès aux
#     registres, zone sans no-map dans mem.dtsi, mêmes base et taille ;
#     unité : témoin, modprobe dry=0
#   B simulation (dry=1) : rien rendu, mémoire non touchée ; avec eprouve=1 :
#     zone écrite, relue, effacée, rien rendu
#   C réel (dry=0) : zone éprouvée puis rendue en entier, une fois chaque
#     page, par blocs alignés d'ordre 10 au plus ; rendu_kio = 177 152
#   D refus, sans rien rendre : nœud absent, no-map, zone non réservée par
#     le noyau, autre base, autre taille, page sans structure, page déjà
#     rendue, page hors de la carte linéaire, mémoire qui ne rend pas ce
#     qu'on y écrit (une page, puis deux pages sur la même mémoire)
set -u
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
C=$SRC/kernel/beyond1lte/memoire/zmem-b1lte.c
D=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-mem.dtsi
U=$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/zmem-b1lte.service
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
OK() { echo "OK  $*"; ok=$((ok + 1)); }
KO() { echo "KO  $*"; ko=$((ko + 1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }

echo "--- A : source, arbre, unité"
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
vrai "A2 eprouve=0 par défaut" grep -qx 'static bool eprouve;' "$C"
vrai "A3 pas de module_exit (des pages rendues ne se reprennent pas)" bash -c '! grep -q "^module_exit" "$1"' _ "$C"
vrai "A4 aucun accès aux registres (ioremap, readl, writel, regmap, devmem)" bash -c '! grep -qE "ioremap|readl|writel|regmap|iomem" "$1"' _ "$C"
vrai "A5 free_reserved_pages appelé dans zmem_rendre seulement" bash -c '[ "$(grep -c "free_reserved_pages(" "$1")" = 1 ] && sed -n "/^static unsigned long zmem_rendre(/,/^}/p" "$1" | grep -q "free_reserved_pages("' _ "$C"
vrai "A6 l'épreuve précède le rendu dans zmem_init" bash -c 'b=$(sed -n "/^static int __init zmem_init(/,/^}/p" "$1"); [ "$(printf "%s\n" "$b" | grep -oE "zmem_verifier_pages|zmem_eprouver|zmem_rendre" | paste -sd" ")" = "zmem_verifier_pages zmem_eprouver zmem_rendre" ]' _ "$C"
vrai "A7 mem.dtsi : sec-rdx-bootdev@880000000, 0x8 0x80000000 0xad00000, sans no-map" bash -c 'b=$(sed -n "/^\t\tsec-rdx-bootdev@880000000 {$/,/^\t\t};$/p" "$1"); printf "%s\n" "$b" | grep -qx "			reg = <0x8 0x80000000 0xad00000>;" && ! printf "%s\n" "$b" | grep -q "no-map"' _ "$D"
vrai "A8 le module attend la même base et la même taille" bash -c 'grep -q "^#define ZMEM_BASE	0x880000000ULL$" "$1" && grep -q "^#define ZMEM_TAILLE	0x0ad00000ULL" "$1"' _ "$C"
vrai "A9 les autres zones de mem.dtsi gardent no-map (5 zones)" test "$(grep -c '^			no-map;$' "$D")" = 5
vrai "A10 unité : coupée sans /var/lib/ztos/memoire.on, modprobe dry=0, une seule commande" bash -c 'grep -qx "ConditionPathExists=/var/lib/ztos/memoire.on" "$1" && grep -qx "ExecStart=/usr/bin/modprobe zmem-b1lte dry=0" "$1" && [ "$(grep -c "^Exec" "$1")" = 1 ]' _ "$U"

echo "--- B, C, D : le module contre de faux en-têtes"
F=$T/inc; mkdir -p "$F/linux"
cat > "$F/faux.h" <<'EOF'
#ifndef FAUX_H
#define FAUX_H
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint64_t u64; typedef uint64_t phys_addr_t;
#define PAGE_SIZE 4096UL
#define PAGE_SHIFT 12
#define SZ_1K 1024
#define MAX_PAGE_ORDER 10
#define PHYS_PFN(x) ((unsigned long)((x) >> PAGE_SHIFT))
#define IS_ALIGNED(x, a) (((x) & ((a) - 1)) == 0)
#define __init
#define module_param(n, t, p)
#define MODULE_PARM_DESC(n, d)
#define MODULE_DESCRIPTION(d)
#define MODULE_AUTHOR(a)
#define MODULE_LICENSE(l)
#define module_init(f) int (*zmem_entree)(void) = f
extern char LOG[1 << 16];
#define pr_err(...) journal(__VA_ARGS__)
#define pr_info(...) journal(__VA_ARGS__)
void journal(const char *f, ...);
static inline void cond_resched(void) { }
struct page { unsigned long pfn; };
struct device_node { int no_map; };
struct reserved_mem { phys_addr_t base, size; };
struct device_node *of_find_node_by_path(const char *p);
bool of_property_read_bool(const struct device_node *n, const char *p);
void of_node_put(struct device_node *n);
struct reserved_mem *of_reserved_mem_lookup(struct device_node *n);
int pfn_valid(unsigned long pfn);
int pfn_is_map_memory(unsigned long pfn);
struct page *pfn_to_page(unsigned long pfn);
int PageReserved(struct page *p);
void *page_address(struct page *p);
void clear_page(void *p);
void free_reserved_pages(struct page *p, unsigned int ordre);
#endif
EOF
for h in init kernel mm module of of_reserved_mem sizes; do echo '#include "../faux.h"' > "$F/linux/$h.h"; done
cat > "$T/banc.c" <<'EOF'
#include <stdarg.h>
#include "zmem-b1lte.c"
#define BASE 0x880000UL			/* pfn de 0x880000000 */
#define NP 44288UL			/* 0xad00000 / 4096 */
char LOG[1 << 16];
static struct page PAGES[NP + 8];
static unsigned char *MEM, ETAT[NP + 8];	/* bit 0 réservée, bit 1 rendue */
static struct device_node NOEUD; static struct reserved_mem RM;
static int noeud_la, rm_la, nb_appels, ordre_max, mal_aligne, hors_zone, double_rendu;
static long trou_pfn = -1, deja_pfn = -1, nomap_pfn = -1, alias_pfn = -1;
static const char *chemin_vu;
void journal(const char *f, ...) { va_list a; size_t n = strlen(LOG); va_start(a, f); vsnprintf(LOG + n, sizeof(LOG) - n, f, a); va_end(a); }
struct device_node *of_find_node_by_path(const char *p) { chemin_vu = p; return noeud_la ? &NOEUD : NULL; }
bool of_property_read_bool(const struct device_node *n, const char *p) { return !strcmp(p, "no-map") && n->no_map; }
void of_node_put(struct device_node *n) { (void)n; }
struct reserved_mem *of_reserved_mem_lookup(struct device_node *n) { (void)n; return rm_la ? &RM : NULL; }
static int dans(unsigned long pfn) { return pfn >= BASE && pfn < BASE + NP; }
int pfn_valid(unsigned long pfn) { return dans(pfn) && (long)pfn != trou_pfn; }
int pfn_is_map_memory(unsigned long pfn) { return dans(pfn) && (long)pfn != nomap_pfn; }
struct page *pfn_to_page(unsigned long pfn) { if (!dans(pfn)) { hors_zone++; return &PAGES[NP]; } PAGES[pfn - BASE].pfn = pfn; return &PAGES[pfn - BASE]; }
int PageReserved(struct page *p) { return (long)p->pfn != deja_pfn && (ETAT[p->pfn - BASE] & 1); }
void *page_address(struct page *p)
{ unsigned long i = p->pfn - BASE;
  if ((long)p->pfn == alias_pfn) i = 0;		/* deux pages, la même mémoire */
  return MEM + i * PAGE_SIZE; }
void clear_page(void *p) { memset(p, 0, PAGE_SIZE); }
void free_reserved_pages(struct page *p, unsigned int ordre)
{ unsigned long i, n = 1UL << ordre; nb_appels++;
  if ((int)ordre > ordre_max) ordre_max = ordre;
  if (!IS_ALIGNED(p->pfn, n)) mal_aligne++;
  for (i = 0; i < n; i++) { if (!dans(p->pfn + i)) { hors_zone++; continue; }
    if (ETAT[p->pfn + i - BASE] & 2) double_rendu++;
    ETAT[p->pfn + i - BASE] = 2; } }
static int ok, ko;
#define V(n, c) do { if (c) { printf("OK  %s\n", n); ok++; } else { printf("KO  %s\n%s", n, LOG); ko++; } } while (0)
static unsigned long rendues(void) { unsigned long i, n = 0; for (i = 0; i < NP; i++) n += !!(ETAT[i] & 2); return n; }
static int vierge(void) { unsigned long i; for (i = 0; i < NP * PAGE_SIZE; i += 509) if (MEM[i] != 0x5a) return 0; return 1; }
static int effacee(void) { unsigned long i; for (i = 0; i < NP * PAGE_SIZE; i += 8) if (*(u64 *)(MEM + i)) return 0; return 1; }
static int lance(bool d, bool e)
{ LOG[0] = 0; memset(MEM, 0x5a, NP * PAGE_SIZE); memset(ETAT, 1, sizeof(ETAT));
  noeud_la = rm_la = 1; NOEUD.no_map = 0; RM.base = 0x880000000ULL; RM.size = 0x0ad00000ULL;
  nb_appels = ordre_max = mal_aligne = hors_zone = double_rendu = 0; rendu_kio = 0; dry = d; eprouve = e;
  return 0; }
int main(void)
{ int r;
  MEM = malloc(NP * PAGE_SIZE); if (!MEM) { puts("KO  pas de mémoire pour le banc"); return 1; }
  V("B0 la zone du banc : 44 288 pages, comme ZMEM_TAILLE", ZMEM_TAILLE / PAGE_SIZE == NP && PHYS_PFN(ZMEM_BASE) == BASE);
  lance(true, false); r = zmem_entree();
  V("B1 dry=1 : code 0, rien rendu, mémoire non touchée, le nœud demandé est le bon", r == 0 && rendues() == 0 && nb_appels == 0 && vierge() && rendu_kio == 0 &&
    !strcmp(chemin_vu, "/reserved-memory/sec-rdx-bootdev@880000000") && strstr(LOG, "simulation : rendrait 177152 Kio") && !strstr(LOG, "éprouvée"));
  lance(true, true); r = zmem_entree();
  V("B2 dry=1 eprouve=1 : zone écrite, relue, effacée ; rien rendu", r == 0 && rendues() == 0 && nb_appels == 0 && effacee() && strstr(LOG, "zone éprouvée : 177152 Kio") && strstr(LOG, "rien n'est rendu"));
  lance(false, false); r = zmem_entree();
  V("C1 dry=0 : zone éprouvée d'abord, puis rendue en entier, une fois chaque page", r == 0 && rendues() == NP && double_rendu == 0 && hors_zone == 0 && effacee() &&
    strstr(LOG, "zone éprouvée") && strstr(LOG, "éprouvée") < strstr(LOG, "rendus à Linux"));
  V("C2 blocs alignés, d'ordre 10 au plus", mal_aligne == 0 && ordre_max == 10 && nb_appels < 100);
  V("C3 rendu_kio = 177 152", rendu_kio == 177152);
#define REFUS(n, prep, code, mot) do { lance(false, false); prep; r = zmem_entree(); \
  V(n, r == (code) && rendues() == 0 && nb_appels == 0 && rendu_kio == 0 && strstr(LOG, mot)); } while (0)
  REFUS("D1 nœud absent de l'arbre : refus", noeud_la = 0, -ENODEV, "absent de l'arbre");
  REFUS("D2 nœud avec no-map (ancien arbre) : refus", NOEUD.no_map = 1, -EINVAL, "porte no-map");
  REFUS("D3 zone non réservée par le noyau : refus", rm_la = 0, -ENODEV, "non réservé par le noyau");
  REFUS("D4 autre base : refus", RM.base = 0x881000000ULL, -EINVAL, "attendu");
  REFUS("D5 autre taille : refus", RM.size = 0x0ae00000ULL, -EINVAL, "attendu");
  REFUS("D6 une page sans structure : refus", trou_pfn = BASE + 12345, -EINVAL, "sans structure page"); trou_pfn = -1;
  REFUS("D7 une page déjà rendue (deuxième chargement) : refus", deja_pfn = BASE + NP - 1, -EBUSY, "n'est plus réservée"); deja_pfn = -1;
  REFUS("D8 une page hors de la carte linéaire : refus", nomap_pfn = BASE, -EINVAL, "hors de la carte linéaire"); nomap_pfn = -1;
  V("D6-D8 mémoire non touchée après un refus avant l'épreuve", vierge());
  REFUS("D9 deux pages sur la même mémoire : l'épreuve refuse", alias_pfn = BASE + 777, -EIO, "relu"); alias_pfn = -1;
  lance(true, true); alias_pfn = BASE + NP - 1; r = zmem_entree(); alias_pfn = -1;
  V("D10 en simulation aussi, l'épreuve en échec rend une erreur (dernière page)", r == -EIO && rendues() == 0);
  printf("== banc zmem : %d OK, %d KO\n", ok, ko);
  return ko != 0; }
EOF
if cc -O1 -Wall -Wextra -Wno-unused-parameter -I"$F" -I"$(dirname "$C")" -o "$T/banc" "$T/banc.c" 2> "$T/cc.txt"; then
	OK "compilation du banc (cc natif, -Wall -Wextra)"
	if grep -q 'warning:' "$T/cc.txt"; then KO "avertissements à la compilation"; cat "$T/cc.txt"; fi
	"$T/banc" > "$T/banc.txt"; r=$?
	cat "$T/banc.txt"
	n=$(grep -c '^OK ' "$T/banc.txt"); m=$(grep -c '^KO ' "$T/banc.txt")
	ok=$((ok + n)); ko=$((ko + m))
	[ "$r" = 0 ] || [ "$m" != 0 ] || KO "le banc sort en erreur ($r)"
else
	KO "compilation du banc"; cat "$T/cc.txt"
fi

echo "== test-zmem-b1lte : $ok OK, $ko KO"
[ "$ko" = 0 ]
