import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../data/settings.dart';
import '../../services/piste_service.dart';
import '../theme.dart';
import '../widgets.dart';

const appDisplayName = 'Ski Tracker';

/// "1.0.1 (2)", or null when the platform will not say (widget tests).
Future<String?> loadAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform().timeout(const Duration(seconds: 4));
    if (info.version.isEmpty) return null;
    return info.buildNumber.isEmpty ? info.version : '${info.version} (${info.buildNumber})';
  } catch (_) {
    return null;
  }
}

/// Someone else's work the app is built on.
class DataCredit {
  /// What the app uses it for.
  final String use;

  /// Who to thank, as they ask to be credited.
  final String credit;

  /// Licence or terms, and where it comes from.
  final String detail;
  const DataCredit({required this.use, required this.credit, required this.detail});
}

/// Everything the app downloads or ships that someone else made. The base
/// map line follows the tile address in use ([baseTileUrl]).
List<DataCredit> dataCredits({required String baseTileUrl}) => [
      if (baseTileUrl == defaultBaseTileUrl)
        const DataCredit(
          use: 'Base map',
          credit: '© OpenStreetMap contributors',
          detail: 'Map data under the Open Database Licence. openstreetmap.org/copyright',
        )
      else
        DataCredit(
          use: 'Base map',
          credit: 'A map source set in Advanced',
          detail: 'Tiles come from ${Uri.tryParse(baseTileUrl)?.host ?? baseTileUrl}; its own terms apply.',
        ),
      DataCredit(
        use: 'Piste overlay',
        credit: '© OpenSnowMap.org',
        detail: 'Pistes and lifts drawn from OpenStreetMap data. ${Uri.parse(pisteTileUrl).host}',
      ),
      DataCredit(
        use: 'Piste and lift names',
        credit: '© OpenStreetMap contributors',
        detail: 'Under the Open Database Licence, fetched through the Overpass API. '
            '${Uri.parse(PisteService.overpassUrl).host}',
      ),
      const DataCredit(
        use: 'Height above sea level',
        credit: 'EGM96 geoid model, NGA and NASA',
        detail: 'Public domain. Built into the app; nothing is downloaded.',
      ),
    ];

/// The credits as a sheet.
Future<void> showCreditsSheet(BuildContext context, {required String baseTileUrl}) {
  return showAppSheet<void>(
    context,
    title: 'Map and data credits',
    subtitle: 'The app stands on other people\'s work. Thank you.',
    builder: (sheet) {
      final base = DefaultTextStyle.of(sheet).style;
      final credits = dataCredits(baseTileUrl: baseTileUrl);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < credits.length; i++) ...[
            if (i > 0) const Padding(padding: EdgeInsets.symmetric(vertical: Space.md), child: Hairline()),
            Text(credits[i].use.toUpperCase(), style: base.merge(AppType.monoLabel)),
            const SizedBox(height: Space.xs),
            Text(credits[i].credit, style: base.merge(AppType.heading).copyWith(fontSize: 17)),
            const SizedBox(height: Space.xxs),
            Text(credits[i].detail, style: base.merge(AppType.caption)),
          ],
        ],
      );
    },
  );
}

/// The licences of the open-source packages the app is built with.
void showAppLicences(BuildContext context, {String? version}) {
  showLicensePage(context: context, applicationName: appDisplayName, applicationVersion: version);
}
