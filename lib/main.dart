import 'dart:async';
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
  final QuestionLoader _loader = QuestionLoader();
  final SoundService _soundService = SoundService();

  List<QuizQuestion> _questions = [];
  int _currentIndex = 0;
  int _currentLayer = 0;
  int _remainingSec = 6;
  int? _selectedOption;
  bool _isLoading = true;
  String? _errorText;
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
      setState(() {
        _questions = loaded;
        _currentIndex = 0;
        _currentLayer = 0;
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
    final q = _questions[_currentIndex];
    setState(() {
      _selectedOption = null;
      _remainingSec = q.durationSec;
    });

    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_selectedOption != null) {
        timer.cancel();
        return;
      }
      if (_remainingSec > 1) {
        setState(() {
          _remainingSec -= 1;
        });
      } else {
        timer.cancel();
        _handleAnswer(-1); // Süre doldu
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

  Future<void> _handleAnswer(int optionIndex) async {
    if (_selectedOption != null || _questions.isEmpty) return;
    _timer?.cancel();

    final q = _questions[_currentIndex];
    final bool isCorrect = optionIndex == q.correctIndex;

    setState(() {
      _selectedOption = optionIndex;
      if (isCorrect && _currentLayer < 9) {
        _currentLayer += 1;
      }
    });

    if (isCorrect) {
      await _playSoundSafe(_soundService.playCorrectBong);
    } else {
      await _playSoundSafe(_soundService.playWrongBuzz);
    }

    await Future.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;

    final nextIndex = (_currentIndex + 1) % _questions.length;
    setState(() {
      _currentIndex = nextIndex;
    });
    _startQuestionTimer();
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
                'Layer $_currentLayer/9 | ${_remainingSec}s',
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
              : _buildQuizBody(),
    );
  }

  Widget _buildQuizBody() {
    final q = _questions[_currentIndex];
    final String feedbackText = _selectedOption == null
        ? 'Pool Chance Stage'
        : (_selectedOption == q.correctIndex
            ? 'Doğru! Katman: $_currentLayer/9'
            : 'Yanlış veya süre doldu! Doğru: ${q.options[q.correctIndex]}');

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
                feedbackText,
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
                  onTap: () => _handleAnswer(index),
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
