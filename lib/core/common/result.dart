/// Unified result type for repositories and use cases.
///
/// Merge note: client version (richer API: when/dataOrNull/failureOrNull)
/// + server's AppFailure (doc/02 §3.2 core/common).
class AppFailure {
  final String message;
  final String? code;

  const AppFailure(this.message, {this.code});
}

sealed class AppResult<T> {
  const AppResult();

  bool get isSuccess => this is Success<T>;
  bool get isFailure => this is Failure<T>;

  T? get dataOrNull {
    if (this is Success<T>) {
      return (this as Success<T>).data;
    }
    return null;
  }

  AppFailure? get failureOrNull {
    if (this is Failure<T>) {
      return (this as Failure<T>).failure;
    }
    return null;
  }

  R when<R>({
    required R Function(T data) success,
    required R Function(AppFailure failure) failure,
  }) {
    if (this is Success<T>) {
      return success((this as Success<T>).data);
    } else {
      return failure((this as Failure<T>).failure);
    }
  }
}

class Success<T> extends AppResult<T> {
  final T data;

  const Success(this.data);
}

class Failure<T> extends AppResult<T> {
  final AppFailure failure;

  const Failure(this.failure);
}
