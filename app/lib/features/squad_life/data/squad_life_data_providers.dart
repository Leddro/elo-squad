import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_provider.dart';
import '../../squads/data/squad_data_providers.dart';
import '../domain/repositories/squad_life_repository.dart';
import 'datasources/squad_life_data_sources.dart';
import 'repositories/squad_life_repository_impl.dart';

final squadLifeRepositoryProvider = Provider<SquadLifeRepository>(
  (ref) => SquadLifeRepositoryImpl(
    SquadLifeFirestoreDataSource(ref.watch(firestoreProvider)),
    SquadLifeRemoteDataSource(ref.watch(dioProvider)),
  ),
);
