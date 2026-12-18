import 'package:salya_core/salya_core.dart';

class SalyaLocalNotifService {
  static const String defaultChannelId = kSalyaNotifChannelId;
  static const String defaultChannelName = kSalyaNotifChannelName;
  static const String customSoundName = kSalyaNotifSoundName;

  static Future<void> init({SalyaApiClient? api}) => SalyaPushService.init(appName: 'kyktagram', api: api);
  static Future<void> syncToken(SalyaApiClient api) => SalyaPushService.syncToken(api: api, appName: 'kyktagram');

  static Future<void> show({
    required String title,
    required String body,
    String? notificationId,
    String channelId = defaultChannelId,
    String channelName = defaultChannelName,
  }) => SalyaPushService.showLocal(title: title, body: body, notificationId: notificationId);
}
