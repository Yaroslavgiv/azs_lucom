import 'backend_request.dart' show requestStatuses;
import 'package:flutter/foundation.dart';

enum ReportKind {
  requests('Заявки', 'request.read'),
  equipment('Оборудование', 'equipment.read');

  const ReportKind(this.label, this.permission);
  final String label;
  final String permission;
}

class ReportQuery {
  const ReportQuery(
    this.kind, {
    this.managementId,
    this.departmentId,
    this.crewId,
    this.regionId,
    this.month,
    this.status,
    this.assigneeId,
    this.offset = 0,
  });
  static const size = 50;
  final ReportKind kind;
  final String? managementId,
      departmentId,
      crewId,
      regionId,
      status,
      assigneeId;
  final DateTime? month;
  final int offset;
  Map<String, String> params() => {
    'management_id': ?managementId,
    'department_id': ?departmentId,
    'crew_id': ?crewId,
    'region_id': ?regionId,
    'month': ?month?.toIso8601String().substring(0, 10),
    'status': ?status,
    'assignee_id': ?assigneeId,
    'offset': '$offset',
    'limit': '$size',
  };
}

class ReportRow {
  ReportRow._(Map<String, dynamic> data, ReportKind kind)
    : _data = Map.unmodifiable(data),
      id = data['id'] as String,
      version = data['version'] as int,
      stationId = data['station_id'] as String,
      number = data['station_number'] as String,
      name = data['station_name'] as String,
      address = data['address'] as String?,
      regionId = data['region_id'] as String,
      regionName = data['region_name'] as String,
      regionCode = data['region_code'] as String,
      category = data['category'] as String,
      description = data['description'] as String,
      recordedAt = DateTime.parse(data['recorded_at'] as String).toUtc(),
      status = kind == ReportKind.requests ? data['status'] as String : null,
      critical = data['critical'] as bool? ?? false,
      assigneeId = data['assignee_id'] as String?,
      assigneeName = data['assignee_name'] as String?,
      dueAt = DateTime.tryParse(data['due_at'] as String? ?? '')?.toUtc(),
      quantity = kind == ReportKind.equipment ? data['quantity'] as int : null,
      serialNumber = data['serial_number'] as String?,
      condition = data['condition'] as String?;
  final Map<String, dynamic> _data;
  final String id,
      stationId,
      number,
      name,
      regionId,
      regionName,
      regionCode,
      category,
      description;
  final int version;
  final String? address,
      status,
      assigneeId,
      assigneeName,
      serialNumber,
      condition;
  final bool critical;
  final int? quantity;
  final DateTime recordedAt;
  final DateTime? dueAt;
  String get statusLabel => requestStatuses[status] ?? 'Неизвестный статус';
}

class ReportPage {
  ReportPage.fromJson(this.query, Map<String, dynamic> json)
    : items = List.unmodifiable(
        (json['items'] as List).map(
          (row) => ReportRow._(row as Map<String, dynamic>, query.kind),
        ),
      ),
      total = json['total'] as int,
      checkedAt = DateTime.parse(json['checked_at'] as String).toUtc(),
      timezone = json['timezone'] as String {
    if (items.length > ReportQuery.size ||
        items.length > total ||
        items.map((row) => row.id).toSet().length != items.length) {
      throw const FormatException('Invalid report page');
    }
  }
  final ReportQuery query;
  final List<ReportRow> items;
  final int total;
  final DateTime checkedAt;
  final String timezone;

  bool unchanged(ReportPage other) {
    if (query.kind != other.query.kind ||
        !mapEquals(query.params(), other.query.params()) ||
        total != other.total ||
        timezone != other.timezone ||
        items.length != other.items.length) {
      return false;
    }
    for (var i = 0; i < items.length; i++) {
      if (!mapEquals(items[i]._data, other.items[i]._data)) return false;
    }
    return true;
  }
}
