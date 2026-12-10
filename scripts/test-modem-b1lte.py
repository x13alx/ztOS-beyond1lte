#!/usr/bin/env python3
# test-modem-b1lte.py : la partie Python de scripts/test-modem-b1lte.sh (qui
# prépare tout et le lance). Écrit pour ztOS beyond1lte, 2026-12-04.
#
#   test-modem-b1lte.py RILD SOCK JOURNAL FAUXLOG RIL_DIR TMP ZTPHONE_IMEI
#
# RILD : rild-lite (correctifs du modem appliqués) compilé contre la fausse
# RIL, sa prise en SOCK ; sa sortie standard (le journal sur le téléphone)
# va dans JOURNAL ; la fausse RIL note les demandes dans FAUXLOG. RIL_DIR :
# modem/ril corrigé (zcell.py, zsms.py). TMP : dossier de travail.
# Aucun vrai identifiant : seulement des valeurs FAUX-… et des numéros de
# fiction. Rien n'est écrit hors de TMP. Sortie « OK|KO description », puis
# « == N OK, M KO ».
# Complété le 2026-12-04 (marche M8) : ZTPHONE_IMEI, la lecture de ztphone
# (0026) compilée par test-modem-b1lte.sh ; les fonctions « imei » de zcell
# (0004) extraites de zcell.py et branchées sur le vrai rild-lite (section 6).
import ast, contextlib, io, os, re, socket, stat, subprocess, sys, time

RILD, SOCK, JOURNAL, FAUXLOG, RIL_DIR, TMP, ZPH_IMEI = sys.argv[1:8]
ok = ko = 0

def check(desc, cond):
	global ok, ko
	if cond:
		ok += 1
		print('OK  ' + desc)
	else:
		ko += 1
		print('KO  ' + desc)

def has(x, s):	# en clair, ou en hexadécimal (rild-lite décode certaines réponses ainsi)
	h = x.encode().hex()
	return x in s or h in s.lower()

def connect():
	s = socket.socket(socket.AF_UNIX)
	for _ in range(100):
		try:
			s.connect(SOCK)
			return s
		except OSError:
			time.sleep(0.05)
	raise SystemExit('test-modem-b1lte.py : la prise de rild-lite ne vient pas')

def drain(s, wait=0.3):
	s.settimeout(wait)
	out = b''
	while True:
		try:
			chunk = s.recv(65536)
		except socket.timeout:
			return out.decode(errors='replace')
		if not chunk:
			return out.decode(errors='replace')
		out += chunk

# --- une PDU SMS-DELIVER de fiction (expéditeur +15550001, GSM 7 bits) ---
def pack7(text):
	bits = 0
	for i, c in enumerate(text):
		bits |= ord(c) << (7 * i)
	n = (len(text) * 7 + 7) // 8
	return bits.to_bytes(n, 'little')

def deliver(sender, text):
	digits = sender.lstrip('+')
	bcd = digits + ('F' if len(digits) % 2 else '')
	sw = ''.join(bcd[i + 1] + bcd[i] for i in range(0, len(bcd), 2))
	scts = '622140' + '00' * 4	# horodatage du centre SMS (2026-12-04, BCD inversé)
	return ('00' + '04' + '%02X' % len(digits) + '91' + sw + '00' + '00' + scts +
		'%02X' % len(text) + pack7(text).hex().upper())

SENDER, TEXT = '+15550001', 'Bonjour ztOS'
PDU = deliver(SENDER, TEXT)

# --- zsms : le vrai, sur la prise de l'essai, ses fichiers dans TMP ---
src = open(os.path.join(RIL_DIR, 'zsms.py')).read()
repl = {"'/dev/socket/zril'": repr(SOCK),
	"os.path.realpath('/var/lib/ztoscorenetworking')": repr(os.path.join(TMP, 'zrn')),
	"'/run/user/*/ztmetro.ctl'": repr(os.path.join(TMP, 'user', '*', 'ztmetro.ctl'))}
for a, b in repl.items():
	check('zsms : « %s » trouvé une fois (remplacé pour l\'essai)' % a, src.count(a) == 1)
	src = src.replace(a, b)
zsms_py = os.path.join(TMP, 'zsms-essai.py')
open(zsms_py, 'w').write(src)
inbox = os.path.join(TMP, 'inbox.txt')

# --- 6. (M8) « imei » : les fonctions de zcell corrigé, sur le vrai rild-lite ---
zsrc0 = open(os.path.join(RIL_DIR, 'zcell.py')).read()
IMEI_FN = ('session_ids', 'imei_ask', 'imei_answer', 'imei_give', 'imei_drop', 'imei_tick', 'imei_safe')
IMEI_VAR = ('USER_CONF', 'RUN_USER', 'IMEI_FILE', 'IMEI_WAIT', 'IMEI_KEEP', 'IMEI_VALUE', 'imei')
ANSWER = r"m = re.match(r'< (\d+) #\d+ e=(\d+) n=\d+ ?(.*)', line)"	# la boucle de zcell
zout = io.StringIO()	# tout ce que les fonctions de zcell écrivent (le journal, sur le téléphone)

