import 'dart:js_interop';
import 'dart:typed_data';

@JS('Blob')
extension type _JSBlob._(JSObject _) implements JSObject {
  external factory _JSBlob(JSArray<JSUint8Array> parts, JSObject options);
}

@JS('URL.createObjectURL')
external String _createObjectURL(_JSBlob blob);

@JS('URL.revokeObjectURL')
external void _revokeObjectURL(String url);

@JS('document.createElement')
external _JSAnchorElement _createElement(String tag);

extension type _JSAnchorElement._(JSObject _) implements JSObject {
  external set href(String value);
  external set download(String value);
  external void click();
}

/// Triggers a browser download for exported report bytes on Flutter Web.
Future<String> saveExportBytes(Uint8List bytes, String filename) async {
  final options = {'type': 'application/octet-stream'}.jsify()! as JSObject;
  final blob = _JSBlob([bytes.toJS].toJS, options);
  final objectUrl = _createObjectURL(blob);
  final anchor = _createElement('a');
  anchor.href = objectUrl;
  anchor.download = filename;
  anchor.click();
  _revokeObjectURL(objectUrl);
  return 'diunduh ($filename)';
}
