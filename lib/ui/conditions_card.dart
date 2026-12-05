import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/weather.dart';
import '../services/weather_service.dart';
import 'theme.dart';

/// Mountain conditions at a glance: temperature at the top and the base, wind,
/// fresh snow, sky and sunset; tap for the day hour by hour and the details.
///
/// With a [place] the card also keeps the forecast up to date, and only while
/// the app is in the foreground: a position goes to the weather provider for
/// somebody looking at the screen, never from the background.
class ConditionsCard extends StatefulWidget {
  final WeatherService service;

  /// The ski area to keep a forecast for; null just shows what the service has.
  final WeatherPlace? place;
  final WeatherUnits units;
  final bool initiallyExpanded;

  /// Shown as a shortcut on the "weather is off" row.
  final VoidCallback? onOpenSettings;

  const ConditionsCard({
    super.key,
    required this.service,
    this.place,
    this.units = const WeatherUnits.metric(),
    this.initiallyExpanded = false,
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
        if (!service.enabled) return _OffRow(onOpenSettings: widget.onOpenSettings);
        final now = service.conditions;
        if (now == null) {
          // Before the first answer there is no problem yet: that is "loading".
          final loading = service.busy || (service.problem == null && widget.place != null && _foreground);
          if (loading) return const _LoadingPanel();
          // Without a place the card cannot ask for anything: no retry button.
          return _EmptyPanel(problem: service.problem, onRetry: widget.place == null ? null : () => _refresh(force: true));
        }
        return _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Summary(
                now: now,
                forecast: service.forecast!,
                units: widget.units,
                expanded: _expanded,
                onToggle: () => setState(() => _expanded = !_expanded),
              ),
              if (_expanded) ...[
                const _Rule(),
                _HourStrip(now: now, forecast: service.forecast!, units: widget.units),
                const _Rule(),
                _Details(now: now, forecast: service.forecast!, units: widget.units),
              ],
              const _Rule(),
              _Footer(service: service),
            ],
          ),
        );
      },
    );
  }
}

// --- text styles -----------------------------------------------------------

const _features = [FontFeature.tabularFigures()];

const _labelStyle = TextStyle(
  fontSize: 11.5,
  fontWeight: FontWeight.w700,
  letterSpacing: 1.6,
  fontFamily: monoFamily,
  fontFamilyFallback: monoFallback,
  color: AppColors.textDim,
);

const _bigStyle = TextStyle(
  fontSize: 38,
  height: 1.08,
  fontWeight: FontWeight.w800,
  letterSpacing: -1,
  color: AppColors.text,
  fontFeatures: _features,
);

const _subStyle = TextStyle(
  fontSize: 12.5,
  fontWeight: FontWeight.w600,
  fontFamily: monoFamily,
  fontFamilyFallback: monoFallback,
  fontFeatures: _features,
  color: AppColors.textDim,
);

const _valueStyle = TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.text, fontFeatures: _features);

/// Wind that starts to matter for lifts is amber, wind that stops them red.
Color _windColor(double? kmh, double? gustKmh) {
  final mean = kmh ?? 0, gust = gustKmh ?? 0;
  if (mean >= 70 || gust >= 100) return AppColors.stop;
  if (mean >= 45 || gust >= 70) return AppColors.warning;
  return AppColors.text;
}

// --- frames ----------------------------------------------------------------

/// The app's glass instrument panel (same recipe as the live speed card).
class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppColors.surfaceHigh, AppColors.surface],
        ),
        border: Border.all(color: AppColors.hairline, width: 1.5),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: Stack(
          children: [
            const Positioned(
              left: 24,
              right: 24,
              top: 0,
              height: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.transparent, AppColors.highlight, Colors.transparent])),
              ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) => const Divider(height: 1, thickness: 1, color: AppColors.hairline);
}

// --- the compact summary ---------------------------------------------------

class _Summary extends StatelessWidget {
  final MountainConditions now;
  final MountainForecast forecast;
  final WeatherUnits units;
  final bool expanded;
  final VoidCallback onToggle;

  const _Summary({required this.now, required this.forecast, required this.units, required this.expanded, required this.onToggle});

