import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/sub_page_header.dart';

/// Notifications settings screen — control nudge frequency and quiet hours.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  bool _nudgesEnabled = true;
  bool _dailySummary = true;
  bool _overBudgetAlert = true;
  bool _quietHours = false;
  double _warningThreshold = 80; // percent
  TimeOfDay _quietStart = const TimeOfDay(hour: 22, minute: 0);
  TimeOfDay _quietEnd = const TimeOfDay(hour: 7, minute: 0);

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    return Scaffold(
      backgroundColor: isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          children: [
            SubPageHeader(pageTitle: 'Notifications'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Master toggle ──
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.heroCard(brightness: brightness),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Enable Nudges',
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: isLight
                                        ? AppColors.lightOnBackground
                                        : AppColors.darkOnBackground,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Turn all attention alerts on or off.',
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 13,
                                    color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: _nudgesEnabled,
                            onChanged: (v) => setState(() => _nudgesEnabled = v),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),
                    _sectionLabel('ALERT TYPES', isLight: isLight),
                    const SizedBox(height: 10),

                    // ── Alert type toggles ──
                    Container(
                      decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                      child: Column(
                        children: [
                          _ToggleTile(
                            icon: Icons.bar_chart_rounded,
                            iconColor: AppColors.info,
                            label: 'Daily Summary',
                            subtitle: 'End-of-day attention report',
                            value: _dailySummary && _nudgesEnabled,
                            onChanged: _nudgesEnabled
                                ? (v) => setState(() => _dailySummary = v)
                                : null,
                            isLight: isLight,
                            showDivider: true,
                          ),
                          _ToggleTile(
                            icon: Icons.warning_amber_outlined,
                            iconColor: AppColors.warning,
                            label: 'Over Budget Alert',
                            subtitle: 'When a wallet is nearly full',
                            value: _overBudgetAlert && _nudgesEnabled,
                            onChanged: _nudgesEnabled
                                ? (v) => setState(() => _overBudgetAlert = v)
                                : null,
                            isLight: isLight,
                            showDivider: false,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),
                    _sectionLabel('WARNING THRESHOLD', isLight: isLight),
                    const SizedBox(height: 10),

                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Alert me when I\'ve used',
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 14,
                                  color: isLight
                                      ? AppColors.lightOnBackground
                                      : AppColors.darkOnBackground,
                                ),
                              ),
                              Text(
                                '${_warningThreshold.round()}%',
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.warning,
                                ),
                              ),
                            ],
                          ),
                          SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: AppColors.warning,
                              thumbColor: AppColors.warning,
                              inactiveTrackColor:
                                  isLight ? AppColors.lightBorder : AppColors.darkBorder,
                              overlayColor: AppColors.warning.withValues(alpha: 0.15),
                            ),
                            child: Slider(
                              value: _warningThreshold,
                              min: 50,
                              max: 100,
                              divisions: 10,
                              onChanged: _nudgesEnabled
                                  ? (v) => setState(() => _warningThreshold = v)
                                  : null,
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('50%',
                                  style: GoogleFonts.spaceGrotesk(
                                      fontSize: 10,
                                      color: isLight
                                          ? AppColors.lightSubtext
                                          : AppColors.darkSubtext)),
                              Text('100%',
                                  style: GoogleFonts.spaceGrotesk(
                                      fontSize: 10,
                                      color: isLight
                                          ? AppColors.lightSubtext
                                          : AppColors.darkSubtext)),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),
                    _sectionLabel('QUIET HOURS', isLight: isLight),
                    const SizedBox(height: 10),

                    Container(
                      decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                      child: Column(
                        children: [
                          _ToggleTile(
                            icon: Icons.bedtime_outlined,
                            iconColor: AppColors.info,
                            label: 'Enable Quiet Hours',
                            subtitle: 'Silence alerts during set times',
                            value: _quietHours,
                            onChanged: (v) => setState(() => _quietHours = v),
                            isLight: isLight,
                            showDivider: _quietHours,
                          ),
                          if (_quietHours)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: Row(
                                children: [
                                  _TimeButton(
                                    label: 'FROM',
                                    time: _quietStart,
                                    isLight: isLight,
                                    onTap: () async {
                                      final t = await showTimePicker(
                                        context: context,
                                        initialTime: _quietStart,
                                      );
                                      if (t != null) setState(() => _quietStart = t);
                                    },
                                  ),
                                  const SizedBox(width: 16),
                                  _TimeButton(
                                    label: 'TO',
                                    time: _quietEnd,
                                    isLight: isLight,
                                    onTap: () async {
                                      final t = await showTimePicker(
                                        context: context,
                                        initialTime: _quietEnd,
                                      );
                                      if (t != null) setState(() => _quietEnd = t);
                                    },
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionLabel(String text, {required bool isLight}) {
    return Text(
      text,
      style: GoogleFonts.spaceGrotesk(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.5,
        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
      ),
    );
  }
}

class _ToggleTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool isLight;
  final bool showDivider;

  const _ToggleTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    required this.isLight,
    required this.showDivider,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: isLight
                            ? AppColors.lightOnBackground
                            : AppColors.darkOnBackground,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(value: value, onChanged: onChanged),
            ],
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            indent: 66,
            color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
          ),
      ],
    );
  }
}

class _TimeButton extends StatelessWidget {
  final String label;
  final TimeOfDay time;
  final bool isLight;
  final VoidCallback onTap;

  const _TimeButton({
    required this.label,
    required this.time,
    required this.isLight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isLight ? AppColors.lightBackground : AppColors.darkBackground,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
              width: 2,
            ),
          ),
          child: Column(
            children: [
              Text(
                label,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                time.format(context),
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
