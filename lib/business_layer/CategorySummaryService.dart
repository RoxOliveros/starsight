import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;
import 'package:google_generative_ai/google_generative_ai.dart';
import 'game_prompts.dart';

/// Why a report could not be generated.
enum ReportErrorType { noInternet, serviceError }

/// Thrown instead of returning a made-up report, so the screen can tell the
/// parent what actually went wrong.
class ReportGenerationException implements Exception {
  final ReportErrorType type;
  const ReportGenerationException(this.type);

  /// Parent-friendly explanation, safe to show on screen.
  String get message {
    switch (type) {
      case ReportErrorType.noInternet:
        return "We couldn't load the report because there's no internet "
            "connection. Please check your Wi-Fi or mobile data and try again.";
      case ReportErrorType.serviceError:
        return "Something went wrong on our side while preparing the report, "
            "so it isn't available right now. Please try again in a little "
            "while.";
    }
  }

  @override
  String toString() => 'ReportGenerationException($type)';
}

/// How often the child's attention drifted away from the screen for a while,
/// and how often they came back to it afterwards.
class AttentionReturnStats {
  final int drifts;
  final int returns;
  const AttentionReturnStats({required this.drifts, required this.returns});
}

class CategorySummaryService {
  static final String apiKey = dotenv.env['GEMINI_API_KEY'] ?? '';

  static const Duration _requestTimeout = Duration(seconds: 40);

  /// True when [e] looks like a connectivity problem (as opposed to the AI
  /// service or the app itself failing).
  static bool looksLikeNetworkError(Object e) {
    if (e is SocketException ||
        e is TimeoutException ||
        e is http.ClientException) {
      return true;
    }
    final msg = e.toString().toLowerCase();
    return msg.contains('socketexception') ||
        msg.contains('failed host lookup') ||
        msg.contains('network is unreachable') ||
        msg.contains('connection reset') ||
        msg.contains('connection refused') ||
        msg.contains('connection closed') ||
        msg.contains('network-request-failed') ||
        msg.contains('cloud_firestore/unavailable');
  }

  static const int _shortSummaryMaxWords = 35;

  /// Ensures a shortSummary never overflows the outer card's 4-line limit
  /// in a way that reads as cut off mid-sentence. If the model returns
  /// more than [_shortSummaryMaxWords] words, trims to the last full word
  /// within that budget and closes it out with a period, so the card
  /// always shows a complete-looking thought instead of a dangling clause.
  /// Maps a raw label from the camera server (including old saved sessions
  /// that still carry "FOCUSED - HAPPY" style labels) to a simple bucket.
  static String _bucketFor(String raw) {
    final s = raw.toUpperCase();
    if (s.startsWith('FOCUSED')) return 'onScreen';
    if (s.contains('LOOKING AWAY')) return 'lookingAway';
    if (s.contains('HEAD TURNED')) return 'headTurned';
    if (s.contains('AWAY FROM SCREEN')) return 'movedBack';
    if (s.contains('EYES DROOPING')) return 'tiredEyes';
    return 'other';
  }

  /// Turns the list of per-frame attention labels into a short plain-text
  /// summary for the prompt. Percentages go to the model only; the prompt
  /// tells it to describe them in words, never as numbers.
  static String _summarizeAttention(
    List<String> states,
    AttentionReturnStats? returnStats,
  ) {
    final readings = states.map(_bucketFor).where((b) => b != 'other').toList();
    if (readings.isEmpty) {
      return 'No camera readings were available for this session. Do NOT make '
          'any claims about where the child was looking or whether their eyes '
          'looked alert; base "attention" and "engagement" only on mistakes, '
          'games completed and replays.';
    }

    final counts = <String, int>{};
    for (final b in readings) {
      counts[b] = (counts[b] ?? 0) + 1;
    }
    int pct(String key) =>
        (((counts[key] ?? 0) * 100) / readings.length).round();

    final returnLines = returnStats == null
        ? ''
        : '\n- Times their attention drifted away from the screen for a while: '
              '${returnStats.drifts}'
              '\n- Times they came back to the screen afterwards: '
              '${returnStats.returns}';

    return '''Camera attention readings (${readings.length} readings, estimates only):
- Face and eyes toward the screen: ${pct('onScreen')}%
- Eyes looked away from the screen: ${pct('lookingAway')}%
- Head turned away: ${pct('headTurned')}%
- Moved back / away from the screen: ${pct('movedBack')}%
- Eyes looked tired or closed: ${pct('tiredEyes')}%$returnLines''';
  }

  /// Share (0.0-1.0) of the camera readings in each bucket, used only for
  /// bar lengths on the report screens (never shown as numbers). Keys:
  /// onScreen, lookingAway, headTurned, movedBack, tiredEyes. Empty map when
  /// there are no readings.
  static Map<String, double> attentionShares(List<String> states) {
    final readings = states.map(_bucketFor).where((b) => b != 'other').toList();
    if (readings.isEmpty) return {};
    final counts = <String, int>{};
    for (final b in readings) {
      counts[b] = (counts[b] ?? 0) + 1;
    }
    return {
      for (final k in [
        'onScreen',
        'lookingAway',
        'headTurned',
        'movedBack',
        'tiredEyes',
      ])
        k: (counts[k] ?? 0) / readings.length,
    };
  }

