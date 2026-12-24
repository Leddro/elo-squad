import 'dart:convert';
import 'dart:io' show zlib;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../../../core/error/firestore_failures.dart';
import '../../../../core/network/json.dart';
import '../../domain/entities/science.dart';
import '../../domain/repositories/science_repository.dart';
import '../models/science_dtos.dart';

/// Lê sciences/all do Firestore (só leitura; quem escreve é a coleta).
///
/// As builds vêm comprimidas: são centenas, e soltas passariam do limite de
/// 1 MiB do documento.
final class ScienceRepositoryImpl implements ScienceRepository {
  const ScienceRepositoryImpl(this._db);

  final FirebaseFirestore _db;

  @override
  Stream<SciencesBoard?> watchCurrent() => _db
      .collection('sciences')
      .doc('all')
      .snapshots()
      .asyncMap((snap) async {
        final data = snap.data();
        // Alguns MB de JSON: num isolate à parte, para não travar a tela.
        if (data != null) return compute(_decodeAll, data);
        // Antes da primeira publicação neste formato: a lista antiga.
        final old = await _db.collection('sciences').doc('current').get();
        return switch (old.data()) {
          final data? => SciencesBoardDto.fromJson(data).toEntity(),
          null => null,
        };
      })
      .transform(firestoreFailures());

  static SciencesBoard _decodeAll(Json data) {
    final packed = (data['builds'] as Blob).bytes;
    return SciencesBoardDto.fromJson({
      ...data,
      'builds': jsonDecode(utf8.decode(zlib.decode(packed))),
    }).toEntity();
  }
}
