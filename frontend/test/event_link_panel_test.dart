import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacetime/calendar_storage.dart';
import 'package:spacetime/event_link_panel.dart';
import 'package:spacetime/models.dart';

import 'gravitas_navigation_test.dart'
    show NavigationFixture, NavigationFixtureState, back, forward;

class SharingState extends CalendarState {
  SharingState() : super(Api(), storage: MemoryCalendarStorage()) {
    user = {'username': 'alex'};
  }

  int fetches = 0;

  void switchAccount() {
    user = {'username': 'jamie'};
    notifyListeners();
  }

  @override
  Future<Map<String, dynamic>> eventInviteLink(Entry entry) async {
    fetches++;
    return {
      'url': 'https://calendar.example.test/invite/example',
      'guests': <dynamic>[],
    };
  }
}

void main() {
  testWidgets(
    'Account changes hide the link and Android Forward cannot replay sharing',
    (tester) async {
      final fixture = GlobalKey<NavigationFixtureState>();
      final state = SharingState();
      addTearDown(state.dispose);
      await tester.pumpWidget(NavigationFixture(key: fixture));

      showDialog<void>(
        context: fixture.currentState!.navigator.currentContext!,
        builder:
            (_) => EventLinkPanel(
              state: state,
              entry: Entry({'id': 'event', 'kind': 'event'}),
              fetchOnOpen: true,
            ),
      );
      await tester.pumpAndSettle();
      expect(state.fetches, 1);
      expect(find.text('Copy link'), findsOneWidget);
      state.switchAccount();
      await tester.pumpAndSettle();
      expect(find.text('Copy link'), findsNothing);
      expect(
        find.text('https://calendar.example.test/invite/example'),
        findsNothing,
      );

      await forward(tester);
      expect(find.text('Event invitation link'), findsOneWidget);
      await back(tester);
      await forward(tester);
      expect(find.text('Event invitation link'), findsNothing);
      expect(state.fetches, 1);
    },
  );
}
