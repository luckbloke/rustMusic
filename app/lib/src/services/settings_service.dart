import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/tts_prosody.dart';

class SettingsService extends ChangeNotifier {
  static const _kCloud = 'cloud_lyrics_enabled';
  static const _kBaseUrl = 'llm_base_url';
  static const _kApiKey = 'llm_api_key';
  static const _kModel = 'llm_model';
  static const _kDefaultKey = 'default_key';
  static const _kDefaultBpm = 'default_bpm';

  static const _kTtsEnabled = 'tts_enabled';
  static const _kTtsBaseUrl = 'tts_base_url';
  static const _kTtsApiKey = 'tts_api_key';
  static const _kTtsModel = 'tts_model';
  static const _kTtsVoice = 'tts_voice';
  static const _kTtsGain = 'tts_gain';
  static const _kVocalEngine = 'vocal_engine';
  static const _kVoiceModel = 'voice_model';
  static const _kSoulxSteps = 'soulx_diff_steps';
  static const _kTtsBackend = 'tts_backend';
  static const _kTtsRate = 'tts_rate';
  static const _kTtsPitch = 'tts_pitch';
  static const _kTtsSystemVoice = 'tts_system_voice';
  static const _kTtsSystemEngine = 'tts_system_engine';
  static const _kTtsSsml = 'tts_ssml';
  static const _kProsodyEnabled = 'tts_prosody_enabled';
  static const _kProsodyComma = 'tts_prosody_comma_ms';
  static const _kProsodySentence = 'tts_prosody_sentence_ms';
  static const _kProsodyEnergy = 'tts_prosody_energy';
  static const _kProsodyInstructions = 'tts_prosody_instructions';

  SharedPreferences? _prefs;

  bool useCloudLyrics = false;
  String llmBaseUrl = 'https://api.openai.com/v1';
  String llmApiKey = '';
  String llmModel = 'gpt-4o-mini';
  String defaultKey = 'C';
  int defaultBpm = 92;

  /// 人声引擎：synth（轻量 Formant）/ hifi（高保真本地，可加载音色包）/
  /// tts（云端语音合成）/ off。
  String vocalEngine = 'synth';

  /// 选中的本地音色包目录；为空表示使用内置音色（或律动 DSP）。
  String voiceModel = '';

  /// SoulX-Singer 扩散步数：越大越细腻越慢，移动端默认 10 步。
  int soulxSteps = 10;

  bool useTts = false;
  String ttsBaseUrl = 'https://api.openai.com/v1';
  String ttsApiKey = '';
  String ttsModel = 'tts-1';
  String ttsVoice = 'alloy';
  double ttsGain = 1.0;

  /// 语音来源：`system`（设备自带 TTS，离线真人声）/ `cloud`（OpenAI 兼容接口）。
  String ttsBackend = 'system';

  /// 系统语音的语速与音高（1.0 为原始）。
  double ttsRate = 1.0;
  double ttsPitch = 1.0;

  /// 选中的系统语音（Voice.name）；为空表示自动挑中文离线语音。
  String ttsSystemVoice = '';

  /// 手动选定的 TTS 引擎包名；空表示系统默认。
  String ttsSystemEngine = '';

  /// 设备 TTS 用 SSML（`<break>`/`<prosody>`）把停顿写进音频。
  /// 只对支持 SSML 的引擎生效（如 Google TTS），其它引擎自动回退逐短语。
  bool ttsSsml = true;

  /// 朗读韵律：按标点分句停顿 + 按段落能量调语速语调。
  TtsProsodySettings prosody = const TtsProsodySettings();

  bool get cloudReady =>
      useCloudLyrics &&
      llmApiKey.trim().isNotEmpty &&
      llmBaseUrl.trim().isNotEmpty &&
      llmModel.trim().isNotEmpty;

  bool get ttsReady {
    if (!useTts) return false;
    if (ttsBackend == 'system') return true;
    return ttsApiKey.trim().isNotEmpty &&
        ttsBaseUrl.trim().isNotEmpty &&
        ttsModel.trim().isNotEmpty;
  }

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    useCloudLyrics = _prefs!.getBool(_kCloud) ?? false;
    llmBaseUrl = _prefs!.getString(_kBaseUrl) ?? llmBaseUrl;
    llmApiKey = _prefs!.getString(_kApiKey) ?? '';
    llmModel = _prefs!.getString(_kModel) ?? llmModel;
    defaultKey = _prefs!.getString(_kDefaultKey) ?? 'C';
    defaultBpm = _prefs!.getInt(_kDefaultBpm) ?? 92;

