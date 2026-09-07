import 'result.dart';

/// Base class for all business use cases (server signature:
/// AppResult-returning, doc/02 §3.2 core/common).
abstract class UseCase<T, P> {
  Future<AppResult<T>> call(P params);
}

/// Parameter object for use cases without input.
class NoParams {
  const NoParams();
}
