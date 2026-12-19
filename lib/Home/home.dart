import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_phone_direct_caller/flutter_phone_direct_caller.dart';
import 'package:geolocator/geolocator.dart';
import 'package:raksha/pages/profile.dart';
import 'package:raksha/pages/shield_recordings_page.dart';
import 'package:raksha/pages/shield_video_page.dart';
import 'package:raksha/models/shield_recording.dart';
import 'package:raksha/services/contacts_store.dart';
import 'package:raksha/services/shield_mode_controller.dart';
import 'package:raksha/services/sos_service.dart';
import 'package:raksha/tools/emergency_contacts.dart';
import 'package:raksha/utils/circular_reveal_route.dart';
import 'package:raksha/utils/colors.dart';
import 'package:url_launcher/url_launcher.dart';

import '../Map/map.dart';

// ─── Look & feel ────────────────────────────────────────────────────────────

class _Ui {
  static const bg = Color(0xFFF6F6F8);
  static const ink = Color(0xFF1B2336);
  static const muted = Color(0xFF666C7A);
  static const line = Color(0xFFE3E5EA);
  static const sos = Color(0xFFD8433F);
  static const sage = Color(0xFFE8F0E6);
  static const sageLine = Color(0xFFD0DFCB);
  static const sageInk = Color(0xFF2E5B39);
  static const policeTint = Color(0xFFE5ECF6);
  static const policeInk = Color(0xFF244A7B);
  static const helpTint = Color(0xFFEDE7F5);
  static const helpInk = Color(0xFF4B3C7A);
}

// ─── Home page ──────────────────────────────────────────────────────────────

