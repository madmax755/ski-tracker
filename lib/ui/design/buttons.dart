import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'haptics.dart';
import 'tokens.dart';

/// Button heights. On the mountain use [glove] or [hero]; [regular] is for
/// calm contexts (dialogs, settings), [compact] for a small action in a row.
enum ButtonSize {
  compact(44, 12, 18),
  regular(52, Radii.md, 22),
  glove(Sizes.glove, 18, 28),
  hero(Sizes.hero, 24, 48);

  const ButtonSize(this.height, this.radius, this.iconSize);
  final double height;
  final double radius;
  final double iconSize;

  TextStyle get textStyle => switch (this) {
        ButtonSize.compact => AppType.button.copyWith(fontSize: 15),
        ButtonSize.regular => AppType.button,
        ButtonSize.glove => AppType.buttonGlove,
        ButtonSize.hero => AppType.buttonHero,
      };
}

/// The main action of a screen or dialog: a solid, bright button. One per
/// view. [color] says what it does: [AppColors.accent] by default,
/// [AppColors.start] to begin, [AppColors.stop] to destroy.
///
/// Full width unless [expand] is false. Null [onPressed] disables it.
/// While [busy] it shows a spinner in place of the icon and ignores taps:
/// keep the label as it is ("Join group"), the spinner says "working".
class PrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final ButtonSize size;
  final Color color;
  final bool expand;

  /// The action is under way: spinner, no taps, not dimmed.
  final bool busy;

  /// Replaces [label] for screen readers ("Start recording").
  final String? semanticLabel;

  const PrimaryButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.size = ButtonSize.regular,
    this.color = AppColors.accent,
    this.expand = true,
    this.busy = false,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final onColor = color == AppColors.stop ? AppColors.text : AppColors.onBright;
    return _ButtonBase(
      label: label,
      icon: icon,
      onPressed: onPressed,
      size: size,
      expand: expand,
      busy: busy,
      semanticLabel: semanticLabel,
      fill: color,
      foreground: onColor,
      border: null,
    );
  }
}

/// A quieter action next to or below a primary one: outlined, on glass.
/// [color] tints the outline and label ([AppColors.stop] for "Leave group").
/// [busy] works as on [PrimaryButton].
class SecondaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final ButtonSize size;
  final Color? color;
  final bool expand;
  final bool busy;
  final String? semanticLabel;

  const SecondaryButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.size = ButtonSize.regular,
    this.color,
    this.expand = true,
    this.busy = false,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final color = this.color;
    return _ButtonBase(
      label: label,
      icon: icon,
      onPressed: onPressed,
      size: size,
      expand: expand,
      busy: busy,
      semanticLabel: semanticLabel,
      fill: color == null ? AppColors.surface : Color.alphaBlend(AppColors.tintFill(color), AppColors.background),
      foreground: color ?? AppColors.text,
      border: color == null ? AppColors.hairline : AppColors.tintEdge(color),
    );
  }
}

class _ButtonBase extends StatefulWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final ButtonSize size;
  final bool expand;
  final bool busy;
  final String? semanticLabel;
  final Color fill;
  final Color foreground;
  final Color? border;

  const _ButtonBase({
    required this.label,
    required this.icon,
    required this.onPressed,
    required this.size,
    required this.expand,
    required this.busy,
    required this.semanticLabel,
    required this.fill,
    required this.foreground,
    required this.border,
  });

  @override
  State<_ButtonBase> createState() => _ButtonBaseState();
}

