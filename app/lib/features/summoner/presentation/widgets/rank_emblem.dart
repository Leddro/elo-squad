import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/theme/brand_colors.dart';
import '../../domain/entities/tier.dart';
import '../formatters.dart';

/// Emblema do elo, como no cliente do jogo (Community Dragon).
///
/// [tier] null = sem ranque. Sem internet (ou sem ranque), desenha um brasão
/// próprio na cor do elo, com a inicial: a tela nunca fica com um buraco.
class RankEmblem extends StatelessWidget {
  const RankEmblem({super.key, required this.tier, this.size = 64});

  final Tier? tier;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tier = this.tier;
    final label = tier == null ? 'Sem ranque' : tierLabel(tier);
    final fallback = RankCrest(tier: tier, size: size);

    return Semantics(
      container: true, // nó próprio: não se mistura com o texto do card
      label: 'Emblema $label',
      image: true,
      // A inicial do brasão de reserva não entra na leitura: o rótulo basta.
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: tier == null
              ? fallback
              : ClipRect(
                  // A imagem é 16:9 com o emblema pequeno no meio e muito
                  // espaço transparente em volta: desenha 4x maior e recorta
                  // o centro, para o emblema ocupar a caixa.
                  child: OverflowBox(
                    maxWidth: size * 4,
                    maxHeight: size * 4 * 9 / 16,
                    alignment: const Alignment(0, -0.1),
                    child: Image.network(
                      rankEmblemUrl(tier),
                      width: size * 4,
                      height: size * 4 * 9 / 16,
                      fit: BoxFit.contain,
                      excludeFromSemantics: true,
                      // Enquanto baixa, o brasão próprio segura o lugar.
                      frameBuilder: (_, child, frame, wasSync) =>
                          frame == null && !wasSync
                          ? Center(child: fallback)
                          : child,
                      errorBuilder: (_, _, _) => Center(child: fallback),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// URL do emblema do [tier] no Community Dragon (sempre a versão mais nova).
String rankEmblemUrl(Tier tier) =>
    'https://raw.communitydragon.org/latest/plugins/rcp-fe-lol-static-assets/'
    'global/default/images/ranked-emblem/emblem-${tier.name}.png';

/// Cor de cada elo: brilho do card e brasão de reserva.
Color tierColor(Tier? tier) => switch (tier) {
  null => const Color(0xFF5B5A56),
  Tier.iron => const Color(0xFF7A6E68),
  Tier.bronze => const Color(0xFFA0623F),
  Tier.silver => const Color(0xFF9AAAB4),
  Tier.gold => const Color(0xFFD9AE5B),
  Tier.platinum => const Color(0xFF4FB8AE),
  Tier.emerald => const Color(0xFF2FB36E),
  Tier.diamond => const Color(0xFF7286F0),
  Tier.master => const Color(0xFFB05CD6),
  Tier.grandmaster => const Color(0xFFE0474C),
  Tier.challenger => const Color(0xFF6FD3F2),
};

/// Brasão desenhado em código: losango com moldura dourada, na cor do elo,
/// e a inicial do elo no meio. É o que aparece sem internet.
class RankCrest extends StatelessWidget {
  const RankCrest({super.key, required this.tier, required this.size});

  final Tier? tier;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tier = this.tier;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _CrestPainter(tierColor(tier)),
        child: Center(
          child: Text(
            tier == null ? '–' : tierLabel(tier).substring(0, 1),
            style: TextStyle(
              fontFamily: 'Cardo',
              fontWeight: FontWeight.w700,
              fontSize: size * 0.34,
              height: 1,
              color: BrandColors.goldLight,
            ),
          ),
        ),
      ),
    );
  }
}

class _CrestPainter extends CustomPainter {
  const _CrestPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width * 0.42;

    Path diamond(double radius) => Path()
      ..moveTo(c.dx, c.dy - radius)
      ..lineTo(c.dx + radius, c.dy)
      ..lineTo(c.dx, c.dy + radius)
      ..lineTo(c.dx - radius, c.dy)
      ..close();

    // Asas: dois triângulos finos atrás do losango.
    final wing = Paint()..color = color.withValues(alpha: 0.45);
    for (final side in [-1.0, 1.0]) {
      canvas.drawPath(
        Path()
          ..moveTo(c.dx + side * r * 0.5, c.dy - r * 0.35)
          ..lineTo(c.dx + side * r * 1.15, c.dy - r * 0.05)
          ..lineTo(c.dx + side * r * 0.5, c.dy + r * 0.3)
          ..close(),
        wing,
      );
    }

    final body = diamond(r);
    canvas
      ..drawPath(
        body,
        Paint()
          ..shader = RadialGradient(
            colors: [color, Color.lerp(color, BrandColors.void0, 0.65)!],
          ).createShader(Rect.fromCircle(center: c, radius: r)),
      )
      ..drawPath(
        body,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.5, size.width * 0.04)
          ..color = BrandColors.gold,
      )
      ..drawPath(
        diamond(r * 0.72),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = BrandColors.goldLight.withValues(alpha: 0.35),
      );
  }

  @override
  bool shouldRepaint(_CrestPainter oldDelegate) => oldDelegate.color != color;
}
