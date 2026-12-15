# SPDX-License-Identifier: GPL-2.0
# zmodemd : le petit sous-ensemble de ModemManager que PipeWire lit, pour que
# le bouton d'un casque Bluetooth décroche et raccroche. ztOS beyond1lte, 0.6,
# demande du shell 16 (docs/versions/06-s16-bouton-casque.md § 2, branche
# 06-s16-bt-capteurs) ; contrat éprouvé par son outil mm-sonde.
#
# Un seul propriétaire du modem (principe 3) : pas de ModemManager installé ;
# zmodemd offre, sur le bus système, le nom org.freedesktop.ModemManager1 et
# seulement ce que PipeWire (spa/plugins/bluez5/modemmanager.c) appelle :
#   /org/freedesktop/ModemManager1          ObjectManager.GetManagedObjects,
#                                           InterfacesAdded, InterfacesRemoved
#   /org/freedesktop/ModemManager1/Modem/0  Modem (State, SignalQuality),
#                                           Modem3gpp (RegistrationState,
#                                           OperatorName), Voice (Calls,
#                                           CallAdded, CallDeleted)
#   /org/freedesktop/ModemManager1/Call/N   Call (State, Direction, Number,
#                                           StateReason ; Accept, Hangup,
#                                           SendDtmf ; StateChanged)
# Voice.CreateCall (un casque qui compose : ATD, AT+BLDN) est REFUSÉ : aucun
# appareil Bluetooth ne compose un numéro (sécurité, Q-B2 du shell 16).
# Accept et Hangup n'agissent que sur l'appel que zmodemd a lui-même annoncé.
#
# Né coupé : zmodemd ne le lance qu'avec le témoin casque-appels.on
# (/var/lib/ztos ou /etc/ztos), en même temps que le réglage de PipeWire du
# shell 14 (bluez5.hfphsp-backend-native-modem = "any"). Les droits du nom
# sur le bus : overlay/usr/share/dbus-1/system.d/ztos-zmodemd-mm.conf.
#
# Le protocole D-Bus est écrit ici, en Python pur, réduit à ce qu'il faut
# (spécification D-Bus 0.43 : en-tête, alignements, types y b i u s o g a v
# ( ) { }, authentification EXTERNAL) : l'image n'a ni dbus-python ni gi.
# Notre code ; rien de repris.
import os
import socket
import struct

NOM = 'org.freedesktop.ModemManager1'
RACINE = '/org/freedesktop/ModemManager1'
MODEM = RACINE + '/Modem/0'
APPEL = RACINE + '/Call/'
I_OM = 'org.freedesktop.DBus.ObjectManager'
I_PROPS = 'org.freedesktop.DBus.Properties'
I_INTRO = 'org.freedesktop.DBus.Introspectable'
I_PEER = 'org.freedesktop.DBus.Peer'
I_MODEM = 'org.freedesktop.ModemManager1.Modem'
I_3GPP = 'org.freedesktop.ModemManager1.Modem.Modem3gpp'
I_VOIX = 'org.freedesktop.ModemManager1.Modem.Voice'
I_APPEL = 'org.freedesktop.ModemManager1.Call'
BUS_SYSTEME = 'unix:path=/run/dbus/system_bus_socket'

# MMCallState, MMCallDirection, MMModemState, MMModem3gppRegistrationState
# (ModemManager-enums.h)
COMPOSE, SONNE_EN_FACE, SONNE_ICI, EN_COURS, FINI = 1, 2, 3, 4, 7
ENTRANT, SORTANT = 1, 2
ETAT_APPEL = {'dialing': COMPOSE, 'ringing': SONNE_EN_FACE, 'incoming': SONNE_ICI, 'active': EN_COURS}
MM_INCONNU, MM_BLOQUE, MM_CHERCHE, MM_ENREGISTRE = 0, 2, 7, 8
REG_3GPP = {'home': 1, 'searching': 2, 'denied': 3, 'roaming': 5}

APPEL_METHODE, RETOUR, ERREUR, SIGNAL = 1, 2, 3, 4
SANS_REPONSE = 0x1
CHAMPS = {1: 'o', 2: 's', 3: 's', 4: 's', 5: 'u', 6: 's', 7: 's', 8: 'g'}


class ErreurDBus(Exception):
    def __init__(self, nom, texte=''):
        super().__init__(texte)
        self.nom, self.texte = nom, texte


# --- les types ----------------------------------------------------------------

