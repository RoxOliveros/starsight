import 'dart:async';
import 'package:StarSight/business_layer/app_audio_lifecycle_mixin.dart';
import 'package:StarSight/business_layer/arctic_progress_service.dart';
import 'package:StarSight/games_ui_layer/arctic_numberland/arctic_flow.dart';
import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:StarSight/business_layer/orientation_service.dart';
import '../../ui_layer/arctic_numberland/arctic_buttons.dart';
import '../../ui_layer/arctic_numberland/arctic_theme.dart';
import '../../ui_layer/game_loading_mixin.dart';
import '../../ui_layer/loading_screen.dart';
import '../games_audio_helper.dart';
import '../how_to_play_overlay.dart';
import '../idle_hint_mixin.dart';
import 'arctic_game_ui.dart';
import 'doma_reaction.dart';
import 'goodjob_doma_prompt.dart';

// --- ADDED IMPORTS FOR AI & TRACKING ---
import 'package:StarSight/business_layer/game_tap_tracker.dart';
import 'package:StarSight/games_ui_layer/ai_camera_mixin.dart';
import 'package:StarSight/business_layer/arctic_database_service.dart';
import 'package:StarSight/games_ui_layer/lighting_prompt_card.dart';

class Number012345SequenceScreen extends StatefulWidget {
  final int level;

  const Number012345SequenceScreen({super.key, required this.level});

  @override
  State<Number012345SequenceScreen> createState() =>
      _Number012345SequenceScreenState();
}

