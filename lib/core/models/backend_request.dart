class RequestData {
  const RequestData(
    this.id,
    this.description,
    this.status,
    this.result,
    this.version,
    this.assigneeId, {
    this.dueAt,
    this.critical = false,
    this.overdue = false,
  });

  factory RequestData.fromJson(Map<String, dynamic> json) => RequestData(
    json['id'] as String,
    json['description'] as String,
    json['status'] as String,
    json['result'] as String?,
    json['version'] as int,
    json['assignee_id'] as String?,
    dueAt: DateTime.tryParse(json['due_at'] as String? ?? ''),
    critical: json['critical'] as bool? ?? false,
    overdue: json['overdue'] as bool? ?? false,
  );

  final String id;
  final String description;
  final String status;
  final String? result;
  final int version;
  final String? assigneeId;
  final DateTime? dueAt;
  final bool critical;
  final bool overdue;

  String get summary {
    final local = dueAt?.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return [
      statusLabel,
      if (critical) 'Критическая',
      if (overdue) 'Просрочена',
      if (local == null)
        'Срок не задан'
      else
        'до ${pad(local.day)}.${pad(local.month)}.${local.year} ${pad(local.hour)}:${pad(local.minute)} (местное время)',
    ].join(' · ');
  }

  String get statusLabel => switch (status) {
    'new' => 'Новая',
    'in_progress' => 'В работе',
    'review' => 'На проверке',
    'returned' => 'Возвращена',
    'closed' => 'Закрыта',
    'cancelled' => 'Отменена',
    'assignment_exception' => 'Нет ответственного специалиста',
    _ => 'Неизвестный статус',
  };
}

class RequestDetailData {
  const RequestDetailData(this.request, this.history, this.comments);

  factory RequestDetailData.fromJson(Map<String, dynamic> json) =>
      RequestDetailData(
        RequestData.fromJson(json['request'] as Map<String, dynamic>),
        (json['history'] as List<dynamic>)
            .map(
              (entry) =>
                  RequestHistoryData.fromJson(entry as Map<String, dynamic>),
            )
            .toList(),
        (json['comments'] as List<dynamic>)
            .map((entry) => (entry as Map<String, dynamic>)['body'] as String)
            .toList(),
      );

  final RequestData request;
  final List<RequestHistoryData> history;
  final List<String> comments;
}

class RequestHistoryData {
  const RequestHistoryData(this.status, this.reason, this.occurredAt);

  factory RequestHistoryData.fromJson(Map<String, dynamic> json) =>
      RequestHistoryData(
        json['new_status'] as String,
        json['reason'] as String?,
        DateTime.parse(json['occurred_at'] as String),
      );

  final String status;
  final String? reason;
  final DateTime occurredAt;
}
