import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'models/question_model.dart';
import 'services/question_loader.dart';
import 'services/sound_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ThinkDingDongApp());
}

class ThinkDingDongApp extends StatelessWidget {
  const ThinkDingDongApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'THINK DING DONG',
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
  final List<String> aliases;

  const PuzzleItem({
    required this.title,
    required this.countryHint,
    required this.assetPath,
    this.aliases = const [],
  });

  factory PuzzleItem.fromJson(Map<String, dynamic> json) {
    final rawAliases = json['aliases'];
    final parsedAliases = rawAliases is List
        ? rawAliases.map((e) => e.toString()).toList()
        : <String>[];

    return PuzzleItem(
      title: (json['title'] ?? '').toString().trim(),
      countryHint: (json['countryHint'] ?? '').toString().trim(),
      assetPath: (json['assetPath'] ?? '').toString().trim(),
      aliases: parsedAliases,
    );
  }
}

class PuzzleQuizScreen extends StatefulWidget {
  const PuzzleQuizScreen({super.key});

  @override
  State<PuzzleQuizScreen> createState() => _PuzzleQuizScreenState();
}

class _PuzzleQuizScreenState extends State<PuzzleQuizScreen> {
  static const int _gridCount = 16;
  static const int _gridColumns = 4;
  static const int _pointsPerPiece = 100;
  static const int _earlyRewardMultiplier = 6;
  static const int _earlyPenaltyMultiplier = 3;
  static const int _maxAdSeconds = 5;

  final QuestionLoader _loader = QuestionLoader();
  final SoundService _soundService = SoundService();
  final Random _random = Random();
  final Stopwatch _roundStopwatch = Stopwatch();

  final Map<int, List<QuizQuestion>> _tierPools = {1: [], 2: [], 3: []};
  final Map<int, int> _tierCursors = {1: 0, 2: 0, 3: 0};

  List<PuzzleItem> _puzzles = [];
  late PuzzleItem _currentPuzzle;
  List<bool> _revealedTiles = List<bool>.filled(_gridCount, false);

  QuizQuestion? _activeQuestion;
  int _remainingSec = 20;
  int? _selectedOption;
  bool _isLoading = true;
  bool _isResolvingTurn = false;
  bool _roundCompleted = false;
  bool _isBoardTransitioning = false;
  String? _errorText;
  String _statusBanner = 'Answer questions to reveal puzzle pieces!';
  Timer? _timer;

  int _totalScore = 1000;
  int _bestScore = 1000;
  int? _fastestSolveSec;
  int _lastRoundDelta = 0;

  int get _revealedCount => _revealedTiles.where((e) => e).length;
  int get _hiddenCount => _gridCount - _revealedCount;
  int get _currentPieceScore => _revealedCount * _pointsPerPiece;

  int _tierForRevealedCount(int revealed) {
    if (revealed < 6) return 1;
    if (revealed < 11) return 2;
    return 3;
  }

  int _durationForTier(int tier) {
    if (tier == 1) return 20;
    if (tier == 2) return 30;
    return 40;
  }

  @override
  void initState() {
    super.initState();
    _initQuiz();
  }

