import 'dart:io';

/// Returns true when [error] is a low-level IO socket failure.
bool isSocketNetworkError(Object error) => error is SocketException;
