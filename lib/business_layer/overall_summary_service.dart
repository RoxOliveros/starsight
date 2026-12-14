import 'dart:async';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_generative_ai/google_generative_ai.dart';
import 'CategorySummaryService.dart';
import 'child_name_lookup.dart';
import 'forest_progress_service.dart';
import 'town_progress_service.dart';
import 'arctic_progress_service.dart';
import 'lagoon_progress_service.dart';
import 'puzzle_progress_service.dart';

/// The finished summary shown on the child screen.
class OverallSummary {
  final String text;

  /// How many subjects (that have been played) were used for this summary.
  final int categoriesIncluded;
  final int categoriesTotal;

  const OverallSummary({
    required this.text,
    required this.categoriesIncluded,
    required this.categoriesTotal,
  });
}

/// One plain bar: a label and a 0.0-1.0 length. Never shown as a number.
class ReportBarItem {
  final String label;
  final double fraction;
  const ReportBarItem(this.label, this.fraction);
}

/// Plain bars for the child's overall view (all played areas combined).
class OverallBars {
  final List<ReportBarItem> engagement;
  final List<ReportBarItem> attention;
  const OverallBars({required this.engagement, required this.attention});
}

class _BarInputs {
  final List<String> states;
  final int distinctGames;
  final int totalGames;
  final int attempts;
  final int sessionsWithoutMistakes;
  const _BarInputs({
    required this.states,
    required this.distinctGames,
    required this.totalGames,
    required this.attempts,
    required this.sessionsWithoutMistakes,
  });
}

class _CategoryReport {
  final String id;
  final String name;
  final String overall;
  final int playthrough;
  final int count;

  /// Whether this area's saved sessions contain any usable camera readings.
  final bool hasCameraData;

  const _CategoryReport({
    required this.id,
    required this.name,
    required this.overall,
    required this.playthrough,
    required this.count,
    required this.hasCameraData,
  });
}

/// Camera readings pooled over every saved play of every area: the same
/// scope the Engagement graph on the child screen uses.
class _CameraOverview {
  final Map<String, double> shares;
  final AttentionReturnStats returnStats;
  const _CameraOverview({required this.shares, required this.returnStats});
}

class _Candidate {
  final DocumentSnapshot<Map<String, dynamic>> doc;
  final int playthrough;
  const _Candidate(this.doc, this.playthrough);
}

/// Builds one "all subjects" summary.
///
/// For every subject that has been played it makes sure the category report
/// exists and is up to date (using the SAME cache fields as
/// CategoryReportScreen, so the parent never has to open each subject), then
/// summarizes only those reports' overall analysis. The summary itself never
/// sees raw game data.
///
/// NOTE: the per-category part mirrors CategoryReportScreen._loadSpecificCycle.
/// If you change cachedReportVersion or how that screen builds a report,
/// change it here too (or refactor the screen to call this).
class OverallSummaryService {
  static const int _version = 7;
  static const int _maxStoredCycles = 2;
  static const int _categoryReportCacheVersion = 7; // same as the screen

  /// Same ids used in category_progress/{id}. Order = order used in the prompt.
  static const Map<String, String> categoryNames = {
    'alphabet_forest': 'Alphabet Forest',
    'lumi_town': 'Lumi Town',
    'arctic_numberland': 'Arctic Numberland',
    'discovery_lagoon': 'Discovery Lagoon',
    'puzzle_glade': 'Puzzle Glade',
  };

  static const Duration _requestTimeout = Duration(seconds: 40);

  static int _totalGamesFor(String categoryId, int fallback) {
    switch (categoryId) {
      case 'alphabet_forest':
        return ForestProgressService.totalLevels;
      case 'lumi_town':
        return TownProgressService.totalLevels;
      case 'arctic_numberland':
        return ArcticProgressService.totalLevels;
      case 'discovery_lagoon':
        return LagoonProgressService.totalLevels;
      case 'puzzle_glade':
        return PuzzleProgressService.totalLevels;
      default:
        return fallback;
    }
  }

