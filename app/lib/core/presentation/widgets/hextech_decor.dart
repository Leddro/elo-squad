import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/brand_colors.dart';
import 'elo_squad_logo.dart';

/// Fundo das telas principais: gradiente azul-marinho, brilhos suaves, uma
/// trama de hexágonos que some para baixo e o brasão do app como marca
/// d'água. Tudo desenhado em código: nenhuma arte de terceiros.
///
/// O fundo fica PARADO enquanto o conteúdo ([child]) rola por cima.
class HextechBackdrop extends StatelessWidget {
  const HextechBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const ExcludeSemantics(
        child: RepaintBoundary(child: CustomPaint(painter: _BackdropPainter())),
      ),
      // Marca d'água: o brasão grande, quase transparente, saindo pela
      // direita da tela.
      const Positioned(
        right: -110,
        top: 150,
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: Opacity(
              opacity: 0.06,
              child: EloSquadEmblem(size: 340, wings: true),
            ),
          ),
        ),
      ),
      child,
    ],
  );
}

/// Título de seção: gema ciano, texto serifado em caixa alta e um filete
/// dourado que some para a direita. [trailing] fica na ponta (ex.: botão).
class HextechHeading extends StatelessWidget {
  const HextechHeading(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 10),
    // LayoutBuilder: o título pode ocupar no máximo a largura menos um
    // pedaço do filete; se não couber, termina em "…" em vez de estourar.
    child: LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          const HextechGem(size: 8),
          const SizedBox(width: 10),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.max(0, constraints.maxWidth - 60),
            ),
            child: Text(
              title.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: 'Cardo',
                fontWeight: FontWeight.w700,
                fontSize: 15,
                letterSpacing: 1.6,
                color: BrandColors.gold,
              ),
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(child: _FadingLine()),
          if (trailing case final trailing?) ...[
            const SizedBox(width: 8),
            trailing,
          ],
        ],
      ),
    ),
  );
}

/// Losango ciano com borda dourada: a gema hextech da logo.
class HextechGem extends StatelessWidget {
  const HextechGem({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: math.pi / 4,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: BrandColors.cyan,
        border: Border.all(color: BrandColors.gold, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: BrandColors.cyan.withValues(alpha: 0.45),
            blurRadius: 6,
          ),
        ],
      ),
    ),
  );
}

/// Painel ornamentado: cantos chanfrados, borda dourada, fundo que escurece
/// para baixo, cantoneiras douradas nos quatro cantos e um brilho [glow]
/// opcional (a cor do elo, por exemplo).
class HextechCard extends StatelessWidget {
  const HextechCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.glow,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? glow;

  static const _shape = BeveledRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
    side: BorderSide(color: BrandColors.goldDark),
  );

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const ShapeDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xF20F1D33), Color(0xF2050C17)],
      ),
      shape: _shape,
    ),
    child: CustomPaint(
      foregroundPainter: const _CornersPainter(),
      child: ClipPath(
        clipper: const ShapeBorderClipper(shape: _shape),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: glow == null
                ? null
                : RadialGradient(
                    center: const Alignment(0, -0.9),
                    radius: 1.1,
                    colors: [glow!.withValues(alpha: 0.22), Colors.transparent],
                  ),
          ),
          child: Padding(padding: padding, child: child),
        ),
      ),
    ),
  );
}

