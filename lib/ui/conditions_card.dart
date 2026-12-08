import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/weather.dart';
import '../services/weather_service.dart';
import 'conditions_outlook.dart';
import 'theme.dart';
import 'widgets.dart';

/// Mountain conditions at a glance: how cold and how windy at the top, the
/// base, fresh snow, sky and sunset, and what changes later in the day; tap
/// for the day hour by hour and the details.
///
/// With a [place] the card also keeps the forecast up to date, and only while
/// the app is in the foreground: a position goes to the weather provider for
/// somebody looking at the screen, never from the background.
class ConditionsCard extends StatefulWidget {
  final WeatherService service;

  /// The ski area to keep a forecast for; null just shows what the service has.
  final WeatherPlace? place;

  /// What the place is called ("Les 3 Vallées"), shown in the title so a
  /// forecast is never mistaken for another mountain's.
  final String? placeName;
  final WeatherUnits units;
  final bool initiallyExpanded;

  /// On a short screen: closed, the card is a single line (sky, temperature
  /// at the top, and fresh snow or wind) so that it does not push the day's
  /// numbers under the fold. Tapping opens the whole card as usual.
  final bool brief;

  /// Makes the "weather is off" row a way into the settings.
  final VoidCallback? onOpenSettings;

  const ConditionsCard({
    super.key,
    required this.service,
    this.place,
    this.placeName,
    this.units = const WeatherUnits.metric(),
    this.initiallyExpanded = false,
    this.brief = false,
    this.onOpenSettings,
  });

  @override
  State<ConditionsCard> createState() => _ConditionsCardState();
}

class _ConditionsCardState extends State<ConditionsCard> with WidgetsBindingObserver {
  late bool _expanded = widget.initiallyExpanded;
  bool _foreground = true;
  bool _wasEnabled = true;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _wasEnabled = widget.service.enabled;
    widget.service.addListener(_onService);
    _sync();
  }

  @override
  void didUpdateWidget(ConditionsCard old) {
    super.didUpdateWidget(old);
    if (old.service != widget.service) {
      old.service.removeListener(_onService);
      widget.service.addListener(_onService);
      _wasEnabled = widget.service.enabled;
    }
    if (old.place != widget.place || old.service != widget.service) _refresh();
  }

  /// Switched on in Settings: fetch now rather than at the next minute tick.
  void _onService() {
    final enabled = widget.service.enabled;
    if (enabled && !_wasEnabled) _refresh();
    _wasEnabled = enabled;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    _sync();
  }

  /// While on screen: re-read the clock every minute (ages, the current hour)
  /// and let the service decide whether a new forecast is due.
  void _sync() {
    _tick?.cancel();
    _tick = null;
    if (!_foreground) return;
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
      _refresh();
    });
    _refresh();
  }

  void _refresh({bool force = false}) {
    final place = widget.place;
    if (!_foreground || place == null) return;
    widget.service.refresh(place.lat, place.lon, place.baseElevationM, place.topElevationM, force: force);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.service.removeListener(_onService);
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.service,
      builder: (context, _) {
        final service = widget.service;
        final now = service.enabled ? service.conditions : null;
        final Widget child;
        if (!service.enabled) {
          child = _Off(key: const ValueKey('off'), onOpenSettings: widget.onOpenSettings);
        } else if (now == null) {
          // Before the first answer there is no problem yet: that is "loading".
          final loading = service.busy || (service.problem == null && widget.place != null && _foreground);
          child = loading
              ? const _Loading(key: ValueKey('loading'))
              // Without a place the card cannot ask for anything: no retry.
              : _Empty(
                  key: const ValueKey('empty'),
                  problem: service.problem,
                  onRetry: widget.place == null ? null : () => _refresh(force: true),
                );
        } else {
          final forecast = service.forecast!;
          child = SurfaceCard(
            key: const ValueKey('conditions'),
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _Summary(
                  now: now,
                  forecast: forecast,
                  units: widget.units,
                  staleFor: service.isStale && !service.busy ? service.age : null,
                  offline: service.problem != null,
                  expanded: _expanded,
                  brief: widget.brief,
                  placeName: widget.placeName,
                  onToggle: () => setState(() => _expanded = !_expanded),
                ),
                EaseSize(
                  alignment: Alignment.topCenter,
                  child: !_expanded
                      ? const SizedBox(width: double.infinity)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Hairline(),
                            _HourStrip(now: now, forecast: forecast, units: widget.units),
                            const Hairline(),
                            _Details(now: now, forecast: forecast, units: widget.units),
                            if (widget.brief) ...[
                              const Hairline(),
                              _Footer(service: service),
                            ],
                          ],
                        ),
                ),
                if (!widget.brief) ...[
                  const Hairline(),
                  _Footer(service: service),
                ],
              ],
            ),
          );
        }
        return SwapFade(child: child);
      },
    );
  }
}