  /// Returns null when the child hasn't played anything yet.
  /// Throws [ReportGenerationException] if nothing could be built.
  ///
  /// The child's nickname is read fresh from Firestore on every call, so a
  /// rename is always picked up. [fallbackName] is only used when that read
  /// isn't possible (e.g. offline).
  static Future<OverallSummary?> load({
    required String childId,
    String? fallbackName,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;

    final childRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('children')
        .doc(childId);

    // null = couldn't check (offline): trust saved reports, like the screen.
    final checkedChildName = await tryGetChildDisplayName(childId);
    final reportChildName = checkedChildName ?? fallbackName ?? childId;

    final errors = <Object>[];
    final results = await Future.wait(
      categoryNames.entries.map((entry) async {
        try {
          return await _reportFor(
            categoryRef: childRef
                .collection('category_progress')
                .doc(entry.key),
            id: entry.key,
            name: entry.value,
            reportChildName: reportChildName,
            checkedChildName: checkedChildName,
          );
        } catch (e) {
          print('OverallSummaryService: ${entry.key} failed: $e');
          errors.add(e);
          return null;
        }
      }),
    );
    final reports = results.whereType<_CategoryReport>().toList();

    if (reports.isEmpty) {
      if (errors.isNotEmpty) {
        final first = errors.first;
        if (first is ReportGenerationException) throw first;
        throw ReportGenerationException(
          CategorySummaryService.looksLikeNetworkError(first)
              ? ReportErrorType.noInternet
              : ReportErrorType.serviceError,
        );
      }
      return null; // nothing played yet
    }

    final signature = _signature(reports, reportChildName);
    final childDoc = await childRef.get();
    final data = childDoc.data();

    // Nothing changed since the last summary -> reuse it, no AI call.
    if (data?['overallSummarySignature'] == signature &&
        data?['overallSummaryText'] is String) {
      return OverallSummary(
        text: data!['overallSummaryText'] as String,
        categoriesIncluded: reports.length,
        categoriesTotal: categoryNames.length,
      );
    }

    final camera = await _cameraOverview(childRef);
    final text = await _generate(
      childName: reportChildName,
      reports: reports,
      camera: camera,
    );

    try {
      await childRef.set({
        'overallSummaryText': text,
        'overallSummarySignature': signature,
      }, SetOptions(merge: true));
    } catch (e) {
      print('OverallSummaryService: could not cache summary: $e');
    }

    return OverallSummary(
      text: text,
      categoriesIncluded: reports.length,
      categoriesTotal: categoryNames.length,
    );
  }

  /// Plain bars for every played area combined. Reads saved game data only,
  /// no AI call, so it is cheap and can run beside [load].
  /// Returns null when nothing has been played (or it can't be read).
  static Future<OverallBars?> loadBars({required String childId}) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;

    final childRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('children')
        .doc(childId);

    final results = await Future.wait(
      categoryNames.keys.map((id) async {
        try {
          return await _barInputsFor(
            childRef.collection('category_progress').doc(id),
            id,
          );
        } catch (e) {
          print('OverallSummaryService bars: $id failed: $e');
          return null;
        }
      }),
    );
    final played = results.whereType<_BarInputs>().toList();
    if (played.isEmpty) return null;

    final allStates = <String>[];
    var sumDistinct = 0, sumTotal = 0, sumAttempts = 0, sumNoMistakes = 0;
    for (final r in played) {
      allStates.addAll(r.states);
      sumDistinct += r.distinctGames;
      sumTotal += r.totalGames;
      sumAttempts += r.attempts;
      sumNoMistakes += r.sessionsWithoutMistakes;
    }

    final shares = CategorySummaryService.attentionShares(allStates);
    final hasCameraData = shares.isNotEmpty;

    return OverallBars(
      engagement: [
        if (hasCameraData) ...[
          ReportBarItem('Looked toward the screen', shares['onScreen'] ?? 0),
          ReportBarItem(
            'Stayed in front of the screen',
            1 - (shares['movedBack'] ?? 0),
          ),
          ReportBarItem('Eyes looked alert', 1 - (shares['tiredEyes'] ?? 0)),
        ],
      ],
      attention: [
        if (sumAttempts > 0) ...[
          ReportBarItem('Played with no mistakes', sumNoMistakes / sumAttempts),
          ReportBarItem(
            'Played with some mistakes',
            (sumAttempts - sumNoMistakes) / sumAttempts,
          ),
        ],
      ],
    );
  }

