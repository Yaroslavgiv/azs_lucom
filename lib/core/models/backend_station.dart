class StationCardData {
  const StationCardData({
    required this.id,
    required this.number,
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.regionId,
    required this.regionName,
    required this.managerContact,
    required this.version,
    required this.crewId,
    required this.specialistId,
  });

  factory StationCardData.fromJson(Map<String, dynamic> json) =>
      StationCardData(
        id: json['id'] as String,
        number: json['number'] as String,
        name: json['name'] as String,
        address: json['address'] as String?,
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
        regionId: json['region_id'] as String,
        regionName: json['region_name'] as String,
        managerContact: json['manager_contact'] as String?,
        version: json['version'] as int,
        crewId: json['crew_id'] as String,
        specialistId: json['specialist_id'] as String?,
      );

  final String id;
  final String number;
  final String name;
  final String? address;
  final double? latitude;
  final double? longitude;
  final String regionId;
  final String regionName;
  final String? managerContact;
  final int version;
  final String crewId;
  final String? specialistId;
}

class RegionOption {
  const RegionOption(this.id, this.name);

  factory RegionOption.fromJson(Map<String, dynamic> json) =>
      RegionOption(json['id'] as String, json['name'] as String);

  final String id;
  final String name;
}

class StationFormData {
  const StationFormData({
    required this.number,
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.regionId,
    required this.managerContact,
  });

  final String number;
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final String regionId;
  final String? managerContact;

  Map<String, dynamic> toJson() => {
    'number': number,
    'name': name,
    'address': address,
    'latitude': latitude,
    'longitude': longitude,
    'region_id': regionId,
    'manager_contact': managerContact,
    'input_method': 'coordinates',
  };
}
