/// Offline Igbo four-day market calendar.
/// Reference used by ND: 1 December 2026 is Nkwo.
class IgboMarketDayService {
  static const List<String> marketDays = ['Eke', 'Orie', 'Afo', 'Nkwo'];
  static final DateTime _anchor = DateTime(2026, 12, 1);
  static const int _anchorIndex = 3; // Nkwo

  String marketDayFor(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    final difference = day.difference(_anchor).inDays;
    final index = (difference + _anchorIndex) % 4;
    return marketDays[(index + 4) % 4];
  }

  String todayContext() {
    final now = DateTime.now();
    return 'Igbo market day today (${_formatDate(now)}): ${marketDayFor(now)}. '
        'Offline cycle order is Eke, Orie, Afo, Nkwo; reference date 1 December 2026 is Nkwo.';
  }

  String _formatDate(DateTime date) {
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    return '${weekdays[date.weekday - 1]}, ${date.day} ${months[date.month - 1]} ${date.year}';
  }

  /// Returns a deterministic local answer for common market-day questions.
  /// Null means the message should continue through the regular AI model.
  String? answerQuestion(String question) {
    final q = question.toLowerCase();
    if (!RegExp(r'\b(market day|igbo calendar|igbo day|marketday)\b').hasMatch(q)) {
      return null;
    }

    final now = DateTime.now();
    DateTime? target;
    if (RegExp(r'\b(tomorrow|next day)\b').hasMatch(q)) {
      target = now.add(const Duration(days: 1));
    } else if (RegExp(r'\b(yesterday)\b').hasMatch(q)) {
      target = now.subtract(const Duration(days: 1));
    } else if (RegExp(r'\b(today|tonight|current|now)\b').hasMatch(q)) {
      target = now;
    }

    // Accept numeric dates such as 25/12/2026 or 25-12-2026.
    final numeric = RegExp(r'\b(\d{1,2})[/-](\d{1,2})[/-](\d{4})\b').firstMatch(q);
    if (numeric != null) {
      final day = int.parse(numeric.group(1)!);
      final month = int.parse(numeric.group(2)!);
      final year = int.parse(numeric.group(3)!);
      try {
        target = DateTime(year, month, day);
        if (target.year != year || target.month != month || target.day != day) return 'That date is not valid.';
      } catch (_) {
        return 'That date is not valid.';
      }
    }

    if (target == null) {
      target = now;
    }
    final dateText = _formatDate(target);
    return 'The Igbo market day for $dateText is ${marketDayFor(target)}. '
        'The calendar works offline using the Eke, Orie, Afo, Nkwo four-day cycle.';
  }
}
