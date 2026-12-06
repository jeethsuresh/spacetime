import 'package:flutter/material.dart';
import 'app_colours.dart';
import 'models.dart';

CalendarCollection? displayCalendar(CalendarState state, Entry entry) =>
    state.calendars
        .where(
          (c) =>
              (c.account == null || c.account == state.account) &&
              (c.id == entry.calendarId || c.remoteId == entry.calendarId),
        )
        .firstOrNull;

String? invitationResponse(CalendarState state, Entry entry) {
  final id = entry.data['_remote_id'] ?? entry.id;
  final queued =
      state.currentInvitations
          .where((e) => (e.data['_remote_id'] ?? e.id) == id)
          .firstOrNull
          ?.data['_response'];
  return queued as String? ??
      entry.data['_response'] as String? ??
      entry.attendees[state.username] ??
      (entry.data['_invitation'] == true ? 'pending' : null);
}

class EntryColours {
  final Color accent, background, foreground;
  final String? response;
  const EntryColours(
    this.accent,
    this.background,
    this.foreground,
    this.response,
  );
  factory EntryColours.forEntry(CalendarState state, Entry entry) {
    final calendar = displayCalendar(state, entry);
    final base =
        calendar == null
            ? const Color(0xFF6B7280)
            : colourFromHex(calendar.color);
    final response = invitationResponse(state, entry);
    final rejected = response == 'declined';
    final pending = response == 'pending';
    // Very pale choices still need a visible border and distinct response shades.
    final visible =
        base.computeLuminance() > .7
            ? Color.lerp(base, Colors.black, .25)!
            : base;
    final hue = rejected ? const Color(0xFF6B7280) : visible;
    return EntryColours(
      pending ? Color.lerp(hue, Colors.white, .42)! : hue,
      Color.alphaBlend(
        hue.withValues(
          alpha:
              pending
                  ? .06
                  : rejected
                  ? .08
                  : .16,
        ),
        Colors.white,
      ),
      Color.lerp(Colors.black, hue, .48)!,
      response,
    );
  }
  String get statusLabel => switch (response) {
    'pending' => 'Invitation pending',
    'accepted' => 'Accepted',
    'accepted_plus_one' => 'Going with plus one',
    'tentative' => 'Maybe',
    'declined' => 'Declined',
    _ => '',
  };
}
