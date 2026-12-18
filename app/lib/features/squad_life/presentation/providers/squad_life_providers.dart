import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/squad_life_data_providers.dart';
import '../../domain/entities/squad_life.dart';

/// Liga, meta, duplas, duelos, apostas e títulos de um squad, em tempo real.
final squadLifeProvider = StreamProvider.autoDispose.family<SquadLife, String>(
  (ref, squadId) => ref.watch(squadLifeRepositoryProvider).watchLife(squadId),
  retry: (_, _) => null,
);

/// O feed do squad, em tempo real (mais novo primeiro).
final squadFeedProvider = StreamProvider.autoDispose
    .family<List<FeedEvent>, String>(
      (ref, squadId) =>
          ref.watch(squadLifeRepositoryProvider).watchFeed(squadId),
      retry: (_, _) => null,
    );

/// Quem está jogando agora. Chama a Riot (pelo proxy) só quando a aba
/// Rivalidade abre ou no botão de atualizar (`ref.invalidate`): nada de
/// consultar de tempos em tempos sozinho, para não gastar o limite da chave.
final squadLiveProvider = FutureProvider.autoDispose
    .family<List<LiveGame>, String>(
      (ref, squadId) => ref.watch(squadLifeRepositoryProvider).live(squadId),
      retry: (_, _) => null,
    );

/// Retrospectiva de um mês ("2026-12") ou ano ("2026").
final wrappedProvider = FutureProvider.autoDispose
    .family<Wrapped, ({String squadId, String period})>(
      (ref, args) => ref
          .watch(squadLifeRepositoryProvider)
          .wrapped(args.squadId, args.period),
      retry: (_, _) => null,
    );