  String _spoken() {
    final u = units;
    final top = now.top, base = now.base;
    final parts = <String>[
      'Mountain conditions',
      top.sky.word,
      'Top, ${u.spokenHeight(now.place.topElevationM)}: ${u.spokenTemp(top.tempC)}, feels like ${u.spokenTemp(top.feelsLikeC)}',
      'Base, ${u.spokenHeight(now.place.baseElevationM)}: ${u.spokenTemp(base.tempC)}, feels like ${u.spokenTemp(base.feelsLikeC)}',
      'Wind at the top ${u.spokenWind(top.windKmh, top.windDirDeg)}${top.gustKmh == null ? '' : ', gusts ${u.wind(top.gustKmh)}'}',
      if (now.freshSnowTopCm != null) 'Fresh snow in the last 24 hours: ${u.spokenSnow(now.freshSnowTopCm)}',
      if (now.expectedSnowTopCm != null) 'Expected in the next 24 hours: ${u.spokenSnow(now.expectedSnowTopCm)}',
      if (now.day.sunset != null) 'Sunset ${now.dayIsTomorrow ? 'tomorrow ' : ''}at ${u.clock(forecast.localTime(now.day.sunset!))}',
    ];
    return '${parts.join('. ')}.';
  }

  @override
  Widget build(BuildContext context) {
    final u = units;
    final top = now.top, base = now.base;
    final fresh = now.freshSnowTopCm, next = now.expectedSnowTopCm;
    final windColor = _windColor(top.windKmh, top.gustKmh);
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: onToggle,
          child: Semantics(
            container: true,
            label: _spoken(),
            child: ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      // Room for the expand button in the corner.
                      padding: const EdgeInsets.only(right: 36),
                      child: Row(
                        children: [
                          _SkyIcon(top.sky.icon, size: 26),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              top.sky.word.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, letterSpacing: 1.6, color: AppColors.text),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    LayoutBuilder(
                      builder: (context, box) {
                        final scale = MediaQuery.textScalerOf(context).scale(1);
                        final topTemp = _Readout(
                          label: 'TOP ${u.elevation(now.place.topElevationM)} ${u.heightUnit}',
                          value: u.temp(top.tempC),
                          sub: 'feels ${u.temp(top.feelsLikeC)}',
                        );
                        final baseTemp = _Readout(
                          label: 'BASE ${u.elevation(now.place.baseElevationM)} ${u.heightUnit}',
                          value: u.temp(base.tempC),
                          sub: 'feels ${u.temp(base.feelsLikeC)}',
                        );
                        final snowColor = (fresh ?? 0) >= 1 ? AppColors.accent : AppColors.text;
                        Widget row(List<Widget> cells) => Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (int i = 0; i < cells.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 10),
                                  Expanded(child: cells[i]),
                                ],
                              ],
                            );
                        if (box.maxWidth >= 255 * scale) {
                          final three = row([
                            topTemp,
                            baseTemp,
                            _Readout(
                              label: 'SNOW 24 H',
                              value: u.snow(fresh),
                              unit: u.snowUnit,
                              color: snowColor,
                              // "next" as in the label: the 24 hours to come.
                              sub: next == null ? '' : 'next: ${u.snow(next)} ${u.snowUnit}',
                            ),
                          ]);
                          // The three need about 300 to sit comfortably. A bit
                          // less: shrink them together so they stay in line.
                          final comfortable = 300 * scale;
                          if (box.maxWidth >= comfortable) return three;
                          return FittedBox(fit: BoxFit.scaleDown, child: SizedBox(width: comfortable, child: three));
                        }
                        // Narrow phone or large text: a 2 x 2 grid keeps the
                        // numbers big instead of squeezing three across.
                        return Column(
                          children: [
                            row([topTemp, baseTemp]),
                            const SizedBox(height: 8),
                            row([
                              _Readout(label: 'SNOW 24 H', value: u.snow(fresh), unit: u.snowUnit, color: snowColor),
                              _Readout(label: 'NEXT 24 H', value: u.snow(next), unit: u.snowUnit),
                            ]),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 18,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        // In pieces, so a narrow phone can break the line between them.
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.air, size: 20, color: windColor == AppColors.text ? AppColors.textDim : windColor),
                                const SizedBox(width: 6),
                                Text('${u.wind(top.windKmh)} ${u.windUnit}', style: _valueStyle.copyWith(color: windColor)),
                              ],
                            ),
                            if (top.windDirDeg != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _WindArrow(top.windDirDeg!, size: 16),
                                  const SizedBox(width: 2),
                                  Text(u.compass(top.windDirDeg), style: _valueStyle),
                                ],
                              ),
                            if (top.gustKmh != null) Text('gusts ${u.wind(top.gustKmh)}', style: _subStyle),
                          ],
                        ),
                        if (now.day.sunset != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.wb_twilight, size: 20, color: AppColors.textDim),
                              const SizedBox(width: 6),
                              Text(u.clock(forecast.localTime(now.day.sunset!)), style: _valueStyle),
                              if (now.dayIsTomorrow) ...[
                                const SizedBox(width: 6),
                                const Text('tomorrow', style: _subStyle),
                              ],
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          right: 2,
          child: Semantics(
            container: true,
            button: true,
            expanded: expanded,
            label: expanded ? 'Hide the hourly forecast and details' : 'Show the hourly forecast and details',
            excludeSemantics: true,
            onTap: onToggle,
            child: InkResponse(
              onTap: onToggle,
              radius: 24,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(expanded ? Icons.expand_less : Icons.expand_more, color: AppColors.textDim, size: 28),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Small caps label, big number, one line of small print.
class _Readout extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;
  final String? sub;
  final Color color;

  const _Readout({required this.label, required this.value, this.unit, this.sub, this.color = AppColors.text});

  @override
  Widget build(BuildContext context) {
    Widget fit(Widget child) => FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: child);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        fit(Text(label, maxLines: 1, style: _labelStyle)),
        fit(Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(value, maxLines: 1, style: _bigStyle.copyWith(color: color)),
            if (unit != null) ...[
              const SizedBox(width: 4),
              Text(unit!, style: _subStyle.copyWith(fontSize: 15)),
            ],
          ],
        )),
        if (sub != null) fit(Text(sub!, maxLines: 1, style: _subStyle)),
      ],
    );
  }
}

