import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:nfc_manager/nfc_manager.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _url = String.fromEnvironment('SUPABASE_URL');
const _key = String.fromEnvironment('SUPABASE_ANON_KEY');
SupabaseClient get sb => Supabase.instance.client;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: _url, anonKey: _key);
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'محفظة NFC',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF0E7C66), useMaterial3: true),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: StreamBuilder<AuthState>(
          stream: sb.auth.onAuthStateChange,
          builder: (c, _) => sb.auth.currentSession == null ? const AuthPage() : const HomePage(),
        ),
      );
}

void toast(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

String errText(Object e) {
  final m = e is PostgrestException ? e.message : (e is AuthException ? e.message : e.toString());
  if (m.contains('insufficient funds')) return 'رصيدك لا يكفي.';
  if (m.contains('recipient not found')) return 'لا يوجد مستخدم بهذا البريد.';
  if (m.contains('same account')) return 'لا يمكنك التحويل لنفسك.';
  if (m.contains('tag not found')) return 'وسم غير معروف.';
  if (m.contains('Invalid login')) return 'البريد أو كلمة المرور غير صحيحة.';
  return 'تعذّرت العملية: $m';
}

Future<List<String>?> ask(BuildContext c, String title, List<String> labels,
    {List<TextInputType>? types}) {
  final ctrls = labels.map((_) => TextEditingController()).toList();
  return showDialog<List<String>>(
    context: c,
    builder: (_) => AlertDialog(
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < labels.length; i++)
          TextField(
              controller: ctrls[i],
              keyboardType: types?[i],
              decoration: InputDecoration(labelText: labels[i])),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
        FilledButton(
            onPressed: () => Navigator.pop(c, ctrls.map((t) => t.text.trim()).toList()),
            child: const Text('متابعة')),
      ],
    ),
  );
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final email = TextEditingController(), pass = TextEditingController();
  bool signup = false, busy = false;

  Future<void> go() async {
    setState(() => busy = true);
    try {
      if (signup) {
        final r = await sb.auth.signUp(email: email.text.trim(), password: pass.text);
        if (r.session == null && mounted) toast(context, 'تحقق من بريدك لتأكيد الحساب.');
      } else {
        await sb.auth.signInWithPassword(email: email.text.trim(), password: pass.text);
      }
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: ListView(padding: const EdgeInsets.all(24), children: [
            const SizedBox(height: 48),
            const Icon(Icons.nfc, size: 64),
            const SizedBox(height: 12),
            Text('محفظة NFC', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 32),
            TextField(controller: email, keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'البريد الإلكتروني')),
            const SizedBox(height: 12),
            TextField(controller: pass, obscureText: true,
                decoration: const InputDecoration(labelText: 'كلمة المرور (6 أحرف على الأقل)')),
            const SizedBox(height: 20),
            FilledButton(onPressed: busy ? null : go, child: Text(signup ? 'إنشاء حساب' : 'تسجيل الدخول')),
            TextButton(onPressed: () => setState(() => signup = !signup),
                child: Text(signup ? 'لدي حساب بالفعل' : 'إنشاء حساب جديد')),
          ]),
        ),
      );
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int balance = 0;
  List<Map<String, dynamic>> txs = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final w = await sb.from('wallets').select('balance').single();
      final t = await sb.from('transactions').select().order('created_at', ascending: false).limit(50);
      if (!mounted) return;
      setState(() {
        balance = (w['balance'] as num).toInt();
        txs = List<Map<String, dynamic>>.from(t);
        loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() => loading = false);
        toast(context, errText(e));
      }
    }
  }

  Future<void> send() async {
    final v = await ask(context, 'تحويل أموال', ['بريد المستلم', 'المبلغ (دج)'],
        types: [TextInputType.emailAddress, TextInputType.number]);
    final amt = int.tryParse(v?[1] ?? '');
    if (v == null || amt == null || amt <= 0) return;
    try {
      await sb.rpc('transfer', params: {'p_email': v[0], 'p_amount': amt});
      if (mounted) toast(context, 'تم التحويل.');
      load();
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
  }

  String? readTag(NfcTag tag) {
    final ndef = Ndef.from(tag);
    final msg = ndef?.cachedMessage;
    if (msg == null || msg.records.isEmpty) return null;
    final p = msg.records.first.payload;
    if (p.isEmpty) return null;
    final lang = p[0] & 0x3F;
    return utf8.decode(p.sublist(1 + lang));
  }

  Future<void> pay() async {
    if (!await NfcManager.instance.isAvailable()) {
      toast(context, 'NFC غير متاح أو غير مفعّل في هاتفك.');
      return;
    }
    toast(context, 'قرّب الهاتف من وسم الدفع.');
    NfcManager.instance.startSession(onDiscovered: (tag) async {
      final text = readTag(tag);
      await NfcManager.instance.stopSession();
      if (!mounted) return;
      if (text == null || !text.startsWith('DZPAY|')) {
        toast(context, 'هذا ليس وسم دفع.');
        return;
      }
      final id = text.substring(6);
      try {
        final info = await sb.rpc('tag_info', params: {'p_tag': id});
        if (info is! List || info.isEmpty) throw Exception('tag not found');
        final name = info[0]['name'], amt = info[0]['amount'];
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text('دفع $amt دج'),
            content: Text('إلى: $name'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('تأكيد الدفع')),
            ],
          ),
        );
        if (ok != true) return;
        await sb.rpc('pay_tag', params: {'p_tag': id});
        if (mounted) toast(context, 'تم الدفع.');
        load();
      } catch (e) {
        if (mounted) toast(context, errText(e));
      }
    });
  }

  Future<void> receive() async {
    final v = await ask(context, 'وسم استلام جديد', ['اسم المتجر', 'المبلغ (دج)'],
        types: [TextInputType.text, TextInputType.number]);
    final amt = int.tryParse(v?[1] ?? '');
    if (v == null || v[0].isEmpty || amt == null || amt <= 0) return;
    if (!await NfcManager.instance.isAvailable()) {
      toast(context, 'NFC غير متاح أو غير مفعّل في هاتفك.');
      return;
    }
    try {
      final id = await sb.rpc('create_tag', params: {'p_name': v[0], 'p_amount': amt});
      if (!mounted) return;
      toast(context, 'قرّب وسم NFC فارغًا من الهاتف لكتابته.');
      NfcManager.instance.startSession(onDiscovered: (tag) async {
        final ndef = Ndef.from(tag);
        if (ndef == null || !ndef.isWritable) {
          await NfcManager.instance.stopSession(errorMessage: 'الوسم غير قابل للكتابة');
          if (mounted) toast(context, 'الوسم غير قابل للكتابة.');
          return;
        }
        try {
          await ndef.write(NdefMessage([NdefRecord.createText('DZPAY|$id')]));
          await NfcManager.instance.stopSession();
          if (mounted) toast(context, 'تمت كتابة الوسم.');
        } catch (_) {
          await NfcManager.instance.stopSession(errorMessage: 'فشلت الكتابة');
          if (mounted) toast(context, 'فشلت الكتابة. أعد المحاولة.');
        }
      });
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = sb.auth.currentUser?.id;
    return Scaffold(
      appBar: AppBar(title: const Text('محفظتي'), actions: [
        IconButton(icon: const Icon(Icons.logout), tooltip: 'تسجيل الخروج', onPressed: () => sb.auth.signOut()),
      ]),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            color: Theme.of(context).colorScheme.primary,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('الرصيد المتاح', style: TextStyle(color: Theme.of(context).colorScheme.onPrimary)),
                Text(loading ? '...' : '$balance دج',
                    style: TextStyle(fontSize: 38, fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.onPrimary)),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: pay, icon: const Icon(Icons.nfc), label: const Text('ادفع بلمسة')),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: send, icon: const Icon(Icons.send), label: const Text('حوّل'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton.icon(onPressed: receive, icon: const Icon(Icons.sell), label: const Text('استلم'))),
          ]),
          const SizedBox(height: 16),
          const Text('آخر العمليات', style: TextStyle(fontWeight: FontWeight.bold)),
          if (txs.isEmpty && !loading) const Padding(padding: EdgeInsets.all(16), child: Text('لا توجد عمليات بعد.')),
          for (final t in txs)
            Builder(builder: (_) {
              final out = t['from_user'] == me;
              final k = t['kind'];
              final title = k == 'payment'
                  ? (out ? 'دفع إلى ${t['note']}' : 'دفعة من زبون (${t['note']})')
                  : (out ? 'تحويل إلى ${t['note']}' : 'تحويل وارد');
              return ListTile(
                title: Text(title),
                subtitle: Text(DateTime.parse(t['created_at']).toLocal().toString().substring(0, 16)),
                trailing: Text('${out ? '−' : '+'}${t['amount']} دج',
                    style: TextStyle(fontWeight: FontWeight.bold, color: out ? Colors.red.shade700 : Colors.green.shade700)),
              );
            }),
        ]),
      ),
    );
  }
}
