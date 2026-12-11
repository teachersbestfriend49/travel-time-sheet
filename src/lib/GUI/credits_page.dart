import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';

/// Page displaying third-party libraries and credits.
///
/// Currently acts as a placeholder since license details are accessible
/// via [showLicensePage] on the About page.
class CreditsPage extends StatelessWidget {
  const CreditsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.creditsTitle)),
      body: Center(child: Text(l10n.creditsPlaceholder)),
    );
  }
}
