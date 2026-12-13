class QuizQuestion {
  final String id;
  final int tier;
  final int durationSec;
  final int layerIndex;
  final String layerName;
  final String question;
  final List<String> options;
  final int correctIndex;

  QuizQuestion({
    required this.id,
    required this.tier,
    required this.durationSec,
    required this.layerIndex,
    required this.layerName,
    required this.question,
    required this.options,
    required this.correctIndex,
  });

  static int durationForTier(int tier) {
    switch (tier) {
      case 1:
        return 6;
      case 2:
        return 8;
      case 3:
        return 10;
      case 4:
      default:
        return 12;
    }
  }

  factory QuizQuestion.fromJson(Map<String, dynamic> json) {
    final int tier = json['tier'] ?? 1;
    return QuizQuestion(
      id: json['id'] ?? '',
      tier: tier,
      durationSec: json['durationSec'] ?? durationForTier(tier),
      layerIndex: json['layerIndex'] ?? 1,
      layerName: json['layerName'] ?? '',
      question: json['question'] ?? '',
      options: List<String>.from(json['options'] ?? const []),
      correctIndex: json['correctIndex'] ?? 0,
    );
  }
}