/// Wind that starts to matter for lifts is amber, wind that stops them red.
Color _windColor(double? kmh, double? gustKmh) {
  final mean = kmh ?? 0, gust = gustKmh ?? 0;
  if (mean >= 70 || gust >= 100) return AppColors.stop;
  if (mean >= 45 || gust >= 70) return AppColors.warning;
  return AppColors.text;
}

// --- the compact summary ---------------------------------------------------

class _Summary extends StatelessWidget {
  final MountainConditions now;
  final MountainForecast forecast;
  final WeatherUnits units;

  /// Age of a forecast old enough to say so; null while it is fresh.
  final Duration? staleFor;
  final bool offline;
  final bool expanded;

  /// One line while closed (see [ConditionsCard.brief]).
  final bool brief;
  final String? placeName;
  final VoidCallback onToggle;

  const _Summary({
    required this.now,
    required this.forecast,
    required this.units,
    required this.staleFor,
    required this.offline,
    required this.expanded,
    required this.brief,
    this.placeName,
    required this.onToggle,
  });

  /// What the sky word does not say about seeing the slope.
  String? get _seeingNote => switch (now.top.seeing) {
        Seeing.flatLight => 'flat light',
        Seeing.poor => 'poor visibility',
        _ => null,
      };

  String _spoken() {
    final u = units;
    final top = now.top, base = now.base;
    final note = _seeingNote;
    final parts = <String>[
      'Mountain conditions',
      '${top.sky.word}${note == null ? '' : ', $note'}',
      'Top, ${u.spokenHeight(now.place.topElevationM)}: ${u.spokenTemp(top.tempC)}, feels like ${u.spokenTemp(top.feelsLikeC)}',
      'Base, ${u.spokenHeight(now.place.baseElevationM)}: ${u.spokenTemp(base.tempC)}, feels like ${u.spokenTemp(base.feelsLikeC)}',
      'Wind at the top ${u.spokenWind(top.windKmh, top.windDirDeg)}${top.gustKmh == null ? '' : ', gusts ${u.wind(top.gustKmh)}'}',
      if (now.freshSnowTopCm != null) 'Fresh snow in the last 24 hours: ${u.spokenSnow(now.freshSnowTopCm)}',
      if (now.expectedSnowTopCm != null) 'Expected in the next 24 hours: ${u.spokenSnow(now.expectedSnowTopCm)}',
      if (weatherOutlook(now, forecast, u) case final o when o.isNotEmpty) 'Later: ${o.map((p) => p.spoken).join(', ')}',
      if (now.day.sunset != null) 'Sunset ${now.dayIsTomorrow ? 'tomorrow ' : ''}at ${u.clock(forecast.localTime(now.day.sunset!))}',
      if (staleFor != null) '${offline ? 'Offline, updated' : 'Updated'} ${formatAgo(staleFor!.inMilliseconds)}',
    ];
    return '${parts.join('. ')}.';
  }

