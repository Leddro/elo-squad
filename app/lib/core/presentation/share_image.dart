import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

/// Abre a folha de compartilhar do sistema (WhatsApp, Instagram...) com uma
/// imagem PNG e um texto. Provider para os testes trocarem por um fake.
final shareImageProvider =
    Provider<Future<void> Function(Uint8List png, String text)>(
      (ref) =>
          (png, text) => SharePlus.instance.share(
            ShareParams(
              text: text,
              files: [
                XFile.fromData(
                  png,
                  mimeType: 'image/png',
                  name: 'elo-squad.png',
                ),
              ],
            ),
          ),
    );

/// "Tira um print" do que está dentro de um [RepaintBoundary] com [key].
///
/// O RepaintBoundary dá ao widget uma camada própria de pintura; o
/// `toImage` rasteriza só ela, no tamanho da tela × [pixelRatio].
Future<Uint8List?> captureBoundary(
  GlobalKey key, {
  double pixelRatio = 3,
}) async {
  final boundary = key.currentContext?.findRenderObject();
  if (boundary is! RenderRepaintBoundary) return null;
  final image = await boundary.toImage(pixelRatio: pixelRatio);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes?.buffer.asUint8List();
}
