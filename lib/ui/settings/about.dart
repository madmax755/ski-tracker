import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../data/settings.dart';
import '../../services/piste_service.dart';
import '../../services/tile_cache.dart';
import '../theme.dart';
import '../widgets.dart';

const appDisplayName = 'Fall Line: Ski Tracker';

/// The phone's own health store, by the name the skier knows it by.
String get healthStoreName => Platform.isIOS ? 'Apple Health' : 'Health Connect';

/// "1.0.1 (2)", or null when the platform will not say (widget tests).
Future<String?> loadAppVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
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

/// Where the mountain forecast comes from (the request is built in
/// `core/weather.dart`).
const weatherHost = 'api.open-meteo.com';

String _host(String url) => Uri.tryParse(url.replaceAll(RegExp(r'[{}]'), ''))?.host ?? url;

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
          detail: 'Tiles come from ${_host(baseTileUrl)}; its own terms apply.',
        ),
      const DataCredit(
        use: 'Pistes and lifts',
        credit: '© OpenStreetMap contributors',
        detail: 'Lines and names under the Open Database Licence, fetched through the Overpass API, by the app '
            'or by its friend server.',
      ),
      const DataCredit(
        use: 'Piste overlay',
        credit: '© OpenSnowMap.org',
        detail: 'Drawn from OpenStreetMap data, where no ski area is saved.',
      ),
      const DataCredit(
        use: 'Relief shading',
        credit: 'Terrain Tiles by Mapzen, hosted by AWS Open Data',
        detail: 'Built from open elevation data, among them SRTM (NASA, USGS), EU-DEM (produced using Copernicus '
            'data funded by the European Union) and national surveys.',
      ),
      const DataCredit(
        use: 'Mountain weather',
        credit: 'Weather data by Open-Meteo.com',
        detail: 'Under CC BY 4.0, from the forecast models of national weather services.',
      ),
      const DataCredit(
        use: 'Open lifts and pistes',
        credit: 'open-piste and les3vallees.com',
        detail: 'Unofficial: read from the open-piste service and the Three Valleys opening pages. It can be late or '
            'wrong; the signs and the lift staff on the mountain are what counts.',
      ),
      DataCredit(
        use: 'Heart rate and workouts',
        credit: healthStoreName,
        detail: 'The phone\'s own health store, used only when switched on in Settings. Heart rate comes from '
            'whatever watch or band writes to it.',
      ),
      const DataCredit(
        use: 'Height above sea level',
        credit: 'EGM96 geoid model, NGA and NASA',
        detail: 'Public domain. Built into the app; nothing is downloaded.',
      ),
    ];

/// One kind of request the app makes: who gets it and what it tells them.
class DataFlow {
  final IconData icon;

  /// What it is for.
  final String purpose;

  /// The servers asked, as host names. Empty for what stays on the phone.
  final List<String> hosts;

  /// What the request gives away, and when it is made.
  final String tells;

  /// How to stop it, if it can be stopped.
  final String? off;
  const DataFlow({required this.icon, required this.purpose, required this.hosts, required this.tells, this.off});
}

