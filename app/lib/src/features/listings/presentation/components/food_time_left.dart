import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';

class FoodTimeLeft extends StatefulWidget {
  const FoodTimeLeft(this.deadline, {this.style, super.key});

  final DateTime deadline;
  final TextStyle? style;

  @override
  State<FoodTimeLeft> createState() => _FoodTimeLeftState();
}

class _FoodTimeLeftState extends State<FoodTimeLeft> {
  static const _minute = Duration.microsecondsPerMinute;
  Timer? _timer;
  int _minutes = 0;

  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(FoodTimeLeft oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.deadline != oldWidget.deadline) _update();
  }

  void _update() {
    _timer?.cancel();
    final left = widget.deadline.difference(clock.now()).inMicroseconds;
    _minutes = left <= 0 ? 0 : (left + _minute - 1) ~/ _minute;
    if (_minutes > 0) {
      _timer = Timer(
        Duration(microseconds: left - (_minutes - 1) * _minute),
        () => setState(_update),
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final label = switch (_minutes) {
      0 => l.foodTimeEnded,
      < 60 => l.foodTimeLeftMinutes(_minutes),
      _ => l.foodTimeLeftHours(_minutes ~/ 60, _minutes % 60),
    };
    return Text(label, style: widget.style);
  }
}
