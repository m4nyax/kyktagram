import 'package:salya_core/salya_core.dart';

class PanelLocalNotifService {
  static Future<void> init({SalyaApiClient? api}) => SalyaPushService.init(appName: 'paneltagram', api: api);
  static Future<void> syncToken(SalyaApiClient api) => SalyaPushService.syncToken(api: api, appName: 'paneltagram');

  static Future<void> show({
    required String title,
    required String body,
    String? notificationId,
  }) => SalyaPushService.showLocal(title: title, body: body, notificationId: notificationId);
}
