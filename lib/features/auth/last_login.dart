import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Mobile sheet #29 — remember who last logged in on this phone, so after a
/// sign-out the login screen opens with their email or mobile number already
/// filled.
///
/// Only the identifier is kept, never the password. The password is offered
/// to Android's own password manager through autofill (see LoginScreen),
/// which stores it encrypted and asks the person first.
///
/// A small file in app support storage rather than the cache database: the
/// cache is wiped on sign-out and on a company switch, and this has to
/// survive exactly those.
class LastLogin {
  const LastLogin({this.identifier, this.phone, this.usedOtp = false});

  /// What was typed in "Email or mobile number".
  final String? identifier;

  /// The 10 digits used for a code login.
  final String? phone;

  /// Whether the last successful login was by code, so the screen opens on
  /// that tab.
  final bool usedOtp;

  static const _fileName = 'last_login.json';

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/$_fileName');
  }

  static Future<LastLogin> read() async {
    try {
      final f = await _file();
      if (!await f.exists()) return const LastLogin();
      return fromJson(jsonDecode(await f.readAsString()));
    } catch (_) {
      return const LastLogin();
    }
  }

  static LastLogin fromJson(Object? j) {
    if (j is! Map) return const LastLogin();
    String? str(Object? v) {
      final s = v?.toString().trim();
      return s == null || s.isEmpty ? null : s;
    }

    return LastLogin(
      identifier: str(j['identifier']),
      phone: str(j['phone']),
      usedOtp: j['used_otp'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'identifier': ?identifier,
    'phone': ?phone,
    'used_otp': usedOtp,
  };

  /// Never throws: forgetting a name is not worth failing a login over.
  static Future<void> save(LastLogin value) async {
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(value.toJson()), flush: true);
    } catch (_) {}
  }

  static Future<void> rememberPassword(String identifier) async {
    final prev = await read();
    await save(LastLogin(identifier: identifier.trim(), phone: prev.phone));
  }

  static Future<void> rememberOtp(String tenDigits) async {
    final prev = await read();
    await save(
      LastLogin(identifier: prev.identifier, phone: tenDigits, usedOtp: true),
    );
  }
}
