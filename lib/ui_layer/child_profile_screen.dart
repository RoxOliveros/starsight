import 'package:StarSight/business_layer/engagement_attention_visuals.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:lottie/lottie.dart';
import 'parents_area_screen.dart';
import 'avatar_picker_dialog.dart';
import '../business_layer/orientation_service.dart';
import '../business_layer/database_service.dart';
import 'category_report_screen.dart';
import 'overall_summary_card.dart';
import '../business_layer/forest_progress_service.dart';
import '../business_layer/arctic_progress_service.dart';
import '../business_layer/lagoon_progress_service.dart';
import '../business_layer/puzzle_progress_service.dart';
import 'edit_child_screen.dart';

enum LearningConstruct { engagement, attention, focus, learning }

extension LearningConstructX on LearningConstruct {
  String get label {
    switch (this) {
      case LearningConstruct.engagement:
        return 'Engagement';
      case LearningConstruct.attention:
        return 'Attention';
      case LearningConstruct.focus:
        return 'Focus';
      case LearningConstruct.learning:
        return 'Learning';
    }
  }

  IconData get icon {
    switch (this) {
      case LearningConstruct.engagement:
        return Icons.bolt_rounded;
      case LearningConstruct.attention:
        return Icons.visibility_rounded;
      case LearningConstruct.focus:
        return Icons.center_focus_strong_rounded;
      case LearningConstruct.learning:
        return Icons.trending_up_rounded;
    }
  }
}

enum InsightTrend { up, down, flat }

extension InsightTrendX on InsightTrend {
  IconData get icon {
    switch (this) {
      case InsightTrend.up:
        return Icons.trending_up_rounded;
      case InsightTrend.down:
        return Icons.trending_down_rounded;
      case InsightTrend.flat:
        return Icons.trending_flat_rounded;
    }
  }

  Color get color {
    switch (this) {
      case InsightTrend.up:
        return ColorTheme.teal;
      case InsightTrend.down:
        return ColorTheme.brown;
      case InsightTrend.flat:
        return ColorTheme.mutedGrey;
    }
  }
}

class ConstructInsight {
  final LearningConstruct construct;
  final InsightTrend trend;
  final String description;
  final bool lowConfidence;

  const ConstructInsight({
    required this.construct,
    required this.trend,
    required this.description,
    this.lowConfidence = false,
  });
}

class SubjectAnalysis {
  final String id;
  final String name;
  final IconData icon;
  final Color color;
  final String characterAsset;
  final String tagline;
  final List<ConstructInsight> insights;
  final DateTime lastUpdated;
  final int sessionsPlayed;

  const SubjectAnalysis({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.characterAsset,
    required this.tagline,
    required this.insights,
    required this.lastUpdated,
    this.sessionsPlayed = 0,
  });
}

class AgeNote {
  final double? minAge;
  final double? maxAge;
  final String text;

  const AgeNote({this.minAge, this.maxAge, required this.text});

  bool matches(double age) =>
      (minAge == null || age >= minAge!) && (maxAge == null || age < maxAge!);

  static AgeNote? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final text = raw['text'];
    if (text is! String || text.trim().isEmpty) return null;
    final min = raw['minAge'];
    final max = raw['maxAge'];
    return AgeNote(
      minAge: min is num ? min.toDouble() : null,
      maxAge: max is num ? max.toDouble() : null,
      text: text.trim(),
    );
  }
}

const int _kTownTotalLevels = 20;
const int _kMaxStoredCycles = 2;

final Map<String, int> _kCategoryTotalLevels = {
  'alphabet_forest': ForestProgressService.totalLevels,
  'lumi_town': _kTownTotalLevels,
  'arctic_numberland': ArcticProgressService.totalLevels,
  'discovery_lagoon': LagoonProgressService.totalLevels,
  'puzzle_glade': PuzzleProgressService.totalLevels,
};

class AnalysisReportsScreen extends StatefulWidget {
  final ChildProfile? child;
  final String? childNickname;
  final bool isFromParentsArea;

  const AnalysisReportsScreen({
    super.key,
    this.child,
    this.childNickname,
    this.isFromParentsArea = false,
  });

  @override
  State<AnalysisReportsScreen> createState() => _AnalysisReportsScreenState();
}

class _AnalysisReportsScreenState extends State<AnalysisReportsScreen> {
  bool _loading = true;
  String? _error;
  List<SubjectAnalysis> _subjects = [];

