import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb, compute;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:android_id/android_id.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:local_auth/local_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

// ====== DA MODIFICARE ======
const supabaseUrl = 'https://ylwfnrnwtreoxxrpsvpp.supabase.co';
const supabaseKey = 'sb_publishable_eg9RWDF7wif54LDYnxQnKQ_0ExtVxHo';
const promoText = 'AHT the best 2026  |  Scrivi, parla, ricorda.'; // la tua "pubblicità" in basso
// ===========================

const appTitle = 'NOTE-APP by AHT the best 2026';
const navy = Color(0xFF14213D);
const noteColors = [
  Color(0xFFFFE27A), Color(0xFFFFB38A), Color(0xFFF7A8C4),
  Color(0xFF9CCBF5), Color(0xFFA9DDA9), Color(0xFFD1B3E8),
];
const colorNames = ['Giallo', 'Arancio', 'Rosa', 'Azzurro', 'Verde', 'Viola'];
const trashMax = 200; // note massime nel cestino: oltre, le piu' vecchie si cancellano da sole

const sounds = <String, String>{
  'campana3': 'Campana x3 (predefinito)',
  'campanellino': 'Campanellino',
  'carillon': 'Carillon',
  'beep': 'Beep',
  'telefono': 'Suono del telefono',
};
String soundKey = 'campana3';
bool vibrate = true;
String deviceId = '';
final notif = FlutterLocalNotificationsPlugin();

// ====== BLOCCO APP (password + impronta) ======
const secure = FlutterSecureStorage();
final localAuth = LocalAuthentication();
String? appPin; // null = blocco disattivato
bool useFinger = true; // usa l'impronta se disponibile
bool bioOk = false; // il telefono ha un'impronta registrata
bool authing = false; // true mentre e' aperta la finestra dell'impronta
final lockedNotifier = ValueNotifier<bool>(false);
const lockGraceSeconds = 15; // sotto questi secondi in background non richiede la password
SupabaseClient get db => Supabase.instance.client;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) {
    deviceId = 'web';
  } else {
    try {
      deviceId = (await const AndroidId().getId()) ?? 'unknown';
    } catch (_) {
      deviceId = 'unknown';
    }
  }
  try {
    final pr = await SharedPreferences.getInstance();
    soundKey = pr.getString('sound') ?? 'campana3';
    vibrate = pr.getBool('vibrate') ?? true;
    useFinger = pr.getBool('finger') ?? true;
  } catch (_) {}
  try {
    appPin = await secure.read(key: 'app_pin');
    if (appPin != null && appPin!.length != 6) appPin = null;
  } catch (_) {}
  try {
    bioOk = await localAuth.canCheckBiometrics &&
        (await localAuth.getAvailableBiometrics()).isNotEmpty;
  } catch (_) {}
  lockedNotifier.value = appPin != null;
  tzdata.initializeTimeZones();
  if (!kIsWeb) {
    await notif.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher')));
    final a = notif.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await a?.requestNotificationsPermission();
    await a?.requestExactAlarmsPermission();
  }
  await Supabase.initialize(
      url: supabaseUrl, anonKey: supabaseKey, headers: {'x-device-id': deviceId});
  runApp(const NoteApp());
}

int nid(String key) => key.hashCode & 0x7fffffff;

NotificationDetails notifDetails([String? k]) {
  final key = k ?? soundKey;
  return NotificationDetails(
      android: AndroidNotificationDetails(
          'rem3_${key}_${vibrate ? 'v' : 'n'}',
          'Promemoria (${sounds[key]})${vibrate ? ' + vibrazione' : ''}',
          importance: Importance.max,
          priority: Priority.high,
          enableVibration: vibrate,
          vibrationPattern: vibrate ? Int64List.fromList([0, 500, 250, 500, 250, 500, 250, 500, 250, 500]) : null,
          playSound: true,
          sound: key == 'telefono' ? null : RawResourceAndroidNotificationSound(key)));
}

Future<void> setSound(String k) async {
  soundKey = k;
  try {
    await (await SharedPreferences.getInstance()).setString('sound', k);
  } catch (_) {}
}

Future<void> setVibrate(bool v) async {
  vibrate = v;
  try {
    await (await SharedPreferences.getInstance()).setBool('vibrate', v);
  } catch (_) {}
}

Future<void> setFinger(bool v) async {
  useFinger = v;
  try {
    await (await SharedPreferences.getInstance()).setBool('finger', v);
  } catch (_) {}
}

// Tiene lo schermo acceso mentre la dettatura e' attiva (on = true) e lo rilascia dopo (on = false).
void keepAwake(bool on) {
  try {
    if (on) {
      WakelockPlus.enable().catchError((_) {});
    } else {
      WakelockPlus.disable().catchError((_) {});
    }
  } catch (_) {}
}

Future<bool> bioAuth() async {
  try {
    return await localAuth.authenticate(
        localizedReason: 'Sblocca NOTE-APP',
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true));
  } catch (_) {
    return false;
  }
}

// Chiede una password di 6 caratteri (lettere e numeri). Ritorna null se annulla.
Future<String?> askPin(BuildContext c, String title) async {
  final ctl = TextEditingController();
  String? err;
  return showDialog<String>(
    context: c,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(title),
        content: TextField(
            controller: ctl,
            autofocus: true,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
              LengthLimitingTextInputFormatter(6),
            ],
            decoration: InputDecoration(
                labelText: 'Password (6 caratteri)',
                border: const OutlineInputBorder(),
                errorText: err)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
          TextButton(
              onPressed: () {
                if (ctl.text.length != 6) {
                  setS(() => err = 'Servono esattamente 6 caratteri.');
                  return;
                }
                Navigator.pop(ctx, ctl.text);
              },
              child: const Text('OK')),
        ],
      ),
    ),
  );
}

// Chiede un testo nascosto (per esempio la password di cifratura). Ritorna null se annulla.
Future<String?> askText(BuildContext c, String title, String label) async {
  final ctl = TextEditingController();
  return showDialog<String>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
          controller: ctl,
          autofocus: true,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annulla')),
        TextButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('OK')),
      ],
    ),
  );
}

// Finestra di conferma: ritorna true solo se l'utente conferma.
Future<bool> confirmDlg(BuildContext c, String title, String text, String yes) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
      ],
    ),
  );
  return r == true;
}

Future<void> enableLock(BuildContext c) async {
  final p1 = await askPin(c, 'Scegli la password di accesso');
  if (p1 == null || !c.mounted) return;
  final p2 = await askPin(c, 'Ripeti la password');
  if (p2 == null || !c.mounted) return;
  if (p1 != p2) {
    toast(c, 'Le due password non coincidono. Riprova.');
    return;
  }
  try {
    await secure.write(key: 'app_pin', value: p1);
    appPin = p1;
  } catch (e) {
    if (c.mounted) toast(c, 'Impossibile salvare la password: $e');
  }
}

Future<void> disableLock(BuildContext c) async {
  final p = await askPin(c, 'Inserisci la password attuale');
  if (p == null || !c.mounted) return;
  if (p != appPin) {
    toast(c, 'Password sbagliata: il blocco resta attivo.');
    return;
  }
  try {
    await secure.delete(key: 'app_pin');
  } catch (_) {}
  appPin = null;
}

Future<void> previewSound(String k) async {
  if (kIsWeb) return;
  try {
    await notif.show(999001, 'Prova suono', sounds[k] ?? '', notifDetails(k));
  } catch (_) {}
}

// Ritorna null se tutto ok, altrimenti il testo del problema.
Future<String?> schedule(String key, String title, DateTime when,
    {String? text, bool ask = true}) async {
  if (when.isBefore(DateTime.now())) return null;
  if (kIsWeb) {
    return ask
        ? 'I promemoria con suono non sono disponibili nella versione web: usa l\'app Android.'
        : null;
  }
  final a = notif.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  try {
    if (await a?.areNotificationsEnabled() == false) {
      if (!ask) return 'Notifiche disattivate';
      await a?.requestNotificationsPermission();
      if (await a?.areNotificationsEnabled() == false) {
        return 'Le notifiche sono disattivate per NOTE-APP: attivale dalle impostazioni del telefono.';
      }
    }
  } catch (_) {}
  var exact = true;
  try {
    exact = (await a?.canScheduleExactNotifications()) ?? true;
    if (!exact && ask) await a?.requestExactAlarmsPermission();
  } catch (_) {}
  final t = (text ?? '').trim();
  try {
    await notif.zonedSchedule(
      nid(key),
      title.isEmpty ? 'Promemoria' : title,
      t.isEmpty ? appTitle : (t.length > 120 ? t.substring(0, 120) : t),
      tz.TZDateTime.from(when, tz.UTC),
      notifDetails(),
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  } catch (e) {
    return 'Promemoria non programmato: $e';
  }
  return exact
      ? null
      : 'Promemoria salvato, ma Android non consente sveglie precise: attiva "Sveglie e promemoria" per NOTE-APP nelle impostazioni, altrimenti puo\' arrivare in ritardo.';
}

// true se 'b' e' la continuazione/revisione di 'a' (stessa frase); false se e' una frase nuova.
bool sameUtterance(String a, String b) {
  final x = a.toLowerCase(), y = b.toLowerCase();
  final m = x.length < y.length ? x.length : y.length;
  if (m == 0) return true;
  var i = 0;
  while (i < m && x[i] == y[i]) {
    i++;
  }
  return i >= m * 0.6;
}

String snippet(String t, String q) {
  if (q.isEmpty) return t;
  final i = t.toLowerCase().indexOf(q);
  return (i < 40) ? t : '…${t.substring(i - 30)}';
}

Widget hl(String text, String q, TextStyle st, {int? maxLines}) {
  if (q.isEmpty) return Text(text, style: st, maxLines: maxLines, overflow: TextOverflow.fade);
  final lower = text.toLowerCase();
  final spans = <TextSpan>[];
  var start = 0;
  while (true) {
    final i = lower.indexOf(q, start);
    if (i < 0) {
      spans.add(TextSpan(text: text.substring(start)));
      break;
    }
    if (i > start) spans.add(TextSpan(text: text.substring(start, i)));
    spans.add(TextSpan(
        text: text.substring(i, i + q.length),
        style: const TextStyle(backgroundColor: Colors.white, fontWeight: FontWeight.w900)));
    start = i + q.length;
  }
  return RichText(
      maxLines: maxLines,
      overflow: TextOverflow.fade,
      text: TextSpan(style: st, children: spans));
}

// ---- date e ore ----
DateTime? dt(dynamic v) {
  if (v == null) return null;
  try {
    return DateTime.parse(v.toString()).toLocal();
  } catch (_) {
    return null;
  }
}

String fmtDT(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class NoteApp extends StatelessWidget {
  const NoteApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'NOTE-APP',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: navy),
          scaffoldBackgroundColor: const Color(0xFFF6F3EC),
        ),
        builder: (context, child) => AppLock(child: child ?? const SizedBox()),
        home: StreamBuilder<AuthState>(
          stream: db.auth.onAuthStateChange,
          builder: (_, __) =>
              db.auth.currentSession == null ? const LoginPage() : const DeviceGate(),
        ),
      );
}