class _Number012345SequenceScreenState extends State<Number012345SequenceScreen>
    with
        TickerProviderStateMixin,
        DomaReactionMixin,
        GameLoadingMixin,
        AiCameraMixin<Number012345SequenceScreen>,
        AppAudioLifecycleMixin<Number012345SequenceScreen>,
        IdleHintMixin {
  final AudioPlayer _audioPlayer = AudioPlayer();
  final AudioPlayer _domaPlayer = AudioPlayer();

  @override
  List<AudioPlayer> get lifecyclePlayers => [_audioPlayer, _domaPlayer];

  @override
  AudioPlayer get domaPlayer => _domaPlayer;

  // ── Constants ──────────────────────────────────────────────────────────────
  static const int _totalRounds = 3;
  static const List<int> _allNumbers = [0, 1, 2, 3, 4, 5];

  static const String _bgImage = 'assets/images/backgrounds/bg_game_arctic.png';
  static const String _characterImage =
      'assets/images/characters/doma_the_penguin.png';

  static const String _audioIntro =
      'assets/audio/arctic_numberland/level17/intro.wav';

  final GameTapTracker _tapTracker = GameTapTracker();
  final GlobalKey _hintTileKey = GlobalKey();
  final GlobalKey _hintSlotKey = GlobalKey();

  int? get _hintNumber {
    for (final n in _tileNumbers) {
      if (n != null) return n;
    }
    return null;
  }

  int? get _hintSlotIndex {
    for (var i = 0; i < _slotLocked.length; i++) {
      if (!_slotLocked[i]) return i;
    }
    return null;
  }

  Alignment? _alignmentOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    final root = context.findRenderObject() as RenderBox?;
    if (box == null || root == null || !box.hasSize) return null;

    final center = box.localToGlobal(
      box.size.center(Offset.zero),
      ancestor: root,
    );
    return Alignment(
      center.dx / root.size.width * 2 - 1,
      center.dy / root.size.height * 2 - 1,
    );
  }

  bool _hideLightingCard = false;
  bool _loadingScreenElapsed = false;
  Timer? _minLoadTimer;

  bool _introPlaying = true;
  int _currentRound = 0;

  late List<int?> _tileNumbers;
  late List<int?> _slots;
  late List<bool> _slotLocked;
  late List<bool> _slotWrong;

  bool _showWinDialog = false;

  int? _draggingNumber;

  // ── Animations ─────────────────────────────────────────────────────────────
  late AnimationController _domaFloatCtrl;
  late AnimationController _instructionCtrl;
  late AnimationController _tilesEnterCtrl;
  late Animation<double> _tilesEnter;
  late AnimationController _numberDanceCtrl;
  late Animation<double> _numberDance;
  late List<AnimationController> _slotPulseCtrlList;
  late List<Animation<double>> _slotPulseList;

  // ── Init ───────────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    OrientationService.setLandscape();
    _initAnimations();

    // --- START AI AND TRACKERS ---
    startAiCamera();
    _tapTracker.startSession();

    _minLoadTimer = Timer(minLoadTime, () {
      if (mounted) setState(() => _loadingScreenElapsed = true);
    });

    if (widget.level == 1) {
      onFirstFaceDetected = () {
        finishLoading(_startIntroFlow);
      };
      if (isFaceDetected) {
        onFirstFaceDetected?.call();
        onFirstFaceDetected = null;
      }
    } else {
      finishLoading(_startIntroFlow);
    }

    onFaceDetectionChanged = (detected) {
      if (detected && mounted) {
        setState(() => _hideLightingCard = false);
      }
    };
  }

  void _initAnimations() {
    _domaFloatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat(reverse: true);

    _instructionCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );

    _tilesEnterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _tilesEnter = CurvedAnimation(
      parent: _tilesEnterCtrl,
      curve: Curves.elasticOut,
    );

    _numberDanceCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    )..repeat(reverse: true);
    _numberDance = Tween<double>(begin: -0.08, end: 0.08).animate(
      CurvedAnimation(parent: _numberDanceCtrl, curve: Curves.easeInOut),
    );

    // 6 slot pulse controllers
    _slotPulseCtrlList = List.generate(
      6,
      (_) => AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 500),
      ),
    );
    _slotPulseList = _slotPulseCtrlList.map((ctrl) {
      return TweenSequence([
        TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.3), weight: 40),
        TweenSequenceItem(tween: Tween(begin: 1.3, end: 0.9), weight: 30),
        TweenSequenceItem(tween: Tween(begin: 0.9, end: 1.0), weight: 30),
      ]).animate(CurvedAnimation(parent: ctrl, curve: Curves.easeOut));
    }).toList();
  }

  // ── Flow ───────────────────────────────────────────────────────────────────
  Future<void> _startIntroFlow() async {
    await Future.delayed(const Duration(milliseconds: 300));
    await playVoiceRestartingOnFaceLoss(_audioPlayer, _audioIntro);
    if (!mounted) return;
    setState(() => _introPlaying = false);
    _setupRound();
  }

  void _setupRound() {
    // Start with complete sequence
    _slots = [..._allNumbers];

    // Randomly choose 2 or 3 slots to hide
    final hiddenCount = (_currentRound == 0) ? 2 : 3;

    final indices = List.generate(6, (i) => i)..shuffle();
    final hiddenIndices = indices.take(hiddenCount).toList();

    // Tiles player can drag
    _tileNumbers = [];

    // Setup slots
    _slotLocked = List.filled(6, true);
    _slotWrong = List.filled(6, false);

    for (final i in hiddenIndices) {
      // Add missing number to draggable tiles
      _tileNumbers.add(_slots[i]);

      // Empty the slot
      _slots[i] = null;

      // Unlock this slot
      _slotLocked[i] = false;
    }

    // Shuffle draggable choices
    _tileNumbers.shuffle();

    _draggingNumber = null;

    _tilesEnterCtrl.forward(from: 0);
    _instructionCtrl.forward(from: 0);

    // Reset slot pulse animations
    for (final c in _slotPulseCtrlList) {
      c.reset();
    }

    cancelIdleTimer();
    showHowToPlay = false;
    startIdleTimer();
  }

  // ── Drag & Drop Logic ──────────────────────────────────────────────────────
  Future<void> _onDropToSlot(int slotIndex, int number) async {
    if (_slotLocked[slotIndex]) return;

    final correctNumber = slotIndex;

    // Remove dragged tile from choices immediately
    final tileIdx = _tileNumbers.indexOf(number);

    if (tileIdx != -1) {
      setState(() {
        _tileNumbers[tileIdx] = null;
      });
    }

    if (number == correctNumber) {
      // CORRECT
      _tapTracker.recordCorrectTap();

      setState(() {
        _slots[slotIndex] = number;
        _slotLocked[slotIndex] = true;
      });

      _slotPulseCtrlList[slotIndex].forward(from: 0);

      showDomaReaction(DomaState.correct);

      if (_slotLocked.every((l) => l)) {
        cancelIdleTimer();

        await Future.delayed(const Duration(milliseconds: 300));

        if (!mounted) return;

        if (_currentRound + 1 >= _totalRounds) {
          // --- ADDED AI STOP & DATABASE SAVE ---
          List<String> finalEmotions = stopAiCamera();

          ArcticDatabaseService.saveGameData(
            gameId: 'arctic_numberland_${widget.level}',
            mistakes: _tapTracker.mistakeCount,
            emotions: finalEmotions,
          ).catchError((e) {
            debugPrint("Database Error saving metrics: $e");
          });
          ArcticProgressService.instance
              .markLevelComplete(widget.level)
              .catchError((e) {
                debugPrint("Database Error marking level complete: $e");
              });

          setState(() => _showWinDialog = true);
        } else {
          setState(() => _currentRound++);
          _setupRound();
        }
      }
    } else {
      // WRONG
      _tapTracker.recordMistake();

      setState(() {
        _slots[slotIndex] = number;
        _slotWrong[slotIndex] = true;
      });

      GamesSfxPlayer.instance.play(GameSfx.bubblePop);
      showDomaReaction(DomaState.wrong);

      await Future.delayed(const Duration(milliseconds: 600));

      if (!mounted) return;

      // Return tile back
      final emptyIdx = _tileNumbers.indexWhere((e) => e == null);

      setState(() {
        if (emptyIdx != -1) {
          _tileNumbers[emptyIdx] = number;
        }

        _slots[slotIndex] = null;
        _slotWrong[slotIndex] = false;
      });
    }
  }

  @override
  void dispose() {
    disposeAiCamera();
    _minLoadTimer?.cancel();
    disposeIdleTimer();
    _audioPlayer.dispose();
    _domaPlayer.dispose();
    _domaFloatCtrl.dispose();
    _instructionCtrl.dispose();
    _tilesEnterCtrl.dispose();
    _numberDanceCtrl.dispose();
    for (final c in _slotPulseCtrlList) {
      c.dispose();
    }
    OrientationService.setLandscape();
    super.dispose();
  }

  // ── Build ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final gateNeedsLightingPrompt = widget.level == 1 && !isFaceDetected;

    final reactiveNeedsLightingPrompt =
        hasCapturedFirstFrame && !isFaceDetected && !_hideLightingCard;

    Widget gateLightingCard() => LightingPromptCard(
      onClose: () {
        setState(() => isFaceDetected = true);
        onFirstFaceDetected?.call();
        onFirstFaceDetected = null;
      },
    );

    Widget reactiveLightingCard() => LightingPromptCard(
      onClose: () => setState(() => _hideLightingCard = true),
    );

    final gameContent = Stack(
      children: [
        Positioned.fill(child: Image.asset(_bgImage, fit: BoxFit.cover)),

        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: _introPlaying ? _buildIntroLayer() : _buildGameContent(),
        ),

        if (!_introPlaying) buildDoma(context),

        if (showHowToPlay &&
            !_introPlaying &&
            !_showWinDialog &&
            _draggingNumber == null)
          Positioned.fill(child: _buildHowToPlay()),

        if (_showWinDialog) Positioned.fill(child: _buildGoodJobOverlay()),
      ],
    );

    final contentWithOverlay = reactiveNeedsLightingPrompt
        ? Stack(
            children: [
              Positioned.fill(child: gameContent),
              Positioned.fill(child: reactiveLightingCard()),
            ],
          )
        : gameContent;

    final loadingSlot = (_loadingScreenElapsed && gateNeedsLightingPrompt)
        ? gateLightingCard()
        : LoadingScreen.arctic();

    return Listener(
      onPointerDown: (_) {
        _tapTracker.recordGenericTap();
        if (!_introPlaying && !_showWinDialog) {
          resetIdleTimer();
        }
      },
      child: Scaffold(
        body: buildWithLoading(
          loadingScreen: loadingSlot,
          gameBuilder: () => gateNeedsLightingPrompt
              ? Stack(
                  children: [
                    Positioned.fill(child: gameContent),
                    Positioned.fill(child: gateLightingCard()),
                  ],
                )
              : contentWithOverlay,
        ),
      ),
    );
  }

  Widget _buildHowToPlay() {
    final start = _alignmentOf(_hintTileKey);
    final end = _alignmentOf(_hintSlotKey);

    if (start == null || end == null) return const SizedBox.shrink();

    return HowToPlayOverlay(
      handAlignment: start,
      handEndAlignment: end,
      handOffset: const Offset(0.13, 0.45),
      onDismiss: resetIdleTimer,
      previewChild: Stack(
        children: [
          Positioned.fill(child: Image.asset(_bgImage, fit: BoxFit.cover)),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: _buildGameContent(preview: true),
          ),
        ],
      ),
    );
  }

  // ── Intro ──────────────────────────────────────────────────────────────────
  Widget _buildIntroLayer() {
    return Stack(
      children: [
        Positioned(top: 25, left: 25, child: ArcticXButton()),
        Positioned(
          top: 25,
          right: 25,
          child: ArcticLevelBadge(level: widget.level),
        ),
        Positioned.fill(
          top: 48,
          child: Row(
            children: [
              // Doma
              Expanded(
                flex: 4,
                child: Center(
                  child: Image.asset(
                    _characterImage,
                    height: MediaQuery.of(context).size.height * 0.65,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) =>
                        const Text('🐧', style: TextStyle(fontSize: 60)),
                  ),
                ),
              ),
              // Dancing numbers 0–5
              Expanded(
                flex: 6,
                child: Center(
                  child: AnimatedBuilder(
                    animation: _numberDanceCtrl,
                    builder: (_, __) {
                      return Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: List.generate(6, (i) {
                          final angle =
                              _numberDance.value * ((i % 2 == 0) ? 1 : -1);
                          return Transform.rotate(
                            angle: angle,
                            child: _buildIntroNumberCard(i),
                          );
                        }),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildIntroNumberCard(int number) {
    final size = MediaQuery.of(context).size.height * 0.20;
    const words = ['ZERO', 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE'];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: size,
          height: size,
          child: Center(
            child: Image.asset(
              'assets/fonts/game_numbers/$number.png',
              width: size * 0.60,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => Text(
                '$number',
                style: TextStyle(
                  fontFamily: ArcticAppTextStyles.fredoka,
                  fontSize: size * 0.55,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
        Text(
          words[number],
          style: TextStyle(
            fontFamily: ArcticAppTextStyles.fredoka,
            fontSize: size * 0.20,
            fontWeight: FontWeight.bold,
            color: Colors.white,
            letterSpacing: 1.5,
            shadows: const [
              Shadow(
                color: Colors.black54,
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Game ───────────────────────────────────────────────────────────────────
  Widget _buildGameContent({bool preview = false}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        final w = constraints.maxWidth;

        return Column(
          children: [
            // ── HEADER ─────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 25),
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: ArcticXButton(),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ArcticLevelBadge(level: widget.level),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 40),

            // ── SLOTS ROW ──────────────────────────
            ScaleTransition(
              scale: _tilesEnter,
              child: _buildSlotsRow(w, h, preview),
            ),

            const SizedBox(height: 10),

            // ── TILES TRAY ─────────────────────────
            Expanded(
              child: Stack(
                children: [Center(child: _buildTilesTray(w, h, preview))],
              ),
            ),

            // ── PROGRESS DOTS ──────────────────────
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _buildRoundIndicator(),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSlotsRow(double w, double h, bool preview) {
    final slotSize = (w * 0.105).clamp(58.0, 90.0);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(6, (i) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: _buildSlot(i, slotSize, preview),
        );
      }),
    );
  }

  Widget _buildSlot(int slotIndex, double size, bool preview) {
    final isLocked = !preview && _slotLocked[slotIndex];
    final isWrong = !preview && _slotWrong[slotIndex];
    final isEmpty = preview || _slots[slotIndex] == null;
    final placedNumber = _slots[slotIndex];

    return DragTarget<int>(
      key: (!preview && slotIndex == _hintSlotIndex) ? _hintSlotKey : null,
      onWillAcceptWithDetails: (details) => !isLocked,
      onAcceptWithDetails: (details) {
        _onDropToSlot(slotIndex, details.data);
      },
      builder: (context, candidateData, rejectedData) {
        final isHovered = candidateData.isNotEmpty;

        return ScaleTransition(
          scale: isLocked
              ? _slotPulseList[slotIndex]
              : const AlwaysStoppedAnimation(1.0),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: isLocked
                  ? Colors.green.shade100
                  : isWrong
                  ? Colors.red.shade100
                  : isHovered
                  ? ArcticColorTheme.pictonblue.withValues(alpha: 0.3)
                  : Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isLocked
                    ? Colors.green
                    : isWrong
                    ? Colors.red
                    : isHovered
                    ? ArcticColorTheme.pictonblue
                    : Colors.blueGrey.withValues(alpha: 0.6),
                width: isLocked || isHovered ? 3.5 : 2.5,
              ),
              boxShadow: isLocked
                  ? [
                      BoxShadow(
                        color: Colors.greenAccent.withValues(alpha: 0.5),
                        blurRadius: 14,
                        spreadRadius: 2,
                      ),
                    ]
                  : [],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Slot index hint (faint, shown when empty)
                if (isEmpty && !isHovered && !preview)
                  Text(
                    '$slotIndex',
                    style: TextStyle(
                      fontFamily: ArcticAppTextStyles.fredoka,
                      fontSize: size * 0.38,
                      fontWeight: FontWeight.bold,
                      color: Colors.white.withValues(alpha: 0.25),
                    ),
                  ),

                // Placed number image
                if (!isEmpty)
                  Padding(
                    padding: EdgeInsets.all(size * 0.10),
                    child: Image.asset(
                      'assets/fonts/game_numbers/$placedNumber.png',
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Text(
                        '$placedNumber',
                        style: TextStyle(
                          fontFamily: ArcticAppTextStyles.fredoka,
                          fontSize: size * 0.45,
                          fontWeight: FontWeight.bold,
                          color: isLocked ? Colors.green : Colors.red,
                        ),
                      ),
                    ),
                  ),

                // Lock checkmark
                if (isLocked)
                  Positioned(
                    top: 3,
                    right: 3,
                    child: Icon(
                      Icons.check_circle_rounded,
                      color: Colors.green,
                      size: size * 0.28,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildTilesTray(double w, double h, bool preview) {
    final tileSize = (w * 0.108).clamp(62.0, 95.0);
    final hint = _hintNumber;

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: _tileNumbers.map((tileNumber) {
        if (tileNumber == null) {
          return SizedBox(width: tileSize, height: tileSize);
        }
        return _buildDraggableTile(
          tileNumber,
          tileSize,
          isHint: !preview && tileNumber == hint,
          preview: preview,
        );
      }).toList(),
    );
  }

  Widget _buildDraggableTile(
    int number,
    double size, {
    bool isHint = false,
    bool preview = false,
  }) {
    if (preview) return _buildTileWidget(number, size, preview: true);

    return Draggable<int>(
      key: isHint ? _hintTileKey : null,
      data: number,
      feedback: Material(
        color: Colors.transparent,
        child: _buildTileWidget(number, size, isDragging: true),
      ),
      childWhenDragging: Opacity(
        opacity: 0.35,
        child: _buildTileWidget(number, size),
      ),
      onDragStarted: () => setState(() => _draggingNumber = number),
      onDragEnd: (_) => setState(() => _draggingNumber = null),
      child: _buildTileWidget(number, size),
    );
  }

  Widget _buildTileWidget(
    int number,
    double size, {
    bool isDragging = false,
    bool preview = false,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: isDragging ? size * 1.1 : size,
      height: isDragging ? size * 1.1 : size,
      decoration: BoxDecoration(
        color: isDragging
            ? ArcticColorTheme.cadetblue
            : ArcticColorTheme.pictonblue,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: [
          BoxShadow(
            color: isDragging
                ? ArcticColorTheme.cadetblue.withValues(alpha: 0.7)
                : ArcticColorTheme.pictonblue.withValues(alpha: 0.4),
            blurRadius: isDragging ? 20 : 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: preview
          ? const SizedBox.shrink()
          : Padding(
              padding: EdgeInsets.all(size * 0.10),
              child: Image.asset(
                'assets/fonts/game_numbers/$number.png',
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Center(
                  child: Text(
                    '$number',
                    style: TextStyle(
                      fontFamily: ArcticAppTextStyles.fredoka,
                      fontSize: size * 0.45,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  // ── Progress ───────────────────────────────────────────────────────────────
  Widget _buildRoundIndicator() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(_totalRounds, (i) {
        final done = i < _currentRound;
        final current = i == _currentRound;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: current ? 24 : 10,
          height: 10,
          decoration: BoxDecoration(
            color: done
                ? ArcticColorTheme.cadetblue
                : current
                ? ArcticColorTheme.slateblue
                : ArcticColorTheme.slateblue.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(6),
          ),
        );
      }),
    );
  }

  // ── Win Overlay ────────────────────────────────────────────────────────────
  Widget _buildGoodJobOverlay() {
    return DomaGoodJobOverlay(
      characterImage: _characterImage,
      closeButtonColor: ArcticColorTheme.slateblue,
      onNext: () {
        final next = ArcticFlow.screenAfterLevel(widget.level);
        if (next != null) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => next),
          );
        } else {
          Navigator.pop(context);
        }
      },
      onRestart: () {
        Navigator.pop(context, Number012345SequenceScreen(level: widget.level));
      },
      onBack: () {
        Navigator.pop(context);
      },
    );
  }
}