def zcell_ns():
	body = [n for n in ast.parse(zsrc0).body if
		(isinstance(n, ast.FunctionDef) and n.name in IMEI_FN) or
		(isinstance(n, ast.Assign) and len(n.targets) == 1 and
		 isinstance(n.targets[0], ast.Name) and n.targets[0].id in IMEI_VAR)]
	ns = {'re': re, 'os': os, 'stat': stat}
	exec(compile(ast.Module(body=body, type_ignores=[]), 'zcell.py', 'exec'), ns)
	return ns, len(body)

def fl_now():
	return open(FAUXLOG).read().split('\n')[:-1] if os.path.exists(FAUXLOG) else []

def imei_essais(b):
	uid, gid = os.getuid(), os.getgid()
	ns, n = zcell_ns()
	check('zcell : les %d fonctions et %d valeurs de « imei » trouvées' % (len(IMEI_FN), len(IMEI_VAR)),
	      n == len(IMEI_FN) + len(IMEI_VAR))
	check('zcell : la boucle lit les réponses comme cet essai', ANSWER in zsrc0)
	if n != len(IMEI_FN) + len(IMEI_VAR):
		return
	line_re = re.compile(r'< (\d+) #\d+ e=(\d+) n=\d+ ?(.*)')
	conf = os.path.join(TMP, 'user-imei.conf')
	open(conf, 'w').write('ZTOS_USER=essai\nZTOS_UID=%d\nZTOS_GID=%d\n' % (uid, gid))
	run = os.path.join(TMP, 'run-user')
	home = os.path.join(run, str(uid))
	os.makedirs(home, mode=0o700)
	ns['USER_CONF'], ns['RUN_USER'] = conf, run
	F = os.path.join(home, 'ztphone-imei')
	zc = connect()	# la prise de zcell
	zc.settimeout(0.05)

	def z(f, *args):	# une fonction de zcell, sa sortie gardée
		with contextlib.redirect_stdout(zout):
			ns['imei_safe'](ns[f], *args)

	def answers(wait=1.5):	# la boucle de zcell, pour les réponses 38, 39, 98
		buf, end = b'', time.time() + wait
		while ns['imei']['asked'] and time.time() < end:
			try:
				chunk = zc.recv(8192)
			except socket.timeout:
				continue
			if not chunk:
				break
			buf += chunk
			while b'\n' in buf:
				line, buf = buf.split(b'\n', 1)
				m = line_re.match(line.decode(errors='replace'))
				if m and int(m.group(1)) in (38, 39, 98):
					z('imei_answer', zc.sendall, int(m.group(1)), m.group(2) == '0', m.group(3), time.time())

	def ask(twice=False):
		before = len(fl_now())
		z('imei_ask', zc.sendall, time.time())
		if twice:
			z('imei_ask', zc.sendall, time.time())
		answers()
		got = open(F).read() if os.path.lexists(F) and not os.path.islink(F) else None
		return got, fl_now()[before:]

	def ztphone(ms):	# la lecture de ztphone (0026), XDG_RUNTIME_DIR de la session
		env = dict(os.environ, XDG_RUNTIME_DIR=home)
		r = subprocess.run([ZPH_IMEI, 'take', str(ms)], env=env, capture_output=True, text=True, timeout=5)
		return r.stdout.splitlines() + ([] if r.returncode == 0 else ['code %d' % r.returncode])

	AFTER = 'after shown=[] line=[] note=[] asked=0'
	# 1. 98 répond ; une seconde demande pendant la première ne part pas
	got, ril = ask(twice=True)
	check('imei : 98 → « imei=FAUX-IMEI-98 », « imeisv=FAUX-SV-98 »', got == 'imei=FAUX-IMEI-98\nimeisv=FAUX-SV-98\n')
	check('imei : une seule demande à la fois (la RIL reçoit 98 une fois, ni 38 ni 39)', ril == ['98'])
	st = os.lstat(F) if os.path.lexists(F) else None
	check('imei : fichier ordinaire, 0600, à l\'utilisateur de la session',
	      st is not None and stat.S_ISREG(st.st_mode) and stat.S_IMODE(st.st_mode) == 0o600 and st.st_uid == uid)
	check('imei : aucun fichier temporaire laissé', sorted(os.listdir(home)) == ['ztphone-imei'])
	out = ztphone(100)
	check('ztphone : l\'IMEI affiché, ligne « IMEI, from the modem · SV … »', out[:1] ==
	      ['shown=[FAUX-IMEI-98] note=[IMEI, from the modem · SV FAUX-SV-98] asked=0 redraws=1 left=0'])
	check('ztphone : le fichier effacé dès sa lecture (avant la touche suivante)', out[:1] != [] and out[0].endswith(' left=0') and not os.path.lexists(F))
	check('ztphone : à la touche suivante, l\'IMEI oublié (page et mémoire)', out[1:] == [AFTER])
	# 2. 98 refusé (erreur 6) : 38 et 39
	open(FAUXLOG + '.sans98', 'w').close()
	got, ril = ask()
	os.unlink(FAUXLOG + '.sans98')
	check('imei : 98 refusé → 38 et 39 (« FAUX-IMEI-38 », « FAUX-IMEISV-39 »)',
	      got == 'imei=FAUX-IMEI-38\nimeisv=FAUX-IMEISV-39\n')
	check('imei : la RIL reçoit 98, puis 38 et 39', ril == ['98', '38', '39'])
	out = ztphone(100)
	check('ztphone : l\'IMEI de 38 affiché, SV de 39', out[:1] ==
	      ['shown=[FAUX-IMEI-38] note=[IMEI, from the modem · SV FAUX-IMEISV-39] asked=0 redraws=1 left=0'])
	# 3. modem éteint (erreur 1 partout) : réponse vide
	open(FAUXLOG + '.eteint', 'w').close()
	got, ril = ask()
	os.unlink(FAUXLOG + '.eteint')
	check('imei : modem éteint → « imei= » vide', got == 'imei=\nimeisv=\n')
	check('imei : modem éteint, la RIL reçoit 98, 38, 39 et rien d\'autre', ril == ['98', '38', '39'])
	out = ztphone(100)
	check('ztphone : « The modem gave no IMEI »', out[:1] == ['shown=[] note=[The modem gave no IMEI] asked=0 redraws=1 left=0'])
	# 4. sans réponse : vide après IMEI_WAIT ; effacé après IMEI_KEEP
	t0, W, K = 1000.0, ns['IMEI_WAIT'], ns['IMEI_KEEP']
	check('imei : attente 10 s, fichier gardé 60 s au plus', (W, K) == (10, 60))
	z('imei_ask', lambda _: None, t0)
	z('imei_tick', t0 + W - 1)
	check('imei : sans réponse, rien avant %d s' % W, not os.path.lexists(F))
	z('imei_tick', t0 + W)
	check('imei : sans réponse, « imei= » vide après %d s' % W, os.path.exists(F) and open(F).read() == 'imei=\nimeisv=\n')
	z('imei_tick', t0 + W + K - 1)
	check('imei : fichier pas pris, encore là avant %d s' % K, os.path.exists(F))
	z('imei_tick', t0 + W + K)
	check('imei : fichier pas pris, effacé par zcell après %d s' % K, not os.path.lexists(F))
	# 5. ztphone sans fichier : attend, puis « No answer from the modem » après 15 s
	check('ztphone : sans fichier, il attend encore à 100 ms', ztphone(100) ==
	      ['shown=[] note=[] asked=1 redraws=0 left=0', AFTER])
	check('ztphone : sans fichier, « No answer from the modem » après 15 s', ztphone(15002)[:1] ==
	      ['shown=[] note=[No answer from the modem] asked=0 redraws=1 left=0'])
	# 6. liens posés dans le dossier de la session : jamais suivis
	keep = os.path.join(TMP, 'a-garder')
	open(keep, 'w').write('rien')
	os.symlink(keep, F)
	os.symlink(keep, os.path.join(home, '.ztphone-imei.%d' % os.getpid()))
	got, _ = ask()
	check('imei : liens posés (fichier, fichier temporaire) : remplacés, jamais suivis',
	      got == 'imei=FAUX-IMEI-98\nimeisv=FAUX-SV-98\n' and open(keep).read() == 'rien' and
	      sorted(os.listdir(home)) == ['ztphone-imei'])
	z('imei_drop')
	check('imei : imei_drop (arrêt de zcell) efface le fichier', not os.path.lexists(F))
	open(keep, 'w').write('imei=FAUX-LIEN\n')
	os.symlink(keep, F)
	out = ztphone(100)
	check('ztphone : un lien à la place du fichier n\'est pas lu', out[:1] == ['shown=[] note=[] asked=1 redraws=0 left=1'])
	check('ztphone : le lien ôté à l\'oubli, sa cible intacte', not os.path.lexists(F) and open(keep).read() == 'imei=FAUX-LIEN\n')
	# 7. pas de dossier de session, ou un lien à sa place : rien d'écrit
	ns['RUN_USER'] = os.path.join(TMP, 'run-vide')
	os.makedirs(ns['RUN_USER'])
	got, _ = ask()
	check('imei : sans /run/user/<uid>, rien d\'écrit', os.listdir(ns['RUN_USER']) == [])
	os.symlink(home, os.path.join(ns['RUN_USER'], str(uid)))
	got, _ = ask()
	check('imei : /run/user/<uid> en lien, refusé (rien d\'écrit derrière)', os.listdir(home) == [])
	check('imei : un refus dit seulement « no session »',
	      zout.getvalue().count('imei: no session to give it to\n') == 2)
	zc.close()
	# 8. ce que zcell a écrit, ce que l'autre client a reçu
	zo = zout.getvalue()
	check('zcell : sortie sans aucune valeur FAUX- (%d lignes)' % len(zo.splitlines()), not has('FAUX-', zo))
	check('zcell : sortie, seulement les lignes fixes de « imei »', set(zo.splitlines()) <= {
		'imei: given to the session (an answer)', 'imei: given to the session (none)', 'imei: no session to give it to'})
	got_b = drain(b)
	check('autre client : rien de FAUX- pendant les demandes d\'IMEI', not has('FAUX-', got_b))
	check('autre client : voit seulement que 98 est demandé (« > 98 # »)', '> 98 #' in got_b)

