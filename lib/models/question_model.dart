class QuizQuestion {
  final String id;
  final int tier;
  final int durationSec;
  final int layerIndex;
  final String layerName;
  final String question;
  final List<String> options;
  final int correctIndex;

  const QuizQuestion({
    required this.id,
    required this.tier,
    required this.durationSec,
    required this.layerIndex,
    required this.layerName,
    required this.question,
    required this.options,
    required this.correctIndex,
  });

  factory QuizQuestion.fromJson(Map<String, dynamic> json) {
    final tierVal = (json['tier'] as num?)?.toInt() ?? 1;
    return QuizQuestion(
      id: json['id']?.toString() ?? '',
      tier: tierVal,
      durationSec:
          (json['durationSec'] as num?)?.toInt() ?? durationForTier(tierVal),
      layerIndex: (json['layerIndex'] as num?)?.toInt() ?? 1,
      layerName: json['layerName']?.toString() ?? '',
      question: json['question']?.toString() ?? '',
      options: (json['options'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      correctIndex: (json['correctIndex'] as num?)?.toInt() ?? 0,
    );
  }

  static int durationForTier(int tier) {
    switch (tier) {
      case 1:
        return 6;
      case 2:
        return 8;
      case 3:
        return 10;
      default:
        return 8;
    }
  }
}
