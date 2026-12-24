import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/formatters.dart';
import '../../../../core/presentation/run_action.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../../squads/domain/entities/squad.dart';
import '../../data/squad_life_data_providers.dart';
import '../../domain/entities/squad_life.dart';
import '../providers/squad_life_providers.dart';
import 'life_format.dart';

/// O feed do squad: o que aconteceu, com reações e comentários.
class FeedTab extends ConsumerWidget {
  const FeedTab({super.key, required this.squad, required this.uid});

  final Squad squad;
  final String? uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(squadFeedProvider(squad.id));
    return switch (feed) {
      AsyncValue(:final value?) when value.isEmpty => const _Empty(),
      AsyncValue(:final value?) => ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: value.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (_, i) =>
            FeedEventCard(squad: squad, event: value[i], uid: uid),
      ),
      AsyncValue(:final error?) => Center(
        child: Text(shortFailureMessage(error)),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(32),
      child: Text(
        'Nada por aqui ainda.\n\nSequências, pentakills, quem subiu de elo, '
        'duplas que jogaram juntas, duelos e apostas aparecem aqui. O feed é '
        'atualizado ao abrir o squad.',
        textAlign: TextAlign.center,
      ),
    ),
  );
}

class FeedEventCard extends ConsumerWidget {
  const FeedEventCard({
    super.key,
    required this.squad,
    required this.event,
    required this.uid,
  });

  final Squad squad;
  final FeedEvent event;
  final String? uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final hero = event.uids.isEmpty ? null : memberOf(squad, event.uids.first);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    NetworkAvatar(url: hero?.profileIconUrl, size: 40),
                    Positioned(
                      right: -6,
                      bottom: -6,
                      child: CircleAvatar(
                        radius: 11,
                        backgroundColor: BrandColors.navy,
                        child: Icon(
                          feedIcon(event.type),
                          size: 14,
                          color: BrandColors.gold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(event.title, style: text.titleSmall),
                      if (event.body.isNotEmpty)
                        Text(event.body, style: text.bodySmall),
                      Text(
                        formatTimeAgo(event.at, now: DateTime.now()),
                        style: text.labelSmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final reaction in Reaction.values)
                  _ReactionChip(
                    reaction: reaction,
                    count: event.reactions[reaction]?.length ?? 0,
                    mine: uid != null && event.reacted(reaction, uid!),
                    onTap: () => runAction(
                      context,
                      () => ref
                          .read(squadLifeRepositoryProvider)
                          .react(squad.id, event.id, reaction),
                    ),
                  ),
                TextButton.icon(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => CommentsSheet(squad: squad, event: event),
                  ),
                  icon: const Icon(Icons.chat_bubble_outline, size: 18),
                  label: Text(
                    event.comments.isEmpty
                        ? 'Comentar'
                        : '${event.comments.length}',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    required this.reaction,
    required this.count,
    required this.mine,
    required this.onTap,
  });

  final Reaction reaction;
  final int count;
  final bool mine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: mine ? BrandColors.gold : BrandColors.navyLight,
        ),
        color: mine ? BrandColors.goldDark.withValues(alpha: 0.35) : null,
      ),
      child: Text(
        count == 0 ? reaction.emoji : '${reaction.emoji} $count',
        semanticsLabel: '${reaction.wire} $count',
      ),
    ),
  );
}

/// Os comentários de um evento, com a caixa para escrever.
class CommentsSheet extends ConsumerStatefulWidget {
  const CommentsSheet({super.key, required this.squad, required this.event});

  final Squad squad;
  final FeedEvent event;

  @override
  ConsumerState<CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends ConsumerState<CommentsSheet> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final sent = await runAction(context, () async {
      await ref
          .read(squadLifeRepositoryProvider)
          .comment(widget.squad.id, widget.event.id, text);
      return true;
    });
    if (sent == true) _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    // O evento atualizado chega pelo feed em tempo real.
    final event =
        ref
            .watch(squadFeedProvider(widget.squad.id))
            .value
            ?.where((e) => e.id == widget.event.id)
            .firstOrNull ??
        widget.event;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(event.title, style: text.titleMedium),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: event.comments.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Seja o primeiro a comentar.'),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final c in event.comments)
                          ListTile(
                            dense: true,
                            leading: NetworkAvatar(
                              url: memberOf(
                                widget.squad,
                                c.uid,
                              )?.profileIconUrl,
                              size: 32,
                            ),
                            title: Text(memberName(widget.squad, c.uid)),
                            subtitle: Text(c.text),
                            trailing: Text(
                              formatTimeAgo(c.at, now: DateTime.now()),
                              style: text.labelSmall,
                            ),
                          ),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      maxLength: 140,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Zoar com respeito...',
                        counterText: '',
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Enviar',
                    onPressed: _send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