journal = open(JOURNAL, 'w')
rild = subprocess.Popen([RILD, '--own-loop'], stdout=journal, stderr=subprocess.STDOUT)
try:
	a, b = connect(), connect()
	zsms = subprocess.Popen([sys.executable, zsms_py, inbox], stdout=subprocess.DEVNULL,
				stderr=open(os.path.join(TMP, 'zsms.err'), 'w'))
	time.sleep(0.4)
	for cmd in ('raw0 38', 'raw0 39', 'raw0 11', 'raw0 98', 'raw0 105', 'raw0 125', 'raw0 9',
		    'raw0 22', 'rawx 59 0801', 'raws 990 ' + PDU, 'raw0 991', 'raw0 992', 'raw0 993',
		    'dial *#06#', 'dial 12#3', 'dial *100#', 'dial +', 'dial +15550002',
		    'appeler 0123456789'):
		a.sendall((cmd + '\n').encode())
		time.sleep(0.05)
	# un client qui demande l'IMEI (réponse 300 ms plus tard) et s'en va
	c = connect()
	c.sendall(b'rawi 38 1\n')
	time.sleep(0.05)
	c.close()
	time.sleep(0.6)
	got_a, got_b = drain(a), drain(b)
	a.close()
	imei_essais(b)	# (M8, section 6)
	b.close()
