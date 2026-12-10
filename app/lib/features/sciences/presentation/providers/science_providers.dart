import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../squads/data/squad_data_providers.dart' show firestoreProvider;
import '../../data/repositories/science_repository_impl.dart';
import '../../domain/entities/science.dart';
import '../../domain/repositories/science_repository.dart';
import '../science_sorting.dart';

final scienceRepositoryProvider = Provider<ScienceRepository>(
  (ref) => ScienceRepositoryImpl(ref.watch(firestoreProvider)),
);

/// As Ciências publicadas, em tempo real.
final sciencesProvider = StreamProvider.autoDispose<SciencesBoard?>(
  (ref) => ref.watch(scienceRepositoryProvider).watchCurrent(),
  retry: (_, _) => null,
);

/// Filtro de rota da tela (null = todas).
final scienceRoleFilterProvider =
    NotifierProvider.autoDispose<ScienceRoleFilter, ScienceRole?>(
      ScienceRoleFilter.new,
    );

class ScienceRoleFilter extends Notifier<ScienceRole?> {
  @override
  ScienceRole? build() => null;

  void select(ScienceRole? role) => state = role;
}

/// Ordem da lista, escolhida no botão "Ordenar e filtrar".
final scienceSortProvider =
    NotifierProvider.autoDispose<ScienceSortChoice, ScienceSort>(
      ScienceSortChoice.new,
    );

class ScienceSortChoice extends Notifier<ScienceSort> {
  @override
  ScienceSort build() => ScienceSort.tierBest;

  void select(ScienceSort sort) => state = sort;
}

/// Tiers mostrados (vazio = todos).
final scienceTierFilterProvider =
    NotifierProvider.autoDispose<ScienceTierFilter, Set<ScienceTier>>(
      ScienceTierFilter.new,
    );

class ScienceTierFilter extends Notifier<Set<ScienceTier>> {
  @override
  Set<ScienceTier> build() => const {};

  /// Liga ou desliga um tier. Conjunto novo a cada mudança: o Riverpod só
  /// avisa a tela quando o estado é OUTRO objeto.
  void toggle(ScienceTier tier) => state = state.contains(tier)
      ? ({...state}..remove(tier))
      : {...state, tier};

  void clear() => state = const {};
}
