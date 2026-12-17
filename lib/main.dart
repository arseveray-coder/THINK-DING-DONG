import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'models/question_model.dart';
import 'services/question_loader.dart';
import 'services/sound_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WorldPuzzleQuizApp());
}

class WorldPuzzleQuizApp extends StatelessWidget {
  const WorldPuzzleQuizApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'World Puzzle Quiz',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0E121B),
      ),
      home: const PuzzleQuizScreen(),
    );
  }
}

class PuzzleItem {
  final String title;
  final String countryHint;
  final String assetPath;
  final List<String> guessChoices;

  const PuzzleItem({
    required this.title,
    required this.countryHint,
    required this.assetPath,
    required this.guessChoices,
  });
}

class PuzzleQuizScreen extends StatefulWidget {
  const PuzzleQuizScreen({super.key});

  @override
  State<PuzzleQuizScreen> createState() => _PuzzleQuizScreenState();
}

class _PuzzleQuizScreenState extends State<PuzzleQuizScreen> {
  static const int _gridCount = 9;
  static const int _pointsPerPiece = 100;
  static const int _earlyRewardMultiplier = 10;
  static const int _earlyPenaltyMultiplier = 5;
  static const int _maxAdSeconds = 30;

  static const List<PuzzleItem> _puzzles = [
    PuzzleItem(
      title: 'Colosseum',
      countryHint: 'Italy',
      assetPath: 'assets/puzzles/colosseum.jpg',
      guessChoices: [
        'Colosseum',
        'Parthenon',
        'Taj Mahal',
        'Eiffel Tower',
      ],
    ),
  ];

  final QuestionLoader _loader = QuestionLoader();
  final SoundService _soundService = SoundService();
  final Random _random = Random();

  final Map<int, List<QuizQuestion>> _tierPools = {1: [], 2: [], 3: []};
  final Map<int, int> _tierCursors = {1: 0, 2: 0, 3: 0};

  late PuzzleItem _currentPuzzle;
  List<bool> _revealedTiles = List<bool>.filled(_gridCount, false);

  QuizQuestion? _activeQuestion;
  int _remainingSec = 6;
  int? _selectedOption;
  bool _isLoading = true;
  bool _isResolvingTurn = false;
  bool _roundCompleted = false;
  String? _errorText;
  String _statusBanner = 'Answer questions to reveal puzzle pieces!';
  Timer? _timer;

  int _totalScore = 1000;
  int _lastRoundDelta = 0;

  int get _revealedCount => _revealedTiles.where((e) => e).length;
  int get _hiddenCount => _gridCount - _revealedCount;
  int get _currentPieceScore => _revealedCount * _pointsPerPiece;

  int _tierForRevealedCount(int revealed) {
    if (revealed < 3) return 1;
    if (revealed < 6) return 2;
    return 3;
  }

  @override
  void initState() {
    super.initState();
    _currentPuzzle = _puzzles.first;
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
        _isLoading = false;
      });
      _startNewPuzzleRound(banner: 'New puzzle started! Reveal pieces or guess early.');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = 'Failed to load questions: $e';
        _isLoading = false;
      });
    }
  }

  void _startNewPuzzleRound({required String banner}) {
    _timer?.cancel();
    setState(() {
      _currentPuzzle = _puzzles[_random.nextInt(_puzzles.length)];
      _revealedTiles = List<bool>.filled(_gridCount, false);
      _roundCompleted = false;
      _selectedOption = null;
      _isResolvingTurn = false;
      _statusBanner = banner;
    });
    _pickNextQuestion();
  }

  void _pickNextQuestion() {
    final tier = _tierForRevealedCount(_revealedCount);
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
    if (q == null || _roundCompleted) return;

    final tier = _tierForRevealedCount(_revealedCount);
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
      if (_selectedOption != null || _isResolvingTurn || _roundCompleted) {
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
    } catch (_) {}
  }

  void _revealRandomPiece() {
    final hiddenIndices = <int>[];
    for (int i = 0; i < _gridCount; i++) {
      if (!_revealedTiles[i]) hiddenIndices.add(i);
    }
    if (hiddenIndices.isEmpty) return;
    final chosen = hiddenIndices[_random.nextInt(hiddenIndices.length)];
    _revealedTiles[chosen] = true;
  }

  Future<void> _handleAnswer(int optionIndex) async {
    final q = _activeQuestion;
    if (_selectedOption != null ||
        _isResolvingTurn ||
        q == null ||
        _roundCompleted) {
      return;
    }

    _timer?.cancel();
    final bool isCorrect = optionIndex == q.correctIndex;

    setState(() {
      _selectedOption = optionIndex;
      _isResolvingTurn = true;
      _remainingSec =