class HomePage extends StatefulWidget {
  /// Lets the "Plan a safer route" card switch the bottom bar to Navigate.
  final VoidCallback? onOpenNavigate;
  const HomePage({super.key, this.onOpenNavigate});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final GlobalKey _profileIconKey = GlobalKey();
  final ShieldModeController _shieldState = ShieldModeController.instance;
  List<Map<String, String>> _contacts = [];
  // SOS runs in this order: 1) text everyone (silent), 2) WhatsApp the first
  // contact, 3) call the first contact. Steps 2 and 3 need another app on
  // screen, so each runs once the user is back in Raksha from the one before.
  final List<Future<bool> Function()> _sosQueue = [];
  bool _sosAwaitingReturn = false;
  bool _sosBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _shieldState.addListener(_onShieldChanged);
    unawaited(_shieldState.refreshRecordings());
    _loadContacts();
  }

  void _onShieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shieldState.removeListener(_onShieldChanged);
    SosService.stopTracking();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      SosService.stopTracking(); // do not drain the battery in the background
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    _loadContacts(); // also restarts the warm GPS fix
    if (_sosAwaitingReturn) {
      _sosAwaitingReturn = false;
      _runSosSteps();
    }
  }

  Future<void> _loadContacts() async {
    final list = await ContactsStore.load();
    if (!mounted) return;
    setState(() => _contacts = list);
    // Ask for location / SMS permission now, not in the middle of an emergency.
    if (list.isNotEmpty) SosService.prepare();
  }

  // ─── Greeting ─────────────────────────────────────────────────────────────

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  /// First name from the signed-in account, if there is one.
  String? _firstName() {
    try {
      final n = FirebaseAuth.instance.currentUser?.displayName?.trim();
      if (n == null || n.isEmpty) return null;
      return n.split(' ').first;
    } catch (_) {
      return null;
    }
  }

  // ─── Calling / opening other apps ─────────────────────────────────────────

  /// Starts a call. Returns false if neither a direct call nor the dialer worked.
  Future<bool> _callNumber(String number) async {
    try {
      final ok = await FlutterPhoneDirectCaller.callNumber(number);
      if (ok == true) return true;
    } catch (e) {
      debugPrint('Direct call failed: $e');
    }
    // Fallback: open the dialer with the number filled in.
    try {
      final launched = await launchUrl(Uri(scheme: 'tel', path: number));
      if (launched) return true;
    } catch (e) {
      debugPrint('Dialer fallback failed: $e');
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not place the call.')),
      );
    }
    return false;
  }

  // ─── SOS ──────────────────────────────────────────────────────────────────

  Future<void> _onSos() async {
    if (_sosBusy) return;
    _sosBusy = true;
    try {
      final contacts = await ContactsStore.load();
      if (contacts.isEmpty) {
        _promptAddContact();
        return;
      }
      if (!mounted) return;
      // GPS starts now and keeps running while the short countdown is shown.
      final pending = SosService.currentLocation();
      final go = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _SosCountdownDialog(
          location: pending,
          contactName: contacts.first['name'] ?? '',
        ),
      );
      if (go != true || !mounted) return;
      await _sendSos(contacts, pending);
    } finally {
      _sosBusy = false;
    }
  }

  Future<void> _sendSos(
      List<Map<String, String>> contacts, Future<Position?> pending) async {
    final position = await SosService.resolve(pending);
    final smsText =
        SosService.message(position); // current location, no internet
    final waText = SosService.whatsappMessage(position);
    if (position == null) _explainNoLocation();
    final numbers = contacts
        .map((c) => c['number'] ?? '')
        .where((n) => n.trim().isNotEmpty)
        .toList();
    final first = contacts.first['number'] ?? '';

    // 1) Text everyone straight from the phone. Works without internet.
    final sent = await SosService.sendSmsSilently(numbers, smsText);

    // 2) The rest needs another app on screen, one after the other:
    //    SMS app (only if the silent SMS did not work) -> WhatsApp -> call.
    _sosQueue.clear();
    if (sent == 0) {
      _sosQueue
          .add(() => _tryOpen(SosService.smsComposerUri(numbers, smsText)));
    }
    _sosQueue.add(() => _tryOpen(SosService.whatsappUri(first, waText)));
    _sosQueue.add(() => _callNumber(first));
    await _runSosSteps();
  }

  /// Tells the user why no location went out, with a shortcut to fix it.
  void _explainNoLocation() {
    if (!mounted) return;
    final issue = SosService.lastIssue;
    final fixable = issue == LocationIssue.servicesOff ||
        issue == LocationIssue.denied ||
        issue == LocationIssue.deniedForever;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content:
            Text('${SosService.issueText(issue)} SOS was sent without it.'),
        action: fixable
            ? SnackBarAction(
                label: 'Fix',
                onPressed: () => SosService.openFix(issue),
              )
            : null,
      ),
    );
  }

  /// Runs the next steps. A step returns true when it put another app on
  /// screen; we then wait for the user to come back (see
  /// didChangeAppLifecycleState). A step that failed to open is skipped.
  Future<void> _runSosSteps() async {
    while (_sosQueue.isNotEmpty) {
      final step = _sosQueue.removeAt(0);
      _sosAwaitingReturn = true;
      final leftApp = await step();
      if (leftApp) return;
      _sosAwaitingReturn = false;
    }
    _sosAwaitingReturn = false;
  }

  Future<bool> _tryOpen(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Could not open $uri: $e');
      return false;
    }
  }

  void _promptAddContact() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add an emergency contact'),
        content: const Text(
          'SOS calls your first emergency contact and shares your location with them. Add someone you trust to use it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _openContacts();
            },
            child: const Text('Add contact'),
          ),
        ],
      ),
    );
  }

  Future<void> _openContacts() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EmergencyContactsPage()),
    );
    _loadContacts();
  }

  // ─── Helpline sheets ──────────────────────────────────────────────────────

  void _showHelplineSheet(String title, List<List<String>> items) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: _Ui.ink)),
                ),
              ),
              for (final h in items)
                ListTile(
                  leading: const Icon(Icons.call_outlined, color: _Ui.sageInk),
                  title: Text(h[0]),
                  trailing: Text(h[1],
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _callNumber(h[1]);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  void _showPoliceSheet() => _showHelplineSheet('Police', const [
        ['Police', '100'],
        ['Emergency response (police, fire, medical)', '112'],
      ]);

  void _showWomenSheet() => _showHelplineSheet('Women helplines', const [
        ['Women Helpline (Domestic Abuse)', '181'],
        ['Women in Distress', '1091'],
        ['NCW Women Helpline', '7827170170'],
        ['Cyber Crime Helpline', '1930'],
        ['Child Helpline', '1098'],
      ]);

  // ─── Shield ───────────────────────────────────────────────────────────────

  Future<void> _openShieldModeSheet() async {
    _shieldState.clearError();
    final openVideo = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ShieldModeSheet(
        shieldState: _shieldState,
        onOpenRecordings: _openShieldRecordings,
      ),
    );
    if (!mounted) return;
    final error = _shieldState.lastError;
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error)),
      );
    }
    if (openVideo != true ||
        !_shieldState.shieldActive ||
        !_shieldState.videoEnabled) {
      return;
    }

    await Navigator.of(context).push<ShieldRecording?>(
      MaterialPageRoute(
        builder: (_) => ShieldVideoPage(
          service: _shieldState.createVideoService(),
        ),
      ),
    );
    if (!mounted) return;
    await _shieldState.finishVideoSession();
    await _shieldState.refreshRecordings();
  }

  Future<void> _openShieldRecordings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ShieldRecordingsPage(
          store: ShieldModeController.instance.recordingsStore,
          onChanged: () => _shieldState.refreshRecordings(),
        ),
      ),
    );
    await _shieldState.refreshRecordings();
  }

  // ─── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor:
          Color(ColorsValue().primary), // same as behind the curved bar
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 84),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(),
              const SizedBox(height: 8),
              _buildHero(),
              const SizedBox(height: 4),
              _buildSosCard(),
              const SizedBox(height: 12),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _helpCard(
                        icon: Icons.local_police_outlined,
                        tint: _Ui.policeTint,
                        ink: _Ui.policeInk,
                        title: 'Police',
                        number: '100 or 112',
                        caption: 'Choose a number to call',
                        onTap: _showPoliceSheet,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _helpCard(
                        icon: Icons.support_agent,
                        tint: _Ui.helpTint,
                        ink: _Ui.helpInk,
                        title: 'Women\'s helpline',
                        number: '181',
                        caption: 'Support and guidance',
                        onTap: _showWomenSheet,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _buildRouteCard(),
              const SizedBox(height: 12),
              _buildContactsRow(),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openProfile() async {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final renderBox =
        _profileIconKey.currentContext?.findRenderObject() as RenderBox?;
    final navBox =
        Navigator.of(context).context.findRenderObject() as RenderBox?;
    final screenSize = MediaQuery.sizeOf(context);
    final Offset origin = renderBox != null && renderBox.hasSize
        ? renderBox.localToGlobal(
            renderBox.size.center(Offset.zero),
            ancestor: navBox,
          )
        : Offset(screenSize.width / 2, screenSize.height / 2);

    await Navigator.push(
      context,
      CircularRevealPageRoute(
        origin: origin,
        builder: (_) => const ProfilePage(),
      ),
    );
    _loadContacts();
  }

  Widget _buildHeader() {
    final name = _firstName();
    final greeting = name == null ? _greeting() : '${_greeting()}, $name';
    final shieldOn = _shieldState.shieldActive;
    return Row(
      children: [
        InkWell(
          key: _profileIconKey,
          customBorder: const CircleBorder(),
          onTap: _openProfile,
          child: Container(
            width: 42,
            height: 42,
            decoration: const BoxDecoration(
              color: Color(0xFFE6E8EF),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person_outline, color: _Ui.ink, size: 24),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            greeting,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 18, fontWeight: FontWeight.w600, color: _Ui.ink),
          ),
        ),
        const SizedBox(width: 8),
        GestureDetector(
          onTap: _openShieldModeSheet,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: shieldOn ? _Ui.sage : Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: shieldOn ? _Ui.sageLine : _Ui.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.shield_outlined,
                    size: 16, color: shieldOn ? _Ui.sageInk : _Ui.muted),
                const SizedBox(width: 6),
                Text(
                  shieldOn ? 'Shield on' : 'Shield off',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: shieldOn ? _Ui.sageInk : _Ui.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // Heading on the left, illustration melting into the page on the right.
  // The picture is assets/images/hero_woman.png; without it the heading
  // simply stands alone.
  Widget _buildHero() {
    const imageHeight = 206.0;
    const imageWidth = imageHeight * 373 / 411; // the artwork's proportions
    return SizedBox(
      height: imageHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -20, // runs to the screen edge, like the mockup
            bottom: 0,
            width: imageWidth,
            height: imageHeight,
            child: Image.asset(
              'assets/images/hero_woman.png',
              fit: BoxFit.contain,
              alignment: Alignment.bottomRight,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
          const Positioned(
            left: 0,
            top: 22,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Your safety,\nin your hands',
                  style: TextStyle(
                      fontSize: 27,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: _Ui.ink),
                ),
                SizedBox(height: 8),
                Text(
                  'Help is always\nwithin reach.',
                  style:
                      TextStyle(fontSize: 15, height: 1.35, color: _Ui.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSosCard() {
    return Material(
      color: _Ui.sos,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _onSos,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 14, 18),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child:
                    const Icon(Icons.phone_in_talk, color: _Ui.sos, size: 26),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Send SOS',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Colors.white),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Shares your location, then calls your first contact.',
                      style: TextStyle(
                          fontSize: 13, height: 1.3, color: Colors.white),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.white, size: 26),
            ],
          ),
        ),
      ),
    );
  }

  Widget _helpCard({
    required IconData icon,
    required Color tint,
    required Color ink,
    required String title,
    required String number,
    required String caption,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: _Ui.line),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: tint,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, color: ink, size: 21),
                  ),
                  const Spacer(),
                  const Icon(Icons.chevron_right, color: _Ui.muted, size: 22),
                ],
              ),
              const SizedBox(height: 12),
              Text(title,
                  style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: _Ui.ink)),
              const SizedBox(height: 2),
              Text(number,
                  style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: _Ui.ink)),
              const SizedBox(height: 2),
              Text(caption,
                  style: const TextStyle(fontSize: 12.5, color: _Ui.muted)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRouteCard() {
    const cardFill = Color(0xFFF4F5EF);
    const cardLine = Color(0xFFE3E7DD);
    const buttonFill = Color(0xFFD5E4CF);
    const greenInk = Color(0xFF1F5B33);

    return Material(
      color: cardFill,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: cardLine),
      ),
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const MapPage(),
            ),
          );
        },
        child: SizedBox(
          height: 140,
          child: Stack(
            children: [
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                child: Image.asset(
                  'assets/images/route_art.png',
                  fit: BoxFit.fitHeight,
                  alignment: Alignment.centerRight,
                  errorBuilder: (_, __, ___) =>
                      const SizedBox(width: 160, child: _RouteArt()),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(
                        color: Color(0xFFDCE8D6),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.pin_drop_outlined,
                        color: greenInk,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 80),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Plan a safer route',
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                color: _Ui.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Choose a route that prioritizes safety',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.3,
                                color: _Ui.muted,
                              ),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: buttonFill,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Navigate',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: greenInk,
                                    ),
                                  ),
                                  SizedBox(width: 6),
                                  Icon(
                                    Icons.arrow_forward,
                                    size: 16,
                                    color: greenInk,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContactsRow() {
    final n = _contacts.length;
    final subtitle = n == 0
        ? 'Add someone you trust'
        : (n == 1 ? '1 contact added' : '$n contacts added');
    return Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: _Ui.line),
      ),
      child: InkWell(
        onTap: _openContacts,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              const Icon(Icons.group_outlined, color: _Ui.ink, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Emergency contacts',
                      style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: _Ui.ink),
                    ),
                    const SizedBox(height: 1),
                    Text(subtitle,
                        style:
                            const TextStyle(fontSize: 12.5, color: _Ui.muted)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: _Ui.muted),
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Mini map for the route card ────────────────────────────────────────────

class _RouteArt extends StatelessWidget {
  const _RouteArt();

  // Route as fractions of the art's size, start to destination.
  static const _route = [
    Offset(0.16, 0.80),
    Offset(0.42, 0.74),
    Offset(0.58, 0.48),
    Offset(0.78, 0.38),
    Offset(0.84, 0.24),
  ];

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      // fades the map into the card on its left side
      shaderCallback: (rect) => const LinearGradient(
        colors: [Color(0x00000000), Color(0xFF000000)],
        stops: [0.0, 0.45],
      ).createShader(rect),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final h = box.maxHeight;
          Offset at(Offset f) => Offset(w * f.dx, h * f.dy);
          final start = at(_route.first);
          final end = at(_route.last);
          final shield = at(const Offset(0.50, 0.26));
          return Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(painter: _MiniMapPainter(_route)),
              ),
              Positioned(
                left: shield.dx - 17,
                top: shield.dy - 17,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    color: Color(0xFFCFE2CB),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.shield, size: 19, color: _Ui.sageInk),
                ),
              ),
              Positioned(
                left: start.dx - 9,
                top: start.dy - 9,
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: const Color(0xFF4A86E8),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: const [
                      BoxShadow(color: Color(0x33000000), blurRadius: 3),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: end.dx - 16,
                top: end.dy - 32,
                child: const Icon(Icons.location_on, size: 32, color: _Ui.sos),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MiniMapPainter extends CustomPainter {
  final List<Offset> route;
  const _MiniMapPainter(this.route);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // ground
    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xFFDCE8D8));

    // streets: a tilted grid
    canvas.save();
    canvas.translate(w / 2, h / 2);
    canvas.rotate(-0.5);
    final avenue = Paint()
      ..color = Colors.white.withOpacity(0.85)
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    final street = Paint()
      ..color = Colors.white.withOpacity(0.75)
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    for (var i = -6; i <= 6; i++) {
      canvas.drawLine(
          Offset(-w * 1.5, i * 34.0), Offset(w * 1.5, i * 34.0), avenue);
      canvas.drawLine(
          Offset(i * 40.0, -h * 1.5), Offset(i * 40.0, h * 1.5), street);
    }
    canvas.restore();

    // a few trees
    final tree = Paint()..color = const Color(0xFFBCD5B6);
    canvas.drawCircle(Offset(w * 0.90, h * 0.74), w * 0.10, tree);
    canvas.drawCircle(Offset(w * 0.78, h * 0.88), w * 0.075, tree);
    canvas.drawCircle(Offset(w * 0.26, h * 0.20), w * 0.07, tree);

    // the route
    final path = Path()..moveTo(w * route.first.dx, h * route.first.dy);
    for (final p in route.skip(1)) {
      path.lineTo(w * p.dx, h * p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withOpacity(0.7),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF5B8E69),
    );
  }

  @override
  bool shouldRepaint(covariant _MiniMapPainter old) => false;
}