// ---------------- BLOCCO APP ----------------
class AppLock extends StatefulWidget {
  final Widget child;
  const AppLock({super.key, required this.child});
  @override
  State<AppLock> createState() => _AppLockState();
}

class _AppLockState extends State<AppLock> with WidgetsBindingObserver {
  DateTime? left;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (authing) return;
    if (state == AppLifecycleState.paused) {
      left = DateTime.now();
    } else if (state == AppLifecycleState.resumed && left != null) {
      final secs = DateTime.now().difference(left!).inSeconds;
      left = null;
      if (appPin != null && secs >= lockGraceSeconds) {
        FocusManager.instance.primaryFocus?.unfocus();
        lockedNotifier.value = true;
      }
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: lockedNotifier,
        builder: (_, locked, __) => Stack(children: [
          Positioned.fill(child: widget.child),
          if (locked)
            Positioned.fill(
                child: Overlay(initialEntries: [OverlayEntry(builder: (_) => const LockPage())])),
        ]),
      );
}

class LockPage extends StatefulWidget {
  const LockPage({super.key});
  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> {
  final pass = TextEditingController();
  String? err;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (useFinger && bioOk) finger();
    });
  }

  Future<void> finger() async {
    authing = true;
    final ok = await bioAuth();
    authing = false;
    if (ok) lockedNotifier.value = false;
  }

  void check() {
    if (pass.text == appPin) {
      lockedNotifier.value = false;
    } else {
      setState(() => err = 'Password sbagliata.');
      pass.clear();
    }
  }

  Future<void> forgot() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Password dimenticata?'),
        content: const Text(
            'Esci dall\'account e togli il blocco. Poi rientri con email e password dell\'account: le tue note restano al sicuro.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Esci e togli blocco')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await secure.delete(key: 'app_pin');
    } catch (_) {}
    appPin = null;
    lockedNotifier.value = false;
    try {
      await logout();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: header(),
        bottomNavigationBar: promoBar(),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          const SizedBox(height: 24),
          const Icon(Icons.lock, size: 48, color: navy),
          const SizedBox(height: 12),
          Text(
              useFinger && bioOk
                  ? 'Inserisci la password di accesso oppure usa l\'impronta digitale'
                  : 'Inserisci la password di accesso',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 20),
          TextField(
              controller: pass,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                LengthLimitingTextInputFormatter(6),
              ],
              onChanged: (v) {
                if (err != null) setState(() => err = null);
                if (v.length == 6) check();
              },
              onSubmitted: (_) => check(),
              decoration: InputDecoration(
                  labelText: 'Password (6 caratteri)',
                  border: const OutlineInputBorder(),
                  errorText: err)),
          const SizedBox(height: 16),
          FilledButton(onPressed: check, child: const Text('Sblocca')),
          if (useFinger && bioOk)
            OutlinedButton.icon(
                icon: const Icon(Icons.fingerprint),
                label: const Text('Usa impronta digitale'),
                onPressed: finger),
          TextButton(onPressed: forgot, child: const Text('Password dimenticata?')),
        ]),
      );
}

// Intestazione fissa e banner pubblicitario: usati da TUTTE le schermate
PreferredSizeWidget header([List<Widget>? actions]) => AppBar(
      backgroundColor: navy,
      foregroundColor: Colors.white,
      title: const FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(appTitle,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17, letterSpacing: .3))),
      actions: actions,
    );

Widget promoBar() => Container(
      height: 34,
      width: double.infinity,
      color: const Color(0xFFFFD54A),
      alignment: Alignment.center,
      child: const Text(promoText,
          style: TextStyle(color: navy, fontWeight: FontWeight.w700, fontSize: 13)),
    );

void toast(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 7)));

class UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue o, TextEditingValue n) =>
      n.copyWith(text: n.text.toUpperCase());
}

// ---------------- LOGIN ----------------
// Riquadro "serve il codice di attivazione": l'email di contatto si cambia da Supabase
// (tabella app_settings, chiave contact_email), come per PayPal.
class ContactBox extends StatefulWidget {
  final bool intro;
  const ContactBox({super.key, this.intro = true});
  @override
  State<ContactBox> createState() => _ContactBoxState();
}

class _ContactBoxState extends State<ContactBox> {
  String mail = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await db.from('app_settings').select().eq('key', 'contact_email').maybeSingle();
      if (r != null && mounted) setState(() => mail = (r['value'] ?? '').toString().trim());
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: const Color(0xFFFFF8DC),
            border: Border.all(color: const Color(0xFFE6D58A)),
            borderRadius: BorderRadius.circular(8)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.intro) ...[
            const Text('NOTE-APP richiede un codice di attivazione, che ti viene chiesto dopo il primo accesso.'),
            const SizedBox(height: 6),
          ],
          if (mail.isEmpty)
            const Text('Se non ce l\'hai, chiedilo a chi ti ha invitato.')
          else ...[
            const Text('Se non ce l\'hai, scrivimi a questa email:'),
            SelectableText(mail, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            TextButton.icon(
                icon: const Icon(Icons.copy, size: 16),
                label: const Text('Copia email'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: mail));
                  toast(context, 'Email copiata.');
                }),
          ],
        ]),
      );
}

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController(), pass = TextEditingController();
  bool busy = false;

  Future<void> go(bool signup) async {
    setState(() => busy = true);
    try {
      if (signup) {
        await db.auth.signUp(email: email.text.trim(), password: pass.text);
        if (db.auth.currentSession == null && mounted) {
          toast(context, 'Account creato. Conferma l\'email se richiesto, poi accedi.');
        }
      } else {
        await db.auth.signInWithPassword(email: email.text.trim(), password: pass.text);
      }
    } on AuthException catch (e) {
      if (mounted) toast(context, e.message);
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: header(),
        bottomNavigationBar: promoBar(),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          const SizedBox(height: 24),
          const Text('Accedi per ritrovare le tue note',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 20),
          TextField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
              controller: pass,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder())),
          const SizedBox(height: 20),
          FilledButton(onPressed: busy ? null : () => go(false), child: const Text('Accedi')),
          TextButton(onPressed: busy ? null : () => go(true), child: const Text('Crea account')),
          const SizedBox(height: 24),
          const ContactBox(),
        ]),
      );
}

// ------------- CODICE ATTIVAZIONE -------------
// ---------------- CIFRATURA END-TO-END ----------------
// Titolo, testo e sezioni delle note si cifrano SUL DISPOSITIVO (AES-256-GCM).
// Supabase vede solo dati illeggibili. La chiave delle note (dek) e' protetta
// dalla password di cifratura e dal codice di recupero, che non lasciano mai il dispositivo.
// Modalita': 'enc' = tutte le note cifrate, 'some' = cifra l'utente nota per nota
// (lucchetto nell'editor), 'plain' = note non cifrate.
final aes = AesGcm.with256bits();
SecretKey? dek;
String cryptoMode = 'enc';
const kdfIters = 300000;
const recIters = 20000;
const recAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

// Le tre modalita' (codice, titolo, spiegazione)
const modeOptions = <List<String>>[
  ['enc', 'Tutte le note cifrate', 'Ogni nota viene cifrata sul tuo dispositivo.'],
  ['some', 'Scelgo io nota per nota', 'Nell\'editor di ogni nota c\'è un lucchetto: lo accendi solo per le note da proteggere.'],
  ['plain', 'Nessuna nota cifrata', 'Le note sono leggibili da chi ha accesso al server.'],
];
String modeTitle() => cryptoMode == 'enc'
    ? 'Note cifrate'
    : cryptoMode == 'some'
        ? 'Cifratura a scelta'
        : 'Note non cifrate';
