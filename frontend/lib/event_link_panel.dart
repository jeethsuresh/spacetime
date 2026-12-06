import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'models.dart';

/// Ordinary modal: Back dismisses it; Forward never repeats sync or sharing.
class EventLinkPanel extends StatefulWidget {
  final CalendarState state;
  final Entry entry;
  final bool organizer;
  final bool fetchOnOpen;
  const EventLinkPanel({
    super.key,
    required this.state,
    required this.entry,
    this.organizer = true,
    this.fetchOnOpen = false,
  });
  @override
  State<EventLinkPanel> createState() => _EventLinkPanelState();
}

class _EventLinkPanelState extends State<EventLinkPanel> {
  Map<String, dynamic>? info;
  String? error;
  bool loading = false;
  late final String binding;
  @override
  void initState() {
    super.initState();
    binding = widget.state.account;
    widget.state.addListener(accountChanged);
    if (widget.fetchOnOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) load();
      });
    }
  }

  void accountChanged() {
    if (widget.state.account != binding || !widget.state.connected) {
      setState(() {
        info = null;
        error = 'The account changed. Open the event again.';
      });
    }
  }

  @override
  void dispose() {
    widget.state.removeListener(accountChanged);
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result =
          await (widget.organizer
              ? widget.state.eventInviteLink(widget.entry)
              : widget.state.eventGuests(widget.entry));
      if (mounted) setState(() => info = result);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.organizer ? 'Event invitation link' : 'Guest list'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Sync the event to get its link and latest guest responses.',
            ),
            if (loading) const LinearProgressIndicator(),
            if (error != null) Text(error!),
            if (info != null) ...[
              if (info!['url'] != null) SelectableText(info!['url'] as String),
              const SizedBox(height: 16),
              const Text(
                'Guest responses',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              for (final guest in info!['guests'] as List? ?? [])
                Text('${guest['Name']} · ${guest['Status']}'),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      TextButton(
        onPressed: loading || widget.state.account != binding ? null : load,
        child: Text(
          widget.organizer ? 'Sync & get link' : 'Sync & show guests',
        ),
      ),
      if (info?['url'] != null)
        FilledButton(
          onPressed: () async {
            try {
              await Clipboard.setData(
                ClipboardData(text: info!['url'] as String),
              );
            } catch (_) {
              if (mounted) {
                setState(() => error = 'Select the link to copy it.');
              }
              return;
            }
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Invitation link copied')),
              );
            }
          },
          child: const Text('Copy link'),
        ),
    ],
  );
}
