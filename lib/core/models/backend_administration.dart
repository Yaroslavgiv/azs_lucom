class AdminUser {
  const AdminUser(this.id, this.name, this.role, this.status, this.version);

  factory AdminUser.fromJson(Map<String, dynamic> json) => AdminUser(
    json['id'] as String,
    json['display_name'] as String,
    json['role'] as String,
    json['status'] as String,
    json['version'] as int,
  );

  final String id;
  final String name;
  final String role;
  final String status;
  final int version;
}

class ReferenceEntry {
  const ReferenceEntry(
    this.id,
    this.kind,
    this.code,
    this.name,
    this.revision,
    this.version,
    this.active,
  );

  factory ReferenceEntry.fromJson(Map<String, dynamic> json) => ReferenceEntry(
    json['id'] as String,
    json['kind'] as String,
    json['code'] as String,
    json['name'] as String,
    json['revision'] as int,
    json['version'] as int,
    json['active'] as bool,
  );

  final String id;
  final String kind;
  final String code;
  final String name;
  final int revision;
  final int version;
  final bool active;
}
