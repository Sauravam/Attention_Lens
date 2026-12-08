import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme/app_typography.dart';
import '../../providers/notification_prefs_provider.dart';
import '../../services/protection_policy.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/status_banner.dart';
import '../../widgets/sub_page_header.dart';
import 'permissions_protection_screen.dart' show toggleProtectionFeatureWithGuard;

/// Notifications & Monitoring settings screen — persisted via
/// [notificationPrefsProvider] and synced with native Android receivers/FGS.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen>
    with WidgetsBindingObserver {
  bool _exactAlarmGranted = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkExactAlarm();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkExactAlarm();
    }
  }

  Future<void> _checkExactAlarm() async {
    final granted =
        await ref.read(alarmSchedulerServiceProvider).canScheduleExactAlarms();
    if (mounted) {
      setState(() => _exactAlarmGranted = granted);
    }
  }

  TimeOfDay _parseTime(String? hhmm, TimeOfDay fallback) {
    if (hhmm == null) return fallback;
    final parts = hhmm.split(':');
    if (parts.length != 2) return fallback;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return fallback;
    return TimeOfDay(hour: h.clamp(0, 23), minute: m.clamp(0, 59));
  }

  String _formatHhMm(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final prefs = ref.watch(notificationPrefsProvider);
    final notifier = ref.read(notificationPrefsProvider.notifier);

    final quietStart =
        _parseTime(prefs.dndStartTime, const TimeOfDay(hour: 22, minute: 0));
    final quietEnd =
        _parseTime(prefs.dndEndTime, const TimeOfDay(hour: 7, minute: 0));

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          children: [
            const SubPageHeader(pageTitle: 'Notifications'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // ── Master toggle ──
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.heroCard(
                          brightness: brightness),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Enable Nudges',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                    color: isLight
                                        ? AppColors.lightOnBackground
                                        : AppColors.darkOnBackground,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Turn all attention alerts and coaching on or off.',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 13,
                                    color: isLight
                                        ? AppColors.lightSubtext
                                        : AppColors.darkSubtext,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: prefs.masterNudgesEnabled,
                            onChanged: (v) => notifier.update(
                              prefs.copyWith(masterNudgesEnabled: v),
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (!_exactAlarmGranted) ...[
                      const SizedBox(height: 16),
                      StatusBanner(
                        tone: StatusBannerTone.warning,
                        icon: Icons.alarm_off_outlined,
                        title:
                            'Exact alarms disabled — falling back to inexact timing.',
                        subtitle:
                            'Allow Alarms & Reminders for 5-min precision.',
                        trailing: TextButton(
                          onPressed: () => ref
                              .read(alarmSchedulerServiceProvider)
                              .openExactAlarmSettings(),
                          child: Text(
                            'Allow',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppColors.onSurfaceWarning(brightness),
                            ),
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 20),
                    _sectionLabel('ALERT TYPES', isLight: isLight),
                    const SizedBox(height: 10),

                    Container(
                      decoration: NeubrutalistDecorations.standardCard(
                          brightness: brightness),
                      child: Column(
                        children: [
                          _ToggleTile(
                            icon: Icons.warning_amber_outlined,
                            iconColor: AppColors.warning,
                            label: 'Over Budget & Pre-Exhaustion Alerts',
                            subtitle:
                                '5-min warning before Social/Entertainment/Utility runs out',
                            value: prefs.budgetAlerts &&
                                prefs.masterNudgesEnabled,
                            onChanged: prefs.masterNudgesEnabled
                                ? (v) => notifier.update(
                                    prefs.copyWith(budgetAlerts: v))
                                : null,
                            isLight: isLight,
                            showDivider: true,
                          ),
                          _ToggleTile(
                            icon: Icons.schedule_send_outlined,
                            iconColor: AppColors.primary,
                            label: 'Habit Prevention Alerts',
                            subtitle:
                                '10-min heads-up before habitual distraction windows (max 2/day)',
                            value: prefs.habitPreventionEnabled &&
                                prefs.masterNudgesEnabled,
                            onChanged: prefs.masterNudgesEnabled
                                ? (v) => notifier.update(
                                    prefs.copyWith(habitPreventionEnabled: v))
                                : null,
                            isLight: isLight,
                            showDivider: true,
                          ),
                          _ToggleTile(
                            icon: Icons.psychology_outlined,
                            iconColor: AppColors.success,
                            label: 'Deep Work & Learning Coach',
                            subtitle:
                                'Supportive pacing reminders to finish daily focus goals',
                            value:
                                prefs.coachEnabled && prefs.masterNudgesEnabled,
                            onChanged: prefs.masterNudgesEnabled
                                ? (v) => notifier.update(
                                    prefs.copyWith(coachEnabled: v))
                                : null,
                            isLight: isLight,
                            showDivider: true,
                          ),
                          _ToggleTile(
                            icon: Icons.notifications_active_outlined,
                            iconColor: AppColors.categoryEntertainment,
                            label: 'Approaching Limit Nudges',
                            subtitle: 'In-app reminder near warning threshold',
                            value: prefs.contextualNudges &&
                                prefs.masterNudgesEnabled,
                            onChanged: prefs.masterNudgesEnabled
                                ? (v) => notifier.update(
                                    prefs.copyWith(contextualNudges: v))
                                : null,
                            isLight: isLight,
                            showDivider: true,
                          ),
                          _ToggleTile(
                            icon: Icons.bar_chart_rounded,
                            iconColor: AppColors.info,
                            label: 'Daily Summary',
                            subtitle: 'End-of-day attention report',
                            value: prefs.weeklySummaries &&
                                prefs.masterNudgesEnabled,
                            onChanged: prefs.masterNudgesEnabled
                                ? (v) => notifier.update(
                                    prefs.copyWith(weeklySummaries: v))
                                : null,
                            isLight: isLight,
                            showDivider: false,
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),
                    _sectionLabel('BACKGROUND TRACKING', isLight: isLight),
                    const SizedBox(height: 10),

                    Container(
                      decoration: NeubrutalistDecorations.standardCard(
                          brightness: brightness),
                      child: _ToggleTile(
                        icon: Icons.speed_outlined,
                        iconColor: AppColors.info,
                        label: 'Live Usage Monitor Service',
                        subtitle:
                            'Persistent low-priority notification that keeps projected exhaustion up to date',
                        value: prefs.foregroundMonitorEnabled &&
                            prefs.masterNudgesEnabled,
                        onChanged: prefs.masterNudgesEnabled
                            ? (v) => toggleProtectionFeatureWithGuard(
                                  context,
                                  ref,
                                  feature: ProtectionFeature.liveTracking,
                                  desiredEnabled: v,
                                )
                            : null,
                        isLight: isLight,
                        showDivider: false,
                      ),
                    ),

                    const SizedBox(height: 20),
                    _sectionLabel('WARNING THRESHOLD', isLight: isLight),
                    const SizedBox(height: 10),

                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.standardCard(
                          brightness: brightness),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Text(
                                  'Alert me when I\'ve used',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 14,
                                    color: isLight
                                        ? AppColors.lightOnBackground
                                        : AppColors.darkOnBackground,
                                  ),
                                ),
                              ),
                              Text(
                                '${prefs.warningThresholdPercent}%',
                                style: AppTypography.spaceGrotesk(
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
                              inactiveTrackColor: isLight
                                  ? AppColors.lightBorder
                                  : AppColors.darkBorder,
                              overlayColor:
                                  AppColors.warning.withValues(alpha: 0.15),
                            ),
                            child: Slider(
                              value: prefs.warningThresholdPercent
                                  .clamp(50, 100)
                                  .toDouble(),
                              min: 50,
                              max: 100,
                              divisions: 10,
                              onChanged: prefs.masterNudgesEnabled
                                  ? (v) => notifier.update(
                                        prefs.copyWith(
                                            warningThresholdPercent: v.round()),
                                      )
                                  : null,
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('50%',
                                  style: AppTypography.spaceGrotesk(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: isLight
                                          ? AppColors.lightSubtext
                                          : AppColors.darkSubtext)),
                              Text('100%',
                                  style: AppTypography.spaceGrotesk(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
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
                      decoration: NeubrutalistDecorations.standardCard(
                          brightness: brightness),
                      child: Column(
                        children: [
                          _ToggleTile(
                            icon: Icons.bedtime_outlined,
                            iconColor: AppColors.info,
                            label: 'Enable Quiet Hours',
                            subtitle: 'Silence alerts during set times',
                            value: prefs.quietHoursEnabled,
                            onChanged: (v) => notifier.update(
                              prefs.copyWith(quietHoursEnabled: v),
                            ),
                            isLight: isLight,
                            showDivider: prefs.quietHoursEnabled,
                          ),
                          if (prefs.quietHoursEnabled)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: Row(
                                children: [
                                  _TimeButton(
                                    label: 'FROM',
                                    time: quietStart,
                                    isLight: isLight,
                                    onTap: () async {
                                      final t = await showTimePicker(
                                        context: context,
                                        initialTime: quietStart,
                                      );
                                      if (t != null) {
                                        notifier.update(
                                          prefs.copyWith(
                                              dndStartTime: _formatHhMm(t)),
                                        );
                                      }
                                    },
                                  ),
                                  const SizedBox(width: 16),
                                  _TimeButton(
                                    label: 'TO',
                                    time: quietEnd,
                                    isLight: isLight,
                                    onTap: () async {
                                      final t = await showTimePicker(
                                        context: context,
                                        initialTime: quietEnd,
                                      );
                                      if (t != null) {
                                        notifier.update(
                                          prefs.copyWith(
                                              dndEndTime: _formatHhMm(t)),
                                        );
                                      }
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
      style: AppTypography.spaceGrotesk(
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
                      style: AppTypography.spaceGrotesk(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: isLight
                            ? AppColors.lightOnBackground
                            : AppColors.darkOnBackground,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        color: isLight
                            ? AppColors.lightSubtext
                            : AppColors.darkSubtext,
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
            color:
                isLight ? AppColors.lightBackground : AppColors.darkBackground,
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
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: isLight
                      ? AppColors.lightSubtext
                      : AppColors.darkSubtext,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                time.format(context),
                style: AppTypography.spaceGrotesk(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.accentText(
                    isLight ? Brightness.light : Brightness.dark,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