ALIGNE = {'y': 1, 'b': 4, 'n': 2, 'q': 2, 'i': 4, 'u': 4, 'x': 8, 't': 8, 'd': 8,
          's': 4, 'o': 4, 'g': 1, 'a': 4, '(': 8, '{': 8, 'v': 1, 'h': 4}
SIMPLES = {'y': 'B', 'b': 'I', 'n': 'h', 'q': 'H', 'i': 'i', 'u': 'I', 'x': 'q', 't': 'Q', 'd': 'd', 'h': 'I'}


def fin_du_type(sig, i):
    """L'indice qui suit le type complet commençant en sig[i]."""
    c = sig[i]
    if c == 'a':
        return fin_du_type(sig, i + 1)
    if c in '({':
        ferme = ')' if c == '(' else '}'
        j = i + 1
        while sig[j] != ferme:
            j = fin_du_type(sig, j)
        return j + 1
    if c not in ALIGNE:
        raise ValueError('signature %r' % sig)
    return i + 1


def types(sig):
    i, out = 0, []
    while i < len(sig):
        j = fin_du_type(sig, i)
        out.append(sig[i:j])
        i = j
    return out


class Ecrivain:
    def __init__(self):
        self.b = bytearray()

    def aligne(self, a):
        self.b += bytes((-len(self.b)) % a)

    def ecrit(self, sig, valeurs):
        for t, v in zip(types(sig), valeurs):
            self.un(t, v)
        return self

    def un(self, t, v):
        c = t[0]
        self.aligne(ALIGNE[c])
        if c in SIMPLES:
            self.b += struct.pack('<' + SIMPLES[c], int(v) if c != 'd' else v)
        elif c in 'so':
            e = v.encode('utf-8')
            self.b += struct.pack('<I', len(e)) + e + b'\0'
        elif c == 'g':
            e = v.encode('ascii')
            self.b += bytes([len(e)]) + e + b'\0'
        elif c == 'v':
            s, x = v
            self.un('g', s)
            self.un(s, x)
        elif c == '(':
            self.ecrit(t[1:-1], v)
        elif c == 'a':
            e = t[1:]
            place = len(self.b)
            self.b += b'\0\0\0\0'
            self.aligne(ALIGNE[e[0]])
            debut = len(self.b)
            if e[0] == '{':
                k, w = types(e[1:-1])
                for cle, val in v.items():
                    self.aligne(8)
                    self.un(k, cle)
                    self.un(w, val)
            else:
                for x in v:
                    self.un(e, x)
            struct.pack_into('<I', self.b, place, len(self.b) - debut)
        else:
            raise ValueError('type %r' % t)


class Lecteur:
    def __init__(self, data, pos=0):
        self.d, self.p = data, pos

    def aligne(self, a):
        self.p += (-self.p) % a

    def lit(self, sig):
        return [self.un(t) for t in types(sig)]

    def un(self, t):
        c = t[0]
        self.aligne(ALIGNE[c])
        if c in SIMPLES:
            f = '<' + SIMPLES[c]
            v = struct.unpack_from(f, self.d, self.p)[0]
            self.p += struct.calcsize(f)
            return bool(v) if c == 'b' else v
        if c in 'so':
            n = struct.unpack_from('<I', self.d, self.p)[0]
            v = bytes(self.d[self.p + 4:self.p + 4 + n]).decode('utf-8', 'replace')
            self.p += 4 + n + 1
            return v
        if c == 'g':
            n = self.d[self.p]
            v = bytes(self.d[self.p + 1:self.p + 1 + n]).decode('ascii')
            self.p += 1 + n + 1
            return v
        if c == 'v':
            s = self.un('g')
            return (s, self.un(s))
        if c == '(':
            return tuple(self.lit(t[1:-1]))
        if c == 'a':
            n = struct.unpack_from('<I', self.d, self.p)[0]
            self.p += 4
            e = t[1:]
            self.aligne(ALIGNE[e[0]])
            fin = self.p + n
            if fin > len(self.d):
                raise ValueError('tableau trop long')
            if e[0] == '{':
                k, w = types(e[1:-1])
                out = {}
                while self.p < fin:
                    self.aligne(8)
                    cle = self.un(k)
                    out[cle] = self.un(w)
                return out
            out = []
            while self.p < fin:
                out.append(self.un(e))
            return out
        raise ValueError('type %r' % t)


