import 'package:flutter/material.dart';
import '../services/sms_latency_tracker.dart';

/// Post-frame acknowledgement of a data-bearing, visible route. This measures
/// a Flutter frame boundary, not physical pixels appearing on the display.
class SmsLatencyFrameProbe extends StatelessWidget {
  final Iterable<String> sources;
  final String screen;
  final Widget child;
  final SmsLatencyTracker? tracker;
  const SmsLatencyFrameProbe({
    super.key,
    required this.sources,
    required this.screen,
    required this.child,
    this.tracker,
  });
  @override
  Widget build(BuildContext context) {
    final tracker = this.tracker ?? SmsLatencyTracker.instance;
    final snapshot = sources.toList(growable: false);
    final tickers = TickerMode.valuesOf(context).enabled;
    if (tickers && tracker.hasSaved(snapshot)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted ||
            !TickerMode.valuesOf(context).enabled ||
            ModalRoute.of(context)?.isCurrent == false ||
            (WidgetsBinding.instance.lifecycleState != null &&
                WidgetsBinding.instance.lifecycleState !=
                    AppLifecycleState.resumed)) {
          return;
        }
        tracker.screenUpdated(snapshot, screen);
      });
    }
    return child;
  }
}