  /// Newest playthrough of this area that has games (same rule as
  /// [_reportFor]), reduced to what the bars need.
  static Future<_BarInputs?> _barInputsFor(
    DocumentReference<Map<String, dynamic>> categoryRef,
    String id,
  ) async {
    final slotDocs = await Future.wait(
      List.generate(_maxStoredCycles, (i) => i + 1).map(
        (slot) => categoryRef.collection('cycles').doc('cycle_$slot').get(),
      ),
    );
    final candidates = <_Candidate>[];
    for (var i = 0; i < slotDocs.length; i++) {
      final doc = slotDocs[i];
      if (!doc.exists) continue;
      final playthrough =
          (doc.data()?['playthroughNumber'] as num?)?.toInt() ?? (i + 1);
      candidates.add(_Candidate(doc, playthrough));
    }
    candidates.sort((a, b) => b.playthrough.compareTo(a.playthrough));

    for (final c in candidates) {
      final games = await c.doc.reference.collection('games_played').get();
      if (games.docs.isEmpty) continue;

      final states = <String>[];
      final distinct = <String>{};
      var noMistakes = 0;
      for (final doc in games.docs) {
        final gData = doc.data();
        final gameId = gData['gameId'] as String? ?? doc.id;
        if (id == 'alphabet_forest' && gameId.startsWith('letter_')) {
          final lvl = ForestProgressService.levelNumberForLetter(
            gameId.split('_').last,
          );
          distinct.add(lvl != null ? 'Level $lvl' : gameId);
        } else {
          distinct.add(gameId);
        }
        if (((gData['mistakes'] as num?)?.toInt() ?? 0) == 0) noMistakes++;
        final rawEmotions = gData['emotions'] as List<dynamic>? ?? const [];
        for (final e in rawEmotions) {
          states.add(e is Map ? '${e['state'] ?? e['label'] ?? ''}' : '$e');
        }
      }
      return _BarInputs(
        states: states,
        distinctGames: distinct.length,
        totalGames: _totalGamesFor(id, distinct.length),
        attempts: games.docs.length,
        sessionsWithoutMistakes: noMistakes,
      );
    }
    return null;
  }

  /// Reads every saved play (all stored playthroughs) of every area, like the
  /// Engagement graph does, so the written summary and the graph agree.
  /// Returns null when there are no camera readings at all.
  static Future<_CameraOverview?> _cameraOverview(
    DocumentReference<Map<String, dynamic>> childRef,
  ) async {
    final allStates = <String>[];
    final perGame = <List<String>>[];

    await Future.wait(
      categoryNames.keys.map((id) async {
        try {
          final snaps = await Future.wait(
            List.generate(_maxStoredCycles, (i) => i + 1).map(
              (slot) => childRef
                  .collection('category_progress')
                  .doc(id)
                  .collection('cycles')
                  .doc('cycle_$slot')
                  .collection('games_played')
                  .get(),
            ),
          );
          for (final snap in snaps) {
            for (final doc in snap.docs) {
              final raw = doc.data()['emotions'] as List<dynamic>? ?? [];
              final states = raw
                  .map(
                    (e) =>
                        e is Map ? '${e['state'] ?? e['label'] ?? ''}' : '$e',
                  )
                  .toList();
              allStates.addAll(states);
              perGame.add(states);
            }
          }
        } catch (e) {
          print('OverallSummaryService camera: $id failed: $e');
        }
      }),
    );

    final shares = CategorySummaryService.attentionShares(allStates);
    if (shares.isEmpty) return null;
    return _CameraOverview(
      shares: shares,
      returnStats: CategorySummaryService.attentionReturnStats(perGame),
    );
  }

  static String _amountInWords(double share) {
    if (share < 0.1) return 'almost never';
    if (share < 0.3) return 'only a small part of the time';
    if (share < 0.45) return 'less than half of the time';
    if (share < 0.6) return 'about half of the time';
    if (share < 0.85) return 'most of the time';
    return 'nearly all of the time';
  }

  static String _signature(List<_CategoryReport> reports, String childName) {
    final parts = reports
        .map((r) => '${r.id}:${r.playthrough}:${r.count}:${r.hasCameraData}')
        .join('|');
    return '$parts|$childName|v$_version';
  }

