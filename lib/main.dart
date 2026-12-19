import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:local_auth/local_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

// ====== DA MODIFICARE A PIACIMENTO ======
String paypalEmail = 'games77@tiscali.it'; // Email di base (si aggiorna anche da contatto.txt)
final contattoUri = Uri.https(
    'raw.' 'githubusercontent.com', '/gabriele33/note-app-demo/main/contatto.txt');
const demoDays = 30; // Durata della demo in giorni
const promoText = 'AHT the best 2026  |  Versione DEMO (30 giorni)';
// =========================================

Future<void> fetchRemoteEmail() async {
  try {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
        final req = await client.getUrl(contattoUri.replace(
        queryParameters: {'t': '${DateTime.now().millisecondsSinceEpoch}'}));
    final res = await req.close();
    if (res.statusCode == 200) {
      final text = (await res.transform(utf8.decoder).join()).trim();
      if (text.contains('@') && text.length < 100) {
        paypalEmail = text;
      }
    }
    client.close();
  } catch (_) {}
}

const appTitle = 'NOTE-APP DEMO by AHT the best 2026';
const navy = Color(0xFF14213D);
const noteColors = [
  Color(0xFFFFE27A), Color(0xFFFFB38A), Color(0xFFF7A8C4),
  Color(0xFF9CCBF5), Color(0xFFA9DDA9), Color(0xFFD1B3E8),
];
const colorNames = ['Giallo', 'Arancio', 'Rosa', 'Azzurro', 'Verde', 'Viola'];
const trashMax = 200;

const sounds = <String, String>{
  'campana3': 'Campana x3 (predefinito)',
  'campanellino': 'Campanellino',
  'carillon': 'Carillon',
  'beep': 'Beep',
  'telefono': 'Suono del telefono',
};
String soundKey = 'campana3';
bool vibrate = true;
final notif = FlutterLocalNotificationsPlugin();

// ====== STATO DEMO (30 giorni anti-manomissione orologio) ======
int demoDaysLeft = demoDays;
bool demoClockTampered = false;
bool get isDemoExpired => demoDaysLeft <= 0 || demoClockTampered;

// ====== BLOCCO APP (password + impronta) ======
const secure = FlutterSecureStorage();
final localAuth = LocalAuthentication();
String? appPin;
bool useFinger = true;
bool bioOk = false;
bool authing = false;
final lockedNotifier = ValueNotifier<bool>(false);
const lockGraceSeconds = 15;

// ====== ARCHIVIO LOCALE NOTE ======
List<Map<String, dynamic>> localNotes = [];

Future<void> loadLocalNotes() async {
  try {
    final pr = await SharedPreferences.getInstance();
    final raw = pr.getString('demo_notes_v1');
    if (raw != null && raw.isNotEmpty) {
      final list = jsonDecode(raw) as List;
      localNotes = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
  } catch (_) {}
}

Future<void> saveLocalNotes() async {
  try {
    final pr = await SharedPreferences.getInstance();
    await pr.setString('demo_notes_v1', jsonEncode(localNotes));
  } catch (_) {}
}

Future<void> checkDemoStatus() async {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  String? startStr;
  String? lastStr;
  try {
    startStr = await secure.read(key: 'demo_start_ms');
    lastStr = await secure.read(key: 'demo_last_ms');
  } catch (_) {}

  final pr = await SharedPreferences.getInstance();
  startStr ??= pr.getString('demo_start_ms');
  lastStr ??= pr.getString('demo_last_ms');

  int startMs = int.tryParse(startStr ?? '') ?? nowMs;
  int lastMs = int.tryParse(lastStr ?? '') ?? nowMs;

  if (startStr == null) {
    try {
      await secure.write(key: 'demo_start_ms', value: '$nowMs');
      await secure.write(key: 'demo_last_ms', value: '$nowMs');
    } catch (_) {}
    await pr.setString('demo_start_ms', '$nowMs');
    await pr.setString('demo_last_ms', '$nowMs');
    demoDaysLeft = demoDays;
    return;
  }

  // Controllo anti-manomissione orologio (tolleranza 2 ore per cambio fuso/ora legale)
  if (nowMs + 7200000 < lastMs) {
    demoClockTampered = true;
    demoDaysLeft = 0;
    return;
  }

  if (nowMs > lastMs) {
    try {
      await secure.write(key: 'demo_last_ms', value: '$nowMs');
    } catch (_) {}
    await pr.setString('demo_last_ms', '$nowMs');
  }

  final elapsedDays = ((nowMs - startMs) / (1000 * 60 * 60 * 24)).floor();
  demoDaysLeft = demoDays - elapsedDays;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
  await notif.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  final a = notif.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  await a?.requestNotificationsPermission();
  await a?.requestExactAlarmsPermission();

  await checkDemoStatus();
  await loadLocalNotes();
  fetchRemoteEmail();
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
        localizedReason: 'Sblocca NOTE-APP DEMO',
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true));
  } catch (_) {
    return false;
  }
}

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
  try {
    await notif.show(999001, 'Prova suono', sounds[k] ?? '', notifDetails(k));
  } catch (_) {}
}