  /// A drift is a stretch of at least this many looking-away readings in a
  /// row (about 6 seconds at one reading every 3 seconds). A single away
  /// reading is just a quick glance and is not counted.
  static const int _minAwayReadings = 2;

  /// Counts drifts and returns. Readings are only in time order WITHIN one
  /// game, so pass one list per game (never one merged list for all games).
  /// Tired-eyes readings neither start nor end a drift.
  static AttentionReturnStats attentionReturnStats(
    Iterable<List<String>> perGameReadings,
  ) {
    var drifts = 0;
    var returns = 0;
    for (final game in perGameReadings) {
      var awayRun = 0;
      for (final raw in game) {
        final bucket = _bucketFor(raw);
        if (bucket == 'onScreen') {
          if (awayRun >= _minAwayReadings) {
            drifts++;
            returns++;
          }
          awayRun = 0;
        } else if (bucket == 'lookingAway' ||
            bucket == 'headTurned' ||
            bucket == 'movedBack') {
          awayRun++;
        }
      }
      // Still looking away when the game ended: a drift without a return.
      if (awayRun >= _minAwayReadings) drifts++;
    }
    return AttentionReturnStats(drifts: drifts, returns: returns);
  }

  static String _clampShortSummary(String text) {
    final trimmed = text.trim();
    final words = trimmed.split(RegExp(r'\s+'));
    if (words.length <= _shortSummaryMaxWords) return trimmed;

    String clipped = words.take(_shortSummaryMaxWords).join(' ');
    // Drop a trailing comma/semicolon/dash left dangling by the cut.
    clipped = clipped.replaceAll(RegExp(r'[,;:\-–—]+$'), '');
    if (!clipped.endsWith('.') &&
        !clipped.endsWith('!') &&
        !clipped.endsWith('?')) {
      clipped = '$clipped.';
    }
    return clipped;
  }

