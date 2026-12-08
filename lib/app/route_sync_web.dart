import 'package:web/web.dart' as web;

void replaceHashRoute(String fragment) {
  final normalized = fragment.startsWith('#') ? fragment : '#$fragment';
  web.window.history.replaceState(null, '', normalized);
}