String modeSub() => cryptoMode == 'enc'
    ? 'Tutte le note sono cifrate: solo tu puoi leggerle.'
    : cryptoMode == 'some'
        ? 'Cifri tu le note una per una (lucchetto nell\'editor).'
        : 'Chi ha accesso al server può leggerle.';
IconData modeIcon() => cryptoMode == 'enc'
    ? Icons.lock
    : cryptoMode == 'some'
        ? Icons.enhanced_encryption
        : Icons.lock_open;

String b64(List<int> b) => base64Encode(b);
List<int> unb64(String s) => base64Decode(s);
String fmtCode(String c) => [for (var i = 0; i < c.length; i += 5) c.substring(i, i + 5)].join('-');
String normCode(String c) => c.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

Future<List<int>> _kdf(List<dynamic> a) async {
  final k = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: a[2] as int, bits: 256)
      .deriveKeyFromPassword(password: a[0] as String, nonce: List<int>.from(a[1] as List));
  return k.extractBytes();
}

Future<SecretKey> deriveKek(String pass, List<int> salt, int iters) async {
  final args = <dynamic>[pass, salt, iters];
  final bytes = kIsWeb ? await _kdf(args) : await compute(_kdf, args);
  return SecretKey(bytes);
}

Future<String> sealBytes(SecretKey k, List<int> data) async {
  final box = await aes.encrypt(data, secretKey: k);
  return b64(box.concatenation());
}

Future<List<int>> openBytes(SecretKey k, String s) async {
  final box = SecretBox.fromConcatenation(unb64(s), nonceLength: 12, macLength: 16);
  return aes.decrypt(box, secretKey: k);
}

String? _uid() => db.auth.currentUser?.id;

Future<void> cacheDek(SecretKey k) async {
  dek = k;
  try {
    await secure.write(key: 'dek_${_uid()}', value: b64(await k.extractBytes()));
  } catch (_) {}
}

Future<bool> loadCachedDek() async {
  try {
    final v = await secure.read(key: 'dek_${_uid()}');
    if (v == null) return false;
    dek = SecretKey(unb64(v));
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> logout() async {
  try {
    await secure.delete(key: 'dek_${_uid()}');
  } catch (_) {}
  dek = null;
  await db.auth.signOut();
}

// enc = true: cifra titolo, testo e sezioni. enc = false: la nota resta in chiaro.
Future<Map<String, dynamic>> encRow(Map<String, dynamic> d, bool enc) async {
  if (!enc) return d;
  if (dek == null) throw 'chiave di cifratura mancante';
  final payload = jsonEncode({'title': d['title'], 'body': d['body'], 'sections': d['sections']});
  final box = await aes.encrypt(utf8.encode(payload), secretKey: dek!);
  return {...d, 'title': '', 'body': 'enc1:${b64(box.concatenation())}', 'sections': <dynamic>[]};
}

// Se la nota e' cifrata e si legge, aggiunge '_enc': true (serve per il lucchetto).
Future<Map<String, dynamic>> decRow(Map<String, dynamic> r) async {
  final body = (r['body'] ?? '').toString();
  if (!body.startsWith('enc1:')) return r;
  try {
    final box = SecretBox.fromConcatenation(unb64(body.substring(5)), nonceLength: 12, macLength: 16);
    final p = jsonDecode(utf8.decode(await aes.decrypt(box, secretKey: dek!)));
    return {...r, 'title': p['title'] ?? '', 'body': p['body'] ?? '', 'sections': p['sections'], '_enc': true};
  } catch (_) {
    return {...r, 'title': 'Nota non leggibile', 'body': '', 'sections': <dynamic>[], '_locked': true};
  }
}

// Salva la modalita' scelta (la riga in user_keys esiste gia' in tutti i casi in cui si arriva qui).
Future<void> saveMode(String m) async {
  await db.from('user_keys').update({'mode': m}).eq('user_id', db.auth.currentUser!.id);
  cryptoMode = m;
}

// Rilegge la modalita' dal server (utile se e' stata cambiata da un altro dispositivo).
// Ritorna false se serve una chiave che questo dispositivo non ha.
Future<bool> syncMode() async {
  try {
    final r = await db.from('user_keys').select().maybeSingle();
    if (r == null) return true;
    final m = (r['mode'] ?? 'enc').toString();
    if (m != 'plain' && dek == null) await loadCachedDek();
    cryptoMode = m;
    return m == 'plain' || dek != null;
  } catch (_) {
    return true;
  }
}

// Cestino: tiene al massimo trashMax note, cancella per sempre le piu' vecchie in piu'.
Future<void> purgeTrash() async {
  try {
    final r = await db
        .from('notes')
        .select('id')
        .filter('deleted_at', 'not.is', null)
        .order('deleted_at', ascending: false);
    if (r.length > trashMax) {
      final ids = <Object>[];
      for (final x in r.skip(trashMax)) {
        ids.add(x['id'] as Object);
      }
      await db.from('notes').delete().inFilter('id', ids);
    }
  } catch (_) {}
}

class CryptoGate extends StatefulWidget {
  const CryptoGate({super.key});
  @override
  State<CryptoGate> createState() => _CryptoGateState();
}

class _CryptoGateState extends State<CryptoGate> {
  Map<String, dynamic>? keys;
  late Future<int> st = _init();

  // 0 = pronto, 1 = primo avvio (crea password), 2 = chiede la password, 3 = errore di rete
  Future<int> _init() async {
    try {
      final r = await db.from('user_keys').select().maybeSingle();
      keys = r == null ? null : Map<String, dynamic>.from(r);
      if (keys == null) return 1;
      cryptoMode = (keys!['mode'] ?? 'enc').toString();
      if (cryptoMode == 'plain') return 0;
      if (dek != null || await loadCachedDek()) return 0;
      return 2;
    } catch (_) {
      return 3;
    }
  }

  void redo() => setState(() => st = _init());

  @override
  Widget build(BuildContext context) => FutureBuilder<int>(
        future: st,
        builder: (_, s) {
          if (!s.hasData) {
            return Scaffold(
                appBar: header(), body: const Center(child: CircularProgressIndicator()));
          }
          switch (s.data!) {
            case 0:
              return const NotesPage();
            case 1:
              return CryptoChoicePage(onDone: redo);
            case 2:
              return CryptoUnlockPage(keys: keys!, onDone: redo);
            default:
              return Scaffold(
                  appBar: header(),
                  body: Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Impossibile leggere le chiavi. Controlla la connessione.'),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: redo, child: const Text('Riprova')),
                  ])));
          }
        },
      );
}

class CryptoChoicePage extends StatefulWidget {
  final VoidCallback onDone;
  const CryptoChoicePage({super.key, required this.onDone});
  @override
  State<CryptoChoicePage> createState() => _CryptoChoicePageState();
}

class _CryptoChoicePageState extends State<CryptoChoicePage> {
  bool setup = false, busy = false;
  String setupMode = 'enc';
  String? err;

  Future<void> choosePlain() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Continuare senza cifrare?'),
        content: const Text(
            'Le tue note resteranno leggibili da chi ha accesso al server. Potrai attivare la cifratura più tardi dalle Impostazioni.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annulla')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continua senza cifrare')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await db.from('user_keys').upsert({'user_id': db.auth.currentUser!.id, 'mode': 'plain'});
      cryptoMode = 'plain';
      widget.onDone();
      return;
    } catch (e) {
      err = 'Salvataggio non riuscito: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  Widget box(IconData ic, String title, String text, Widget button) => Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(ic, color: navy),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(title,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
            ]),
            const SizedBox(height: 8),
            Text(text),
            const SizedBox(height: 12),
            button,
          ])));

  @override
  Widget build(BuildContext context) {
    if (setup) {
      return CryptoSetupPage(
          mode: setupMode, onDone: widget.onDone, onBack: () => setState(() => setup = false));
    }
    return Scaffold(
      appBar: header([IconButton(icon: const Icon(Icons.logout), onPressed: () => logout())]),
      bottomNavigationBar: promoBar(),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        const Text('Come vuoi proteggere le tue note?',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        box(
            Icons.lock,
            'Tutte le note cifrate (consigliato)',
            'Le note vengono cifrate sul tuo dispositivo prima di essere salvate online. Nessuno può leggerle: né io, né chi gestisce il server, né un programma di recupero.\n\n'
                'L\'unica chiave è una password di cifratura di almeno 12 caratteri, scelta da te. Ti darò anche un codice di recupero. '
                'Scrivi la password e il codice su carta e conservali in un posto sicuro: se li perdi tutti e due, le note non si potranno recuperare in nessun modo.',
            FilledButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                          setupMode = 'enc';
                          setup = true;
                        }),
                child: const Text('Cifra tutte le mie note'))),
        box(
            Icons.enhanced_encryption,
            'Scelgo io nota per nota',
            'Nell\'editor di ogni nota trovi un lucchetto: lo accendi solo per le note da proteggere (per esempio password o dati riservati), le altre restano in chiaro.\n\n'
                'Per le note cifrate valgono le stesse regole: password di cifratura di almeno 12 caratteri e codice di recupero da conservare.',
            FilledButton.tonal(
                onPressed: busy
                    ? null
                    : () => setState(() {
                          setupMode = 'some';
                          setup = true;
                        }),
                child: const Text('Cifro solo alcune note'))),
        box(
            Icons.lock_open,
            'Note non cifrate',
            'Le note restano leggibili da chi ha accesso al server, per esempio chi gestisce il servizio e il suo fornitore. '
                'Non serve nessuna password in più e non c\'è il rischio di perdere le note dimenticandola.\n\n'
                'Sconsigliato se scrivi dati riservati: codici, password, dati bancari.',
            OutlinedButton(
                onPressed: busy ? null : choosePlain, child: const Text('Non cifrare'))),
        const Text(
            'Potrai cambiare scelta quando vuoi dalle Impostazioni, anche togliendo la cifratura.',
            style: TextStyle(fontSize: 12, color: Colors.black54)),
        if (err != null) Text(err!, style: const TextStyle(color: Colors.red)),
        if (busy) const Padding(padding: EdgeInsets.only(top: 12), child: Center(child: CircularProgressIndicator())),
      ]),
    );
  }
}