  /// The closed card on a short screen: sky, temperature at the top, then
  /// what matters more today: fresh snow if there is any, wind if not (or if
  /// the wind is strong enough to close lifts).
  Widget _briefLine(Color windColor) {
    final u = units;
    final top = now.top;
    final fresh = now.freshSnowTopCm;
    final snowy = (fresh ?? 0) >= 1 && windColor == AppColors.text;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: Sizes.tap + 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        child: Row(
          children: [
            _SkyIcon(top.sky.icon, size: Sizes.icon),
            const SizedBox(width: Space.sm + 2),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Whose weather this is, as the open card says in its header.
                  if (placeName case final name?)
                    Text(name.toUpperCase(),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.label.copyWith(fontSize: 11)),
                  Text(top.sky.word,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.heading.copyWith(fontSize: 16)),
                ],
              ),
            ),
            if (staleFor != null) ...[
              const SizedBox(width: Space.sm),
              Icon(offline ? Icons.cloud_off : Icons.history, size: 18, color: AppColors.warning),
            ],
            const SizedBox(width: Space.sm),
            ReadoutScale(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(u.temp(top.tempC), style: AppType.readoutSm),
                  const SizedBox(width: Space.md),
                  Text(
                    snowy ? u.snow(fresh) : u.wind(top.windKmh),
                    style: AppType.readoutSm.copyWith(color: snowy ? AppColors.accent : windColor),
                  ),
                  const SizedBox(width: 3),
                  Text(snowy ? u.snowUnit : u.windUnit, style: AppType.unit.copyWith(fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(width: Space.xs),
            const Icon(Icons.expand_more, size: 22, color: AppColors.textDim),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = units;
    final top = now.top, base = now.base;
    final fresh = now.freshSnowTopCm;
    final windColor = _windColor(top.windKmh, top.gustKmh);
    final note = _seeingNote;
    final compass = u.compass(top.windDirDeg);
    final stats = <Widget>[
      // The first three read as one line about the top.
      InlineStat(label: 'Top', value: u.temp(top.tempC)),
      InlineStat(label: 'Feels like', value: u.temp(top.feelsLikeC)),
      InlineStat(
        label: compass.isEmpty ? 'Wind' : 'Wind $compass',
        value: u.wind(top.windKmh),
        unit: u.windUnit,
        color: windColor == AppColors.text ? null : windColor,
      ),
      InlineStat(label: 'Base', value: u.temp(base.tempC)),
      InlineStat(
        label: 'Fresh snow',
        value: u.snow(fresh),
        unit: u.snowUnit,
        color: (fresh ?? 0) >= 1 ? AppColors.accent : null,
      ),
      InlineStat(label: 'Snow to come', value: u.snow(now.expectedSnowTopCm), unit: u.snowUnit),
    ];
    // Units keep their case: "M" would be megametres.
    final range = '${u.elevation(now.place.baseElevationM)}–${u.elevation(now.place.topElevationM)} ${u.heightUnit}';
    return Semantics(
      container: true,
      button: true,
      expanded: expanded,
      label: _spoken(),
      hint: expanded ? 'Hides the hourly forecast and details' : 'Shows the hourly forecast and details',
      onTap: onToggle,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () {
            Haptics.tick();
            onToggle();
          },
          child: brief && !expanded
              ? _briefLine(windColor)
              : Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _Header(
                  range: range,
                  placeName: placeName,
                  pill: staleFor == null
                      ? null
                      : Pill(
                          label: formatAgo(staleFor!.inMilliseconds),
                          icon: offline ? Icons.cloud_off : Icons.history,
                          color: AppColors.warning,
                        ),
                  expanded: expanded,
                ),
                const SizedBox(height: Space.sm),
                Row(
                  children: [
                    _SkyIcon(top.sky.icon, size: Sizes.icon),
                    const SizedBox(width: Space.sm + 2),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          text: top.sky.word,
                          children: [
                            if (note != null)
                              TextSpan(
                                // Breaks before the dot, never after it.
                                text: ' ·\u00A0$note',
                                style: TextStyle(color: top.seeing == Seeing.poor ? AppColors.warning : AppColors.textDim),
                              ),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.heading,
                      ),
                    ),
                    if (now.day.sunset != null) ...[
                      const SizedBox(width: Space.sm),
                      ReadoutScale(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.wb_twilight, size: 18, color: AppColors.textDim),
                            const SizedBox(width: 6),
                            Text(u.clock(forecast.localTime(now.day.sunset!)), style: AppType.mono.copyWith(color: AppColors.text)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                if (weatherOutlook(now, forecast, u) case final outlook when outlook.isNotEmpty) ...[
                  const SizedBox(height: Space.xxs),
                  Padding(
                    // Under the sky's word, as its second line.
                    padding: const EdgeInsets.only(left: Sizes.icon + Space.sm + 2),
                    child: _Outlook(outlook),
                  ),
                ],
                const SizedBox(height: Space.sm + 2),
                LayoutBuilder(
                  builder: (context, box) {
                    // Three across need about 100 each; a narrow phone or
                    // large text gets pairs instead of squeezed numbers.
                    final across = box.maxWidth >= 300 * ReadoutScale.of(context) ? 3 : 2;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < stats.length; i += across) ...[
                          if (i > 0) const SizedBox(height: Space.sm + 2),
                          StatStrip(framed: false, stats: stats.sublist(i, i + across)),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What changes later: "Snow easing by 10:00 · sun from 13:00", with wind
/// that matters in its warning colour.
class _Outlook extends StatelessWidget {
  final List<OutlookPhrase> phrases;
  const _Outlook(this.phrases);

  @override
  Widget build(BuildContext context) {
    Color colour(OutlookTone t) => switch (t) {
          OutlookTone.normal => AppColors.textDim,
          OutlookTone.warn => AppColors.warning,
          OutlookTone.alert => AppColors.stop,
        };
    return Text.rich(
      TextSpan(children: [
        for (int i = 0; i < phrases.length; i++) ...[
          // Breaks before the dot, never after it.
          if (i > 0) const TextSpan(text: ' ·\u00A0'),
          TextSpan(
            text: phrases[i].text,
            style: TextStyle(color: colour(phrases[i].tone), fontWeight: phrases[i].tone == OutlookTone.normal ? null : FontWeight.w700),
          ),
        ],
      ]),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: AppType.caption.copyWith(fontWeight: FontWeight.w600),
    );
  }
}

/// The card's title line, as on the run card: tick, name, a short read-out.
class _Header extends StatelessWidget {
  /// The elevations the forecast is for ("1450–3200 m").
  final String range;

  /// Takes the place of [range] when there is something to flag.
  final Widget? pill;
  final bool expanded;

  /// Where the forecast is for, when known.
  final String? placeName;
  const _Header({required this.range, required this.pill, required this.expanded, this.placeName});

  @override
  Widget build(BuildContext context) {
    final pill = this.pill;
    return ReadoutScale(
      child: LayoutBuilder(
        builder: (context, box) {
          // The title is never cut short for the sake of the range.
          final name = placeName;
          final title = name == null || name.isEmpty ? 'CONDITIONS' : name.toUpperCase();
          final showRange =
              pill == null && box.maxWidth >= (56 + title.length * 11 + range.length * 9) * ReadoutScale.of(context);
          return Row(
            children: [
              Container(width: 3, height: 14, color: AppColors.accent),
              const SizedBox(width: Space.sm),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.overline.copyWith(fontSize: 13, letterSpacing: 1.8)),
                    ),
                    if (pill != null) ...[
                      const SizedBox(width: Space.sm),
                      pill,
                    ],
                  ],
                ),
              ),
              if (showRange) ...[
                const SizedBox(width: Space.sm),
                Text(range, maxLines: 1, style: AppType.monoLabel.copyWith(letterSpacing: 1.5)),
              ],
              const SizedBox(width: Space.xs),
              Icon(expanded ? Icons.expand_less : Icons.expand_more, size: Sizes.icon, color: AppColors.textDim),
            ],
          );
        },
      ),
    );
  }
}

/// Points the way the wind blows (the direction given is where it comes from).
class _WindArrow extends StatelessWidget {
  final double fromDeg;
  final double size;
  final Color color;
  const _WindArrow(this.fromDeg, {required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: (fromDeg + 180) * math.pi / 180,
      child: Icon(Icons.navigation, size: size, color: color),
    );
  }
}

class _SkyIcon extends StatelessWidget {
  final WeatherIcon icon;
  final double size;
  const _SkyIcon(this.icon, {required this.size});

  // The one colour here that is not a role: the sun is yellow.
  static const _sun = Color(0xFFFFC53D);

  @override
  Widget build(BuildContext context) {
    final (IconData data, Color color) = switch (icon) {
      WeatherIcon.clearDay => (Icons.wb_sunny, _sun),
      WeatherIcon.clearNight => (Icons.nightlight_round, AppColors.textDim),
      WeatherIcon.partlyCloudyDay || WeatherIcon.partlyCloudyNight || WeatherIcon.cloudy => (Icons.cloud, AppColors.text),
      WeatherIcon.fog => (Icons.foggy, AppColors.textDim),
      WeatherIcon.drizzle => (Icons.grain, AppColors.accent),
      WeatherIcon.rain => (Icons.water_drop, AppColors.accent),
      WeatherIcon.sleet => (Icons.grain, AppColors.warning),
      WeatherIcon.snow => (Icons.cloudy_snowing, AppColors.text),
      WeatherIcon.heavySnow => (Icons.snowing, AppColors.text),
      WeatherIcon.thunder => (Icons.thunderstorm, AppColors.warning),
      WeatherIcon.unknown => (Icons.help_outline, AppColors.textDim),
    };
    final partly = icon == WeatherIcon.partlyCloudyDay || icon == WeatherIcon.partlyCloudyNight;
    if (!partly) return Icon(data, size: size, color: color);
    // Material has no sun-behind-cloud glyph: a small sun or moon peeks out
    // from behind the cloud.
    final night = icon == WeatherIcon.partlyCloudyNight;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -size * 0.08,
            top: -size * 0.08,
            child: Icon(night ? Icons.nightlight_round : Icons.wb_sunny, size: size * 0.62, color: night ? AppColors.textDim : _sun),
          ),
          Positioned(left: -size * 0.04, bottom: -size * 0.1, child: Icon(Icons.cloud, size: size * 0.86, color: AppColors.text)),
        ],
      ),
    );
  }
}

// --- expanded: hour by hour --------------------------------------------------

class _HourStrip extends StatelessWidget {
  final MountainConditions now;
  final MountainForecast forecast;
  final WeatherUnits units;
  const _HourStrip({required this.now, required this.forecast, required this.units});

