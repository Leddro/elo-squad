import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/elo_squad_logo.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../../../core/router/app_router.dart';
import '../../../auth/presentation/sign_out.dart';
import '../../../squads/domain/entities/squad.dart';
import '../../../squads/presentation/providers/squad_providers.dart';
import '../../../matches/presentation/widgets/match_history_sliver.dart';
import '../../domain/entities/riot_id.dart';
import '../providers/home_providers.dart';
import '../widgets/profile_skeleton.dart';
import '../widgets/profile_view.dart';
import '../widgets/rank_emblem.dart';

/// Tela inicial: barra de busca e, embaixo, o perfil do dono da conta com as
/// partidas recentes, numa rolagem só.
///
/// CACHE-ONLY: abrir a home só lê o que está salvo no aparelho. A rede só é
/// chamada pelo botão "Atualizar" (e pelo "Buscar partidas mais antigas" no
/// fim da lista).
///
/// StatefulWidget (e não Riverpod) de propósito: o texto digitado e a mensagem
/// de erro do campo são ESTADO EFÊMERO, que só esta tela usa e que pode sumir
/// quando ela fecha. Riverpod é para estado compartilhado ou que vem de fora
/// (como o perfil buscado).
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _controller = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _search() {
    // Validação ANTES de qualquer requisição: Riot ID inválido nem sai do celular.
    final riotId = RiotId.tryParse(_controller.text);
    if (riotId == null) {
      setState(
        () => _errorText = 'Use o formato nome#tag. Exemplo: Fulano#BR1',
      );
      return;
    }

    setState(() => _errorText = null);
    FocusScope.of(context).unfocus(); // fecha o teclado
    // Pelo NOME da rota; o go_router monta e codifica o caminho.
    context.pushNamed(
      Routes.profile,
      pathParameters: {'gameName': riotId.gameName, 'tagLine': riotId.tagLine},
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Elo Squad'),
        actions: [
          IconButton(
            tooltip: 'Minha conta',
            icon: const Icon(Icons.manage_accounts),
            onPressed: () => context.pushNamed(Routes.linkRiotId),
          ),
          const _SignOutButton(),
        ],
      ),
      // O fundo ornamentado fica parado; tudo rola por cima dele.
      body: HextechBackdrop(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              sliver: SliverToBoxAdapter(
                child: TextField(
                  controller: _controller,
                  autocorrect: false,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _search(),
                  decoration: InputDecoration(
                    labelText: 'Riot ID',
                    hintText: 'Fulano#BR1',
                    errorText: _errorText,
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: IconButton(
                      tooltip: 'Buscar',
                      icon: const Icon(Icons.arrow_forward),
                      onPressed: _search,
                    ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
            ),
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: _MyProfile(),
            ),
          ],
        ),
      ),
    );
  }
}

/// O perfil do dono da conta (o Riot ID vinculado). Sem vínculo, convida a
/// vincular.
class _MyProfile extends ConsumerStatefulWidget {
  const _MyProfile();

  @override
  ConsumerState<_MyProfile> createState() => _MyProfileState();
}

class _MyProfileState extends ConsumerState<_MyProfile> {
  @override
  void initState() {
    super.initState();
    // Primeiro acesso (conta sem Riot ID): pede o perfil uma vez por sessão.
    ref.listenManual(accountProvider, (_, next) {
      final account = next.value;
      if (account == null || account.hasRiotId) return;
      if (!ref.read(askRiotIdOnFirstAccessProvider)) return;
      ref.read(askRiotIdOnFirstAccessProvider.notifier).done();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.pushNamed(Routes.linkRiotId);
      });
    }, fireImmediately: true);
  }

  @override
  Widget build(BuildContext context) {
    // Devolve SLIVERS: o perfil e as partidas fazem parte da rolagem da home.
    return switch (ref.watch(accountProvider)) {
      AsyncValue(value: AccountLink(:final riotId?)) => _OwnProfile(
        riotId: riotId,
      ),
      AsyncValue(hasValue: true) || AsyncValue(hasError: true) =>
        const SliverFillRemaining(hasScrollBody: false, child: _NoRiotId()),
      _ => const SliverToBoxAdapter(
        child: Center(child: CircularProgressIndicator()),
      ),
    };
  }
}