def message(typ, serie, champs, sig='', corps=(), drapeaux=0):
    c = Ecrivain().ecrit(sig, corps).b if sig else b''
    ch = dict(champs)
    if sig:
        ch[8] = sig
    h = Ecrivain()
    h.b += b'l' + bytes([typ, drapeaux, 1]) + struct.pack('<II', len(c), serie)
    h.un('a(yv)', [(k, (CHAMPS[k], ch[k])) for k in sorted(ch)])
    h.aligne(8)
    return bytes(h.b) + bytes(c)


def lit_message(tampon):
    """-> (message, octets lus) ou (None, 0) s'il n'est pas entier.
    message : dict(type, drapeaux, serie, champs, corps)."""
    if len(tampon) < 16:
        return None, 0
    if tampon[0:1] != b'l':
        raise ValueError('boutisme %r' % tampon[0:1])
    typ, drap = tampon[1], tampon[2]
    lc, serie, lf = struct.unpack_from('<III', tampon, 4)
    fin_entete = 16 + lf + (-(16 + lf)) % 8
    total = fin_entete + lc
    if lc > 1 << 26 or lf > 1 << 16:
        raise ValueError('message trop long')
    if len(tampon) < total:
        return None, 0
    champs = {k: v[1] for k, v in Lecteur(tampon, 12).un('a(yv)')}
    sig = champs.get(8, '')
    corps = Lecteur(bytes(tampon[fin_entete:total])).lit(sig) if sig else []
    return {'type': typ, 'drapeaux': drap, 'serie': serie, 'champs': champs, 'corps': corps}, total


# --- la connexion ----------------------------------------------------------------

def adresse_unix(adresse):
    """« unix:path=… » ou « unix:abstract=… » (la première qui convient)."""
    for a in adresse.split(';'):
        if not a.startswith('unix:'):
            continue
        cles = dict(x.split('=', 1) for x in a[5:].split(',') if '=' in x)
        if 'path' in cles:
            return cles['path']
        if 'abstract' in cles:
            return '\0' + cles['abstract']
    raise ValueError('adresse du bus %r' % adresse)


class Bus:
    """Une connexion au bus, bloquante le temps de l'authentification et du
    nom, puis non bloquante (lue dans la boucle de zmodemd)."""

    def __init__(self, adresse, delai=3.0):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.settimeout(delai)
        self.s.connect(adresse_unix(adresse))
        self.serie = 0
        self.tampon = bytearray()
        uid = str(os.geteuid()).encode().hex()
        self.s.sendall(b'\0AUTH EXTERNAL ' + uid.encode() + b'\r\n')
        r = self._ligne()
        if not r.startswith(b'OK '):
            raise OSError('authentification refusee')
        self.s.sendall(b'BEGIN\r\n')
        self.nom_unique = self.appelle('org.freedesktop.DBus', '/org/freedesktop/DBus',
                                       'org.freedesktop.DBus', 'Hello')[0]

    def _ligne(self):
        b = b''
        while not b.endswith(b'\r\n'):
            x = self.s.recv(1)
            if not x:
                raise OSError('bus ferme')
            b += x
        return b

    def fileno(self):
        return self.s.fileno()

    def envoie(self, typ, champs, sig='', corps=(), drapeaux=0):
        self.serie += 1
        self.s.sendall(message(typ, self.serie, champs, sig, corps, drapeaux))
        return self.serie

    def appelle(self, dest, chemin, iface, membre, sig='', corps=()):
        """Appel bloquant (seulement à la mise en route)."""
        n = self.envoie(APPEL_METHODE, {1: chemin, 2: iface, 3: membre, 6: dest}, sig, corps)
        while True:
            m = self._attend()
            if m['champs'].get(5) == n:
                if m['type'] == ERREUR:
                    raise ErreurDBus(m['champs'].get(4, '?'), str(m['corps'][:1]))
                return m['corps']

    def _attend(self):
        while True:
            m, n = lit_message(self.tampon)
            if m:
                del self.tampon[:n]
                return m
            x = self.s.recv(65536)
            if not x:
                raise OSError('bus ferme')
            self.tampon += x

    def lit(self):
        """Ce qui est arrivé (non bloquant) -> [messages] ; OSError si fermé."""
        try:
            x = self.s.recv(65536)
        except (BlockingIOError, socket.timeout):
            x = None
        if x == b'':
            raise OSError('bus ferme')
        if x:
            self.tampon += x
        out = []
        while True:
            m, n = lit_message(self.tampon)
            if not m:
                return out
            del self.tampon[:n]
            out.append(m)

    def ferme(self):
        try:
            self.s.close()
        except OSError:
            pass