/// Anel rúnico atrás do avatar: dois círculos, marcas como as de um
/// mostrador e quatro gemas nos pontos cardeais.
class HextechDial extends StatelessWidget {
  const HextechDial({super.key, required this.size, required this.child});

  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(
      painter: const _DialPainter(),
      child: Center(child: child),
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
          BrandColors.gold.withValues(alpha: 0.8),
          BrandColors.goldDark.withValues(alpha: 0),
        ],
      ),
    ),
  );
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // 1. Base: azul-marinho no topo, quase preto embaixo.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0D1B30), Color(0xFF07111F), BrandColors.void0],
          stops: [0, 0.45, 1],
        ).createShader(rect),
    );

    // 2. Brilhos: ciano no alto à direita, dourado no topo, vermelho embaixo.
    void glow(Alignment at, double radius, Color color) => canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: at,
          radius: radius,
          colors: [color, color.withValues(alpha: 0)],
        ).createShader(rect),
    );
    glow(const Alignment(1.1, -0.85), 0.9, const Color(0x220AC8B9));
    glow(const Alignment(-0.6, -1.1), 0.8, const Color(0x1CC8AA6E));
    glow(const Alignment(-1.2, 1.0), 1.0, const Color(0x16E8303F));

    // 3. Trama de hexágonos, forte no topo e sumindo até a metade da tela.
    final lattice = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          BrandColors.gold.withValues(alpha: 0.10),
          BrandColors.gold.withValues(alpha: 0.03),
          BrandColors.gold.withValues(alpha: 0),
        ],
        stops: const [0, 0.35, 0.7],
      ).createShader(rect);
    const r = 18.0; // raio do hexágono (ponta para cima)
    final w = math.sqrt(3) * r;
    const rowStep = 1.5 * r;
    for (var row = 0; row * rowStep < size.height * 0.75; row++) {
      final y = row * rowStep;
      final shift = row.isOdd ? w / 2 : 0.0;
      for (var x = -w + shift; x < size.width + w; x += w) {
        canvas.drawPath(_hexagon(Offset(x, y), r), lattice);
      }
    }

    // 4. Filetes diagonais bem finos (textura de metal escovado).
    final hairline = Paint()
      ..color = BrandColors.goldLight.withValues(alpha: 0.018)
      ..strokeWidth = 1;
    for (var d = -size.height; d < size.width; d += 9) {
      canvas.drawLine(
        Offset(d, size.height),
        Offset(d + size.height, 0),
        hairline,
      );
    }
  }

  static Path _hexagon(Offset c, double r) {
    final path = Path();
    for (var i = 0; i < 6; i++) {
      final a = math.pi / 6 + i * math.pi / 3;
      final p = c + Offset(r * math.cos(a), r * math.sin(a));
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Cantoneiras douradas em "L" nos quatro cantos, por dentro do chanfro.
class _CornersPainter extends CustomPainter {
  const _CornersPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 5.0;
    const arm = 16.0;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = BrandColors.gold;
    final gem = Paint()..color = BrandColors.gold;

    for (final (cx, cy, sx, sy) in [
      (inset, inset, 1.0, 1.0),
      (size.width - inset, inset, -1.0, 1.0),
      (inset, size.height - inset, 1.0, -1.0),
      (size.width - inset, size.height - inset, -1.0, -1.0),
    ]) {
      // O canto é chanfrado: o "L" começa um pouco para dentro dele.
      final path = Path()
        ..moveTo(cx + sx * arm, cy)
        ..lineTo(cx + sx * 6, cy)
        ..lineTo(cx, cy + sy * 6)
        ..lineTo(cx, cy + sy * arm);
      canvas
        ..drawPath(path, paint)
        ..drawCircle(Offset(cx + sx * 4, cy + sy * 4), 1.4, gem);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _DialPainter extends CustomPainter {
  const _DialPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final outer = size.width / 2 - 1;
    final inner = outer - 7;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = BrandColors.gold.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    canvas
      ..drawCircle(c, outer, ring)
      ..drawCircle(c, inner, ring..color = BrandColors.goldDark);

    final tick = Paint()
      ..color = BrandColors.gold.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (var i = 0; i < 36; i++) {
      final a = i * math.pi / 18;
      final long = i % 3 == 0;
      final from = c + Offset.fromDirection(a, inner + (long ? 0 : 2.5));
      final to = c + Offset.fromDirection(a, outer - (long ? 0 : 2.5));
      canvas.drawLine(from, to, tick);
    }

    // Gemas nos pontos cardeais.
    final fill = Paint()..color = BrandColors.cyan;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = BrandColors.gold;
    for (var i = 0; i < 4; i++) {
      final p = c + Offset.fromDirection(i * math.pi / 2 - math.pi / 2, outer);
      final gem = Path()
        ..moveTo(p.dx, p.dy - 4)
        ..lineTo(p.dx + 4, p.dy)
        ..lineTo(p.dx, p.dy + 4)
        ..lineTo(p.dx - 4, p.dy)
        ..close();
      canvas
        ..drawPath(gem, fill)
        ..drawPath(gem, edge);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
