import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import '../l10n/app_caption.dart' as cap;

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  Future<void> _openRepository(BuildContext context) async {
    final uri = Uri.parse(cap.repositoryUrl);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      // Optional: display an error snackbar if launching fails.
    }
  }

  Widget _buildVersionInfo() {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const SizedBox.shrink();
        }
        final info = snapshot.data!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Version ${info.version} (build ${info.buildNumber})',
              style: const TextStyle(fontSize: 14, color: Colors.grey),
            ),
            Text(info.packageName, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.aboutTitle)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24.0),
          children: [
            Text(l10n.aboutHeading, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text(l10n.aboutSubtitle, style: const TextStyle(fontSize: 16, color: Colors.grey)),
            const SizedBox(height: 24),
            Text(l10n.aboutText, style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 24),
            InkWell(
              onTap: () => _openRepository(context),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [Icon(Icons.code, size: 18), SizedBox(width: 8), Text(cap.repositoryUrl)],
              ),
            ),
            const SizedBox(height: 32),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => showLicensePage(context: context),
                icon: const Icon(Icons.description),
                label: Text(l10n.openSourceLicenses),
              ),
            ),
            const SizedBox(height: 32),
            _buildVersionInfo(),
            const SizedBox(height: 80),
          ],
        ),
      ),
    );
  }
}
