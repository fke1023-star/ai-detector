import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 所有密钥由用户在 APP 的设置页里填写，只保存在手机上，不编进安装包。
const _kUser = 'se_api_user'; // Sightengine（图片）
const _kSecret = 'se_api_secret';
const _kClEmail = 'cl_email'; // Copyleaks（文字）
const _kClKey = 'cl_api_key';
const _kClToken = 'cl_token';
const _kClTokenExp = 'cl_token_exp';

const minTextLength = 255; // Copyleaks AI 文字检测的最少字符数

void main() => runApp(const DetectorApp());

class DetectorApp extends StatelessWidget {
  const DetectorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AI 检测',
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
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_tab == 0 ? 'AI 图片检测' : 'AI 文字检测'),
        actions: [
          IconButton(
            tooltip: '设置密钥',
            icon: const Icon(Icons.key),
            onPressed: () => showKeyDialog(context),
          ),
        ],
      ),
      body: SafeArea(
        child: IndexedStack(
          index: _tab,
          children: const [ImageTab(), TextTab()],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.image_outlined), label: '图片'),
          NavigationDestination(icon: Icon(Icons.article_outlined), label: '文字'),
        ],
      ),
    );
  }
}

// ───────────────────────── 图片 ─────────────────────────

class ImageTab extends StatefulWidget {
  const ImageTab({super.key});

  @override
  State<ImageTab> createState() => _ImageTabState();
}

class _ImageTabState extends State<ImageTab> {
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
    return ListView(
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
        if (_error != null) ErrorText(_error!),
        if (_score != null) ResultCard(score: _score!, kind: ContentKind.image),
      ],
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

// ───────────────────────── 文字 ─────────────────────────

class TextTab extends StatefulWidget {
  const TextTab({super.key});

  @override
  State<TextTab> createState() => _TextTabState();
}

class _TextTabState extends State<TextTab> {
  final _controller = TextEditingController();
  double? _score;
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _score = null;
      _error = null;
      _loading = true;
    });
    try {
      final score = await detectAiText(_controller.text.trim());
      if (mounted) setState(() => _score = score);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final length = _controller.text.trim().length;
    final enough = length >= minTextLength;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _controller,
          minLines: 8,
          maxLines: 16,
          decoration: InputDecoration(
            hintText: '把要检测的文章、帖子粘贴到这里',
            border: const OutlineInputBorder(),
            helperText: enough
                ? '$length 字'
                : '$length / $minTextLength 字（太短的文字检测不准，至少 $minTextLength 字）',
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: (_loading || !enough) ? null : _check,
                icon: const Icon(Icons.search),
                label: const Text('检测'),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: _loading || length == 0
                  ? null
                  : () => setState(() {
                        _controller.clear();
                        _score = null;
                        _error = null;
                      }),
              child: const Text('清空'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        if (_loading) const Center(child: CircularProgressIndicator()),
        if (_error != null) ErrorText(_error!),
        if (_score != null) ResultCard(score: _score!, kind: ContentKind.text),
      ],
    );
  }
}

/// 拿 Copyleaks 的登录 token（有效 48 小时，缓存在本机）。
Future<String> _copyleaksToken(SharedPreferences prefs) async {
  final cached = prefs.getString(_kClToken);
  final exp = DateTime.tryParse(prefs.getString(_kClTokenExp) ?? '');
  if (cached != null && exp != null &&
      exp.isAfter(DateTime.now().add(const Duration(minutes: 10)))) {
    return cached;
  }

  final email = prefs.getString(_kClEmail) ?? '';
  final key = prefs.getString(_kClKey) ?? '';
  if (email.isEmpty || key.isEmpty) {
    throw '还没填 Copyleaks 账号：点右上角的钥匙图标填写。';
  }

  final response = await http
      .post(
        Uri.parse('https://id.copyleaks.com/v3/account/login/api'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({'email': email, 'key': key}),
      )
      .timeout(const Duration(seconds: 30));

  if (response.statusCode == 401) throw 'Copyleaks 邮箱或 API key 不对，请检查设置。';
  if (response.statusCode == 429) throw 'Copyleaks 登录太频繁，等 5 分钟再试。';
  if (response.statusCode != 200) throw 'Copyleaks 登录失败（${response.statusCode}）';

  final body = jsonDecode(response.body) as Map<String, dynamic>;
  final token = body['access_token'] as String;
  await prefs.setString(_kClToken, token);
  await prefs.setString(_kClTokenExp, (body['.expires'] as String?) ?? '');
  return token;
}

/// 调用 Copyleaks 的 AI 文字检测，返回 0~1 的 AI 生成概率。
Future<double> detectAiText(String text) async {
  if (text.length < minTextLength) throw '文字太短，至少 $minTextLength 字。';

  final prefs = await SharedPreferences.getInstance();
  final token = await _copyleaksToken(prefs);
  final scanId = 'app${DateTime.now().millisecondsSinceEpoch}${Random().nextInt(9999)}';

  final response = await http
      .post(
        Uri.parse('https://api.copyleaks.com/v2/writer-detector/$scanId/check'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'text': text}),
      )
      .timeout(const Duration(seconds: 60));

  if (response.statusCode == 401) {
    await prefs.remove(_kClToken); // token 失效，下次重新登录
    throw 'Copyleaks 登录已过期，请再点一次检测。';
  }
  if (response.statusCode == 402) throw 'Copyleaks 额度用完了。';
  if (response.statusCode != 200) {
    throw '检测失败（${response.statusCode}）：${response.body}';
  }

  final body = jsonDecode(response.body) as Map<String, dynamic>;
  return ((body['summary'] as Map)['ai'] as num).toDouble();
}

