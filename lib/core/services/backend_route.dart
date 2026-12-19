import 'package:url_launcher/url_launcher.dart';

class BackendRoute {
  const BackendRoute(this.provider);
  final String provider;

  bool get enabled => provider == 'yandex' || provider == '2gis';

  Uri? destination(double? lat, double? lon) {
    if (!enabled ||
        lat == null ||
        lon == null ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 90 ||
        lon.abs() > 180) {
      return null;
    }
    return switch (provider) {
      'yandex' => Uri.https('yandex.ru', '/maps/', {
        'rtext': '~$lat,$lon',
        'rtt': 'auto',
      }),
      '2gis' => Uri.https('2gis.ru', '/directions/points/|$lon,$lat'),
      _ => null,
    };
  }

  Future<bool> open(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);
}
