class StationSummary {
  const StationSummary(
    this.id,
    this.number,
    this.name,
    this.address, {
    this.regionId,
    this.regionName,
    this.latitude,
    this.longitude,
  });

  factory StationSummary.fromJson(Map<String, dynamic> json) => StationSummary(
    json['id'] as String,
    json['number'] as String,
    json['name'] as String,
    json['address'] as String?,
    regionId: json['region_id'] as String?,
    regionName: json['region_name'] as String?,
    latitude: (json['latitude'] as num?)?.toDouble(),
    longitude: (json['longitude'] as num?)?.toDouble(),
  );

  final String id;
  final String number;
  final String name;
  final String? address;
  final String? regionId;
  final String? regionName;
  final double? latitude;
  final double? longitude;
}

class CrewSummary {
  const CrewSummary(
    this.id,
    this.name,
    this.department,
    this.management,
    this.stationCount,
    this.managementId,
    this.departmentId,
  );

  factory CrewSummary.fromJson(Map<String, dynamic> json) => CrewSummary(
    json['id'] as String,
    json['name'] as String,
    json['department_name'] as String,
    json['management_name'] as String,
    json['station_count'] as int,
    json['management_id'] as String,
    json['department_id'] as String,
  );

  final String id;
  final String name;
  final String department;
  final String management;
  final int stationCount;
  final String managementId;
  final String departmentId;
}

class ResultPage<T> {
  const ResultPage(this.items, this.total);

  factory ResultPage.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) decode,
  ) => ResultPage(
    List<T>.unmodifiable(
      (json['items'] as List<dynamic>).map(
        (item) => decode(item as Map<String, dynamic>),
      ),
    ),
    json['total'] as int,
  );

  final List<T> items;
  final int total;
}
