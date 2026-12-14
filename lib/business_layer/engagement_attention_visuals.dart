import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Represents a single sample along the session timeline.
class AttentionSample {
  final DateTime? timestamp;
  final String state;

  /// Which play session (game) this reading came from. Readings are only in
  /// time order inside one game, so look-away / return tracking restarts
  /// whenever this changes. Give every game its own number.
  final int segment;

  const AttentionSample({
    this.timestamp,
    required this.state,
    this.segment = 0,
  });

  String get normalizedState => state.trim().toUpperCase();

  bool get isFocused => normalizedState.startsWith('FOCUSED');

  bool get isTiredEyes => normalizedState.contains('EYES DROOPING');

  bool get isAwayReading =>
      normalizedState.contains('LOOKING AWAY') ||
      normalizedState.contains('HEAD TURNED') ||
      normalizedState.contains('AWAY FROM SCREEN');
}

class SessionVisualMetrics {
  final bool hasCameraData;
  final double onScreenRatio;
  final Duration totalDuration;
  final Duration onScreenDuration;
  final Duration lookedAwayDuration;
  final List<bool> timelineTicks;
  final int timesLookedAway;
  final int returnedToTaskCount;

  const SessionVisualMetrics({
    required this.hasCameraData,
    required this.onScreenRatio,
    required this.totalDuration,
    required this.onScreenDuration,
    required this.lookedAwayDuration,
    required this.timelineTicks,
    required this.timesLookedAway,
    required this.returnedToTaskCount,
  });

  factory SessionVisualMetrics.fromSamples(
    List<AttentionSample> samples, {
    Duration? fallbackDuration,
  }) {
    if (samples.isEmpty) {
      return const SessionVisualMetrics(
        hasCameraData: false,
        onScreenRatio: 0,
        totalDuration: Duration.zero,
        onScreenDuration: Duration.zero,
        lookedAwayDuration: Duration.zero,
        timelineTicks: [],
        timesLookedAway: 0,
        returnedToTaskCount: 0,
      );
    }

    const int minAwayReadings = 2;
    int focusedCount = 0;
    int validCount = 0;
    int lookAwayEpisodes = 0;
    int returnsToTask = 0;
    int awayRun = 0;
    int? lastSegment;

    for (final sample in samples) {
      if (lastSegment != null && sample.segment != lastSegment) {
        if (awayRun >= minAwayReadings) {
          lookAwayEpisodes++;
        }
        awayRun = 0;
      }
      lastSegment = sample.segment;

      if (sample.isFocused) {
        validCount++;
        focusedCount++;
        if (awayRun >= minAwayReadings) {
          lookAwayEpisodes++;
          returnsToTask++;
        }
        awayRun = 0;
      } else if (sample.isAwayReading) {
        validCount++;
        awayRun++;
      } else if (sample.isTiredEyes) {
        validCount++;
      }
    }
    if (awayRun >= minAwayReadings) {
      lookAwayEpisodes++;
    }

    final totalCount = validCount > 0 ? validCount : samples.length;
    final ratio = (focusedCount / totalCount).clamp(0.0, 1.0).toDouble();

    Duration computedTotal = fallbackDuration ?? Duration(seconds: totalCount);
    final dated = samples.where((s) => s.timestamp != null).toList();
    if (dated.length >= 2) {
      dated.sort((a, b) => a.timestamp!.compareTo(b.timestamp!));
      final span = dated.last.timestamp!.difference(dated.first.timestamp!);
      if (span.inSeconds > 0) {
        computedTotal = span;
      }
    }

    final onScreenDur = Duration(
      seconds: (computedTotal.inSeconds * ratio).round(),
    );
    final awayDur = Duration(
      seconds: math.max(0, computedTotal.inSeconds - onScreenDur.inSeconds),
    );

    const targetTicks = 36;
    final ticks = <bool>[];
    if (totalCount <= targetTicks) {
      for (final s in samples) {
        ticks.add(s.isFocused);
      }
    } else {
      for (int i = 0; i < targetTicks; i++) {
        final startIdx = (i * totalCount) ~/ targetTicks;
        final endIdx = ((i + 1) * totalCount) ~/ targetTicks;
        final slice = samples.sublist(startIdx, math.max(startIdx + 1, endIdx));
        final sliceFocused = slice.where((s) => s.isFocused).length;
        ticks.add(sliceFocused >= (slice.length / 2));
      }
    }

    return SessionVisualMetrics(
      hasCameraData: true,
      onScreenRatio: ratio,
      totalDuration: computedTotal,
      onScreenDuration: onScreenDur,
      lookedAwayDuration: awayDur,
      timelineTicks: ticks,
      timesLookedAway: lookAwayEpisodes,
      returnedToTaskCount: returnsToTask,
    );
  }
}