  @override
  Widget build(BuildContext context) {
    final u = units;
    final top = now.stripTop, base = now.stripBase;
    final title = '${now.dayIsTomorrow ? 'TOMORROW' : 'TODAY'} HOUR BY HOUR';
    if (top.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Text('$title: not in this forecast', style: AppType.label),
      );
    }
    // Fixed row heights, so the strip follows the capped read-out scale.
    final scale = ReadoutScale.of(context);
    final rowHeight = 22.0 * scale;
    final legendStyle = AppType.monoLabel.copyWith(letterSpacing: 1);
    Widget legend(String text) => SizedBox(
          height: rowHeight,
          child: Align(alignment: Alignment.centerLeft, child: Text(text, maxLines: 1, style: legendStyle)),
        );
    Widget cell(Widget child) => Container(
          height: rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          alignment: Alignment.center,
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        );
    // A dry day does not need an empty snow row.
    final anySnow = top.any((h) => (h.snowfallCm ?? 0) >= 0.05);
    final nowLocal = forecast.localTime(now.top.time);
    return ReadoutScale(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(container: true, header: true, child: Text(title, style: AppType.label)),
            const SizedBox(height: Space.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(height: rowHeight * 2 + Space.xxs),
                      legend('TOP'),
                      legend('BASE'),
                      legend(u.windUnit),
                      if (anySnow) legend(u.snowUnit),
                    ],
                  ),
                ),
                const SizedBox(width: Space.sm),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      // All ten hours side by side when they fit; otherwise the
                      // strip scrolls instead of shrinking into unreadable type.
                      final least = 28.0 * scale;
                      var width = box.maxWidth / top.length;
                      if (width < least) {
                        // Half a column showing at the edge says "there is more".
                        final whole = (box.maxWidth / least).floor();
                        width = box.maxWidth / math.max(1.5, whole - 0.5);
                      }
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (int i = 0; i < top.length; i++)
                              _hour(u, top[i], i < base.length ? base[i] : null, width, cell,
                                  snowRow: anySnow,
                                  current: !now.dayIsTomorrow && forecast.localTime(top[i].time).hour == nowLocal.hour),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _hour(WeatherUnits u, HourConditions top, HourConditions? base, double width, Widget Function(Widget) cell,
      {required bool snowRow, required bool current}) {
    final hour = forecast.localTime(top.time).hour;
    final snow = top.snowfallCm ?? 0;
    final mono = AppType.mono.copyWith(fontSize: 13, color: AppColors.text);
    final label = [
      '$hour o\'clock',
      top.sky.word,
      'top ${u.spokenTemp(top.tempC)}',
      if (base != null) 'base ${u.spokenTemp(base.tempC)}',
      'wind ${u.spokenWind(top.windKmh, top.windDirDeg)}',
      if (snow >= 0.05) 'snow ${u.spokenSnow(snow)}',
    ].join(', ');
    return Semantics(
      container: true,
      label: label,
      child: ExcludeSemantics(
        child: Container(
          width: width,
          // Drawn over the column so the marked hour keeps the same text size.
          foregroundDecoration: current
              ? BoxDecoration(
                  color: AppColors.tintFill(AppColors.accent),
                  borderRadius: BorderRadius.circular(Radii.sm),
                  border: Border.all(color: AppColors.tintEdge(AppColors.accent)),
                )
              : null,
          padding: const EdgeInsets.symmetric(vertical: Space.xxs),
          child: Column(
            children: [
              cell(Text(hour.toString().padLeft(2, '0'),
                  style: mono.copyWith(color: current ? AppColors.accent : AppColors.textDim, fontWeight: FontWeight.w700))),
              cell(_SkyIcon(top.sky.icon, size: 18)),
              cell(Text(u.temp(top.tempC), style: mono.copyWith(fontWeight: FontWeight.w800))),
              cell(Text(base == null ? '' : u.temp(base.tempC), style: mono.copyWith(color: AppColors.textDim))),
              cell(Text(u.wind(top.windKmh), style: mono.copyWith(color: _windColor(top.windKmh, top.gustKmh)))),
              if (snowRow)
                cell(Text(snow < 0.05 ? '' : u.snow(snow), style: mono.copyWith(color: AppColors.accent, fontWeight: FontWeight.w800))),
            ],
          ),
        ),
      ),
    );
  }
}

