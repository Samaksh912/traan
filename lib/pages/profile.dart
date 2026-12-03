import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:raksha/pages/loginpage.dart';
import 'package:raksha/services/authservice.dart';
import 'package:raksha/services/contacts_store.dart';
import 'package:raksha/tools/emergency_contacts.dart';
import 'package:raksha/utils/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ─── Look & feel (matches HomePage) ───────────────────────────────────────────

class _Ui {
  static const bg = Color(0xFFF6F6F8);
  static const ink = Color(0xFF1B2336);
  static const muted = Color(0xFF666C7A);
  static const line = Color(0xFFE3E5EA);
  static const sos = Color(0xFFD8433F);
  static const sosTint = Color(0xFFFBEAE9);
  static const sosLine = Color(0xFFF3D0CE);
  static const routeFill = Color(0xFFF4F5EF);
  static const routeLine = Color(0xFFE3E7DD);
  static const routeCircle = Color(0xFFDCE8D6);
  static const routeButton = Color(0xFFD5E4CF);
  static const routeInk = Color(0xFF1F5B33);
  static const policeTint = Color(0xFFE5ECF6);
  static const policeInk = Color(0xFF244A7B);
}

// ─── Profile Page ─────────────────────────────────────────────────────────────

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  static const _nameKey = 'profile_name';
  static const _contactKey = 'profile_contact';
  static const _avatarKey = 'profile_avatar';

  static const _defaultName = 'Raksha User';
  static const _defaultContact = 'Add phone number';
  static const _defaultAvatar = 'assets/images/avatar.jpg';

  static const List<String> _avatarAssets = [
    'assets/images/avatar.jpg',
    'assets/images/avtar.png',
    'assets/images/girl_badge.png',
  ];

  String _name = _defaultName;
  String _contactNumber = _defaultContact;
  String _selectedAvatar = _defaultAvatar;
  String? _photoUrl;
  List<Map<String, String>> _contacts = [];
  bool _loading = true;
  bool _signingOut = false;

  final AuthService _authService = AuthService();

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    User? user;
    try {
      user = FirebaseAuth.instance.currentUser;
    } catch (e) {
      debugPrint('FirebaseAuth unavailable: $e');
    }

    String loadedName = user?.displayName?.trim().isNotEmpty == true
        ? user!.displayName!.trim()
        : _defaultName;
    String loadedContact = user?.phoneNumber?.trim().isNotEmpty == true
        ? user!.phoneNumber!.trim()
        : _defaultContact;
    String loadedAvatar =
        user?.photoURL?.isNotEmpty == true ? 'network' : _defaultAvatar;

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedName = prefs.getString(_nameKey)?.trim();
      final savedContact = prefs.getString(_contactKey)?.trim();
      final savedAvatar = prefs.getString(_avatarKey)?.trim();

      if (savedName != null && savedName.isNotEmpty) loadedName = savedName;
      if (savedContact != null && savedContact.isNotEmpty) {
        loadedContact = savedContact;
      }
      if (savedAvatar != null && savedAvatar.isNotEmpty) {
        loadedAvatar = savedAvatar;
      }
    } catch (e) {
      debugPrint('Error loading profile prefs: $e');
    }

    List<Map<String, String>> contacts = [];
    try {
      contacts = await ContactsStore.load();
    } catch (e) {
      debugPrint('Error loading contacts: $e');
    }

    if (!mounted) return;
    setState(() {
      _name = loadedName;
      _contactNumber = loadedContact;
      _photoUrl = user?.photoURL;
      _selectedAvatar =
          (loadedAvatar == 'network' && (_photoUrl == null || _photoUrl!.isEmpty))
              ? _defaultAvatar
              : loadedAvatar;
      _contacts = contacts;
      _loading = false;
    });
  }

  Future<bool> _savePref(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ok = await prefs.setString(key, value);
      if (!ok) _showError('Could not save changes. Please try again.');
      return ok;
    } catch (e) {
      debugPrint('Error saving $key: $e');
      _showError('Could not save changes. Please try again.');
      return false;
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openContacts() async {
    try {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const EmergencyContactsPage()),
      );
      final contacts = await ContactsStore.load();
      if (!mounted) return;
      setState(() => _contacts = contacts);
    } catch (e) {
      debugPrint('Error opening emergency contacts: $e');
      _showError('Could not open emergency contacts.');
    }
  }

  // ─── Editors ────────────────────────────────────────────────────────────────

  Future<void> _editName() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _EditFieldDialog(
        field: 'Name',
        initialValue: _name == _defaultName ? '' : _name,
        keyboardType: TextInputType.name,
        capitalization: TextCapitalization.words,
        validator: (value) {
          if (value.isEmpty) return 'Name cannot be empty';
          if (value.length < 2) return 'Enter at least 2 characters';
          return null;
        },
      ),
    );
    if (result == null || result == _name) return;
    if (await _savePref(_nameKey, result)) {
      if (!mounted) return;
      setState(() => _name = result);
      try {
        await FirebaseAuth.instance.currentUser?.updateDisplayName(result);
      } catch (e) {
        debugPrint('Could not update Firebase displayName: $e');
      }
    }
  }

  Future<void> _editContactNumber() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _EditFieldDialog(
        field: 'Phone number',
        initialValue: _contactNumber == _defaultContact ? '' : _contactNumber,
        keyboardType: TextInputType.phone,
        capitalization: TextCapitalization.none,
        validator: (value) {
          if (value.isEmpty) return 'Phone number cannot be empty';
          final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
          if (digits.length < 7 || digits.length > 15) {
            return 'Enter a valid phone number';
          }
          return null;
        },
      ),
    );
    if (result == null || result == _contactNumber) return;
    if (await _savePref(_contactKey, result)) {
      if (!mounted) return;
      setState(() => _contactNumber = result);
    }
  }

  Future<void> _chooseProfilePic() async {
    final options = <String>[
      if (_photoUrl != null && _photoUrl!.isNotEmpty) 'network',
      ..._avatarAssets,
      'initials',
    ];

    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: _Ui.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Profile picture',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _Ui.ink,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Choose how you want to appear on your profile.',
                style: TextStyle(fontSize: 13.5, color: _Ui.muted),
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  for (final option in options)
                    _AvatarOptionTile(
                      selected: _selectedAvatar == option,
                      onTap: () => Navigator.pop(ctx, option),
                      child: _avatarContent(option, size: 28),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (picked == null || picked == _selectedAvatar) return;
    if (await _savePref(_avatarKey, picked)) {
      if (!mounted) return;
      setState(() => _selectedAvatar = picked);
    }
  }

  // ─── Logout ─────────────────────────────────────────────────────────────────

  Future<void> _confirmLogout() async {
    if (_signingOut) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: _Ui.sosTint,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.logout_rounded,
                  color: _Ui.sos,
                  size: 24,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Log out of Raksha?',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: _Ui.ink,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'You can sign back in anytime. Your trusted contacts stay saved on this device.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.4,
                  color: _Ui.muted,
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _Ui.ink,
                        side: const BorderSide(color: _Ui.line),
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _Ui.sos,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Log out'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed == true) {
      await _logout();
    }
  }

  Future<void> _logout() async {
    setState(() => _signingOut = true);
    try {
      await _authService.signOut();
      if (!mounted) return;
      Navigator.pushAndRemoveUntil(
        context,
        MaterialPageRoute(builder: (_) => LoginPage()),
        (route) => false,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _signingOut = false);
      _showError('Could not log out. Please try again.');
    }
  }

  // ─── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Color(ColorsValue().primary),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 64),
                  child: Center(
                    child: CircularProgressIndicator(color: _Ui.ink),
                  ),
                )
              else ...[
                const SizedBox(height: 24),
                _buildIdentityHero(),
                const SizedBox(height: 28),
                _buildTrustedContactCard(),
                const SizedBox(height: 12),
                _buildPhoneCard(),
                const SizedBox(height: 28),
                _buildLogoutButton(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Semantics(
          button: true,
          label: 'Back',
          child: InkResponse(
            onTap: () => Navigator.maybePop(context),
            radius: 24,
            child: Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(
                color: Color(0xFFE6E8EF),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.arrow_back, color: _Ui.ink, size: 22),
            ),
          ),
        ),
        const SizedBox(width: 12),
        const Text(
          'Profile',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: _Ui.ink,
          ),
        ),
      ],
    );
  }

  Widget _buildIdentityHero() {
    return Column(
      children: [
        Semantics(
          button: true,
          label: 'Change profile picture',
          child: GestureDetector(
            onTap: _chooseProfilePic,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 96,
                    height: 96,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(color: _Ui.line),
                    ),
                    child: ClipOval(
                      child: _avatarContent(_selectedAvatar, size: 38),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: _Ui.line),
                      ),
                      child: const Icon(
                        Icons.camera_alt_outlined,
                        color: _Ui.ink,
                        size: 16,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          _name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 24,
            height: 1.2,
            fontWeight: FontWeight.w700,
            color: _Ui.ink,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 10),
        Material(
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: const BorderSide(color: _Ui.line),
          ),
          child: InkWell(
            onTap: _editName,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.edit_outlined, size: 15, color: _Ui.ink),
                  SizedBox(width: 6),
                  Text(
                    'Edit name',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _Ui.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _avatarContent(String source, {required double size}) {
    if (source == 'network' && _photoUrl != null && _photoUrl!.isNotEmpty) {
      return Image.network(
        _photoUrl!,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _fallbackAvatar(size),
      );
    }
    if (source == 'initials') {
      return _fallbackAvatar(size);
    }
    return Image.asset(
      source,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => _fallbackAvatar(size),
    );
  }

  Widget _fallbackAvatar(double size) {
    final trimmed = _name.trim();
    if (trimmed.isNotEmpty && trimmed != _defaultName) {
      return Container(
        color: const Color(0xFFE6E8EF),
        alignment: Alignment.center,
        child: Text(
          trimmed[0].toUpperCase(),
          style: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w700,
            color: _Ui.ink,
          ),
        ),
      );
    }
    return Container(
      color: const Color(0xFFE6E8EF),
      alignment: Alignment.center,
      child: Icon(Icons.person_outline, color: _Ui.ink, size: size),
    );
  }

  Widget _buildTrustedContactCard() {
    final hasContacts = _contacts.isNotEmpty;
    final primaryName = hasContacts ? (_contacts.first['name'] ?? '') : '';
    final primaryNumber = hasContacts ? (_contacts.first['number'] ?? '') : '';
    final subtitle = hasContacts
        ? '$primaryName · $primaryNumber'
        : 'Add someone you trust for SOS alerts and calls';

    return Material(
      color: _Ui.routeFill,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _Ui.routeLine),
      ),
      child: InkWell(
        onTap: _openContacts,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: _Ui.routeCircle,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.group_outlined,
                  color: _Ui.routeInk,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Most trusted contact',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: _Ui.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.35,
                        color: _Ui.muted,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: _Ui.routeButton,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            hasContacts
                                ? 'Manage contacts'
                                : 'Add trusted contact',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: _Ui.routeInk,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.arrow_forward,
                            size: 16,
                            color: _Ui.routeInk,
                          ),
                        ],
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

  Widget _buildPhoneCard() {
    final isPlaceholder = _contactNumber == _defaultContact;
    return Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _Ui.line),
      ),
      child: InkWell(
        onTap: _editContactNumber,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _Ui.policeTint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.phone_outlined,
                  color: _Ui.policeInk,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Phone number',
                      style: TextStyle(fontSize: 12.5, color: _Ui.muted),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _contactNumber,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: isPlaceholder ? _Ui.muted : _Ui.ink,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                isPlaceholder ? 'Add' : 'Edit',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: _Ui.policeInk,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLogoutButton() {
    return Material(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: _Ui.sosLine),
      ),
      child: InkWell(
        onTap: _signingOut ? null : _confirmLogout,
        child: SizedBox(
          height: 52,
          child: Center(
            child: _signingOut
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(_Ui.sos),
                    ),
                  )
                : const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.logout_rounded, color: _Ui.sos, size: 19),
                      SizedBox(width: 8),
                      Text(
                        'Log out',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: _Ui.sos,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

// ─── Avatar Option Tile ───────────────────────────────────────────────────────

class _AvatarOptionTile extends StatelessWidget {
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  const _AvatarOptionTile({
    required this.selected,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 68,
            height: 68,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? _Ui.ink : _Ui.line,
                width: selected ? 2.5 : 1.5,
              ),
            ),
            child: ClipOval(child: child),
          ),
          if (selected)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: _Ui.ink,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: const Icon(Icons.check, color: Colors.white, size: 12),
              ),
            ),
        ],
      ),
    );
  }
}

