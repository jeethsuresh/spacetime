import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacetime/calendar_storage.dart';
import 'package:spacetime/editor.dart';
import 'package:spacetime/models.dart';

CalendarState withSource({required bool readOnly}) =>
    CalendarState(Api(), storage: MemoryCalendarStorage())
      ..selectedCalendarId = 'source'
      ..calendars.add(
        CalendarCollection({
          'id': 'source',
          'name': 'Subscribed',
          'kind': 'source',
          'read_only': readOnly,
        }),
      );
Future<void> openEditor(WidgetTester tester, CalendarState state) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder:
            (context) => FilledButton(
              onPressed:
                  () => showDialog<void>(
                    context: context,
                    useSafeArea: false,
                    builder:
                        (_) => ListenableBuilder(
                          listenable: state,
                          builder:
                              (_, _) => EntryEditor(
                                state: state,
                                date: DateTime(2026, 10, 23),
                              ),
                        ),
                  ),
              child: const Text('Open'),
            ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> selectTab(WidgetTester tester, String name) async {
  await tester.tap(find.widgetWithText(Tab, name));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Private link entry requires contacts and saves offline', (
    tester,
  ) async {
    final state = CalendarState(Api(), storage: MemoryCalendarStorage());
    await openEditor(tester, state);
    await selectTab(tester, 'Guests');
    final save = find.text('Create entry');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(state.entries, isEmpty);
    expect(find.text('Add a title.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Dinner');
    await selectTab(tester, 'Guests');
    await tester.tap(find.text('Link invitations'));
    await tester.pumpAndSettle();
    final private = find.widgetWithText(ChoiceChip, 'Private');
    await tester.ensureVisible(private);
    await tester.tap(private);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link invitations'));
    await tester.pumpAndSettle();
    await selectTab(tester, 'Schedule');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(state.entries, isEmpty);
    expect(
      find.text('Add at least one invited contact for a private link.'),
      findsOneWidget,
    );
    final contacts = find.widgetWithText(TextField, 'Invited contacts');
    await tester.ensureVisible(contacts);
    await tester.enterText(contacts, 'Jamie, +1 416 555 0100, sam@example.com');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final entry = state.entries.single;
    expect(entry.title, 'Dinner');
    expect(entry.data['invite_visibility'], 'private');
    expect(entry.data['invitees'], [
      'Jamie',
      '+1 416 555 0100',
      'sam@example.com',
    ]);
  });

  testWidgets('Recurrence is validated when its tab and section are closed', (
    tester,
  ) async {
    final state = CalendarState(Api(), storage: MemoryCalendarStorage());
    await openEditor(tester, state);
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Class');
    await selectTab(tester, 'Schedule');
    await tester.tap(find.text('Recurrence'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Weekly'));
    await tester.pumpAndSettle();
    final interval = find.byKey(const ValueKey('interval-weekly'));
    await tester.enterText(interval, '0');
    await tester.ensureVisible(find.text('Recurrence'));
    await tester.tap(find.text('Recurrence'));
    await tester.pumpAndSettle();
    await selectTab(tester, 'Details');
    await tester.tap(find.text('Create entry'));
    await tester.pumpAndSettle();
    expect(state.entries, isEmpty);
    expect(find.text('Use 1+'), findsOneWidget);
    await tester.enterText(interval, '2');
    await selectTab(tester, 'Details');
    await tester.tap(find.text('Create entry'));
    await tester.pumpAndSettle();
    expect(state.entries.single.rrule, contains('INTERVAL=2'));
  });
  testWidgets(
    'Add event falls back from a read-only selected calendar and saves to Personal',
    (tester) async {
      final state = withSource(readOnly: true);
      await openEditor(tester, state);
      expect(tester.takeException(), isNull);
      final field = tester.widget<DropdownButtonFormField<String>>(
        find.byKey(const ValueKey('entry-calendar')),
      );
      expect(field.initialValue, 'device');
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Writable appointment',
      );
      await tester.ensureVisible(find.text('Create entry'));
      await tester.tap(find.text('Create entry'));
      await tester.pumpAndSettle();
      expect(state.entries.single.calendarId, 'device');
      expect(state.entries.single.title, 'Writable appointment');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'An editor retains its current calendar when source permissions change',
    (tester) async {
      final state = withSource(readOnly: false);
      await openEditor(tester, state);
      state.calendars =
          state.calendars
              .map(
                (c) =>
                    c.id == 'source'
                        ? CalendarCollection({...c.data, 'read_only': true})
                        : c,
              )
              .toList();
      state.notifyListeners();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byKey(const ValueKey('entry-calendar')),
            )
            .initialValue,
        'source',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );
}
