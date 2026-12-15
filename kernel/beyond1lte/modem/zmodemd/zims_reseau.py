# SPDX-License-Identifier: GPL-2.0
# zims : le côté Linux de la téléphonie — interfaces des liaisons de données,
# liaisons chiffrées (xfrm), prises SIP en UDP et TCP. ztOS beyond1lte, 0.6,
# lignes 4 à 7.
#
# Notre code. Relevé en lisant shannond c17ee97 core/data.cc (interface
# point à point, adresse IPv6 = fe80::/64 + identifiant donné par le
# modem, pas de passerelle) et core/ims/endpoint.cc (prises : UDP et TCP
# non protégés sur le port du profil ; protégés : UDP client et serveur, TCP
# en écoute sur le port serveur ; plus de 1 300 octets : TCP ; TCP refermé
# par une remise à zéro pour que les mêmes ports resservent).
#
# 0.6, shell 15 (reprise sur le démon de la 0.5.3) : le routage de la liaison
# IMS suit la voie A de l'étude (une table à part, une règle par famille,
# pas de route par défaut prise aux annonces de routeur) ; les
# configurations IP sont celles de zmodem_ipc.lit_config_ip (clé « ip »).
#
# Deux modes (écritures W4 et W5, fiche 06-telephonie.md §5) :
#   simulation : rien n'est exécuté ni ouvert ; chaque écriture est notée au
#     journal sous une forme sans adresse ni clé ;
#   reel : `ip -batch -` (les clés passent par l'entrée standard, jamais en
#     argument : /proc/<pid>/cmdline est lisible par tous) et vraies prises.
import errno
import os
import socket
import subprocess

import zims_transaction as ztr

LIMITE_TCP = 256 * 1024


def interface_de(cid):
    """rmnet<cid-1> : le pilote du modem nomme ses interfaces d'après le
    canal de la liaison (à vérifier à l'essai D2 ; aucun nom supposé ailleurs)."""
    return 'rmnet%d' % (cid - 1)


def ipv6_de(ident):
    """fe80::/64 + l'identifiant de 8 octets donné par le modem (data.cc) ;
    l'adresse globale vient ensuite des annonces du réseau (SLAAC)."""
    h = ident.hex()
    return 'fe80::%s:%s:%s:%s' % (h[0:4], h[4:8], h[8:12], h[12:16])


def ipv4_de(cfg):
    """L'adresse IPv4 d'une configuration lue par zmodem_ipc.lit_config_ip
    (clé « ip », « 0.0.0.0 » quand le réseau n'en donne pas), ou None."""
    a = cfg.get('ip')
    return a if a and a != '0.0.0.0' else None


# Réglages IPv6 de l'interface d'une liaison à table (0.6, étude 2.4, voie
# A), posés avant de lever le lien : les annonces de routeur sont acceptées
# (c'est d'elles que vient le préfixe de l'adresse globale), mais PAS leur
# route par défaut : elle irait dans la table principale, et le trafic
# ordinaire pourrait partir vers le réseau IMS.
REGLAGES_V6 = (('accept_ra', '1'), ('accept_ra_defrtr', '0'), ('disable_ipv6', '0'))


def commandes_interface(nom, cfg, table):
    """Lignes pour `ip -batch -` : montée, adresses, et pour l'IPv4 la
    route par défaut dans la table de la liaison et sa règle. Pour l'IPv6
    seule l'adresse de lien locale est posée ici : la route et la règle
    attendent l'adresse globale (commandes_route_v6)."""
    out = ['link set dev %s up' % nom]
    if cfg.get('mtu'):
        out.append('link set dev %s mtu %d' % (nom, cfg['mtu']))
    v4 = ipv4_de(cfg)
    if v4:
        out.append('address replace %s/32 dev %s' % (v4, nom))
        out.append('route replace default dev %s table %d' % (nom, table))
        out.append('rule add from %s/32 table %d' % (v4, table))
    if cfg.get('ipv6_id'):
        out.append('-6 address replace %s/64 dev %s scope link' % (ipv6_de(cfg['ipv6_id']), nom))
    return out


def commandes_route_v6(nom, adresse, table):
    """L'adresse globale est connue : route par défaut IPv6 dans la table
    de la liaison, et la règle qui y envoie ce qui part de notre adresse
    (la branche 06-telephonie posait la route sans la règle : la table
    n'aurait jamais été consultée)."""
    return ['-6 route replace default dev %s table %d' % (nom, table),
            '-6 rule add from %s/128 table %d' % (adresse, table)]


