import '../error/failure.dart';

/// Mensagem CURTA para um erro, para avisos dentro de uma tela que continua
/// funcionando (a seção de partidas, o aviso de perfil salvo). A tela de erro
/// grande, de página inteira, é a FailureView.
String shortFailureMessage(Object error) {
  final failure = error is Failure ? error : UnexpectedFailure(error);
  // Exaustivo e sem curinga, como na FailureView.
  return switch (failure) {
    NoConnectionFailure() => 'Sem conexão. Verifique sua internet.',
    ServerUnreachableFailure() =>
      'O servidor não respondeu. Tente de novo em instantes.',
    RateLimitedFailure(:final retryAfter) =>
      'Muitas requisições. Aguarde ${retryAfter.inSeconds}s.',
    UpstreamUnavailableFailure() => 'Os servidores da Riot não responderam.',
    NotFoundFailure() => 'Não encontrado.',
    UnauthenticatedFailure() => 'Sua sessão expirou. Entre de novo.',
    SquadFailure(:final problem) => switch (problem) {
      SquadProblem.riotIdRequired => 'Vincule o seu Riot ID primeiro.',
      SquadProblem.notFound => 'Código de convite inválido.',
      SquadProblem.full => 'Este squad já está cheio.',
      SquadProblem.limit => 'Você já está no número máximo de squads.',
      SquadProblem.notOwner => 'Só o líder do squad pode fazer isso.',
      SquadProblem.itemNotFound => 'Isso não existe mais.',
      SquadProblem.notAllowed => 'Essa ação não é permitida agora.',
      SquadProblem.notEnoughCoins => 'Moedas insuficientes.',
      SquadProblem.betsClosed => 'As apostas desta partida já fecharam.',
      SquadProblem.tooSoon => 'Calma! Espere uns minutos para repetir.',
    },
    AuthFailure(:final problem) => switch (problem) {
      AuthProblem.invalidCredentials => 'E-mail ou senha incorretos.',
      AuthProblem.emailInUse => 'Já existe uma conta com este e-mail.',
      AuthProblem.weakPassword => 'Senha fraca: use pelo menos 6 caracteres.',
      AuthProblem.invalidEmail => 'E-mail inválido.',
      AuthProblem.tooManyAttempts =>
        'Muitas tentativas. Aguarde um pouco e tente de novo.',
    },
    UnexpectedFailure() => 'Algo deu errado.',
  };
}
