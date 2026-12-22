import 'dart:js_interop';

@JS('fittrackPageColors')
external JSFunction? get _hook;

/// Matches the page behind the app (the browser's bar, the strip by the home indicator) to the
/// theme, so light mode isn't framed in black. The function lives in web/index.html.
void setPageColors({required bool dark, required String background}) =>
    _hook?.callAsFunction(null, dark.toJS, background.toJS);