  /// Returns this subject's up-to-date report for its newest playthrough that
  /// has games, generating + caching it if it's missing or outdated.
  /// Returns null if the subject hasn't been played.
  static Future<_CategoryReport?> _reportFor({
    required DocumentReference<Map<String, dynamic>> categoryRef,
    required String id,
    required String name,
    required String reportChildName,
    required String? checkedChildName,
  }) async {
    final slotDocs = await Future.wait(
      List.generate(_maxStoredCycles, (i) => i + 1).map(
        (slot) => categoryRef.collection('cycles').doc('cycle_$slot').get(),
      ),
    );

    final candidates = <_Candidate>[];
    for (var i = 0; i < slotDocs.length; i++) {
      final doc = slotDocs[i];
      if (!doc.exists) continue;
      final playthrough =
          (doc.data()?['playthroughNumber'] as num?)?.toInt() ?? (i + 1);
      candidates.add(_Candidate(doc, playthrough));
    }
    candidates.sort((a, b) => b.playthrough.compareTo(a.playthrough));

    for (final c in candidates) {
      final games = await c.doc.reference.collection('games_played').get();
      if (games.docs.isEmpty) continue;

      final attentionStates = <String>[];
      // One list per game: readings are only in time order inside a game.
      final perGameStates = <List<String>>[];
      var totalMistakes = 0;
      final distinctLevels = <String>{};

      for (final doc in games.docs) {
        final gData = doc.data();
        final gameId = gData['gameId'] as String? ?? doc.id;

        if (id == 'alphabet_forest' && gameId.startsWith('letter_')) {
          final lvl = ForestProgressService.levelNumberForLetter(
            gameId.split('_').last,
          );
          distinctLevels.add(lvl != null ? 'Level $lvl' : gameId);
        } else {
          distinctLevels.add(gameId);
        }

        totalMistakes += (gData['mistakes'] as num?)?.toInt() ?? 0;
        final states = List<String>.from(gData['emotions'] ?? []);
        attentionStates.addAll(states);
        perGameStates.add(states);
      }

      final totalAttempts = games.docs.length;
      final cycleData = c.doc.data() ?? {};
      final hasCameraData = CategorySummaryService.attentionShares(
        attentionStates,
      ).isNotEmpty;

      // Same cache check as CategoryReportScreen.
      final cached = cycleData['cachedReportData'];
      if (cycleData['cachedReportCount'] == totalAttempts &&
          cycleData['cachedReportVersion'] == _categoryReportCacheVersion &&
          (checkedChildName == null ||
              cycleData['cachedReportChildName'] == checkedChildName) &&
          cached is Map &&
          cached['overallAnalysis'] is String) {
        return _CategoryReport(
          id: id,
          name: name,
          overall: _stripDisclaimer(cached['overallAnalysis'] as String),
          playthrough: c.playthrough,
          count: totalAttempts,
          hasCameraData: hasCameraData,
        );
      }

      // Missing or outdated -> build it now, exactly like the screen would.
      final playedGameIds = distinctLevels.toList();
      final summaryMap = await CategorySummaryService.generateCategoryReport(
        categoryName: name,
        childName: reportChildName,
        completedGameIds: playedGameIds,
        totalCategoryGames: _totalGamesFor(id, playedGameIds.length),
        attentionStates: attentionStates,
        returnStats: CategorySummaryService.attentionReturnStats(perGameStates),
        totalMistakes: totalMistakes,
        totalAttempts: totalAttempts,
      );

      await c.doc.reference.set({
        'cachedReportCount': totalAttempts,
        'cachedReportVersion': _categoryReportCacheVersion,
        'cachedReportChildName': reportChildName,
        'cachedReportData': summaryMap,
      }, SetOptions(merge: true));

      return _CategoryReport(
        id: id,
        name: name,
        overall: _stripDisclaimer(summaryMap['overallAnalysis'] as String),
        playthrough: c.playthrough,
        count: totalAttempts,
        hasCameraData: hasCameraData,
      );
    }
    return null;
  }

  /// CategorySummaryService appends "*Please note: ... partial progress ...*"
  /// to overallAnalysis. It's noise for the prompt, so drop it.
  static String _stripDisclaimer(String text) {
    return text
        .replaceAll(RegExp(r'\s*\*Please note:.*$', dotAll: true), '')
        .trim();
  }