/// Points the way the wind blows (the direction given is where it comes from).
class _WindArrow extends StatelessWidget {
  final double fromDeg;
  final double size;
  const _WindArrow(this.fromDeg, {required this.size});

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: (fromDeg + 180) * math.pi / 180,
      child: Icon(Icons.navigation, size: size, color: AppColors.textDim),
    );
  }
}

class _SkyIcon extends StatelessWidget {
  final WeatherIcon icon;
  final double size;
  const _SkyIcon(this.icon, {required this.size});

  static const _sun = Color(0xFFFFC53D);
  static const _moon = Color(0xFFC9D4E0);

  @override
  Widget build(BuildContext context) {
    final (IconData data, Color color) = switch (icon) {
      WeatherIcon.clearDay => (Icons.wb_sunny, _sun),
      WeatherIcon.clearNight => (Icons.nightlight_round, _moon),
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
            child: Icon(night ? Icons.nightlight_round : Icons.wb_sunny, size: size * 0.62, color: night ? _moon : _sun),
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
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final title = '${now.dayIsTomorrow ? 'TOMORROW' : 'TODAY'} HOUR BY HOUR';
    if (top.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Text('$title: not in this forecast', style: _labelStyle),
      );
    }
    final rowHeight = 22.0 * scale;
    Widget legend(String text) => SizedBox(
          height: rowHeight,
          child: Align(alignment: Alignment.centerLeft, child: Text(text, maxLines: 1, style: _labelStyle.copyWith(fontSize: 10.5, letterSpacing: 1))),
        );
    Widget cell(Widget child) => Container(
          height: rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          alignment: Alignment.center,
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        );
    // A dry day does not need an empty snow row.
    final anySnow = top.any((h) => (h.snowfallCm ?? 0) >= 0.05);
    const mono = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      fontFamily: monoFamily,
      fontFamilyFallback: monoFallback,
      fontFeatures: _features,
      color: AppColors.text,
    );
    final nowLocal = forecast.localTime(now.top.time);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(container: true, header: true, child: Text(title, style: _labelStyle)),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(height: rowHeight * 2 + 2),
                    legend('TOP'),
                    legend('BASE'),
                    legend(u.windUnit.toUpperCase()),
                    if (anySnow) legend(u.snowUnit.toUpperCase()),
                  ],
                ),
              ),
              const SizedBox(width: 6),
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
                            _hour(u, top[i], i < base.length ? base[i] : null, width, cell, mono,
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
    );
  }

  Widget _hour(WeatherUnits u, HourConditions top, HourConditions? base, double width, Widget Function(Widget) cell, TextStyle mono,
      {required bool snowRow, required bool current}) {
    final hour = forecast.localTime(top.time).hour;
    final snow = top.snowfallCm ?? 0;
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
                  color: AppColors.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.accent.withValues(alpha: 0.55)),
                )
              : null,
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            children: [
              cell(Text(hour.toString().padLeft(2, '0'), style: mono.copyWith(color: current ? AppColors.accent : AppColors.textDim, fontWeight: FontWeight.w700))),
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

class _Details extends StatelessWidget {
  final MountainConditions now;
  final MountainForecast forecast;
  final WeatherUnits units;
  const _Details({required this.now, required this.forecast, required this.units});

  @override
  Widget build(BuildContext context) {
    final u = units;
    final top = now.top, base = now.base;
    final seeing = top.seeing;
    String pair(double? a, double? b) => 'top ${u.snow(a)} / base ${u.snow(b)} ${u.snowUnit}';
    String spokenPair(double? a, double? b) => 'top ${u.spokenSnow(a)}, base ${u.spokenSnow(b)}';
    // Icon, label, value and, where the value is full of symbols, how to say it.
    final rows = <(IconData, String, String, Color, String?)>[
      (
        Icons.visibility,
        'Visibility',
        '${u.seeing(seeing)}${top.visibilityM == null ? '' : ' · ${u.visibility(top.visibilityM)}'}',
        seeing == Seeing.poor ? AppColors.warning : AppColors.text,
        null
      ),
      if (base.sky.word != top.sky.word) (Icons.landscape, 'At the base', base.sky.word, AppColors.text, null),
      (
        Icons.cloud_queue,
        'Cloud',
        '${u.percent(top.cloudPct)}${top.lowCloudPct == null ? '' : ' · low ${u.percent(top.lowCloudPct)}'}',
        AppColors.text,
        null
      ),
      if (now.freezingLevelM != null)
        (
          Icons.thermostat,
          'Freezing level',
          '${u.height(now.freezingLevelM)} ${u.heightUnit}',
          AppColors.text,
          u.spokenHeight(now.freezingLevelM)
        ),
      (
        Icons.air,
        'Base wind',
        '${u.wind(base.windKmh)} ${u.windUnit} ${u.compass(base.windDirDeg)}${base.gustKmh == null ? '' : ' · gusts ${u.wind(base.gustKmh)}'}',
        _windColor(base.windKmh, base.gustKmh),
        '${u.spokenWind(base.windKmh, base.windDirDeg)}${base.gustKmh == null ? '' : ', gusts ${u.wind(base.gustKmh)}'}'
      ),
      if (now.freshSnowTopCm != null && now.freshSnowBaseCm != null)
        (
          Icons.ac_unit,
          'Snow, last 24 h',
          pair(now.freshSnowTopCm, now.freshSnowBaseCm),
          AppColors.text,
          spokenPair(now.freshSnowTopCm, now.freshSnowBaseCm)
        ),
      if (now.expectedSnowTopCm != null && now.expectedSnowBaseCm != null)
        (
          Icons.ac_unit,
          'Snow, next 24 h',
          pair(now.expectedSnowTopCm, now.expectedSnowBaseCm),
          AppColors.text,
          spokenPair(now.expectedSnowTopCm, now.expectedSnowBaseCm)
        ),
      if ((now.snowDepthM ?? 0) > 0) (Icons.height, 'Snow depth (model)', u.snowDepth(now.snowDepthM), AppColors.text, null),
      if (now.day.sunrise != null && now.day.sunset != null)
        (
          Icons.wb_twilight,
          now.dayIsTomorrow ? 'Sun tomorrow' : 'Sun',
          '${u.clock(forecast.localTime(now.day.sunrise!))} to ${u.clock(forecast.localTime(now.day.sunset!))}',
          AppColors.text,
          null
        ),
      if (now.day.uvIndexMax != null)
        (
          Icons.wb_sunny_outlined,
          now.dayIsTomorrow ? 'UV index tomorrow' : 'UV index',
          'up to ${u.uv(now.day.uvIndexMax)}',
          AppColors.text,
          null
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        children: [
          for (final (icon, label, value, color, spoken) in rows)
            Semantics(
              container: true,
              label: '$label: ${spoken ?? value}',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, size: 18, color: AppColors.textDim),
                    const SizedBox(width: 10),
                    Expanded(
                      // A value too long for the line moves below its label
                      // in one piece.
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        runSpacing: 2,
                        children: [
                          Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textDim)),
                          Text(
                            value,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              fontFamily: monoFamily,
                              fontFamilyFallback: monoFallback,
                              fontFeatures: _features,
                              color: color,
                            ),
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
    final offline = service.problem != null;
    final stale = service.isStale;
    final String text;
    if (service.busy) {
      text = 'Updating…';
    } else if (stale && offline) {
      text = 'Offline · updated ${formatAgo(age.inMilliseconds)}';
    } else {
      text = 'Updated ${formatAgo(age.inMilliseconds)}';
    }
    final color = stale && !service.busy ? AppColors.warning : AppColors.textDim;
    final small = _subStyle.copyWith(fontSize: 11);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 7, 16, 9),
        // Side by side; one under the other when the phone is narrow.
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 2,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (stale && !service.busy) ...[
                  Icon(offline ? Icons.cloud_off : Icons.history, size: 15, color: color),
                  const SizedBox(width: 6),
                ],
                Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: small.copyWith(color: color))),
              ],
            ),
            Text(WeatherService.attribution, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
          ],
        ),
      ),
    );
  }
}

