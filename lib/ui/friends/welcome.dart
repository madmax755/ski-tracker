import 'package:material_ui/material_ui.dart';

import '../../core/map_way.dart';
import '../theme.dart';
import '../widgets.dart';
import 'friend_view.dart';
import 'kit.dart';

/// The Friends tab before there is a group: shows what a group gives you (a
/// small picture of friends on a mountain), says what is shared and when, and
/// offers the two ways in.
class FriendsWelcome extends StatelessWidget {
  final VoidCallback? onCreate;
  final VoidCallback? onJoin;
  const FriendsWelcome({super.key, required this.onCreate, required this.onJoin});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.gutter, Space.md, Space.gutter, Space.xl),
      children: [
        const _Preview(),
        const SizedBox(height: Space.xl - 4),
        Semantics(
          header: true,
          child: const Text('See your friends on the mountain', style: AppType.title),
        ),
        const SizedBox(height: Space.sm),
        Text(
          'Make a group for the trip. Everyone in it shows up on the piste map while they ski.',
          style: AppType.body.copyWith(color: AppColors.textDim),
        ),
        const SizedBox(height: Space.lg),
        const _Point(Icons.place_outlined, AppColors.skiing, 'Who is on which lift or piste, and how far from you'),
        const _Point(Icons.flag_outlined, meetupColor, 'One meet-up point the whole group can see'),
        const _Point(Icons.leaderboard_outlined, AppColors.lift, 'Today\'s runs, vertical and top speed, side by side'),
        const SizedBox(height: Space.lg),
        PrimaryButton(label: 'Create a group', icon: Icons.add, size: ButtonSize.glove, onPressed: onCreate),
        const SizedBox(height: Space.sm + 2),
        SecondaryButton(label: 'Join with a code', icon: Icons.login, size: ButtonSize.glove, onPressed: onJoin),
        const SizedBox(height: Space.lg),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(Icons.lock_outline, size: 18, color: AppColors.textDim),
            ),
            const SizedBox(width: Space.sm),
            Expanded(
              child: Text(
                'Your position is shared only while you are recording, and only with your group. '
                'You can pause it or leave at any time.',
                style: AppType.caption,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Point extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  const _Point(this.icon, this.color, this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.md),
      child: Row(
        children: [
          IconDisc(icon: icon, color: color, size: 38),
          const SizedBox(width: Space.md),
          Expanded(child: Text(text, style: AppType.body.copyWith(fontSize: 15, height: 1.3, fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}

/// A small picture of the thing itself: three friends and a meet-up flag on
/// a slope, drawn with the same discs the list and the map use.
class _Preview extends StatelessWidget {
  const _Preview();

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: GlassPanel(
        padding: EdgeInsets.zero,
        child: SizedBox(
          height: 176,
          child: LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth, h = box.maxHeight;
            Widget at(double x, double y, Widget child) => Positioned(
                  left: w * x,
                  top: h * y,
                  child: FractionalTranslation(translation: const Offset(-0.5, -0.5), child: child),
                );
            return MediaQuery.withNoTextScaling(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(child: CustomPaint(painter: _SlopePainter())),
                  at(0.30, 0.40, const FriendAvatar(initials: 'SA', color: AppColors.lift, size: 38, badge: AppIcons.lift)),
                  at(0.30, 0.67, const _Tag('On Masse 1')),
                  at(0.66, 0.34, const FriendAvatar(initials: 'JO', color: AppColors.skiing, size: 38, badge: Icons.downhill_skiing)),
                  at(0.69, 0.61, const _Tag('350 m · NE')),
                  at(0.50, 0.80, const IconDisc(icon: Icons.flag_rounded, color: meetupColor, size: 34)),
                  at(0.84, 0.80, const FriendAvatar(initials: 'PR', color: AppColors.idle, size: 34)),
                ],
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  const _Tag(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.background.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(Radii.sm - 2),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Text(text, style: factText(size: 12, color: AppColors.text, weight: FontWeight.w700)),
    );
  }
}

class _SlopePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    Offset p(double x, double y) => Offset(w * x, h * y);

    // Two ridges, the nearer one a touch lighter.
    final far = Path()
      ..moveTo(0, h * 0.62)
      ..lineTo(w * 0.18, h * 0.34)
      ..lineTo(w * 0.30, h * 0.46)
      ..lineTo(w * 0.52, h * 0.12)
      ..lineTo(w * 0.70, h * 0.40)
      ..lineTo(w * 0.84, h * 0.26)
      ..lineTo(w, h * 0.50)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(far, Paint()..color = AppColors.text.withValues(alpha: 0.035));
    canvas.drawPath(
        far,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = AppColors.hairline);

    Paint line(Color c, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = c;

    // A red and a blue piste from the summit.
    final red = Path()
      ..moveTo(w * 0.52, h * 0.14)
      ..cubicTo(w * 0.60, h * 0.30, w * 0.74, h * 0.34, w * 0.66, h * 0.52)
      ..cubicTo(w * 0.60, h * 0.66, w * 0.80, h * 0.70, w * 0.86, h * 0.92);
    canvas.drawPath(red, line(difficultyColor(Difficulty.intermediate).withValues(alpha: 0.75), 3));
    final blue = Path()
      ..moveTo(w * 0.52, h * 0.14)
      ..cubicTo(w * 0.44, h * 0.36, w * 0.56, h * 0.52, w * 0.50, h * 0.72)
      ..cubicTo(w * 0.47, h * 0.84, w * 0.36, h * 0.86, w * 0.22, h * 0.94);
    canvas.drawPath(blue, line(difficultyColor(Difficulty.easy).withValues(alpha: 0.8), 3));

    // A lift, dashed, up the left flank.
    final a = p(0.12, 0.92), b = p(0.50, 0.14);
    const dashes = 14;
    for (var i = 0; i < dashes; i++) {
      final t0 = i / dashes, t1 = (i + 0.55) / dashes;
      canvas.drawLine(Offset.lerp(a, b, t0)!, Offset.lerp(a, b, t1)!, line(AppColors.liftLine, 2));
    }
  }

  @override
  bool shouldRepaint(_SlopePainter old) => false;
}