// --- expanded: details -------------------------------------------------------

/// One line of the details: what it is, its value, and how to say the value
/// where it is full of symbols.
class _Detail {
  final Widget icon;
  final String label;
  final String value;
  final Color color;
  final String? spoken;
  const _Detail(this.icon, this.label, this.value, {this.color = AppColors.text, this.spoken});
}

class _Details extends StatelessWidget {
  final MountainConditions now;
  final MountainForecast forecast;
  final WeatherUnits units;
  const _Details({required this.now, required this.forecast, required this.units});

  static Widget _icon(IconData data) => Icon(data, size: 18, color: AppColors.textDim);

  @override
  Widget build(BuildContext context) {
    final u = units;
    final top = now.top, base = now.base;
    final seeing = top.seeing;
    // Hard spaces: on a narrow phone the gusts move to a second line whole.
    String wind(HourConditions h) => '${u.wind(h.windKmh)}\u00A0${u.windUnit}\u00A0${u.compass(h.windDirDeg)}'
        '${h.gustKmh == null ? '' : ' ·\u00A0gusts\u00A0${u.wind(h.gustKmh)}'}';
    String spokenWind(HourConditions h) =>
        '${u.spokenWind(h.windKmh, h.windDirDeg)}${h.gustKmh == null ? '' : ', gusts ${u.wind(h.gustKmh)}'}';
    String pair(double? a, double? b) => 'top ${u.snow(a)} / base ${u.snow(b)} ${u.snowUnit}';
    String spokenPair(double? a, double? b) => 'top ${u.spokenSnow(a)}, base ${u.spokenSnow(b)}';
    final rows = <_Detail>[
      _Detail(
        _icon(Icons.visibility),
        'Visibility',
        '${u.seeing(seeing)}${top.visibilityM == null ? '' : ' · ${u.visibility(top.visibilityM)}'}',
        color: seeing == Seeing.poor ? AppColors.warning : AppColors.text,
      ),
      if (base.sky.word != top.sky.word) _Detail(_icon(Icons.landscape), 'At the base', base.sky.word),
      _Detail(
        _icon(Icons.cloud_queue),
        'Cloud',
        '${u.percent(top.cloudPct)}${top.lowCloudPct == null ? '' : ' · low ${u.percent(top.lowCloudPct)}'}',
      ),
      if (now.freezingLevelM != null)
        _Detail(_icon(Icons.thermostat), 'Freezing level', '${u.height(now.freezingLevelM)} ${u.heightUnit}',
            spoken: u.spokenHeight(now.freezingLevelM)),
      _Detail(
        top.windDirDeg == null ? _icon(Icons.air) : _WindArrow(top.windDirDeg!, size: 18, color: AppColors.textDim),
        'Top wind',
        wind(top),
        color: _windColor(top.windKmh, top.gustKmh),
        spoken: spokenWind(top),
      ),
      _Detail(
        base.windDirDeg == null ? _icon(Icons.air) : _WindArrow(base.windDirDeg!, size: 18, color: AppColors.textDim),
        'Base wind',
        wind(base),
        color: _windColor(base.windKmh, base.gustKmh),
        spoken: spokenWind(base),
      ),
      _Detail(_icon(Icons.device_thermostat), 'Base feels like', u.temp(base.feelsLikeC), spoken: u.spokenTemp(base.feelsLikeC)),
      if (now.freshSnowTopCm != null && now.freshSnowBaseCm != null)
        _Detail(_icon(Icons.ac_unit), 'Snow, last 24 h', pair(now.freshSnowTopCm, now.freshSnowBaseCm),
            spoken: spokenPair(now.freshSnowTopCm, now.freshSnowBaseCm)),
      if (now.expectedSnowTopCm != null && now.expectedSnowBaseCm != null)
        _Detail(_icon(Icons.ac_unit), 'Snow, next 24 h', pair(now.expectedSnowTopCm, now.expectedSnowBaseCm),
            spoken: spokenPair(now.expectedSnowTopCm, now.expectedSnowBaseCm)),
      if ((now.snowDepthM ?? 0) > 0) _Detail(_icon(Icons.height), 'Snow depth (model)', u.snowDepth(now.snowDepthM)),
      if (now.day.sunrise != null && now.day.sunset != null)
        _Detail(
          _icon(Icons.wb_twilight),
          now.dayIsTomorrow ? 'Sun tomorrow' : 'Sun',
          '${u.clock(forecast.localTime(now.day.sunrise!))} to ${u.clock(forecast.localTime(now.day.sunset!))}',
        ),
      if (now.day.uvIndexMax != null)
        _Detail(_icon(Icons.wb_sunny_outlined), now.dayIsTomorrow ? 'UV index tomorrow' : 'UV index', 'up to ${u.uv(now.day.uvIndexMax)}'),
      _Detail(
        _icon(Icons.info_outline),
        'Forecast for',
        '${u.elevation(now.place.baseElevationM)} and ${u.elevation(now.place.topElevationM)} ${u.heightUnit}',
        spoken: '${u.elevation(now.place.baseElevationM)} and ${u.elevation(now.place.topElevationM)} ${u.imperial ? 'feet' : 'metres'}',
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, Space.sm, 14, Space.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final row in rows)
            Semantics(
              container: true,
              label: '${row.label}: ${row.spoken ?? row.value}',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(padding: const EdgeInsets.only(top: 1), child: row.icon),
                    const SizedBox(width: Space.sm + 2),
                    Expanded(
                      // A value too long for the line moves below its label
                      // in one piece.
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: Space.md,
                        runSpacing: Space.xxs,
                        children: [
                          Text(row.label, style: AppType.caption.copyWith(fontWeight: FontWeight.w600)),
                          Text(row.value, style: AppType.mono.copyWith(color: row.color)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// --- footer: age and credit --------------------------------------------------

class _Footer extends StatelessWidget {
  final WeatherService service;
  const _Footer({required this.service});

  @override
  Widget build(BuildContext context) {
    final age = service.age ?? Duration.zero;
    final stale = service.isStale && !service.busy;
    final String text;
    if (service.busy) {
      text = 'Updating…';
    } else if (stale && service.problem != null) {
      text = 'Offline · updated ${formatAgo(age.inMilliseconds)}';
    } else {
      text = 'Updated ${formatAgo(age.inMilliseconds)}';
    }
    final small = AppType.mono.copyWith(fontSize: 12);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, Space.sm, 14, Space.sm + 2),
        // Side by side; one under the other when the phone is narrow.
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: Space.md,
          runSpacing: Space.xxs,
          children: [
            Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: small.copyWith(color: stale ? AppColors.warning : null)),
            Text(WeatherService.attribution, maxLines: 2, overflow: TextOverflow.ellipsis, style: small),
          ],
        ),
      ),
    );
  }
}

// --- states without a forecast -----------------------------------------------

class _Loading extends StatelessWidget {
  const _Loading({super.key});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      child: const SurfaceCard(
        // A still icon on purpose: a spinner would keep the screen repainting
        // for something that takes a second or two.
        child: EmptyState(
          compact: true,
          icon: Icons.hourglass_top,
          title: 'Getting the mountain forecast…',
          message: 'Temperature, wind and snow for the top and the base.',
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final WeatherProblem? problem;
  final VoidCallback? onRetry;
  const _Empty({super.key, required this.problem, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final message = switch (problem) {
      WeatherProblem.offline || null => 'No connection. It loads by itself when there is signal.',
      WeatherProblem.rateLimited || WeatherProblem.unavailable => 'The weather service is not answering. It is tried again later.',
    };
    return SurfaceCard(
      onTap: onRetry,
      child: Row(
        children: [
          Expanded(
            child: EmptyState(
              compact: true,
              icon: Icons.cloud_off,
              color: AppColors.idle,
              title: 'No mountain forecast yet',
              message: message,
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: Space.sm),
            Text('RETRY', style: AppType.label.copyWith(color: AppColors.accent)),
          ],
        ],
      ),
    );
  }
}

/// One row when the owner has switched the weather off.
class _Off extends StatelessWidget {
  final VoidCallback? onOpenSettings;
  const _Off({super.key, this.onOpenSettings});

  @override
  Widget build(BuildContext context) {
    return ListRow(
      card: true,
      leading: const Icon(Icons.cloud_off),
      title: 'Mountain weather is off',
      subtitle: onOpenSettings == null ? null : 'Switch it on in Settings.',
      onTap: onOpenSettings,
    );
  }
}