  ChildProfile? _resolvedChild;

  String? _birthdayText;
  String? _genderText;
  DateTime? _birthdayDate;
  EditChildResult _result = EditChildResult.none;
  String? _childId;
  int _loadCount = 0;
  OverallSummaryStatus _summaryStatus = OverallSummaryStatus.generating;

  List<AgeNote> _ageNotes = _defaultAgeNotes;

  @override
  void initState() {
    super.initState();
    OrientationService.setPortrait();
    _load();
  }

  @override
  void dispose() {
    if (!widget.isFromParentsArea) {
      OrientationService.setLandscape();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _summaryStatus = OverallSummaryStatus.generating;
    });

    try {
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser == null) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = "You're not signed in.";
        });
        return;
      }

      final rawChildren = await DatabaseService().getChildren();
      if (rawChildren.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = "No child profile found yet.";
        });
        return;
      }

      final wantedId =
          _childId ??
          widget.child?.id ??
          widget.childNickname ??
          await DatabaseService().getNickname();

      final matches = rawChildren.where(
        (c) => c['id'] == wantedId || c['nickname'] == wantedId,
      );

      Map<String, dynamic>? childData;

      if (matches.isNotEmpty) {
        childData = matches.first;
        _childId = childData['id'] as String;
      } else if (wantedId == null) {
        childData = rawChildren.first;
        _childId = childData['id'] as String;
      }

      ChildProfile? child;
      if (childData != null) {
        child = ChildProfile.fromMap(childData['id'] as String, childData);
      } else {
        child = widget.child;
      }

      if (child == null) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = "Couldn't find this child's profile.";
        });
        return;
      }

      await Future.delayed(const Duration(milliseconds: 400));
      final completed = await _loadCompletedGames(child.id);
      final subjects = _mockAnalysesFor(child.id, completed);
      await _loadBirthdayAndGender(child.id);
      await _loadAgeNotes();
      if (!mounted) return;
      setState(() {
        _resolvedChild = child;
        _subjects = subjects;
        _loading = false;
        _loadCount++;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = "Couldn't load the analysis. Pull down to try again.";
      });
    }
  }

  void _handleBack() {
    if (!widget.isFromParentsArea) {
      OrientationService.setLandscape();
    }
    Navigator.pop(context, _result);
  }

  Future<void> _openEditChild() async {
    final child = _resolvedChild ?? widget.child;
    if (child == null) return;

    final result = await EditChildScreen.open(
      context,
      childId: child.id,
      initialNickname: child.name,
      initialBirthdate: _birthdayDate,
      initialGender: _genderText,
      avatarPath: child.avatarPath,
    );
    if (!mounted) return;

    if (result == EditChildResult.deleted) {
      _result = EditChildResult.deleted;
      _handleBack();
      return;
    }

    if (result == EditChildResult.saved) {
      _result = EditChildResult.saved;
      await _load();
      if (!mounted) return;
      await _showProfileUpdatedDialog();
    }
  }

  Future<void> _showProfileUpdatedDialog() {
    const accent = ColorTheme.teal;

    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Dialog(
        backgroundColor: ColorTheme.cream,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: accent.withValues(alpha: 0.5), width: 3),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 26, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_circle_rounded,
                    color: accent,
                    size: 34,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Profile updated!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppTextStyles.fredoka,
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: ColorTheme.deepNavyBlue,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                "Your child's changes have been saved.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  height: 1.4,
                  color: ColorTheme.brown,
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'GOT IT',
                    style: TextStyle(
                      fontFamily: AppTextStyles.fredoka,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.5,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        backgroundColor: ColorTheme.cream,
        body: SafeArea(
          child: Column(
            children: [
              _buildHeader(context),
              Expanded(
                child: RefreshIndicator(onRefresh: _load, child: _buildBody()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Align(
        alignment: Alignment.centerLeft,
        child: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: ColorTheme.deepNavyBlue,
          ),
          onPressed: _handleBack,
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return _buildMessageState(
        icon: Icons.error_outline_rounded,
        message: _error!,
      );
    }

    if (_subjects.isEmpty) {
      return _buildMessageState(
        icon: Icons.insights_rounded,
        message: 'No analysis to show yet.',
      );
    }

    final summaryChildId = _resolvedChild?.id ?? _childId ?? widget.child?.id;

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: _buildRainbowTitle("CHILD'S PROFILE")),
          const SizedBox(height: 24),
          _buildProfileHeader(),
          const SizedBox(height: 20),
          _buildStatsRow(),
          const SizedBox(height: 45),
          _buildReadyBanner(summaryChildId),
          const SizedBox(height: 16),
          _buildSelectSubjectHint(),
          const SizedBox(height: 20),
          _buildSubjectButtons(context),
        ],
      ),
    );
  }

  Future<void> _loadBirthdayAndGender(String childId) async {
    try {
      final rawChildren = await DatabaseService().getChildren();
      final data = rawChildren.firstWhere(
        (c) => c['id'] == childId,
        orElse: () => <String, dynamic>{},
      );

      final dynamic rawBirthday =
          data['childBirthdate'] ??
          data['birthdate'] ??
          data['birthDate'] ??
          data['birthday'];
      final dynamic rawGender = data['childGender'] ?? data['gender'];

      String? birthday;
      DateTime? birthdayDate;
      if (rawBirthday is Timestamp) {
        birthdayDate = rawBirthday.toDate();
      } else if (rawBirthday is String && rawBirthday.trim().isNotEmpty) {
        birthdayDate = _parseBirthdate(rawBirthday.trim());
        if (birthdayDate == null) {
          birthday = rawBirthday;
        }
      }
      if (birthdayDate != null) birthday = _formatBirthday(birthdayDate);

      String? gender;
      if (rawGender is String && rawGender.trim().isNotEmpty) {
        final g = rawGender.trim();
        gender = g[0].toUpperCase() + g.substring(1).toLowerCase();
      }

      _birthdayText = birthday;
      _birthdayDate = birthdayDate;
      _genderText = gender;
    } catch (_) {}
  }

  DateTime? _parseBirthdate(String value) {
    final parts = value.split('/');
    if (parts.length == 3) {
      final m = int.tryParse(parts[0]);
      final d = int.tryParse(parts[1]);
      final y = int.tryParse(parts[2]);
      if (m != null &&
          d != null &&
          y != null &&
          m >= 1 &&
          m <= 12 &&
          d >= 1 &&
          d <= 31) {
        return DateTime(y, m, d);
      }
    }
    return DateTime.tryParse(value);
  }

  String _formatBirthday(DateTime d) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  String _childBirthdayText(ChildProfile? child) => _birthdayText ?? '—';

  String _childGenderText(ChildProfile? child) => _genderText ?? '—';

  Widget _buildProfileInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(
                fontFamily: AppTextStyles.fredoka,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: ColorTheme.deepNavyBlue,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontFamily: 'Nunito',
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: ColorTheme.brown,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileHeader() {
    final child = _resolvedChild ?? widget.child;
    final name = child?.name ?? 'Demo Child';
    final avatarPath = child?.avatarPath ?? kDefaultAvatarPath;
    final age = child?.age;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 22),
      decoration: BoxDecoration(
        color: ColorTheme.cardYellow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 78,
                height: 78,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  border: Border.all(color: ColorTheme.orange, width: 5),
                ),
                child: ClipOval(
                  child: Image.asset(
                    avatarPath,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stack) => const Icon(
                      Icons.face_rounded,
                      color: ColorTheme.deepNavyBlue,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: Text(
                  name.toUpperCase(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: AppTextStyles.fredoka,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: ColorTheme.deepNavyBlue,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              GestureDetector(
                onTap: _openEditChild,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.edit_rounded,
                    size: 22,
                    color: ColorTheme.deepNavyBlue,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          _buildProfileInfoRow('AGE:', age?.label ?? 'Age not set'),
          _buildProfileInfoRow('BIRTHDAY:', _childBirthdayText(child)),
          _buildProfileInfoRow('GENDER:', _childGenderText(child)),
          const SizedBox(height: 16),
          Container(height: 1, color: ColorTheme.orange),
          const SizedBox(height: 16),
          const Text(
            "WHAT'S TYPICAL AT THIS AGE?",
            style: TextStyle(
              fontFamily: AppTextStyles.fredoka,
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: ColorTheme.orange,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            age != null
                ? _ageExpectationNote(age.inYears)
                : 'Set your child\'s age to see what\'s typical at this stage.',
            textAlign: TextAlign.justify,
            style: const TextStyle(
              fontFamily: 'Nunito',
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              height: 1.45,
              color: ColorTheme.brown,
            ),
          ),
        ],
      ),
    );
  }

  static const String _closing =
      ' Every child grows at their own pace, and this is a general guide, '
      'not an assessment.';

  static const String _fallbackAgeNote =
      'Every child grows at their own pace. Use the activities and reports '
      'as a general guide only.';

  static const List<AgeNote> _defaultAgeNotes = [
    AgeNote(
      maxAge: 3,
      text:
          'StarSight is designed for children aged 3 to 5. At this age, '
          'children are still building early language, movement and play '
          'skills, and attention naturally comes in very short bursts. '
          'Every child grows at their own pace, so please treat the '
          'activities as gentle play rather than a measure of progress.',
    ),
    AgeNote(
      minAge: 3,
      maxAge: 4,
      text:
          'By age 3, most children speak in sentences of three to five '
          'words, name a few colours, count up to four objects, and enjoy '
          'imaginative pretend play. They are beginning to recognise '
          'feelings like happy, sad or angry and may comfort others who '
          'are upset. Short attention spans are typical.$_closing',
    ),
    AgeNote(
      minAge: 4,
      maxAge: 5,
      text:
          'Most 4-year-olds speak in longer sentences, follow two- to '
          'three-step instructions, begin counting to 10, and can pay '
          'attention for about five to ten minutes on activities they '
          'enjoy. Many start recognising or writing some letters, follow '
          'simple game rules, and show empathy toward friends.$_closing',
    ),
    AgeNote(
      minAge: 5,
      maxAge: 6,
      text:
          'By age 5, many children speak in longer, more complete '
          'sentences, count five to ten objects by touching them, recall '
          'recent events, and copy or write some letters on their own. '
          'They cooperate and share with peers, have more control over '
          'their emotions, and can stay with activities for longer, '
          'though patience is still developing.$_closing',
    ),
    AgeNote(
      minAge: 6,
      text:
          'This child is older than StarSight\'s main 3 to 5 age range, so '
          'the activities may feel easier than expected. Focus and '
          'learning pace vary widely between children, so use the reports '
          'as a general guide only.',
    ),
  ];

  Future<void> _loadAgeNotes() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('age_milestones')
          .get()
          .timeout(const Duration(seconds: 4));

      final raw = snap.data()?['notes'];
      if (raw is! List) return;

      final parsed = raw
          .map(AgeNote.tryParse)
          .whereType<AgeNote>()
          .toList(growable: false);
      if (parsed.isEmpty) return;

      _ageNotes = parsed;
    } catch (_) {}
  }

  String _ageExpectationNote(double age) {
    for (final note in _ageNotes) {
      if (note.matches(age)) return note.text;
    }
    return _fallbackAgeNote;
  }

  Widget _buildMessageState({required IconData icon, required String message}) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 80),
      children: [
        Icon(icon, color: ColorTheme.brown, size: 40),
        const SizedBox(height: 12),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontFamily: AppTextStyles.fredoka,
            color: ColorTheme.brown,
          ),
        ),
      ],
    );
  }

  Widget _buildRainbowTitle(String text) {
    const palette = [
      ColorTheme.titleSky,
      ColorTheme.titleGold,
      ColorTheme.titleOrange,
    ];
    int letterIndex = 0;
    final spans = <TextSpan>[];
    for (final char in text.split('')) {
      Color color;
      if (char.trim().isEmpty) {
        color = ColorTheme.brown;
      } else {
        final pairIndex = letterIndex ~/ 2;
        color = palette[pairIndex % palette.length];
        letterIndex++;
      }
      spans.add(
        TextSpan(
          text: char,
          style: TextStyle(color: color),
        ),
      );
    }
    return RichText(
      textAlign: TextAlign.center,
      text: TextSpan(
        style: const TextStyle(
          fontFamily: AppTextStyles.fredoka,
          fontSize: 28,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.5,
        ),
        children: spans,
      ),
    );
  }

  int get _totalLevelsAllCategories =>
      _kCategoryTotalLevels.values.fold<int>(0, (a, b) => a + b);

  Widget _buildStatsRow() {
    final totalGames = _subjects
        .fold<int>(0, (sum, s) => sum + s.sessionsPlayed)
        .clamp(0, _totalLevelsAllCategories)
        .toInt();

    SubjectAnalysis? topSubject;
    for (final s in _subjects) {
      if (topSubject == null || s.sessionsPlayed > topSubject.sessionsPlayed) {
        topSubject = s;
      }
    }

    final topSubjectName = topSubject != null && topSubject.sessionsPlayed > 0
        ? topSubject.name.replaceFirst(' ', '\n')
        : '—';

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _buildStatCard(
              color: const Color(0xFF56CCE2),
              value: '$totalGames',
              label: 'GAMES COMPLETED',
              valueFontSize: 40,
              infoTitle: 'Games Completed',
              infoMessage:
                  'This counts the different games your child has finished '
                  'across all subjects, out of $_totalLevelsAllCategories in total.',
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: _buildStatCard(
              color: const Color(0xFFEE8A23),
              value: topSubjectName,
              label: 'MOST PLAYED CATEGORY',
              valueFontSize: 18,
              infoTitle: 'Most Played Category',
              infoMessage:
                  'This shows the category where your child has finished the '
                  'most games so far.',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatCard({
    required Color color,
    required String value,
    required String label,
    required String infoTitle,
    required String infoMessage,
    double valueFontSize = 36,
  }) {
    const labelOverflow = 12.0;

    return Padding(
      padding: const EdgeInsets.only(top: labelOverflow),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Container(
            width: double.infinity,
            height: 120,
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: color, width: 2.5),
            ),
            child: Center(
              child: Text(
                value,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppTextStyles.fredoka,
                  fontSize: valueFontSize,
                  fontWeight: FontWeight.w800,
                  color: color,
                  height: 1.1,
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 8.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.2,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _readyTitle(OverallSummaryStatus status) {
    switch (status) {
      case OverallSummaryStatus.generating:
        return 'Generating Analysis Report...';
      case OverallSummaryStatus.ready:
        return 'Analysis Report is Ready!';
      case OverallSummaryStatus.empty:
        return 'No Analysis Report Yet';
      case OverallSummaryStatus.failed:
        return 'Analysis Report Unavailable';
    }
  }

  Widget _buildReadyBanner(String? summaryChildId) {
    final status = summaryChildId == null
        ? OverallSummaryStatus.ready
        : _summaryStatus;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 58,
              height: 58,
              child: Image.asset(
                'assets/animations/movie_clapperboard.webp',
                fit: BoxFit.contain,
                errorBuilder: (context, error, stack) => const Icon(
                  Icons.movie_creation_outlined,
                  size: 36,
                  color: ColorTheme.deepNavyBlue,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [...previous, if (current != null) current],
                ),
                child: Text(
                  _readyTitle(status),
                  key: ValueKey(status),
                  style: const TextStyle(
                    fontFamily: AppTextStyles.fredoka,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: ColorTheme.deepNavyBlue,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (summaryChildId != null) ...[
          const SizedBox(height: 20),
          OverallSummaryCard(
            key: ValueKey('overall-$summaryChildId-$_loadCount'),
            childId: summaryChildId,
            fallbackName: _resolvedChild?.name ?? widget.child?.name,
            onStatusChanged: (status) {
              if (!mounted) return;
              setState(() => _summaryStatus = status);
            },
          ),
          if (status == OverallSummaryStatus.ready) ...[
            const SizedBox(height: 14),
            _OverallVisualSectionCard(
              key: ValueKey('overall-visual-$summaryChildId-$_loadCount'),
              childId: summaryChildId,
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildSelectSubjectHint() {
    return Text(
      'Select a category below to see a more detailed analysis.',
      style: TextStyle(
        fontFamily: 'Nunito',
        fontSize: 14,
        fontWeight: FontWeight.w800,
        color: ColorTheme.brown.withValues(alpha: 0.8),
      ),
    );
  }

  Widget _buildSubjectButtons(BuildContext context) {
    const rowColors = [Color(0xFFFCEFD1), Color(0xFFD9F1F5), Color(0xFFFBE1CB)];

    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _subjects.length,
      separatorBuilder: (_, __) => const SizedBox(height: 20),
      itemBuilder: (context, index) {
        final subject = _subjects[index];
        final bg = rowColors[index % rowColors.length];
        final lottieAsset = _getSubjectLottieAsset(subject.id);

        return GestureDetector(
          onTap: () {
            final currentChildName =
                _resolvedChild?.name ?? widget.child?.name ?? 'Demo Child';
            final currentChildId =
                _resolvedChild?.id ??
                _childId ??
                widget.child?.id ??
                currentChildName;

            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => CategoryReportScreen(
                  categoryId: subject.id,
                  categoryName: subject.name,
                  childId: currentChildId,
                  childName: currentChildName,
                ),
              ),
            );
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: 52,
                  height: 52,
                  child: Lottie.asset(
                    lottieAsset,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stack) =>
                        Icon(subject.icon, size: 26, color: subject.color),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        subject.name,
                        softWrap: true,
                        style: const TextStyle(
                          fontFamily: AppTextStyles.fredoka,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: ColorTheme.deepNavyBlue,
                        ),
                      ),
                      if (subject.tagline.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subject.tagline,
                          softWrap: true,
                          style: const TextStyle(
                            fontFamily: 'Nunito',
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ColorTheme.brown,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 22,
                  color: ColorTheme.brown.withValues(alpha: 0.6),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _getSubjectLottieAsset(String id) {
    switch (id) {
      case 'alphabet_forest':
        return 'assets/animations/forest.json';
      case 'lumi_town':
        return 'assets/animations/town.json';
      case 'arctic_numberland':
        return 'assets/animations/arctic.json';
      case 'discovery_lagoon':
        return 'assets/animations/lagoon.json';
      case 'puzzle_glade':
        return 'assets/animations/puzzle.json';
      default:
        return 'assets/animations/forest.json';
    }
  }

  Future<Map<String, int>> _loadCompletedGames(String childId) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return {};

    final progressRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('children')
        .doc(childId)
        .collection('category_progress');

    final result = <String, int>{};
    await Future.wait(
      _kCategoryTotalLevels.entries.map((entry) async {
        try {
          final snaps = await Future.wait(
            List.generate(_kMaxStoredCycles, (i) => i + 1).map(
              (slot) => progressRef
                  .doc(entry.key)
                  .collection('cycles')
                  .doc('cycle_$slot')
                  .collection('games_played')
                  .get(),
            ),
          );
          final gameIds = <String>{};
          for (final snap in snaps) {
            for (final doc in snap.docs) {
              String gId = doc.data()['gameId'] as String? ?? doc.id;

              if (entry.key == 'alphabet_forest' && gId.startsWith('letter_')) {
                String letter = gId.split('_').last;
                int? lvl = ForestProgressService.levelNumberForLetter(letter);
                if (lvl != null) {
                  gameIds.add('forest_lvl_$lvl');
                  continue;
                }
              }
              gameIds.add(gId);
            }
          }
          result[entry.key] = gameIds.length.clamp(0, entry.value).toInt();
        } catch (_) {
          result[entry.key] = 0;
        }
      }),
    );
    return result;
  }

  List<SubjectAnalysis> _mockAnalysesFor(
    String childId,
    Map<String, int> completedByCategory,
  ) {
    final now = DateTime.now();
    final seed = childId.hashCode.abs();

    InsightTrend trendAt(int i) =>
        InsightTrend.values[(seed + i * 3) % InsightTrend.values.length];

    final subjectsSpec = [
      (
        'alphabet_forest',
        'Alphabet Forest',
        Icons.abc_rounded,
        ColorTheme.orange,
        'assets/images/avatars/avatar_dog.png',
        'Letters, sound, alphabet',
      ),
      (
        'lumi_town',
        'Lumi Town',
        Icons.science_rounded,
        ColorTheme.titleSky,
        'assets/images/avatars/avatar_owl.png',
        'Curious questions and cause-and-effect!',
      ),
      (
        'arctic_numberland',
        'Arctic Numberland',
        Icons.pin_rounded,
        ColorTheme.deepNavyBlue,
        'assets/images/avatars/avatar_penguin.png',
        'Counting, matching, and number play!',
      ),
      (
        'discovery_lagoon',
        'Discovery Lagoon',
        Icons.favorite_rounded,
        ColorTheme.titleGold,
        'assets/images/avatars/avatar_cat.png',
        'Kindness, sharing, and good choices!',
      ),
      (
        'puzzle_glade',
        'Puzzle Glade',
        Icons.extension_rounded,
        ColorTheme.teal,
        'assets/images/avatars/avatar_bunny.png',
        'Shapes, patterns, and problem-solving!',
      ),
    ];

    return List.generate(subjectsSpec.length, (s) {
      final (id, name, icon, color, characterAsset, tagline) = subjectsSpec[s];
      final insights = LearningConstruct.values.asMap().entries.map((entry) {
        final i = entry.key + s * 4;
        final construct = entry.value;
        return ConstructInsight(
          construct: construct,
          trend: trendAt(i),
          description: _mockDescription(construct),
          lowConfidence: (seed + i) % 7 == 0,
        );
      }).toList();

      return SubjectAnalysis(
        id: id,
        name: name,
        icon: icon,
        color: color,
        characterAsset: characterAsset,
        tagline: tagline,
        insights: insights,
        lastUpdated: now.subtract(Duration(days: s)),
        sessionsPlayed: completedByCategory[id] ?? 0,
      );
    });
  }

  String _mockDescription(LearningConstruct construct) {
    switch (construct) {
      case LearningConstruct.engagement:
        return 'Engages well once a game starts, with occasional pauses before beginning a new round.';
      case LearningConstruct.attention:
        return 'Attention is mostly on-target, with some looking away between rounds.';
      case LearningConstruct.focus:
        return 'Holds focus for the first part of a session, tapering off midway through.';
      case LearningConstruct.learning:
        return 'Showing gradual improvement, with performance still varying session to session.';
    }
  }
}

class _OverallVisualSectionCard extends StatefulWidget {
  final String childId;
  const _OverallVisualSectionCard({super.key, required this.childId});

  @override
  State<_OverallVisualSectionCard> createState() =>
      _OverallVisualSectionCardState();
}

class _OverallVisualSectionCardState extends State<_OverallVisualSectionCard> {
  late final Future<SessionVisualMetrics> _metricsFuture =
      _loadOverallVisualMetrics(widget.childId);

  static Future<SessionVisualMetrics> _loadOverallVisualMetrics(
    String childId,
  ) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return SessionVisualMetrics.fromSamples(const []);
    }

    final progressRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('children')
        .doc(childId)
        .collection('category_progress');

    final categoryIds = _kCategoryTotalLevels.keys.toList();
    final List<AttentionSample> samples = [];
    var segment = 0; // one number per game, shared across all areas

    await Future.wait(
      categoryIds.map((catId) async {
        try {
          final gameSnaps = await Future.wait(
            List.generate(_kMaxStoredCycles, (i) => i + 1).map(
              (slot) => progressRef
                  .doc(catId)
                  .collection('cycles')
                  .doc('cycle_$slot')
                  .collection('games_played')
                  .get(),
            ),
          );

          for (final snap in gameSnaps) {
            for (final doc in snap.docs) {
              final rawEmotions =
                  doc.data()['emotions'] as List<dynamic>? ?? [];
              final gameSegment = segment++;
              for (final entry in rawEmotions) {
                samples.add(_attentionSampleFrom(entry, gameSegment));
              }
            }
          }
        } catch (_) {}
      }),
    );

    return SessionVisualMetrics.fromSamples(samples);
  }

  Widget _emptyCameraEngagementSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            Icon(Icons.bolt_rounded, color: ColorTheme.orange, size: 22),
            SizedBox(width: 10),
            Text(
              'ENGAGEMENT',
              style: TextStyle(
                fontFamily: AppTextStyles.fredoka,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: ColorTheme.orange,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'No camera readings were recorded during this session.',
          style: TextStyle(
            fontFamily: 'Nunito',
            fontSize: 12,
            fontStyle: FontStyle.italic,
            fontWeight: FontWeight.w600,
            color: ColorTheme.mutedGrey,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<SessionVisualMetrics>(
      future: _metricsFuture,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const SizedBox.shrink();
        }
        return EngagementAndAttentionVisualSection(
          metrics: snap.data!,
          emptyEngagementBuilder: _emptyCameraEngagementSection,
        );
      },
    );
  }
}

/// Builds one graph reading from a saved `emotions` entry. [segment] is the
/// index of the game it came from.
AttentionSample _attentionSampleFrom(dynamic entry, int segment) {
  if (entry is Map) {
    final rawTs = entry['timestamp'];
    return AttentionSample(
      timestamp: rawTs is DateTime
          ? rawTs
          : rawTs is Timestamp
          ? rawTs.toDate()
          : DateTime.tryParse('${rawTs ?? ''}'),
      state: '${entry['state'] ?? entry['label'] ?? ''}',
      segment: segment,
    );
  }
  return AttentionSample(state: '$entry', segment: segment);
}
