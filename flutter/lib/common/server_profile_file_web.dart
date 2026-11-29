import 'dart:html' as html;

Future<void> saveServerProfileFile(String name, String contents) async {
  final url = html.Url.createObjectUrlFromBlob(
      html.Blob([contents], 'application/json;charset=utf-8'));
  html.AnchorElement(href: url)
    ..download = name
    ..click();
  html.Url.revokeObjectUrl(url);
}
