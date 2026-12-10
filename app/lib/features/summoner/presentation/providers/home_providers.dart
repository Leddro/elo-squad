import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../matches/data/match_data_providers.dart';
import '../../data/summoner_data_providers.dart';
import '../../domain/entities/riot_id.dart';
import '../../domain/entities/summoner_profile.dart';
import 'summoner_profile_provider.dart';

// A home é CACHE-ONLY: abrir a tela só lê o banco do aparelho. A rede só é
// chamada quando o usuário toca em "Atualizar" (homeRefreshProvider) ou pede
// partidas mais antigas no fim da lista.

/// O perfil SALVO do dono da conta (null = nunca atualizado neste aparelho).
/// Lê o banco, sem rede, e se redesenha sozinho quando o "Atualizar" grava.
final savedProfileProvider = StreamProvider.autoDispose
    .family<SummonerProfile?, RiotId>(
      (ref, riotId) =>
          ref.watch(summonerRepositoryProvider).watchSavedProfile(riotId),
      retry: (_, _) => null,
    );

/// O botão "Atualizar" da home: busca o perfil e a primeira página de
/// partidas no proxy e grava no banco. As telas recebem o resultado pelos
/// providers de LEITURA (savedProfileProvider e matchHistoryProvider).
final homeRefreshProvider = AsyncNotifierProvider.autoDispose
    .family<HomeRefresh, void, RiotId>(HomeRefresh.new, retry: (_, _) => null);

class HomeRefresh extends AsyncNotifier<void> {
  HomeRefresh(this.riotId);

  final RiotId riotId;

  /// Ocioso ao criar: abrir a tela NÃO dispara requisição.
  @override
  FutureOr<void> build() {}

  Future<void> refresh() async {
    if (state.isLoading) return; // toque duplo
    state = const AsyncLoading();
    final result = await AsyncValue.guard(_run);
    if (ref.mounted) state = result;
  }

  Future<void> _run() async {
    final matches = ref.read(matchRepositoryProvider);
    // Com o PUUID salvo, perfil e partidas vão em PARALELO (metade da
    // espera). Sem ele (primeira vez), as partidas esperam o perfil.
    final savedPuuid = ref.read(savedProfileProvider(riotId)).value?.puuid;

    final profileFuture = ref.read(getSummonerProfileProvider)(riotId);
    final matchesFuture = savedPuuid == null
        ? null
        : matches.refresh(savedPuuid);

    // Espera as duas terminarem antes de lançar: uma falha não pode deixar
    // a outra gravando "solta" no banco depois que a tela já mostrou o erro.
    void ignore(Object _) {}
    await Future.wait([
      profileFuture.then((_) {}, onError: ignore),
      ?matchesFuture?.then((_) {}, onError: ignore),
    ]);

    final profile = await profileFuture; // relança a falha do perfil
    // A busca falhou e o repositório devolveu a cópia salva: para a home
    // isso é uma falha (ela já estava mostrando a cópia).
    if (profile.staleBecause case final failure?) throw failure;
    if (matchesFuture != null) await matchesFuture; // relança a das partidas

    // PUUID novo (primeira vez, ou mudou com a troca da chave da Riot).
    final puuid = profile.profile.puuid;
    if (puuid != savedPuuid) await matches.refresh(puuid);
  }
}
