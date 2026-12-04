import 'dart:async';
import 'dart:math';
import 'package:StarSight/business_layer/app_audio_lifecycle_mixin.dart';
import 'package:StarSight/games_ui_layer/arctic_numberland/game_decorate_snowy_tree.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:audioplayers/audioplayers.dart';
import '../../business_layer/arctic_progress_service.dart';
import '../../business_layer/orientation_service.dart';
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
import 'package:StarSight/business_layer/game_tap_tracker.dart';
import 'package:StarSight/games_ui_layer/ai_camera_mixin.dart';
import 'package:StarSight/business_layer/arctic_database_service.dart';
import 'package:StarSight/games_ui_layer/lighting_prompt_card.dart';

class _TagOption {
  final String id;
  final int number;
  const _TagOption({required this.id, required this.number});
}

class _RoundSpec {
  final int targetNumber;
  final List<_TagOption> shelves;
  const _RoundSpec({required this.targetNumber, required this.shelves});
}

class SnowglobeShakeGame extends StatefulWidget {
  final int level;

  const SnowglobeShakeGame({super.key, required this.level});

  @override
  State<SnowglobeShakeGame> createState() => _SnowglobeShakeGameState();
}

class _SnowglobeShakeGameState extends State<SnowglobeShakeGame>
    with
        TickerProviderStateMixin,
        DomaReactionMixin<SnowglobeShakeGame>,
        GameLoadingMixin<SnowglobeShakeGame>,
        AiCameraMixin<SnowglobeShakeGame>,
        AppAudioLifecycleMixin<SnowglobeShakeGame>,
        IdleHintMixin {
  final AudioPlayer _audioPlayer = AudioPlayer();
  final AudioPlayer _domaPlayer = AudioPlayer();

  @override
  List<AudioPlayer> get lifecyclePlayers => [_audioPlayer, _domaPlayer];

  @override
  AudioPlayer get domaPlayer => _domaPlayer;

  // ── Asset paths ──────────────────────────────────────────────────────────
  static const String _bgImage = 'assets/images/backgrounds/bg_game_arctic.png';
  static const String _characterImage =
      'assets/images/characters/doma_the_penguin.png';
  static const String _snowglobeEmptyAsset =
      'assets/images/objects/arctic/empty_snowglobe.png';
  static const String _snowballAsset =
      'assets/images/objects/arctic/snowball.png';
  static const String _tagAsset = 'assets/images/objects/arctic/tag.png';

  static const String _audioBase = 'assets/audio/arctic_numberland';
  static const String _audioIntro = '$_audioBase/snowglobe_shake_intro.wav';
  static const String _audioInstruction =
      '$_audioBase/snowglobe_shake_instuction.wav';

  static const List<Alignment> _ballPositions = [
    Alignment(-0.28, -0.55),
    Alignment(0.30, -0.53),
    Alignment(0.0, -0.68),
    Alignment(-0.45, -0.28),
    Alignment(0.45, -0.26),
    Alignment(0.0, -0.22),
    Alignment(-0.48, 0.05),
    Alignment(0.48, 0.07),
    Alignment(0.19, 0.17),
    Alignment(-0.19, 0.17),
  ];

  static const double _shakeDistanceThreshold = 26.0;
  static const List<int> _tagOptionCounts = [2, 2, 2, 2, 2];
  static const int _totalRounds = 5;

  // ── Tracking Variables ─────────────────────────────────────────────────────
  final GameTapTracker _tapTracker = GameTapTracker();
  bool _hideLightingCard = false;
  bool _loadingScreenElapsed = false;
  Timer? _minLoadTimer;

  // ── State ────────────────────────────────────────────────────────────────
  bool _introPlaying = true;
  late List<_RoundSpec> _rounds;
  int _currentRound = 0;
  int _solvedRounds = 0;
  int _shakeCount = 0;
  bool _globeFull = false;
  bool _resolving = false;
  _TagOption? _attachedTag;
  bool _showWinDialog = false;
  bool _inputEnabled = false;

  double _strokeDelta = 0;
  int _strokeSign = 0;

  late AnimationController _domaFloatCtrl;
  late AnimationController _instructionCtrl;
  late AnimationController _sceneEnterCtrl;
  late Animation<double> _sceneEnter;
  late AnimationController _wiggleCtrl;
  late Animation<double> _wiggle;

  final GlobalKey _globeDropKey = GlobalKey();

  @override
  void initState() {
    OrientationService.setLandscape();
    super.initState();
    _rounds = _buildRounds();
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

  List<_RoundSpec> _buildRounds() {
    final rng = Random();

    final targets = List.generate(10, (n) => n + 1)..shuffle(rng);
    final chosenTargets = targets.take(_totalRounds).toList();

    return List.generate(_totalRounds, (i) {
      final target = chosenTargets[i];
      final count = _tagOptionCounts[i];
      final possible = List.generate(10, (n) => n + 1)..remove(target);
      possible.shuffle(rng);
      final distractors = possible.take(count - 1).toList();
      final numbers = [target, ...distractors]..shuffle(rng);
      final shelves = List.generate(
        count,
        (idx) => _TagOption(id: 'r$i-s$idx', number: numbers[idx]),
      );
      return _RoundSpec(targetNumber: target, shelves: shelves);
    });
  }

  bool _droppedOnGlobe(Offset globalOffset) {
    final box = _globeDropKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return false;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return rect.contains(globalOffset);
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

    _sceneEnterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _sceneEnter = CurvedAnimation(
      parent: _sceneEnterCtrl,
      curve: Curves.elasticOut,
    );

    _wiggleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _wiggle = TweenSequence([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: -0.12), weight: 25),
      TweenSequenceItem(tween: Tween(begin: -0.12, end: 0.12), weight: 50),
      TweenSequenceItem(tween: Tween(begin: 0.12, end: 0.0), weight: 25),
    ]).animate(CurvedAnimation(parent: _wiggleCtrl, curve: Curves.easeInOut));
  }

  // ── Flow ─────────────────────────────────────────────────────────────────
  Future<void> _startIntroFlow() async {
    await Future.delayed(const Duration(milliseconds: 300));
    await playVoiceRestartingOnFaceLoss(_audioPlayer, _audioIntro);
    if (!mounted) return;
    setState(() => _introPlaying = false);
    _sceneEnterCtrl.forward(from: 0);
    _instructionCtrl.forward(from: 0);
    await Future.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    await playVoiceRestartingOnFaceLoss(_audioPlayer, _audioInstruction);
    if (mounted) setState(() => _inputEnabled = true);
    if (mounted) startIdleTimer();
  }

  void _onShakePanUpdate(DragUpdateDetails details) {
    if (!_inputEnabled || _globeFull || _resolving) return;
    final dx = details.delta.dx;
    if (dx.abs() < 0.5) return;
    final sign = dx > 0 ? 1 : -1;

    if (_strokeSign == 0) {
      _strokeSign = sign;
      _strokeDelta = dx.abs();
    } else if (sign == _strokeSign) {
      _strokeDelta += dx.abs();
    } else {
      if (_strokeDelta >= _shakeDistanceThreshold) {
        _registerShake();
      }
      _strokeSign = sign;
      _strokeDelta = dx.abs();
    }
  }

  void _onShakePanEnd(DragEndDetails details) {
    if (!_inputEnabled) return;
    if (!_globeFull && _strokeDelta >= _shakeDistanceThreshold) {
      _registerShake();
    }
    _strokeSign = 0;
    _strokeDelta = 0;
    startIdleTimer();
  }

  void _registerShake() {
    final target = _rounds[_currentRound].targetNumber;
    if (_shakeCount >= target || _globeFull) return;

    HapticFeedback.selectionClick();
    _wiggleCtrl.forward(from: 0);
    setState(() => _shakeCount++);
    _strokeDelta = 0;
    startIdleTimer();

    if (_shakeCount >= target) {
      HapticFeedback.mediumImpact();
      setState(() => _globeFull = true);
    }
  }

  Future<void> _advanceRound() async {
    setState(() => _solvedRounds++);

    if (_currentRound + 1 >= _totalRounds) {
      // --- AI STOP & DATABASE SAVE ---
      List<String> finalEmotions = stopAiCamera();

      ArcticDatabaseService.saveGameData(
        gameId: 'arctic_numberland_${widget.level}',
        mistakes: _tapTracker.mistakeCount,
        emotions: finalEmotions,
      ).catchError((e) {
        debugPrint("Database Error saving metrics: $e");
      });

      await ArcticProgressService.instance
          .markLevelComplete(widget.level)
          .catchError((e) {
            debugPrint("Database Error marking level complete: $e");
          });

      if (!mounted) return;
      cancelIdleTimer();
      setState(() => _showWinDialog = true);
      return;
    }

    setState(() {
      _currentRound++;
      _shakeCount = 0;
      _globeFull = false;
      _resolving = false;
      _attachedTag = null;
      _strokeDelta = 0;
      _strokeSign = 0;
    });
    _sceneEnterCtrl.forward(from: 0);
    _instructionCtrl.forward(from: 0);
    startIdleTimer();
  }

  Future<void> _onCorrectTagDroppedOnGlobe(_TagOption tag) async {
    if (_resolving) return;
    _resolving = true;
    cancelIdleTimer();

    _tapTracker.recordCorrectTap();

    HapticFeedback.mediumImpact();
    setState(() => _attachedTag = tag);
    showDomaReaction(DomaState.correct);
    await playVoiceRestartingOnFaceLoss(
      _audioPlayer,
      '$_audioBase/${_rounds[_currentRound].targetNumber}.wav',
    );
    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    await _advanceRound();
  }

  @override
  void dispose() {
    disposeAiCamera();
    disposeIdleTimer();
    _audioPlayer.dispose();
    _domaPlayer.dispose();
    _minLoadTimer?.cancel();
    _domaFloatCtrl.dispose();
    _instructionCtrl.dispose();
    _sceneEnterCtrl.dispose();
    _wiggleCtrl.dispose();
    super.dispose();
  }

  // ── Build ────────────────────────────────────────────────────────────────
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
        Positioned.fill(
          child: Image.asset(
            _bgImage,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                Container(color: const Color(0xFFDCEFFA)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: _introPlaying ? _buildIntroLayer() : _buildGameContent(),
        ),

        if (!_introPlaying) buildDoma(context),
        if (_showWinDialog) Positioned.fill(child: _buildGoodJobOverlay()),
        if (showHowToPlay &&
            !_introPlaying &&
            !_showWinDialog &&
            _inputEnabled &&
            !_resolving)
          Positioned.fill(
            child: Builder(
              builder: (context) {
                final sz = MediaQuery.of(context).size;
                final t = sz.height * 0.25;
                final tagX = 1 - (32 + t) / sz.width;
                return HowToPlayOverlay(
                  previewChild: _buildHowToPreview(_globeFull),
                  handAlignment: _globeFull
                      ? Alignment(tagX, 0)
                      : const Alignment(-0.12, 0.05),
                  handEndAlignment: _globeFull
                      ? const Alignment(0, 0)
                      : const Alignment(0.12, 0.05),
                  handOffset: const Offset(0.15, 0.46),
                  onDismiss: resetIdleTimer,
                );
              },
            ),
          ),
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
        if (_inputEnabled && !_resolving) resetIdleTimer();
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

  Widget _buildHowToPreview(bool full) {
    final sz = MediaQuery.of(context).size;
    final g = sz.height * 0.5;
    final t = sz.height * 0.25;
    return Stack(
      children: [
        Positioned.fill(child: Image.asset(_bgImage, fit: BoxFit.cover)),
        Center(
          child: Image.asset(
            _snowglobeEmptyAsset,
            width: g,
            height: g,
            fit: BoxFit.contain,
          ),
        ),
        if (full)
          Positioned(
            right: 16,
            top: 0,
            bottom: 0,
            child: Center(
              child: Image.asset(
                _tagAsset,
                width: t,
                height: t,
                fit: BoxFit.fill,
              ),
            ),
          ),
      ],
    );
  }

  // ── Intro layer ──────────────────────────────────────────────────────────
  Widget _buildIntroLayer() {
    final screenH = MediaQuery.of(context).size.height;
    return Stack(
      children: [
        Positioned(top: 25, left: 25, child: ArcticXButton()),
        Positioned(
          top: 25,
          right: 25,
          child: ArcticLevelBadge(level: widget.level),
        ),
        Center(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Expanded(
                flex: 4,
                child: AnimatedBuilder(
                  animation: _domaFloatCtrl,
                  builder: (_, child) => Transform.translate(
                    offset: Offset(
                      0,
                      Tween<double>(begin: -6, end: 6).evaluate(
                        CurvedAnimation(
                          parent: _domaFloatCtrl,
                          curve: Curves.easeInOut,
                        ),
                      ),
                    ),
                    child: child,
                  ),
                  child: Image.asset(
                    _characterImage,
                    height: screenH * 0.7,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) =>
                        const Text('🐧', style: TextStyle(fontSize: 70)),
                  ),
                ),
              ),
              Expanded(
                flex: 5,
                child: Image.asset(
                  _snowglobeEmptyAsset,
                  height: screenH * 0.5,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) =>
                      const Text('🔮', style: TextStyle(fontSize: 90)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Main game layout ─────────────────────────────────────────────────────
  Widget _buildGameContent() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;

        return Stack(
          children: [
            ScaleTransition(
              scale: _sceneEnter,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 25,
                      right: 25,
                      top: 25,
                    ),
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
                  Expanded(child: _buildGlobeArea(h)),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 15),
                    child: _buildProgressDots(),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 16,
              top: 0,
              bottom: 0,
              child: Center(child: _buildTagsColumn(h)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTagsColumn(double h) {
    final round = _rounds[_currentRound];
    final tagSize = (h * 0.25);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: round.shelves
          .map(
            (s) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: _buildTag(s, tagSize),
            ),
          )
          .toList(),
    );
  }

  Widget _buildGlobeArea(double h) {
    final size = (h * 0.65);

    return Center(
      child: AnimatedBuilder(
        animation: _wiggle,
        builder: (_, child) =>
            Transform.rotate(angle: _wiggle.value, child: child),
        child: _globeFull
            ? _buildGlobeDropTarget(size)
            : _buildShakeableGlobe(size),
      ),
    );
  }

  Widget _buildShakeableGlobe(double size) {
    return GestureDetector(
      onPanUpdate: _onShakePanUpdate,
      onPanEnd: _onShakePanEnd,
      child: _globeVisual(size),
    );
  }

  Widget _buildGlobeDropTarget(double size) {
    return DragTarget<_TagOption>(
      onWillAcceptWithDetails: (details) =>
          !_resolving &&
          details.data.number == _rounds[_currentRound].targetNumber,
      onAcceptWithDetails: (details) =>
          _onCorrectTagDroppedOnGlobe(details.data),
      builder: (context, candidateData, rejectedData) {
        final hovering = candidateData.isNotEmpty;
        return AnimatedScale(
          scale: hovering ? 1.06 : 1.0,
          duration: const Duration(milliseconds: 150),
          child: Container(key: _globeDropKey, child: _globeVisual(size)),
        );
      },
    );
  }

  Widget _globeVisual(double size) {
    return SizedBox(
      width: size,
      height: size * 1.15, // a little extra room below for the attached tag
      child: Stack(
        alignment: Alignment.topCenter,
        clipBehavior: Clip.none,
        children: [
          Image.asset(
            _snowglobeEmptyAsset,
            width: size,
            height: size,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) =>
                Text('🔮', style: TextStyle(fontSize: size * 0.6)),
          ),
          ...List.generate(_shakeCount, (i) {
            final pos = _ballPositions[i % _ballPositions.length];
            return Align(
              alignment: pos,
              child: Image.asset(
                _snowballAsset,
                width: size * 0.15,
                height: size * 0.15,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Icon(
                  Icons.circle,
                  size: size * 0.14,
                  color: ArcticColorTheme.pictonblue,
                ),
              ),
            );
          }),
          if (_attachedTag != null)
            Positioned(
              top: size * 0.70,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 300),
                curve: Curves.elasticOut,
                builder: (_, value, child) =>
                    Transform.scale(scale: value, child: child),
                child: _tagVisual(_attachedTag!, size * 0.4),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTag(_TagOption tag, double size) {
    return Draggable<_TagOption>(
      data: tag,
      maxSimultaneousDrags: _inputEnabled ? 1 : 0,
      feedback: Material(
        color: Colors.transparent,
        child: Transform.scale(scale: 1.1, child: _tagVisual(tag, size)),
      ),
      childWhenDragging: Opacity(opacity: 0.3, child: _tagVisual(tag, size)),
      onDragStarted: () {
        HapticFeedback.selectionClick();
        cancelIdleTimer();
      },
      onDraggableCanceled: (_, offset) async {
        startIdleTimer();
        if (!_droppedOnGlobe(offset)) return;

        _tapTracker.recordMistake();

        HapticFeedback.heavyImpact();
        GamesSfxPlayer.instance.play(GameSfx.bubblePop);
        showDomaReaction(DomaState.wrong);
      },
      child: _tagVisual(tag, size),
    );
  }

  Widget _tagVisual(_TagOption tag, double size) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Image.asset(
            _tagAsset,
            width: size,
            height: size,
            fit: BoxFit.fill,
            errorBuilder: (_, __, ___) => Container(
              decoration: BoxDecoration(
                color: ArcticColorTheme.cotton.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(size * 0.15),
                border: Border.all(color: Colors.white, width: 3),
              ),
            ),
          ),
          Transform.translate(
            offset: Offset(0, size * 0.05),
            child: Text(
              '${tag.number}',
              style: TextStyle(
                fontFamily: ArcticAppTextStyles.fredoka,
                fontWeight: FontWeight.bold,
                fontSize: size * 0.40,
                color: ArcticColorTheme.cotton,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Progress dots ────────────────────────────────────────────────────────
  Widget _buildProgressDots() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(_totalRounds, (i) {
        final done = i < _solvedRounds;
        final current = !_showWinDialog && i == _currentRound;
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

  // ── Win / celebration overlay ────────────────────────────────────────────
  Widget _buildGoodJobOverlay() {
    return DomaGoodJobOverlay(
      characterImage: 'assets/images/characters/doma_the_penguin.png',
      closeButtonColor: ArcticColorTheme.slateblue,
      onNext: () {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => DecorateSnowyTreeGame(level: widget.level + 1),
          ),
        );
      },
      onRestart: () {
        setState(() {
          _showWinDialog = false;
          _currentRound = 0;
          _solvedRounds = 0;
          _shakeCount = 0;
          _globeFull = false;
          _resolving = false;
          _attachedTag = null;
          _rounds = _buildRounds();
        });
        _sceneEnterCtrl.forward(from: 0);
        _instructionCtrl.forward(from: 0);
        startIdleTimer();
      },
      onBack: () {
        Navigator.pop(context);
      },
    );
  }
}