finally:
	rild.terminate()
	rild.wait()
	journal.close()
# rild-lite parti, zsms doit finir seul (code 0) ; sinon il est arrêté ici
try:
	zsms_rc = zsms.wait(timeout=3)
except subprocess.TimeoutExpired:
	zsms.kill()
	zsms.wait()
	zsms_rc = 'arrêté par l\'essai'

jr = open(JOURNAL).read()
fl = open(FAUXLOG).read().split('\n') if os.path.exists(FAUXLOG) else []

# --- 1. le journal ---
secrets = ['FAUX-IMEI-38', 'FAUX-IMEISV-39', 'FAUX-IMSI-11', 'FAUX-IMEI-98', 'FAUX-SV-98', 'FAUX-ESN-98',
	   'FAUX-MEID-98', 'FAUX-AUTH-105', 'FAUX-AUTH-125', 'FAUX-NUMERO-9', 'FAUX-SERVICE-59',
	   'FAUX-USSD-1006', 'FAUX-OEM-11000', 'FAUX-INTERNE', 'FAUX-IMEI-38-TARD']
for x in secrets:
	check('journal : pas de %s (ni en hexadécimal)' % x, not has(x, jr))
check('journal : aucune valeur FAUX- du tout', not has('FAUX-', jr))
check('journal : pas la PDU du SMS', PDU not in jr and PDU.lower() not in jr)
check('journal : ni l\'expéditeur ni le texte du SMS', not has('15550001', jr) and not has('Bonjour', jr))
check('journal : ni *#06#, ni 12#3, ni le numéro composé', not any(has(x, jr) for x in
      ('*#06#', '12#3', '15550002', '0123456789')))
for r in (38, 39, 11, 98, 105, 125, 9, 59):
	check('journal : réponse %d écrite « [masqué] »' % r,
	      any(l.startswith('< %d #' % r) and l.endswith('[masqué]') for l in jr.splitlines()))
for u in (1003, 1006, 11000):
	check('journal : message %d écrit « ! %d n=… [masqué] » (numéro gardé pour zsleepd)' % (u, u),
	      any(l.startswith('! %d n=' % u) and l.endswith('[masqué]') for l in jr.splitlines()))
check('journal : réponse interne, sa longueur seulement', '< internal e=0 n=13' in jr.splitlines())
check('journal : opérateur (public) décodé', '[OPERATEUR-PUBLIC] [OP] [00101]' in jr)
check('journal : signal (public) écrit sans masque',
      any(l.startswith('! 1009 n=16 ') and not l.endswith('[masqué]') for l in jr.splitlines()))
check('journal : 1001 écrit (public)', '! 1001 n=0' in jr.splitlines())
check('journal : « ? dial: refused » quatre fois', jr.count('? dial: refused') == 4)
check('journal : « ? unknown command » sans le mot reçu', '? unknown command' in jr.splitlines())