# --- le service ----------------------------------------------------------------

INTROSPECTION = {
    RACINE: ('<interface name="%s"><method name="GetManagedObjects"><arg type="a{oa{sa{sv}}}" direction="out"/>'
             '</method><signal name="InterfacesAdded"><arg type="o"/><arg type="a{sa{sv}}"/></signal>'
             '<signal name="InterfacesRemoved"><arg type="o"/><arg type="as"/></signal></interface>' % I_OM),
    MODEM: ('<interface name="%s"><property name="State" type="i" access="read"/>'
            '<property name="SignalQuality" type="(ub)" access="read"/></interface>'
            '<interface name="%s"><property name="RegistrationState" type="u" access="read"/>'
            '<property name="OperatorName" type="s" access="read"/></interface>'
            '<interface name="%s"><property name="Calls" type="ao" access="read"/>'
            '<signal name="CallAdded"><arg type="o"/></signal><signal name="CallDeleted"><arg type="o"/></signal>'
            '</interface>' % (I_MODEM, I_3GPP, I_VOIX)),
    'appel': ('<interface name="%s"><method name="Accept"/><method name="Hangup"/>'
              '<method name="SendDtmf"><arg type="s" direction="in"/></method>'
              '<property name="State" type="i" access="read"/><property name="Direction" type="i" access="read"/>'
              '<property name="Number" type="s" access="read"/><property name="StateReason" type="u" access="read"/>'
              '<signal name="StateChanged"><arg type="i"/><arg type="i"/><arg type="u"/></signal></interface>'
              % I_APPEL),
}


