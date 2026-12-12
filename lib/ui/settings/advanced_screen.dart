import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/settings.dart';
import '../../services/app.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'altitude.dart';
import 'setting_rows.dart';

/// The settings almost nobody needs: where friends' positions are exchanged,
/// where map tiles come from, and a fixed altitude correction. Each shows
/// what it is set to and can be put back to its default.
class AdvancedSettingsScreen extends StatelessWidget {
  const AdvancedSettingsScreen({super.key});

  /// "https://…" with something after it.
  static bool looksLikeWebAddress(String v) {
    final uri = Uri.tryParse(v);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty;
  }

  /// A web address with the three placeholders a tile server needs.
  static bool looksLikeTileUrl(String v) =>
      looksLikeWebAddress(v.replaceAll(RegExp(r'[{}]'), '')) && ['{z}', '{x}', '{y}'].every(v.contains);

  Future<void> _changeServer(BuildContext context) async {
    final app = AppScope.of(context);
    if (app.friends.inGroup) {
      showSnack(context, 'Leave the group before changing the server.');
      return;
    }
    final v = await promptText(context, title: 'Server URL', initial: app.settings.serverUrl, maxLength: 120);
    if (v == null) return;
    if (v.isNotEmpty && !looksLikeWebAddress(v)) {
      if (context.mounted) showSnack(context, 'That is not a web address. It should start with https://');
      return;
    }
    await app.settings.setServerUrl(v);
  }

  Future<void> _resetServer(BuildContext context) async {
    final app = AppScope.of(context);
    if (app.friends.inGroup) {
      showSnack(context, 'Leave the group before changing the server.');
      return;
    }
    await app.settings.setServerUrl('');
    if (context.mounted) showSnack(context, 'Friends server is back to the default.');
  }

  Future<void> _changeTiles(BuildContext context) async {
    final s = AppScope.of(context).settings;
    final v = await promptText(context, title: 'Tile URL ({z}/{x}/{y})', initial: s.baseTileUrl, maxLength: 200);
    if (v == null) return;
    if (v.isNotEmpty && !looksLikeTileUrl(v)) {
      if (context.mounted) {
        showSnack(context, 'A tile address starts with https:// and contains {z}, {x} and {y}.');
      }
      return;
    }
    await s.setBaseTileUrl(v);
  }

  Future<void> _resetTiles(BuildContext context) async {
    await AppScope.of(context).settings.setBaseTileUrl('');
    if (context.mounted) showSnack(context, 'Base map is back to OpenStreetMap.');
  }

  Future<void> _setRecordRawGps(App app, bool on) async {
    await app.settings.setRecordRawGps(on);
    // The recorder is in another isolate: it reads the setting again.
    await app.tracking.recorderSettingsChanged();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Advanced')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([app.settings, app.friends]),
          builder: (context, _) {
            final s = app.settings;
            final inGroup = app.friends.inGroup;
            return ListView(
              padding: Space.screen,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.xs, Space.xs, Space.xs, Space.lg),
                  child: Text(
                    'The app works without touching any of these. They are for running your own friends server, '
                    'using another map, or correcting altitude by hand.',
                    style: DefaultTextStyle.of(context).style.merge(AppType.body).copyWith(color: AppColors.textDim),
                  ),
                ),
                AdvancedSetting(
                  icon: Icons.dns_outlined,
                  title: 'Friends server',
                  value: s.serverUrl,
                  isDefault: s.serverUrl == defaultServerUrl,
                  description: inGroup
                      ? 'Where your group\'s positions are exchanged. Leave the group to change it: '
                          'a group lives on one server.'
                      : 'Where your group\'s positions are exchanged. Change it only if you run your own server.',
                  onChange: () => _changeServer(context),
                  onReset: () => _resetServer(context),
                ),
                const SizedBox(height: Space.md),
                AdvancedSetting(
                  icon: Icons.map_outlined,
                  title: 'Base map source',
                  value: s.baseTileUrl,
                  isDefault: s.baseTileUrl == defaultBaseTileUrl,
                  description: 'The address map tiles are fetched from, with {z}, {x} and {y} for the tile. '
                      'Tiles already stored for offline use stay as they are.',
                  onChange: () => _changeTiles(context),
                  onReset: () => _resetTiles(context),
                ),
                const SizedBox(height: Space.md),
                AdvancedSetting(
                  icon: Icons.terrain,
                  title: 'Altitude correction',
                  value: s.geoidOffsetIsManual ? '${s.geoidOffsetM.toStringAsFixed(0)} m subtracted' : 'Automatic',
                  isDefault: !s.geoidOffsetIsManual,
                  description: 'A fixed number of metres to subtract from every GPS height, instead of the '
                      'correction the app works out for where you are. Vertical totals are not affected.',
                  onChange: () => editAltitudeOverride(context),
                  onReset: () => resetAltitudeOverride(context),
                ),
                // Android has two sources of GPS fixes; iOS has the one.
                if (defaultTargetPlatform == TargetPlatform.android) ...[
                  const SizedBox(height: Space.md),
                  RowGroup(
                    children: [
                      SwitchRow(
                        icon: Icons.satellite_alt_outlined,
                        title: 'Record raw GPS as well',
                        subtitle: 'Keeps the satellite receiver\'s own fixes beside each recording. Altitude is '
                            'taken from them on a phone whose usual source gets stuck, and "Export GPS '
                            'comparison" in a day\'s menu shares both.',
                        value: s.recordRawGps,
                        onChanged: (on) => _setRecordRawGps(app, on),
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One advanced setting as a card: what it is, what it is set to (marked
/// DEFAULT or CHANGED), and the two things that can be done with it.
class AdvancedSetting extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;
  final bool isDefault;
  final String description;
  final String changeLabel;
  final VoidCallback onChange;
  final VoidCallback onReset;

  const AdvancedSetting({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.isDefault,
    required this.description,
    this.changeLabel = 'Change',
    required this.onChange,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style;
    return SurfaceCard(
      padding: const EdgeInsets.all(Space.lg - 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.textDim, size: 24),
              const SizedBox(width: Space.md),
              Expanded(child: Text(title, style: base.merge(AppType.heading).copyWith(fontSize: 17))),
              const SizedBox(width: Space.sm),
              Pill(label: isDefault ? 'DEFAULT' : 'CHANGED', color: isDefault ? AppColors.textDim : AppColors.accent),
            ],
          ),
          const SizedBox(height: Space.md),
          Semantics(
            label: 'Current value',
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(Radii.sm),
                border: Border.all(color: AppColors.hairline),
              ),
              child: Text(
                value,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: base.merge(AppType.mono).copyWith(height: 1.4, color: AppColors.text),
              ),
            ),
          ),
          const SizedBox(height: Space.sm + 2),
          Text(description, style: base.merge(AppType.caption)),
          const SizedBox(height: Space.md),
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.sm,
            children: [
              SecondaryButton(label: changeLabel, icon: Icons.edit_outlined, expand: false, onPressed: onChange),
              SecondaryButton(
                label: 'Reset to default',
                icon: Icons.restart_alt,
                expand: false,
                semanticLabel: 'Reset $title to default',
                onPressed: isDefault ? null : onReset,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