# --- 2. les clients ---
for x in ('FAUX-IMEI-38', 'FAUX-IMEISV-39', 'FAUX-IMSI-11', 'FAUX-IMEI-98', 'FAUX-AUTH-105', 'FAUX-AUTH-125'):
	check('client qui demande : reçoit %s' % x, has(x, got_a))
	check('autre client : ne reçoit pas %s' % x, not has(x, got_b))
check('client parti : sa réponse tardive n\'est donnée à personne',
      not has('FAUX-IMEI-38-TARD', got_a) and not has('FAUX-IMEI-38-TARD', got_b))
check('journal : la réponse tardive masquée', any(l.startswith('< 38 #') and 'n=18 [masqué]' in l for l in jr.splitlines()))
check('les deux clients : liste des appels avec le numéro (zcell)', 'FAUX-NUMERO-9' in got_a and 'FAUX-NUMERO-9' in got_b)
check('autre client : la liste demandée par rild-lite lui-même (après 1001)',
      got_b.count('FAUX-NUMERO-9') >= 2)
check('les deux clients : le SMS (zsms)', PDU in got_a and PDU in got_b)
check('les deux clients : USSD, écran du mode service, message Samsung',
      all(has(x, got_a) and has(x, got_b) for x in ('FAUX-USSD-1006', 'FAUX-SERVICE-59', 'FAUX-OEM-11000')))
check('aucun client : la réponse interne', not has('FAUX-INTERNE', got_a) and not has('FAUX-INTERNE', got_b))

# --- 3. les appels vus par la fausse RIL ---
dials = [l for l in fl if l.startswith('10 ') or l == '10']
check('RIL : un seul DIAL (10), celui de +15550002', dials == ['10 +15550002'])
check('RIL : *#06# jamais reçu', not any('*#06#' in l for l in fl))

# --- 4. zsms ---
inb = open(inbox).read() if os.path.exists(inbox) else ''
check('zsms : le SMS dans la boîte (expéditeur et texte décodés)', ('%s: %s' % (SENDER, TEXT)) in inb)
log = os.path.join(TMP, 'zrn', 'sms', 'log')
check('zsms : le SMS pour Messages (SMS_LOG)', os.path.exists(log) and ('\t%s\t%s' % (SENDER, TEXT)) in open(log).read())
check('zsms : accusé SMS_ACKNOWLEDGE (37) reçu par la RIL', '37' in fl)
check('zsms : s\'arrête seul, code 0, quand rild-lite ferme la prise (%s)' % zsms_rc, zsms_rc == 0)
check('zsms : aucune erreur', open(os.path.join(TMP, 'zsms.err')).read() == '')

# --- 5. zcell : dialable et ctl_make, extraites du fichier corrigé ---
tree = ast.parse(open(os.path.join(RIL_DIR, 'zcell.py')).read())
fns = [n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name in ('dialable', 'ctl_make')]
check('zcell : dialable et ctl_make définies', len(fns) == 2)
if len(fns) == 2:	# (sans elles, rien de plus à essayer ici)
	ns = {'re': __import__('re'), 'os': os}
	exec(compile(ast.Module(body=fns, type_ignores=[]), 'zcell.py', 'exec'), ns)
	for n, want in (('*#06#', False), ('12#3', False), ('*100#', False), ('**21*0600#', False), ('', False),
			('+', False), ('+15550002', True), ('0123456789', True), ('1' * 30, True), ('1' * 31, False),
			('01 23', False), ('0123\n', False)):
		check('zcell : dialable(%r) = %s' % (n, want), ns['dialable'](n) is want)
	gid = os.getgid()
	conf = os.path.join(TMP, 'user.conf')
	open(conf, 'w').write('ZTOS_USER=essai\nZTOS_UID=%d\nZTOS_GID=%d\n' % (os.getuid(), gid))
	ctl = os.path.join(TMP, 'ztoscorenetworking.ctl')
	old = os.umask(0)
	try:
		ns['ctl_make'](ctl, conf)
	finally:
		os.umask(old)
	st = os.stat(ctl)
	check('zcell : le tube est un FIFO', stat.S_ISFIFO(st.st_mode))
	check('zcell : tube en 0620 (même avec umask 0)', stat.S_IMODE(st.st_mode) == 0o620)
	check('zcell : tube au groupe de user.conf (%d)' % gid, st.st_gid == gid)
zsrc = open(os.path.join(RIL_DIR, 'zcell.py')).read()
check('zcell : plus de 0o666 ni de chmod du tube', '0o666' not in zsrc and 'os.chmod(CTL' not in zsrc)
check('zcell : « call » passe par dialable', "if not dialable(number):" in zsrc)

# --- 6. zcell, correctif 0008 : le point d'accès d'après la carte (2026-12-07) ---
body7 = [n for n in tree.body if
	(isinstance(n, ast.FunctionDef) and n.name in ('sim_plmn_of', 'apn_of_operator')) or
	(isinstance(n, ast.Assign) and len(n.targets) == 1 and
	 isinstance(n.targets[0], ast.Name) and n.targets[0].id in ('APNS', 'sim'))]
