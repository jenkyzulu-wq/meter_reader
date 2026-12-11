import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../build_info.dart';
import '../services/update_service.dart';
import '../control_style.dart';

/// Névjegy: verzió, fordítási dátum, GitHub kapcsolat és frissítés keresése a GitHub kiadásokból.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  late final TextEditingController _repo;
  bool _checking = false;
  String? _error;
  UpdateInfo? _info;

  @override
  void initState() {
    super.initState();
    _repo = TextEditingController(
        text: context.read<AppState>().settings.githubRepo.isEmpty
            ? kGithubRepo
            : context.read<AppState>().settings.githubRepo);
  }

  @override
  void dispose() {
    _repo.dispose();
    super.dispose();
  }

  Future<void> _open(String url) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!ok) messenger.showSnackBar(const SnackBar(content: Text('Nem sikerült megnyitni a hivatkozást.')));
  }

  Future<void> _check() async {
    final app = context.read<AppState>();
    final repo = UpdateService.normalizeRepo(_repo.text);
    if (repo == null) {
      setState(() {
        _info = null;
        _error = 'Adj meg egy GitHub repót, pl. nev/oraleolvaso vagy a teljes github.com címet.';
      });
      return;
    }
    app.settings.githubRepo = repo;
    _repo.text = repo;
    await app.saveSettings();
    if (!mounted) return;
    setState(() {
      _checking = true;
      _error = null;
      _info = null;
    });
    try {
      final info = await UpdateService.latest(repo);
      if (mounted) setState(() => _info = info);
    } on UpdateException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final repo = UpdateService.normalizeRepo(_repo.text);
    final info = _info;
    final newer = info != null && UpdateService.isNewer(info.tag, kAppVersion);

    Widget row(IconData icon, String title, String value) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(value),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Névjegy')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: Column(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(Icons.speed, size: 40, color: scheme.onPrimaryContainer),
                ),
                const SizedBox(height: 12),
                Text('Óraleolvasó', style: theme.textTheme.headlineSmall),
                Text('Gáz-, víz- és villanyóra leolvasó', style: theme.textTheme.bodyMedium),
              ],
            ),
          ),
          const SizedBox(height: 16),
          row(Icons.tag, 'Verzió', kAppVersion),
          row(Icons.build_circle_outlined, 'Az APK fordításának ideje', buildTimeText),
          row(Icons.history, 'A forráskód összeállításának ideje', kSourceStamp),
          const Divider(height: 32),
          Text('GitHub', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _repo,
            keyboardType: TextInputType.url,
            autocorrect: false,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Repó (tulajdonos/név)',
              helperText: 'A frissítéseket a repó legfrissebb nyilvános kiadásából (Release) keresi.',
              helperMaxLines: 2,
              prefixIcon: Icon(Icons.code),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: repo == null ? null : () => _open('https://github.com/$repo'),
                icon: const Icon(Icons.open_in_new),
                label: const Text('Megnyitás GitHubon'),
              ),
              FilledButton.icon(
                onPressed: _checking ? null : _check,
                icon: _checking
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.system_update),
                label: const Text('Frissítés keresése'),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline, color: scheme.error, size: 20),
                  const SizedBox(width: 8),
                  Expanded(child: Text(_error!, style: TextStyle(color: scheme.error))),
                ],
              ),
            ),
          if (info != null)
            StyledCard(
              margin: const EdgeInsets.only(top: 12),
              color: newer ? scheme.primaryContainer : null,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(newer ? Icons.new_releases : Icons.check_circle_outline),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            newer ? 'Új verzió érhető el: ${info.tag}' : 'A legfrissebb verziót használod.',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text([
                      'Legfrissebb kiadás: ${info.name}',
                      if (info.published != null) DateFormat('yyyy.MM.dd HH:mm').format(info.published!),
                    ].join('  ·  '), style: theme.textTheme.bodySmall),
                    if (info.notes.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(info.notes.trim(), maxLines: 8, overflow: TextOverflow.fade),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (newer && info.apkUrl != null)
                          FilledButton.icon(
                            onPressed: () => _open(info.apkUrl!),
                            icon: const Icon(Icons.download),
                            label: Text(info.apkBytes == null
                                ? 'APK letöltése'
                                : 'APK letöltése (${(info.apkBytes! / 1048576).toStringAsFixed(0)} MB)'),
                          ),
                        OutlinedButton(
                          onPressed: () => _open(info.pageUrl),
                          child: const Text('Kiadás oldala'),
                        ),
                      ],
                    ),
                    if (newer && info.apkUrl != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'A letöltött APK-ra koppintva az Android telepíti a frissítést a meglévő adatok '
                          'megtartásával. Első alkalommal engedélyezned kell az ismeretlen forrásból való '
                          'telepítést a böngészőnek.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          const Divider(height: 32),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.description_outlined),
            title: const Text('Nyílt forrású licencek'),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Óraleolvasó',
              applicationVersion: kAppVersion,
            ),
          ),
        ],
      ),
    );
  }
}
