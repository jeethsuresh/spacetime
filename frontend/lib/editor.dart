import 'app_colours.dart';
import 'event_link_panel.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'interaction_juice.dart';
import 'models.dart';
import 'recurrence.dart';
import 'calendar_panel.dart';

class EntryEditor extends StatefulWidget {
  final CalendarState state;
  final DateTime date;
  final DateTime? initialTime;
  final Entry? entry;
  final String initialKind;
  final ValueChanged<Entry>? onSaved;
  const EntryEditor({
    super.key,
    required this.state,
    required this.date,
    this.initialTime,
    this.entry,
    this.initialKind = 'event',
    this.onSaved,
  });
  @override
  State<EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<EntryEditor>
    with SingleTickerProviderStateMixin {
  final detailsForm = GlobalKey<FormState>();
  final scheduleForm = GlobalKey<FormState>();
  final recurrenceSection = ExpansibleController();
  final linksSection = ExpansibleController();
  late final tabs = TabController(
    length: _EditorTab.values.length,
    vsync: this,
  );
  late final title = TextEditingController(text: widget.entry?.title ?? '');
  late final location = TextEditingController(
    text: widget.entry?.location ?? '',
  );
  late final notes = TextEditingController(
    text: widget.entry?.description ?? '',
  );
  late final people = TextEditingController(
    text: widget.entry?.attendees.keys.join(', ') ?? '',
  );
  late final organizers = TextEditingController(
    text: widget.entry?.organizers.join(', ') ?? '',
  );
  bool get coOrganizer =>
      widget.entry != null && widget.state.coOrganizes(widget.entry!);
  late final invitedContacts = TextEditingController(
    text: (widget.entry?.data['invitees'] as List? ?? []).join(', '),
  );
  late String inviteVisibility =
      widget.entry?.data['invite_visibility'] as String? ?? '';
  late final timezone = TextEditingController(
    text: widget.entry?.timezone ?? widget.state.timezone,
  );
  late String kind = widget.entry?.kind ?? widget.initialKind;
  late String calendarId =
      widget.entry?.calendarId ??
      widget.state.calendars
          .where(
            (c) =>
                c.id == widget.state.selectedCalendarId &&
                widget.state.canCreateIn(c),
          )
          .firstOrNull
          ?.id ??
      widget.state.calendars.where(widget.state.canCreateIn).firstOrNull?.id ??
      widget.state.selectedCalendarId;
  CalendarCollection get calendar =>
      widget.state.calendars.firstWhere((c) => c.id == calendarId);
  late bool allDay = widget.entry?.allDay ?? (kind != 'event');
  DateTime local(String key, DateTime fallback) {
    final raw = widget.entry?.data['${key}_local'] as String?;
    if (raw == null || raw.isEmpty) return fallback;
    return DateTime.parse(
      allDay && raw.length == 10
          ? '${raw}T00:00:00Z'
          : allDay && !raw.endsWith('Z')
          ? '${raw}Z'
          : raw,
    );
  }

  late DateTime start = local(
    'start',
    widget.entry?.start ??
        (allDay
            ? DateTime.utc(widget.date.year, widget.date.month, widget.date.day)
            : DateTime(
              widget.date.year,
              widget.date.month,
              widget.date.day,
              9,
            )),
  );
  late DateTime end = local(
    'end',
    widget.entry?.end ??
        (allDay
            ? DateTime.utc(widget.date.year, widget.date.month, widget.date.day)
            : DateTime(
              widget.date.year,
              widget.date.month,
              widget.date.day,
              10,
            )),
  );
  late DateTime due = local(
    'due',
    widget.entry?.due ??
        (allDay
            ? DateTime.utc(widget.date.year, widget.date.month, widget.date.day)
            : DateTime(
              widget.date.year,
              widget.date.month,
              widget.date.day,
              17,
            )),
  );
  late RepeatDraft repeat = RepeatDraft.from(
    widget.entry?.rrule ?? (kind == 'occasion' ? 'FREQ=YEARLY' : ''),
    start,
    untilDate: widget.entry?.data['until_date'] as String?,
  );
  late List<String> extra = List<String>.from(
    widget.entry?.data['rdates'] as List? ?? [],
  );
  late List<String> skipped = List<String>.from(
    widget.entry?.data['exdates'] as List? ?? [],
  );
  late int? reminderMinutes = widget.entry?.data['reminder_minutes'] as int?;
  bool saving = false, previewing = false;
  String? error;
  List<Map<String, dynamic>> preview = [];
  bool get special => kind == 'occasion';
  bool get repeating => repeat.preset != 'none';
  bool get hasInvitationLinks => kind == 'event' && calendar.kind != 'source';
  @override
  void initState() {
    super.initState();
    tabs.addListener(refreshTab);
    if (widget.entry == null && widget.initialTime != null && !allDay) {
      start = widget.initialTime!;
      end = start.add(const Duration(hours: 1));
      due = end;
    }
    if (allDay) {
      start = day(start);
      end = day(end);
      due = day(due);
    }
    if (allDay && widget.entry?.end != null) {
      end = DateTime.utc(end.year, end.month, end.day - 1);
    }
    if (day(end).isBefore(day(start))) end = start;
  }

  @override
  void dispose() {
    tabs.dispose();
    recurrenceSection.dispose();
    linksSection.dispose();
    for (final c in [
      title,
      location,
      notes,
      people,
      timezone,
      invitedContacts,
      organizers,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void refreshTab() => setState(() {});

  void changed() {
    setState(() {
      preview = [];
      error = null;
    });
  }

  DateTime wall(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day, d.hour, d.minute, d.second);
  DateTime fromWall(DateTime d) =>
      allDay
          ? DateTime.utc(d.year, d.month, d.day, d.hour, d.minute, d.second)
          : DateTime(d.year, d.month, d.day, d.hour, d.minute, d.second);
  void alignSchedule() {
    final next = repeat.align(start);
    final shift = wall(next).difference(wall(start));
    start = next;
    end = fromWall(wall(end).add(shift));
    due = fromWall(wall(due).add(shift));
    if (kind == 'todo' &&
        repeating &&
        (allDay ? !day(due).isAfter(day(start)) : !due.isAfter(start))) {
      due =
          allDay
              ? DateTime.utc(start.year, start.month, start.day + 1)
              : start.add(const Duration(hours: 1));
    }
  }

  Future<DateTime?> pick(DateTime current) async {
    final chosen = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (chosen == null || !mounted) return null;
    if (allDay) return day(chosen);
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      builder:
          (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(alwaysUse24HourFormat: widget.state.use24Hour),
            child: child!,
          ),
    );
    if (time == null) return null;
    return DateTime(
      chosen.year,
      chosen.month,
      chosen.day,
      time.hour,
      time.minute,
    );
  }

  String localStamp(DateTime d) =>
      allDay
          ? DateFormat('yyyy-MM-dd').format(d)
          : DateFormat("yyyy-MM-dd'T'HH:mm:ss").format(d);
  String stamp(DateTime d) =>
      allDay
          ? DateTime.utc(d.year, d.month, d.day).toIso8601String()
          : d.toUtc().toIso8601String();
  Map<String, dynamic> payload() {
    final names = people.text
        .split(',')
        .map((s) => s.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase())
        .where((s) => s.isNotEmpty);
    final last = allDay ? DateTime.utc(end.year, end.month, end.day + 1) : end;
    return {
      if (widget.entry != null) 'id': widget.entry!.id,
      'title': title.text.trim(),
      'calendar_id': calendarId,
      'reminder_minutes': reminderMinutes,
      'description': notes.text.trim(),
      'location': special ? '' : location.text.trim(),
      'kind': kind,
      'all_day': allDay,
      'timezone': allDay ? 'UTC' : timezone.text.trim(),
      'rrule': repeat.rule(start),
      'yearly': false,
      'until_date':
          repeat.preset != 'custom' && repeat.ending == 'date' && repeating
              ? DateFormat('yyyy-MM-dd').format(repeat.until ?? start)
              : '',
      'rdates': extra,
      'exdates': skipped,
      'completed': widget.entry?.completed ?? false,
      'attendees':
          special || calendar.kind != 'personal'
              ? <String, String>{}
              : {for (final n in names) n: 'pending'},
      'invite_visibility':
          kind == 'event' && calendar.kind != 'source' ? inviteVisibility : '',
      'invitees':
          kind == 'event' && calendar.kind != 'source'
              ? invitedContacts.text
                  .split(',')
                  .map((v) => v.trim())
                  .where((v) => v.isNotEmpty)
                  .toList()
              : <String>[],
      if (!coOrganizer && calendar.kind != 'source')
        'organizers':
            kind == 'event'
                ? organizers.text
                    .split(',')
                    .map((v) => v.trim())
                    .where((v) => v.isNotEmpty)
                    .toList()
                : <String>[],
      'version': widget.entry?.version ?? 0,
      if (kind != 'todo' || repeating) ...{
        'start': stamp(start),
        'start_local': localStamp(start),
      },
      if (kind != 'todo') ...{
        'end': stamp(last),
        'end_local': localStamp(last),
      },
      if (kind == 'todo') ...{'due': stamp(due), 'due_local': localStamp(due)},
    };
  }

  bool validate() {
    if (!detailsForm.currentState!.validate()) {
      tabs.animateTo(_EditorTab.details.index);
      return false;
    }
    if (!scheduleForm.currentState!.validate()) {
      tabs.animateTo(_EditorTab.schedule.index);
      recurrenceSection.expand();
      return false;
    }
    if (repeat.preset == 'weekly' && repeat.days.isEmpty) {
      tabs.animateTo(_EditorTab.schedule.index);
      recurrenceSection.expand();
      setState(() => error = 'Select at least one weekday.');
      return false;
    }
    if (hasInvitationLinks &&
        inviteVisibility == 'private' &&
        invitedContacts.text.trim().isEmpty) {
      tabs.animateTo(_EditorTab.guests.index);
      linksSection.expand();
      setState(
        () => error = 'Add at least one invited contact for a private link.',
      );
      return false;
    }
    alignSchedule();
    if (kind != 'todo' &&
        (allDay ? day(end).isBefore(day(start)) : !end.isAfter(start))) {
      tabs.animateTo(_EditorTab.schedule.index);
      setState(() => error = 'Choose an end after the start.');
      return false;
    }
    return true;
  }

  Future<void> save({bool share = false}) async {
    if (saving) return;
    if (!validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final saved = await widget.state.saveEntry(
        payload(),
        id: widget.entry?.id,
      );
      if (mounted) widget.onSaved?.call(saved);
      if (!mounted) return;
      if (share) {
        await showDialog<void>(
          context: context,
          builder:
              (_) => EventLinkPanel(
                state: widget.state,
                entry: saved,
                fetchOnOpen: true,
              ),
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          saving = false;
          error = e.toString();
        });
      }
    }
  }

  Future<void> previewSchedule() async {
    if (!validate()) return;
    setState(() {
      previewing = true;
      error = null;
    });
    try {
      final values = widget.state.preview(payload());
      if (mounted) {
        setState(
          () =>
              preview =
                  (values as List)
                      .map((v) => Map<String, dynamic>.from(v as Map))
                      .toList(),
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => previewing = false);
    }
  }

  Future<void> addDate(List<String> dates) async {
    final d = await pick(start);
    if (d == null || !mounted) return;
    String value;
    if (allDay) {
      value = DateFormat('yyyy-MM-dd').format(d);
    } else {
      value = localStamp(d);
    }
    setState(() {
      if (!dates.contains(value)) dates.add(value);
      preview = [];
    });
  }

  Widget dateButton(
    String label,
    DateTime date,
    void Function(DateTime) update,
  ) => OutlinedButton.icon(
    onPressed:
        saving
            ? null
            : () async {
              final d = await pick(date);
              if (d != null && mounted) {
                setState(() {
                  update(d);
                  preview = [];
                  error = null;
                });
              }
            },
    icon: const Icon(Icons.calendar_today_outlined, size: 16),
    label: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10, color: Color(0xFF788279)),
        ),
        const SizedBox(height: 5),
        Text(
          allDay
              ? DateFormat.yMMMd().format(date)
              : DateFormat(
                widget.state.use24Hour
                    ? 'MMM d, y · HH:mm'
                    : 'MMM d, y · h:mm a',
              ).format(date),
          style: const TextStyle(fontSize: 12),
        ),
      ],
    ),
  );

  static const formWidth = 672.0;

  @override
  Widget build(BuildContext context) {
    final colours = AppColours.of(context);
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: colours.scheme.surface,
          leading: IconButton(
            tooltip: 'Close editor',
            onPressed: saving ? null : () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
          title: Text(widget.entry == null ? 'New $kind' : 'Edit $kind'),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(49),
            child: Column(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: formWidth),
                  child: TabBar(
                    controller: tabs,
                    tabs: [
                      for (final tab in _EditorTab.values) Tab(text: tab.label),
                    ],
                  ),
                ),
                Divider(height: 1, color: colours.line),
              ],
            ),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Expanded(
                child: IndexedStack(
                  index: tabs.index,
                  sizing: StackFit.expand,
                  children: [
                    for (final tab in _EditorTab.values)
                      ExcludeFocus(
                        excluding: tab.index != tabs.index,
                        child: SingleChildScrollView(
                          primary: false,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: formWidth,
                              ),
                              child: switch (tab) {
                                _EditorTab.details => details(),
                                _EditorTab.schedule => schedule(),
                                _EditorTab.guests => guests(),
                              },
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: colours.scheme.surface,
                  border: Border(top: BorderSide(color: colours.line)),
                ),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: formWidth),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (error case final message?)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                message,
                                style: TextStyle(color: colours.scheme.error),
                              ),
                            ),
                          ),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.end,
                          children: [
                            if (hasInvitationLinks &&
                                inviteVisibility.isNotEmpty)
                              OutlinedButton.icon(
                                onPressed:
                                    saving ? null : () => save(share: true),
                                icon: const Icon(Icons.link),
                                label: const Text('Save & get invite link'),
                              ),
                            TextButton(
                              onPressed:
                                  saving ? null : () => Navigator.pop(context),
                              child: const Text('Cancel'),
                            ),
                            ElasticInteraction(
                              enabled: !saving,
                              builder:
                                  (context, pose) => FilledButton.icon(
                                    onPressed: saving ? null : () => save(),
                                    icon: pose.deform(
                                      Icon(
                                        saving
                                            ? Icons.hourglass_top
                                            : Icons.check,
                                      ),
                                    ),
                                    label: Text(
                                      saving
                                          ? 'Saving…'
                                          : widget.entry == null
                                          ? 'Create entry'
                                          : 'Save series',
                                    ),
                                  ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget details() => Form(
    key: detailsForm,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: title,
          autofocus:
              widget.entry == null && MediaQuery.sizeOf(context).width >= 600,
          maxLength: 200,
          decoration: const InputDecoration(
            labelText: 'Title',
            counterText: '',
          ),
          validator:
              (v) => v == null || v.trim().isEmpty ? 'Add a title.' : null,
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          key: const ValueKey('entry-calendar'),
          value: calendarId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Calendar'),
          items: [
            for (final c in widget.state.calendars.where(
              (c) =>
                  (c.id == calendarId || widget.state.canCreateIn(c)) &&
                  (widget.entry == null ||
                      c.kind != 'source' ||
                      c.id == widget.entry!.calendarId),
            ))
              DropdownMenuItem(
                value: c.id,
                enabled: widget.state.canCreateIn(c),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: collectionColor(c),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(c.name, overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
              ),
          ],
          onChanged:
              saving ||
                      coOrganizer ||
                      (widget.entry != null &&
                          widget.state.calendarFor(widget.entry!).kind ==
                              'source')
                  ? null
                  : (v) => setState(() => calendarId = v!),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final k in kinds)
              ChoiceChip(
                label: Text(
                  {
                    'event': 'Event',
                    'todo': 'Todo',
                    'occasion': 'Occasion',
                  }[k]!,
                  style: const TextStyle(fontSize: 12),
                ),
                selected: kind == k,
                onSelected:
                    saving || coOrganizer
                        ? null
                        : (_) {
                          setState(() {
                            if (kind == k) return;
                            kind = k;
                            if (special) {
                              allDay = true;
                              start = day(start);
                              end = day(end);
                              due = day(due);
                              location.clear();
                              people.clear();
                            }
                            if (kind == 'occasion') {
                              repeat = RepeatDraft.from('FREQ=YEARLY', start);
                            }
                            preview = [];
                            error = null;
                          });
                        },
              ),
          ],
        ),
        if (kind == 'event') ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: location,
            maxLength: 500,
            decoration: const InputDecoration(
              labelText: 'Location (optional)',
              prefixIcon: Icon(Icons.place_outlined, size: 19),
              counterText: '',
            ),
          ),
        ],
        const SizedBox(height: 16),
        _EditorSection(
          title: 'Notes',
          icon: Icons.notes,
          initiallyExpanded: notes.text.isNotEmpty,
          children: [
            TextFormField(
              controller: notes,
              minLines: 1,
              maxLines: 5,
              maxLength: 10000,
              decoration: const InputDecoration(
                labelText: 'A few notes (optional)',
                alignLabelWithHint: true,
                counterText: '',
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget schedule() => Form(
    key: scheduleForm,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!special)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              kind == 'todo' ? 'Use dates without times' : 'All day',
              style: const TextStyle(fontSize: 13),
            ),
            value: allDay,
            onChanged:
                saving
                    ? null
                    : (v) {
                      setState(() {
                        allDay = v;
                        if (!allDay) {
                          start = DateTime(
                            start.year,
                            start.month,
                            start.day,
                            9,
                          );
                          end = DateTime(end.year, end.month, end.day, 10);
                          due = DateTime(due.year, due.month, due.day, 17);
                        }
                        if (allDay) {
                          start = day(start);
                          end = day(end);
                          due = day(due);
                        }
                        alignSchedule();
                        preview = [];
                      });
                    },
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            if (kind != 'todo' || repeating)
              dateButton('START', start, (d) {
                final shift = wall(d).difference(wall(start));
                start = d;
                end = fromWall(wall(end).add(shift));
                due = fromWall(wall(due).add(shift));
              }),
            if (kind != 'todo')
              dateButton(allDay ? 'LAST DAY' : 'END', end, (d) => end = d),
            if (kind == 'todo') dateButton('DUE', due, (d) => due = d),
          ],
        ),
        const SizedBox(height: 16),
        if (!allDay) ...[
          _EditorSection(
            title: 'Time zone',
            icon: Icons.public,
            children: [
              TextFormField(
                controller: timezone,
                decoration: const InputDecoration(
                  labelText: 'Event time zone',
                  hintText: 'America/Toronto',
                  helperMaxLines: 2,
                  helperText:
                      'Keeps the same local hour through daylight saving changes',
                ),
                onChanged: (_) => changed(),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        _EditorSection(
          title: 'Recurrence',
          icon: Icons.event_repeat,
          controller: recurrenceSection,
          initiallyExpanded: repeating,
          children: [
            RepeatEditor(
              draft: repeat,
              start: start,
              disabled: saving,
              onChanged: () {
                setState(() {
                  alignSchedule();
                  preview = [];
                  error = null;
                });
              },
            ),
            if (repeating || extra.isNotEmpty || skipped.isNotEmpty) ...[
              const SizedBox(height: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final group in [
                    ('Extra dates', extra),
                    ('Skipped dates', skipped),
                  ])
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                group.$1,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () => addDate(group.$2),
                              icon: const Icon(Icons.add, size: 14),
                              label: const Text('Add date'),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final value in group.$2)
                              InputChip(
                                label: Text(
                                  value,
                                  style: const TextStyle(fontSize: 10),
                                ),
                                onDeleted: () {
                                  setState(() {
                                    group.$2.remove(value);
                                    preview = [];
                                  });
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: saving || previewing ? null : previewSchedule,
                icon: const Icon(Icons.event_repeat, size: 17),
                label: Text(
                  previewing ? 'Checking dates…' : 'Preview upcoming dates',
                ),
              ),
              if (preview.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColours.of(context).paper,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'UPCOMING',
                        style: TextStyle(
                          fontSize: 10,
                          letterSpacing: 1.2,
                          color: Color(0xFF788279),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 14,
                        runSpacing: 2,
                        children: [
                          for (final item in preview)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Text(
                                _previewLabel(item),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        _EditorSection(
          title: 'Remind me',
          icon: Icons.notifications_outlined,
          initiallyExpanded: reminderMinutes != null,
          children: [
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final option
                    in <int?, String>{
                      null: 'None',
                      0: allDay ? 'On the day · 9 AM' : 'At the time',
                      5: '5 min',
                      15: '15 min',
                      30: '30 min',
                      60: '1 hour',
                      1440: '1 day',
                    }.entries)
                  ChoiceChip(
                    key: ValueKey('reminder-${option.key}'),
                    label: Text(
                      option.value,
                      style: const TextStyle(fontSize: 12),
                    ),
                    selected: reminderMinutes == option.key,
                    showCheckmark: false,
                    onSelected:
                        saving
                            ? null
                            : (_) =>
                                setState(() => reminderMinutes = option.key),
                  ),
              ],
            ),
            if (reminderMinutes != null && !widget.state.notificationsEnabled)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: TextButton(
                  onPressed: () async {
                    try {
                      await widget.state.savePreferences(notifications: true);
                      if (mounted) setState(() {});
                    } catch (e) {
                      if (mounted) setState(() => error = e.toString());
                    }
                  },
                  child: const Text('Enable local notifications in Settings'),
                ),
              ),
          ],
        ),
      ],
    ),
  );

  Widget guests() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!special && calendar.kind == 'personal' && !coOrganizer) ...[
        TextFormField(
          controller: people,
          decoration: const InputDecoration(
            labelText: 'Invite people (optional)',
            helperText: 'Usernames · invites are sent when you sync.',
            hintText: 'jamie, sam',
            prefixIcon: Icon(Icons.people_outline, size: 19),
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (hasInvitationLinks && !coOrganizer) ...[
        TextFormField(
          controller: organizers,
          maxLength: 3000,
          decoration: const InputDecoration(
            labelText: 'Co-organizers (optional)',
            helperMaxLines: 3,
            helperText:
                'Comma-separated Spacetime usernames. Co-organizers can edit and share this event.',
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (hasInvitationLinks)
        _EditorSection(
          title: 'Link invitations',
          icon: Icons.link,
          controller: linksSection,
          initiallyExpanded: inviteVisibility.isNotEmpty,
          children: [
            Wrap(
              spacing: 6,
              children: [
                for (final option
                    in {
                      '': 'Off',
                      'public': 'Public',
                      'private': 'Private',
                    }.entries)
                  ChoiceChip(
                    label: Text(option.value),
                    selected: inviteVisibility == option.key,
                    onSelected:
                        saving
                            ? null
                            : (_) =>
                                setState(() => inviteVisibility = option.key),
                  ),
              ],
            ),
            if (inviteVisibility.isNotEmpty)
              Text(
                inviteVisibility == 'public'
                    ? 'Anyone with the link can RSVP without an account.'
                    : 'Guests must enter an invited contact to open the link.',
              ),
            if (inviteVisibility == 'private')
              TextFormField(
                controller: invitedContacts,
                maxLength: 10000,
                decoration: const InputDecoration(
                  labelText: 'Invited contacts',
                  hintText: 'jamie, +1 416 555 0100, sam@example.com',
                  helperMaxLines: 3,
                  helperText:
                      'Separate usernames, phones with country code, or emails with commas.',
                ),
              ),
            if (inviteVisibility.isNotEmpty)
              const Text(
                'Guests see the guest list after responding. Sign in and sync to share. Changing privacy or turning links off revokes previous links.',
              ),
          ],
        )
      else if (special || calendar.kind != 'personal' || coOrganizer)
        const Text('Guest invitations are unavailable for this entry.'),
    ],
  );
  String _previewLabel(Map<String, dynamic> item) {
    final raw =
        (item[kind == 'todo' ? 'due_local' : 'start_local'] ??
                item[kind == 'todo' ? 'due' : 'start'])
            as String?;
    if (raw == null) return 'Undated';
    final d = DateTime.parse(raw);
    return allDay
        ? DateFormat('EEE, MMM d, y').format(d)
        : '${DateFormat(widget.state.use24Hour ? 'EEE, MMM d, y · HH:mm' : 'EEE, MMM d, y · h:mm a').format(d)} · ${timezone.text}';
  }
}

enum _EditorTab {
  details('Details'),
  schedule('Schedule'),
  guests('Guests');

  const _EditorTab(this.label);
  final String label;
}

class _EditorSection extends StatelessWidget {
  const _EditorSection({
    required this.title,
    required this.icon,
    required this.children,
    this.controller,
    this.initiallyExpanded = false,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;
  final ExpansibleController? controller;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final colours = AppColours.of(context);
    final border = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: colours.line),
    );
    return ExpansionTile(
      controller: controller,
      initiallyExpanded: initiallyExpanded,
      maintainState: true,
      leading: Icon(icon, size: 20),
      title: Text(title),
      shape: border,
      collapsedShape: border,
      backgroundColor: colours.scheme.surface,
      collapsedBackgroundColor: colours.scheme.surface,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      childrenPadding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      children: children,
    );
  }
}