check('0008 : APNS, sim, sim_plmn_of et apn_of_operator définies', len(body7) == 4)
if len(body7) == 4:
	ns7 = {'re': __import__('re'), 'now': {'plmn': ''}}
	exec(compile(ast.Module(body=body7, type_ignores=[]), 'zcell.py', 'exec'), ns7)
	faux = '20815' + '0' * 10	# la forme d'un IMSI, inventé
	for rest, want in ((' "%s"' % faux, '20815'), ('"%s"' % faux, '20815'), (' "FAUX-IMSI-11"', ''), ('', ''),
			(' "20815"', ''), (' "%s"' % (faux + '0000'), ''), (' [20815] [x]', ''), (' "%s" x' % faux, '')):
		check('0008 : sim_plmn_of(%d caractères) = %r' % (len(rest), want), ns7['sim_plmn_of'](rest) == want)
	apn = ns7['apn_of_operator']
	check('0008 : ni carte ni réseau connus : « internet », comme avant', apn()[0] == 'internet')
	ns7['now']['plmn'] = '20815'
	check('0008 : sans réponse de la carte, le réseau 20815 : « free »', apn() == ('free', '', '', 0))
	ns7['now']['plmn'] = '20801'
	check('0008 : sans réponse de la carte, un réseau hors table : « internet »', apn()[0] == 'internet')
	ns7['sim']['plmn'] = '20815'
	check('0008 : carte 20815 sur le réseau 20801 : « free »', apn()[0] == 'free')
	check('0008 : carte 20815, autre PLMN passé par l\'attachement : « free »', apn('43405')[0] == 'free')
	ns7['sim']['plmn'] = '43404'
	check('0008 : les entrées d\'origine restent (43404)', apn('20815')[0] == 'internet.beeline.uz')
pub = next((ast.get_source_segment(zsrc, n) for n in tree.body
	if isinstance(n, ast.FunctionDef) and n.name == 'publish'), '')
check('0008 : l\'état (publish) ne parle pas de la carte', pub != '' and "sim[" not in pub and 'imsi' not in pub.lower())
check('0008 : GET_IMSI demandé tant que la carte n\'a pas répondu', "if not sim['plmn']:" in zsrc and "b'raws 11 -\\n'" in zsrc)
check('0008 : la réponse 11 ne va qu\'à sim_answer, puis « continue »',
	re.search(r"if req == 11:[^\n]*\n\t+sim_answer\(ok, rest\)\n\t+continue\n", zsrc) is not None)
check('0008 : sim_answer ne dit que le type d\'une erreur', "print('sim: %s' % type(e).__name__, flush=True)" in zsrc)
check('0008 : aucune écriture du mot IMSI au journal', not re.search(r"print\([^\n]*(imsi|IMSI)", zsrc))

# --- 7. zcell, correctif 0009 : sélection du réseau (docs/materiel/contrat-reseau.md), type de réseau (2026-12-07) ---
F9 = ('nets_of', 'nets_text', 'nets_write', 'sel_command', 'sel_answer', 'sel_tick', 'net_mode')
V9 = ('NETS', 'SCAN_WAIT', 'SEL_EVERY', 'SEL_MODES', 'NET_STATES', 'NET_NAMES', 'sel', 'NET_TYPES', 'REG')
body9 = [n for n in tree.body if
	(isinstance(n, ast.FunctionDef) and n.name in F9) or
	(isinstance(n, ast.Assign) and len(n.targets) == 1 and
	 isinstance(n.targets[0], ast.Name) and n.targets[0].id in V9)]