Future<String?> schedule(String key, String title, DateTime when,
    {String? text, bool ask = true}) async {
  if (when.isBefore(DateTime.now())) return null;
  final a = notif.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin>();
  try {
    if (await a?.areNotificationsEnabled() == false) {
      if (!ask) return 'Notifiche disattivate';
      await a?.requestNotificationsPermission();
      if (await a?.areNotificationsEnabled() == false) {
        return 'Le notifiche sono disattivate per NOTE-APP DEMO: attivale dalle impostazioni del telefono.';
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
      : 'Promemoria salvato, ma Android non consente sveglie precise: attiva "Sveglie e promemoria" per NOTE-APP DEMO nelle impostazioni.';
}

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

Future<void> exportBackup(BuildContext c) async {
  try {
    final activeNotes = localNotes.where((n) => n['deleted_at'] == null).toList();
    final payload = {
      'app': 'NOTE-APP DEMO',
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'count': activeNotes.length,
      'notes': activeNotes,
    };
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/noteapp_demo_backup.json');
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(payload));
    await Share.shareXFiles(
      [XFile(file.path)],
      subject: 'Backup Note NOTE-APP DEMO',
      text: 'Ecco il file con le mie note esportate da NOTE-APP DEMO.',
    );
  } catch (e) {
    if (c.mounted) toast(c, 'Esportazione non riuscita: $e');
  }
}

class NoteApp extends StatelessWidget {
  const NoteApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'NOTE-APP DEMO',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: navy),
          scaffoldBackgroundColor: const Color(0xFFF6F3EC),
        ),
        builder: (context, child) => AppLock(child: child ?? const SizedBox()),
        home: const NotesPage(),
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
        ]),
      );
}

PreferredSizeWidget header([List<Widget>? actions]) => AppBar(
      backgroundColor: navy,
      foregroundColor: Colors.white,
      title: const FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(appTitle,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, letterSpacing: .3))),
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

Future<void> purgeTrash() async {
  final trashed = localNotes.where((n) => n['deleted_at'] != null).toList()
    ..sort((a, b) => (b['deleted_at'] ?? '').compareTo(a['deleted_at'] ?? ''));
  if (trashed.length > trashMax) {
    final toRemove = trashed.skip(trashMax).map((e) => e['id']).toSet();
    localNotes.removeWhere((n) => toRemove.contains(n['id']));
    await saveLocalNotes();
  }
}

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