def commandes_descente(nom, cfg, table, adresse6=None):
    out = []
    v4 = ipv4_de(cfg or {})
    if v4:
        out.append('rule del from %s/32 table %d' % (v4, table))
    if adresse6:
        out.append('-6 rule del from %s/128 table %d' % (adresse6, table))
    return out, ['address flush dev %s' % nom, 'link set dev %s down' % nom]


class Systeme:
    """Ce qui touche vraiment Linux ; les essais en donnent un faux."""

    def regle(self, nom, cle, valeur, racine='/proc/sys/net/ipv6/conf'):
        try:
            with open(os.path.join(racine, nom, cle), 'w') as f:
                f.write(valeur + '\n')
            return True
        except OSError:
            return False

    def ip_batch(self, lignes):
        p = subprocess.run(['ip', '-batch', '-'], input='\n'.join(lignes) + '\n', text=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        return p.returncode == 0, p.stderr.strip().splitlines()[-1:] if p.stderr else []

    def prise(self, famille, type_, adresse, port, interface=None):
        s = socket.socket(famille, type_)
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        if interface:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, interface.encode())
        s.setblocking(False)
        s.bind((adresse, port))
        return s


class Linux:
    """Écritures réseau. `reel` faux : simulation (journal seulement)."""

    def __init__(self, journal, reel=False, systeme=None):
        self.j, self.reel = journal, reel
        self.sys = systeme or Systeme()
        self.ecrites = []          # pour les essais : (W, résumé)

    def _batch(self, w, lignes, resume):
        self.ecrites.append((w, resume))
        if not self.reel:
            self.j('simulation %s : %s (%d ligne(s) pour ip -batch)' % (w, resume, len(lignes)))
            return True
        ok, err = self.sys.ip_batch(lignes)
        self.j('%s : %s %s' % (w, resume, 'fait' if ok else 'refuse (%s)' % ' '.join(err)))
        return ok

    def _regle(self, nom, reglages):
        self.ecrites.append(('W4', 'reglages IPv6 de %s : %s' % (nom, ' '.join('%s=%s' % r for r in reglages))))
        if not self.reel:
            self.j('simulation W4 : reglages IPv6 de %s (%s)' % (nom, ', '.join('%s=%s' % r for r in reglages)))
            return True
        manques = [c for c, v in reglages if not self.sys.regle(nom, c, v)]
        if manques:
            self.j('W4 : reglage IPv6 de %s refuse (%s)' % (nom, ', '.join(manques)))
        return not manques

    def monte(self, cid, cfg, table):
        nom = interface_de(cid)
        if cfg.get('ipv6_id') and not self._regle(nom, REGLAGES_V6):
            return False
        return self._batch('W4', commandes_interface(nom, cfg, table),
                           'interface %s montee, table %d' % (nom, table))

    def route_v6(self, cid, adresse, table):
        nom = interface_de(cid)
        return self._batch('W4', commandes_route_v6(nom, adresse, table),
                           'route et regle IPv6 de %s, table %d' % (nom, table))

    def descend(self, cid, cfg, table, adresse6=None):
        """Règles d'abord (une règle absente ne doit pas empêcher le reste :
        deux lots), puis adresses et lien ; IPv6 recoupé sur l'interface."""
        nom = interface_de(cid)
        regles, reste = commandes_descente(nom, cfg, table, adresse6)
        if regles:
            self._batch('W4', regles, 'regles de %s retirees' % nom)
        ok = self._batch('W4', reste, 'interface %s descendue' % nom)
        if cfg and cfg.get('ipv6_id'):
            self._regle(nom, (('disable_ipv6', '1'),))
        return ok

    def pose_ipsec(self, plan):
        return self._batch('W5', plan.operations(), plan.resume())

    def retire_ipsec(self, plan):
        return self._batch('W5', plan.retraits(), 'liaisons chiffrees retirees')