check('0009 : les fonctions et les tables de la sélection du réseau définies', len(body9) == len(F9) + len(V9))
if len(body9) == len(F9) + len(V9):
	class FauxRil:
		def __init__(self):
			self.vu = []
		def sendall(self, b):
			self.vu.append(b.decode())
	ril, pubs = FauxRil(), []
	ns9 = {'re': re, 'os': os, 'time': time, 's': ril, 'due': 1e12, 'publish': lambda: pubs.append(1),
		'now': {'operator': '', 'plmn': '', 'bars': -1, 'voice': 0, 'data': 0, 'rat': 0},
		'call': {'state': ''}, 'attach': {'plmn': ''}, 'nettype': {'chosen': ''}}
	exec(compile(ast.Module(body=body9, type_ignores=[]), 'zcell.py', 'exec'), ns9)
	check('0009 : fichier des réseaux du contrat', ns9['NETS'] == '/run/ztoscorenetworking/networks' and ns9['SCAN_WAIT'] == 240)
	nets = ns9['NETS'] = os.path.join(TMP, 'run9', 'networks')
	lu = lambda: open(nets).read()
	sel, now9 = ns9['sel'], ns9['now']
	# type de réseau : « 3g » seulement par un choix
	check('0009 : réseau pas encore connu, rien de choisi : pas de type demandé', ns9['net_mode']() == '')
	now9['plmn'] = '20810'
	check('0009 : rien de choisi, tout réseau : « lte », type 9 (2G, 3G et 4G)',
		ns9['net_mode']() == 'lte' and ns9['NET_TYPES'] == {'lte': 9, '3g': 0})
	ns9['nettype']['chosen'] = '3g'
	check('0009 : « 3g » choisi (net 3g, un toucher) : type 0', ns9['net_mode']() == '3g')
	ns9['nettype']['chosen'] = ''
	now9['plmn'] = ''
	# le mode
	t0 = time.time()
	ns9['sel_tick'](t0)
	check('0009 : au premier tour, le mode est demandé (45) et le fichier dit « idle »', ril.vu == ['raw0 45\n'] and lu() == 'scan=idle\n')
	ns9['sel_tick'](t0 + 1)
	check('0009 : pas redemandé avant 30 s', ril.vu == ['raw0 45\n'])
	ns9['sel_answer'](45, True, '1')
	check('0009 : réponse 1 : manual, publié une fois', sel['mode'] == 'manual' and len(pubs) == 1)
	ns9['sel_answer'](45, True, '1'); ns9['sel_answer'](45, False, ''); ns9['sel_answer'](45, True, '7')
	check('0009 : même réponse, refus, valeur inconnue : rien ne change', sel['mode'] == 'manual' and len(pubs) == 1)
	ns9['sel_answer'](45, True, '0')
	check('0009 : réponse 0 : auto', sel['mode'] == 'auto' and len(pubs) == 2)
	# la recherche
	del ril.vu[:]
	ns9['sel_command']('plmn scan')
	check('0009 : « plmn scan » : 48 demandé, « recherche en cours » écrit tout de suite', ril.vu == ['raw0 48\n'] and lu() == 'scan=running\n')
	ns9['sel_command']('plmn scan')
	check('0009 : une recherche à la fois', ril.vu == ['raw0 48\n'])
	ns9['sel_answer'](48, True, '[SFR] [SFR] [20810] [current] [] [-] [20815] [available] [Orange F] [Orange] [20801] [forbidden]'
		' [-] [-] [20899] [unknown] [faux] [f] [abc] [available]')
	check('0009 : liste : nom de la RIL, sinon la table (Free), sinon le code ; pas de technologie ; code faux écarté',
		lu() == 'scan=done\nnet=20810\tSFR\t\tcurrent\nnet=20815\tFree\t\tavailable\nnet=20801\tOrange F\t\tforbidden\nnet=20899\t20899\t\tavailable\n')
	now9.update(plmn='20815', voice=1)
	ns9['sel_tick'](t0 + 2)
	check('0009 : inscrit sur 20815 : c\'est lui le réseau courant, l\'ancien redevient disponible',
		lu() == 'scan=done\nnet=20810\tSFR\t\tavailable\nnet=20815\tFree\t\tcurrent\nnet=20801\tOrange F\t\tforbidden\nnet=20899\t20899\t\tavailable\n')
	check('0009 : cinquième champ de la RIL : la technologie',
		ns9['nets_of']('[A] [a] [20815] [available] [LTE] [B] [b] [20801] [forbidden] [GSM]') ==
		[('20815', 'A', 'LTE', 'available'), ('20801', 'B', 'GSM', 'forbidden')])
	check('0009 : vingt chaînes : cinq par réseau reconnus à la place de l\'état',
		[x[2] for x in ns9['nets_of'](' '.join('[N%d] [n] [2080%d] [available] [LTE]' % (i, i) for i in range(4)))] == ['LTE'] * 4)
	check('0009 : réponse qui n\'est pas une liste (octets) : aucun réseau', ns9['nets_of']('00ff12') == [] and ns9['nets_of']('') == [])
	# le choix
	del ril.vu[:]
	for c in ('plmn manual 2080', 'plmn manual 20801 x', 'plmn manual 2080a', 'plmn manual', 'plmn', 'plmn radio on'):
		ns9['sel_command'](c)
	check('0009 : commande mal formée : rien n\'est envoyé', ril.vu == [])
	ns9['sel_command']('plmn manual 20801')
	ns9['sel_command']('plmn auto')
	check('0009 : « plmn manual 20801 » : 47 avec la chaîne ; « plmn auto » : 46', ril.vu == ['rawz 47 20801\n', 'raw0 46\n'])
	sel['due'] = t0 + 99
	ns9['sel_answer'](47, True, '')
	check('0009 : après 46 ou 47, le mode et l\'inscription sont relus sans attendre', sel['due'] == 0 and ns9['due'] < 1e12)
	# refus, appel, sans réponse
	ns9['sel_command']('plmn scan'); ns9['sel_answer'](48, False, '')
	check('0009 : recherche refusée : « failed »', lu() == 'scan=failed\n')
	ns9['call']['state'] = 'active'
	del ril.vu[:]
	ns9['sel_command']('plmn scan')
	check('0009 : pas de recherche pendant un appel (« failed », rien d\'envoyé)', ril.vu == [] and lu() == 'scan=failed\n')
	ns9['call']['state'] = ''
	ns9['sel_command']('plmn scan')
	sel['since'] = time.time() - 241
	ns9['sel_tick'](time.time())
	check('0009 : sans réponse après 240 s : « failed »', lu() == 'scan=failed\n' and sel['scan'] == 'failed')
	ns9['sel_answer'](48, True, '[SFR] [SFR] [20810] [current]')
	check('0009 : une réponse arrivée après l\'abandon est ignorée', lu() == 'scan=failed\n')