// --- states without a forecast -----------------------------------------------

class _LoadingPanel extends StatelessWidget {
  const _LoadingPanel();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      child: const _Panel(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 18, 16, 18),
          child: Row(
            children: [
              // A still icon on purpose: a spinner would keep the screen
              // repainting for something that takes a second or two.
              Icon(Icons.hourglass_top, size: 24, color: AppColors.textDim),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Getting the mountain forecast…',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyPanel extends StatelessWidget {
  final WeatherProblem? problem;
  final VoidCallback? onRetry;
  const _EmptyPanel({required this.problem, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final (String title, String text) = switch (problem) {
      WeatherProblem.offline || null => ('No mountain forecast yet', 'No connection. It loads by itself when there is signal.'),
      WeatherProblem.rateLimited ||
      WeatherProblem.unavailable =>
        ('No mountain forecast yet', 'The weather service is not answering. It is tried again later.'),
    };
    return _Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
        child: Row(
          children: [
            const Icon(Icons.cloud_off, size: 26, color: AppColors.textDim),
            const SizedBox(width: 12),
            Expanded(
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.text)),
                    const SizedBox(height: 2),
                    Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textDim)),
                  ],
                ),
              ),
            ),
            if (onRetry != null)
              TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(64, 48), foregroundColor: AppColors.accent),
                onPressed: onRetry,
                child: const Text('RETRY', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.2)),
              )
            else
              const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }
}

/// One quiet line when the owner has switched the weather off.
class _OffRow extends StatelessWidget {
  final VoidCallback? onOpenSettings;
  const _OffRow({this.onOpenSettings});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, size: 20, color: AppColors.textDim),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Mountain weather is off',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textDim),
            ),
          ),
          if (onOpenSettings != null)
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 48), foregroundColor: AppColors.accent),
              onPressed: onOpenSettings,
              child: const Text('SETTINGS', style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.2)),
            ),
        ],
      ),
    );
  }
}
