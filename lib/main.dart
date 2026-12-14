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

  List<QuizQuestion> _questions = [];
  int _currentIndex = 0;
  int _currentLayer = 1;
  int _remainingSec = 6;
  int? _selectedOption;
  bool _isLoading = true;
  bool _isResolvingTurn = false;
  bool _stageCompleted = false;
  String? _errorText;
  String _statusBanner = 'Katman 1/9 — Hazırsan başla!';
  Timer? _timer;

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
          _errorText = 'questions_200.json içinde soru bulunamadı.';
          _isLoading = false;
        });
        return;
      }

      final shuffled = List<QuizQuestion>.from(loaded)..shuffle(_random);
      setState(() {
        _questions = shuffled;
        _currentIndex = 0;
        _currentLayer = 1;
        _stageCompleted = false;
        _statusBanner = 'Katman 1/9 — Yeni tur başladı!';
        _isLoading = false;
      });
      _startQuestionTimer();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = 'Sorular yüklenemedi: $e';
        _isLoading = false;
      });
    }
  }

  void _startQuestionTimer() {
    _timer?.cancel();
    if (_questions.isEmpty || _stageCompleted) return;

    final q = _questions[_currentIndex];
    setState(() {
      _selectedOption = null;
      _isResolvingTurn = false;
      _remainingSec = q.durationSec > 0 ? q.durationSec : 6;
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
        _handleAnswer(-1); // Süre doldu -> yanlış sayılır
      }
    });
  }

  Future<void> _playSoundSafe(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      // Ses dosyaları henüz eklenmediyse uygulamayı durdurma
    }
  }

  void _advanceToNextQuestion({bool reshuffleIfWrapped = false}) {
    if (_questions.isEmpty) return;
    final nextIndex = (_currentIndex + 1) % _questions.length;
    if (nextIndex == 0 && reshuffleIfWrapped) {
      _questions.shuffle(_random);
    }
    setState(() {
      _currentIndex = nextIndex;
    });
    _startQuestionTimer();
  }

  void _resetToStart({String message = 'Yanlış cevap! Katman 1/9\'a döndün.'}) {
    _timer?.cancel();
    if (_questions.isNotEmpty) {
      _questions.shuffle(_random);
    }
    setState(() {
      _currentLayer = 1;
      _currentIndex = 0;
      _stageCompleted = false;
      _selectedOption = null;
      _isResolvingTurn = false;
      _statusBanner = message;
    });
    _startQuestionTimer();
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
        _statusBanner = 'Reklam tamamlandı! Katman $_currentLayer/$_maxLayer korunuyor.';
      });
      _advanceToNextQuestion(reshuffleIfWrapped: true);
    } else {
      _resetToStart(
        message: 'Başa döndün! Katman 1/$_maxLayer ile yeniden başla.',
      );
    }
  }

  Future<void> _handleAnswer(int optionIndex) async {
    if (_selectedOption != null || _isResolvingTurn || _questions.isEmpty || _stageCompleted) {
      return;
    }

    // Cevap verildiği an süreyi anında durdur ve sıfırla
    _timer?.cancel();

    final q = _questions[_currentIndex];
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
          _statusBanner = 'Doğru! Katman $nextLayer/$_maxLayer';
        });

        await Future.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        _advanceToNextQuestion(reshuffleIfWrapped: true);
      } else {
        setState(() {
          _stageCompleted = true;
          _isResolvingTurn = false;
          _statusBanner = '9/9 Katman tamamlandı!';
        });
      }
    } else {
      await _playSoundSafe(_soundService.playWrongBuzz);
      if (!mounted) return;

      setState(() {
        _statusBanner = optionIndex == -1
            ? 'Süre doldu! Doğru cevap: ${q.options[q.correctIndex]}'
            : 'Yanlış! Doğru cevap: ${q.options[q.correctIndex]}';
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
              'Sonunda başbaşa kaldık!',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            const Text(
              'Yeniden oynamak ister misin?',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, color: Colors.white70),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => _resetToStart(
                message: 'Yeni tur başladı! Katman 1/$_maxLayer',
              ),
              child: const Text('Yeniden Oyna'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuizBody() {
    final q = _questions[_currentIndex];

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
      title: const Text('Katman Kaybı Riski!'),
      content: _watchingAd
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Sponsor / Reklam Alanı (En fazla 30 sn)',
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
                  'Süre bitince katmanın korunacak.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            )
          : Text(
              'Şu an Katman ${widget.currentLayer}/${widget.maxLayer} seviyesindesin. '
              'İstersen en fazla ${widget.maxAdSeconds} saniyelik reklam izleyip yerini koruyabilir ya da başa dönebilirsin.',
            ),
      actions: _watchingAd
          ? []
          : [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Başa Dön'),
              ),
              ElevatedButton(
                onPressed: _startAdCountdown,
                child: Text('${widget.maxAdSeconds} sn Reklam İzle'),
              ),
            ],
    );
  }
}
