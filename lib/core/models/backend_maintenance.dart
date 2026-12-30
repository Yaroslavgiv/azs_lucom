import 'backend_organization.dart';

enum MaintenanceStatus {
  pending('Не выполнено'),
  overdue('Просрочено'),
  completed('Выполнено');

  const MaintenanceStatus(this.label);
  final String label;
}

class MaintenanceCycle {
  const MaintenanceCycle({
    required this.id,
    required this.stationId,
    required this.stationName,
    required this.stationNumber,
    required this.address,
    required this.regionId,
    required this.regionName,
    required this.period,
    required this.status,
    required this.assigneeId,
    required this.assigneeName,
    required this.completedAt,
    required this.completedBy,
    required this.completedByName,
    required this.version,
    required this.canComplete,
  });

  factory MaintenanceCycle.fromJson(Map<String, dynamic> json) =>
      MaintenanceCycle(
        id: json['id'] as String,
        stationId: json['station_id'] as String,
        stationName: json['station_name'] as String,
        stationNumber: json['station_number'] as String,
        address: json['address'] as String?,
        regionId: json['region_id'] as String?,
        regionName: json['region_name'] as String?,
        period: DateTime.parse(json['period_month'] as String),
        status: MaintenanceStatus.values.byName(json['status'] as String),
        assigneeId: json['assignee_id'] as String?,
        assigneeName: json['assignee_name'] as String?,
        completedAt: DateTime.tryParse(json['completed_at'] as String? ?? ''),
        completedBy: json['completed_by'] as String?,
        completedByName: json['completed_by_name'] as String?,
        version: json['version'] as int,
        canComplete: json['can_complete'] as bool,
      );

  final String id;
  final String stationId;
  final String stationName;
  final String stationNumber;
  final String? address;
  final String? regionId;
  final String? regionName;
  final DateTime period;
  final MaintenanceStatus status;
  final String? assigneeId;
  final String? assigneeName;
  final DateTime? completedAt;
  final String? completedBy;
  final String? completedByName;
  final int version;
  final bool canComplete;
}

class MaintenancePage extends ResultPage<MaintenanceCycle> {
  const MaintenancePage(
    super.items,
    super.total,
    this.currentMonth, {
    this.localConflicts = const {},
  });
  final Map<String, bool> localConflicts;

  factory MaintenancePage.fromJson(Map<String, dynamic> json) {
    final rows = ResultPage.fromJson(json, MaintenanceCycle.fromJson);
    return MaintenancePage(
      rows.items,
      rows.total,
      DateTime.parse(json['current_month'] as String),
    );
  }

  final DateTime currentMonth;
}

class MaintenanceQuery {
  const MaintenanceQuery({
    this.stationId,
    this.managementId,
    this.departmentId,
    this.crewId,
    this.regionId,
    this.assigneeId,
    this.month,
    this.status,
    this.offset = 0,
    this.limit = pageSize,
  });

  static const pageSize = 50;
  final String? stationId;
  final String? managementId;
  final String? departmentId;
  final String? crewId;
  final String? regionId;
  final String? assigneeId;
  final DateTime? month;
  final MaintenanceStatus? status;
  final int offset;
  final int limit;

  Map<String, String> toParams() => {
    'limit': '$limit',
    'offset': '$offset',
    'station_id': ?stationId,
    'management_id': ?managementId,
    'department_id': ?departmentId,
    'crew_id': ?crewId,
    'region_id': ?regionId,
    'assignee_id': ?assigneeId,
    'month': ?month?.toIso8601String().substring(0, 10),
    'status': ?status?.name,
  };
}
