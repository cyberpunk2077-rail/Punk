import 'package:web/web.dart' as web;

/// Opens [url] in a new browser tab, for sites that refuse to be shown inside
/// another page (X-Frame-Options), such as IRCTC's.
bool openInNewTab(String url) {
  web.window.open(url, '_blank', 'noopener');
  return true;
}
