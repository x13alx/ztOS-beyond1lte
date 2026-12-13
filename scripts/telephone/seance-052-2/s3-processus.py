#!/usr/bin/env python3
# s3-processus.py : qui crée les processus ? (écart S3 de la séance 052-1 :
# 50 processus créés par seconde, sans activité). Écrit pour ztOS beyond1lte
# par x13alx, avec Claude (Anthropic), 2026-12-12. LECTURE SEULE de /proc.
#
#   python3 -I -B s3-processus.py DUREE [PAS]
#
# Méthode, sans rien écrire ni activer dans le noyau (ni ftrace, ni
# connecteur proc, ni comptabilité des processus) :
#   1. scrutation de /proc toutes les PAS secondes (0,02 par défaut) : chaque
#      nouveau PID (processus) et chaque nouveau TID (fil d'un processus) est
#      noté avec son nom, son parent et le nom du parent ;
#   2. le noyau compte toutes les créations (/proc/stat « processes », fils
#      compris) et le dernier PID donné (/proc/loadavg, 5e champ) : la
#      couverture de la scrutation en est déduite. Un processus qui vit moins
#      d'un passage peut échapper à la scrutation ;
#   3. pour ceux-là, le parent se voit quand même : à la fin d'un enfant, son
#      parent cumule ses défauts de page et son temps (cminflt, cutime,
#      cstime de /proc/PID/stat). Les plus grandes hausses désignent ceux qui
#      récoltent le plus d'enfants.
# La scrutation elle-même occupe un cœur pendant la durée : elle ne crée
# aucun processus (aucun programme lancé).
import os
import sys
import time
from collections import Counter, defaultdict

PROC = os.environ.get('SEANCE_PROC', '/proc')
DUREE = float(sys.argv[1]) if len(sys.argv) > 1 else 60.0
PAS = float(sys.argv[2]) if len(sys.argv) > 2 else 0.02
MOI = os.getpid()


def lit(chemin, taille=4096):
    try:
        with open(chemin, 'rb') as f:
            return f.read(taille)
    except OSError:
        return None


def stat(chemin):
    """(nom, ppid, cminflt, cutime + cstime) depuis un fichier stat, ou None."""
    b = lit(chemin)
    if not b:
        return None
    s = b.decode('utf-8', 'replace')
    i, j = s.find('('), s.rfind(')')
    if i < 0 or j < i:
        return None
    champs = s[j + 2:].split()	# champs[0] est le 3e champ (état)
    try:
        return s[i + 1:j], int(champs[1]), int(champs[8]), int(champs[13]) + int(champs[14])
    except (IndexError, ValueError):
        return None


def ligne_cmd(pid):
    b = lit(f'{PROC}/{pid}/cmdline', 160)
    if not b:
        return ''
    return b.replace(b'\0', b' ').decode('utf-8', 'replace').strip()[:120]


def compteurs():
    processes = None
    b = lit(f'{PROC}/stat', 1 << 16)
    for l in (b or b'').decode().splitlines():
        if l.startswith('processes '):
            processes = int(l.split()[1])
    try:
        dernier = int((lit(f'{PROC}/loadavg') or b'').split()[4])
    except (IndexError, ValueError):
        dernier = None
    return processes, dernier


def pids():
    try:
        return [int(e.name) for e in os.scandir(PROC) if e.name.isdigit()]
    except OSError:
        return []


def tids(pid):
    try:
        return [int(n) for n in os.listdir(f'{PROC}/{pid}/task') if n.isdigit()]
    except OSError:
        return []


# --- état de départ ---
noms = {}		# pid -> nom
depart = {}		# pid -> (cminflt, cutime + cstime) au départ
fils_connus = {}	# pid -> ensemble des TID déjà vus
for p in pids():
    st = stat(f'{PROC}/{p}/stat')
    if st:
        noms[p] = st[0]
        depart[p] = (st[2], st[3])
    fils_connus[p] = set(tids(p))
connus = set(noms) | set(fils_connus)
proc0, der0 = compteurs()
t0 = time.monotonic()

