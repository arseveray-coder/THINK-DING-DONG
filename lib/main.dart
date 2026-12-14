import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'models/question_model.dart';
import 'services/question_loader.dart';
import 'services/sound_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PoolChanceApp());
}

class PoolChanceApp extends StatelessWidget {
  const PoolChanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pool Chance',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF121017),
      ),
      home: const QuizStageScreen(),
    );
  }
}

class QuizStageScreen extends StatefulWidget {
  const QuizStageScreen({super.key});

  @override
  State<QuizStageScreen> createState() => _QuizStageScreenState();
}

class _QuizStageScreenState extends State<QuizStageScreen> {
  static const int _maxLayer = 9;
  static const int _maxAdSeconds = 30;

  final QuestionLoader _loader = QuestionLoader();
  final SoundService _soundService = SoundService();
  final Random _random = Random();

  final Map<int, List<QuizQuestion>> _tierPools = {1: [], 2: [], 3: []};
  final Map<int, int> _tierCursors = {1: 0, 2: 0, 3: 0};

  QuizQuestion? _activeQuestion;
  int _currentLayer = 1;
  int _remainingSec = 6;
  int? _selectedOption;
  bool _isLoading = true;
  bool _isResolvingTurn = false;
  bool _stageCompleted = false;
  String? _errorText;
  String _statusBanner = 'Layer 1/9 — Get ready!';
  Timer? _timer;

  int _tierForLayer(int layer) {
    if (layer <= 3) return 1;
    if (layer <= 6) return 2;
    return 3;
  }

  @override
  void initState() {
    super.initState();
    _initQuiz();
  }

