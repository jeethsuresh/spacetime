import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacetime/app_colours.dart';
import 'package:spacetime/calendar_panel.dart';
import 'package:spacetime/calendar_storage.dart';
import 'package:spacetime/colour_picker.dart';
import 'package:spacetime/entry_colours.dart';
import 'package:spacetime/gravitas_navigation.dart';
import 'package:spacetime/main.dart';
import 'package:spacetime/models.dart';
import 'package:spacetime/native_platform.dart';
import 'package:spacetime/preference_storage.dart';

CalendarState fixture() =>
    CalendarState(Api(), storage: MemoryCalendarStorage())
      ..user = {'username': 'alice'};
Entry event({String calendar = 'shared', String? response}) => Entry({
  'id': 'event',
  'title': 'Review',
  'kind': 'event',
  'owner': 'bob',
  'calendar_id': calendar,
  'start': '2026-12-02T12:00:00Z',
  'end': '2026-12-02T13:00:00Z',
  if (response != null) 'attendees': {'alice': response},
});

void main() {
  setUp(() {
    nativePreferences.clear();
  });

  test('App tint persists independently of later preference changes', () async {
    final state = fixture();
    await state.savePreferences(appTint: '#7c3aed');
    await state.savePreferences(use24Hour: false);
    final restored = fixture()..loadPreferences();
    expect(restored.appTint, '#7C3AED');
    expect(restored.use24Hour, false);
    await expectLater(
      state.savePreferences(appTint: 'orange'),
      throwsA(isA<ApiException>()),
    );
    expect(state.appTint, '#7C3AED');
    await writePreference(
      state.preferenceKey,
      jsonEncode({'app_tint': '#oops', 'use_24_hour': false}),
    );
    final invalid = fixture()..loadPreferences();
    expect(invalid.appTint, defaultAppTint);
    expect(invalid.use24Hour, false);
  });

  test(
    'Shared colours and response tints resolve local and remote calendar IDs',
    () {
      final state = fixture();
      state.calendars = [
        CalendarCollection({
          'id': 'shared',
          '_remote_id': 'server-id',
          '_account': state.account,
          'kind': 'shared',
          'name': 'Team',
          'color': '#FA8000',
        }),
      ];
      final accepted = EntryColours.forEntry(
        state,
        event(response: 'accepted'),
      );
      final pending = EntryColours.forEntry(
        state,
        event(calendar: 'server-id', response: 'pending'),
      );
      final declined = EntryColours.forEntry(
        state,
        event(response: 'declined'),
      );
      expect(accepted.accent, const Color(0xFFFA8000));
      expect(pending.accent, isNot(accepted.accent));
      expect(pending.background, isNot(accepted.background));
      expect(declined.accent, const Color(0xFF6B7280));
      state.calendars = [
        CalendarCollection({
          ...state.calendars.single.data,
          '_color_override': '#1122CC',
        }),
      ];
      expect(
        EntryColours.forEntry(state, event()).accent,
        const Color(0xFF1122CC),
      );
      expect(
        EntryColours.forEntry(state, event(response: 'declined')).accent,
        declined.accent,
      );
      state.calendars = [
        CalendarCollection({
          ...state.calendars.single.data,
          '_account': 'another-account',
        }),
      ];
      expect(displayCalendar(state, event(calendar: 'server-id')), isNull);
    },
  );

  test(
    'Offline responses immediately change tints and survive restore',
    () async {
      final state = fixture();
      state.invitations = [
        Entry({...event(response: 'pending').data, '_account': state.account}),
      ];
      await state.respond(state.invitations.single, 'accepted');
      expect(
        EntryColours.forEntry(state, event(response: 'pending')).response,
        'accepted',
      );
      final restored = CalendarState(Api(), storage: state.storage);
      await restored.restore();
      expect(
        EntryColours.forEntry(restored, restored.invitations.single).response,
        'accepted',
      );
      await restored.respond(restored.invitations.single, 'declined');
      expect(
        EntryColours.forEntry(restored, restored.invitations.single).accent,
        const Color(0xFF6B7280),
      );
    },
  );

  test('Any RGB tint keeps primary buttons readable', () {
    for (final value in [
      '#FFFFFF',
      '#000000',
      '#FFFF00',
      '#7C3AED',
      '#0088FF',
    ]) {
      final theme = appTheme(tint: value);
      final primary = theme.colorScheme.primary.computeLuminance();
      expect((1.05) / (primary + .05), greaterThanOrEqualTo(4.5));
    }
  });

  test(
    'Neutral app tint choices remain neutral throughout Material controls',
    () {
      for (final value in ['#000000', '#FFFFFF', '#888888']) {
        final theme = appTheme(tint: value);
        expect(
          HSVColor.fromColor(theme.colorScheme.primary).saturation,
          lessThan(.04),
        );
        expect(
          HSVColor.fromColor(theme.colorScheme.secondary).saturation,
          lessThan(.04),
        );
      }
    },
  );

  test('Pale calendar colours retain distinct invitation shades', () {
    final state = fixture();
    for (final colour in ['#FFFFFF', '#FFFF00', '#000000']) {
      state.calendars = [
        CalendarCollection({'id': 'shared', 'color': colour}),
      ];
      final accepted = EntryColours.forEntry(
        state,
        event(response: 'accepted'),
      );
      final pending = EntryColours.forEntry(state, event(response: 'pending'));
      expect(accepted.accent, isNot(Colors.white));
      expect(pending.background, isNot(accepted.background));
      expect(
        (accepted.background.computeLuminance() + .05) /
            (accepted.foreground.computeLuminance() + .05),
        greaterThan(4.5),
      );
    }
  });

  test(
    'Owner custom colours remain shared metadata after offline restart',
    () async {
      final state = fixture();
      final calendar = CalendarCollection({
        'id': 'shared',
        '_account': state.account,
        'owner': 'alice',
        'kind': 'shared',
        'name': 'Team',
        'color': '#FA8000',
      });
      state.calendars = [calendar];
      await state.updateCalendar(calendar, 'Team', '#19C0A8');
      expect(state.calendars.single.dirty, true);
      expect(state.calendars.single.data['_color_override'], isNull);
      final restored = CalendarState(Api(), storage: state.storage);
      await restored.restore();
      expect(restored.calendars.single.color, '#19C0A8');
      expect(restored.calendars.single.dirty, true);
    },
  );

  testWidgets('Picker sliders and cancellation fit a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? chosen;
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(
          body: ColourPicker(
            value: '#376B51',
            onChanged: (value) => chosen = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('calendar-custom-colour')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(Slider).first, const Offset(70, 0));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('custom-colour-hex')))
          .controller!
          .text,
      isNot('#376B51'),
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(chosen, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Custom picker validates, previews and commits an arbitrary colour',
    (tester) async {
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: ColourPicker(
              value: '#376B51',
              onChanged: (value) => chosen = value,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('calendar-custom-colour')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('custom-colour-hex')),
        '#xyz',
      );
      await tester.tap(find.byKey(const ValueKey('apply-custom-colour')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter six hex digits, for example #7C3AED.'),
        findsOneWidget,
      );
      expect(chosen, isNull);
      await tester.enterText(
        find.byKey(const ValueKey('custom-colour-hex')),
        '#12abef',
      );
      await tester.tap(find.byKey(const ValueKey('apply-custom-colour')));
      await tester.pumpAndSettle();
      expect(chosen, '#12ABEF');
    },
  );

  testWidgets('A member can save a custom shared-calendar colour locally', (
    tester,
  ) async {
    final state = fixture();
    final calendar = CalendarCollection({
      'id': 'shared',
      '_account': state.account,
      'owner': 'bob',
      'kind': 'shared',
      'name': 'Team',
      'color': '#FA8000',
    });
    state.calendars = [calendar];
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Scaffold(body: CalendarDialog(state: state, calendar: calendar)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('calendar-custom-colour')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('custom-colour-hex')),
      '#A329D7',
    );
    await tester.tap(find.byKey(const ValueKey('apply-custom-colour')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(state.calendars.single.color, '#A329D7');
    expect(state.calendars.single.data['color'], '#FA8000');
    final restored = CalendarState(Api(), storage: state.storage);
    await restored.restore();
    expect(restored.calendars.single.color, '#A329D7');
    expect(tester.takeException(), isNull);
  });

  testWidgets('App tint updates the inherited theme without leaving Settings', (
    tester,
  ) async {
    final state = fixture()..user = null;
    await tester.pumpWidget(SpacetimeApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-custom-colour')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('custom-colour-hex')),
      '#FF8800',
    );
    await tester.tap(find.byKey(const ValueKey('apply-custom-colour')));
    await tester.pumpAndSettle();
    expect(state.appTint, '#FF8800');
    final context = tester.element(
      find.byKey(const ValueKey('settings-screen')),
    );
    expect(AppColours.of(context).tint, const Color(0xFFFF8800));
    expect(find.byKey(const ValueKey('settings-screen')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'Colour dialog Back cancels and Forward never reapplies a colour',
    (tester) async {
      final history = GravitasNavigationObserver();
      String? chosen;
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          navigatorObservers: [history],
          builder:
              (_, child) =>
                  GravitasNavigation(observer: history, child: child!),
          home: Scaffold(
            body: ColourPicker(value: '#376B51', onChanged: (v) => chosen = v),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('calendar-custom-colour')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('custom-colour-hex')),
        '#A329D7',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(chosen, isNull);
      tester.binding.channelBuffers.push(
        'cool.gravitas/navigation',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('forward'),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(chosen, isNull);
      expect(find.byType(ColourPickerDialog), findsNothing);
    },
  );
}
