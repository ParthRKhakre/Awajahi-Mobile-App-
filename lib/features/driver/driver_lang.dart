import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// The language of the driver screens. Hindi first: most drivers read it
/// more easily than English. Kept on the phone so it survives sign-out.
enum DriverLang { hi, en }

class DriverLangController extends Notifier<DriverLang> {
  static const _fileName = 'driver_lang.json';

  @override
  DriverLang build() {
    _load();
    return DriverLang.hi;
  }

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<void> _load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final j = jsonDecode(await f.readAsString());
      if (j is Map && j['lang'] == 'en') state = DriverLang.en;
    } catch (_) {}
  }

  Future<void> set(DriverLang lang) async {
    state = lang;
    try {
      await (await _file()).writeAsString(jsonEncode({'lang': lang.name}));
    } catch (_) {}
  }

  void toggle() => set(state == DriverLang.hi ? DriverLang.en : DriverLang.hi);
}

final driverLangProvider = NotifierProvider<DriverLangController, DriverLang>(
  DriverLangController.new,
);

/// Every string on the driver screens, in both languages. Kept in one place
/// so a translator can check them together.
class DriverText {
  const DriverText(this.lang);

  final DriverLang lang;

  String _(String hi, String en) => lang == DriverLang.hi ? hi : en;

  String hello(String name) => name.trim().isEmpty
      ? _('नमस्ते', 'Hello')
      : _('नमस्ते, $name', 'Hello, $name');
  String get langButton => _('English', 'हिंदी');
  String get myTrip => _('मेरी ट्रिप', 'My trip');
  String get noTrip => _('अभी कोई ट्रिप नहीं है', 'No trip right now');
  String get noTripBody => _(
    'जब ऑफिस आपको ट्रिप देगा, वो यहाँ दिखेगी।',
    'When the office gives you a trip, it shows here.',
  );
  String get lorry => _('गाड़ी', 'Lorry');
  String get weight => _('वज़न', 'Weight');
  String get lr => _('बिल्टी / LR', 'LR');
  String get status => _('स्थिति', 'Status');
  String ewbLeft(int days) => days < 0
      ? _('ई-वे बिल खत्म हो गया!', 'E-way bill has expired!')
      : days == 0
      ? _('ई-वे बिल आज खत्म', 'E-way bill ends today')
      : _('ई-वे बिल: $days दिन बाकी', 'E-way bill: $days days left');
  String get navigate => _('रास्ता देखें', 'Navigate');
  String get openTrip => _('ट्रिप खोलें', 'Open trip');
  String get updateStatus => _('स्थिति बदलें', 'Update status');
  String get askOffice => _(
    'स्थिति बदलने के लिए ऑफिस को बताएं।',
    'Ask the office to update the status.',
  );
  String get spend => _('खर्चा लिखें', 'Log an expense');
  String get diesel => _('डीज़ल', 'Diesel');
  String get toll => _('टोल', 'Toll');
  String get food => _('खाना', 'Food');
  String get repair => _('रिपेयर', 'Repair');
  String get otherSpend => _('और खर्चा', 'Other');
  String get papers => _('कागज़', 'Papers');
  String get sendPapers => _('कागज़ भेजें', 'Send papers');
  String get sendPapersBody =>
      _('LR, ई-वे बिल, कांटा पर्ची, POD', 'LR, e-way bill, weighbridge, POD');
  String get lorryPapers => _('गाड़ी के कागज़', 'Lorry papers');
  String get lorryPapersBody =>
      _('RC, बीमा, परमिट, फिटनेस, PUC', 'RC, insurance, permit, fitness, PUC');
  String get allTrips => _('सभी ट्रिप', 'All trips');
  String get recent => _('पिछली ट्रिप', 'Recent trips');
  String get help => _('मदद', 'Help');
  String get emergency => _('इमरजेंसी 112', 'Emergency 112');
  String get highway => _('हाईवे हेल्पलाइन 1033', 'Highway helpline 1033');
  String get support => _('Awajahi सहायता', 'Awajahi support');
  String get more => _('और', 'More');
  String get offline => _(
    'इंटरनेट नहीं है। जो लिखेंगे, नेटवर्क आने पर अपने-आप जाएगा।',
    'No internet. What you log is sent when signal returns.',
  );
  String get loadError => _(
    'ट्रिप नहीं खुल पाई। नीचे खींचकर फिर कोशिश करें।',
    "Couldn't load trips. Pull down to try again.",
  );
}