class CryptoSetupPage extends StatefulWidget {
  final VoidCallback onDone;
  final VoidCallback? onBack;
  final String mode; // 'enc' oppure 'some'
  const CryptoSetupPage({super.key, required this.onDone, this.onBack, this.mode = 'enc'});
  @override
  State<CryptoSetupPage> createState() => _CryptoSetupPageState();
}

class _CryptoSetupPageState extends State<CryptoSetupPage> {
  final p1 = TextEditingController();
  final p2 = TextEditingController();
  bool busy = false, saved = false;
  String? err, recovery;
  List<int>? salt1, salt2, dekBytes;
  String? wrapPass, wrapRec;

  Future<void> create() async {
    if (p1.text.length < 12) {
      setState(() => err = 'Servono almeno 12 caratteri.');
      return;
    }
    if (p1.text != p2.text) {
      setState(() => err = 'Le due password non coincidono.');
      return;
    }
    setState(() {
      busy = true;
      err = null;
    });
    try {
      final rnd = Random.secure();
      final code = List.generate(20, (_) => recAlphabet[rnd.nextInt(recAlphabet.length)]).join();
      salt1 = SecretKeyData.random(length: 16).bytes;
      salt2 = SecretKeyData.random(length: 16).bytes;
      dekBytes = SecretKeyData.random(length: 32).bytes;
      final kp = await deriveKek(p1.text, salt1!, kdfIters);
      final kr = await deriveKek(code, salt2!, recIters);
      wrapPass = await sealBytes(kp, dekBytes!);
      wrapRec = await sealBytes(kr, dekBytes!);
      recovery = code;
    } catch (e) {
      err = 'Errore: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> finish() async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await db.from('user_keys').upsert({
        'user_id': db.auth.currentUser!.id,
        'mode': widget.mode,
        'salt_pass': b64(salt1!),
        'wrap_pass': wrapPass,
        'salt_rec': b64(salt2!),
        'wrap_rec': wrapRec,
      });
      cryptoMode = widget.mode;
      await cacheDek(SecretKey(dekBytes!));
      widget.onDone();
      return;
    } catch (e) {
      err = 'Salvataggio non riuscito: $e';
    }
    if (mounted) setState(() => busy = false);
  }

  Widget pf(TextEditingController c, String label) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
          controller: c,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())));

  List<Widget> form() => [
        const SizedBox(height: 16),
        const Icon(Icons.enhanced_encryption, size: 48, color: navy),
        const SizedBox(height: 12),
        const Text('Scegli la password di cifratura',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text(
            'Scrivi una password di almeno 12 caratteri. Meglio una frase lunga e non ovvia, per esempio tre parole a caso. '
            'Non è la password di accesso e non viene mai inviata a nessuno.'),
        const SizedBox(height: 8),
        const Text(
            'Attenzione: è l\'unica chiave delle tue note cifrate. Se la perdi, e perdi anche il codice di recupero che ti mostrerò al prossimo passaggio, '
            'nessuno potrà più recuperarle.',
            style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 16),
        pf(p1, 'Password di cifratura (almeno 12 caratteri)'),
        pf(p2, 'Ripeti la password di cifratura'),
        if (err != null) Text(err!, style: const TextStyle(color: Colors.red)),
        const SizedBox(height: 12),
        busy
            ? const Center(child: CircularProgressIndicator())
            : FilledButton(onPressed: create, child: const Text('Continua')),
        if (busy)
          const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Attendi qualche secondo…', textAlign: TextAlign.center)),
        if (widget.onBack != null)
          TextButton(onPressed: busy ? null : widget.onBack, child: const Text('Indietro')),
      ];

  List<Widget> showCode() => [
        const SizedBox(height: 16),
        const Icon(Icons.vpn_key, size: 48, color: navy),
        const SizedBox(height: 12),
        const Text('Codice di recupero',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text(
            'Scrivilo su carta o salvalo in un posto sicuro, FUORI da questa app. Ti serve se dimentichi la password di cifratura. Non verrà mostrato di nuovo.'),
        const SizedBox(height: 16),
        Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: navy),
                borderRadius: BorderRadius.circular(8)),
            child: SelectableText(fmtCode(recovery!),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 1))),
        TextButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copia'),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: fmtCode(recovery!)));
              toast(context, 'Codice copiato.');
            }),
        CheckboxListTile(
            value: saved,
            onChanged: (v) => setState(() => saved = v == true),
            title: const Text('Ho salvato il codice in un posto sicuro'),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero),
        if (err != null) Text(err!, style: const TextStyle(color: Colors.red)),
        const SizedBox(height: 12),
        busy
            ? const Center(child: CircularProgressIndicator())
            : FilledButton(onPressed: saved ? finish : null, child: const Text('Fine')),
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: header([IconButton(icon: const Icon(Icons.logout), onPressed: () => logout())]),
        bottomNavigationBar: promoBar(),
        body: ListView(
            padding: const EdgeInsets.all(24), children: recovery == null ? form() : showCode()),
      );
}

class CryptoUnlockPage extends StatefulWidget {
  final Map<String, dynamic> keys;
  final VoidCallback onDone;
  const CryptoUnlockPage({super.key, required this.keys, required this.onDone});
  @override
  State<CryptoUnlockPage> createState() => _CryptoUnlockPageState();
}

class _CryptoUnlockPageState extends State<CryptoUnlockPage> {
  final pass = TextEditingController();
  final code = TextEditingController();
  final n1 = TextEditingController();
  final n2 = TextEditingController();
  bool rec = false, busy = false;
  String? err;

  Future<void> unlockPass() async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      final kek = await deriveKek(pass.text, unb64(widget.keys['salt_pass']), kdfIters);
      final bytes = await openBytes(kek, widget.keys['wrap_pass']);
      await cacheDek(SecretKey(bytes));
      widget.onDone();
      return;
    } catch (_) {
      err = 'Password di cifratura sbagliata.';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> unlockRec() async {
    if (n1.text.length < 12) {
      setState(() => err = 'La nuova password deve avere almeno 12 caratteri.');
      return;
    }
    if (n1.text != n2.text) {
      setState(() => err = 'Le due password non coincidono.');
      return;
    }
    setState(() {
      busy = true;
      err = null;
    });
    try {
      final kek = await deriveKek(normCode(code.text), unb64(widget.keys['salt_rec']), recIters);
      final bytes = await openBytes(kek, widget.keys['wrap_rec']);
      final s1 = SecretKeyData.random(length: 16).bytes;
      final kp = await deriveKek(n1.text, s1, kdfIters);
      final wp = await sealBytes(kp, bytes);
      await db
          .from('user_keys')
          .update({'salt_pass': b64(s1), 'wrap_pass': wp}).eq('user_id', db.auth.currentUser!.id);
      await cacheDek(SecretKey(bytes));
      widget.onDone();
      return;
    } catch (_) {
      err = 'Codice di recupero sbagliato (o salvataggio non riuscito).';
    }
    if (mounted) setState(() => busy = false);
  }

  Widget pf(TextEditingController c, String label, {bool hide = true}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
          controller: c,
          obscureText: hide,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: header([IconButton(icon: const Icon(Icons.logout), onPressed: () => logout())]),
        bottomNavigationBar: promoBar(),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          const SizedBox(height: 16),
          const Icon(Icons.enhanced_encryption, size: 48, color: navy),
          const SizedBox(height: 12),
          Text(rec ? 'Usa il codice di recupero' : 'Inserisci la password di cifratura',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(rec
              ? 'Inserisci il codice di recupero e scegli una nuova password di cifratura (almeno 12 caratteri).'
              : 'Serve una volta su ogni nuovo dispositivo o browser.'),
          const SizedBox(height: 16),
          if (!rec) pf(pass, 'Password di cifratura'),
          if (rec) ...[
            pf(code, 'Codice di recupero', hide: false),
            pf(n1, 'Nuova password di cifratura'),
            pf(n2, 'Ripeti la nuova password'),
          ],
          if (err != null) Text(err!, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: 12),
          busy
              ? const Center(child: CircularProgressIndicator())
              : FilledButton(
                  onPressed: rec ? unlockRec : unlockPass,
                  child: Text(rec ? 'Recupera' : 'Sblocca')),
          if (busy)
            const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Attendi qualche secondo…', textAlign: TextAlign.center)),
          TextButton(
              onPressed: () => setState(() {
                    rec = !rec;
                    err = null;
                  }),
              child: Text(rec ? 'Torna alla password' : 'Password dimenticata? Usa il codice di recupero')),
        ]),
      );
}

