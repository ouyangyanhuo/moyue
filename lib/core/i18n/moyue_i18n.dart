import 'package:flutter/widgets.dart';
import 'package:moyue_application/l10n/app_localizations.dart';

extension MoyueI18nContext on BuildContext {
  AppLocalizations get l10n =>
      Localizations.of<AppLocalizations>(this, AppLocalizations) ??
      lookupAppLocalizations(const Locale('zh'));

  bool get isChinese => l10n.localeName.startsWith('zh');
}
