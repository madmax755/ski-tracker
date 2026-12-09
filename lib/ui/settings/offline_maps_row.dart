import 'package:material_ui/material_ui.dart';

import '../../services/offline_regions.dart';
import '../app_scope.dart';
import '../offline_maps_screen.dart';
import '../widgets.dart';

/// "2 areas saved · 48 MB" / "Nothing saved yet": the one line Settings says
/// about offline maps. [bytes] is null until the sizes have been added up.
String offlineMapsSummary({required int areas, int? bytes, bool downloading = false}) {
  if (downloading) return 'Saving an area now';
  if (areas == 0) return 'Nothing saved yet';
  final saved = areas == 1 ? '1 area saved' : '$areas areas saved';
  return bytes == null || bytes <= 0 ? saved : '$saved · ${formatBytes(bytes)}';
}

/// The way from Settings to [OfflineMapsScreen], which owns everything about
/// saving maps: this row only says how much is there.
class OfflineMapsRow extends StatefulWidget {
  const OfflineMapsRow({super.key});

  @override
  State<OfflineMapsRow> createState() => _OfflineMapsRowState();
}

class _OfflineMapsRowState extends State<OfflineMapsRow> with AppState<OfflineMapsRow> {
  late final OfflineRegions _regions = OfflineRegions.of(app);
  int? _bytes;

  /// False until the list of saved areas has been read from the phone.
  bool _loaded = false;
  bool _wasVisible = false;
  bool _wasDownloading = false;
  int _areasMeasured = -1;
  int _measuring = 0;

  @override
  void initState() {
    super.initState();
    _regions.addListener(_onRegions);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Adding the sizes up looks at every stored tile, so it waits until the
    // Settings tab is actually looked at: nothing happens at app start.
    final visible = Visibility.of(context);
    if (visible && !_wasVisible) _measure();
    _wasVisible = visible;
  }

  @override
  void dispose() {
    _regions.removeListener(_onRegions);
    super.dispose();
  }

  void _onRegions() {
    if (!mounted) return;
    final downloading = _regions.isDownloading;
    final finished = _wasDownloading && !downloading;
    _wasDownloading = downloading;
    setState(() {});
    // The list changes on every tile of a download; measure only when an
    // area was added, removed or finished.
    if (_wasVisible && !downloading && (finished || _regions.regions.length != _areasMeasured)) _measure();
  }

  Future<void> _measure() async {
    final run = ++_measuring;
    int? bytes;
    int areas = -1;
    try {
      await _regions.load();
      if (!mounted) return;
      if (!_loaded) setState(() => _loaded = true);
      final regions = _regions.regions;
      areas = regions.length;
      int sum = 0;
      for (final r in regions) {
        sum += await _regions.sizeOf(r);
        if (!mounted || run != _measuring) return;
      }
      bytes = sum;
    } catch (_) {
      // The row then says how many areas there are, without a size.
    }
    if (!mounted || run != _measuring) return;
    setState(() {
      _bytes = bytes;
      _areasMeasured = areas;
    });
  }

  Future<void> _open() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const OfflineMapsScreen()));
    if (mounted) _measure();
  }

  @override
  Widget build(BuildContext context) {
    final areas = _regions.regions.length;
    return ListRow(
      subtitleLines: 6,
      leading: const Icon(Icons.download_for_offline_outlined),
      title: 'Offline maps',
      subtitle: !_loaded && areas == 0
          ? 'Keep the map of your resort for when there is no signal'
          : offlineMapsSummary(
              areas: areas,
              bytes: areas == _areasMeasured ? _bytes : null,
              downloading: _regions.isDownloading,
            ),
      onTap: _open,
    );
  }
}