    vocalEngine = _prefs!.getString(_kVocalEngine) ?? 'synth';
    voiceModel = _prefs!.getString(_kVoiceModel) ?? '';
    soulxSteps = _prefs!.getInt(_kSoulxSteps) ?? 10;
    useTts = _prefs!.getBool(_kTtsEnabled) ?? false;
    ttsBaseUrl = _prefs!.getString(_kTtsBaseUrl) ?? ttsBaseUrl;
    ttsApiKey = _prefs!.getString(_kTtsApiKey) ?? '';
    ttsModel = _prefs!.getString(_kTtsModel) ?? ttsModel;
    ttsVoice = _prefs!.getString(_kTtsVoice) ?? ttsVoice;
    ttsGain = _prefs!.getDouble(_kTtsGain) ?? 1.0;
    ttsBackend = _prefs!.getString(_kTtsBackend) ?? 'system';
    ttsRate = _prefs!.getDouble(_kTtsRate) ?? 1.0;
    ttsPitch = _prefs!.getDouble(_kTtsPitch) ?? 1.0;
    ttsSystemVoice = _prefs!.getString(_kTtsSystemVoice) ?? '';
    ttsSystemEngine = _prefs!.getString(_kTtsSystemEngine) ?? '';
    ttsSsml = _prefs!.getBool(_kTtsSsml) ?? true;
    prosody = TtsProsodySettings(
      enabled: _prefs!.getBool(_kProsodyEnabled) ?? false,
      commaMs: _prefs!.getInt(_kProsodyComma) ?? 180,
      sentenceMs: _prefs!.getInt(_kProsodySentence) ?? 340,
      energyTone: _prefs!.getBool(_kProsodyEnergy) ?? true,
      instructions: _prefs!.getBool(_kProsodyInstructions) ?? false,
    );
    notifyListeners();
  }

  Future<void> setCloud(bool value) async {
    useCloudLyrics = value;
    notifyListeners();
    await _prefs?.setBool(_kCloud, value);
  }

  Future<void> setBaseUrl(String value) async {
    llmBaseUrl = value.trim();
    notifyListeners();
    await _prefs?.setString(_kBaseUrl, llmBaseUrl);
  }

  Future<void> setApiKey(String value) async {
    llmApiKey = value.trim();
    notifyListeners();
    await _prefs?.setString(_kApiKey, llmApiKey);
  }

  Future<void> setModel(String value) async {
    llmModel = value.trim();
    notifyListeners();
    await _prefs?.setString(_kModel, llmModel);
  }

  Future<void> setDefaultKey(String value) async {
    defaultKey = value;
    notifyListeners();
    await _prefs?.setString(_kDefaultKey, defaultKey);
  }

  Future<void> setDefaultBpm(int value) async {
    defaultBpm = value.clamp(50, 180);
    notifyListeners();
    await _prefs?.setInt(_kDefaultBpm, defaultBpm);
  }

  Future<void> setVocalEngine(String value) async {
    vocalEngine = value;
    notifyListeners();
    await _prefs?.setString(_kVocalEngine, value);
  }

  Future<void> setVoiceModel(String value) async {
    voiceModel = value.trim();
    notifyListeners();
    await _prefs?.setString(_kVoiceModel, voiceModel);
  }

  Future<void> setSoulxSteps(int value) async {
    soulxSteps = value.clamp(4, 32);
    notifyListeners();
    await _prefs?.setInt(_kSoulxSteps, soulxSteps);
  }

  Future<void> setTtsEnabled(bool value) async {
    useTts = value;
    notifyListeners();
    await _prefs?.setBool(_kTtsEnabled, value);
  }

  Future<void> setTtsBaseUrl(String value) async {
    ttsBaseUrl = value.trim();
    notifyListeners();
    await _prefs?.setString(_kTtsBaseUrl, ttsBaseUrl);
  }

  Future<void> setTtsApiKey(String value) async {
    ttsApiKey = value.trim();
    notifyListeners();
    await _prefs?.setString(_kTtsApiKey, ttsApiKey);
  }

  Future<void> setTtsModel(String value) async {
    ttsModel = value.trim();
    notifyListeners();
    await _prefs?.setString(_kTtsModel, ttsModel);
  }

  Future<void> setTtsVoice(String value) async {
    ttsVoice = value.trim();
    notifyListeners();
    await _prefs?.setString(_kTtsVoice, ttsVoice);
  }

  Future<void> setTtsGain(double value) async {
    ttsGain = value.clamp(0.2, 2.5);
    notifyListeners();
    await _prefs?.setDouble(_kTtsGain, ttsGain);
  }

  Future<void> setTtsBackend(String value) async {
    ttsBackend = value == 'cloud' ? 'cloud' : 'system';
    notifyListeners();
    await _prefs?.setString(_kTtsBackend, ttsBackend);
  }

  Future<void> setTtsRate(double value) async {
    ttsRate = value.clamp(0.5, 2.0);
    notifyListeners();
    await _prefs?.setDouble(_kTtsRate, ttsRate);
  }

  Future<void> setTtsPitch(double value) async {
    ttsPitch = value.clamp(0.6, 1.6);
    notifyListeners();
    await _prefs?.setDouble(_kTtsPitch, ttsPitch);
  }

  Future<void> setTtsSystemVoice(String value) async {
    ttsSystemVoice = value.trim();
    notifyListeners();
    await _prefs?.setString(_kTtsSystemVoice, ttsSystemVoice);
  }

  /// 手动选定的 TTS 引擎包名；空表示系统默认。
  Future<void> setTtsSystemEngine(String value) async {
    ttsSystemEngine = value.trim();
    notifyListeners();
    await _prefs?.setString(_kTtsSystemEngine, ttsSystemEngine);
  }

  Future<void> setTtsSsml(bool value) async {
    ttsSsml = value;
    notifyListeners();
    await _prefs?.setBool(_kTtsSsml, value);
  }

  Future<void> setProsody(TtsProsodySettings value) async {
    prosody = value;
    notifyListeners();
    await _prefs?.setBool(_kProsodyEnabled, value.enabled);
    await _prefs?.setInt(_kProsodyComma, value.commaMs);
    await _prefs?.setInt(_kProsodySentence, value.sentenceMs);
    await _prefs?.setBool(_kProsodyEnergy, value.energyTone);
    await _prefs?.setBool(_kProsodyInstructions, value.instructions);
  }
}