class ModemManager:
    """Un service du Demon (en_ligne, hors_ligne, message, tour,
    carte_retiree) qui suit l'appel (Appels.change -> suit) et l'état du
    réseau, et le publie au bus. Toute erreur du bus est dite et coupe le
    service jusqu'à la reprise (30 s) : jamais l'appel ni le modem."""

    REPRISE = 30.0

    def __init__(self, d, adresse=None):
        self.d = d
        self.adresse = adresse or os.environ.get('DBUS_SYSTEM_BUS_ADDRESS') or BUS_SYSTEME
        self.bus = None
        self.n_appel = 0
        self.appel = None          # dict : chemin, etat, direction, numero
        self.modem_vu = None       # dernières propriétés du modem publiées
        self.connecte()

    # --- le bus
    def connecte(self):
        try:
            b = Bus(self.adresse)
            r = b.appelle('org.freedesktop.DBus', '/org/freedesktop/DBus', 'org.freedesktop.DBus',
                          'RequestName', 'su', (NOM, 4))[0]
            if r != 1:
                b.ferme()
                raise OSError('nom %s deja pris (reponse %d)' % (NOM, r))
            b.s.setblocking(False)
        except (OSError, ErreurDBus, ValueError) as e:
            self.d.journal('casque : service ModemManager pas offert (%s) ; nouvel essai dans %g s'
                           % (getattr(e, 'nom', None) or e, self.REPRISE))
            self.d.arme('mm-reprise', self.REPRISE, self.connecte)
            return
        self.bus = b
        self.d.veille(b.fileno(), self.lit)
        self.d.journal('casque : service ModemManager offert sur le bus (appels seulement, sans composer)')
        self.modem_vu = self.props_modem()

    def coupe(self, pourquoi):
        if self.bus is not None:
            self.d.oublie(self.bus.fileno())
            self.bus.ferme()
            self.bus = None
        self.d.journal('casque : bus perdu (%s) ; nouvel essai dans %g s' % (pourquoi, self.REPRISE))
        self.d.arme('mm-reprise', self.REPRISE, self.connecte)

    def signal(self, chemin, iface, membre, sig='', corps=()):
        if self.bus is None:
            return
        try:
            self.bus.envoie(SIGNAL, {1: chemin, 2: iface, 3: membre}, sig, corps)
        except OSError as e:
            self.coupe(e.strerror or str(e))

    def lit(self):
        if self.bus is None:
            return
        try:
            for m in self.bus.lit():
                if m['type'] == APPEL_METHODE:
                    self.repond(m)
        except (OSError, ValueError, struct.error, IndexError) as e:
            self.coupe(getattr(e, 'strerror', None) or type(e).__name__)

    def repond(self, m):
        c = m['champs']
        try:
            sig, corps = self.methode(c.get(1, ''), c.get(2, ''), c.get(3, ''), m['corps'])
            rep = (RETOUR, {5: m['serie'], 6: c.get(7, '')}, sig, corps)
        except ErreurDBus as e:
            rep = (ERREUR, {4: e.nom, 5: m['serie'], 6: c.get(7, '')}, 's', (e.texte,))
        if not m['drapeaux'] & SANS_REPONSE and self.bus is not None:
            try:
                self.bus.envoie(*rep)
            except OSError as e:
                self.coupe(e.strerror or str(e))

    # --- ce qui est publié
    def props_modem(self):
        e = self.d.etat
        if self.d.fd_ipc is None:
            st = MM_INCONNU
        elif e.sim in ('pin', 'puk'):
            st = MM_BLOQUE
        else:
            st = MM_ENREGISTRE if e.inscrit() else MM_CHERCHE
        reg = e.inscription()
        return {
            I_MODEM: {'State': ('i', st), 'SignalQuality': ('(ub)', (min(100, e.barres * 25), True))},
            I_3GPP: {'RegistrationState': ('u', REG_3GPP.get(reg, 4)),
                     'OperatorName': ('s', e.operateur_nom or '')},
            I_VOIX: {'Calls': ('ao', [self.appel['chemin']] if self.appel else [])},
        }

    def props_appel(self):
        a = self.appel
        return {'State': ('i', a['etat']), 'Direction': ('i', a['direction']),
                'Number': ('s', a['numero']), 'StateReason': ('u', 0)}

    def methode(self, chemin, iface, membre, args):
        if iface == I_PEER and membre == 'Ping':
            return '', ()
        if iface == I_INTRO and membre == 'Introspect':
            return 's', (self.introspection(chemin),)
        if chemin == RACINE:
            if iface in (I_OM, '') and membre == 'GetManagedObjects':
                return 'a{oa{sa{sv}}}', ({MODEM: self.props_modem()},)
            raise ErreurDBus('org.freedesktop.DBus.Error.UnknownMethod', membre)
        if chemin == MODEM:
            props = self.props_modem()
            if iface == I_PROPS:
                return self.proprietes(props, membre, args)
            if iface in (I_VOIX, '') and membre == 'ListCalls':
                return 'ao', (props[I_VOIX]['Calls'][1],)
            if iface in (I_VOIX, '') and membre == 'CreateCall':
                # un casque qui compose (ATD, AT+BLDN) : jamais
                self.d.journal('casque : un appareil a demande de composer un numero : refuse')
                raise ErreurDBus('org.freedesktop.ModemManager1.Error.Core.Unauthorized',
                                 'composer depuis un appareil Bluetooth est refuse')
            raise ErreurDBus('org.freedesktop.DBus.Error.UnknownMethod', membre)
        a = self.appel
        if a is not None and chemin == a['chemin']:
            if iface == I_PROPS:
                return self.proprietes({I_APPEL: self.props_appel()}, membre, args)
            if iface in (I_APPEL, ''):
                return self.action_appel(membre, args)
            raise ErreurDBus('org.freedesktop.DBus.Error.UnknownMethod', membre)
        if chemin in ('/', '/org', '/org/freedesktop', RACINE + '/Modem', RACINE + '/Call') and \
                iface in (I_INTRO, '') and membre == 'Introspect':
            return 's', (self.introspection(chemin),)
        raise ErreurDBus('org.freedesktop.DBus.Error.UnknownObject', 'objet inconnu : %s' % chemin)

    def proprietes(self, props, membre, args):
        if membre == 'GetAll' and len(args) == 1:
            if args[0] not in props:
                raise ErreurDBus('org.freedesktop.DBus.Error.UnknownInterface', args[0])
            return 'a{sv}', (props[args[0]],)
        if membre == 'Get' and len(args) == 2:
            p = props.get(args[0], {})
            if args[1] not in p:
                raise ErreurDBus('org.freedesktop.DBus.Error.UnknownProperty', args[1])
            return 'v', (p[args[1]],)
        if membre == 'Set':
            raise ErreurDBus('org.freedesktop.DBus.Error.PropertyReadOnly', 'lecture seule')
        raise ErreurDBus('org.freedesktop.DBus.Error.UnknownMethod', membre)

    def action_appel(self, membre, args):
        a, ap = self.appel, self.d.appels
        if membre == 'Accept':
            if a['etat'] != SONNE_ICI:
                raise ErreurDBus('org.freedesktop.ModemManager1.Error.Core.WrongState', 'pas un appel qui sonne')
            self.d.journal('casque : decroche')
            ap.repondre([])
            return '', ()
        if membre == 'Hangup':
            self.d.journal('casque : raccroche')
            ap.raccrocher([])
            return '', ()
        if membre == 'SendDtmf' and len(args) == 1:
            if a['etat'] != EN_COURS or not args[0] or len(args[0]) > 32:
                raise ErreurDBus('org.freedesktop.ModemManager1.Error.Core.WrongState', 'pas d appel en cours')
            for c in args[0]:
                if c in '0123456789*#':
                    ap.touche([c])
            return '', ()
        raise ErreurDBus('org.freedesktop.DBus.Error.UnknownMethod', membre)

    def introspection(self, chemin):
        x = INTROSPECTION.get(chemin) or (INTROSPECTION['appel'] if self.appel and chemin == self.appel['chemin']
                                          else '')
        # les enfants, un niveau à la fois (un nom de nœud n'a pas de « / »)
        enfants = {'/': ['org'], '/org': ['freedesktop'], '/org/freedesktop': ['ModemManager1'],
                   RACINE: ['Modem'] + (['Call'] if self.appel else []), RACINE + '/Modem': ['0'],
                   RACINE + '/Call': [self.appel['chemin'].rsplit('/', 1)[1]] if self.appel else []}.get(chemin, [])
        enfants = ''.join('<node name="%s"/>' % n for n in enfants)
        return ('<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN" '
                '"http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd"><node>%s%s</node>' % (x, enfants))

    # --- suivre l'appel et le réseau (boucle de zmodemd)
    def suit(self):
        """Appels.change : l'état de l'appel a changé."""
        e = self.d.etat
        nouveau = ETAT_APPEL.get(e.appel)
        a = self.appel
        if nouveau is None:
            if a is not None:
                self.signal(a['chemin'], I_APPEL, 'StateChanged', 'iiu', (a['etat'], FINI, 0))
                self.appel = None
                self.signal(MODEM, I_VOIX, 'CallDeleted', 'o', (a['chemin'],))
                self.proprietes_changees()
            return
        if a is None:
            self.n_appel += 1
            self.appel = {'chemin': APPEL + str(self.n_appel), 'etat': nouveau,
                          'direction': SORTANT if self.d.appels.sortant else ENTRANT, 'numero': e.numero or ''}
            # le numéro de l'appelant au casque (Q-B3 du shell 16) ; jamais au journal
            self.signal(MODEM, I_VOIX, 'CallAdded', 'o', (self.appel['chemin'],))
            self.proprietes_changees()
            return
        if e.numero and e.numero != a['numero']:
            # un appel entrant est annoncé (02:02) avant que la liste du modem
            # donne son numéro : publié dès qu'il est connu
            a['numero'] = e.numero
            self.signal(a['chemin'], I_PROPS, 'PropertiesChanged', 'sa{sv}as',
                        (I_APPEL, {'Number': ('s', a['numero'])}, []))
        if nouveau != a['etat']:
            ancien, a['etat'] = a['etat'], nouveau
            self.signal(a['chemin'], I_APPEL, 'StateChanged', 'iiu', (ancien, nouveau, 0))
            self.signal(a['chemin'], I_PROPS, 'PropertiesChanged', 'sa{sv}as',
                        (I_APPEL, {'State': ('i', nouveau)}, []))

    def proprietes_changees(self):
        p = self.props_modem()
        for iface, v in p.items():
            ancien = (self.modem_vu or {}).get(iface)
            change = {k: x for k, x in v.items() if not ancien or ancien.get(k) != x}
            if change:
                self.signal(MODEM, I_PROPS, 'PropertiesChanged', 'sa{sv}as', (iface, change, []))
        self.modem_vu = p

    # --- service du Demon
    def en_ligne(self):
        self.proprietes_changees()

    def hors_ligne(self):
        a = self.appel
        if a is not None:
            self.signal(a['chemin'], I_APPEL, 'StateChanged', 'iiu', (a['etat'], FINI, 0))
            self.appel = None
            self.signal(MODEM, I_VOIX, 'CallDeleted', 'o', (a['chemin'],))
        self.proprietes_changees()

    def message(self, m):
        pass

    def carte_retiree(self):
        pass

    def tour(self, now):
        if self.bus is not None:
            self.proprietes_changees()

    def arrete(self):
        if self.bus is not None:
            self.d.oublie(self.bus.fileno())
            self.bus.ferme()
            self.bus = None
