import 'dart:async';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'models/question_model.dart';
import 'services/question_loader.dart';
import 'services/sound_service.dart';

void main() {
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
        scaffoldBackgroundColor: const Color(0xFF0E0E14),
      ),
      home: const PoolChanceGameScreen(),
    );
  }
}

class PoolChanceGameScreen extends StatefulWidget {
  const PoolChanceGameScreen({super.key});

  @override
  State<PoolChanceGameScreen> createState() => _PoolChanceGameScreenState();
}

class _PoolChanceGameScreenState extends State<PoolChanceGameScreen> {
  final QuestionLoader _loader = QuestionLoader();
  final SoundService _sound = SoundService();

  VideoPlayerController? _videoController;
  List<QuizQuestion> _questions = [];
  int _currentIndex = 0;
  int _unlockedLayers = 0;
  int _secondsLeft = 6;
  Timer? _timer;
  bool _loading = true;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _initGame();
  }

  Future<void> _initGame() async {
    try {
      _questions = await _loader.loadQuestions();
    } catch (_) {
      _questions = [
        QuizQuestion(
          id: 'fallback_1',
          tier: 1,
          durationSec: 6,
          layerIndex: 1,
          layerName: 'beanie',
          question: 'Which planet is known as the Red Planet?',
          options: ['Venus', 'Mars', 'Jupiter', 'Saturn'],
          correctIndex: 1,
        ),
      ];
    }
    await _loadVideoForLayer(0);
    setState(() {
      _loading = false;
    });
    _startQuestionTimer();
  }

  Future<void> _loadVideoForLayer(int layer) async {
    final String path = layer <= 0
        ? 'assets/videos/layer_0_idle.mp4'
        : layer >= 9
            ? 'assets/videos/final_reveal.mp4'
            : 'assets/videos/layer_${layer}_strip.mp4';

    final VideoPlayerController controller = VideoPlayerController.asset(path);
    try {
      await controller.initialize();
      await controller.setLooping(true);
      await controller.play();
      final VideoPlayerController? old = _videoController;
      setState(() {
        _videoController = controller;
      });
      await old?.dispose();
    } catch (_) {
      await controller.dispose();
    }
  }

  void _startQuestionTimer() {
    _timer?.cancel();
    final QuizQuestion q = _questions[_currentIndex % _questions.length];
    setState(() {
      _secondsLeft = q.durationSec;
      _statusMessage = null;
    });

    _timer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (_secondsLeft <= 1) {
        t.cancel();
        _handleWrongAnswer('Time is up!');
      } else {
        setState(() {
          _secondsLeft -= 1;
        });
      }
    });
  }

  Future<void> _onOptionSelected(int index) async {
    _timer?.cancel();
    await _sound.playSuspense();
    await Future<void>.delayed(const Duration(milliseconds: 450));

    final QuizQuestion q = _questions[_currentIndex % _questions.length];
    if (index == q.correctIndex) {
      await _sound.playCorrectBong();
      final int nextLayer = (_unlockedLayers + 1).clamp(0, 9);
      setState(() {
        _unlockedLayers = nextLayer;
        _statusMessage = 'Correct! Layer $nextLayer/9 unlocked';
      });
      await _loadVideoForLayer(nextLayer);
      await Future<void>.delayed(const Duration(seconds: 1));
      setState(() {
        _currentIndex += 1;
      });
      _startQuestionTimer();
    } else {
      await _handleWrongAnswer('Wrong answer! Try next question.');
    }
  }

  Future<void> _handleWrongAnswer(String msg) async {
    _timer?.cancel();
    await _sound.playWrongBuzz();
    setState(() {
      _statusMessage = msg;
    });
    await Future<void>.delayed(const Duration(seconds: 1));
    setState(() {
      _currentIndex += 1;
    });
    _startQuestionTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _videoController?.dispose();
    _sound.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final QuizQuestion q = _questions[_currentIndex % _questions.length];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pool Chance'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Text(
              'Layer $_unlockedLayers/9  |  ${_secondsLeft}s',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 4,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: BorderRadius.circular(14),
                ),
                clipBehavior: Clip.antiAlias,
                child: _videoController != null &&
                        _videoController!.value.isInitialized
                    ? FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                          width: _videoController!.value.size.width,
                          height: _videoController!.value.size.height,
                          child: VideoPlayer(_videoController!),
                        ),
                      )
                    : const Center(
                        child: Text(
                          'Pool Chance Stage',
                          style: TextStyle(fontSize: 18, color: Colors.white70),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              q.question,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 6),
              Text(
                _statusMessage!,
                style: const TextStyle(color: Colors.amber),
              ),
            ],
            const SizedBox(height: 12),
            ...List<Widget>.generate(q.options.length, (int i) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ElevatedButton(
                  onPressed: () => _onOptionSelected(i),
                  child: Text(q.options[i]),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