String formatMinutesSeconds(Duration d) {
  final totalSeconds = math.max(0, d.inSeconds);
  final mins = totalSeconds ~/ 60;
  final secs = totalSeconds % 60;
  if (mins == 0) return '$secs sec';
  if (secs == 0) return '$mins min';
  return '$mins min $secs sec';
}

String formatClockDuration(Duration d) {
  final totalSeconds = math.max(0, d.inSeconds);
  final mins = totalSeconds ~/ 60;
  final secs = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$mins:$secs';
}

class EngagementDonutChart extends StatelessWidget {
  final double ratio;
  final Color activeColor;
  final Color trackColor;
  final Color percentColor;
  final Color labelColor;

  const EngagementDonutChart({
    super.key,
    required this.ratio,
    required this.activeColor,
    required this.trackColor,
    required this.percentColor,
    required this.labelColor,
  });

  @override
  Widget build(BuildContext context) {
    final pct = (ratio * 100).round();
    return SizedBox(
      width: 112,
      height: 112,
      child: CustomPaint(
        painter: _DonutPainter(
          ratio: ratio,
          activeColor: activeColor,
          trackColor: trackColor,
          strokeWidth: 13,
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$pct%',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: percentColor,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'on screen',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: labelColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  final double ratio;
  final Color activeColor;
  final Color trackColor;
  final double strokeWidth;

  _DonutPainter({
    required this.ratio,
    required this.activeColor,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final bgPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, 0, math.pi * 2, false, bgPaint);

    final sweepAngle = (math.pi * 2) * ratio.clamp(0.0, 1.0);
    if (sweepAngle > 0) {
      final fgPaint = Paint()
        ..color = activeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(rect, -math.pi / 2, sweepAngle, false, fgPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) {
    return oldDelegate.ratio != ratio ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class AttentionTickTimeline extends StatelessWidget {
  final List<bool> ticks;
  final Color focusedColor;
  final Color awayColor;

  const AttentionTickTimeline({
    super.key,
    required this.ticks,
    required this.focusedColor,
    required this.awayColor,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      width: double.infinity,
      child: CustomPaint(
        painter: _TickTimelinePainter(
          ticks: ticks,
          focusedColor: focusedColor,
          awayColor: awayColor,
        ),
      ),
    );
  }
}

class _TickTimelinePainter extends CustomPainter {
  final List<bool> ticks;
  final Color focusedColor;
  final Color awayColor;

  _TickTimelinePainter({
    required this.ticks,
    required this.focusedColor,
    required this.awayColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (ticks.isEmpty) return;

    const gap = 3.0;
    final count = ticks.length;
    final totalGap = gap * (count - 1);
    final barWidth = math.max(2.0, (size.width - totalGap) / count);

    for (int i = 0; i < count; i++) {
      final left = i * (barWidth + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, 0, barWidth, size.height),
        const Radius.circular(3),
      );
      final paint = Paint()
        ..color = ticks[i] ? focusedColor : awayColor
        ..style = PaintingStyle.fill;

      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _TickTimelinePainter oldDelegate) {
    return oldDelegate.ticks != ticks ||
        oldDelegate.focusedColor != focusedColor ||
        oldDelegate.awayColor != awayColor;
  }
}

class EngagementAndAttentionVisualSection extends StatelessWidget {
  final SessionVisualMetrics metrics;
  final Widget Function()? emptyEngagementBuilder;

  const EngagementAndAttentionVisualSection({
    super.key,
    required this.metrics,
    this.emptyEngagementBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildEngagementCard(context),
        const SizedBox(height: 16),
        _buildAttentionCard(context),
      ],
    );
  }

  Widget _buildEngagementCard(BuildContext context) {
    const orange = Color(0xFFF28C1B);
    const softCream = Color(0xFFFFFDF5);
    const borderCyan = Color(0xFFAEE3EC);
    const trackTint = Color(0xFFF6E7D4);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: softCream,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderCyan, width: 1.5),
      ),
      child: !metrics.hasCameraData
          ? (emptyEngagementBuilder?.call() ?? _defaultNoCameraEngagement())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.bolt_rounded, color: orange, size: 22),
                    SizedBox(width: 8),
                    Text(
                      'ENGAGEMENT',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: orange,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    EngagementDonutChart(
                      ratio: metrics.onScreenRatio,
                      activeColor: orange,
                      trackColor: trackTint,
                      percentColor: orange,
                      labelColor: const Color(0xFF7A7A7A),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _LegendRow(
                            color: orange,
                            title: 'On screen',
                            subtitle: formatMinutesSeconds(
                              metrics.onScreenDuration,
                            ),
                          ),
                          const SizedBox(height: 12),
                          _LegendRow(
                            color: trackTint,
                            title: 'Looked away',
                            subtitle: formatMinutesSeconds(
                              metrics.lookedAwayDuration,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _buildAttentionCard(BuildContext context) {
    const teal = Color(0xFF2AA89B);
    const softCream = Color(0xFFFFFDF5);
    const borderCyan = Color(0xFFAEE3EC);
    const statTint = Color(0xFFE7F5F3);
    const greyTick = Color(0xFFE2E5E9);

    final midDuration = Duration(
      seconds: (metrics.totalDuration.inSeconds / 2).round(),
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: softCream,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderCyan, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.visibility_outlined, color: teal, size: 22),
              SizedBox(width: 8),
              Text(
                'ATTENTION',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: teal,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (!metrics.hasCameraData) ...[
            const SizedBox(height: 6),
            const Text(
              'No camera readings were recorded during this session, so focus timeline and look-away counts are unavailable.',
              style: TextStyle(
                fontSize: 12,
                fontStyle: FontStyle.italic,
                color: Color(0xFF6E7781),
              ),
            ),
          ] else ...[
            Text(
              'Focus across the ${formatMinutesSeconds(metrics.totalDuration)} session',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF4A5568),
              ),
            ),
            const SizedBox(height: 14),
            AttentionTickTimeline(
              ticks: metrics.timelineTicks,
              focusedColor: teal,
              awayColor: greyTick,
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  '0:00',
                  style: TextStyle(fontSize: 11, color: Color(0xFF7A828C)),
                ),
                Text(
                  formatClockDuration(midDuration),
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF7A828C),
                  ),
                ),
                Text(
                  formatClockDuration(metrics.totalDuration),
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF7A828C),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Row(
              children: [
                _MiniDotLegend(color: teal, label: 'Focused'),
                SizedBox(width: 16),
                _MiniDotLegend(color: greyTick, label: 'Looked away'),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: statTint,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${metrics.timesLookedAway}',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: teal,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'times looked away',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF4A6B67),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: statTint,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${metrics.returnedToTaskCount} of ${metrics.timesLookedAway}',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: teal,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'returned to the task',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF4A6B67),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          const Text(
            'Visual figures summarize recorded camera attention states and are estimates.',
            style: TextStyle(
              fontSize: 11,
              fontStyle: FontStyle.italic,
              color: Color(0xFF8A929A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _defaultNoCameraEngagement() {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.bolt_rounded, color: Color(0xFFF28C1B), size: 22),
            SizedBox(width: 8),
            Text(
              'ENGAGEMENT',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: Color(0xFFF28C1B),
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
        SizedBox(height: 8),
        Text(
          'No camera readings were recorded during this session.',
          style: TextStyle(
            fontSize: 12,
            fontStyle: FontStyle.italic,
            color: Color(0xFF6E7781),
          ),
        ),
      ],
    );
  }
}

class _LegendRow extends StatelessWidget {
  final Color color;
  final String title;
  final String subtitle;

  const _LegendRow({
    required this.color,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 11,
          height: 11,
          margin: const EdgeInsets.only(top: 3),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF333B42),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 12, color: Color(0xFF6E7781)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MiniDotLegend extends StatelessWidget {
  final Color color;
  final String label;

  const _MiniDotLegend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Color(0xFF5A6470),
          ),
        ),
      ],
    );
  }
}