  static Future<String> _generate({
    required String childName,
    required List<_CategoryReport> reports,
    required _CameraOverview? camera,
  }) async {
    final apiKey = CategorySummaryService.apiKey;
    if (apiKey.isEmpty) {
      print('GEMINI_API_KEY is missing');
      throw const ReportGenerationException(ReportErrorType.serviceError);
    }

    final model = GenerativeModel(
      model: 'gemini-3.5-flash-lite',
      apiKey: apiKey,
      generationConfig: GenerationConfig(responseMimeType: 'application/json'),
    );

    final areaText = reports
        .map(
          (r) =>
              '### ${r.name}\n'
              'Play sessions: ${r.count}\n'
              'Camera readings in the latest play: '
              '${r.hasCameraData ? "available" : "NOT available"}\n'
              '${r.overall}',
        )
        .join('\n\n');
    final coverage =
        '${reports.length} of ${categoryNames.length} areas have been played so far';

    final String cameraFacts;
    final String cameraRule;
    if (camera == null) {
      cameraFacts = '';
      cameraRule =
          'NO camera readings exist for any area above. Say this plainly in '
          'one short clause (for example "no camera readings were available"). '
          'Then describe ONLY what the activities show: what was completed, '
          'whether mistakes were recorded, and whether anything was replayed. '
          'Do NOT claim anything about focus, attention, concentration, '
          'staying with the activity, being engaged, or where the child was '
          'looking. Avoid the words "focus", "focused", "attention", '
          '"attentive", "engaged", and "concentration". Do not say or imply '
          'anything about how the child behaved while playing, only what the '
          'recorded results were.';
    } else {
      final sh = camera.shares;
      int pct(String k) => ((sh[k] ?? 0) * 100).round();
      String line(String label, String k) =>
          '- $label: ${pct(k)}% (describe as: ${_amountInWords(sh[k] ?? 0)})';
      cameraFacts =
          '''

Combined camera readings across ALL areas and ALL saved plays (estimates only). This is the same data the parent sees in the Engagement graph:
${line('Face and eyes toward the screen', 'onScreen')}
${line('Eyes looked away from the screen', 'lookingAway')}
${line('Head turned away', 'headTurned')}
${line('Moved back / away from the screen', 'movedBack')}
${line('Eyes looked tired or closed', 'tiredEyes')}
- Times attention drifted away for a while: ${camera.returnStats.drifts}
- Times they came back to the screen afterwards: ${camera.returnStats.returns}
''';
      final onScreen = sh['onScreen'] ?? 0;
      cameraRule =
          'The combined camera readings above are the source of truth for '
          'engagement and attention, and the parent can see them in a graph '
          'right next to this summary, so the summary must match them. If an '
          'area\'s text above sounds more positive than the combined readings, '
          'follow the combined readings. State how much of the time the child '
          'appeared to be looking toward the screen using the "describe as" '
          'wording. '
          '${onScreen < 0.65 ? 'The child did NOT spend most of the time looking toward the screen, so do NOT use the words "focused", "focus", "steady presence", "attentive", "comfortable", or "fully engaged". If on-screen time was under half, say plainly that they spent more of the time looking away than toward the screen. ' : ''}'
          'Mention coming back to the screen after looking away only together '
          'with how much of the time they were looking away, and never say '
          'they returned "reliably" or "whenever" they drifted. Only mention '
          'eyes, face or looking away for areas the readings cover; for an '
          'area marked "NOT available" in its latest play, make no such claim '
          'about that area specifically.';
    }

    final prompt =
        '''
You are an expert early childhood educator writing ONE short overall summary for a parent about their child, $childName, across the learning areas they have played in the StarSight app.

Below is the overall analysis already written for each learning area ($coverage):

$areaText$cameraFacts

IMPORTANT — this summary is written by students, not licensed professionals.
It must stay strictly observational:
- Do NOT give the parent any suggestions, recommendations, tips, or things to try. Only describe what was observed and what the pattern generally indicates.
- Do NOT assign labels, levels, bands, grades, or scores of any kind.
- Do NOT quote any numbers or percentages; describe amounts in words like "most of the time" or "occasionally".
- Use soft wording such as "appeared to" or "seemed to" for anything based on camera estimates.
- Do NOT describe or guess the child's emotions or mood.
- Only mention learning areas that appear above. Do not imply anything about areas that are not listed.
- $cameraRule
- Stay honest about how little may have been played. If an area has only one or two play sessions, do not describe a lasting pattern or use phrases like "consistent", "throughout", or "steady progression". Describe what happened in that session.
- If an area's analysis says something was unavailable or limited, the summary must not claim more than that.
- Do NOT go area by area or repeat the sentences above. Combine them into one picture of what was seen across areas and, if there is a clear difference between areas, mention it gently.

Write 3-4 sentences in plain language a parent can easily follow.

Provide a JSON response strictly matching this structure (no other keys):
{
  "overallSummary": "3-4 sentences."
}
''';

    try {
      final response = await model
          .generateContent([Content.text(prompt)])
          .timeout(_requestTimeout);

      final raw = response.text;
      if (raw == null) {
        throw const ReportGenerationException(ReportErrorType.serviceError);
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> ||
          decoded['overallSummary'] is! String ||
          (decoded['overallSummary'] as String).trim().isEmpty) {
        throw const ReportGenerationException(ReportErrorType.serviceError);
      }
      return (decoded['overallSummary'] as String).trim();
    } on ReportGenerationException {
      rethrow;
    } catch (e) {
      print('Gemini overall summary error: $e');
      throw ReportGenerationException(
        CategorySummaryService.looksLikeNetworkError(e)
            ? ReportErrorType.noInternet
            : ReportErrorType.serviceError,
      );
    }
  }
}
