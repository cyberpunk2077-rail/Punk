import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

DateTime _day(int offset) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + offset);
}

/// "Yesterday", "Today", "Tomorrow", or a short date such as "19 Dec".
String journeyDayLabel(BuildContext context, DateTime d) {
  if (DateUtils.isSameDay(d, _day(0))) return context.t('today');
  if (DateUtils.isSameDay(d, _day(-1))) return context.t('yesterday');
  if (DateUtils.isSameDay(d, _day(1))) return context.t('tomorrow');
  return context.shortDate(d);
}

/// Asks which day the train left [origin]. Null when cancelled.
Future<DateTime?> pickJourneyDate(BuildContext context, {required DateTime selected, required String origin}) async {
  final days = [
    (_day(-2), 'day_before'),
    (_day(-1), 'yesterday'),
    (_day(0), 'today'),
    (_day(1), 'tomorrow'),
  ];
  const calendar = -1;
  // -1, the calendar, when the date is not one of the listed days.
  final current = days.indexWhere((d) => DateUtils.isSameDay(d.$1, selected));

  final choice = await showDialog<int>(
    context: context,
    builder: (context) {
      final cs = Theme.of(context).colorScheme;
      Widget option(int value, String title, String? sub, [IconData? icon]) => ListTile(
            visualDensity: VisualDensity.compact,
            leading: Icon(
              value == current ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              color: value == current ? cs.primary : cs.outline,
            ),
            title: Text(title),
            subtitle: sub == null ? null : Text(sub),
            trailing: icon == null ? null : Icon(icon, color: cs.primary),
            selected: value == current,
            onTap: () => Navigator.pop(context, value),
          );
      return AlertDialog(
        title: Text(context.t('which_day', {'c': origin}), textAlign: TextAlign.center),
        titleTextStyle: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (i, d) in days.indexed) option(i, context.t(d.$2), context.date(d.$1)),
              option(calendar, context.t('pick_date'), current == calendar ? context.date(selected) : null,
                  Icons.calendar_month_rounded),
            ]),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
        ],
      );
    },
  );
  if (choice == null || !context.mounted) return null;
  if (choice != calendar) return days[choice].$1;
  final first = _day(-7), last = _day(60);
  return showDatePicker(
    context: context,
    firstDate: first,
    lastDate: last,
    initialDate: selected.isBefore(first) || selected.isAfter(last) ? _day(0) : selected,
  );
}
