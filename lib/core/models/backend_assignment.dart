class AssignmentRecord {
  const AssignmentRecord(
    this.id,
    this.crewId,
    this.specialistId,
    this.startsAt,
    this.endsAt,
    this.crewName,
    this.specialistName,
    this.actorId,
  );

  factory AssignmentRecord.fromJson(Map<String, dynamic> json) =>
      AssignmentRecord(
        json['id'] as String,
        json['crew_id'] as String,
        json['specialist_id'] as String?,
        DateTime.parse(json['starts_at'] as String),
        json['ends_at'] == null
            ? null
            : DateTime.parse(json['ends_at'] as String),
        json['crew_name'] as String,
        json['specialist_name'] as String?,
        json['actor_id'] as String?,
      );

  final String id;
  final String crewId;
  final String? specialistId;
  final DateTime startsAt;
  final DateTime? endsAt;
  final String crewName;
  final String? specialistName;
  final String? actorId;
}

class AssignmentTarget {
  const AssignmentTarget(this.id, this.name);

  factory AssignmentTarget.fromJson(Map<String, dynamic> json) =>
      AssignmentTarget(json['id'] as String, json['display_name'] as String);

  final String id;
  final String name;
}