// ───────────────────────── 共用 ─────────────────────────

enum ContentKind { image, text }

class ErrorText extends StatelessWidget {
  const ErrorText(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) =>
      Text(message, style: TextStyle(color: Theme.of(context).colorScheme.error));
}

/// 填写 / 修改所有密钥的对话框。
Future<void> showKeyDialog(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  final seUser = TextEditingController(text: prefs.getString(_kUser) ?? '');
  final seSecret = TextEditingController(text: prefs.getString(_kSecret) ?? '');
  final clEmail = TextEditingController(text: prefs.getString(_kClEmail) ?? '');
  final clKey = TextEditingController(text: prefs.getString(_kClKey) ?? '');
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('检测服务密钥'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('图片：Sightengine', style: Theme.of(ctx).textTheme.titleSmall),
            TextField(controller: seUser, decoration: const InputDecoration(labelText: 'API user')),
            TextField(
              controller: seSecret,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'API secret'),
            ),
            const SizedBox(height: 20),
            Text('文字：Copyleaks', style: Theme.of(ctx).textTheme.titleSmall),
            TextField(
              controller: clEmail,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: '注册邮箱'),
            ),
            TextField(
              controller: clKey,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'API key'),
            ),
            const SizedBox(height: 12),
            const Text('只保存在本机。只用其中一项功能的话，另一项可以不填。'),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          onPressed: () async {
            final oldEmail = prefs.getString(_kClEmail);
            final oldKey = prefs.getString(_kClKey);
            await prefs.setString(_kUser, seUser.text.trim());
            await prefs.setString(_kSecret, seSecret.text.trim());
            await prefs.setString(_kClEmail, clEmail.text.trim());
            await prefs.setString(_kClKey, clKey.text.trim());
            if (oldEmail != clEmail.text.trim() || oldKey != clKey.text.trim()) {
              await prefs.remove(_kClToken); // 换了账号，旧 token 作废
            }
            if (ctx.mounted) Navigator.pop(ctx);
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
}

class ResultCard extends StatelessWidget {
  const ResultCard({super.key, required this.score, required this.kind});

  final double score;
  final ContentKind kind;

  @override
  Widget build(BuildContext context) {
    final percent = (score * 100).round();
    final isImage = kind == ContentKind.image;
    final (Color color, String verdict, String note) = switch (score) {
      >= 0.8 => (
          Colors.red,
          '很可能是 AI 生成',
          isImage ? '图片里有明显的生成痕迹。' : '用词和句式很像 AI 写的。'
        ),
      >= 0.5 => (Colors.orange, '有一定可能是 AI 生成', '有部分 AI 特征，建议结合来源再判断。'),
      >= 0.2 => (
          Colors.amber.shade700,
          '不太确定',
          isImage ? '特征不明显，可能经过压缩或修图。' : '特征不明显，可能是人写后用 AI 润色过，或反过来。'
        ),
      _ => (
          Colors.green,
          isImage ? '更像真实拍摄' : '更像人写的',
          '没发现明显的 AI 痕迹。'
        ),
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