  static Future<Map<String, dynamic>> generateCategoryReport({
    required String categoryName,
    required String childName,
    required List<String> completedGameIds,
    required int totalCategoryGames,
    required List<String> attentionStates,
    required int totalMistakes,
    int? totalAttempts, // play sessions including replays
    AttentionReturnStats?
    returnStats, // drifts away from the screen and returns
  }) async {
    List<String> testedCriteria = [];
    for (String gameId in completedGameIds) {
      final config = GamePrompts.getConfig(gameId);
      testedCriteria.add("- ${config.activityName}: ${config.skillFocus}");
    }

    if (apiKey.isEmpty) {
      print('GEMINI_API_KEY is missing');
      throw const ReportGenerationException(ReportErrorType.serviceError);
    }

    // Force the API to return strict JSON
    final model = GenerativeModel(
      model: 'gemini-3.5-flash-lite',
      apiKey: apiKey,
      generationConfig: GenerationConfig(responseMimeType: 'application/json'),
    );
    final shares = attentionShares(attentionStates);
    final hasCamera = shares.isNotEmpty;
    final onScreenShare = shares['onScreen'] ?? 0.0;
    final onScreenPhrase = !hasCamera
        ? 'no camera readings were recorded'
        : onScreenShare < 0.25
        ? 'a small portion of the time (well under half)'
        : onScreenShare < 0.5
        ? 'less than half of the time'
        : onScreenShare < 0.7
        ? 'a little over half of the time'
        : 'most of the time';
    String prompt =
        '''
You are an expert early childhood educator writing a progress report for a parent regarding their child, $childName, who is playing "$categoryName".

Raw Session Data:
- Games Completed: ${completedGameIds.length} out of $totalCategoryGames
- Activities Played: ${completedGameIds.join(', ')}
- ${_summarizeAttention(attentionStates, returnStats)}
- Total Mistakes Made: $totalMistakes
- Play sessions in total, including replays: ${totalAttempts ?? completedGameIds.length}

IMPORTANT — this report is written by students, not licensed professionals.
It must stay strictly observational:
- Camera on-screen share summary: $onScreenPhrase. Your written text MUST
  agree with this share and with the visual Engagement & Attention charts.
- If the child was on screen less than half the time (or had many look-away
  episodes), NEVER say they spent "most of the time" looking toward the
  screen, NEVER say they had "steady focus" or a "consistent pattern of
  focus", and state plainly that they spent more time away from/looking away
  from the screen than oriented toward it.
- Do NOT give the parent any suggestions, recommendations, tips, or things
  to try. Only describe what was observed and what that pattern generally
  indicates.
- Do NOT assign labels, levels, bands, grades, or scores of any kind.
  Describe what was observed in plain words only.
- The camera readings are automatic estimates, so use soft wording such as
  "appeared to" or "seemed to". Do NOT quote any numbers or percentages;
  describe amounts in words like "most of the time" or "occasionally".
- Do NOT describe or guess the child's emotions or mood. Only these two
  things are measured:
  * Engagement: how much the child joined in and stayed with the activities
    (activities played and replayed, staying in front of the screen, and
    whether their eyes looked alert or tired).
  * Attention, which includes concentration: where their eyes and face
    seemed to be (toward the screen, looking away, head turned), whether they
    came back to the screen after looking away for a while, and their
    concentration, meaning how steadily they worked, based on mistakes and
    completion. Use the word "concentration" naturally for the steadiness
    part. If the readings show they drifted away and then came back, say they
    returned to the activity; if they never drifted for long, say they stayed
    with the activity. Describe this in words only.
- Do NOT mention tapping, tap counts, or how fast or how often the child
  tapped. Tapping is not a behavior we report on.

These two fields serve very different places in the UI and must never overlap in content:
- "shortSummary" appears ALONE on a small outer summary card, with no other
  text next to it. The card has room for about 4 lines of text, so
  "shortSummary" should be 1-2 complete sentences, roughly 20-30 words, and
  MUST NOT exceed 35 words (hard limit, never exceed this). It must be a
  punchy, self-contained, parent-friendly highlight — not a trimmed-down or
  compressed version of the detailed paragraph, and not a generic
  restatement of the topic name. It should surface the single most notable,
  specific takeaway (e.g. a concrete behavior or standout moment), written
  so every sentence in it is fully finished within the word limit — never
  write a longer passage and assume it will be cut off, since it will
  display exactly as written and get truncated with "..." if too long.
- "detailedDescription" appears ONLY inside a separate "Learn More" dialog
  that the parent opens deliberately. This is the sole place for the fuller
  3-5 sentence explanation — supporting observations, nuance, and what the
  pattern generally indicates. Do not front-load its content into
  shortSummary; assume the parent has not yet seen detailedDescription when
  they read shortSummary.

Provide a JSON response strictly matching this structure (no other keys):
{
  "overallAnalysis": "Write 3-4 sentences summarizing their overall performance, in plain language a parent can easily follow.",
  "engagement": {
    "shortSummary": "1-2 complete sentences (~20-30 words) for the outer card — the single most notable takeaway about how much they joined in and stayed with the activities, not a summary of detailedDescription.",
    "detailedDescription": "3-5 sentences, shown only in the 'Learn More' dialog, describing their engagement in detail, based on how many activities they played or replayed and on the camera readings about staying in front of the screen and eyes looking alert or tired — what was observed, and what it generally suggests."
  },
  "attention": {
    "shortSummary": "1-2 complete sentences (~20-30 words) for the outer card — the single most notable takeaway about where their eyes and face seemed to be during play and how well they concentrated, not a summary of detailedDescription.",
    "detailedDescription": "3-5 sentences, shown only in the 'Learn More' dialog, describing their attention and concentration in detail, based on the camera readings (where their eyes and face seemed to be, and whether they came back to the screen after looking away) and on their concentration, meaning how steadily they worked, using games completed, mistakes and consistency — what was observed, and what it generally suggests."
  }
}
''';

    String disclaimer = "";
    if (completedGameIds.length < totalCategoryGames) {
      disclaimer =
          "\n\n*Please note: This analysis is based on partial progress and will evolve as $childName completes the rest of the $categoryName.*";
    }

    try {
      final content = [Content.text(prompt)];
      final response = await model
          .generateContent(content)
          .timeout(_requestTimeout);

      if (response.text != null) {
        final decoded = jsonDecode(response.text!);
        if (decoded is! Map<String, dynamic> ||
            decoded['overallAnalysis'] is! String ||
            decoded['engagement'] is! Map ||
            decoded['attention'] is! Map) {
          throw const ReportGenerationException(ReportErrorType.serviceError);
        }
        final Map<String, dynamic> reportData = decoded;
        // Concentration is covered inside Attention. Drop a separate focus key if the model adds one.
        reportData.remove('focus');
        reportData['overallAnalysis'] =
            reportData['overallAnalysis'] + disclaimer;

        // Safety net: the model is instructed to keep shortSummary to
        // <=35 words, but if it ever overshoots, the card would cut it off
        // mid-sentence and look broken. Trim at a clean word boundary
        // instead of letting the UI hard-truncate.
        for (final key in ['engagement', 'attention']) {
          final construct = reportData[key];
          if (construct is Map && construct['shortSummary'] is String) {
            construct['shortSummary'] = _clampShortSummary(
              construct['shortSummary'] as String,
            );
          }
        }

        return reportData;
      }
      throw const ReportGenerationException(ReportErrorType.serviceError);
    } on ReportGenerationException {
      rethrow;
    } catch (e) {
      print("Gemini API Error: $e");
      // Never invent a report. Tell the parent what actually went wrong.
      throw ReportGenerationException(
        looksLikeNetworkError(e)
            ? ReportErrorType.noInternet
            : ReportErrorType.serviceError,
      );
    }
  }
}
