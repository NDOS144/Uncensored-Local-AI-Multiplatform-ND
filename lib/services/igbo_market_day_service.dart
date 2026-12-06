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

  /// Answers market-day questions deterministically from the offline cycle.
  /// Null means the message should continue through the regular AI model.
  String? answerQuestion(String question) {
    final q = question.toLowerCase().replaceAll(RegExp(r'[^a-z0-9/ -]'), ' ');
    if (!RegExp(r'\b(market day|igbo calendar|igbo day|marketday|market days)\b').hasMatch(q)) {
      return null;
    }

    final now = DateTime.now();
    DateTime target = DateTime(now.year, now.month, now.day);
    if (RegExp(r'\b(tomorrow|next day)\b').hasMatch(q)) {
      target = target.add(const Duration(days: 1));
    } else if (RegExp(r'\b(yesterday)\b').hasMatch(q)) {
      target = target.subtract(const Duration(days: 1));
    }

    // Explicit numeric date: dd/mm/yyyy or dd-mm-yyyy.
    final numeric = RegExp(r'\b(\d{1,2})[/-](\d{1,2})[/-](\d{4})\b').firstMatch(q);
    if (numeric != null) {
      final day = int.parse(numeric.group(1)!);
      final month = int.parse(numeric.group(2)!);
      final year = int.parse(numeric.group(3)!);
      target = _validatedDate(year, month, day) ?? target;
    } else {
      const monthNames = <String, int>{
        'january': 1, 'february': 2, 'march': 3, 'april': 4,
        'may': 5, 'june': 6, 'july': 7, 'august': 8,
        'september': 9, 'october': 10, 'november': 11, 'december': 12,
      };
      // Accept natural date wording such as "20th of this December",
      // "20th of this month", "20 December", and "December 20th".
      final monthFirst = RegExp(r'\b(january|february|march|april|may|june|july|august|september|october|november|december)\s+(\d{1,2})(?:st|nd|rd|th)?(?:\s+(\d{4}))?\b').firstMatch(q);
      final dayFirst = RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(?:this\s+)?(january|february|march|april|may|june|july|august|september|october|november|december)(?:\s+(\d{4}))?\b').firstMatch(q);
      final thisMonthDay = RegExp(r'\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?this\s+month\b').firstMatch(q);
      final ordinalThisMonth = RegExp(r'\b(?:on\s+)?the\s+(\d{1,2})(?:st|nd|rd|th)?\s+(?:day\s+)?of\s+this\s+month\b').firstMatch(q);
      if (thisMonthDay != null || ordinalThisMonth != null) {
        final match = thisMonthDay ?? ordinalThisMonth!;
        final day = int.parse(match.group(1)!);
        target = _validatedDate(now.year, now.month, day) ?? target;
      } else if (monthFirst != null) {
        final month = monthNames[monthFirst.group(1)!]!;
        final day = int.parse(monthFirst.group(2)!);
        final year = int.tryParse(monthFirst.group(3)!) ?? now.year;
        target = _validatedDate(year, month, day) ?? target;
      } else if (dayFirst != null) {
        final day = int.parse(dayFirst.group(1)!);
        final month = monthNames[dayFirst.group(2)!]!;
        final year = int.tryParse(dayFirst.group(3)!) ?? now.year;
        target = _validatedDate(year, month, day) ?? target;
      } else {
        // Bare day number (e.g. "what about on 7") means that day in this month.
        final dayOnly = RegExp(r'\b(?:on\s+)?(\d{1,2})(?:st|nd|rd|th)?\b').firstMatch(q);
        if (dayOnly != null && RegExp(r'\b(on|the|date)\b').hasMatch(q)) {
          final day = int.parse(dayOnly.group(1)!);
          target = _validatedDate(now.year, now.month, day) ?? target;
        }
      }
    }

    final dayName = marketDayFor(target);
    if (target.year == now.year && target.month == now.month && target.day == now.day) {
      return 'Today is $dayName.';
    }
    if (target == DateTime(now.year, now.month, now.day).add(const Duration(days: 1))) {
      return 'Tomorrow is $dayName.';
    }
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    return '${months[target.month - 1]} ${target.day} is $dayName.';
  }

  DateTime? _validatedDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final date = DateTime(year, month, day);
    return date.year == year && date.month == month && date.day == day ? date : null;
  }
}
