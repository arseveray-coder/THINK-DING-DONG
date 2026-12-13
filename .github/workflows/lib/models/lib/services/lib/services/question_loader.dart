import 'dart:convert';
import 'package:flutter/services.dart';
import '../models/question_model.dart';

class QuestionLoader {
  Future<List<QuizQuestion>> loadQuestions() async {
    final String rawJson =
        await rootBundle.loadString('assets/data/questions_200.json');
    final List<dynamic> decoded = json.decode(rawJson) as List<dynamic>;
    return decoded
        .map((item) => QuizQuestion.fromJson(item as Map<String, dynamic>))
        .toList();
  }
}