class Transport:
    """Les prises SIP d'un enregistrement. `veille(fd, f)` et `oublie(fd)`
    branchent les prises sur la boucle du démon. `recu(message, source)`
    reçoit chaque message lu (source : une Route ; en TCP, `connexion`)."""

    def __init__(self, linux, veille, oublie, recu, journal):
        self.l, self.veille, self.oublie, self.recu, self.j = linux, veille, oublie, recu, journal
        self.adresse = None
        self.interface = None
        self.clair = {}            # 'udp' / 'tcp' -> prise
        self.protege = {}          # 'client' / 'serveur' / 'ecoute' -> prise
        self.ports = {}            # flux -> notre port
        self.connexions = {}       # fd -> dict(prise, flux, hote, port, entree, sortie, connectee)

    def _famille(self):
        return socket.AF_INET6 if ':' in (self.adresse or '') else socket.AF_INET

    def _ouvre(self, type_, port):
        return self.l.sys.prise(self._famille(), type_, self.adresse, port, self.interface)

    def ouvre_clair(self, adresse, port, interface):
        self.adresse, self.interface = adresse, interface
        self.ports['clair'] = port
        if not self.l.reel:
            self.j('simulation : prises SIP non protegees (udp et tcp, port %d)' % port)
            return True
        try:
            u = self._ouvre(socket.SOCK_DGRAM, port)
            self.clair['udp'] = u
            self.veille(u.fileno(), lambda: self._lit_udp(u, 'clair'))
            t = self._ouvre(socket.SOCK_STREAM, port)
            t.listen(8)
            self.clair['tcp'] = t
            self.veille(t.fileno(), lambda: self._accepte(t, 'clair'))
        except OSError as e:
            self.j('prises SIP : %s' % errno.errorcode.get(e.errno, e.errno))
            self.ferme()
            return False
        return True

    def ouvre_protege(self, port_c, port_s):
        self.ferme_protege()
        self.ports['client'], self.ports['serveur'] = port_c, port_s
        if not self.l.reel:
            self.j('simulation : prises SIP protegees (client %d, serveur %d)' % (port_c, port_s))
            return True
        try:
            c = self._ouvre(socket.SOCK_DGRAM, port_c)
            self.protege['client'] = c
            self.veille(c.fileno(), lambda: self._lit_udp(c, 'client'))
            s = self._ouvre(socket.SOCK_DGRAM, port_s)
            self.protege['serveur'] = s
            self.veille(s.fileno(), lambda: self._lit_udp(s, 'serveur'))
            e = self._ouvre(socket.SOCK_STREAM, port_s)
            e.listen(8)
            self.protege['ecoute'] = e
            self.veille(e.fileno(), lambda: self._accepte(e, 'serveur'))
        except OSError as er:
            self.j('prises SIP protegees : %s' % errno.errorcode.get(er.errno, er.errno))
            self.ferme_protege()
            return False
        return True

    def ferme_protege(self):
        for fd in [fd for fd, c in self.connexions.items() if c['flux'] != 'clair']:
            self._coupe(fd, nous=True)
        for p in self.protege.values():
            self.oublie(p.fileno())
            p.close()
        self.protege = {}

    def ferme(self):
        self.ferme_protege()
        for fd in list(self.connexions):
            self._coupe(fd)
        for p in self.clair.values():
            self.oublie(p.fileno())
            p.close()
        self.clair = {}

    # --- lecture
    def _lit_udp(self, prise, flux):
        while True:
            try:
                b, ad = prise.recvfrom(65536)
            except (BlockingIOError, InterruptedError):
                return
            except OSError:
                return
            if b.strip(b'\r\n') == b'':
                continue      # maintien de la liaison
            self._donne(b, ztr.Route(flux, ad[0], ad[1]))

    def _donne(self, b, source):
        import zims_sip as sip
        try:
            m = sip.lit(b)
        except sip.ErreurSip as e:
            self.j('sip <- illisible (%s)' % e)
            return
        self.recu(m, source)

    def _accepte(self, prise, flux):
        try:
            c, ad = prise.accept()
        except OSError:
            return
        c.setblocking(False)
        self._suit(c, flux, ad[0], ad[1], True)

    def _suit(self, c, flux, hote, port, connectee):
        fd = c.fileno()
        self.connexions[fd] = {'prise': c, 'flux': flux, 'hote': hote, 'port': port,
                               'entree': b'', 'sortie': b'', 'connectee': connectee}
        self._veille_tcp(fd)

    def _veille_tcp(self, fd):
        """Écriture surveillée seulement tant qu'il reste à écrire (sinon la
        boucle se réveillerait sans cesse)."""
        c = self.connexions.get(fd)
        if c is None:
            return
        attend = c['sortie'] or not c['connectee']
        self.veille(fd, lambda: self._lit_tcp(fd), (lambda: self._ecrit_tcp(fd)) if attend else None)

    def _lit_tcp(self, fd):
        c = self.connexions.get(fd)
        if not c:
            return
        if not c['connectee']:
            return self._ecrit_tcp(fd)
        try:
            b = c['prise'].recv(65536)
        except (BlockingIOError, InterruptedError):
            return
        except OSError:
            b = b''
        if not b:
            return self._coupe(fd)
        c['entree'] += b
        if len(c['entree']) > LIMITE_TCP:
            self.j('sip tcp : message trop long, connexion coupee')
            return self._coupe(fd)
        while True:
            n = longueur_trame(c['entree'])
            if n is None:
                self.j('sip tcp : flux illisible, connexion coupee')
                return self._coupe(fd)
            if n == 0:
                return
            t, c['entree'] = c['entree'][:n], c['entree'][n:]
            if t.strip(b'\r\n'):
                self._donne(t, ztr.Route(c['flux'], c['hote'], c['port'], tcp=True))
            if fd not in self.connexions:
                return

    def _ecrit_tcp(self, fd):
        c = self.connexions.get(fd)
        if not c:
            return
        if not c['connectee']:
            e = c['prise'].getsockopt(socket.SOL_SOCKET, socket.SO_ERROR)
            if e:
                self.j('sip tcp : connexion refusee (%s)' % errno.errorcode.get(e, e))
                return self._coupe(fd)
            c['connectee'] = True
        while c['sortie']:
            try:
                n = c['prise'].send(c['sortie'])
            except (BlockingIOError, InterruptedError):
                return
            except OSError:
                return self._coupe(fd)
            c['sortie'] = c['sortie'][n:]
        self._veille_tcp(fd)

    def _coupe(self, fd, nous=False):
        c = self.connexions.pop(fd, None)
        if not c:
            return
        if nous:
            # remise à zéro : les mêmes ports resservent aux liaisons suivantes
            import struct
            try:
                c['prise'].setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0))
            except OSError:
                pass
        self.oublie(fd)
        c['prise'].close()

    # --- envoi
    def emet(self, octets, route):
        if not self.l.reel:
            self.j('simulation : sip %d octets vers le flux %s%s' % (len(octets), route.flux,
                                                                     ' tcp' if route.tcp else ''))
            return True
        if route.tcp:
            return self._emet_tcp(octets, route)
        p = self.protege.get(route.flux) if route.flux != 'clair' else self.clair.get('udp')
        if p is None:
            return False
        try:
            return p.sendto(octets, (route.hote, route.port)) == len(octets)
        except OSError as e:
            self.j('sip : envoi refuse (%s)' % errno.errorcode.get(e.errno, e.errno))
            return False

    def _emet_tcp(self, octets, route):
        for fd, c in self.connexions.items():
            if c['flux'] == route.flux and c['hote'] == route.hote and c['port'] == route.port:
                c['sortie'] += octets
                if c['connectee']:
                    self._ecrit_tcp(fd)
                else:
                    self._veille_tcp(fd)
                return True
        if route.flux == 'serveur':
            return False          # seul le P-CSCF se connecte à notre port serveur
        try:
            s = self._ouvre(socket.SOCK_STREAM, self.ports['client'] if route.flux == 'client' else 0)
            try:
                s.connect((route.hote, route.port))
            except BlockingIOError:
                pass
        except OSError as e:
            self.j('sip tcp : connexion impossible (%s)' % errno.errorcode.get(e.errno, e.errno))
            return False
        self._suit(s, route.flux, route.hote, route.port, False)
        self.connexions[s.fileno()]['sortie'] = octets
        self._veille_tcp(s.fileno())
        return True


def longueur_trame(b):
    """Longueur du premier message SIP d'un flux TCP : 0 s'il n'est pas
    entier, None si le flux est illisible (RFC 3261 §18.3)."""
    i = b.find(b'\r\n\r\n')
    if i < 0:
        return 0 if len(b) < 16384 else None
    n = 0
    for l in b[:i].split(b'\r\n')[1:]:
        k, _, v = l.partition(b':')
        if k.strip().lower() in (b'content-length', b'l'):
            if not v.strip().isdigit():
                return None
            n = int(v.strip())
    if len(b) < i + 4 + n:
        return 0
    return i + 4 + n