class _ButtonBaseState extends State<_ButtonBase> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final enabled = w.onPressed != null && !w.busy;
    final size = w.size;
    final gap = SizedBox(width: size == ButtonSize.compact ? 6 : 8);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(size.radius),
      side: w.border == null ? BorderSide.none : BorderSide(color: w.border!, width: 1.2),
    );
    final content = FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (w.busy) ...[
            // Same box as the icon, so the label does not jump when work starts.
            // The button's own semantics say "in progress".
            ExcludeSemantics(
              child: SizedBox.square(
                dimension: size.iconSize,
                child: Motion.reduced(context)
                    ? Icon(Icons.hourglass_top_rounded, size: size.iconSize, color: w.foreground)
                    : Padding(
                        padding: EdgeInsets.all(size.iconSize * 0.12),
                        child: CircularProgressIndicator(strokeWidth: size.iconSize >= 28 ? 3.5 : 2.4, color: w.foreground),
                      ),
              ),
            ),
            gap,
          ] else if (w.icon != null) ...[
            Icon(w.icon, size: size.iconSize, color: w.foreground),
            gap,
          ],
          Text(w.label, maxLines: 1, style: size.textStyle.copyWith(color: w.foreground)),
        ],
      ),
    );
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: w.semanticLabel,
      value: w.busy ? 'In progress' : null,
      child: AnimatedOpacity(
        duration: Motion.of(context, Motion.fast),
        opacity: enabled || w.busy ? 1 : 0.45,
        child: AnimatedScale(
          duration: Motion.of(context, Motion.fast),
          scale: _down ? 0.98 : 1,
          child: Material(
            color: w.fill,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled
                  ? () {
                      Haptics.press();
                      w.onPressed!();
                    }
                  : null,
              onHighlightChanged: (v) => setState(() => _down = v),
              splashColor: w.foreground.withValues(alpha: 0.12),
              highlightColor: w.foreground.withValues(alpha: 0.08),
              child: ReadoutScale(
                child: Container(
                  constraints: BoxConstraints(minHeight: size.height, minWidth: w.expand ? double.infinity : size.height),
                  padding: EdgeInsets.symmetric(horizontal: size == ButtonSize.compact ? 14 : 20),
                  alignment: w.expand ? Alignment.center : null,
                  child: w.semanticLabel == null ? content : ExcludeSemantics(child: content),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An action that must be held down to happen: for things that are costly to
/// do by accident with gloves on (STOP). No confirm dialog needed.
///
/// While pressed, a fill sweeps across; [onConfirmed] fires when it completes,
/// with a heavy haptic. A short tap does nothing but make [hint] light up, so
/// the gesture is discoverable. Screen readers and keyboards cannot hold:
/// their activation calls [onAccessibleActivate] (ask for confirmation there),
/// or [onConfirmed] if that is null.
class HoldButton extends StatefulWidget {
  /// The action, in capitals: "STOP".
  final String label;

  /// How to do it, in capitals: "HOLD TO STOP". Shown under the label.
  final String hint;
  final IconData? icon;
  final Color color;
  final Duration duration;
  final double height;

  /// Null disables the button.
  final VoidCallback? onConfirmed;
  final VoidCallback? onAccessibleActivate;

  /// For screen readers: "Stop recording".
  final String? semanticLabel;

  const HoldButton({
    super.key,
    required this.label,
    required this.hint,
    this.icon,
    this.color = AppColors.stop,
    this.duration = Motion.hold,
    this.height = 72,
    required this.onConfirmed,
    this.onAccessibleActivate,
    this.semanticLabel,
  });

  @override
  State<HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<HoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _hold = AnimationController(vsync: this, duration: widget.duration)
    ..addStatusListener(_onStatus)
    ..addListener(_onTick);
  Offset? _downAt;
  bool _fired = false;
  bool _nudge = false;
  bool _focused = false;
  int _beat = 0;
  Timer? _nudgeTimer;

  /// Moving this far from where the press began cancels it (a scroll, a slip).
  static const _slop = 36.0;

  bool get _enabled => widget.onConfirmed != null;

  @override
  void didUpdateWidget(HoldButton old) {
    super.didUpdateWidget(old);
    _hold.duration = widget.duration;
  }

  @override
  void dispose() {
    _nudgeTimer?.cancel();
    _hold.dispose();
    super.dispose();
  }

  void _onTick() {
    // A beat at each third: the hold is felt winding up.
    final beat = (_hold.value * 3).floor();
    if (_hold.status == AnimationStatus.forward && beat > _beat && beat < 3) Haptics.tick();
    _beat = beat;
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_fired) {
      _fired = true;
      Haptics.heavy();
      widget.onConfirmed?.call();
    }
  }

  void _down(PointerDownEvent e) {
    if (!_enabled) return;
    _downAt = e.position;
    _fired = false;
    _beat = 0;
    _nudgeTimer?.cancel();
    setState(() => _nudge = false);
    Haptics.press();
    _hold.forward(from: 0);
  }

  void _move(PointerMoveEvent e) {
    final at = _downAt;
    if (at != null && (e.position - at).distance > _slop) _release(nudge: false);
  }

  void _release({required bool nudge}) {
    if (_downAt == null) return;
    _downAt = null;
    if (_fired) {
      _hold.value = 0;
      return;
    }
    _hold.animateBack(0, duration: Motion.base, curve: Motion.standard);
    if (nudge) {
      // Let go too early: say what to do instead of doing nothing.
      Haptics.reject();
      setState(() => _nudge = true);
      _nudgeTimer?.cancel();
      _nudgeTimer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _nudge = false);
      });
    }
  }

  void _activate() {
    if (!_enabled) return;
    (widget.onAccessibleActivate ?? widget.onConfirmed)?.call();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    final radius = BorderRadius.circular(22);
    return Semantics(
      container: true,
      button: true,
      enabled: _enabled,
      label: widget.semanticLabel ?? widget.label,
      onTap: _enabled ? _activate : null,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: _enabled,
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            _activate();
            return null;
          }),
        },
        child: Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: (_) => _release(nudge: true),
          onPointerCancel: (_) => _release(nudge: false),
          child: AnimatedOpacity(
            duration: Motion.of(context, Motion.fast),
            opacity: _enabled ? 1 : 0.45,
            child: ReadoutScale(
              child: AnimatedBuilder(
                animation: _hold,
                builder: (context, child) {
                  final v = _hold.value;
                  return Container(
                    height: widget.height,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      color: Color.alphaBlend(color.withValues(alpha: 0.18), AppColors.background),
                      border: Border.all(color: _focused ? AppColors.text : color, width: _focused ? 2 : 1.5),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(widthFactor: v, heightFactor: 1, child: ColoredBox(color: color)),
                        ),
                        child!,
                      ],
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.icon != null) ...[
                          Icon(widget.icon, size: 36, color: AppColors.text),
                          const SizedBox(width: 10),
                        ],
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(widget.label,
                                style: AppType.buttonGlove.copyWith(fontSize: 26, height: 1.05, letterSpacing: 3, color: AppColors.text)),
                            const SizedBox(height: 2),
                            AnimatedDefaultTextStyle(
                              duration: Motion.of(context, Motion.fast),
                              style: DefaultTextStyle.of(context).style.merge(AppType.monoLabel).copyWith(
                                    letterSpacing: 1.5,
                                    color: _nudge ? AppColors.text : AppColors.text.withValues(alpha: 0.72),
                                  ),
                              child: Text(widget.hint),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
