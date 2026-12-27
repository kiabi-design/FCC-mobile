import 'dart:math';

class Provider {
  const Provider(this.id, this.name, this.baseUrl);
  final String id;
  final String name;
  final String baseUrl;
}

/// OpenAI-compatible providers taken from the upstream FCC provider catalog.
const providers = <Provider>[
  Provider('nvidia_nim', 'NVIDIA NIM', 'https://integrate.api.nvidia.com/v1'),
  Provider('open_router', 'OpenRouter', 'https://openrouter.ai/api/v1'),
  Provider('gemini', 'Google AI Studio (Gemini)',
      'https://generativelanguage.googleapis.com/v1beta/openai'),
  Provider('groq', 'Groq', 'https://api.groq.com/openai/v1'),
  Provider('deepseek', 'DeepSeek', 'https://api.deepseek.com'),
  Provider('mistral', 'Mistral', 'https://api.mistral.ai/v1'),
  Provider('mistral_codestral', 'Codestral', 'https://codestral.mistral.ai/v1'),
  Provider('cerebras', 'Cerebras', 'https://api.cerebras.ai/v1'),
  Provider('sambanova', 'SambaNova', 'https://api.sambanova.ai/v1'),
  Provider('openai_api', 'OpenAI API', 'https://api.openai.com/v1'),
  Provider('xai', 'xAI (Grok)', 'https://api.x.ai/v1'),
  Provider('together', 'Together AI', 'https://api.together.ai/v1'),
  Provider('deepinfra', 'DeepInfra', 'https://api.deepinfra.com/v1/openai'),
  Provider('siliconflow', 'SiliconFlow', 'https://api.siliconflow.com/v1'),
  Provider('fireworks', 'Fireworks', 'https://api.fireworks.ai/inference/v1'),
  Provider('huggingface', 'Hugging Face', 'https://router.huggingface.co/v1'),
  Provider('kimi', 'Kimi (Moonshot)', 'https://api.moonshot.ai/v1'),
  Provider('kimi_code', 'Kimi Code', 'https://api.kimi.com/coding/v1'),
  Provider('zai', 'Z.ai Coding', 'https://api.z.ai/api/coding/paas/v4'),
  Provider('zai_api', 'Z.ai API', 'https://api.z.ai/api/paas/v4'),
  Provider('minimax', 'MiniMax', 'https://api.minimax.io/v1'),
  Provider('alibaba_cloud', 'Alibaba Cloud',
      'https://dashscope-intl.aliyuncs.com/compatible-mode/v1'),
  Provider('opencode_zen', 'OpenCode Zen', 'https://opencode.ai/zen/v1'),
  Provider('opencode_go', 'OpenCode Go', 'https://opencode.ai/zen/go/v1'),
  Provider('kilo', 'Kilo', 'https://api.kilo.ai/api/gateway'),
  Provider('vercel', 'Vercel AI Gateway', 'https://ai-gateway.vercel.sh/v1'),
  Provider('nebius', 'Nebius', 'https://api.tokenfactory.nebius.com/v1'),
  Provider('chutes', 'Chutes', 'https://llm.chutes.ai/v1'),
  Provider('novita', 'Novita', 'https://api.novita.ai/openai/v1'),
  Provider('llm7', 'LLM7', 'https://api.llm7.io/v1'),
  Provider('ollama_cloud', 'Ollama Cloud', 'https://ollama.com/v1'),
  // Base URL is editable, so this covers LM Studio, Ollama, llama.cpp, etc.
  Provider('custom', 'Свой OpenAI-совместимый', 'http://192.168.1.10:11434/v1'),
];

Provider? providerById(String id) {
  for (final p in providers) {
    if (p.id == id) return p;
  }
  return null;
}

String newToken() {
  const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
  final r = Random.secure();
  return 'fcc-${List.generate(32, (_) => chars[r.nextInt(chars.length)]).join()}';
}

