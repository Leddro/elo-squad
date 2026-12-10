import '../domain/entities/science.dart';

/// Como ordenar a lista das Ciências. O rótulo vai no menu de ordenar.
enum ScienceSort {
  tierBest('Melhor tier primeiro'),
  tierWorst('Pior tier primeiro'),
  winRate('Maior taxa de vitória'),
  games('Mais partidas'),
  pickRate('Mais escolhidas (pick rate)'),
  banRate('Mais banidas (ban rate)');

  const ScienceSort(this.label);

  final String label;

  /// As duas ordens por tier mostram a lista em faixas ("Tier S", "Tier A"...);
  /// as outras, uma lista só, com o selo do tier em cada card.
  bool get byTier => this == tierBest || this == tierWorst;
}

/// Uma faixa da lista: o [tier] do cabeçalho (null = lista sem faixas) e as
/// Ciências dela, já na ordem.
typedef ScienceSection = ({ScienceTier? tier, List<ScienceBuild> builds});

/// Filtra e ordena as Ciências para a tela. Função PURA: recebe tudo por
/// parâmetro, então dá para testar sem tela nem providers.
///
/// - [role] null = todas as rotas; [tiers] vazio = todos os tiers.
/// - Empates mantêm a ordem da publicação (que já vem da melhor nota para a
///   pior). O `sort` do Dart não é estável, por isso o desempate pelo índice.
List<ScienceSection> arrangeSciences(
  List<ScienceBuild> builds, {
  ScienceRole? role,
  Set<ScienceTier> tiers = const {},
  ScienceSort sort = ScienceSort.tierBest,
}) {
  final shown = [
    for (final (i, b) in builds.indexed)
      if ((role == null || b.role == role) &&
          (tiers.isEmpty || tiers.contains(b.tier)))
        (i, b),
  ];

  int byTier(_Indexed x, _Indexed y) =>
      x.$2.tier.index.compareTo(y.$2.tier.index);
  // Maior primeiro; no empate, o melhor tier.
  _Compare desc(double Function(ScienceBuild) metric) => (x, y) {
    final c = metric(y.$2).compareTo(metric(x.$2));
    return c != 0 ? c : byTier(x, y);
  };

  final _Compare compare = switch (sort) {
    ScienceSort.tierBest => byTier,
    ScienceSort.tierWorst => (x, y) => byTier(y, x),
    ScienceSort.winRate => desc((b) => b.winRate),
    ScienceSort.games => desc((b) => b.games.toDouble()),
    ScienceSort.pickRate => desc((b) => b.pickRate),
    ScienceSort.banRate => desc((b) => b.banRate),
  };
  shown.sort((x, y) {
    final c = compare(x, y);
    return c != 0 ? c : x.$1.compareTo(y.$1);
  });
  final ordered = [for (final (_, b) in shown) b];

  if (!sort.byTier) {
    return ordered.isEmpty ? const [] : [(tier: null, builds: ordered)];
  }
  final sections = <ScienceSection>[];
  for (final b in ordered) {
    if (sections.isEmpty || sections.last.tier != b.tier) {
      sections.add((tier: b.tier, builds: []));
    }
    sections.last.builds.add(b);
  }
  return sections;
}

typedef _Indexed = (int, ScienceBuild);
typedef _Compare = int Function(_Indexed, _Indexed);