class DeviceGate extends StatefulWidget {
  const DeviceGate({super.key});
  @override
  State<DeviceGate> createState() => _DeviceGateState();
}

class _DeviceGateState extends State<DeviceGate> {
  late Future<bool> check = _check();
  Future<bool> _check() async {
    // la licenza e' legata all'account: basta una attivazione (telefono, web o PC)
    final r = await db.from('devices').select();
    return r.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: check,
        builder: (_, s) {
          if (!s.hasData) {
            return Scaffold(
                appBar: header(),
                body: const Center(child: CircularProgressIndicator()));
          }
          if (s.data!) return const CryptoGate();
          return ActivationPage(onDone: () => setState(() => check = _check()));
        },
      );
}

class ActivationPage extends StatefulWidget {
  final VoidCallback onDone;
  const ActivationPage({super.key, required this.onDone});
  @override
  State<ActivationPage> createState() => _ActivationPageState();
}

class _ActivationPageState extends State<ActivationPage> {
  final code = TextEditingController();
  Future<void> activate() async {
    final ok = await db.rpc('activate_device',
        params: {'p_code': code.text.trim().toUpperCase(), 'p_device': deviceId});
    if (!mounted) return;
    if (ok == true) {
      widget.onDone();
    } else {
      toast(context, 'Codice non valido o già usato.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: header([
          IconButton(icon: const Icon(Icons.logout), onPressed: () => logout())
        ]),
        bottomNavigationBar: promoBar(),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          const SizedBox(height: 24),
          const Text('Codice di attivazione',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('Inserisci il codice che ti ha dato AHT. Resterà legato al tuo account e vale su tutti i tuoi dispositivi (telefono, web, PC).'),
          const SizedBox(height: 20),
          TextField(
              controller: code,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [UpperCaseFormatter()],
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: 'Codice', border: OutlineInputBorder())),
          const SizedBox(height: 16),
          FilledButton(onPressed: activate, child: const Text('Attiva')),
          const SizedBox(height: 24),
          const ContactBox(intro: false),
        ]),
      );
}

// ---------------- ELENCO NOTE ----------------
List<Map<String, dynamic>> sectionMaps(Map<String, dynamic> n) {
  final raw = n['sections'];
  if (raw is List && raw.isNotEmpty) {
    return [
      for (final e in raw)
        {
          'text': (e['text'] ?? '').toString(),
          'remind': e['remind'] == true,
          'at': e['remind_at'] != null ? DateTime.parse(e['remind_at']).toLocal() : null,
        }
    ];
  }
  return [
    {
      'text': (n['body'] ?? '').toString(),
      'remind': n['remind'] == true,
      'at': n['remind_at'] != null ? DateTime.parse(n['remind_at']).toLocal() : null,
    }
  ];
}