/// true até a tela de vínculo ser aberta uma vez nesta sessão. Os testes
/// desligam (para a home não abrir sozinha outra tela).
final askRiotIdOnFirstAccessProvider = NotifierProvider<_AskOnce, bool>(
  _AskOnce.new,
);

class _AskOnce extends Notifier<bool> {
  @override
  bool build() => true;

  void done() => state = false;
}

/// O perfil e as partidas SALVOS do dono da conta, com o botão "Atualizar".
class _OwnProfile extends ConsumerWidget {
  const _OwnProfile({required this.riotId});

  final RiotId riotId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final refresh = homeRefreshProvider(riotId);
    final refreshing = ref.watch(refresh).isLoading;
    void onRefresh() => ref.read(refresh.notifier).refresh();

    // Falha no "Atualizar": o que estava salvo continua na tela; só avisa.
    ref.listen(refresh, (_, next) {
      if (next case AsyncValue(:final error?, isLoading: false)) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'Não foi possível atualizar. ${shortFailureMessage(error)}',
              ),
            ),
          );
      }
    });

    final button = _RefreshButton(refreshing: refreshing, onPressed: onRefresh);
    return switch (ref.watch(savedProfileProvider(riotId))) {
      AsyncValue(:final value?) => SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: ProfileView(profile: value, headerAction: button),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 20)),
          MatchHistorySliver(puuid: value.puuid, fetchOnOpen: false),
        ],
      ),
      // Nada salvo deste Riot ID: nada é buscado sozinho, o usuário decide.
      AsyncValue(hasValue: true) => SliverToBoxAdapter(
        child: _NothingSaved(riotId: riotId, button: button),
      ),
      AsyncValue(:final error?) => SliverToBoxAdapter(
        child: Column(
          children: [
            Text(shortFailureMessage(error), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => ref.invalidate(savedProfileProvider(riotId)),
              child: const Text('Tentar de novo'),
            ),
          ],
        ),
      ),
      // A skeleton é um ListView: precisa de uma altura limitada.
      _ => const SliverFillRemaining(child: ProfileSkeleton()),
    };
  }
}

/// "Atualizar": a ÚNICA forma de a home ir à rede pelo perfil e pelas
/// partidas recentes. Enquanto roda, fica desligado e mostra o progresso.
class _RefreshButton extends StatelessWidget {
  const _RefreshButton({required this.refreshing, required this.onPressed});

  final bool refreshing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: refreshing ? null : onPressed,
    style: FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      visualDensity: VisualDensity.compact,
      disabledBackgroundColor: BrandColors.goldDark,
      disabledForegroundColor: BrandColors.goldLight,
    ),
    icon: refreshing
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: BrandColors.goldLight,
            ),
          )
        : const Icon(Icons.refresh, size: 18),
    label: Text(refreshing ? 'Atualizando…' : 'Atualizar'),
  );
}

/// Riot ID vinculado, mas nada salvo neste aparelho ainda.
class _NothingSaved extends StatelessWidget {
  const _NothingSaved({required this.riotId, required this.button});

  final RiotId riotId;
  final Widget button;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return HextechCard(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: Column(
        children: [
          const HextechDial(size: 110, child: RankCrest(tier: null, size: 56)),
          const SizedBox(height: 14),
          Text(
            riotId.toString(),
            style: text.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            'Nada salvo neste aparelho ainda. Toque em Atualizar para '
            'buscar o seu perfil e as suas partidas.',
            style: text.bodyMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          button,
        ],
      ),
    );
  }
}

class _NoRiotId extends StatelessWidget {
  const _NoRiotId();

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const EloSquadEmblem(size: 96),
        const SizedBox(height: 16),
        Text(
          'Busque um invocador pelo Riot ID',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: () => context.pushNamed(Routes.linkRiotId),
          icon: const Icon(Icons.link),
          label: const Text('Vincular o meu Riot ID'),
        ),
      ],
    ),
  );
}

class _SignOutButton extends ConsumerWidget {
  const _SignOutButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    tooltip: 'Sair',
    icon: const Icon(Icons.logout),
    onPressed: () async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Sair da conta?'),
          content: const Text('Tem certeza que deseja sair?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Sair'),
            ),
          ],
        ),
      );
      // Depois do logout, o roteador leva ao login sozinho.
      if (confirmed ?? false) await ref.read(signOutProvider)();
    },
  );
}