  Future<void> _initQuiz() async {
    try {
      final loaded = await _loader.loadQuestions();
      if (!mounted) return;
      if (loaded.isEmpty) {
        setState(() {
          _errorText = 'No questions found in questions_200.json.';
          _isLoading = false;
        });
        return;
      }

      for (final t in [1, 2, 3]) {
        _tierPools[t] = loaded.where((q) => q.tier == t).toList()
          ..shuffle(_random);
        _tierCursors[t] = 0;
      }

      // Fallback if custom questions lack tier 2 or 3
      if (_tierPools[1]!.isEmpty) {
        _tierPools[1] = List<QuizQuestion>.from(loaded)..shuffle(_random);
      }
      if (_tierPools[2]!.isEmpty) {
        _tierPools[2] = List<QuizQuestion>.from(_tierPools[1]!)..shuffle(_random);
      }
      if (_tierPools[3]!.isEmpty) {
        _tierPools[3] = List<QuizQuestion>.from(_tierPools[2]!)..shuffle(_random);
      }

      setState(() {
        _currentLayer = 1;
        _stageCompleted = false;
        _statusBanner = 'Layer 1/9 — New round started!';
        _isLoading = false;
      });
      _pickNextQuestionForCurrentLayer();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = 'Failed to load questions: $e';
        _isLoading = false;
      });
    }
  }

  void _pickNextQuestionForCurrentLayer() {
    final tier = _tierForLayer(_currentLayer);
    final pool = _tierPools[tier]!;
    int cursor = _tierCursors[tier] ?? 0;

    if (cursor >= pool.length) {
      pool.shuffle(_random);
      cursor = 0;
    }

    final nextQ = pool[cursor];
    _tierCursors[tier] = cursor + 1;

    setState(() {
      _activeQuestion = nextQ;
    });
    _startQuestionTimer();
  }

  void _startQuestionTimer() {
    _timer?.cancel();
    final q = _activeQuestion;
    if (q == null || _stageCompleted) return;

    final tier = _tierForLayer(_currentLayer);
    final defaultDuration = QuizQuestion.durationForTier(tier);

    setState(() {
      _selectedOption = null;
      _isResolvingTurn = false;
      _remainingSec = q.durationSec > 0 ? q.durationSec : defaultDuration;
    });

    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_selectedOption != null || _isResolvingTurn) {
        timer.cancel();
        return;
      }
      if (_remainingSec > 1) {
        setState(() {
          _remainingSec -= 1;
        });
      } else {
        timer.cancel();
        _handleAnswer(-1);
      }
    });
  }

  Future<void> _playSoundSafe(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Do not interrupt the game if sound files are not added yet
    }
  }

  void _resetToStart({String message = 'Wrong answer! Back to Layer 1/9.'}) {
    _timer?.cancel();
    setState(() {
      _currentLayer = 1;
      _stageCompleted = false;
      _selectedOption = null;
      _isResolvingTurn = false;
      _statusBanner = message;
    });
    _pickNextQuestionForCurrentLayer();
  }

  Future<void> _showAdOrResetDialog() async {
    if (!mounted) return;

    final bool? savedByAd = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _AdRescueDialog(
        currentLayer: _currentLayer,
        maxLayer: _maxLayer,
        maxAdSeconds: _maxAdSeconds,
      ),
    );

    if (!mounted) return;

    if (savedByAd == true) {
      setState(() {
        _isResolvingTurn = false;
        _statusBanner = 'Ad complete! Layer $_currentLayer/$_maxLayer saved.';
      });
      _pickNextQuestionForCurrentLayer();
    } else {
      _resetToStart(
        message: 'Back to the start! Begin again at Layer 1/$_maxLayer.',
      );
    }
  }

  Future<void> _handleAnswer(int optionIndex) async {
    final q = _activeQuestion;
    if (_selectedOption != null || _isResolvingTurn || q == null || _stageCompleted) {
      return;
    }

    _timer?.cancel();

    final bool isCorrect = optionIndex == q.correctIndex;

    setState(() {
      _selectedOption = optionIndex;
      _isResolvingTurn = true;
      _remainingSec = 0;
    });

    if (isCorrect) {
      await _playSoundSafe(_soundService.playCorrectBong);
      if (!mounted) return;

      if (_currentLayer < _maxLayer) {
        final nextLayer = _currentLayer + 1;
        setState(() {
          _currentLayer = nextLayer;
          _statusBanner = 'Correct! Layer $nextLayer/$_maxLayer';
        });

        await Future.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        _pickNextQuestionForCurrentLayer();
      } else {
        setState(() {
          _stageCompleted = true;
          _isResolvingTurn = false;
          _statusBanner = 'Layer 9/9 completed!';
        });
      }
    } else {
      await _playSoundSafe(_soundService.playWrongBuzz);
      if (!mounted) return;

      setState(() {
        _statusBanner = optionIndex == -1
            ? "Time's up! Correct answer: ${q.options[q.correctIndex]}"
            : 'Wrong! Correct answer: ${q.options[q.correctIndex]}';
      });

      await Future.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      await _showAdOrResetDialog();
    }
  }

  Color _optionColor(int index, QuizQuestion q) {
    if (_selectedOption == null) {
      return const Color(0xFF1F1B29);
    }
    if (index == q.correctIndex) {
      return const Color(0xFF1E5631);
    }
    if (index == _selectedOption && index != q.correctIndex) {
      return const Color(0xFF6B1D28);
    }
    return const Color(0xFF1A1622);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _soundService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Pool Chance'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                'Layer $_currentLayer/$_maxLayer | ${_remainingSec}s',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorText != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_errorText!, textAlign: TextAlign.center),
                  ),
                )
              : _stageCompleted
                  ? _buildVictoryBody()
                  : _buildQuizBody(),
    );
  }

  Widget _buildVictoryBody() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text(
              'Finally alone!',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            const Text(
              'Would you like to play again?',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, color: Colors.white70),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => _resetToStart(
                message: 'New round started! Layer 1/$_maxLayer',
              ),
              child: const Text('Play Again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuizBody() {
    final q = _activeQuestion!;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Expanded(
            flex: 5,
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(16),
              child: Text(
                _statusBanner,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              q.question,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            flex: 5,
            child: ListView.separated(
              itemCount: q.options.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: _isResolvingTurn ? null : () => _handleAnswer(index),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                    decoration: BoxDecoration(
                      color: _optionColor(index, q),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Text(
                      q.options[index],
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _AdRescueDialog extends StatefulWidget {
  final int currentLayer;
  final int maxLayer;
  final int maxAdSeconds;

  const _AdRescueDialog({
    required this.currentLayer,
    required this.maxLayer,
    required this.maxAdSeconds,
  });

  @override
  State<_AdRescueDialog> createState() => _AdRescueDialogState();
}

class _AdRescueDialogState extends State<_AdRescueDialog> {
  bool _watchingAd = false;
  late int _secondsLeft;
  Timer? _adTimer;

  @override
  void initState() {
    super.initState();
    _secondsLeft = widget.maxAdSeconds;
  }

  void _startAdCountdown() {
    setState(() {
      _watchingAd = true;
      _secondsLeft = widget.maxAdSeconds;
    });

    _adTimer?.cancel();
    _adTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_secondsLeft > 1) {
        setState(() {
          _secondsLeft -= 1;
        });
      } else {
        timer.cancel();
        Navigator.of(context).pop(true);
      }
    });
  }

  @override
  void dispose() {
    _adTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1A1622),
      title: const Text('Layer at Risk!'),
      content: _watchingAd
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Sponsor / Ad Break (Up to 30s)',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                Text(
                  '${_secondsLeft}s',
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Your layer will be saved when the timer ends.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            )
          : Text(
              'You are at Layer ${widget.currentLayer}/${widget.maxLayer}. '
              'Watch an ad up to ${widget.maxAdSeconds}s to keep your spot or start over.',
            ),
      actions: _watchingAd
          ? []
          : [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Start Over'),
              ),
              ElevatedButton(
                onPressed: _startAdCountdown,
                child: Text('Watch Ad (up to ${widget.maxAdSeconds}s)'),
              ),
            ],
    );
  }
}
