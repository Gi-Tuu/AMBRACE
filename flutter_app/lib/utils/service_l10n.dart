/// 服务层本地化辅助：无 BuildContext 的 Service/Provider 使用
///
/// 用法：
///   final l10n = ServiceL10n(await appLang());
///   l10n.notifChannelMessages;
///
/// 注意：仅用于 Service/Provider 等无法获取 BuildContext 的场景。
/// UI 页面仍应使用 AppLocalizations.of(context)!。
library;

import 'dart:ui';
import '../l10n/app_localizations.dart';
import '../l10n/catalog_strings.dart';

class ServiceL10n {
  static AppLocalizations? _activeStrings;
  static ServiceL10n get current => ServiceL10n(activeCode ?? PlatformDispatcher.instance.locale.languageCode);
  AppLocalizations get strings => (lang == activeCode ? _activeStrings : null) ??
      lookupAppLocalizations(Locale(isEn ? 'en' : 'zh'));

  static String? activeCode;
  static Map<String, dynamic> _messages = const {};
  static void activate(String code, Map<String, dynamic>? messages) {
    activeCode = code;
    _messages = messages ?? const {};
    final fallback = lookupAppLocalizations(Locale(code == 'en' ? 'en' : 'zh'));
    _activeStrings = messages == null ? fallback : CatalogStrings(code, messages, fallback);
  }
  String? _text(String key) => lang == activeCode ? _messages['service.$key'] as String? : null;

  final String lang;
  const ServiceL10n(this.lang);

  bool get isEn => lang == 'en';
  String get t => lang;

  // ===== 通知渠道 =====

  String get notifChannelBackground => _text('notifChannelBackground') ?? (isEn ? 'AMBRACE Background Service' : '拥爱后台服务');

  String get notifChannelBackgroundDesc => _text('notifChannelBackgroundDesc') ?? (isEn ? 'Persistent notification for background message polling' : '后台轮询 AI 好友新消息的常驻通知');

  String get notifRunningTitle => _text('notifRunningTitle') ?? (isEn ? 'AMBRACE Running' : '拥爱运行中');

  String get notifRunningDesc => _text('notifRunningDesc') ?? (isEn ? 'Listening for new messages in the background' : '正在后台监听 AI 好友的新消息');

  String get notifChannelMessages => _text('notifChannelMessages') ?? (isEn ? 'Chat Messages' : '聊天消息');

  String get notifChannelMessagesDesc => _text('notifChannelMessagesDesc') ?? (isEn ? 'New message notifications from AI friends' : 'AI 好友的新消息通知');

  String get notifChannelAlert => _text('notifChannelAlert') ?? (isEn ? 'Important Alerts' : '重要提醒');

  String get notifChannelAlertDesc => _text('notifChannelAlertDesc') ?? (isEn ? 'Important notifications like check-ins' : '查岗等重要通知');

  // ===== Chat / Provider 错误 =====

  String get streamSendFailed => _text('streamSendFailed') ?? (isEn ? 'Stream send failed' : '流式发送失败');

  String get imageSendFailed => _text('imageSendFailed') ?? (isEn ? 'Image send failed' : '图片发送失败');

  String get emojiSendFailed => _text('emojiSendFailed') ?? (isEn ? 'Emoji send failed' : '表情发送失败');

  String get noResponseFallback => _text('noResponseFallback') ?? (isEn ? 'They did not respond for now' : 'TA 暂时没有回应你');

  String get charNotFoundOrDeleted => _text('charNotFoundOrDeleted') ?? (isEn ? 'This character does not exist or has been deleted' : '该角色不存在或已被删除');

  String get connFailedRetry => _text('connFailedRetry') ?? (isEn ? 'Connection failed, please check your network and try again' : '连接失败，请检查网络后重试');

  String get scopeAbility => _text('scopeAbility') ?? (isEn ? 'Ability' : '能力');

  String get actionTarget => _text('actionTarget') ?? (isEn ? 'Target' : '目标');

  String get gameTimeoutMsg => _text('gameTimeoutMsg') ?? (isEn ? 'Loading timed out, check your network and try again' : '加载超时，请检查网络后再试');

  String get emotionWave => _text('emotionWave') ?? (isEn ? 'Emotional Wave' : '情绪波动');

  String get defaultNickname => _text('defaultNickname') ?? (isEn ? 'User' : '用户');

  String get cooldown => _text('cooldown') ?? (isEn ? 'Cooldown' : '冷却');

  String get unknownDetail => _text('unknownDetail') ?? (isEn ? 'Unknown' : '不详');

  String get appTitle => _text('appTitle') ?? (isEn ? 'AMBRACE' : '拥爱');

  String get aiFriend => _text('aiFriend') ?? (isEn ? 'AI Friend' : 'AI 好友');

  // 带参数的错误消息
  String streamSendFailedErr(dynamic e) => _text('streamSendFailedErr')?.replaceAll('{e}', e.toString()) ?? (isEn ? 'Stream send failed: $e' : '流式发送失败: $e');

  String imageSendFailedErr(dynamic e) => _text('imageSendFailedErr')?.replaceAll('{e}', e.toString()) ?? (isEn ? 'Image send failed: $e' : '图片发送失败: $e');

  String fileSendFailedErr(dynamic e) => _text('fileSendFailedErr')?.replaceAll('{e}', e.toString()) ?? (isEn ? 'File send failed: $e' : '文件发送失败: $e');

  String voiceSendFailedErr(dynamic e) => _text('voiceSendFailedErr')?.replaceAll('{e}', e.toString()) ?? (isEn ? 'Voice send failed: $e' : '语音发送失败: $e');

  String emojiSendFailedErr(dynamic e) => _text('emojiSendFailedErr')?.replaceAll('{e}', e.toString()) ?? (isEn ? 'Emoji send failed: $e' : '表情发送失败: $e');

  String deleteFailedErr(dynamic e) => _text('deleteFailedErr')?.replaceAll('{e}', e.toString()) ?? (isEn ? 'Delete failed: $e' : '删除失败: $e');

  String connectFailedPrefix([dynamic e]) {
    final prefix = _text('connectFailedPrefix') ?? (isEn ? 'Connection failed' : '连接失败');
    return e == null ? prefix : '$prefix: $e';
  }
}