class AppConfig {
  AppConfig({
    required this.token,
    this.port = 8082,
    this.lan = false,
    this.model = 'nvidia_nim/nvidia/nemotron-3.5-super-vl-120b-a12b',
    this.opus = '',
    this.sonnet = '',
    this.haiku = '',
    this.fallbacks = '',
    this.maxOutput = 0,
    this.theme = 'system',
    this.ps4Host = '',
    this.remoteHost = '',
    this.remoteToken = '',
    Map<String, String>? keys,
    Map<String, String>? baseUrls,
  })  : keys = keys ?? {},
        baseUrls = baseUrls ?? {};

  String token;
  int port;
  bool lan;

  /// Model references are "provider_id/upstream-model-id".
  String model, opus, sonnet, haiku;

  /// One model reference per line.
  String fallbacks;

  /// Cap for max_tokens; 0 means "pass through".
  int maxOutput;

  /// 'system', 'light' or 'dark'.
  String theme;

  /// Set on a TV that uses the bridge on a phone: its address and token.
  String remoteHost, remoteToken;

  /// Console whose Klog is read.
  String ps4Host;

  /// provider id -> API keys, comma separated.
  final Map<String, String> keys;
  final Map<String, String> baseUrls;

  String baseUrlFor(String provider) {
    final own = baseUrls[provider]?.trim() ?? '';
    final url = own.isNotEmpty ? own : providerById(provider)?.baseUrl ?? '';
    return url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  }

  List<String> keysFor(String provider) => (keys[provider] ?? '')
      .split(',')
      .map((k) => k.trim())
      .where((k) => k.isNotEmpty)
      .toList();

  /// Ordered model references to try for an incoming model name.
  List<String> route(String requested) {
    final slash = requested.indexOf('/');
    String primary;
    if (slash > 0 && providerById(requested.substring(0, slash)) != null) {
      primary = requested;
    } else {
      final r = requested.toLowerCase();
      final override = r.contains('opus') || r.contains('fable')
          ? opus
          : r.contains('sonnet')
              ? sonnet
              : r.contains('haiku')
                  ? haiku
                  : '';
      primary = override.trim().isNotEmpty ? override.trim() : model.trim();
    }
    return <String>{
      primary,
      ...fallbacks.split('\n').map((m) => m.trim()).where((m) => m.isNotEmpty),
    }.toList();
  }

  Map<String, Object?> toJson() => {
        'token': token,
        'port': port,
        'lan': lan,
        'model': model,
        'opus': opus,
        'sonnet': sonnet,
        'haiku': haiku,
        'fallbacks': fallbacks,
        'maxOutput': maxOutput,
        'theme': theme,
        'ps4Host': ps4Host,
        'remoteHost': remoteHost,
        'remoteToken': remoteToken,
        'keys': keys,
        'baseUrls': baseUrls,
      };

  static AppConfig fromJson(Map<String, dynamic> j) {
    final d = AppConfig(token: j['token'] as String? ?? newToken());
    return AppConfig(
      token: d.token,
      port: j['port'] as int? ?? d.port,
      lan: j['lan'] as bool? ?? false,
      model: j['model'] as String? ?? d.model,
      opus: j['opus'] as String? ?? '',
      sonnet: j['sonnet'] as String? ?? '',
      haiku: j['haiku'] as String? ?? '',
      fallbacks: j['fallbacks'] as String? ?? '',
      maxOutput: j['maxOutput'] as int? ?? 0,
      theme: j['theme'] as String? ?? 'system',
      ps4Host: j['ps4Host'] as String? ?? '',
      remoteHost: j['remoteHost'] as String? ?? '',
      remoteToken: j['remoteToken'] as String? ?? '',
      keys: Map<String, String>.from(j['keys'] as Map? ?? {}),
      baseUrls: Map<String, String>.from(j['baseUrls'] as Map? ?? {}),
    );
  }
}
