import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

// 图片：Sightengine 密钥由用户在 APP 的设置页里填写，只保存在手机上。
const _kUser = 'se_api_user';
const _kSecret = 'se_api_secret';

// 文字：走自己的 Supabase 服务器，Copyleaks 账号只放在服务器上。
// 这两个值由 GitHub 编译时传入（见 README）。
const serverUrl = String.fromEnvironment('SERVER_URL');
const appToken = String.fromEnvironment('APP_TOKEN');

/// 密钥保存后 +1，图片页据此自动重新检测上一张图。
final keysSaved = ValueNotifier<int>(0);

const minAiChars = 255; // AI 文字检测的最少字符数
const minPlagChars = 100; // 查重的最少字符数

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

  @override
  void initState() {
    super.initState();
    keysSaved.addListener(_retry);
  }

  @override
  void dispose() {
    keysSaved.removeListener(_retry);
    super.dispose();
  }

  // 填完密钥后，如果刚才那张图因为没密钥失败了，自动再测一次
  void _retry() {
    if (_image != null && _error != null && !_loading) _detect();
  }

  Future<void> _pick(ImageSource source) async {
    // 不压缩、不缩放，尽量保留原图里的检测痕迹
    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null) return;
    _image = File(picked.path);
    await _detect();
  }

  Future<void> _detect() async {
    setState(() {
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
  double? _aiScore;
  PlagiarismResult? _plag;
  String? _error;
  String? _busy; // 正在做的事（显示在转圈下面）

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

  Future<void> _run(String label, Future<void> Function(String text) job) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _aiScore = null;
      _plag = null;
      _error = null;
      _busy = label;
    });
    try {
      await job(_controller.text.trim());
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _checkAi() => _run('正在检测是否为 AI 生成…', (text) async {
        final score = await detectAiText(text);
        if (mounted) setState(() => _aiScore = score);
      });

  Future<void> _checkPlag() => _run('正在网上比对，通常要 1~2 分钟…', (text) async {
        final result = await checkPlagiarism(text);
        if (mounted) setState(() => _plag = result);
      });

  @override
  Widget build(BuildContext context) {
    final length = _controller.text.trim().length;
    final busy = _busy != null;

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
            helperText: '$length 字（AI 检测至少 $minAiChars 字，查重至少 $minPlagChars 字）',
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: (busy || length < minAiChars) ? null : _checkAi,
                icon: const Icon(Icons.smart_toy_outlined),
                label: const Text('AI 检测'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: (busy || length < minPlagChars) ? null : _checkPlag,
                icon: const Icon(Icons.content_copy),
                label: const Text('查重'),
              ),
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: busy || length == 0
                ? null
                : () => setState(() {
                      _controller.clear();
                      _aiScore = null;
                      _plag = null;
                      _error = null;
                    }),
            child: const Text('清空'),
          ),
        ),
        const SizedBox(height: 12),
        if (busy)
          Column(children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(_busy!),
          ]),
        if (_error != null) ErrorText(_error!),
        if (_aiScore != null) ResultCard(score: _aiScore!, kind: ContentKind.text),
        if (_plag != null) PlagiarismCard(result: _plag!),
      ],
    );
  }
}

Future<Map<String, dynamic>> _server(String method, String path, [Object? body]) async {
  if (serverUrl.isEmpty || appToken.isEmpty) {
    throw '文字检测的服务器还没配置好（见 README 的"服务器"一节）。';
  }
  final uri = Uri.parse('$serverUrl/$path');
  final headers = {'x-app-token': appToken, 'Content-Type': 'application/json'};
  final response = await (method == 'GET'
          ? http.get(uri, headers: headers)
          : http.post(uri, headers: headers, body: jsonEncode(body)))
      .timeout(const Duration(seconds: 60));

  Map<String, dynamic> data;
  try {
    data = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
  } catch (_) {
    throw '服务器返回异常（${response.statusCode}）';
  }
  if (response.statusCode != 200) throw data['error'] ?? '服务器出错（${response.statusCode}）';
  return data;
}