class NotesPage extends StatefulWidget {
  const NotesPage({super.key});
  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  List<Map<String, dynamic>> notes = [];
  int? filter;
  String q = '';
  String paypal = '';
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
    loadSettings();
    WidgetsBinding.instance.addPostFrameCallback((_) => checkWelcome());
  }

  // Messaggio di benvenuto scritto da AHT in Supabase (activation_codes.welcome_msg):
  // il server lo consegna UNA volta sola (take_welcome) e lo segna come visto.
  Future<void> checkWelcome() async {
    try {
      final r = await db.rpc('take_welcome');
      if (r is! String || r.trim().isEmpty || !mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.card_giftcard, color: navy, size: 36),
          title: const Text('Un messaggio per te'),
          content: SingleChildScrollView(child: Text(r.trim())),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
    } catch (_) {}
  }

  Future<void> loadSettings() async {
    try {
      final r = await db.from('app_settings').select().eq('key', 'paypal_email').maybeSingle();
      if (r != null && mounted) setState(() => paypal = (r['value'] ?? '').toString().trim());
    } catch (_) {}
  }

  Future<void> load() async {
    // la modalita' di cifratura puo' essere stata cambiata da un altro dispositivo
    final keyOk = await syncMode();
    try {
      final r = await db
          .from('notes')
          .select()
          .filter('deleted_at', 'is', null)
          .order('updated_at', ascending: false);
      final list = <Map<String, dynamic>>[];
      for (final x in r) {
        final m = Map<String, dynamic>.from(x);
        if (cryptoMode == 'enc' && dek != null && !(m['body'] ?? '').toString().startsWith('enc1:')) {
          // nota vecchia in chiaro (modalita' "tutte cifrate"): la cifro ora, una volta sola
          try {
            final e = await encRow(m, true);
            await db
                .from('notes')
                .update({'title': e['title'], 'body': e['body'], 'sections': e['sections']}).eq('id', m['id']);
          } catch (_) {}
        }
        list.add(await decRow(m));
      }
      notes = list;
    } catch (e) {
      if (mounted) toast(context, 'Impossibile leggere le note: $e');
    }
    if (mounted) setState(() => loading = false);
    if (!keyOk && mounted) {
      toast(context,
          'La cifratura è stata cambiata da un altro dispositivo: esci e rientra per inserire la password di cifratura.');
    }
    // ripristina i promemoria anche su un telefono nuovo (e applica il suono scelto)
    for (final n in notes) {
      try {
        await notif.cancel(nid(n['id']));
      } catch (_) {}
      final ss = sectionMaps(n);
      for (var i = 0; i < ss.length; i++) {
        final at = ss[i]['at'] as DateTime?;
        if (ss[i]['remind'] == true && at != null) {
          await schedule('${n['id']}#$i', n['title'] ?? '', at,
              text: ss[i]['text'], ask: false);
        }
      }
    }
  }

  // ---- finestra di attesa (per le operazioni lunghe) ----
  Future<T> busyRun<T>(Future<T> Function() f) async {
    showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const PopScope(canPop: false, child: Center(child: CircularProgressIndicator())));
    try {
      return await f();
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
  }

  // Chiede la password di cifratura e la verifica. Ritorna la chiave delle note, o null.
  Future<SecretKey?> checkPassword(String title) async {
    final pw = await askText(context, title, 'Password di cifratura');
    if (pw == null || pw.isEmpty || !mounted) return null;
    try {
      final SecretKey k = await busyRun<SecretKey>(() async {
        final r = await db.from('user_keys').select().maybeSingle();
        if (r == null || r['wrap_pass'] == null) throw 'chiavi non trovate';
        final kek = await deriveKek(pw, unb64(r['salt_pass']), kdfIters);
        return SecretKey(await openBytes(kek, r['wrap_pass']));
      });
      return k;
    } catch (_) {
      if (mounted) toast(context, 'Password di cifratura sbagliata.');
      return null;
    }
  }

  // Cifra tutte le note ancora in chiaro (anche quelle nel cestino).
  Future<void> encryptAll() async {
    final r = await db.from('notes').select();
    for (final x in r) {
      final m = Map<String, dynamic>.from(x);
      if ((m['body'] ?? '').toString().startsWith('enc1:')) continue;
      final e = await encRow(m, true);
      await db
          .from('notes')
          .update({'title': e['title'], 'body': e['body'], 'sections': e['sections']}).eq('id', m['id']);
    }
  }

  // Togli la cifratura: decifra tutte le note (anche quelle nel cestino) e passa a "non cifrate".
  Future<void> removeEncryption() async {
    final yes = await confirmDlg(
        context,
        'Togliere la cifratura?',
        'Tutte le note (anche quelle nel cestino) verranno salvate in chiaro e saranno leggibili da chi ha accesso al server. Potrai riattivare la cifratura quando vuoi.',
        'Togli cifratura');
    if (!yes || !mounted) return;
    final k = await checkPassword('Password di cifratura');
    if (k == null || !mounted) return;
    await cacheDek(k);
    try {
      final bool done = await busyRun<bool>(() async {
        final r = await db.from('notes').select();
        final rows = <Map<String, dynamic>>[];
        for (final x in r) {
          final m = Map<String, dynamic>.from(x);
          if ((m['body'] ?? '').toString().startsWith('enc1:')) {
            final d = await decRow(m);
            if (d['_locked'] == true) return false;
            rows.add(d);
          }
        }
        for (final d in rows) {
          await db
              .from('notes')
              .update({'title': d['title'], 'body': d['body'], 'sections': d['sections']}).eq('id', d['id']);
        }
        await saveMode('plain');
        return true;
      });
      if (!mounted) return;
      toast(
          context,
          done
              ? 'Cifratura tolta: ora le note sono in chiaro.'
              : 'Alcune note non si leggono con questa chiave: operazione annullata, non è stato cambiato nulla.');
    } catch (e) {
      if (mounted) toast(context, 'Operazione non riuscita: $e');
    }
  }

  // Riattiva la cifratura partendo da "non cifrate" (target: 'enc' oppure 'some').
  Future<void> enableMode(String target) async {
    Map<String, dynamic>? r;
    try {
      final x = await db.from('user_keys').select().maybeSingle();
      r = x == null ? null : Map<String, dynamic>.from(x);
    } catch (e) {
      if (mounted) toast(context, 'Impossibile leggere le chiavi: $e');
      return;
    }
    final hasKeys = r != null && r['wrap_pass'] != null;
    if (hasKeys) {
      // le chiavi esistono gia': basta la password di cifratura di prima
      final k = await checkPassword('Password di cifratura');
      if (k == null || !mounted) return;
      await cacheDek(k);
      try {
        await busyRun<void>(() async {
          if (target == 'enc') await encryptAll();
          await saveMode(target);
        });
        if (mounted) toast(context, 'Cifratura attivata.');
      } catch (e) {
        if (mounted) toast(context, 'Operazione non riuscita: $e');
      }
      return;
    }
    // mai cifrato prima: si crea la password e il codice di recupero
    await Navigator.push(
        context,
        MaterialPageRoute(
            builder: (c) => CryptoSetupPage(
                mode: target, onDone: () => Navigator.pop(c), onBack: () => Navigator.pop(c))));
    if (!mounted) return;
    if (cryptoMode != target || dek == null) return; // l'utente ha annullato
    if (target == 'enc') {
      try {
        await busyRun<void>(encryptAll);
      } catch (e) {
        if (mounted) toast(context, 'Operazione non riuscita: $e');
        return;
      }
    }
    if (mounted) toast(context, 'Cifratura attivata.');
  }

  // Cambia modalita' di cifratura (target: 'enc', 'some' o 'plain').
  Future<void> changeMode(String target) async {
    if (target == cryptoMode) return;
    if (target == 'plain') {
      await removeEncryption();
      return;
    }
    if (cryptoMode == 'plain') {
      await enableMode(target);
      return;
    }
    if (target == 'some') {
      final yes = await confirmDlg(
          context,
          'Cifratura a scelta',
          'Le note già cifrate restano cifrate. Da ora decidi tu, nota per nota, con il lucchetto nell\'editor.',
          'Conferma');
      if (!yes || !mounted) return;
      try {
        await saveMode('some');
        if (mounted) toast(context, 'Ora scegli tu quali note cifrare.');
      } catch (e) {
        if (mounted) toast(context, 'Operazione non riuscita: $e');
      }
    } else {
      final yes = await confirmDlg(context, 'Cifrare tutte le note?',
          'Tutte le note (anche quelle nel cestino) verranno cifrate.', 'Cifra tutto');
      if (!yes || !mounted) return;
      try {
        await busyRun<void>(() async {
          await encryptAll();
          await saveMode('enc');
        });
        if (mounted) toast(context, 'Ora tutte le note sono cifrate.');
      } catch (e) {
        if (mounted) toast(context, 'Operazione non riuscita: $e');
      }
    }
  }

  Future<void> chooseMode(VoidCallback refresh) async {
    final t = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Cifratura delle note'),
        children: [
          for (final o in modeOptions)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, o[0]),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(
                    cryptoMode == o[0] ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                    color: navy),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(o[1], style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(o[2], style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ])),
              ]),
            ),
        ],
      ),
    );
    if (t == null || !mounted) return;
    await changeMode(t);
    refresh();
  }

  Future<void> open([Map<String, dynamic>? n]) async {
    if (n != null && n['_locked'] == true) {
      toast(context, 'Questa nota non si può leggere con la tua chiave di cifratura.');
      return;
    }
    await Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(note: n)));
    load();
  }

  Future<void> openTrash() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TrashPage()));
    load();
  }

  Future<void> testNotifica() async {
    final err = await schedule('test-prova', 'Prova NOTE-APP',
        DateTime.now().add(const Duration(seconds: 15)));
    if (!mounted) return;
    toast(context, err ?? 'Prova programmata: tra 15 secondi deve suonare. Puoi anche bloccare lo schermo.');
  }

  Future<void> soundDialog() async {
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Impostazioni'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Blocco app', style: TextStyle(fontWeight: FontWeight.w800))),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Password di accesso'),
                  subtitle: const Text('6 caratteri: lettere e numeri'),
                  value: appPin != null,
                  onChanged: (v) async {
                    if (v) {
                      await enableLock(ctx);
                    } else {
                      await disableLock(ctx);
                    }
                    setS(() {});
                  }),
              if (appPin != null)
                SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Impronta digitale'),
                    subtitle: Text(bioOk
                        ? 'Sblocca anche con l\'impronta'
                        : 'Non disponibile su questo dispositivo'),
                    value: useFinger && bioOk,
                    onChanged: bioOk
                        ? (v) async {
                            await setFinger(v);
                            setS(() {});
                          }
                        : null),
              const Divider(),
              const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Cifratura note', style: TextStyle(fontWeight: FontWeight.w800))),
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(modeIcon()),
                  title: Text(modeTitle()),
                  subtitle: Text(modeSub()),
                  trailing: TextButton(
                      onPressed: () => chooseMode(() => setS(() {})),
                      child: const Text('Cambia'))),
              if (!kIsWeb) ...[
              const Divider(),
              const Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Notifiche', style: TextStyle(fontWeight: FontWeight.w800))),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Vibrazione'),
                  value: vibrate,
                  onChanged: (v) async {
                    await setVibrate(v);
                    setS(() {});
                  }),
              const Divider(),
              for (final e in sounds.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                      soundKey == e.key ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                      color: navy),
                  title: Text(e.value),
                  trailing: IconButton(
                      icon: const Icon(Icons.play_circle_fill),
                      tooltip: 'Prova',
                      onPressed: () => previewSound(e.key)),
                  onTap: () async {
                    await setSound(e.key);
                    setS(() {});
                  },
                ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                  icon: const Icon(Icons.alarm),
                  label: const Text('Prova tra 15 secondi'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    testNotifica();
                  }),
              ],
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
        ),
      ),
    );
    load();
  }

  void donateDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Donate me'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Se NOTE-APP ti piace puoi offrirmi un caffè, anche solo 1 €, con PayPal a questa email:'),
          const SizedBox(height: 12),
          SelectableText(paypal, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        ]),
        actions: [
          TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: paypal));
                Navigator.pop(ctx);
                toast(context, 'Email copiata. Grazie!');
              },
              child: const Text('Copia email')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ql = q.trim().toLowerCase();
    final shown = notes
        .where((n) =>
            (filter == null || n['color'] == filter) &&
            (ql.isEmpty || '${n['title'] ?? ''} ${n['body'] ?? ''}'.toLowerCase().contains(ql)))
        .toList();
    return Scaffold(
      appBar: header([
        IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Cestino', onPressed: openTrash),
        IconButton(icon: const Icon(Icons.settings), tooltip: 'Impostazioni (blocco, cifratura, suono e vibrazione)', onPressed: soundDialog),
        IconButton(icon: const Icon(Icons.logout), onPressed: () => logout())
      ]),
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        if (paypal.isNotEmpty)
          InkWell(
            onTap: donateDialog,
            child: Container(
              height: 36,
              width: double.infinity,
              color: const Color(0xFFFFF0B3),
              alignment: Alignment.center,
              child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.favorite, size: 16, color: Colors.red),
                SizedBox(width: 6),
                Text('Donate me: offrimi un caffè', style: TextStyle(fontWeight: FontWeight.w700, color: navy)),
              ]),
            ),
          ),
        promoBar(),
      ]),
      floatingActionButton: FloatingActionButton.extended(
          backgroundColor: navy,
          foregroundColor: Colors.white,
          onPressed: () => open(),
          icon: const Icon(Icons.add),
          label: const Text('Nuova nota')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
          child: TextField(
            onChanged: (v) => setState(() => q = v),
            decoration: InputDecoration(
              hintText: 'Cerca in tutte le note',
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
              suffixText: ql.isEmpty ? null : '${shown.length} trovate',
            ),
          ),
        ),
        SizedBox(
          height: 52,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(8), children: [
            Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                    label: const Text('Tutte'),
                    selected: filter == null,
                    onSelected: (_) => setState(() => filter = null))),
            for (var i = 0; i < noteColors.length; i++)
              Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                      avatar: CircleAvatar(backgroundColor: noteColors[i]),
                      label: Text(colorNames[i]),
                      selected: filter == i,
                      onSelected: (_) => setState(() => filter = i))),
          ]),
        ),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : shown.isEmpty
                  ? const Center(child: Text('Nessuna nota trovata.'))
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 90),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2, mainAxisSpacing: 10, crossAxisSpacing: 10),
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final n = shown[i];
                        final hasRem = sectionMaps(n).any((m) => m['remind'] == true);
                        final nsec = sectionMaps(n).length;
                        final upd = dt(n['updated_at']);
                        return InkWell(
                          onTap: () => open(n),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                                color: noteColors[(n['color'] ?? 0) % noteColors.length],
                                borderRadius: BorderRadius.circular(6)),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(
                                    child: hl(
                                        (n['title'] ?? '').toString().isEmpty ? 'Senza titolo' : n['title'],
                                        ql,
                                        const TextStyle(fontWeight: FontWeight.w800, color: Colors.black87),
                                        maxLines: 1)),
                                if (cryptoMode == 'some' && n['_enc'] == true) const Icon(Icons.lock, size: 16),
                                if (nsec > 1) const Icon(Icons.call_split, size: 16),
                                if (hasRem) const Icon(Icons.alarm, size: 16),
                              ]),
                              const SizedBox(height: 6),
                              Expanded(
                                  child: hl(snippet(n['body'] ?? '', ql), ql,
                                      const TextStyle(height: 1.3, color: Colors.black87))),
                              if (upd != null)
                                Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text('Agg. ${fmtDT(upd)}',
                                        style: const TextStyle(fontSize: 10, color: Colors.black54))),
                            ]),
                          ),
                        );
                      }),
        ),
      ]),
    );
  }
}

