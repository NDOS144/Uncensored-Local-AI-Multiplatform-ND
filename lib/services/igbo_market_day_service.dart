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

  /// Resolves date and Igbo market-day questions using the device calendar,
  /// never by asking the small language model to perform date arithmetic.
  /// Null means this is not a recognized calendar question.
  String? answerQuestion(String question) {
    final q = question.toLowerCase().replaceAll(RegExp(r'[^a-z0-9/ -]'), ' ');
    final marketQuestion = RegExp(
      r'\b(market day|igbo calendar|igbo day|marketday|market days|eke|orie|afo|nkwo)\b',
    ).hasMatch(q);
    final timeQuestion = RegExp(
      r'\\b(what time is it|what is the time|current time|time now|tell me the time)\\b',
    ).hasMatch(q);
    if (timeQuestion) {
      final now = DateTime.now();
      final hour = now.hour.toString().padLeft(2, '0');
      final minute = now.minute.toString().padLeft(2, '0');
      return 'The time on your phone is $hour:$minute.';
    }
    final dateQuestion = RegExp(
      r'\b(date|weekday|what day|which day|day of the week|today|tomorrow|yesterday|'
      r'next week|next month|in \d+ days?|in \d+ weeks?|after \d+ days?|'
      r'after \d+ weeks?|next monday|next tuesday|next wednesday|next thursday|'
      r'next friday|next saturday|next sunday)\b',
    ).hasMatch(q);
    if (!marketQuestion && !dateQuestion) return null;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    DateTime target = today;

    if (RegExp(r'\b(tomorrow|next day)\b').hasMatch(q)) {
      target = today.add(const Duration(days: 1));
    } else if (RegExp(r'\b(yesterday)\b').hasMatch(q)) {
      target = today.subtract(const Duration(days: 1));
    }

    final relative = RegExp(r'\b(?:in|after)\s+(\d+)\s+(day|days|week|weeks)\b').firstMatch(q);
    if (relative != null) {
      final amount = int.parse(relative.group(1)!);
      final unit = relative.group(2)!;
      target = today.add(Duration(days: amount * (unit.startsWith('week') ? 7 : 1)));
    }

    if (RegExp(r'\bnext week\b').hasMatch(q)) {
      target = today.add(const Duration(days: 7));
    } else if (RegExp(r'\bnext month\b').hasMatch(q)) {
      target = DateTime(today.year, today.month + 1, today.day);
    }

    const weekdayNames = <String, int>{
      'monday': DateTime.monday, 'tuesday': DateTime.tuesday,
      'wednesday': DateTime.wednesday, 'thursday': DateTime.thursday,
      'friday': DateTime.friday, 'saturday': DateTime.saturday,
      'sunday': DateTime.sunday,
    };
    for (final entry in weekdayNames.entries) {
      if (RegExp('\\bnext \${entry.key}\\b').hasMatch(q)) {
        final delta = (entry.value - today.weekday + 7) % 7;
        target = today.add(Duration(days: delta == 0 ? 7 : delta));
        break;
      }
    }

    // Explicit numeric date: dd/mm/yyyy or dd-mm-yyyy.
    final numeric = RegExp(r'\b(\d{1,2})[/-](\d{1,2})[/-](\d{4})\b').firstMatch(q);
    if (numeric != null) {
      target = _validatedDate(
        int.parse(numeric.group(3)!),
        int.parse(numeric.group(2)!),
        int.parse(numeric.group(1)!),
      ) ?? target;
    } else {
      const monthNames = <String, int>{
        'january': 1, 'february': 2, 'march': 3, 'april': 4,
        'may': 5, 'june': 6, 'july': 7, 'august': 8,
        'september': 9, 'october': 10, 'november': 11, 'december': 12,
      };
      final monthFirst = RegExp(
        r'\b(january|february|march|april|may|june|july|august|september|october|november|december)\s+(\d{1,2})(?:st|nd|rd|th)?(?:\s+(\d{4}))?\b',
      ).firstMatch(q);
      final dayFirst = RegExp(
        r'\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(?:this\s+)?(january|february|march|april|may|june|july|august|september|october|november|december)(?:\s+(\d{4}))?\b',
      ).firstMatch(q);
      final thisMonthDay = RegExp(
        r'\b(?:on\s+)?(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?this\s+month\b',
      ).firstMatch(q);
      if (thisMonthDay != null) {
        target = _validatedDate(today.year, today.month, int.parse(thisMonthDay.group(1)!)) ?? target;
      } else if (monthFirst != null) {
        target = _validatedDate(
          int.tryParse(monthFirst.group(3)!) ?? today.year,
          monthNames[monthFirst.group(1)!]!,
          int.parse(monthFirst.group(2)!),
        ) ?? target;
      } else if (dayFirst != null) {
        target = _validatedDate(
          int.tryParse(dayFirst.group(3)!) ?? today.year,
          monthNames[dayFirst.group(2)!]!,
          int.parse(dayFirst.group(1)!),
        ) ?? target;
      }
    }

    final formatted = _formatDate(target);
    if (marketQuestion) {
      return '$formatted is \${marketDayFor(target)} in the Igbo four-day market cycle.';
    }
    return '$formatted falls on a \${_weekdayName(target.weekday)}.';
  }

  String _weekdayName(int weekday) {
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    return weekdays[weekday - 1];
  }

  DateTime? _validatedDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final date = DateTime(year, month, day);
    return date.year == year && date.month == month && date.day == day ? date : null;
  }
}
