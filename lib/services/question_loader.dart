import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/question_model.dart';

class QuestionLoader {
  static const Map<String, int> _tierFiles = {
    'assets/data/questions_easy.json': 1,
    'assets/data/questions_medium.json': 2,
    'assets/data/questions_hard.json': 3,
  };

  Future<List<QuizQuestion>> loadQuestions() async {
    final List<QuizQuestion> allQuestions = [];

    for (final entry in _tierFiles.entries) {
      final String path = entry.key;
      final int expectedTier = entry.value;

      try {
        final String rawJson = await rootBundle.loadString(path);
        final dynamic decoded = json.decode(rawJson);
        if (decoded is! List) {
          debugPrint('QuestionLoader: $path JSON list değil.');
          continue;
        }

        int loadedFromFile = 0;
        for (final item in decoded) {
          if (item is! Map) continue;
          final Map<String, dynamic> mapped = item.map(
            (key, value) => MapEntry(key.toString(), value),
          );
          mapped['tier'] ??= expectedTier;
          allQuestions.add(QuizQuestion.fromJson(mapped));
          loadedFromFile++;
        }
        debugPrint('QuestionLoader: $path -> $loadedFromFile soru yüklendi.');
      } catch (e) {
        debugPrint('QuestionLoader: $path okunamadı ($e)');
      }
    }

    return allQuestions;
  }
}