// ---------------- CESTINO ----------------
class TrashPage extends StatefulWidget {
  const TrashPage({super.key});
  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  List<Map<String, dynamic>> items = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final r = await db
          .from('notes')
          .select()
          .filter('deleted_at', 'not.is', null)
          .order('deleted_at', ascending: false);
      final list = <Map<String, dynamic>>[];
      for (final x in r) {
        list.add(await decRow(Map<String, dynamic>.from(x)));
      }
      items = list;
    } catch (e) {
      if (mounted) toast(context, 'Impossibile leggere il cestino: $e');
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> restore(Map<String, dynamic> n) async {
    try {
      await db.from('notes').update({'deleted_at': null}).eq('id', n['id']);
    } catch (e) {
      if (mounted) toast(context, 'Ripristino non riuscito: $e');
      return;
    }
    if (mounted) toast(context, 'Nota ripristinata.');
    load();
  }

  Future<void> eraseOne(Map<String, dynamic> n) async {
    final yes = await confirmDlg(context, 'Eliminare per sempre?',
        'Questa nota sarà cancellata definitivamente e non si potrà recuperare.', 'Elimina');
    if (!yes || !mounted) return;
    try {
      await db.from('notes').delete().eq('id', n['id']);
    } catch (e) {
      if (mounted) toast(context, 'Eliminazione non riuscita: $e');
      return;
    }
    load();
  }

  Future<void> emptyAll() async {
    final yes = await confirmDlg(context, 'Svuotare il cestino?',
        'Tutte le ${items.length} note nel cestino saranno cancellate per sempre.', 'Svuota');
    if (!yes || !mounted) return;
    try {
      await db.from('notes').delete().filter('deleted_at', 'not.is', null);
    } catch (e) {
      if (mounted) toast(context, 'Svuotamento non riuscito: $e');
      return;
    }
    if (mounted) toast(context, 'Cestino svuotato.');
    load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: header(),
        bottomNavigationBar: promoBar(),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : Column(children: [
                Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(children: [
                      Expanded(
                          child: Text(
                              'Cestino: ${items.length} di $trashMax note.\nOltre $trashMax, le più vecchie si cancellano da sole.',
                              style: const TextStyle(fontWeight: FontWeight.w600))),
                      FilledButton.icon(
                          icon: const Icon(Icons.delete_forever),
                          label: const Text('Svuota'),
                          onPressed: items.isEmpty ? null : emptyAll),
                    ])),
                Expanded(
                    child: items.isEmpty
                        ? const Center(child: Text('Il cestino è vuoto.'))
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 20),
                            itemCount: items.length,
                            itemBuilder: (_, i) {
                              final n = items[i];
                              final dd = dt(n['deleted_at']);
                              final title = (n['title'] ?? '').toString();
                              return Card(
                                  color: noteColors[(n['color'] ?? 0) % noteColors.length],
                                  child: ListTile(
                                    title: Text(title.isEmpty ? 'Senza titolo' : title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontWeight: FontWeight.w800)),
                                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Text((n['body'] ?? '').toString().replaceAll('\n', ' '),
                                          maxLines: 1, overflow: TextOverflow.ellipsis),
                                      if (dd != null)
                                        Text('Eliminata il ${fmtDT(dd)}',
                                            style: const TextStyle(fontSize: 11, color: Colors.black54)),
                                    ]),
                                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                                      IconButton(
                                          icon: const Icon(Icons.restore),
                                          tooltip: 'Ripristina',
                                          onPressed: () => restore(n)),
                                      IconButton(
                                          icon: const Icon(Icons.delete_forever),
                                          tooltip: 'Elimina per sempre',
                                          onPressed: () => eraseOne(n)),
                                    ]),
                                  ));
                            })),
              ]),
      );
}

// ---------------- EDITOR ----------------
class Sec {
  final TextEditingController c;
  final FocusNode f = FocusNode();
  bool remind;
  DateTime? when;
  Sec(String text, {this.remind = false, this.when}) : c = TextEditingController(text: text);
}

