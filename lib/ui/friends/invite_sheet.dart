import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';
import 'package:share_plus/share_plus.dart';

import '../app_scope.dart';
import '../theme.dart';
import '../widgets.dart';

/// A QR code drawn in black on white, with the quiet zone scanners need.
class QrView extends StatelessWidget {
  final String data;
  final double size;
  const QrView({super.key, required this.data, this.size = 232});

  @override
  Widget build(BuildContext context) {
    QrImage? image;
    try {
      image = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium));
    } catch (_) {
      // Far too long for a QR code: an invite link never is.
    }
    return Semantics(
      image: true,
      label: 'QR code of the invite link',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(Radii.lg)),
        child: image == null ? null : CustomPaint(painter: _QrPainter(image)),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;
  const _QrPainter(this.image);

  /// Light modules around the code, as the QR standard asks for.
  static const _quiet = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final n = image.moduleCount;
    // Whole pixels per module keep the edges crisp; the rest is margin.
    final cell = (size.shortestSide / (n + 2 * _quiet)).floorToDouble().clamp(1.0, double.infinity);
    final origin = Offset((size.width - cell * n) / 2, (size.height - cell * n) / 2);
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var r = 0; r < n; r++) {
      // One rectangle per run of dark modules: fewer seams than one per module.
      var c = 0;
      while (c < n) {
        if (!image.isDark(r, c)) {
          c++;
          continue;
        }
        final start = c;
        while (c < n && image.isDark(r, c)) {
          c++;
        }
        canvas.drawRect(
            Rect.fromLTWH(origin.dx + start * cell, origin.dy + r * cell, (c - start) * cell, cell), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}

/// Invite people without anyone typing: a share sheet with the invitation,
/// a QR code for the friend standing next to you, and copy buttons.
Future<void> showInviteSheet(BuildContext context) {
  final group = AppScope.of(context).friends.group;
  final name = (AppScope.of(context).friends.engine.groupName ?? group?.groupName ?? '').trim();
  return showAppSheet<void>(
    context,
    title: name.isEmpty ? 'Invite friends' : 'Invite to $name',
    subtitle: 'Anyone with the link or the code can join and see the group on the map.',
    builder: (_) => const _InviteBody(),
  );
}

class _InviteBody extends StatefulWidget {
  const _InviteBody();

  @override
  State<_InviteBody> createState() => _InviteBodyState();
}

class _InviteBodyState extends State<_InviteBody> with AppState<_InviteBody> {
  /// What was just copied ("Link copied"), shown in the sheet itself: a
  /// snack bar would be hidden behind it.
  String? _note;

  Future<void> _copy(String text, String note) async {
    await Clipboard.setData(ClipboardData(text: text));
    Haptics.tick();
    if (mounted) setState(() => _note = note);
  }

  Future<void> _share(String text) async {
    final box = context.findRenderObject() as RenderBox?;
    try {
      await SharePlus.instance.share(ShareParams(
        text: text,
        subject: 'Join my ski group',
        // iPad anchors the share sheet to a rectangle.
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
      ));
    } catch (_) {
      // No share sheet on this device: the clipboard always works.
      await _copy(text, 'Invitation copied. Paste it into a message.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final friends = app.friends;
    return ListenableBuilder(
      listenable: friends,
      builder: (context, _) {
        final group = friends.group;
        if (group == null) return const SizedBox.shrink();
        final link = friends.inviteLink;
        final text = friends.inviteText ?? group.code;
        return LayoutBuilder(builder: (context, box) {
          final qrSize = (box.maxWidth - 2 * Space.lg).clamp(140.0, 248.0);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (link != null) ...[
                Center(child: QrView(data: link, size: qrSize)),
                const SizedBox(height: Space.sm + 2),
                Text(
                  'Standing next to each other? Point their phone camera at this.',
                  textAlign: TextAlign.center,
                  style: AppType.caption,
                ),
                const SizedBox(height: Space.lg),
              ],
              SurfaceCard(
                onTap: () => _copy(group.code, 'Code copied'),
                semanticLabel: 'Join code ${group.code.split('').join(' ')}. Copies the code',
                padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.md, Space.md),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('JOIN CODE', style: AppType.monoLabel),
                          const SizedBox(height: Space.xxs),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              group.code,
                              style: AppType.readoutLg.copyWith(
                                fontSize: 34,
                                letterSpacing: 3,
                                color: AppColors.accent,
                                fontFamily: monoFamily,
                                fontFamilyFallback: monoFallback,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.copy, color: AppColors.textDim),
                  ],
                ),
              ),
              if (link == null) ...[
                const SizedBox(height: Space.sm),
                Text('Friends open the Friends tab, tap “Join with a code” and enter it.', style: AppType.caption),
              ],
              const SizedBox(height: Space.md),
              PrimaryButton(
                label: 'Share invitation',
                icon: Icons.ios_share,
                size: ButtonSize.glove,
                onPressed: () => _share(text),
              ),
              if (link != null) ...[
                const SizedBox(height: Space.sm + 2),
                SecondaryButton(label: 'Copy link', icon: Icons.link, onPressed: () => _copy(link, 'Link copied')),
              ],
              SwapFade(
                child: _note == null
                    ? const SizedBox(key: ValueKey('none'), width: double.infinity)
                    : Padding(
                        key: ValueKey(_note),
                        padding: const EdgeInsets.only(top: Space.md),
                        child: Semantics(
                          liveRegion: true,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.check_circle, size: 18, color: AppColors.start),
                              const SizedBox(width: 6),
                              Flexible(child: Text(_note!, style: AppType.caption.copyWith(color: AppColors.text))),
                            ],
                          ),
                        ),
                      ),
              ),
            ],
          );
        });
      },
    );
  }
}
