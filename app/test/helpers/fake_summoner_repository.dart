import 'dart:async';

import 'package:elo_squad/features/summoner/domain/entities/profile_result.dart';
import 'package:elo_squad/features/summoner/domain/entities/riot_id.dart';
import 'package:elo_squad/features/summoner/domain/entities/summoner_profile.dart';
import 'package:elo_squad/features/summoner/domain/repositories/summoner_repository.dart';

import 'profiles.dart';

/// Devolve o mesmo perfil para qualquer Riot ID (a home mostra o do dono).
///
/// [saved] é a cópia "no aparelho" (por padrão, já existe uma). Cada
/// [getProfile] conta uma chamada à rede e, como o repositório real, grava a
/// cópia e avisa quem observa.
class FakeSummonerRepository implements SummonerRepository {
  FakeSummonerRepository({bool hasSaved = true})
    : saved = hasSaved ? makeProfile() : null;

  SummonerProfile? saved;
  final _changes = StreamController<SummonerProfile?>.broadcast();

  /// O que a "rede" responde. O teste pode trocar (falha, demora).
  Future<ProfileResult> Function() onGetProfile = () async =>
      ProfileResult(profile: makeProfile());
  int getProfileCalls = 0;

  @override
  Future<ProfileResult> getProfile(RiotId riotId) async {
    getProfileCalls++;
    final result = await onGetProfile();
    if (result.staleBecause == null) {
      saved = result.profile;
      _changes.add(result.profile);
    }
    return result;
  }

  @override
  Stream<SummonerProfile?> watchSavedProfile(RiotId riotId) async* {
    yield saved;
    yield* _changes.stream;
  }
}