nouv_proc = []		# (nom, ppid, nom du parent, cmd)
nouv_fils = Counter()	# (pid du processus, nom du processus, nom du fil) -> nombre
passages = 0
fin = t0 + DUREE
while time.monotonic() < fin:
    passages += 1
    for p in pids():
        if p not in connus:
            connus.add(p)
            st = stat(f'{PROC}/{p}/stat')
            if st and p != MOI:
                pn = noms.get(st[1])
                if pn is None:
                    sp = stat(f'{PROC}/{st[1]}/stat')
                    pn = sp[0] if sp else '?'
                nouv_proc.append((st[0], st[1], pn, ligne_cmd(p)))
                noms[p] = st[0]
            fils_connus[p] = {p}
        vus = fils_connus.setdefault(p, set())
        for t in tids(p):
            if t not in vus:
                vus.add(t)
                if t != p and p != MOI:
                    sf = stat(f'{PROC}/{p}/task/{t}/stat')
                    nouv_fils[(p, noms.get(p, '?'), sf[0] if sf else '?')] += 1
    time.sleep(PAS)
dt = time.monotonic() - t0
proc1, der1 = compteurs()

# --- résultat ---
print(f'durée {dt:.1f} s ; {passages} passages (un toutes les {dt / max(passages, 1) * 1000:.0f} ms)')
if proc0 is not None and proc1 is not None:
    n = proc1 - proc0
    print(f'créations selon le noyau (/proc/stat processes, fils compris) : {n} ({n / dt:.1f}/s)')
else:
    n = None
    print('créations selon le noyau : illisible')
if der0 is not None and der1 is not None:
    print(f'PID donnés (/proc/loadavg) : {der1 - der0}')
nf = sum(nouv_fils.values())
print(f'vus par la scrutation : {len(nouv_proc)} processus, {nf} fils', end='')
if n:
    print(f' ; couverture {100 * (len(nouv_proc) + nf) / n:.0f} %')
else:
    print()

print('\n######## nouveaux processus par parent (nom[pid] : nombre ; enfants par nom)')
par_parent = defaultdict(Counter)
for nom, ppid, pn, _ in nouv_proc:
    par_parent[(pn, ppid)][nom] += 1
for (pn, ppid), c in sorted(par_parent.items(), key=lambda x: -sum(x[1].values()))[:25]:
    enfants = ', '.join(f'{k} {v}' for k, v in c.most_common(8))
    print(f'{pn}[{ppid}] : {sum(c.values())} ; {enfants}')

print('\n######## nouveaux processus par nom')
for nom, v in Counter(x[0] for x in nouv_proc).most_common(25):
    print(f'{nom} : {v}')

print('\n######## nouveaux fils (threads) par processus (nom[pid] : nombre ; noms des fils)')
par_proc = defaultdict(Counter)
for (p, pn, fn), v in nouv_fils.items():
    par_proc[(pn, p)][fn] += v
for (pn, p), c in sorted(par_proc.items(), key=lambda x: -sum(x[1].values()))[:20]:
    print(f'{pn}[{p}] : {sum(c.values())} ; ' + ', '.join(f'{k} {v}' for k, v in c.most_common(6)))

print('\n######## exemples de lignes de commande (3 au plus par couple parent > enfant)')
ex = defaultdict(list)
for nom, ppid, pn, cmd in nouv_proc:
    if len(ex[(pn, nom)]) < 3 and cmd not in ex[(pn, nom)]:
        ex[(pn, nom)].append(cmd)
for (pn, nom), l in sorted(ex.items(), key=lambda x: (x[0][0], x[0][1]))[:40]:
    for cmd in l:
        print(f'{pn} > {nom} : {cmd}')

print('\n######## enfants récoltés : hausse de cminflt et de cutime+cstime (processus présents au début et à la fin)')
hausse = []
for p, (mf0, ct0) in depart.items():
    st = stat(f'{PROC}/{p}/stat')
    if st and p != MOI:
        hausse.append((st[2] - mf0, st[3] - ct0, p, st[0]))
hausse.sort(reverse=True)
print('cminflt  ticks  nom[pid]')
for mf, ct, p, nom in hausse[:15]:
    if mf or ct:
        print(f'{mf:7d}  {ct:5d}  {nom}[{p}]')
