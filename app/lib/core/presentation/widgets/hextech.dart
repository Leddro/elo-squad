import 'package:material_ui/material_ui.dart';

import '../theme/brand_colors.dart';

/// Filete dourado que some nas pontas, com um losango ciano no meio (o mesmo
/// da logo). Separa blocos com o ornamento do tema.
class HextechRule extends StatelessWidget {
  const HextechRule({
    super.key,
    this.width = double.infinity,
    this.height = 10,
  });

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: CustomPaint(painter: _RulePainter()),
  );
}

/// Painel do tema: cantos chanfrados, borda dourada escura, fundo azul que
/// escurece para baixo e o título em serifa entre ornamentos.
class HextechPanel extends StatelessWidget {
  const HextechPanel({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: const ShapeDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [BrandColors.navy, Color(0xFF06101D)],
        ),
        shape: BeveledRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
          side: BorderSide(color: BrandColors.goldDark),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const _Gem(size: 8),
                const SizedBox(width: 8),
                Text(
                  title.toUpperCase(),
                  style: const TextStyle(
                    fontFamily: 'Cardo',
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    letterSpacing: 1.6,
                    color: BrandColors.gold,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(child: _FadingLine()),
              ],
            ),
            if (subtitle case final subtitle?) ...[
              const SizedBox(height: 4),
              Text(subtitle, style: text.bodySmall),
            ],
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}

/// Moldura chanfrada para ícones (itens, campeão). [highlight] usa o dourado
/// claro e um brilho: o que mais importa na tela.
class HextechFrame extends StatelessWidget {
  const HextechFrame({
    super.key,
    required this.child,
    this.highlight = false,
    this.cut = 6,
  });

  final Widget child;
  final bool highlight;
  final double cut;

  @override
  Widget build(BuildContext context) {
    final shape = BeveledRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(cut)),
      side: BorderSide(
        color: highlight ? BrandColors.gold : BrandColors.goldDark,
        width: highlight ? 2 : 1.2,
      ),
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: BrandColors.void0,
        shape: shape,
        shadows: highlight
            ? [
                BoxShadow(
                  color: BrandColors.gold.withValues(alpha: 0.25),
                  blurRadius: 10,
                ),
              ]
            : null,
      ),
      child: Padding(
        padding: EdgeInsets.all(highlight ? 3 : 2),
        child: ClipPath(
          clipper: ShapeBorderClipper(
            shape: BeveledRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(cut * 0.7)),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Losango ciano com borda dourada (a gema hextech).
class _Gem extends StatelessWidget {
  const _Gem({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: 0.785398, // 45°
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: BrandColors.cyan,
        border: Border.all(color: BrandColors.gold, width: 1.2),
      ),
    ),
  );
}

/// Linha dourada que some para a direita.
class _FadingLine extends StatelessWidget {
  const _FadingLine();

  @override
  Widget build(BuildContext context) => Container(
    height: 1,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [
          BrandColors.goldDark,
          BrandColors.goldDark.withValues(alpha: 0),
        ],
      ),
    ),
  );
}

class _RulePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final d = size.height / 2; // meia-diagonal do losango
    final line = size.height * 0.15;
    final gap = d * 2;

    void fade(Rect r, {required bool toRight}) => canvas.drawRect(
      r,
      Paint()
        ..shader = LinearGradient(
          colors: toRight
              ? [BrandColors.gold.withValues(alpha: 0), BrandColors.gold]
              : [BrandColors.gold, BrandColors.gold.withValues(alpha: 0)],
        ).createShader(r),
    );

    fade(
      Rect.fromLTRB(0, cy - line / 2, cx - gap, cy + line / 2),
      toRight: true,
    );
    fade(
      Rect.fromLTRB(cx + gap, cy - line / 2, size.width, cy + line / 2),
      toRight: false,
    );

    final gem = Path()
      ..moveTo(cx, cy - d)
      ..lineTo(cx + d, cy)
      ..lineTo(cx, cy + d)
      ..lineTo(cx - d, cy)
      ..close();
    canvas
      ..drawPath(gem, Paint()..color = BrandColors.cyan)
      ..drawPath(
        gem,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = d * 0.2
          ..color = BrandColors.gold,
      );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
