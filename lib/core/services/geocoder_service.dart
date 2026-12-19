import '../models/station.dart';
import '../repositories/station_repository.dart';

class GeocodeResult {
  GeocodeResult({
    required this.success,
    this.name,
    this.address,
    this.lat,
    this.lon,
  });

  final bool success;
  final String? name;
  final String? address;
  final double? lat;
  final double? lon;
}

/// Transitional containment: privileged geocoding credentials belong on
/// the future server, not in a distributed Flutter client.
class GeocoderService {
  GeocoderService(StationRepository _);

  bool get isConfigured => false;

  Future<GeocodeResult> geocodeStation(Station _) async {
    return GeocodeResult(success: false);
  }
}
