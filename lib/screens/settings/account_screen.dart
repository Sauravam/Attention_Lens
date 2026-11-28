import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import '../../providers/auth_provider.dart';
import '../../services/local_db_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/sub_page_header.dart';
import '../../widgets/neubrutalist_button.dart';

/// Account screen — view/edit profile + Export/Import local AI data.
class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen({super.key});

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _emailController;
  bool _editing = false;
  bool _saving = false;
  bool _exporting = false;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    final profile = ref.read(currentProfileProvider);
    _nameController = TextEditingController(text: profile?.name ?? '');
    _emailController = TextEditingController(text: profile?.email ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  // ── Profile save ───────────────────────────────────────────────────────────

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref
          .read(authRepositoryProvider)
          .updateDisplayName(_nameController.text.trim());
      if (mounted) {
        setState(() {
          _editing = false;
          _saving = false;
        });
        _showSnack('Profile updated!', AppColors.success);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        _showSnack('Failed to save. Try again.', AppColors.error);
      }
    }
  }

  // ── Export / Import ────────────────────────────────────────────────────────

  Future<void> _exportData() async {
    setState(() => _exporting = true);
    try {
      final db = ref.read(localDbServiceProvider);
      final jsonStr = await db.exportDatabase();

      // Write to the app's Documents directory so the user can find it
      // in Files / My Files on Samsung devices.
      final dir = await getApplicationDocumentsDirectory();
      final timestamp =
          DateTime.now().toIso8601String().replaceAll(':', '-').substring(0, 19);
      final file = File('${dir.path}/attention_lens_backup_$timestamp.json');
      await file.writeAsString(jsonStr, flush: true);

      if (mounted) {
        _showSnack(
          'Exported to ${file.path.split('/').last}',
          AppColors.success,
        );
      }
    } catch (e) {
      if (mounted) _showSnack('Export failed: $e', AppColors.error);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _importData() async {
    setState(() => _importing = true);
    try {
      // Prompt user to paste a path or pick a file
      final result = await _showImportDialog();
      if (result == null || result.isEmpty) {
        setState(() => _importing = false);
        return;
      }

      final file = File(result.trim());
      if (!await file.exists()) {
        _showSnack('File not found at that path.', AppColors.error);
        setState(() => _importing = false);
        return;
      }

      final jsonStr = await file.readAsString();
      final db = ref.read(localDbServiceProvider);
      final importResult = await db.importDatabase(jsonStr);

      if (mounted) {
        _showSnack(
          importResult.message,
          importResult.success ? AppColors.success : AppColors.error,
        );
      }
    } catch (e) {
      if (mounted) _showSnack('Import failed: $e', AppColors.error);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<String?> _showImportDialog() async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Import Backup',
            style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Paste the full path to your backup JSON file:',
              style: GoogleFonts.spaceGrotesk(fontSize: 13),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              autofocus: true,
              style: GoogleFonts.spaceGrotesk(fontSize: 13),
              decoration: InputDecoration(
                hintText: '/storage/emulated/0/Download/backup.json',
                hintStyle: GoogleFonts.spaceGrotesk(
                    fontSize: 12, color: Colors.grey),
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: GoogleFonts.spaceGrotesk()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text('Import',
                style: GoogleFonts.spaceGrotesk(
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary)),
          ),
        ],
      ),
    );
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  void _showSnack(String msg, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: GoogleFonts.spaceGrotesk()),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final profile = ref.watch(currentProfileProvider);

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          children: [
            SubPageHeader(pageTitle: 'Account'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Avatar ─────────────────────────────────────────────
                    Center(
                      child: Stack(
                        children: [
                          Container(
                            width: 90,
                            height: 90,
                            decoration: BoxDecoration(
                              color:
                                  AppColors.primary.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isLight
                                    ? AppColors.lightBorder
                                    : AppColors.darkBorder,
                                width: 3,
                              ),
                            ),
                            child: Icon(
                              Icons.person_outline,
                              size: 44,
                              color: isLight
                                  ? AppColors.lightOnBackground
                                  : AppColors.darkOnBackground,
                            ),
                          ),
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: AppColors.primary,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isLight
                                      ? AppColors.lightBackground
                                      : AppColors.darkBackground,
                                  width: 2,
                                ),
                              ),
                              child: const Icon(Icons.edit,
                                  size: 14, color: Colors.black),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),

                    // ── Name field ─────────────────────────────────────────
                    _fieldCard(
                      label: 'FULL NAME',
                      controller: _editing
                          ? _nameController
                          : TextEditingController(
                              text: profile?.name ?? ''),
                      enabled: _editing,
                      brightness: brightness,
                      isLight: isLight,
                    ),
                    const SizedBox(height: 14),

                    // ── Email (always read-only) ────────────────────────────
                    _fieldCard(
                      label: 'EMAIL ADDRESS',
                      controller: TextEditingController(
                          text: profile?.email ?? ''),
                      enabled: false,
                      brightness: brightness,
                      isLight: isLight,
                      keyboardType: TextInputType.emailAddress,
                    ),
                    const SizedBox(height: 28),

                    if (_editing)
                      _saving
                          ? const Center(child: CircularProgressIndicator())
                          : NeubrutalistButton.accent(
                              label: 'Save Changes',
                              onPressed: _save,
                            )
                    else
                      NeubrutalistButton.primary(
                        label: 'Edit Profile',
                        onPressed: () {
                          _nameController.text = profile?.name ?? '';
                          setState(() => _editing = true);
                        },
                      ),

                    // ── LOCAL DATA SECTION ─────────────────────────────────
                    const SizedBox(height: 36),
                    _sectionLabel('LOCAL AI DATA', AppColors.info, isLight),
                    const SizedBox(height: 4),
                    Text(
                      'Your 30-day usage history and category corrections are stored locally on this device. Export them as a JSON backup before changing phones.',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        color: isLight
                            ? AppColors.lightSubtext
                            : AppColors.darkSubtext,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Export row
                    Container(
                      decoration: NeubrutalistDecorations.standardCard(
                          brightness: brightness),
                      child: InkWell(
                        onTap: _exporting ? null : _exportData,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: AppColors.info
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: _exporting
                                    ? const Padding(
                                        padding: EdgeInsets.all(8),
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : const Icon(
                                        Icons.upload_outlined,
                                        color: AppColors.info,
                                        size: 20,
                                      ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Export Data',
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: isLight
                                            ? AppColors.lightOnBackground
                                            : AppColors.darkOnBackground,
                                      ),
                                    ),
                                    Text(
                                      'Save to device as JSON',
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 12,
                                        color: isLight
                                            ? AppColors.lightSubtext
                                            : AppColors.darkSubtext,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right,
                                color: isLight
                                    ? AppColors.lightSubtext
                                    : AppColors.darkSubtext,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Import row
                    Container(
                      decoration: NeubrutalistDecorations.standardCard(
                          brightness: brightness),
                      child: InkWell(
                        onTap: _importing ? null : _importData,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: AppColors.success
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: _importing
                                    ? const Padding(
                                        padding: EdgeInsets.all(8),
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2),
                                      )
                                    : const Icon(
                                        Icons.download_outlined,
                                        color: AppColors.success,
                                        size: 20,
                                      ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Import Backup',
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: isLight
                                            ? AppColors.lightOnBackground
                                            : AppColors.darkOnBackground,
                                      ),
                                    ),
                                    Text(
                                      'Restore from a JSON backup file',
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 12,
                                        color: isLight
                                            ? AppColors.lightSubtext
                                            : AppColors.darkSubtext,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right,
                                color: isLight
                                    ? AppColors.lightSubtext
                                    : AppColors.darkSubtext,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // ── DANGER ZONE ────────────────────────────────────────
                    const SizedBox(height: 36),
                    _sectionLabel('DANGER ZONE', AppColors.error, isLight),
                    const SizedBox(height: 10),
                    Container(
                      decoration: NeubrutalistDecorations.standardCard(
                          brightness: brightness,
                          backgroundColor:
                              AppColors.error.withValues(alpha: 0.06)),
                      child: InkWell(
                        onTap: () {
                          showDialog(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: Text('Delete Account',
                                  style: GoogleFonts.spaceGrotesk(
                                      fontWeight: FontWeight.w700)),
                              content: Text(
                                'This action is permanent. All your data will be deleted.',
                                style: GoogleFonts.spaceGrotesk(),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: Text('Cancel',
                                      style: GoogleFonts.spaceGrotesk()),
                                ),
                                TextButton(
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    // TODO: delete Firebase account + clear local DB
                                  },
                                  child: Text('Delete',
                                      style: GoogleFonts.spaceGrotesk(
                                          color: AppColors.error)),
                                ),
                              ],
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          child: Row(
                            children: [
                              const Icon(Icons.delete_outline,
                                  color: AppColors.error),
                              const SizedBox(width: 12),
                              Text(
                                'Delete Account',
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.error,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String label, Color color, bool isLight) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 16,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _fieldCard({
    required String label,
    required TextEditingController controller,
    required bool enabled,
    required Brightness brightness,
    required bool isLight,
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
            color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          decoration: NeubrutalistDecorations.inputField(brightness: brightness),
          child: TextField(
            controller: controller,
            enabled: enabled,
            keyboardType: keyboardType,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 15,
              color: isLight
                  ? AppColors.lightOnBackground
                  : AppColors.darkOnBackground,
            ),
            decoration: InputDecoration(
              border: InputBorder.none,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              hintStyle: GoogleFonts.spaceGrotesk(
                color: isLight
                    ? AppColors.lightSubtext
                    : AppColors.darkSubtext,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