/// Every server the app talks to, with what each one learns, and last the
/// phone's health store, which nothing is sent on from. Nothing else leaves
/// the phone: this list is checked against the code in the tests.
///
/// [accounts]: the app's server offers accounts (or one is signed in to);
/// without them there is no backup to list.
List<DataFlow> dataFlows(AppSettings s, {bool accounts = true}) => [
      DataFlow(
        icon: Icons.map_outlined,
        purpose: 'The map',
        hosts: [_host(s.baseTileUrl)],
        tells: 'Which squares of the map you look at or save. Not your position as such, but the map is usually '
            'looking at where you are. Squares already on the phone are not asked for again.',
        off: 'Save your resort in Offline maps and the map needs no connection there.',
      ),
      DataFlow(
        icon: Icons.landscape_outlined,
        purpose: 'Relief shading on the map',
        hosts: [_host(terrainTileUrl)],
        tells: 'The same squares, for the heights that shade the mountains.',
      ),
      DataFlow(
        icon: Icons.signpost_outlined,
        purpose: 'Pistes and lifts',
        hosts: [_host(s.serverUrl), for (final url in PisteService.overpassEndpoints) _host(url), _host(pisteTileUrl)],
        tells: 'With "Piste maps as you go" on, the friend server is asked for the pistes of the squares of about '
            '50 km the map is looking at, with nothing else: no name, group or position. Saving an area in Offline '
            'maps asks it too. Where it has none, OpenStreetMap is asked: the corners of an area you save, the middle '
            'of the map when you look for resorts, and by itself for an unsaved ski area, rounded to about 5 km. '
            'Elsewhere the piste overlay is fetched square by square, like the map.',
        off: s.autoPisteMaps
            ? 'Switch off "Piste maps as you go" in Settings.'
            : 'Switched off in Settings: the map asks for no pistes by itself.',
      ),
      DataFlow(
        icon: Icons.cloud_outlined,
        purpose: 'Mountain weather',
        hosts: const [weatherHost],
        tells: 'The position of the ski area, rounded to about 1 km, and the heights of its base and top. '
            'Only while you are looking at the app, never from the recorder in your pocket.',
        off: s.weatherEnabled ? 'Switch off "Mountain weather" in Settings.' : 'Switched off in Settings: nothing is sent.',
      ),
      DataFlow(
        icon: Icons.rule,
        purpose: 'Open lifts and pistes',
        hosts: const ['open-piste.raed.workers.dev', 'www.les3vallees.com'],
        tells: 'Which resort of the Three Valleys to report on. No position. Only while a map of the area is on screen.',
        off: s.slopeStatusEnabled
            ? 'Switch off "Open lifts and pistes" in Settings.'
            : 'Switched off in Settings: nothing is sent.',
      ),
      DataFlow(
        icon: Icons.groups_outlined,
        purpose: 'Friends',
        hosts: [_host(s.serverUrl)],
        tells: 'Only once you are in a group. Your name; and while you record with sharing on: your position, '
            'speed, whether you are skiing or on a lift, battery level and the day\'s totals. Also the meeting '
            'points and status messages you set. The app also asks this server where your friends are.',
        off: s.group == null
            ? 'You are not in a group: nothing is sent.'
            : s.sharingEnabled
                ? 'Switch off "Share my position" in Settings, or leave the group.'
                : 'Sharing is switched off: your position is not sent.',
      ),
      if (accounts || s.account != null)
        DataFlow(
          icon: Icons.cloud_upload_outlined,
          purpose: 'Account and backup',
          hosts: [_host(s.account?.serverUrl ?? s.serverUrl)],
          tells: 'Only if you sign in to an account. Your email address, to send you the sign-in code and to know '
              'the account by, and whether the phone is an Android or an iPhone. Then the full track of every '
              'recorded day, the days recorded before you signed in included: each position with its time, height, '
              'speed, GPS accuracy and air pressure. A day goes up when you stop recording and when you open the '
              'app, and stays on the server until you delete the day or the account. A day you delete here is '
              'deleted there the next time the app reaches the server. Heart rate is not part of it.',
          off: s.account == null
              ? 'You are not signed in: nothing is sent.'
              : 'Sign out under Account in Settings and nothing more is sent; what is on the server stays. '
                  'Delete account, in the same place, removes it from the server.',
        ),
      const DataFlow(
        icon: Icons.directions_outlined,
        purpose: 'Directions',
        hosts: [],
        tells: 'Worked out on this phone from the saved piste map, the lift status already fetched and your own '
            'recorded pace. Where you are and where you go are not sent anywhere. While directions are on screen '
            'and nothing records, the app reads your position itself, in the foreground only.',
      ),
      DataFlow(
        icon: Icons.upload_outlined,
        purpose: 'Strava',
        hosts: [stravaHost, _host(s.serverUrl)],
        tells: 'Only when you tap Upload on a day: that day\'s track, times, heights and heart rate go to Strava, '
            'as one activity in your account. Connecting goes through Strava\'s own page; the friends server '
            'passes the sign-in on to the app (Strava requires a secret an app cannot keep) and renews it now '
            'and then, and keeps none of it. "Save the file" and "Share the file" send nothing themselves.',
        off: s.stravaAccount == null
            ? 'Not connected: nothing is sent.'
            : 'Disconnect Strava in Settings. Nothing is ever uploaded without a tap.',
      ),
      DataFlow(
        icon: Icons.favorite_border,
        purpose: healthStoreName,
        hosts: const [],
        tells: 'Heart rate is read from it for your days and runs, and each ski day is written to it as a workout '
            '(start, end and distance). It stays on this phone: the app sends none of it anywhere, friends and the backup of '
            'an account included, except the heart rate of a day you upload to Strava yourself.',
        off: s.healthEnabled
            ? 'Switch off "$healthStoreName" in Settings.'
            : 'Switched off in Settings: nothing is read or written.',
      ),
    ];

/// Strava's website and API (see `services/strava.dart`).
const stravaHost = 'www.strava.com';

/// What leaves the phone, as a sheet. [accounts]: see [dataFlows].
Future<void> showDataFlowsSheet(BuildContext context, AppSettings settings, {bool accounts = false}) {
  final withAccounts = accounts || settings.account != null;
  return showAppSheet<void>(
    context,
    title: 'What leaves this phone',
    subtitle: withAccounts
        ? 'No adverts, no analytics, and no account needed. Recorded days stay on this phone unless you export '
            'them, or sign in to an account to back them up.'
        : 'No account, no adverts, no analytics. Recorded days stay on this phone until you export them.',
    builder: (sheet) {
      final base = DefaultTextStyle.of(sheet).style;
      final flows = dataFlows(settings, accounts: withAccounts);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < flows.length; i++) ...[
            if (i > 0) const Padding(padding: EdgeInsets.symmetric(vertical: Space.md), child: Hairline()),
            Row(
              children: [
                ExcludeSemantics(child: Icon(flows[i].icon, size: 20, color: AppColors.textDim)),
                const SizedBox(width: Space.sm + 2),
                Expanded(child: Text(flows[i].purpose, style: base.merge(AppType.heading).copyWith(fontSize: 17))),
              ],
            ),
            const SizedBox(height: Space.xs),
            if (flows[i].hosts.isEmpty)
              Text('STAYS ON THIS PHONE',
                  style: base.merge(AppType.monoLabel).copyWith(height: 1.5, color: AppColors.start))
            else
              // Host names as they are written (and logged): lowercase, untracked.
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: 'TO  ', style: base.merge(AppType.monoLabel)),
                  TextSpan(text: flows[i].hosts.join(', '), style: base.merge(AppType.mono).copyWith(fontSize: 13)),
                ]),
                style: const TextStyle(height: 1.5),
              ),
            const SizedBox(height: Space.xs),
            Text(flows[i].tells, style: base.merge(AppType.caption).copyWith(color: AppColors.text)),
            if (flows[i].off != null) ...[
              const SizedBox(height: Space.xs),
              Text(flows[i].off!, style: base.merge(AppType.caption)),
            ],
          ],
          const Padding(padding: EdgeInsets.symmetric(vertical: Space.md), child: Hairline()),
          Text(
            'Each of these servers sees your phone\'s internet address, as any website does. The map and piste '
            'requests also say that they come from this app.',
            style: base.merge(AppType.caption),
          ),
        ],
      );
    },
  );
}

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