check('0009 : l\'état porte « selection= » seulement quand le modem a dit le mode',
	"if sel['mode']:" in pub and "text += 'selection=%s\\n' % sel['mode']" in pub)
check('0009 : les réponses 45 à 48 ne vont qu\'à sel_answer ; « plmn … » qu\'à sel_command',
	re.search(r"if req in \(45, 46, 47, 48\):[^\n]*\n\t+data_safe\(sel_answer, req, ok, rest\)\n\t+continue\n", zsrc) is not None and
	re.search(r"elif cmd\.startswith\('plmn '\):[^\n]*\n\t+data_safe\(sel_command, cmd\)\n", zsrc) is not None)
check('0009 : le fichier des réseaux effacé à l\'arrêt', 'for f in (STATUS, CTL, NETS):' in zsrc)
check('0009 : la radio n\'est pas mise en service ici (aucune demande 23)', not re.search(r"raw[0isxz] 23\b", zsrc))
check('0009 : plus de « 3g » par défaut hors LTE_BY_DEFAULT', "else '3g'" not in zsrc and "return 'lte' if plmn else ''" in zsrc)

# --- 8. zcell, correctif 0010 : nom de l'opérateur, présence de la carte (2026-12-07) ---
body10 = [n for n in tree.body if
	(isinstance(n, ast.FunctionDef) and n.name in ('operator_name', 'card_of', 'card_answer')) or
	(isinstance(n, ast.Assign) and len(n.targets) == 1 and
	 isinstance(n.targets[0], ast.Name) and n.targets[0].id in ('NET_NAMES', 'sim'))]
check('0010 : operator_name, card_of, card_answer, NET_NAMES et sim définies', len(body10) == 5)
if len(body10) == 5:
	pubs10 = []
	ns10 = {'re': re, 'publish': lambda: pubs10.append(1), 'print': lambda *a, **k: None}
	exec(compile(ast.Module(body=body10, type_ignores=[]), 'zcell.py', 'exec'), ns10)
	nom = ns10['operator_name']
	for names, plmn, want in ((['Free Mobile', 'Free', '20815'], '20815', 'Free Mobile'), (['', 'Free', '20815'], '20815', 'Free'),
			(['-', '-', '20815'], '20815', 'Free'), (['20815', '20815', '20815'], '20815', 'Free'),
			(['', '', '20899'], '20899', '20899'), (['-', '-', '-'], '', ''), ([], '', '')):
		check('0010 : operator_name(%r) = %r' % (names, want), nom(names, plmn) == want)
	carte = ns10['card_of']
	for rest, want in (('01000000' + '00' * 40, 'ready'), ('00000000' + '00' * 40, 'absent'), ('02000000ff', 'error'),
			('1 0 0 01000000', 'ready'), ('0 0 0 00000000', 'absent'), ('09000000', ''), ('', ''), ('[x] [y]', '')):
		check('0010 : card_of(%r) = %r' % (rest[:14], want), carte(rest) == want)
	ns10['card_answer'](False, '00000000')
	check('0010 : réponse refusée : la carte reste « ready », rien de publié', 'card' not in ns10['sim'] and not pubs10)
	ns10['card_answer'](True, '01000000')
	check('0010 : carte présente, comme avant : rien de publié', not pubs10)
	ns10['card_answer'](True, '00000000'); ns10['card_answer'](True, '00000000')
	check('0010 : carte absente : publié une fois', ns10['sim'].get('card') == 'absent' and len(pubs10) == 1)
check('0010 : l\'état dit la carte (« ready » tant que la RIL n\'a rien dit)',
	"'sim=%s\\noperator=%s" in pub and "sim.get('card', 'ready')" in pub)
check('0010 : GET_SIM_STATUS (1) demandé avec les questions périodiques ; sa réponse ne va qu\'à card_answer',
	"raw0 21\\nraw0 1\\n" in zsrc and
	re.search(r"if req == 1:[^\n]*\n\t+data_safe\(card_answer, ok, rest\)\n\t+continue\n", zsrc) is not None)
check('0010 : le nom publié passe par operator_name', "now['operator'] = operator_name(names, plmn)" in zsrc)

print('== %d OK, %d KO' % (ok, ko))
sys.exit(1 if ko else 0)