  Future<File> _recordsFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/think_ding_dong_records.json');
  }

  Future<void> _loadLocalRecords() async {
    if (kIsWeb) return;
    try {
      final file = await _recordsFile();
      if (!await file.exists()) {
        _bestScore = _totalScore;
        return;
      }
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final savedBest = decoded['bestScore'];
        final savedFastest = decoded['fastestSolveSec'];
        if (savedBest is int && savedBest > _bestScore) {
          _bestScore = savedBest;
        }
        if (savedFastest is int && savedFastest > 0) {
          _fastestSolveSec = savedFastest;
        }
      }
    } catch (_) {}
  }

  Future<void> _saveLocalRecords() async {
    if (kIsWeb) return;
    try {
      final file = await _recordsFile();
      await file.writeAsString(
        jsonEncode({
          'bestScore': _bestScore,
          'fastestSolveSec': _fastestSolveSec,
        }),
      );
    } catch (_) {}
  }

  Future<void> _updateRecordsOnRoundWin() async {
    bool changed = false;

    if (_totalScore > _bestScore) {
      _bestScore = _totalScore;
      changed = true;
    }

    _roundStopwatch.stop();
    final elapsedSec = max(1, _roundStopwatch.elapsed.inSeconds);
    if (_fastestSolveSec == null || elapsedSec < _fastestSolveSec!) {
      _fastestSolveSec = elapsedSec;
      changed = true;
    }

    if (changed) {
      await _saveLocalRecords();
    }
  }

  Future<List<PuzzleItem>> _loadPuzzles() async {
    final rawJson = await rootBundle.loadString('assets/data/puzzles.json');
    final decoded = jsonDecode(rawJson);
    if (decoded is! List) return [];

    final List<PuzzleItem> items = [];
    for (final entry in decoded.cast<dynamic>()) {
      if (entry is Map) {
        final mapped = entry.map(
          (key, value) => MapEntry(key.toString(), value),
        );
        final item = PuzzleItem.fromJson(mapped);
        if (item.title.isNotEmpty && item.assetPath.isNotEmpty) {
          items.add(item);
        }
      }
    }
    return items;
  }

  Future<void> _initQuiz() async {
    try {
      await _loadLocalRecords();

      final results = await Future.wait([
        _loader.loadQuestions(),
        _loadPuzzles(),
      ]);
      if (!mounted) return;

      final loadedQuestions = results[0] as List<QuizQuestion>;
      final loadedPuzzles = results[1] as List<PuzzleItem>;

      if (loadedQuestions.isEmpty) {
        setState(() {
          _errorText = 'No questions found in Easy/Medium/Hard JSON files.';
          _isLoading = false;
        });
        return;
      }

      if (loadedPuzzles.isEmpty) {
        setState(() {
          _errorText = 'No puzzles found in assets/data/puzzles.json.';
          _isLoading = false;
        });
        return;
      }

      for (final t in [1, 2, 3]) {
        _tierPools[t] = loadedQuestions.where((q) => q.tier == t).toList()
          ..shuffle(_random);
        _tierCursors[t] = 0;
      }

      if (_tierPools[1]!.isEmpty) {
        _tierPools[1] = List<QuizQuestion>.from(loadedQuestions)
          ..shuffle(_random);
      }
      if (_tierPools[2]!.isEmpty) {
        _tierPools[2] = List<QuizQuestion>.from(_tierPools[1]!)
          ..shuffle(_random);
      }
      if (_tierPools[3]!.isEmpty) {
        _tierPools[3] = List<QuizQuestion>.from(_tierPools[2]!)
          ..shuffle(_random);
      }

      _puzzles = loadedPuzzles..shuffle(_random);
      _currentPuzzle = _puzzles.first;

      setState(() {
        _isLoading = false;
      });
      _startNewPuzzleRound(
        banner: 'New puzzle started! Reveal pieces or guess early.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = 'Failed to load game data: $e';
        _isLoading = false;
      });
    }
  }

  PuzzleItem _pickNextPuzzle() {
    if (_puzzles.length <= 1) return _puzzles.first;
    PuzzleItem candidate = _puzzles[_random.nextInt(_puzzles.length)];
    int guard = 0;
    while (candidate.assetPath == _currentPuzzle.assetPath && guard < 8) {
      candidate = _puzzles[_random.nextInt(_puzzles.length)];
      guard++;
    }
    return candidate;
  }

  Future<void> _startNewPuzzleRound({required String banner}) async {
    _timer?.cancel();
    _roundStopwatch
      ..reset()
      ..start();

    setState(() {
      _isBoardTransitioning = true;
      _revealedTiles = List<bool>.filled(_gridCount, false);
      _roundCompleted = false;
      _selectedOption = null;
      _isResolvingTurn = false;
      _statusBanner = banner;
    });

    await Future.delayed(const Duration(milliseconds: 50));
    if (!mounted) return;

    final nextPuzzle = _pickNextPuzzle();
    try {
      await precacheImage(AssetImage(nextPuzzle.assetPath), context);
    } catch (_) {}
    if (!mounted) return;

    setState(() {
      _currentPuzzle = nextPuzzle;
      _isBoardTransitioning = false;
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
    final targetDuration = _durationForTier(tier);

    setState(() {
      _selectedOption = null;
      _isResolvingTurn = false;
      _remainingSec = targetDuration;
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
      _remainingSec = 0;
    });

    if (isCorrect) {
      _revealRandomPiece();

      if (_hiddenCount == 0) {
        final earned = _gridCount * _pointsPerPiece;
        _totalScore += earned;
        await _updateRecordsOnRoundWin();
        await _playSoundSafe(_soundService.playWinFanfare);
        if (!mounted) return;
        setState(() {
          _lastRoundDelta = earned;
          _roundCompleted = true;
          _isResolvingTurn = false;
          _statusBanner = '$_gridCount/$_gridCount Pieces Revealed! +$earned pts';
        });
      } else {
        await _playSoundSafe(_soundService.playCorrectBong);
        if (!mounted) return;
        setState(() {
          _statusBanner =
              'Correct! Piece $_revealedCount/$_gridCount revealed (+$_pointsPerPiece pts)';
        });
        await Future.delayed(const Duration(milliseconds: 550));
        if (!mounted) return;
        _pickNextQuestion();
      }
    } else {
      await _playSoundSafe(_soundService.playWrongBuzz);
      if (!mounted) return;

      setState(() {
        _statusBanner = optionIndex == -1
            ? "Time's up! Answer: ${q.options[q.correctIndex]}"
            : 'Wrong! Answer: ${q.options[q.correctIndex]}';
      });

      await Future.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      await _showAdOrResetDialog();
    }
  }

  Future<void> _showAdOrResetDialog() async {
    if (!mounted) return;

    final bool? savedByAd = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _AdRescueDialog(
        revealedCount: _revealedCount,
        totalPieces: _gridCount,
        maxAdSeconds: _maxAdSeconds,
      ),
    );

    if (!mounted) return;

    if (savedByAd == true) {
      setState(() {
        _isResolvingTurn = false;
        _statusBanner =
            'Saved! Continue from $_revealedCount/$_gridCount pieces.';
      });
      _pickNextQuestion();
    } else {
      _startNewPuzzleRound(
        banner: 'Round reset! Start revealing pieces again.',
      );
    }
  }

  String _normalizeText(String text) {
    return text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  }

  bool _isMatchingGuess(String input, PuzzleItem puzzle) {
    final normalizedInput = _normalizeText(input);
    if (normalizedInput.isEmpty) return false;

    final candidates = <String>[puzzle.title, ...puzzle.aliases];
    return candidates.any((c) => _normalizeText(c) == normalizedInput);
  }

  Future<void> _openEarlyGuessDialog() async {
    if (_roundCompleted || _hiddenCount == 0) return;
    _timer?.cancel();
    _roundStopwatch.stop();

    final int hidden = _hiddenCount;
    final int potentialBonus =
        _currentPieceScore + (hidden * _pointsPerPiece * _earlyRewardMultiplier);
    final int potentialPenalty =
        hidden * _pointsPerPiece * _earlyPenaltyMultiplier;

    final TextEditingController guessController = TextEditingController();

    final String? typedGuess = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF171D2B),
          title: const Text('Type Your Early Guess!'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Revealed: $_revealedCount/$_gridCount | Hidden: $hidden\n'
                '• Correct guess: +$potentialBonus pts (${_earlyRewardMultiplier}x bonus)\n'
                '• Wrong guess: -$potentialPenalty pts (${_earlyPenaltyMultiplier}x penalty)',
                style: const TextStyle(fontSize: 13, color: Colors.white70),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: guessController,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  hintText: 'Enter landmark or place name...',
                  filled: true,
                  fillColor: const Color(0xFF232C42),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onSubmitted: (value) => Navigator.of(context).pop(value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(null),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.amber.shade700,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.of(context).pop(guessController.text),
              child: const Text(
                'Submit Guess',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    guessController.dispose();

    if (!mounted) return;

    if (typedGuess == null) {
      _roundStopwatch.start();
      _startQuestionTimer();
      return;
    }

    final cleanGuess = typedGuess.trim();
    if (cleanGuess.isEmpty) {
      _roundStopwatch.start();
      _startQuestionTimer();
      return;
    }

    if (_isMatchingGuess(cleanGuess, _currentPuzzle)) {
      _totalScore += potentialBonus;
      await _updateRecordsOnRoundWin();
      await _playSoundSafe(_soundService.playWinFanfare);
      if (!mounted) return;
      setState(() {
        _revealedTiles = List<bool>.filled(_gridCount, true);
        _lastRoundDelta = potentialBonus;
        _roundCompleted = true;
        _isResolvingTurn = false;
        _statusBanner =
            'BRILLIANT! ${_currentPuzzle.title} (+$potentialBonus pts)';
      });
    } else {
      await _playSoundSafe(_soundService.playWrongBuzz);
      if (!mounted) return;
      final int updatedScore = max(0, _totalScore - potentialPenalty);
      setState(() {
        _totalScore = updatedScore;
        _lastRoundDelta = -potentialPenalty;
        _statusBanner =
            'Wrong guess ($cleanGuess)! -$potentialPenalty pts penalty.';
      });
      _startNewPuzzleRound(
        banner: 'Wrong guess! -$potentialPenalty pts. New round started.',
      );
    }
  }

  void _openTop10Dialog() {
    final leaderboard = [
      {'name': 'Elena_TR', 'score': 24800},
      {'name': 'MarcoPolo', 'score': 19500},
      {'name': 'AtlasHunter', 'score': 15200},
      {'name': 'Sofia_IT', 'score': 11400},
      {'name': 'NomadKing', 'score': 8900},
      {'name': 'Kaan_34', 'score': 6400},
      {'name': 'LunaTravel', 'score': 4200},
      {'name': 'GeoMaster', 'score': 2600},
      {'name': 'YOU (Best)', 'score': _bestScore, 'isPlayer': true},
      {'name': 'Rookie_01', 'score': 500},
    ];

    leaderboard.sort((a, b) => (b['score'] as int).compareTo(a['score'] as int));
    final top10 = leaderboard.take(10).toList();

    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF171D2B),
        title: const Row(
          children: [
            Icon(Icons.emoji_events, color: Colors.amber),
            SizedBox(width: 8),
            Text('Top 10 Leaderboard'),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(top10.length, (i) {
              final entry = top10[i];
              final isPlayer = entry['isPlayer'] == true;
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: isPlayer
                      ? const Color(0xFF1E4D3B)
                      : const Color(0xFF1E2536),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '#${i + 1}  ${entry['name']}',
                      style: TextStyle(
                        fontWeight:
                            isPlayer ? FontWeight.bold : FontWeight.normal,
                        color: isPlayer ? Colors.amberAccent : Colors.white,
                      ),
                    ),
                    Text(
                      '${entry['score']} pts',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Color _optionColor(int index, QuizQuestion q) {
    if (_selectedOption == null) {
      return const Color(0xFF151D2F);
    }
    if (index == q.correctIndex) {
      return const Color(0xFF1B6B3A);
    }
    if (index == _selectedOption && index != q.correctIndex) {
      return const Color(0xFF8A1F2D);
    }
    return const Color(0xFF121826);
  }

  Color _optionBorderColor(int index, QuizQuestion q) {
    if (_selectedOption != null && index == q.correctIndex) {
      return Colors.greenAccent;
    }
    if (_selectedOption != null &&
        index == _selectedOption &&
        index != q.correctIndex) {
      return Colors.redAccent;
    }
    return Colors.amber.withOpacity(0.45);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _roundStopwatch.stop();
    _soundService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF0E121B),
              Color(0xFF182035),
              Color(0xFF362814),
            ],
            stops: [0.0, 0.48, 1.0],
          ),
        ),
        child: SafeArea(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _errorText != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(_errorText!, textAlign: TextAlign.center),
                      ),
                    )
                  : _buildMainScreen(),
        ),
      ),
    );
  }

  Widget _buildMainScreen() {
    final q = _activeQuestion!;
    const labels = ['A', 'B', 'C', 'D'];
    final fastLabel = _fastestSolveSec == null ? '--' : '${_fastestSolveSec}s';

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF1C2438),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.stars, color: Colors.amber, size: 18),
                    const SizedBox(width: 5),
                    Text(
                      '$_totalScore',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _remainingSec <= 5
                      ? const Color(0xFF7A1C24)
                      : const Color(0xFF1C2438),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${_remainingSec}s',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.amber.shade700,
                  foregroundColor: Colors.black,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: _roundCompleted ? null : _openEarlyGuessDialog,
                icon: const Icon(Icons.lightbulb, size: 17),
                label: const Text(
                  'Guess',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                onPressed: _openTop10Dialog,
                icon: const Icon(Icons.emoji_events, color: Colors.amber),
                tooltip: 'Top 10',
              ),
            ],
          ),
          const SizedBox(height: 11),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF151C2B),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.withOpacity(0.22)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.workspace_premium,
                        color: Colors.amber, size: 15),
                    const SizedBox(width: 5),
                    Text(
                      'Best: $_bestScore',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    const Icon(Icons.bolt, color: Colors.amberAccent, size: 15),
                    const SizedBox(width: 4),
                    Text(
                      'Fast: $fastLabel',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.amberAccent,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            flex: 5,
            child: Center(
              child: AspectRatio(
                aspectRatio: 1.0,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: Colors.amber.withOpacity(0.5),
                      width: 2,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black54,
                        blurRadius: 10,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: _buildPuzzleBoard(),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF161D2E),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white10),
            ),
            child: Text(
              _statusBanner,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.amberAccent,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Flexible(
            flex: 4,
            fit: FlexFit.loose,
            child: _roundCompleted
                ? _buildRoundCompleteCard()
                : SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: double.infinity,
                          constraints: const BoxConstraints(minHeight: 58),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF151C2C),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.amber.withOpacity(0.35),
                            ),
                          ),
                          child: Text(
                            q.question,
                            textAlign: TextAlign.center,
                            maxLines: 5,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.bold,
                              height: 1.25,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: _buildBellOptionButton(0, labels[0], q),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildBellOptionButton(1, labels[1], q),
                            ),
                          ],
                        ),
                        const SizedBox(height: 13),
                        Row(
                          children: [
                            Expanded(
                              child: _buildBellOptionButton(2, labels[2], q),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildBellOptionButton(3, labels[3], q),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildPuzzleBoard() {
    return Stack(
      fit: StackFit.expand,
      children: [
        _isBoardTransitioning
            ? Container(color: const Color(0xFF1A2236))
            : Image.asset(
                _currentPuzzle.assetPath,
                key: ValueKey(_currentPuzzle.assetPath),
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) {
                  return Container(
                    color: const Color(0xFF231829),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      'Asset Error:\n${_currentPuzzle.assetPath}\n$error',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _gridColumns,
          ),
          itemCount: _gridCount,
          itemBuilder: (context, index) {
            final isOpen = !_isBoardTransitioning && _revealedTiles[index];
            return AnimatedContainer(
              duration: (_isBoardTransitioning || !isOpen)
                  ? Duration.zero
                  : const Duration(milliseconds: 300),
              decoration: BoxDecoration(
                color: isOpen ? Colors.transparent : const Color(0xFF1A2236),
                border: Border.all(
                  color: Colors.white.withOpacity(isOpen ? 0.15 : 0.25),
                  width: 0.8,
                ),
              ),
              child: isOpen
                  ? const SizedBox.shrink()
                  : Center(
                      child: Text(
                        '${index + 1}',
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.35),
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildBellOptionButton(int index, String label, QuizQuestion q) {
    final bool isLongOption = q.options[index].length > 26;
    final Color fillColor = _optionColor(index, q);
    final Color borderColor = _optionBorderColor(index, q);

    return Material(
      color: fillColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor, width: 1.4),
      ),
      child: InkWell(
        onTap: _isResolvingTurn ? null : () => _handleAnswer(index),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          constraints: const BoxConstraints(minHeight: 58, maxHeight: 76),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          child: Row(
            children: [
              SizedBox(
                width: 44,
                height: 48,
                child: CustomPaint(
                  painter: _BellBadgePainter(
                    fillColor: const Color(0xFFF4B400),
                    strokeColor: const Color(0xFF3A2600),
                  ),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        label,
                        style: const TextStyle(
                          color: Color(0xFF11151E),
                          fontWeight: FontWeight.w900,
                          fontSize: 16,
                          height: 1.0,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  q.options[index],
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: isLongOption ? 12.2 : 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.18,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRoundCompleteCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF162235),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.amber.withOpacity(0.5)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '${_currentPuzzle.title} (${_currentPuzzle.countryHint})',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            _lastRoundDelta >= 0
                ? 'Round Gain: +$_lastRoundDelta pts'
                : 'Round Penalty: $_lastRoundDelta pts',
            style: const TextStyle(fontSize: 15, color: Colors.amberAccent),
          ),
          const SizedBox(height: 14),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.amber.shade700,
              foregroundColor: Colors.black,
            ),
            onPressed: () => _startNewPuzzleRound(
              banner: 'New round started! Reveal pieces or guess early.',
            ),
            child: const Text(
              'Next Puzzle',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}

class _BellBadgePainter extends CustomPainter {
  final Color fillColor;
  final Color strokeColor;

  const _BellBadgePainter({
    required this.fillColor,
    required this.strokeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;

    final Paint fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;

    final Paint strokePaint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeJoin = StrokeJoin.round;

    canvas.drawCircle(
      Offset(w * 0.5, h * 0.14),
      w * 0.08,
      fillPaint,
    );

    final Path bell = Path()
      ..moveTo(w * 0.5, h * 0.18)
      ..cubicTo(w * 0.25, h * 0.20, w * 0.20, h * 0.48, w * 0.10, h * 0.72)
      ..lineTo(w * 0.90, h * 0.72)
      ..cubicTo(w * 0.80, h * 0.48, w * 0.75, h * 0.20, w * 0.5, h * 0.18)
      ..close();

    canvas.drawPath(bell, fillPaint);
    canvas.drawPath(bell, strokePaint);

    canvas.drawCircle(
      Offset(w * 0.5, h * 0.84),
      w * 0.09,
      fillPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _BellBadgePainter oldDelegate) {
    return oldDelegate.fillColor != fillColor ||
        oldDelegate.strokeColor != strokeColor;
  }
}

class _AdRescueDialog extends StatefulWidget {
  final int revealedCount;
  final int totalPieces;
  final int maxAdSeconds;

  const _AdRescueDialog({
    required this.revealedCount,
    required this.totalPieces,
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
      backgroundColor: const Color(0xFF171D2B),
      title: const Text('Puzzle Progress at Risk!'),
      content: _watchingAd
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Sponsor / Ad Break (Up to 5s)',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 16),
                Text(
                  '${_secondsLeft}s',
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Your revealed pieces will be saved when the timer ends.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            )
          : Text(
              'You revealed ${widget.revealedCount}/${widget.totalPieces} pieces. '
              'Watch an ad up to ${widget.maxAdSeconds}s to keep your pieces or start over.',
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
