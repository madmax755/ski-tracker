import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// Open a bottom sheet in the app's look. [builder] returns the sheet's
/// content, which is placed in a [SheetScaffold] with [title].
///
/// Use a sheet for a short task or detail that belongs to the current screen
/// (a friend's details, a run, map layers). It moves up with the keyboard and
/// scrolls when the content is taller than the screen. Close it with
/// `Navigator.pop(context, result)`.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required WidgetBuilder builder,
  List<Widget> actions = const [],
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    builder: (context) => SheetScaffold(title: title, subtitle: subtitle, actions: actions, child: builder(context)),
  );
}

/// The body of a bottom sheet: glass surface with rounded top, grab handle,
/// [title], scrolling [child] and optional [actions] (buttons, stacked at the
/// bottom, primary first). Normally reached through [showAppSheet].
class SheetScaffold extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget child;
  final List<Widget> actions;

  const SheetScaffold({super.key, required this.title, this.subtitle, required this.child, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      // Stay above the keyboard.
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.9),
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl)),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [AppColors.surfaceHigh, AppColors.surface],
            stops: [0, 0.35],
          ),
          border: Border(
            top: BorderSide(color: AppColors.hairline, width: 1.5),
            left: BorderSide(color: AppColors.hairline, width: 1.5),
            right: BorderSide(color: AppColors.hairline, width: 1.5),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: Space.sm),
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(color: AppColors.textFaint, borderRadius: BorderRadius.circular(3)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.xl - 4, Space.lg, Space.xl - 4, Space.sm),
                child: Semantics(
                  header: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: AppType.title),
                      if (subtitle != null) ...[
                        const SizedBox(height: Space.xs),
                        Text(subtitle!, style: AppType.caption),
                      ],
                    ],
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(Space.xl - 4, Space.sm, Space.xl - 4, Space.lg),
                  child: child,
                ),
              ),
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.xl - 4, 0, Space.xl - 4, Space.lg),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (int i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(height: Space.sm + 2),
                        actions[i],
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