// ─── Edit Field Dialog ────────────────────────────────────────────────────────

class _EditFieldDialog extends StatefulWidget {
  final String field;
  final String initialValue;
  final TextInputType keyboardType;
  final TextCapitalization capitalization;
  final String? Function(String value) validator;

  const _EditFieldDialog({
    required this.field,
    required this.initialValue,
    required this.keyboardType,
    required this.capitalization,
    required this.validator,
  });

  @override
  State<_EditFieldDialog> createState() => _EditFieldDialogState();
}

class _EditFieldDialogState extends State<_EditFieldDialog> {
  late final TextEditingController _controller;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    final err = widget.validator(trimmed);
    if (err != null) {
      setState(() => _errorText = err);
      return;
    }
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Edit ${widget.field}',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: _Ui.ink,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: widget.keyboardType,
              textCapitalization: widget.capitalization,
              onChanged: (_) {
                if (_errorText != null) setState(() => _errorText = null);
              },
              onSubmitted: (_) => _submit(),
              style: const TextStyle(fontSize: 15, color: _Ui.ink),
              decoration: InputDecoration(
                labelText: widget.field,
                errorText: _errorText,
                labelStyle: const TextStyle(color: _Ui.muted, fontSize: 13.5),
                filled: true,
                fillColor: _Ui.bg,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _Ui.line),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _Ui.ink, width: 1.5),
                ),
                errorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _Ui.sos),
                ),
                focusedErrorBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: _Ui.sos, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _Ui.ink,
                      side: const BorderSide(color: _Ui.line),
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _Ui.ink,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      minimumSize: const Size.fromHeight(48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Save'),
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
