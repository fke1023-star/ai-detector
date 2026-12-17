import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Sightengine 密钥由用户在 APP 的设置页里填写，只保存在手机上，不编进安装包。
const _kUser = 'se_api_user';
const _kSecret = 'se_api_secret';

void main() => runApp(const DetectorApp());

class DetectorApp extends StatelessWidget {
  const DetectorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AI 图片检测',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  File? _image;
  double? _score;
  String? _error;
  bool _loading = false;

  Future<void> _pick(ImageSource source) async {
    // 不压缩、不缩放，尽量保留原图里的检测痕迹
    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null) return;

    setState(() {
      _image = File(picked.path);
      _score = null;
      _error = null;
      _loading = true;
    });

    try {
      final score = await detectAiImage(_image!);
      if (mounted) setState(() => _score = score);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 图片检测'),
        actions: [
          IconButton(
            tooltip: '设置密钥',
            icon: const Icon(Icons.key),
            onPressed: () => showKeyDialog(context),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                clipBehavior: Clip.antiAlias,
                child: _image == null
                    ? const Center(child: Text('选一张图片开始检测'))
                    : Image.file(_image!, fit: BoxFit.contain),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _loading ? null : () => _pick(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library),
                    label: const Text('从相册选'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _loading ? null : () => _pick(ImageSource.camera),
                    icon: const Icon(Icons.photo_camera),
                    label: const Text('拍一张'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (_loading) const Center(child: CircularProgressIndicator()),
            if (_error != null)
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (_score != null) ResultCard(score: _score!),
          ],
        ),
      ),
    );
  }
}

/// 调用 Sightengine 的 genai 模型，返回 0~1 的 AI 生成概率。
Future<double> detectAiImage(File file) async {
  final prefs = await SharedPreferences.getInstance();
  final apiUser = prefs.getString(_kUser) ?? '';
  final apiSecret = prefs.getString(_kSecret) ?? '';
  if (apiUser.isEmpty || apiSecret.isEmpty) {
    throw '还没填 Sightengine 密钥：点右上角的钥匙图标填写。';
  }

  final request = http.MultipartRequest(
    'POST',
    Uri.parse('https://api.sightengine.com/1.0/check.json'),
  )
    ..fields['models'] = 'genai'
    ..fields['api_user'] = apiUser
    ..fields['api_secret'] = apiSecret
    ..files.add(await http.MultipartFile.fromPath('media', file.path));

  final response = await http.Response.fromStream(
    await request.send().timeout(const Duration(seconds: 30)),
  );
  final body = jsonDecode(response.body) as Map<String, dynamic>;

  if (body['status'] != 'success') {
    final message = (body['error'] as Map?)?['message'];
    throw '检测失败：${message ?? response.statusCode}';
  }
  return ((body['type'] as Map)['ai_generated'] as num).toDouble();
}

/// 填写 / 修改 Sightengine 密钥的对话框。
Future<void> showKeyDialog(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  final userCtl = TextEditingController(text: prefs.getString(_kUser) ?? '');
  final secretCtl = TextEditingController(text: prefs.getString(_kSecret) ?? '');
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Sightengine 密钥'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: userCtl,
            decoration: const InputDecoration(labelText: 'API user'),
          ),
          TextField(
            controller: secretCtl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'API secret'),
          ),
          const SizedBox(height: 12),
          const Text('在 sightengine.com 注册后，在后台的 API keys 页面能找到。只保存在本机。'),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          onPressed: () async {
            await prefs.setString(_kUser, userCtl.text.trim());
            await prefs.setString(_kSecret, secretCtl.text.trim());
            if (ctx.mounted) Navigator.pop(ctx);
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
}

class ResultCard extends StatelessWidget {
  const ResultCard({super.key, required this.score});

  final double score;

  @override
  Widget build(BuildContext context) {
    final percent = (score * 100).round();
    final (Color color, String verdict, String note) = switch (score) {
      >= 0.8 => (Colors.red, '很可能是 AI 生成', '图片里有明显的生成痕迹。'),
      >= 0.5 => (Colors.orange, '有一定可能是 AI 生成', '有部分生成特征，建议结合来源再判断。'),
      >= 0.2 => (Colors.amber.shade700, '不太确定', '特征不明显，可能经过压缩或修图。'),
      _ => (Colors.green, '更像真实拍摄', '没发现明显的生成痕迹。'),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('AI 生成可能性', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 4),
            Text('$percent%',
                style: Theme.of(context)
                    .textTheme
                    .displayMedium
                    ?.copyWith(color: color, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: score,
                minHeight: 10,
                color: color,
                backgroundColor: color.withValues(alpha: 0.15),
              ),
            ),
            const SizedBox(height: 16),
            Text(verdict, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(note),
            const SizedBox(height: 12),
            Text('结果仅供参考，检测不可能百分之百准确。',
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