// ---------------- ELENCO NOTE ----------------
class NotesPage extends StatefulWidget {
  const NotesPage({super.key});
  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  int? filter;
  String q = '';

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    await checkDemoStatus();
    await loadLocalNotes();
    await fetchRemoteEmail();
    if (mounted) setState(() {});
    for (final n in localNotes.where((x) => x['deleted_at'] == null)) {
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

  Future<void> open([Map<String, dynamic>? n]) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(note: n)));
    refresh();
  }

  Future<void> openTrash() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const TrashPage()));
    refresh();
  }

  Future<void> testNotifica() async {
    final err = await schedule('test-prova', 'Prova NOTE-APP DEMO',
        DateTime.now().add(const Duration(seconds: 15)));
    if (!mounted) return;
    toast(context, err ?? 'Prova programmata: tra 15 secondi deve suonare.');
  }

  Future<void> settingsDialog() async {
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Impostazioni DEMO'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade100,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.amber.shade400),
                ),
                child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Funzioni esclusive Versione Completa:', style: TextStyle(fontWeight: FontWeight.w800, color: navy)),
                  SizedBox(height: 4),
                  Text('• Crittografia End-to-End AES-256 (disattivata nella Demo)', style: TextStyle(fontSize: 12)),
                  Text('• Salvataggio su Server Cloud e sincronizzazione multi-dispositivo (in Demo le note restano solo su questo telefono)', style: TextStyle(fontSize: 12)),
                ]),
              ),
              const SizedBox(height: 12),
              const Text('Backup & Trasferimento', style: TextStyle(fontWeight: FontWeight.w800)),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.upload_file, color: navy),
                title: const Text('Esporta archivio note'),
                subtitle: const Text('Salva o invia il file delle note per la versione completa'),
                onTap: () => exportBackup(ctx),
              ),
              const Divider(),
              const Text('Blocco app', style: TextStyle(fontWeight: FontWeight.w800)),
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
              const Text('Notifiche', style: TextStyle(fontWeight: FontWeight.w800)),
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
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Chiudi'))],
        ),
      ),
    );
    refresh();
  }

  Future<void> supportDialog() async {
    await fetchRemoteEmail();
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Versione Completa & Supporto'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
              'Nella versione completa ottieni:\n'
              '• Nessuna scadenza (illimitata)\n'
              '• Crittografia End-to-End AES-256\n'
              '• Salvataggio su Server Cloud e recupero su altri dispositivi',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            const Text(
              'Se vuoi sostenere lo sviluppo con una donazione libera su PayPal o chiedere informazioni sulla versione completa, scrivi a:',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 8),
            SelectableText(paypalEmail, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: navy)),
            const SizedBox(height: 12),
            const Text(
              'Puoi anche esportare subito tutte le tue note dalle Impostazioni per non perderle.',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
          ]),
        ),
        actions: [
          TextButton.icon(
              icon: const Icon(Icons.upload_file),
              onPressed: () {
                Navigator.pop(ctx);
                exportBackup(context);
              },
              label: const Text('Esporta note')),
          TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: paypalEmail));
                Navigator.pop(ctx);
                toast(context, 'Email copiata!');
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
    final active = localNotes.where((n) => n['deleted_at'] == null).toList()
      ..sort((a, b) => (b['updated_at'] ?? '').compareTo(a['updated_at'] ?? ''));
    final shown = active
        .where((n) =>
            (filter == null || n['color'] == filter) &&
            (ql.isEmpty || '${n['title'] ?? ''} ${n['body'] ?? ''}'.toLowerCase().contains(ql)))
        .toList();

    return Scaffold(
      appBar: header([
        IconButton(icon: const Icon(Icons.upload_file), tooltip: 'Esporta note', onPressed: () => exportBackup(context)),
        IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Cestino', onPressed: openTrash),
        IconButton(icon: const Icon(Icons.settings), tooltip: 'Impostazioni', onPressed: settingsDialog),
      ]),
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        InkWell(
          onTap: supportDialog,
          child: Container(
            height: 38,
            width: double.infinity,
            color: const Color(0xFFFFF0B3),
            alignment: Alignment.center,
            child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.star, size: 17, color: Colors.deepOrange),
              SizedBox(width: 6),
              Text('Versione Completa & Supporta lo sviluppo', style: TextStyle(fontWeight: FontWeight.w800, color: navy, fontSize: 13)),
            ]),
          ),
        ),
        promoBar(),
      ]),
      floatingActionButton: isDemoExpired
          ? null
          : FloatingActionButton.extended(
              backgroundColor: navy,
              foregroundColor: Colors.white,
              onPressed: () => open(),
              icon: const Icon(Icons.add),
              label: const Text('Nuova nota')),
      body: Column(children: [
        Container(
          width: double.infinity,
          color: isDemoExpired ? Colors.red.shade100 : Colors.blue.shade50,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            Icon(isDemoExpired ? Icons.lock_clock : Icons.timer, color: navy, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                demoClockTampered
                    ? 'DEMO BLOCCATA: rilevata modifica all\'orologio di sistema. Puoi solo leggere ed esportare.'
                    : isDemoExpired
                        ? 'DEMO SCADUTA: puoi leggere ed esportare le tue note.'
                        : 'DEMO: $demoDaysLeft giorni rimasti • Solo memoria locale (no crittografia/cloud).',
                style: const TextStyle(fontWeight: FontWeight.w700, color: navy, fontSize: 12),
              ),
            ),
            TextButton(
              onPressed: () => exportBackup(context),
              child: const Text('Esporta'),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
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
          child: shown.isEmpty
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
  Future<void> restore(Map<String, dynamic> n) async {
    if (isDemoExpired) {
      toast(context, 'Demo scaduta: ripristino non disponibile.');
      return;
    }
    n['deleted_at'] = null;
    await saveLocalNotes();
    if (mounted) toast(context, 'Nota ripristinata.');
    setState(() {});
  }

  Future<void> eraseOne(Map<String, dynamic> n) async {
    final yes = await confirmDlg(context, 'Eliminare per sempre?',
        'Questa nota sarà cancellata definitivamente e non si potrà recuperare.', 'Elimina');
    if (!yes || !mounted) return;
    localNotes.removeWhere((x) => x['id'] == n['id']);
    await saveLocalNotes();
    setState(() {});
  }

  Future<void> emptyAll(int count) async {
    final yes = await confirmDlg(context, 'Svuotare il cestino?',
        'Tutte le $count note nel cestino saranno cancellate per sempre.', 'Svuota');
    if (!yes || !mounted) return;
    localNotes.removeWhere((x) => x['deleted_at'] != null);
    await saveLocalNotes();
    if (mounted) toast(context, 'Cestino svuotato.');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = localNotes.where((n) => n['deleted_at'] != null).toList()
      ..sort((a, b) => (b['deleted_at'] ?? '').compareTo(a['deleted_at'] ?? ''));

    return Scaffold(
      appBar: header(),
      bottomNavigationBar: promoBar(),
      body: Column(children: [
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
                  onPressed: items.isEmpty ? null : () => emptyAll(items.length)),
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

  late DateTime? createdAt = dt(widget.note?['created_at']);
  late DateTime? updatedAt = dt(widget.note?['updated_at']);

  final sp = stt.SpeechToText();
  bool listening = false;
  DateTime lastHeard = DateTime.now();
  Timer? silenceTimer;
  int micSession = 0;
  DateTime lastStart = DateTime.fromMillisecondsSinceEpoch(0);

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

  Future<void> toggleMic() async {
    if (isDemoExpired) return;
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
    if (DateTime.now().difference(lastStart).inMilliseconds < 400) return;
    lastStart = DateTime.now();
    final s = secs[act];
    final id = ++micSession;
    var base = s.c.text;
    if (base.isNotEmpty && !base.endsWith(' ') && !base.endsWith('\n')) base = '$base ';
    var lastW = '';
    sp.listen(
      localeId: 'it_IT',
      pauseFor: const Duration(seconds: 10),
      listenFor: const Duration(minutes: 10),
      listenOptions: stt.SpeechListenOptions(partialResults: true),
      onResult: (r) {
        if (id != micSession || !mounted) return;
        final w = r.recognizedWords;
        if (w.isEmpty) return;
        lastHeard = DateTime.now();
        if (lastW.isNotEmpty && !sameUtterance(lastW, w)) {
          base = base + lastW + ' ';
        }
        lastW = w;
        setState(() => s.c.text = base + w);
      },
    );
  }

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

  Future<void> pickWhen(Sec s) async {
    if (isDemoExpired) return;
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

  void separa() {
    if (isDemoExpired) return;
    final s = Sec('');
    act = act + 1;
    if (act > secs.length) act = secs.length;
    secs.insert(act, s);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => s.f.requestFocus());
  }

  void removeSection(int i) {
    if (isDemoExpired || secs.length <= 1) return;
    secs.removeAt(i);
    if (act >= secs.length) act = secs.length - 1;
    setState(() {});
  }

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
    if (isDemoExpired) {
      if (close) closePage();
      return;
    }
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
    final nowIso = now.toUtc().toIso8601String();

    if (noteId == null) {
      noteId = '${now.millisecondsSinceEpoch}_${Random().nextInt(99999)}';
      createdAt = now;
      localNotes.add({
        'id': noteId,
        'title': title.text,
        'body': secs.map((s) => s.c.text).join('\n\n'),
        'sections': sections,
        'color': color,
        'remind': rems.isNotEmpty,
        'remind_at': rems.isEmpty ? null : rems.first.toUtc().toIso8601String(),
        'created_at': nowIso,
        'updated_at': nowIso,
        'deleted_at': null,
      });
    } else {
      final idx = localNotes.indexWhere((x) => x['id'] == noteId);
      if (idx >= 0) {
        localNotes[idx] = {
          ...localNotes[idx],
          'title': title.text,
          'body': secs.map((s) => s.c.text).join('\n\n'),
          'sections': sections,
          'color': color,
          'remind': rems.isNotEmpty,
          'remind_at': rems.isEmpty ? null : rems.first.toUtc().toIso8601String(),
          'updated_at': nowIso,
        };
      }
    }
    updatedAt = now;
    await saveLocalNotes();
    if (mounted) setState(() {});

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

  Future<void> remove() async {
    final yes = await confirmDlg(context, 'Spostare la nota nel cestino?',
        'Potrai ripristinarla dal Cestino. Il cestino tiene al massimo $trashMax note: oltre, le più vecchie si cancellano da sole.',
        'Sposta nel cestino');
    if (!yes) return;
    deleted = true;
    if (noteId != null) {
      final idx = localNotes.indexWhere((x) => x['id'] == noteId);
      if (idx >= 0) {
        localNotes[idx]['deleted_at'] = DateTime.now().toUtc().toIso8601String();
        await saveLocalNotes();
      }
      await cancelAll(noteId!);
      await purgeTrash();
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
          readOnly: isDemoExpired,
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
              onTap: isDemoExpired ? null : () => pickWhen(s),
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
          if (has && !isDemoExpired)
            IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Togli promemoria',
                onPressed: () => setState(() {
                      s.remind = false;
                      s.when = null;
                    })),
          if (secs.length > 1 && !isDemoExpired)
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
          floatingActionButton: isDemoExpired
              ? null
              : FloatingActionButton(
                  backgroundColor: listening ? Colors.red : navy,
                  foregroundColor: Colors.white,
                  onPressed: toggleMic,
                  child: Icon(listening ? Icons.stop : Icons.mic)),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            if (isDemoExpired)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(8),
                color: Colors.red.shade100,
                child: const Text('Modalità sola lettura: la demo è scaduta.',
                    style: TextStyle(fontWeight: FontWeight.w700, color: navy)),
              ),
            Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
              if (noteId != null)
                IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Sposta nel cestino', onPressed: remove),
              IconButton(
                  icon: Icon(searching ? Icons.search_off : Icons.search),
                  tooltip: 'Cerca nella nota',
                  onPressed: () => setState(() => searching = !searching)),
              if (!isDemoExpired) ...[
                OutlinedButton.icon(
                    onPressed: separa, icon: const Icon(Icons.call_split), label: const Text('Separa')),
                FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: navy),
                    onPressed: () => save(),
                    icon: const Icon(Icons.check),
                    label: const Text('Salva')),
              ],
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
                readOnly: isDemoExpired,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                decoration: const InputDecoration(hintText: 'Titolo', border: InputBorder.none)),
            for (var i = 0; i < secs.length; i++) sectionCard(i),
            const Divider(),
            if (!isDemoExpired)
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