/// AI 文字检测，返回 0~1 的 AI 生成概率。
Future<double> detectAiText(String text) async {
  final data = await _server('POST', 'ai-text', {'text': text});
  return (data['ai'] as num).toDouble();
}

class PlagiarismMatch {
  PlagiarismMatch(this.title, this.url, this.matchedWords);
  final String title;
  final String url;
  final int matchedWords;
}

class PlagiarismResult {
  PlagiarismResult(this.score, this.totalWords, this.matches);
  final double score; // 0~100
  final int? totalWords;
  final List<PlagiarismMatch> matches;
}

/// 提交查重，然后每 4 秒问一次服务器，最多等 4 分钟。
Future<PlagiarismResult> checkPlagiarism(String text) async {
  final id = (await _server('POST', 'plagiarism', {'text': text}))['id'] as String;
  final deadline = DateTime.now().add(const Duration(minutes: 4));

  while (DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(seconds: 4));
    final data = await _server('GET', 'plagiarism/$id');
    if (data['status'] == 'error') throw data['error'] ?? '查重出错';
    if (data['status'] == 'done') {
      final matches = ((data['matches'] as List?) ?? [])
          .map((m) => PlagiarismMatch(
                (m['title'] ?? '') as String,
                (m['url'] ?? '') as String,
                ((m['matchedWords'] ?? 0) as num).toInt(),
              ))
          .toList();
      return PlagiarismResult(
        ((data['score'] ?? 0) as num).toDouble(),
        (data['total_words'] as num?)?.toInt(),
        matches,
      );
    }
  }
  throw '查重超时了，稍后再试。';
}

class PlagiarismCard extends StatelessWidget {
  const PlagiarismCard({super.key, required this.result});
  final PlagiarismResult result;

  @override
  Widget build(BuildContext context) {
    final percent = result.score.round();
    final (Color color, String verdict) = switch (percent) {
      >= 50 => (Colors.red, '大段内容在网上已经出现过'),
      >= 15 => (Colors.orange, '部分内容和网上重合'),
      > 0 => (Colors.amber.shade700, '少量重合，可能是常见说法或引用'),
      _ => (Colors.green, '没在网上找到重合内容'),
    };
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('与网上内容的重合度', style: theme.textTheme.labelLarge),
            const SizedBox(height: 4),
            Text('$percent%',
                style: theme.textTheme.displayMedium
                    ?.copyWith(color: color, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: (result.score / 100).clamp(0.0, 1.0),
                minHeight: 10,
                color: color,
                backgroundColor: color.withValues(alpha: 0.15),
              ),
            ),
            const SizedBox(height: 16),
            Text(verdict, style: theme.textTheme.titleMedium),
            if (result.matches.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('重合最多的来源：', style: theme.textTheme.labelLarge),
              for (final m in result.matches)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: const Icon(Icons.link),
                  title: Text(m.title.isEmpty ? m.url : m.title,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${Uri.tryParse(m.url)?.host ?? m.url} · 重合 ${m.matchedWords} 词'),
                  onTap: () => launchUrl(Uri.parse(m.url), mode: LaunchMode.externalApplication),
                ),
            ],
            const SizedBox(height: 12),
            Text('只能查到公开网页；Instagram、Facebook 等需要登录的社交媒体内容查不到。',
                style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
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

/// 填写 / 修改 Sightengine 密钥（图片检测用）。
Future<void> showKeyDialog(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  final seUser = TextEditingController(text: prefs.getString(_kUser) ?? '');
  final seSecret = TextEditingController(text: prefs.getString(_kSecret) ?? '');
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('图片检测密钥（Sightengine）'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: seUser, decoration: const InputDecoration(labelText: 'API user')),
            TextField(
              controller: seSecret,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'API secret'),
            ),
            const SizedBox(height: 12),
            const Text('只保存在本机。文字检测走服务器，这里不用填。'),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          onPressed: () async {
            await prefs.setString(_kUser, seUser.text.trim());
            await prefs.setString(_kSecret, seSecret.text.trim());
            keysSaved.value++;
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
