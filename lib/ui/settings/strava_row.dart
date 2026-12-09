import 'package:material_ui/material_ui.dart';

import '../../services/strava.dart';
import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'setting_rows.dart';

/// Strava's own "Connect with Strava" button, from their brand kit. It is
/// not in the repository (Strava's artwork, Strava's terms): put
/// `btn_strava_connect_with_orange.png` (the 2x PNG from
/// "1.1-Connect-with-Strava-Buttons.zip" on developers.strava.com/guidelines)
/// into assets/strava/, list it under `flutter: assets:` in pubspec.yaml,
/// and it is used as it is. Until then the button is plain text in the
/// app's own style.
const stravaConnectArtwork = 'assets/strava/btn_strava_connect_with_orange.png';

class StravaConnectButton extends StatelessWidget {
  final VoidCallback? onPressed;
  const StravaConnectButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        onTap: onPressed,
        child: Image.asset(
          stravaConnectArtwork,
          semanticLabel: 'Connect with Strava',
          // 48 px tall at 1x, as Strava sets it; never stretched or recoloured.
          height: 48,
          fit: BoxFit.contain,
          errorBuilder: (context, _, _) => SecondaryButton(label: 'Connect with Strava', icon: Icons.link, onPressed: onPressed),
        ),
      ),
    );
  }
}

/// "View on Strava", as Strava asks a link back to their page to read:
/// bold, in Strava orange.
class ViewOnStravaLink extends StatelessWidget {
  final int activityId;
  const ViewOnStravaLink({super.key, required this.activityId});

  static const stravaOrange = Color(0xFFFC5200);

  @override
  Widget build(BuildContext context) => TextButton(
        style: TextButton.styleFrom(
          foregroundColor: stravaOrange,
          minimumSize: const Size(Sizes.tap, Sizes.tap),
          textStyle: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        onPressed: () => AppScope.of(context).strava.launch(Uri.parse(stravaActivityUrl(activityId))),
        child: const Text('View on Strava'),
      );
}

/// The Strava group in Settings: whether uploads can be connected, and the
/// connection itself.
class StravaSettings extends StatefulWidget {
  const StravaSettings({super.key});

  @override
  State<StravaSettings> createState() => _StravaSettingsState();
}

class _StravaSettingsState extends State<StravaSettings> with AppState<StravaSettings> {
  StravaService get _strava => app.strava;

  @override
  void initState() {
    super.initState();
    _strava.check();
  }

  Future<void> _disconnect() async {
    final ok = await confirm(context,
        title: 'Disconnect Strava?',
        message: 'Activities already on Strava stay there. The app forgets the connection and asks Strava to '
            'forget the app.',
        action: 'Disconnect');
    if (ok) await _strava.disconnect();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_strava, app.settings]),
      builder: (context, _) {
        final link = _strava.link;
        final account = _strava.account;
        final problem = _strava.problem;
        final String subtitle = switch (link) {
          StravaLink.checking => 'Checking…',
          StravaLink.unavailable => _strava.unreached
              ? 'The app\'s server could not be reached to connect Strava. A day still goes to Strava as a file: '
                  'Send to Strava, on the day.'
              : 'Direct upload is not set up on this app\'s server. A day still goes to Strava as a file: Send to '
                  'Strava, on the day.',
          StravaLink.disconnected => 'Upload a day from the day itself, one tap each time. Nothing is ever sent by itself.',
          StravaLink.connecting => 'Waiting for Strava. Allow "Upload your activities" there, then come back here.',
          StravaLink.connected => account!.athleteName.isEmpty
              ? 'Connected. Days go only when you tap Upload on one.'
              : 'Connected as ${account.athleteName}. Days go only when you tap Upload on one.',
        };
        return SettingsGroup(
          title: 'STRAVA',
          footnote: 'Compatible with Strava. The app may only upload: it cannot read your activities. An upload '
              'sends that day\'s track, times and heart rate; your Strava privacy settings apply there.',
          children: [
            ListRow(
              subtitleLines: 6,
              leading: link == StravaLink.checking || link == StravaLink.connecting
                  ? const RowSpinner()
                  : Icon(link == StravaLink.connected ? Icons.link : Icons.link_off,
                      color: link == StravaLink.connected ? AppColors.start : null),
              title: 'Strava',
              subtitle: problem == null || link == StravaLink.connected ? subtitle : '$problem\n$subtitle',
              chevron: false,
              trailing: switch (link) {
                StravaLink.connected => TextButton(onPressed: _disconnect, child: const Text('Disconnect')),
                StravaLink.connecting => TextButton(onPressed: _strava.cancelConnect, child: const Text('Cancel')),
                _ => null,
              },
            ),
            if (link == StravaLink.disconnected)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, Space.md),
                child: StravaConnectButton(onPressed: _strava.connect),
              ),
          ],
        );
      },
    );
  }
}