class EditorPage extends StatefulWidget {
  final Map<String, dynamic>? note;
  const EditorPage({super.key, this.note});
  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> with WidgetsBindingObserver {
  late final title = TextEditingController(text: widget.note?['title'] ?? '');
  late int color = widget.note?['color'] ?? 0;
  late final List<Sec> secs = widget.note == null
      ? [Sec('')]
      : [
          for (final m in sectionMaps(widget.note!))
            Sec(m['text'], remind: m['remind'] == true && m['at'] != null, when: m['at'])
        ];
  int act = 0;
  late String? noteId = widget.note?['id'];
  bool saving = false, deleted = false, canLeave = false;

  // date della nota e lucchetto (modalita' "scelgo io")
  late DateTime? createdAt = dt(widget.note?['created_at']);
  late DateTime? updatedAt = dt(widget.note?['updated_at']);
  late bool lockOn = widget.note?['_enc'] == true;

  // dettatura
  final sp = stt.SpeechToText();
  bool listening = false;
  DateTime lastHeard = DateTime.now();
  Timer? silenceTimer;
  int micSession = 0;
  DateTime lastStart = DateTime.fromMillisecondsSinceEpoch(0);

  // ricerca nella nota
  bool searching = false;
  String sq = '';
  int cur = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    silenceTimer?.cancel();
    sp.cancel();
    keepAwake(false);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) save(close: false);
  }

  void closePage() {
    if (!mounted) return;
    setState(() => canLeave = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  // ---- microfono: continua finche' non senti parole per 10 secondi o tocchi stop ----
  Future<void> toggleMic() async {
    if (listening) {
      stopMic();
      return;
    }
    final ok = await sp.initialize(onStatus: onSpeechStatus, onError: onSpeechError);
    if (!ok) {
      if (mounted) toast(context, 'Microfono non disponibile: controlla i permessi.');
      return;
    }
    listening = true;
    keepAwake(true);
    lastHeard = DateTime.now();
    silenceTimer?.cancel();
    silenceTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (listening && DateTime.now().difference(lastHeard).inSeconds >= 10) stopMic();
    });
    if (mounted) setState(() {});
    startSession();
  }

  void startSession() {
    if (!listening || sp.isListening) return;
    // evita doppie partenze ravvicinate (stato + errore insieme)
    if (DateTime.now().difference(lastStart).inMilliseconds < 400) return;
    lastStart = DateTime.now();
    final s = secs[act];
    // la base e la sessione sono fissate QUI: i risultati di sessioni vecchie vengono ignorati
    final id = ++micSession;
    var base = s.c.text;
    if (base.isNotEmpty && !base.endsWith(' ') && !base.endsWith('\n')) base = '$base ';
    var lastW = ''; // ultime parole ricevute in questa sessione
    sp.listen(
      localeId: 'it_IT',
      pauseFor: const Duration(seconds: 10),
      listenFor: const Duration(minutes: 10),
      listenOptions: stt.SpeechListenOptions(partialResults: true),
      onResult: (r) {
        if (id != micSession || !mounted) return;
        final w = r.recognizedWords;
        if (w.isEmpty) return; // mai cancellare il testo con un risultato vuoto
        lastHeard = DateTime.now();
        // dopo una pausa il telefono riparte da zero con la frase nuova: la frase precedente
        // va "congelata" nel testo, non sostituita
        if (lastW.isNotEmpty && !sameUtterance(lastW, w)) {
          base = base + lastW + ' ';
        }
        lastW = w;
        setState(() => s.c.text = base + w);
      },
    );
  }

  // Android chiude la sessione con errori tipo 'no match' / 'timeout' quando c'e' silenzio:
  // finche' non sono passati 10 secondi senza parole, si riparte e si continua a scrivere.
  void onSpeechError(dynamic e) {
    if (!listening) return;
    Future.delayed(const Duration(milliseconds: 400), () {
      if (listening && mounted) startSession();
    });
  }

  void onSpeechStatus(String st) {
    if (!listening) return;
    if (st == 'done' || st == 'notListening') {
      Future.delayed(const Duration(milliseconds: 300), () {
        if (listening && mounted) startSession();
      });
    }
  }

  void stopMic() {
    listening = false;
    keepAwake(false);
    silenceTimer?.cancel();
    sp.stop();
    if (mounted) setState(() {});
  }

  // ---- promemoria per sezione ----
  Future<void> pickWhen(Sec s) async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        helpText: 'Scegli il giorno',
        initialDate: s.when ?? now,
        firstDate: now.subtract(const Duration(days: 1)),
        lastDate: now.add(const Duration(days: 3650)));
    if (d == null || !mounted) return;
    final t = await showTimePicker(
        context: context,
        helpText: 'Scegli l\'ora',
        initialTime: TimeOfDay.fromDateTime(s.when ?? now));
    if (t == null || !mounted) return;
    final chosen = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    if (chosen.isBefore(DateTime.now())) {
      toast(context, 'Scegli un orario nel futuro.');
      return;
    }
    setState(() {
      s.when = chosen;
      s.remind = true;
    });
  }

  // ---- separa: nuova sezione nella stessa nota ----
  void separa() {
    final s = Sec('');
    act = act + 1;
    if (act > secs.length) act = secs.length;
    secs.insert(act, s);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => s.f.requestFocus());
  }

  void removeSection(int i) {
    if (secs.length <= 1) return;
    secs.removeAt(i);
    if (act >= secs.length) act = secs.length - 1;
    setState(() {});
  }

  // ---- ricerca nella nota ----
  List<List<int>> findAll(String q) {
    final res = <List<int>>[];
    if (q.isEmpty) return res;
    final qq = q.toLowerCase();
    for (var si = 0; si < secs.length; si++) {
      final t = secs[si].c.text.toLowerCase();
      var i = t.indexOf(qq);
      while (i >= 0) {
        res.add([si, i]);
        i = t.indexOf(qq, i + qq.length);
      }
    }
    return res;
  }

  void goMatch(int step) {
    final m = findAll(sq);
    if (m.isEmpty) {
      toast(context, 'Nessun risultato in questa nota.');
      return;
    }
    cur = (cur + step) % m.length;
    if (cur < 0) cur += m.length;
    final si = m[cur][0], off = m[cur][1];
    secs[si].c.selection = TextSelection(baseOffset: off, extentOffset: off + sq.length);
    secs[si].f.requestFocus();
    act = si;
    setState(() {});
  }

  // ---- salvataggio ----
  Future<void> cancelAll(String id) async {
    for (var i = 0; i < 30; i++) {
      try {
        await notif.cancel(nid('$id#$i'));
      } catch (_) {}
    }
    try {
      await notif.cancel(nid(id));
    } catch (_) {}
  }

  Future<void> save({bool close = true}) async {
    if (saving || deleted) return;
    final allEmpty = title.text.trim().isEmpty && secs.every((s) => s.c.text.trim().isEmpty);
    if (allEmpty && noteId == null) {
      if (close) closePage();
      return;
    }
    saving = true;
    final sections = [
      for (final s in secs)
        {
          'text': s.c.text,
          'remind': s.remind && s.when != null,
          'remind_at': (s.remind && s.when != null) ? s.when!.toUtc().toIso8601String() : null,
        }
    ];
    final rems = secs.where((s) => s.remind && s.when != null).map((s) => s.when!).toList()..sort();
    final now = DateTime.now();
    final data = {
      'title': title.text,
      'body': secs.map((s) => s.c.text).join('\n\n'),
      'sections': sections,
      'color': color,
      'remind': rems.isNotEmpty,
      'remind_at': rems.isEmpty ? null : rems.first.toUtc().toIso8601String(),
      'updated_at': now.toUtc().toIso8601String(),
    };
    // cifrata se: modalita' "tutte" oppure modalita' "scelgo io" con il lucchetto acceso
    final wantEnc = cryptoMode == 'enc' || (cryptoMode == 'some' && lockOn);
    try {
      final row = await encRow(data, wantEnc);
      if (noteId == null) {
        final r = await db.from('notes').insert(row).select().single();
        noteId = r['id'];
        createdAt = dt(r['created_at']) ?? now;
      } else {
        await db.from('notes').update(row).eq('id', noteId!);
      }
      updatedAt = now;
      if (mounted) setState(() {});
    } catch (e) {
      saving = false;
      if (mounted) toast(context, 'Salvataggio non riuscito: $e');
      return;
    }
    await cancelAll(noteId!);
    String? err;
    for (var i = 0; i < secs.length; i++) {
      final s = secs[i];
      if (s.remind && s.when != null) {
        final e = await schedule('$noteId#$i', title.text, s.when!, text: s.c.text);
        err ??= e;
      }
    }
    saving = false;
    if (err != null && mounted) toast(context, err);
    if (close) closePage();
  }

  // Elimina = sposta la nota nel cestino (si puo' ripristinare dal cestino)
  Future<void> remove() async {
    final yes = await confirmDlg(context, 'Spostare la nota nel cestino?',
        'Potrai ripristinarla dal Cestino. Il cestino tiene al massimo $trashMax note: oltre, le più vecchie si cancellano da sole.',
        'Sposta nel cestino');
    if (!yes) return;
    deleted = true;
    try {
      if (noteId != null) {
        await db
            .from('notes')
            .update({'deleted_at': DateTime.now().toUtc().toIso8601String()}).eq('id', noteId!);
        await cancelAll(noteId!);
        await purgeTrash();
      }
    } catch (e) {
      deleted = false;
      if (mounted) toast(context, 'Eliminazione non riuscita: $e');
      return;
    }
    closePage();
  }

  String fmt(DateTime d) => fmtDT(d);

  Widget sectionCard(int i) {
    final s = secs[i];
    final has = s.remind && s.when != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 2),
      decoration: BoxDecoration(
          color: Colors.white.withOpacity(.45),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: act == i ? navy : Colors.transparent, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (secs.length > 1)
          Text('Sezione ${i + 1}',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: navy)),
        TextField(
          controller: s.c,
          focusNode: s.f,
          maxLines: null,
          minLines: i == 0 ? 5 : 3,
          onTap: () => setState(() => act = i),
          decoration: InputDecoration(
              hintText: i == 0
                  ? 'Scrivi qui, oppure tocca il microfono e parla…'
                  : 'Scrivi la nuova sezione…',
              border: InputBorder.none),
        ),
        Row(children: [
          Expanded(
            child: InkWell(
              onTap: () => pickWhen(s),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(children: [
                  Icon(has ? Icons.alarm_on : Icons.alarm_add,
                      color: has ? Colors.deepOrange : navy),
                  const SizedBox(width: 8),
                  Flexible(
                      child: Text(
                          has ? 'Promemoria: ${fmt(s.when!)}' : 'Ricorda notifica (tocca qui)',
                          style: const TextStyle(fontWeight: FontWeight.w700))),
                ]),
              ),
            ),
          ),
          if (has)
            IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Togli promemoria',
                onPressed: () => setState(() {
                      s.remind = false;
                      s.when = null;
                    })),
          if (secs.length > 1)
            IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Elimina sezione',
                onPressed: () => removeSection(i)),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: canLeave,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) save();
        },
        child: Scaffold(
          backgroundColor: noteColors[color],
          appBar: header(),
          bottomNavigationBar: promoBar(),
          floatingActionButton: kIsWeb
              ? null
              : FloatingActionButton(
                  backgroundColor: listening ? Colors.red : navy,
                  foregroundColor: Colors.white,
                  onPressed: toggleMic,
                  child: Icon(listening ? Icons.stop : Icons.mic)),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            if (kIsWeb)
              const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                      'Dettatura vocale e promemoria con suono: non disponibili nella versione web, solo nell\'app Android.',
                      style: TextStyle(fontSize: 12, color: Colors.black54))),
            Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
              if (noteId != null)
                IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Sposta nel cestino', onPressed: remove),
              IconButton(
                  icon: Icon(searching ? Icons.search_off : Icons.search),
                  tooltip: 'Cerca nella nota',
                  onPressed: () => setState(() => searching = !searching)),
              OutlinedButton.icon(
                  onPressed: separa, icon: const Icon(Icons.call_split), label: const Text('Separa')),
              FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: navy),
                  onPressed: () => save(),
                  icon: const Icon(Icons.check),
                  label: const Text('Salva')),
            ]),
            if (searching)
              Row(children: [
                Expanded(
                    child: TextField(
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                      hintText: 'Cerca nella nota',
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white70,
                      border: const OutlineInputBorder(),
                      suffixText: sq.isEmpty ? null : '${findAll(sq).length} trovate'),
                  onChanged: (v) => setState(() {
                    sq = v;
                    cur = -1;
                  }),
                  onSubmitted: (_) => goMatch(1),
                )),
                IconButton(icon: const Icon(Icons.keyboard_arrow_up), onPressed: () => goMatch(-1)),
                IconButton(icon: const Icon(Icons.keyboard_arrow_down), onPressed: () => goMatch(1)),
              ]),
            if (listening)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(8),
                color: Colors.red.withOpacity(.15),
                child: const Text('In ascolto… si ferma dopo 10 secondi senza parole, oppure tocca Stop.',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 2),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                      createdAt != null
                          ? 'Creata il ${fmtDT(createdAt!)}'
                          : 'Nuova nota (non ancora salvata)',
                      style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  if (updatedAt != null)
                    Text('Ultimo aggiornamento: ${fmtDT(updatedAt!)}',
                        style: const TextStyle(fontSize: 12, color: Colors.black54)),
                ])),
            TextField(
                controller: title,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                decoration: const InputDecoration(hintText: 'Titolo', border: InputBorder.none)),
            for (var i = 0; i < secs.length; i++) sectionCard(i),
            const Divider(),
            if (cryptoMode == 'some')
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  secondary: Icon(lockOn ? Icons.lock : Icons.lock_open, color: navy),
                  title: const Text('Cifra questa nota', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(lockOn
                      ? 'Cifrata: solo tu puoi leggerla.'
                      : 'In chiaro: leggibile da chi ha accesso al server.'),
                  value: lockOn,
                  onChanged: (v) => setState(() => lockOn = v)),
            Wrap(spacing: 10, children: [
              for (var i = 0; i < noteColors.length; i++)
                GestureDetector(
                  onTap: () => setState(() => color = i),
                  child: CircleAvatar(
                      radius: 16,
                      backgroundColor: Colors.black54,
                      child: CircleAvatar(
                          radius: color == i ? 13 : 15,
                          backgroundColor: noteColors[i],
                          child: color == i ? const Icon(Icons.check, size: 16, color: navy) : null)),
                ),
            ]),
            const SizedBox(height: 90),
          ]),
        ),
      );
}
