import 'package:shelf/shelf.dart';

/// 极简路由表（阶段 1 最小版；阶段 2 换 shelf_router 完整挂载）。
class Router {
  final List<_Route> _routes = [];

  void get(String path, Handler handler) =>
      _routes.add(_Route('GET', path, handler));

  void post(String path, Handler handler) =>
      _routes.add(_Route('POST', path, handler));

  void put(String path, Handler handler) =>
      _routes.add(_Route('PUT', path, handler));

  Handler get handler => (Request request) async {
        for (final route in _routes) {
          if (route.matches(request)) return route.handler(request);
        }
        return Response.notFound('no route');
      };
}

class _Route {
  final String method;
  final String path;
  final Handler handler;

  _Route(this.method, this.path, this.handler);

  bool matches(Request request) {
    if (request.method != method) return false;
    final incoming = _normalize('/${request.url.path}');
    final expected = _normalize(path.startsWith('/') ? path : '/$path');
    return incoming == expected;
  }

  static String _normalize(String path) =>
      path.replaceAll(RegExp(r'/+'), '/');
}