// ─── SOS countdown ──────────────────────────────────────────────────────────
// A short, cancellable pause so an accidental tap does not call anyone. It
// also gives GPS a few seconds to find the location.

class _SosCountdownDialog extends StatefulWidget {
  final Future<Position?> location;
  final String contactName;
  const _SosCountdownDialog({
    required this.location,
    required this.contactName,
  });

  @override
  State<_SosCountdownDialog> createState() => _SosCountdownDialogState();
}

class _SosCountdownDialogState extends State<_SosCountdownDialog> {
  static const int _countdown = 3;
  static const int _maxExtraWait = 8;

  int _left = _countdown;
  int _extra = 0;
  bool _locationDone = false;
  bool _locationFound = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.location.then((p) {
      if (!mounted) return;
      setState(() {
        _locationDone = true;
        _locationFound = p != null;
      });
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_left > 0) {
        setState(() => _left--);
        if (_left > 0) return;
      }
      // Countdown over: go once the location is known, or after a short wait.
      if (_locationDone || _extra >= _maxExtraWait) {
        t.cancel();
        Navigator.of(context).pop(true);
      } else {
        setState(() => _extra++);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _left == 0 && !_locationDone;
    final status = !_locationDone
        ? 'Getting your location...'
        : (_locationFound
            ? 'Location found'
            : '${SosService.issueText(SosService.lastIssue)} Sending without it.');
    final who =
        widget.contactName.isEmpty ? 'your first contact' : widget.contactName;

    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Sending SOS',
              style: TextStyle(
                  fontSize: 18, fontWeight: FontWeight.w600, color: _Ui.ink),
            ),
            const SizedBox(height: 6),
            Text(
              'We will text your contacts your location, open WhatsApp (tap + > Location > Share live location, then send), and call $who when you are back.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 13.5, height: 1.35, color: _Ui.muted),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: 76,
              height: 76,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 76,
                    height: 76,
                    child: CircularProgressIndicator(
                      value: waiting ? null : _left / _countdown,
                      strokeWidth: 5,
                      backgroundColor: _Ui.line,
                      valueColor: const AlwaysStoppedAnimation<Color>(_Ui.sos),
                    ),
                  ),
                  if (!waiting)
                    Text('$_left',
                        style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            color: _Ui.ink)),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(status,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: _Ui.muted)),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _Ui.ink,
                      side: const BorderSide(color: _Ui.line),
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _Ui.sos,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    child: const Text('Send now'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Shield Mode Bottom Sheet ─────────────────────────────────────────────────

class _ShieldModeSheet extends StatefulWidget {
  final ShieldModeController shieldState;
  final Future<void> Function() onOpenRecordings;
  const _ShieldModeSheet({
    required this.shieldState,
    required this.onOpenRecordings,
  });

  @override
  State<_ShieldModeSheet> createState() => _ShieldModeSheetState();
}

class _ShieldModeSheetState extends State<_ShieldModeSheet> {
  late bool _shieldActive;
  late bool _audio;
  late bool _video;
  late bool _location;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.shieldState.addListener(_onControllerChanged);
    _shieldActive = widget.shieldState.shieldActive;
    _audio = widget.shieldState.audioEnabled;
    _video = widget.shieldState.videoEnabled;
    _location = widget.shieldState.locationEnabled;
  }

  @override
  void dispose() {
    widget.shieldState.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _applyAndClose() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.shieldState.applyPreferences(
        active: _shieldActive,
        audio: _audio,
        video: _video,
        location: _location,
      );
      if (mounted) Navigator.pop(context, _shieldActive && _video);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update Shield Mode: $error')),
      );
    }
  }

  Future<void> _openRecordings() async {
    await widget.onOpenRecordings();
    if (mounted) await widget.shieldState.refreshRecordings();
  }

  Future<void> _openLocationSettings() async {
    final error = widget.shieldState.lastError?.toLowerCase() ?? '';
    if (error.contains('location services') ||
        error.contains('turn on location')) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.9),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle bar
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 20),

            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _shieldActive
                        ? const Color(0xFF1565C0)
                        : Colors.grey.shade200,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.shield,
                    color: _shieldActive ? Colors.white : Colors.grey.shade500,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Shield Mode",
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: Colors.black87,
                        ),
                      ),
                      Text(
                        "Live tracking & recording protection",
                        style: TextStyle(
                          fontSize: 12.5,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                ),
                // Master toggle
                Switch(
                  value: _shieldActive,
                  onChanged: _busy
                      ? null
                      : (val) => setState(() => _shieldActive = val),
                  activeThumbColor: const Color(0xFF1565C0),
                ),
              ],
            ),

            const SizedBox(height: 24),
            const Divider(height: 1),
            const SizedBox(height: 20),

            // Tracker options
            AnimatedOpacity(
              opacity: _shieldActive ? 1.0 : 0.4,
              duration: const Duration(milliseconds: 300),
              child: AbsorbPointer(
                absorbing: !_shieldActive || _busy,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Choose what to track",
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.grey.shade600,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _TrackerTile(
                      icon: Icons.mic_rounded,
                      iconColor: const Color(0xFFE53935),
                      iconBg: const Color(0xFFFFEBEE),
                      title: "Audio Recording",
                      subtitle:
                          "Records to this device; continues in the background where supported.",
                      value: _audio,
                      onChanged: (val) => setState(() {
                        _audio = val;
                        if (val) _video = false;
                      }),
                    ),
                    const SizedBox(height: 12),
                    _TrackerTile(
                      icon: Icons.videocam_rounded,
                      iconColor: const Color(0xFF7B1FA2),
                      iconBg: const Color(0xFFF3E5F5),
                      title: "Video Recording",
                      subtitle:
                          "Records with the selected camera while this screen stays open; no audio.",
                      value: _video,
                      onChanged: (val) => setState(() {
                        _video = val;
                        if (val) _audio = false;
                      }),
                    ),
                    const SizedBox(height: 12),
                    _TrackerTile(
                      icon: Icons.location_on_rounded,
                      iconColor: const Color(0xFF2E7D32),
                      iconBg: const Color(0xFFE8F5E9),
                      title: "Live Location",
                      subtitle:
                          "Fetches coordinates about every 4 seconds; keeps them on this device.",
                      value: _location,
                      onChanged: (val) => setState(() => _location = val),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 28),

            AnimatedBuilder(
              animation: widget.shieldState,
              builder: (context, _) {
                final position = widget.shieldState.latestPosition;
                final updatedAt = widget.shieldState.positionUpdatedAt;
                return Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE3F2FD),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            widget.shieldState.shieldActive
                                ? Icons.shield
                                : Icons.info_outline,
                            color: const Color(0xFF1565C0),
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.shieldState.shieldActive
                                  ? 'Shield Mode is active'
                                  : 'Nothing is recording or tracking',
                              style: const TextStyle(
                                color: Color(0xFF1565C0),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        widget.shieldState.isAudioRecording
                            ? 'Audio recording is active.'
                            : 'Audio recording is off.',
                        style: const TextStyle(color: Color(0xFF244A7B)),
                      ),
                      if (_video && _shieldActive)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                            'Video opens in a foreground recording screen; audio stays off.',
                            style: TextStyle(color: Color(0xFF244A7B)),
                          ),
                        ),
                      if (_location && _shieldActive) ...[
                        const SizedBox(height: 4),
                        Text(
                          widget.shieldState.isLocationTracking
                              ? position == null
                                  ? 'Waiting for a location fix…'
                                  : '${position.latitude.toStringAsFixed(6)}, ${position.longitude.toStringAsFixed(6)}'
                              : 'Location tracking is not active.',
                          style: const TextStyle(color: Color(0xFF244A7B)),
                        ),
                        if (updatedAt != null)
                          Text(
                            'Updated ${updatedAt.toLocal().toString().substring(11, 19)}',
                            style: const TextStyle(
                              color: Color(0xFF244A7B),
                              fontSize: 12,
                            ),
                          ),
                        const Text(
                          'Background update timing may be limited by your phone.',
                          style: TextStyle(
                            color: Color(0xFF244A7B),
                            fontSize: 12,
                          ),
                        ),
                      ],
                      if (widget.shieldState.lastError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          widget.shieldState.lastError!,
                          style: TextStyle(color: Colors.red.shade800),
                        ),
                        TextButton(
                          onPressed: _openLocationSettings,
                          child: const Text('Open device settings'),
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        'Recordings and coordinates stay on this device. Nothing is uploaded or sent to contacts.',
                        style: TextStyle(
                          color: Color(0xFF1565C0),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),

            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _openRecordings,
              icon: const Icon(Icons.folder_open),
              label: Text(
                'View local recordings (${widget.shieldState.recordings.length})',
              ),
            ),

            const SizedBox(height: 20),

            // Apply button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _busy ? null : _applyAndClose,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1565C0),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  elevation: 0,
                ),
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : Text(
                        _shieldActive
                            ? "Activate Shield Mode"
                            : "Save Preferences",
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Tracker Tile Widget ──────────────────────────────────────────────────────

class _TrackerTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _TrackerTile({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: value ? iconBg.withValues(alpha: 0.5) : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color:
              value ? iconColor.withValues(alpha: 0.3) : Colors.grey.shade200,
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: value ? iconBg : Colors.grey.shade200,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon,
                color: value ? iconColor : Colors.grey.shade400, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: value ? Colors.black87 : Colors.grey.shade500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade500),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: iconColor,
          ),
        ],
      ),
    );
  }
}
